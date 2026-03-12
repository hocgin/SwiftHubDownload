import Foundation
import Darwin
import SwiftHubDownload

@main
struct SwiftHubDownloadCLI {
    static func main() async {
        let args = CommandLine.arguments
        
        guard args.count > 1 else {
            printUsage()
            return
        }
        
        let command = args[1]
        
        switch command {
        case "download":
            await handleDownload(args: args)
        case "snapshot":
            await handleSnapshot(args: args)
        case "help":
            printUsage()
        default:
            print("❌ 未知命令: \(command)")
            printUsage()
        }
    }
    
    static func printUsage() {
        print("""
        用法:
          SwiftHubDownloadCLI download <repo_id> <filename> [endpoint]
          SwiftHubDownloadCLI snapshot <repo_id> [endpoint]
          SwiftHubDownloadCLI help
        
        示例:
          SwiftHubDownloadCLI download deepseek-ai/DeepSeek-R1-Distill-Qwen-7B config.json https://hf-mirror.com
        """)
    }
    
    static func handleDownload(args: [String]) async {
        guard args.count >= 4 else {
            print("❌ 参数不足")
            printUsage()
            return
        }
        
        let repo = args[2]
        let fileName = args[3]
        let endpoint = args.count > 4 ? args[4] : nil
        
        let downloadDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("HubDownloads")
        try? FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        
        print("🚀 开始下载 \(fileName) 到 \(downloadDir.path)")
        if let endpoint = endpoint {
            print("🔗 使用 Endpoint: \(endpoint)")
        }
        
        // CLI 模式下，默认将任务文件保存在当前目录，避免访问 Documents 权限问题
        let persistenceURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("swifthubdownload_tasks.json")
        let manager = HubDownloadManager(isBackground: false, endpoint: endpoint, persistenceURL: persistenceURL)
        
        do {
            let task = try await manager.download(repo: repo, fileName: fileName, to: downloadDir)
            await watchTask(task)
        } catch {
            print("❌ 发生错误: \(error)")
            exit(1)
        }
    }
    
    static func handleSnapshot(args: [String]) async {
        guard args.count >= 3 else {
            print("❌ 参数不足")
            printUsage()
            return
        }
        
        let repo = args[2]
        let endpoint = args.count > 3 ? args[3] : nil
        
        let downloadDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("HubDownloads")
        try? FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        
        print("🚀 开始下载 Snapshot \(repo) 到 \(downloadDir.path)")
        if let endpoint = endpoint {
            print("🔗 使用 Endpoint: \(endpoint)")
        }
        
        // CLI 模式下，默认将任务文件保存在当前目录，避免访问 Documents 权限问题
        let persistenceURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("swifthubdownload_tasks.json")
        let manager = HubDownloadManager(isBackground: false, endpoint: endpoint, persistenceURL: persistenceURL)
        
        do {
            let tasks = try await manager.downloadSnapshot(repo: repo, to: downloadDir)
            print("📦 共有 \(tasks.count) 个文件需要下载")
            
            for task in tasks {
                print("📄 正在下载: \(task.fileName)")
                await watchTask(task)
            }
            print("✅ Snapshot 下载完成")
        } catch {
            print("❌ 发生错误: \(error)")
            exit(1)
        }
    }
    
    static func watchTask(_ task: HubDownloadTask) async {
        task.progressHandler = { task in
            let percent = task.totalUnitCount > 0 ? Double(task.completedUnitCount) / Double(task.totalUnitCount) * 100 : 0
            print(String(format: "\r⏳ Progress: %.2f%% (%lld/%lld)", percent, task.completedUnitCount, task.totalUnitCount), terminator: "")
            fflush(stdout)
        }
        
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            task.completionHandler = { task in
                print("") // 换行
                if task.status == .completed {
                    print("✅ 下载完成: \(task.destination.path)")
                } else {
                    print("❌ 下载失败: \(task.status)")
                }
                continuation.resume()
            }
        }
    }
}
