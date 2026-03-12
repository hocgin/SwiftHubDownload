import Testing
import Foundation
@testable import SwiftHubDownload

@Suite("HubDownloadTaskTests")
struct HubDownloadTaskTests {
    
    @Test("Task Initialization")
    func testTaskInitialization() {
        let url = URL(string: "https://example.com/file.txt")!
        let destination = URL(fileURLWithPath: "/tmp/file.txt")
        let repoId = "test/repo"
        let task = HubDownloadTask(url: url, destination: destination, repoId: repoId)
        
        #expect(task.url == url)
        #expect(task.destination == destination)
        #expect(task.repoId == repoId)
        #expect(task.fileName == "file.txt")
        #expect(task.status == .waiting)
        #expect(task.progress.totalUnitCount == 0)
    }
    
    @Test("Task State Transitions")
    func testTaskStateTransitions() {
        let url = URL(string: "https://example.com/file.txt")!
        let destination = URL(fileURLWithPath: "/tmp/file.txt")
        let task = HubDownloadTask(url: url, destination: destination, repoId: "test/repo")
        
        var resumeCalled = false
        var suspendCalled = false
        var cancelCalled = false
        
        task.controlHandler = { action in
            switch action {
            case .resume: resumeCalled = true
            case .suspend: suspendCalled = true
            case .cancel: cancelCalled = true
            }
        }
        
        task.start()
        #expect(resumeCalled)
        
        task.suspend()
        #expect(suspendCalled)
        
        task.resume()
        #expect(resumeCalled) // Called again
        
        task.cancel()
        #expect(cancelCalled)
    }
}
