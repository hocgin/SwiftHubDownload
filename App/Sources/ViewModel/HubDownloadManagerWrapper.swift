import Foundation
import Combine
import SwiftHubDownload
import OSLog

let wrapperLogger = Logger(subsystem: "com.swifthubdownload", category: "Wrapper")

/// HubDownloadManager 的 SwiftUI 包装器
/// 使用 MainActor 确保线程安全
@MainActor
class HubDownloadManagerWrapper: ObservableObject {
    static let shared = HubDownloadManagerWrapper()

    private let manager: HubDownloadManager
    @Published var tasks: [DownloadTaskViewModel] = []
    @Published var errorMessage: String?

    // 存储活跃的下载任务，用于取消
    private var activeDownloadTasks: [String: Task<Void, Never>] = [:]
    
    private init() {
        // 使用 hf-mirror.com 加速
        // 注意：禁用后台下载以避免 iOS 模拟器中的跨容器文件访问问题
        // 如果需要后台下载，需要在 AppDelegate 中实现 handleEventsForBackgroundURLSession
        self.manager = HubDownloadManager(isBackground: false, endpoint: "https://hf-mirror.com")

        // 加载已有任务
        self.tasks = self.manager.allTasks.map { DownloadTaskViewModel(task: $0) }
    }

    /// 下载单个文件
    /// - Parameters:
    ///   - repo: 仓库 ID，如 "deepseek-ai/DeepSeek-R1-Distill-Qwen-7B"
    ///   - fileName: 文件名
    func download(repo: String, fileName: String) {
        let taskKey = "\(repo)/\(fileName)"

        // 取消之前的任务（如果有）
        activeDownloadTasks[taskKey]?.cancel()

        let downloadTask = Task { @MainActor in
            guard let downloadDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("HubDownloads") else {
                errorMessage = "无法获取文档目录"
                return
 }

            do {
                try FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
                let hubTask = try await manager.download(repo: repo, fileName: fileName, to: downloadDir)

                // 检查任务是否已取消
                guard !Task.isCancelled else {
                    wrapperLogger.info("Download task was cancelled: \(taskKey)")
                    return
                }

                // 检查是否已存在相同任务
                if !tasks.contains(where: { $0.task.url == hubTask.url }) {
                    let viewModel = DownloadTaskViewModel(task: hubTask)
                    self.tasks.append(viewModel)
                }
            } catch {
                wrapperLogger.error("Failed to start download: \(error.localizedDescription)")
                errorMessage = "下载失败: \(error.localizedDescription)"
            }

            // 清理完成的任务
            activeDownloadTasks.removeValue(forKey: taskKey)
        }

        activeDownloadTasks[taskKey] = downloadTask
    }
    
    /// 下载整个仓库快照
    /// - Parameter repo: 仓库 ID
    func downloadSnapshot(repo: String) {
        let taskKey = "\(repo)/snapshot"

        // 取消之前的任务（如果有）
        activeDownloadTasks[taskKey]?.cancel()

        let downloadTask = Task { @MainActor in
            guard let downloadDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("HubDownloads") else {
                errorMessage = "无法获取文档目录"
                return
            }

            do {
                try FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
                let hubTasks = try await manager.downloadSnapshot(repo: repo, to: downloadDir)

                // 检查任务是否已取消
                guard !Task.isCancelled else {
                    wrapperLogger.info("Snapshot download was cancelled: \(taskKey)")
                    return
                }

                // 添加新任务（去重）
                for hubTask in hubTasks {
                    if !tasks.contains(where: { $0.task.url == hubTask.url }) {
                        let viewModel = DownloadTaskViewModel(task: hubTask)
                        self.tasks.append(viewModel)
                    }
                }
            } catch {
                wrapperLogger.error("Failed to start snapshot download: \(error.localizedDescription)")
                errorMessage = "快照下载失败: \(error.localizedDescription)"
            }

            // 清理完成的任务
            activeDownloadTasks.removeValue(forKey: taskKey)
        }

        activeDownloadTasks[taskKey] = downloadTask
    }

    /// 取消所有进行中的下载
    func cancelAllDownloads() {
        activeDownloadTasks.values.forEach { $0.cancel() }
        activeDownloadTasks.removeAll()
    }

    /// 清除错误消息
    func clearError() {
        errorMessage = nil
    }
}

/// 下载任务的 ViewModel
/// 使用 @MainActor 确保所有 UI 更新在主线程
@MainActor
class DownloadTaskViewModel: ObservableObject, Identifiable {
    let id: UUID = UUID()
    let task: HubDownloadTask

    @Published var progress: Double = 0.0
    @Published var status: HubDownloadStatus = .waiting
    @Published var completedUnitCount: Int64 = 0
    @Published var totalUnitCount: Int64 = 0
    @Published var errorMessage: String?

    init(task: HubDownloadTask) {
        self.task = task
        self.status = task.status
        self.completedUnitCount = task.completedUnitCount
        self.totalUnitCount = task.totalUnitCount
        self.errorMessage = task.errorMessage

        // 使用 [weak self, weak task] 避免循环引用
        task.progressHandler = { [weak self, weak task] task in
            Task { @MainActor in
                self?.update(from: task)
            }
        }

        task.completionHandler = { [weak self, weak task] task in
            Task { @MainActor in
                self?.update(from: task)
            }
        }

        task.stateChangeHandler = { [weak self, weak task] in
            Task { @MainActor in
                guard let self = self, let task = task else { return }
                self.update(from: task)
            }
        }
    }

    /// 处理状态更新（来自底层任务）
    func update(from task: HubDownloadTask) {
        // 只有当状态真正改变时才更新（避免覆盖乐观更新）
        if task.status != self.status {
            self.status = task.status
        }
        self.completedUnitCount = task.completedUnitCount
        self.totalUnitCount = task.totalUnitCount
        self.errorMessage = task.errorMessage
        if task.totalUnitCount > 0 {
            self.progress = Double(task.completedUnitCount) / Double(task.totalUnitCount)
        }
    }

    /// 暂停下载任务
    func pause() {
        // 乐观更新：立即更新 UI 状态，提供即时反馈
        status = .suspended
        task.suspend()
        // 最终状态由回调确认，防止状态不一致
    }

    /// 恢复下载任务
    func resume() {
        // 对于失败或取消的任务，使用 controlHandler 触发重新下载
        if task.status == .failed || task.status == .canceled {
            // 乐观更新：立即更新 UI 状态，提供即时反馈
            status = .running
            errorMessage = nil // 清除错误消息
            // 清除可能存在的恢复数据，强制重新下载
            task.controlHandler?(.resume)
        } else {
            // 对于暂停的任务，正常恢复
            status = .running
            task.resume()
        }
    }

    /// 取消下载任务
    func cancel() {
        // 乐观更新：立即更新 UI 状态，提供即时反馈
        let originalStatus = status
        status = .canceled
        task.cancel()

        // 如果取消失败（比如任务已经完成），恢复原状态
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if self?.status == .canceled && self?.task.status != .canceled {
                self?.status = originalStatus
            }
        }
    }

    /// 重试失败的任务
    func retry() {
        guard task.status == .failed || task.status == .canceled else { return }
        status = .running
        task.resume()
    }

}
