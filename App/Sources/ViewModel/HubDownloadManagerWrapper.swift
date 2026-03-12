import Foundation
import Combine
import SwiftHubDownload

class HubDownloadManagerWrapper: ObservableObject {
    nonisolated(unsafe) static let shared = HubDownloadManagerWrapper()
    
    private let manager: HubDownloadManager
    @Published var tasks: [DownloadTaskViewModel] = []
    
    init() {
        // 使用 hf-mirror.com 加速
        self.manager = HubDownloadManager(isBackground: true, endpoint: "https://hf-mirror.com")
        
        // 加载已有任务
        self.tasks = self.manager.allTasks.map { DownloadTaskViewModel(task: $0) }
    }
    
    func download(repo: String, fileName: String) {
        Task {
            guard let downloadDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("HubDownloads") else { return }
            try? FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
            
            do {
                let task = try await manager.download(repo: repo, fileName: fileName, to: downloadDir)
                await MainActor.run {
                    let viewModel = DownloadTaskViewModel(task: task)
                    self.tasks.append(viewModel)
                }
            } catch {
                print("Failed to start download: \(error)")
            }
        }
    }
    
    func downloadSnapshot(repo: String) {
        Task {
            guard let downloadDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("HubDownloads") else { return }
            try? FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
            
            do {
                let tasks = try await manager.downloadSnapshot(repo: repo, to: downloadDir)
                await MainActor.run {
                    for task in tasks {
                        let viewModel = DownloadTaskViewModel(task: task)
                        self.tasks.append(viewModel)
                    }
                }
            } catch {
                print("Failed to start snapshot download: \(error)")
            }
        }
    }
}

class DownloadTaskViewModel: ObservableObject, Identifiable {
    let id: UUID = UUID()
    let task: HubDownloadTask
    
    @Published var progress: Double = 0.0
    @Published var status: HubDownloadStatus = .waiting
    @Published var completedUnitCount: Int64 = 0
    @Published var totalUnitCount: Int64 = 0
    
    init(task: HubDownloadTask) {
        self.task = task
        self.status = task.status
        self.completedUnitCount = task.completedUnitCount
        self.totalUnitCount = task.totalUnitCount
        
        task.progressHandler = { [weak self] task in
            DispatchQueue.main.async {
                self?.update(from: task)
            }
        }
        
        task.completionHandler = { [weak self] task in
            DispatchQueue.main.async {
                self?.update(from: task)
            }
        }
    }
    
    func update(from task: HubDownloadTask) {
        self.status = task.status
        self.completedUnitCount = task.completedUnitCount
        self.totalUnitCount = task.totalUnitCount
        if task.totalUnitCount > 0 {
            self.progress = Double(task.completedUnitCount) / Double(task.totalUnitCount)
        }
    }
    
    func pause() {
        task.suspend()
        status = .suspended
    }
    
    func resume() {
        task.resume()
        status = .running
    }
    
    func cancel() {
        task.cancel()
        status = .canceled
    }
}
