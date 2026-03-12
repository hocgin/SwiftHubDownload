import Foundation
import OSLog

/// 封装 URLSession 并处理代理
/// 提供下载任务的会话管理和回调转发
public final class HubDownloadSession: NSObject, @unchecked Sendable {
    private let logger = Logger(subsystem: "com.swifthubdownload", category: "Session")
    public let configuration: URLSessionConfiguration
    public private(set) var session: URLSession!

    // 代理回调转发
    internal var didFinishDownloadingHandler: ((URLSession, URLSessionDownloadTask, URL) -> Void)?
    internal var didWriteDataHandler: ((URLSession, URLSessionDownloadTask, Int64, Int64, Int64) -> Void)?
    internal var didCompleteHandler: ((URLSession, URLSessionTask, Error?) -> Void)?

    // 暴露给外部（如 AppDelegate）设置的后台完成回调
    public var backgroundCompletionHandler: (() -> Void)?

    /// 初始化下载会话
    /// - Parameters:
    ///   - identifier: 后台会话标识符
    ///   - isBackground: 是否为后台会话
    public init(identifier: String? = nil, isBackground: Bool = true) {
        // 创建配置
        let config: URLSessionConfiguration
        if isBackground, let identifier = identifier {
            config = URLSessionConfiguration.background(withIdentifier: identifier)
        } else {
            config = URLSessionConfiguration.default
        }

        // 配置会话参数
        // 请求超时时间（秒）
        config.timeoutIntervalForRequest = 60

        // 资源超时时间（秒）- 24小时，适用于大文件下载
        config.timeoutIntervalForResource = 86400

        // 等待网络连接
        config.waitsForConnectivity = true

        // 每个主机的最大并发连接数
        config.httpMaximumConnectionsPerHost = 4

        // 允许蜂窝网络下载
        config.allowsCellularAccess = true

        // 禁用请求缓存，使用 ETag/Last-Modified
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData

        // 后台会话额外配置
        if config.identifier != nil {
            // 后台会话共享
            config.sharedContainerIdentifier = "group.com.swifthubdownload"
        }

        self.configuration = config
        super.init()
        self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }
    
    public func downloadTask(with url: URL) -> URLSessionDownloadTask {
        return session.downloadTask(with: url)
    }
}

extension HubDownloadSession: URLSessionDownloadDelegate {
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        logger.info("Download finished: \(location.path, privacy: .public)")
        didFinishDownloadingHandler?(session, downloadTask, location)
    }
    
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        didWriteDataHandler?(session, downloadTask, bytesWritten, totalBytesWritten, totalBytesExpectedToWrite)
    }
    
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            logger.error("Task failed: \(error.localizedDescription, privacy: .public)")
        } else {
            logger.info("Task completed successfully")
        }
        didCompleteHandler?(session, task, error)
    }
    
    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        logger.info("Background session finished events")
        DispatchQueue.main.async {
            self.backgroundCompletionHandler?()
            self.backgroundCompletionHandler = nil
        }
    }
}
