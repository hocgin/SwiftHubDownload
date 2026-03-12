import Foundation
import Hub
import OSLog

let logger = Logger(subsystem: "com.swifthubdownload", category: "Manager")

/// 模型下载管理器 (单例)
/// 提供任务管理、持久化、状态恢复等功能
public class HubDownloadManager: NSObject, @unchecked Sendable {
    public static let shared = HubDownloadManager()

    private let queue = DispatchQueue(label: "com.swifthubdownload.manager.queue")
    private var tasks: [String: HubDownloadTask] = [:] // key is URL.absoluteString
    private var taskIdentifiers: [Int: String] = [:] // key is taskIdentifier, value is URL.absoluteString
    private let session: HubDownloadSession
    private let persistenceURL: URL
    public var endpoint: String?

    // 防抖保存机制
    private var saveWorkItem: DispatchWorkItem?
    private let saveDebounceDelay: TimeInterval = 2.0 // 2秒防抖延迟

    // 重试配置
    private let maxRetryCount: Int = 3
    private let baseRetryDelay: TimeInterval = 2.0 // 基础重试延迟（秒）
    private var retryWorkItems: [String: DispatchWorkItem] = [:] // 重试任务
    
    public var allTasks: [HubDownloadTask] {
        return queue.sync {
            Array(tasks.values)
        }
    }
    
    // 暴露给 AppDelegate 设置后台下载完成回调
    public var backgroundCompletionHandler: (() -> Void)? {
        get { session.backgroundCompletionHandler }
        set { session.backgroundCompletionHandler = newValue }
    }
    
    public init(identifier: String = "com.swifthubdownload.manager", isBackground: Bool = true, endpoint: String? = nil, persistenceURL: URL? = nil) {
        self.session = HubDownloadSession(identifier: identifier, isBackground: isBackground)
        self.endpoint = endpoint
        // 使用 Documents 目录作为默认持久化存储路径
        if let persistenceURL = persistenceURL {
            self.persistenceURL = persistenceURL
        } else {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            self.persistenceURL = documents.appendingPathComponent("swifthubdownload_tasks.json")
        }
        super.init()
        
        loadTasks()
        setupSessionHandlers()
        reconnectTasks()
    }
    
