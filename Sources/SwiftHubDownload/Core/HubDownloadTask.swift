import Foundation
import Hub

/// 下载任务状态
public enum HubDownloadStatus: String, Codable {
    case waiting
    case running
    case suspended
    case completed
    case failed
    case canceled
}

/// 下载任务协议
public protocol HubDownloadTaskProtocol: AnyObject {
    var url: URL { get }
    var destination: URL { get }
    var fileName: String { get }
    var status: HubDownloadStatus { get }
    var progress: Progress { get }
    
    func start()
    func suspend()
    func cancel()
    func resume()
}

/// 模型下载任务
/// 支持断点续传、状态恢复、进度追踪等功能
public class HubDownloadTask: HubDownloadTaskProtocol, @unchecked Sendable, Codable {
    public let url: URL
    public let destination: URL
    public let fileName: String
    public let repoId: String

    public internal(set) var status: HubDownloadStatus = .waiting
    public var totalUnitCount: Int64 = 0
    public var completedUnitCount: Int64 = 0

    // 重试相关
    internal var retryCount: Int = 0
    internal var lastError: Error?

    // 错误信息（用于 UI 显示）
    public internal(set) var errorMessage: String?
    
    public var progress: Progress {
        let p = Progress(totalUnitCount: totalUnitCount)
        p.completedUnitCount = completedUnitCount
        return p
    }
    
    // 回调 (不持久化)
    public var progressHandler: ((HubDownloadTask) -> Void)?
    public var completionHandler: ((HubDownloadTask) -> Void)?
    
    // 内部控制回调
    public var controlHandler: ((ControlAction) -> Void)?
    public var stateChangeHandler: (() -> Void)?
    
    public enum ControlAction {
        case resume
        case suspend
        case cancel
    }
    
    internal var task: URLSessionDownloadTask?
    internal var resumeData: Data?
    
    enum CodingKeys: String, CodingKey {
        case url, destination, fileName, repoId, status, totalUnitCount, completedUnitCount, resumeData, retryCount
    }
    
    public init(url: URL, destination: URL, repoId: String, fileName: String? = nil) {
        self.url = url
        self.destination = destination
        self.repoId = repoId
        self.fileName = fileName ?? url.lastPathComponent
    }
    
    public func start() {
        controlHandler?(.resume)
    }
    
    public func suspend() {
        // 状态更新由 Manager 处理
        // task?.suspend() // Manager 会处理
        controlHandler?(.suspend)
    }
    
    public func cancel() {
        // 状态更新由 Manager 处理
        // task?.cancel() // Manager 会处理
        controlHandler?(.cancel)
    }
    
    public func resume() {
        // 状态更新由 Manager 处理
        controlHandler?(.resume)
    }
}
