import SwiftUI

/// Timestamped signing/install log, LCSign-style sheet.
@MainActor
final class SignLog: ObservableObject {
    static let shared = SignLog()
    @Published var lines: [String] = []
    @Published var title = ""
    @Published var state = ""        // 进行中 / 已完成 / 失败
    @Published var signedFile: URL?
    @Published var show = false
    var installAction: (() -> Void)?
    private var started = Date()

    func begin(_ name: String) {
        lines = []
        title = name
        state = "进行中"
        signedFile = nil
        installAction = nil
        started = Date()
        show = true
        log("System", "任务 打包签名")
        log("System", "项目 \(name)")
    }
    func log(_ module: String, _ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        lines.append("\(f.string(from: Date())) I \(module)  \(text)")
        LogStore.append("\(module) \(text)")
    }
    func finish(ok: Bool, file: URL? = nil) {
        state = ok ? "已完成" : "失败"
        if let file { signedFile = file }
        let elapsed = String(format: "%.1fs", Date().timeIntervalSince(started))
        log("System", ok ? "全部完成（\(elapsed)）" : "失败（\(elapsed)）")
    }
}

struct SignLogView: View {
    @ObservedObject private var log = SignLog.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: log.state == "已完成"
                          ? "checkmark.circle.fill"
                          : log.state == "失败" ? "xmark.circle.fill"
                          : "arrow.triangle.2.circlepath.circle.fill")
                        .font(.title)
                        .foregroundStyle(log.state == "已完成" ? .green
                                         : log.state == "失败" ? .red : .blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(log.state.isEmpty ? "进行中" : log.state)
                            .font(.headline)
                        Text(log.title).font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding()
                if log.state == "进行中" {
                    ProgressView().padding(.horizontal)
                } else {
                    Rectangle().fill(Color.blue).frame(height: 3)
                        .padding(.horizontal)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(log.lines.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .id("logEnd")
                    }
                    .background(Color(.secondarySystemBackground))
                    .onChange(of: log.lines.count) {
                        proxy.scrollTo("logEnd", anchor: .bottom)
                    }
                }
                if let file = log.signedFile {
                    HStack(spacing: 12) {
                        Text(file.lastPathComponent).font(.caption)
                            .foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        ShareLink(item: file) {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        Button {
                            log.installAction?()
                        } label: {
                            Label("安装", systemImage: "arrow.down.app")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                }
            }
            .navigationTitle(log.state.isEmpty ? "签名" : log.state)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: LogStore.url) {
                        Image(systemName: "list.bullet.clipboard")
                    }
                }
            }
        }
    }
}
