import Foundation
import Hub
import OSLog

let logger = Logger(subsystem: "com.swifthubdownload", category: "Manager")

/// 模型下载管理器 (单例)
public class HubDownloadManager: NSObject, @unchecked Sendable {
    public static let shared = HubDownloadManager()
    
    private let queue = DispatchQueue(label: "com.swifthubdownload.manager.queue")
    private var tasks: [String: HubDownloadTask] = [:] // key is URL.absoluteString
    private var taskIdentifiers: [Int: String] = [:] // key is taskIdentifier, value is URL.absoluteString
    private let session: HubDownloadSession
    private let persistenceURL: URL
    public var endpoint: String?
    
    public var allTasks: [HubDownloadTask] {
        return queue.sync {
            Array(tasks.values)
        }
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
                self.saveTasks()
            }
        }
        
        session.didFinishDownloadingHandler = { [weak self] _, downloadTask, location in
            guard let self = self else { return }
            
            self.queue.async {
                guard let urlString = self.taskIdentifiers[downloadTask.taskIdentifier],
                      let task = self.tasks[urlString] else { return }
                
                do {
                    if FileManager.default.fileExists(atPath: task.destination.path) {
                        try FileManager.default.removeItem(at: task.destination)
                    }
                    try FileManager.default.createDirectory(at: task.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: location, to: task.destination)
                    task.status = .completed
                    task.completionHandler?(task)
                    self.saveTasks()
                } catch {
                    task.status = .failed
                    task.completionHandler?(task)
                    self.saveTasks()
                }
            }
        }
        
        session.didCompleteWithErrorHandler = { [weak self] _, task, error in
            guard let self = self, let downloadTask = task as? URLSessionDownloadTask else { return }
            
            self.queue.async {
                guard let urlString = self.taskIdentifiers[downloadTask.taskIdentifier],
                      let task = self.tasks[urlString] else { return }
                
                if let error = error {
                    logger.warning("error = \(error)")
                    let nsError = error as NSError
                    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                        // Task was cancelled, maybe we have resume data
                        if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                            task.resumeData = resumeData
                            task.status = .suspended
                        } else {
                            task.status = .canceled
                        }
                    } else {
                        task.status = .failed
                    }
                    task.completionHandler?(task)
                    self.saveTasks()
                } else {
                    // 任务成功完成
                    // 注意：对于下载任务，主要逻辑（文件移动、状态更新）已在 didFinishDownloadingHandler 中处理
                    logger.info("Task \(task.fileName) session completed successfully")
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
    
    private func saveTasks() {
        // queue.async 内部调用 saveTasks，不需要再次 dispatch，除非外部调用
        // 但 saveTasks 主要是私有调用，外部调用都在 queue.sync/async 中
        // 假设 saveTasks 总是在 queue 中调用
        do {
            let data = try JSONEncoder().encode(Array(tasks.values))
            try data.write(to: persistenceURL)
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
    public func download(repo: String, revision: String = "main", fileName: String, to destinationDir: URL) async throws -> HubDownloadTask {
        let downloadURL = getDownloadURL(
            repo: repo,
            fileName: fileName,
            revision: revision
        )
        let destination = destinationDir.appendingPathComponent(fileName)
        
        return try queue.sync {
            if let existingTask = tasks[downloadURL.absoluteString] {
                // 如果任务正在运行且确实关联了 session task
                if existingTask.status == .running,
                   let urlTask = existingTask.task,
                   urlTask.state == .running {
                    return existingTask
                }
                if let resumeData = existingTask.resumeData {
                    let urlSessionTask = session.session.downloadTask(withResumeData: resumeData)
                    existingTask.task = urlSessionTask
                    taskIdentifiers[urlSessionTask.taskIdentifier] = downloadURL.absoluteString
                    urlSessionTask.resume()
                    existingTask.status = .running
                    saveTasks()
                    return existingTask
                }
            }
            
            let task = HubDownloadTask(url: downloadURL, destination: destination, repoId: repo, fileName: fileName)
            bindControlHandler(for: task)
            let urlSessionTask = session.downloadTask(with: downloadURL)
            task.task = urlSessionTask
            tasks[downloadURL.absoluteString] = task
            taskIdentifiers[urlSessionTask.taskIdentifier] = downloadURL.absoluteString
            
            urlSessionTask.resume()
            task.status = .running
            saveTasks()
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
            task.suspend()
            self.saveTasks()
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
            self.saveTasks()
        }
    }
    
    public func cancelTask(url: URL) {
        queue.async {
            guard let task = self.tasks[url.absoluteString] else { return }
            task.cancel()
            self.tasks.removeValue(forKey: url.absoluteString)
            self.saveTasks()
        }
    }
}
