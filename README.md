# SwiftHubDownload

[English](README_EN.md) | [中文](README.md)

**SwiftHubDownload** 是一个强大的 Swift 库，用于从 [Hugging Face Hub](https://huggingface.co/) 高效下载模型文件。它基于 `swift-transformers` 构建，集成了先进的下载管理功能，旨在为 iOS/macOS 应用提供稳定、可靠的模型下载体验。

## ✨ 核心特性

*   **🚀 原生后台下载**: 基于 `URLSession` 后台配置，支持应用退到后台甚至被系统挂起后的持续下载。
*   **💾 任务持久化**: 自动保存下载任务状态到本地磁盘，应用重启后自动恢复任务进度。
*   **⏯️ 断点续传**: 支持暂停、恢复和取消下载任务，并在网络中断后自动重试。
*   **📊 实时进度监控**: 提供详细的下载进度回调（已完成字节、总字节、下载速度等）。
*   **🌏 镜像源支持**: 支持自定义 Endpoint（如 `hf-mirror.com`），显著提升国内下载速度。
*   **📦 Snapshot 下载**: 支持一键下载整个模型仓库或通过 Glob 模式匹配特定文件。
*   **📱 SwiftUI 友好**: 易于集成到 SwiftUI 应用中，支持 `ObservableObject` 模式。

## 📦 安装

### Swift Package Manager

在 `Package.swift` 中添加依赖：

```swift
dependencies: [
    .package(url: "https://github.com/hocgin/SwiftHubDownload.git", from: "0.1.0")
]
```

## 🚀 快速开始

### 1. 初始化 Manager

`HubDownloadManager` 是下载的核心管理器，通常作为单例使用。

```swift
import SwiftHubDownload

// 使用默认配置 (默认 Hugging Face 源)
let manager = HubDownloadManager.shared

// 或者自定义配置 (例如使用国内镜像源加速)
let customManager = HubDownloadManager(
    identifier: "com.myapp.download.manager",
    isBackground: true,
    endpoint: "https://hf-mirror.com"
)
```

### 2. 下载单个文件

```swift
let repo = "deepseek-ai/DeepSeek-R1-Distill-Qwen-7B"
let fileName = "config.json"
let downloadDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!.appendingPathComponent("Models")

do {
    let task = try await manager.download(repo: repo, fileName: fileName, to: downloadDir)
    
    // 监听进度
    task.progressHandler = { task in
        let percent = task.progress.fractionCompleted * 100
        print("进度: \(String(format: "%.2f", percent))%")
    }
    
    // 监听完成
    task.completionHandler = { task in
        if task.status == .completed {
            print("下载完成: \(task.destination.path)")
        } else {
            print("下载失败: \(task.status)")
        }
    }
} catch {
    print("启动下载失败: \(error)")
}
```

### 3. 下载整个仓库 (Snapshot)

```swift
// 下载仓库中的所有文件
let tasks = try await manager.downloadSnapshot(
    repo: "deepseek-ai/DeepSeek-R1-Distill-Qwen-7B",
    to: downloadDir
)

// 或者只下载特定文件 (支持 Glob 匹配)
let jsonTasks = try await manager.downloadSnapshot(
    repo: "deepseek-ai/DeepSeek-R1-Distill-Qwen-7B",
    matching: ["*.json", "*.model"],
    to: downloadDir
)
```

### 4. 任务控制

你可以随时暂停、恢复或取消任务。

```swift
// 暂停
task.suspend()

// 恢复
task.resume()

// 取消
task.cancel()
```

### 5. 获取所有任务 (恢复 UI 状态)

在 App 重启后，你可以从 Manager 中获取所有已存在的任务来恢复 UI 状态。

```swift
let allTasks = manager.allTasks
for task in allTasks {
    print("恢复任务: \(task.fileName), 状态: \(task.status)")
    // 重新绑定回调以更新 UI
    task.progressHandler = { ... }
}
```

## 🛠️ CLI 工具

本项目包含一个命令行工具 `SwiftHubDownloadCLI`，可用于测试下载功能或集成到脚本中。

```bash
# 编译并运行 CLI
swift run --disable-sandbox SwiftHubDownloadCLI help

# 下载单个文件
swift run --disable-sandbox SwiftHubDownloadCLI download deepseek-ai/DeepSeek-R1-Distill-Qwen-7B config.json https://hf-mirror.com

# 下载整个仓库
swift run --disable-sandbox SwiftHubDownloadCLI snapshot deepseek-ai/DeepSeek-R1-Distill-Qwen-7B https://hf-mirror.com
```

## 📱 SwiftUI 集成示例

参考 `App/` 目录下的示例代码，了解如何在 SwiftUI 中封装 `ObservableObject` 来管理下载状态。

```swift
class HubDownloadManagerWrapper: ObservableObject {
    @Published var tasks: [DownloadTaskViewModel] = []
    private let manager: HubDownloadManager
    
    init() {
        self.manager = HubDownloadManager(isBackground: true, endpoint: "https://hf-mirror.com")
        // 自动恢复已有任务
        self.tasks = self.manager.allTasks.map { DownloadTaskViewModel(task: $0) }
    }
    
    // ... 封装下载方法
}
```

## 📄 License

MIT License
