import Foundation
import OSLog

/// 封装 URLSession 并处理代理
public final class HubDownloadSession: NSObject, @unchecked Sendable {
    private let logger = Logger(subsystem: "com.swifthubdownload", category: "Session")
    public let configuration: URLSessionConfiguration
    public private(set) var session: URLSession!
    
    // 代理回调转发
    internal var didFinishDownloadingHandler: ((URLSession, URLSessionDownloadTask, URL) -> Void)?
    internal var didWriteDataHandler: ((URLSession, URLSessionDownloadTask, Int64, Int64, Int64) -> Void)?
    internal var didCompleteWithErrorHandler: ((URLSession, URLSessionTask, Error?) -> Void)?
    internal var backgroundCompletionHandler: (() -> Void)?
    
    public init(identifier: String? = nil, isBackground: Bool = true) {
        if isBackground, let identifier = identifier {
            self.configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        } else {
            self.configuration = URLSessionConfiguration.default
        }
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
        didCompleteWithErrorHandler?(session, task, error)
    }
    
    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        logger.info("Background session finished events")
        DispatchQueue.main.async {
            // 这里应该调用 App Delegate 的 completionHandler，但在 Framework 内部我们无法直接获取
            // 实际上这个通常由使用方处理，或者通过通知/回调暴露出去
        }
    }
}