    private func setupSessionHandlers() {
        session.didWriteDataHandler = { [weak self] _, downloadTask, _, totalBytesWritten, totalBytesExpectedToWrite in
            guard let self = self else { return }
            
            self.queue.async {
                guard let urlString = self.taskIdentifiers[downloadTask.taskIdentifier],
                      let task = self.tasks[urlString] else { return }
                
                task.totalUnitCount = totalBytesExpectedToWrite
                task.completedUnitCount = totalBytesWritten
                task.status = .running
                task.progressHandler?(task)
                // 仅当进度有显著变化时保存，避免频繁写入 IO
                // self.saveTasks() 
            }
        }
        
        session.didFinishDownloadingHandler = { [weak self] _, downloadTask, location in
            guard let self = self else { return }

            // 立即同步处理文件操作，避免临时文件被删除
            // 注意：这里不能使用 queue.async/sync，因为文件必须在当前回调中处理

            // 获取任务信息
            let taskInfo: (task: HubDownloadTask, urlString: String)? = self.queue.sync {
                guard let urlString = self.taskIdentifiers[downloadTask.taskIdentifier],
                      let task = self.tasks[urlString] else { return nil }
                return (task, urlString)
            }

            guard let (task, _) = taskInfo else { return }

            // 立即处理文件（同步）
            let (success, errorMessage) = self.processDownloadedFile(task: task, location: location)

            // 然后异步更新状态
            self.queue.async {
                if success {
                    task.status = .completed
                    task.errorMessage = nil
                } else {
                    task.status = .failed
                    task.resumeData = nil // 允许重试
                    task.errorMessage = errorMessage
                }
                task.completionHandler?(task)
                self.saveTasksImmediately()
                task.stateChangeHandler?()
            }
        }
        
        session.didCompleteHandler = { [weak self] _, task, error in
            guard let self = self, let downloadTask = task as? URLSessionDownloadTask else { return }
            
            self.queue.async {
                guard let urlString = self.taskIdentifiers[downloadTask.taskIdentifier],
                      let task = self.tasks[urlString] else { return }
                
                if let error = error {
                    logger.warning("error = \(error)")
                    let nsError = error as NSError

                    // 检查是否为可重试的错误
                    let isRetryableError = self.isRetryableError(nsError)
                    let shouldRetry = isRetryableError && task.retryCount < self.maxRetryCount

                    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                        // Task was cancelled, maybe we have resume data
                        if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                            task.resumeData = resumeData
                            task.status = .suspended
                        } else {
                            task.status = .canceled
                        }
                        task.completionHandler?(task)
                        self.saveTasksImmediately()
                        task.stateChangeHandler?()
                    } else if shouldRetry {
                        // 尝试重试
                        task.retryCount += 1
                        task.lastError = error
                        logger.info("Retrying task \(task.fileName), attempt \(task.retryCount)/\(self.maxRetryCount)")

                        // 使用指数退避策略
                        let delay = self.baseRetryDelay * pow(2.0, Double(task.retryCount - 1))
                        let workItem = DispatchWorkItem { [weak self] in
                            self?.retryTask(urlString: urlString)
                        }
                        self.retryWorkItems[urlString] = workItem

                        self.queue.asyncAfter(deadline: .now() + delay, execute: workItem)

                        // 暂时设置为暂停状态
                        task.status = .suspended
                        task.completionHandler?(task)
                        self.saveTasksImmediately()
                        task.stateChangeHandler?()
                    } else {
                        // 如果状态已经是 completed，说明 didFinishDownloadingHandler 成功执行了
                        // 此时即使有 error (如 NSPOSIXErrorDomain Code=2 "No such file or directory" 可能是临时文件被移动后引起的)
                        // 也应该忽略错误，保持 completed 状态
                        if task.status != .completed {
                            task.status = .failed
                            task.lastError = error
                            task.errorMessage = "下载失败: \(error.localizedDescription)"
                            logger.error("Task \(task.fileName) failed after \(task.retryCount) attempts: \(error.localizedDescription)")
                        }
                        task.completionHandler?(task)
                        self.saveTasksImmediately()
                        task.stateChangeHandler?()
                    }
                } else {
                    // 任务成功完成
                    if let httpResponse = downloadTask.response as? HTTPURLResponse,
                       !(200...299).contains(httpResponse.statusCode) {
                        task.status = .failed
                        task.errorMessage = "HTTP 错误: \(httpResponse.statusCode)"
                        logger.error("HTTP Error: \(httpResponse.statusCode)")
                        task.completionHandler?(task)
                        self.saveTasksImmediately()
                        task.stateChangeHandler?()
                    } else {
                        // 注意：对于下载任务，主要逻辑（文件移动、状态更新）已在 didFinishDownloadingHandler 中处理
                        // 如果状态不是 completed，说明可能文件移动失败了，但这里不应该覆盖 failed 状态
                        if task.status != .completed && task.status != .failed {
                            // 理论上 didFinishDownloadingHandler 应该已经设置了 completed
                            // 但如果是后台下载恢复，可能只走了 didCompleteHandler? (通常不会)
                            // 或者 didFinishDownloadingHandler 还没执行完？
                            // 实际上 URLSession 保证 didFinishDownloadingHandler 先执行
                            // 所以这里主要是记录日志，或者处理异常状态
                            if task.status == .running {
                                // 如果还是 running，说明 didFinishDownloadingHandler 没有被调用或者出错但没设置状态
                                // 这通常意味着逻辑错误，或者这是一个没有 body 的响应？
                                logger.warning("Task \(task.fileName) session completed but status is running. Marking as completed.")
                                task.status = .completed
                                task.completionHandler?(task)
                                self.saveTasksImmediately()
                                task.stateChangeHandler?()
                            }
                        }
                        logger.info("Task \(task.fileName) session completed successfully")
                    }
                }
            }
        }
    }
    
    private func reconnectTasks() {
        session.session.getAllTasks { tasks in
            self.queue.async {
                for task in tasks {
                    if let downloadTask = task as? URLSessionDownloadTask,
                       let urlString = downloadTask.originalRequest?.url?.absoluteString,
                       let internalTask = self.tasks[urlString] {
                        internalTask.task = downloadTask
                        self.taskIdentifiers[downloadTask.taskIdentifier] = urlString
                    }
                }
            }
        }
    }
    
    /// 保存任务状态到持久化存储（带防抖）
    /// 使用防抖机制避免频繁 IO 操作
    private func saveTasks() {
        // 取消之前的保存任务
        saveWorkItem?.cancel()

        // 创建新的防抖任务
        let workItem = DispatchWorkItem { [weak self] in
            self?.performSave()
        }
        saveWorkItem = workItem

        // 异步执行保存（带延迟）
        queue.asyncAfter(deadline: .now() + saveDebounceDelay, execute: workItem)
    }

    /// 立即保存任务状态（用于关键状态变更）
    private func saveTasksImmediately() {
        // 取消防抖任务，立即执行保存
        saveWorkItem?.cancel()
        saveWorkItem = nil
        performSave()
    }

    /// 执行实际的保存操作
    private func performSave() {
        do {
            let data = try JSONEncoder().encode(Array(tasks.values))
            try data.write(to: persistenceURL)
            logger.debug("Tasks saved successfully")
        } catch {
            logger.error("Failed to save tasks: \(error)")
        }
    }
    
    private func bindControlHandler(for task: HubDownloadTask) {
        task.controlHandler = { [weak self, weak task] action in
            guard let self = self, let task = task else { return }

            switch action {
            case .resume:
                self.resumeTask(url: task.url)
            case .suspend:
                self.pauseTask(url: task.url)
            case .cancel:
                self.cancelTask(url: task.url)
            }
        }
    }

    /// 立即处理下载的文件（同步）
    /// 必须在 didFinishDownloadingTo 回调中同步调用
    /// - Returns: (是否成功, 错误消息)
    private func processDownloadedFile(task: HubDownloadTask, location: URL) -> (Bool, String?) {
        logger.info("Processing downloaded file, location: \(location.path)")

        // 首先检查临时文件是否存在
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: location.path, isDirectory: &isDirectory) else {
            let errorMsg = "临时下载文件不存在，可能已被系统清理"
            logger.error("\(errorMsg): \(location.path)")
            return (false, errorMsg)
        }

        do {
            let destinationDir = task.destination.deletingLastPathComponent()

            // 确保目标目录存在
            if !FileManager.default.fileExists(atPath: destinationDir.path) {
                try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true, attributes: nil)
                logger.debug("Created destination directory: \(destinationDir.path)")
            }

            // 如果目标文件已存在，先删除
            if FileManager.default.fileExists(atPath: task.destination.path) {
                try FileManager.default.removeItem(at: task.destination)
                logger.debug("Removed existing file: \(task.destination.path)")
            }

            // 尝试移动文件
            try FileManager.default.moveItem(at: location, to: task.destination)
            logger.info("Successfully moved file to: \(task.destination.path)")
            return (true, nil)

        } catch {
            let errorMsg = "文件移动失败: \(error.localizedDescription)"
            logger.error("\(errorMsg)")
            logger.error("Source: \(location.path)")
            logger.error("Destination: \(task.destination.path)")
            return (false, errorMsg)
        }
    }

    private func loadTasks() {
        guard FileManager.default.fileExists(atPath: persistenceURL.path) else { return }
        do {
            let data = try Data(contentsOf: persistenceURL)
            let loadedTasks = try JSONDecoder().decode([HubDownloadTask].self, from: data)
            queue.sync {
                for task in loadedTasks {
                    bindControlHandler(for: task)
                    // 如果是 running，先置为 suspended，等待 reconnectTasks 确认
                    if task.status == .running {
                        task.status = .suspended
                    }
                    tasks[task.url.absoluteString] = task
                }
            }
            logger.info("Loaded \(loadedTasks.count) tasks")
        } catch {
            logger.error("Failed to load tasks: \(error)")
        }
    }
    
    /// 获取 Hugging Face 文件下载 URL
    private func getDownloadURL(repo: String, fileName: String, revision: String = "main") -> URL {
        // 参考 HubApi.swift 中的 HubFileDownloader.source
        var url = URL(string: endpoint ?? "https://huggingface.co")!
        let repoObj = Hub.Repo(id: repo)
        if repoObj.type != .models {
            url = url.appendingPathComponent(repoObj.type.rawValue)
        }
        url = url.appendingPathComponent(repo)
        url = url.appendingPathComponent("resolve")
        url = url.appendingPathComponent(revision)
        url = url.appendingPathComponent(fileName)
        return url
    }
    
    /// 下载 Hugging Face 模型文件
    /// - Parameters:
    ///   - repo: 仓库 ID
    ///   - revision: 分支/版本，默认为 "main"
    ///   - fileName: 文件名
    ///   - destinationDir: 目标目录
    /// - Returns: 下载任务
    public func download(repo: String, revision: String = "main", fileName: String, to destinationDir: URL) async throws -> HubDownloadTask {
        let downloadURL = getDownloadURL(
            repo: repo,
            fileName: fileName,
            revision: revision
        )
        let destination = destinationDir.appendingPathComponent(fileName)

        return queue.sync {
            if let existingTask = tasks[downloadURL.absoluteString] {
                // 如果任务正在运行且确实关联了 session task
                if existingTask.status == .running,
                   let urlTask = existingTask.task,
                   urlTask.state == .running {
                    logger.debug("Task already running: \(fileName)")
                    return existingTask
                }
                // 如果有恢复数据且任务未失败，使用恢复数据继续下载
                if let resumeData = existingTask.resumeData, existingTask.status != .failed {
                    let urlSessionTask = session.session.downloadTask(withResumeData: resumeData)
                    existingTask.task = urlSessionTask
                    taskIdentifiers[urlSessionTask.taskIdentifier] = downloadURL.absoluteString
                    urlSessionTask.resume()
                    existingTask.status = .running
                    saveTasksImmediately()
                    logger.info("Resuming download: \(fileName)")
                    return existingTask
                }
                // 如果任务已完成、失败或取消，重新创建任务进行下载
                logger.info("Creating new download task for: \(fileName), previous status: \(existingTask.status.rawValue)")
            }

            let task = HubDownloadTask(url: downloadURL, destination: destination, repoId: repo, fileName: fileName)
            bindControlHandler(for: task)
            let urlSessionTask = session.downloadTask(with: downloadURL)
            task.task = urlSessionTask
            tasks[downloadURL.absoluteString] = task
            taskIdentifiers[urlSessionTask.taskIdentifier] = downloadURL.absoluteString

            urlSessionTask.resume()
            task.status = .running
            saveTasksImmediately()
            logger.info("Started new download: \(fileName)")
            return task
        }
    }
    
    /// 下载整个 Snapshot
    public func downloadSnapshot(repo: String, matching: [String] = ["*"], to destinationDir: URL) async throws -> [HubDownloadTask] {
        let hubApi = HubApi(endpoint: endpoint)
        let files = try await hubApi.getFilenames(from: repo, matching: matching)
        
        var resultTasks: [HubDownloadTask] = []
        for file in files {
            let task = try await download(repo: repo, fileName: file, to: destinationDir)
            resultTasks.append(task)
        }
        return resultTasks
    }
    
    // 任务控制
    public func pauseTask(url: URL) {
        queue.async {
            guard let task = self.tasks[url.absoluteString] else { return }
            
            if let downloadTask = task.task {
                downloadTask.cancel(byProducingResumeData: { resumeData in
                    self.queue.async {
                        if let resumeData = resumeData {
                            task.resumeData = resumeData
                        }
                        task.status = .suspended
                        self.saveTasksImmediately()
                        // 确保通知 UI 状态变化
                        task.stateChangeHandler?()
                    }
                })
            } else {
                task.status = .suspended
                self.saveTasksImmediately()
                task.stateChangeHandler?()
            }
        }
    }

    public func resumeTask(url: URL) {
        queue.async {
            guard let task = self.tasks[url.absoluteString] else { return }
            if let resumeData = task.resumeData {
                let urlSessionTask = self.session.session.downloadTask(withResumeData: resumeData)
                task.task = urlSessionTask
                self.taskIdentifiers[urlSessionTask.taskIdentifier] = url.absoluteString
                urlSessionTask.resume()
                task.status = .running
            } else if task.status != .running {
                let urlSessionTask = self.session.downloadTask(with: url)
                task.task = urlSessionTask
                self.taskIdentifiers[urlSessionTask.taskIdentifier] = url.absoluteString
                urlSessionTask.resume()
                task.status = .running
            }
            self.saveTasksImmediately()
            task.stateChangeHandler?()
        }
    }

    public func cancelTask(url: URL) {
        queue.async {
            guard let task = self.tasks[url.absoluteString] else { return }

            // 取消正在进行的重试
            self.retryWorkItems[url.absoluteString]?.cancel()
            self.retryWorkItems.removeValue(forKey: url.absoluteString)

            task.cancel()
            self.tasks.removeValue(forKey: url.absoluteString)
            self.saveTasksImmediately()
            task.stateChangeHandler?()
        }
    }

    /// 判断错误是否可重试
    private func isRetryableError(_ error: NSError) -> Bool {
        // 网络相关错误通常可重试
        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorTimedOut,                    // 超时
                 NSURLErrorCannotConnectToHost,         // 无法连接主机
                 NSURLErrorNetworkConnectionLost,        // 网络连接丢失
                 NSURLErrorNotConnectedToInternet,       // 无网络连接
                 NSURLErrorInternationalRoamingOff,      // 漫游关闭
                 NSURLErrorCallIsActive,                 // 电话占用
                 NSURLErrorDataNotAllowed,               // 数据不允许（如蜂窝网络限制）
                 NSURLErrorRequestBodyStreamExhausted:   // 请求体流耗尽
                return true
            default:
                return false
            }
        }
        return false
    }

    /// 重试任务
    private func retryTask(urlString: String) {
        guard let task = tasks[urlString] else { return }

        // 清理重试任务引用
        retryWorkItems.removeValue(forKey: urlString)

        // 尝试使用恢复数据或重新下载
        if let resumeData = task.resumeData {
            let urlSessionTask = session.session.downloadTask(withResumeData: resumeData)
            task.task = urlSessionTask
            taskIdentifiers[urlSessionTask.taskIdentifier] = urlString
            urlSessionTask.resume()
            task.status = .running
            logger.info("Retrying task \(task.fileName) with resume data")
        } else {
            let urlSessionTask = session.downloadTask(with: task.url)
            task.task = urlSessionTask
            taskIdentifiers[urlSessionTask.taskIdentifier] = urlString
            urlSessionTask.resume()
            task.status = .running
            logger.info("Retrying task \(task.fileName) from scratch")
        }

        saveTasksImmediately()
        task.stateChangeHandler?()
    }
}
