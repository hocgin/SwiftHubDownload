import Foundation
import OSLog

internal struct Log {
    private static let subsystem = "com.swifthubdownload"
    
    static let manager = Logger(subsystem: subsystem, category: "Manager")
    static let session = Logger(subsystem: subsystem, category: "Session")
    static let task = Logger(subsystem: subsystem, category: "Task")
    
    static func debug(_ message: String, logger: Logger = manager) {
        logger.debug("\(message, privacy: .public)")
    }
    
    static func info(_ message: String, logger: Logger = manager) {
        logger.info("\(message, privacy: .public)")
    }
    
    static func warning(_ message: String, logger: Logger = manager) {
        logger.warning("⚠️ \(message, privacy: .public)")
    }
    
    static func error(_ message: String, logger: Logger = manager) {
        logger.error("❌ \(message, privacy: .public)")
    }
}
