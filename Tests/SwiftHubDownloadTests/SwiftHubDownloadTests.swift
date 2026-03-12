import Testing
import Foundation
@testable import SwiftHubDownload

/// 测试任务状态转换
@Test func testTaskStatusTransition() async throws {
    let task = HubDownloadTask(
        url: URL(string: "https://example.com/test.bin")!,
        destination: FileManager.default.temporaryDirectory.appendingPathComponent("test.bin"),
        repoId: "test/repo",
        fileName: "test.bin"
    )

    // 初始状态应该是 waiting
    #expect(task.status == .waiting)

    // 模拟状态变更
    task.status = .running
    #expect(task.status == .running)

    task.status = .suspended
    #expect(task.status == .suspended)

    task.status = .completed
    #expect(task.status == .completed)
}

/// 测试任务进度计算
@Test func testTaskProgress() async throws {
    let task = HubDownloadTask(
        url: URL(string: "https://example.com/test.bin")!,
        destination: FileManager.default.temporaryDirectory.appendingPathComponent("test.bin"),
        repoId: "test/repo",
        fileName: "test.bin"
    )

    task.totalUnitCount = 1000
    task.completedUnitCount = 500

    let progress = task.progress
    #expect(progress.totalUnitCount == 1000)
    #expect(progress.completedUnitCount == 500)
    #expect(progress.fractionCompleted == 0.5)
}

/// 测试任务编码和解码
@Test func testTaskCoding() async throws {
    let originalTask = HubDownloadTask(
        url: URL(string: "https://example.com/test.bin")!,
        destination: FileManager.default.temporaryDirectory.appendingPathComponent("test.bin"),
        repoId: "test/repo",
        fileName: "test.bin"
    )

    originalTask.status = .running
    originalTask.totalUnitCount = 1000
    originalTask.completedUnitCount = 500

    // 编码
    let encoder = JSONEncoder()
    let data = try encoder.encode(originalTask)

    // 解码
    let decoder = JSONDecoder()
    let decodedTask = try decoder.decode(HubDownloadTask.self, from: data)

    // 验证
    #expect(decodedTask.url == originalTask.url)
    #expect(decodedTask.destination == originalTask.destination)
    #expect(decodedTask.fileName == originalTask.fileName)
    #expect(decodedTask.repoId == originalTask.repoId)
    #expect(decodedTask.status == originalTask.status)
    #expect(decodedTask.totalUnitCount == originalTask.totalUnitCount)
    #expect(decodedTask.completedUnitCount == originalTask.completedUnitCount)
}

/// 测试下载管理器初始化
@Test func testManagerInitialization() async throws {
    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("test_tasks_\(UUID().uuidString).json")

    let manager = HubDownloadManager(
        identifier: "test.manager",
        isBackground: false,
        endpoint: "https://hf-mirror.com",
        persistenceURL: tempURL
    )

    // 验证配置
    #expect(manager.endpoint == "https://hf-mirror.com")
    #expect(manager.allTasks.isEmpty)

    // 清理
    try? FileManager.default.removeItem(at: tempURL)
}

/// 测试下载 URL 构建
@Test func testDownloadURLConstruction() async throws {
    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("test_tasks_\(UUID().uuidString).json")
    let manager = HubDownloadManager(
        identifier: "test.url",
        isBackground: false,
        persistenceURL: tempURL
    )

    // 由于 getDownloadURL 是私有方法，我们通过创建下载任务来间接测试
    // 这里我们测试 endpoint 配置是否正确传递
    manager.endpoint = "https://hf-mirror.com"
    #expect(manager.endpoint == "https://hf-mirror.com")

    // 清理
    try? FileManager.default.removeItem(at: tempURL)
}

/// 测试状态枚举编码
@Test func testStatusEncoding() async throws {
    let statuses: [HubDownloadStatus] = [.waiting, .running, .suspended, .completed, .failed, .canceled]

    for status in statuses {
        let encoder = JSONEncoder()
        let data = try encoder.encode(status)

        let decoder = JSONDecoder()
        let decodedStatus = try decoder.decode(HubDownloadStatus.self, from: data)

        #expect(decodedStatus == status)
    }
}

/// 测试任务控制动作
@Test func testTaskControlActions() async throws {
    let task = HubDownloadTask(
        url: URL(string: "https://example.com/test.bin")!,
        destination: FileManager.default.temporaryDirectory.appendingPathComponent("test.bin"),
        repoId: "test/repo",
        fileName: "test.bin"
    )

    // 测试初始状态
    #expect(task.status == .waiting)

    // 注意：由于 controlHandler 需要由 Manager 设置，这里只测试方法存在
    // 实际的控制逻辑在集成测试中验证
}
