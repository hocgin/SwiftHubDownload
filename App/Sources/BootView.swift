import SwiftUI
import SwiftHubDownload

struct BootView: View {
    @StateObject private var managerWrapper = HubDownloadManagerWrapper.shared
    @State private var repoId: String = "deepseek-ai/DeepSeek-R1-Distill-Qwen-7B"
    @State private var fileName: String = "config.json"

    var body: some View {
        VStack(spacing: 20) {
            Text("SwiftHubDownload Demo")
                .font(.title)
                .padding(.top)

            // 显示错误信息（如果有）
            if let errorMessage = managerWrapper.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(.red)
                    Spacer()
                    Button("清除") {
                        managerWrapper.clearError()
                    }
                    .font(.caption)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.1))
                .cornerRadius(8)
                .padding(.horizontal)
            }
            
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Repo ID:")
                    TextField("Repo ID", text: $repoId)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                }
                
                HStack {
                    Text("File Name:")
                    TextField("File Name", text: $fileName)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                }
                
                HStack {
                    Button("下载文件") {
                        managerWrapper.download(repo: repoId, fileName: fileName)
                    }
                    .buttonStyle(.borderedProminent)
                    
                    Button("下载 Snapshot") {
                        managerWrapper.downloadSnapshot(repo: repoId)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding()
            
            List {
                ForEach(managerWrapper.tasks) { taskVM in
                    DownloadTaskRow(viewModel: taskVM)
                }
            }
            
            Spacer()
        }
    }
}

struct DownloadTaskRow: View {
    @ObservedObject var viewModel: DownloadTaskViewModel
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(viewModel.task.fileName)
                    .font(.headline)
                Spacer()
                Text(viewModel.status.rawValue)
                    .font(.caption)
                    .foregroundColor(statusColor(viewModel.status))
            }

            ProgressView(value: viewModel.progress)

            // 显示错误消息
            if let errorMessage = viewModel.errorMessage, viewModel.status == .failed {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                        .font(.caption)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(.red)
                        .lineLimit(2)
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(Color.red.opacity(0.1))
                .cornerRadius(6)
            }

            HStack {
                Text(formatBytes(viewModel.completedUnitCount) + " / " + formatBytes(viewModel.totalUnitCount))
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Spacer()

                if viewModel.status == .running {
                    Button(action: { viewModel.pause() }) {
                        Image(systemName: "pause.circle.fill")
                            .font(.title2)
                    }
                } else if viewModel.status == .suspended || viewModel.status == .waiting {
                    Button(action: { viewModel.resume() }) {
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                    }
                } else if viewModel.status == .failed || viewModel.status == .canceled {
                    // 失败或取消的任务显示重试按钮
                    Button(action: { viewModel.resume() }) {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .foregroundColor(.orange)
                            .font(.title2)
                    }
                }

                Button(action: { viewModel.cancel() }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.red)
                        .font(.title2)
                }
            }
            .buttonStyle(BorderlessButtonStyle())
        }
        .padding(.vertical, 4)
    }
    
    func statusColor(_ status: HubDownloadStatus) -> Color {
        switch status {
        case .running: return .blue
        case .completed: return .green
        case .failed: return .red
        case .suspended: return .orange
        default: return .gray
        }
    }
    
    func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB, .useBytes]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

#Preview {
    BootView()
}
