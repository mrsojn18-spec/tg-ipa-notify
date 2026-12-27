import SwiftUI
import UIKit

/// 一条结构化日志：时间、模块、内容。
struct SignLogLine: Identifiable, Hashable {
    let id = UUID()
    let time: Date
    let module: String
    let text: String
}

/// 时间戳签名/安装日志（LCSign 风格）。
@MainActor
final class SignLog: ObservableObject {
    static let shared = SignLog()

    @Published var lines: [SignLogLine] = []
    @Published var title = ""
    @Published var fileName = ""
    @Published var state = ""          // 进行中 / 已完成 / 失败
    @Published var signedFile: URL?
    @Published var show = false
    @Published var startedAt = Date()
    @Published var finishedAt: Date?

    var installAction: (() -> Void)?

    func begin(_ name: String) {
        lines = []
        title = name
        fileName = ""
        state = "进行中"
        signedFile = nil
        installAction = nil
        startedAt = Date()
        finishedAt = nil
        show = true
        log("System", "任务 打包签名")
        log("System", "项目 \(name)")
    }

    func log(_ module: String, _ text: String) {
        lines.append(SignLogLine(time: Date(), module: module, text: text))
        LogStore.append("\(module) \(text)")
    }

    func setFile(_ url: URL) {
        signedFile = url
        fileName = url.lastPathComponent
    }

    func finish(ok: Bool, file: URL? = nil) {
        state = ok ? "已完成" : "失败"
        finishedAt = Date()
        if let file { setFile(file) }
        let elapsed = elapsedText
        log("System", ok ? "全部完成（\(elapsed)）" : "失败（\(elapsed)）")
    }

    var elapsedText: String {
        let end = finishedAt ?? Date()
        let seconds = max(0, Int(end.timeIntervalSince(startedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func plainText() -> String {
        lines.map { "\(Self.lineFormatter.string(from: $0.time)) I \($0.module)  \($0.text)" }
            .joined(separator: "\n")
    }

    static let lineFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}

struct SignLogView: View {
    @ObservedObject private var log = SignLog.shared
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var stateColor: Color {
        switch log.state {
        case "已完成": return .green
        case "失败": return .red
        default: return .blue
        }
    }

    private var stateIcon: String {
        switch log.state {
        case "已完成": return "checkmark.circle.fill"
        case "失败": return "xmark.circle.fill"
        default: return "arrow.triangle.2.circlepath.circle.fill"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                if log.state == "进行中" {
                    ProgressView().padding(.horizontal)
                } else {
                    Rectangle().fill(stateColor).frame(height: 3)
                        .padding(.horizontal)
                }
                logBody
                footer
            }
            .navigationTitle(log.state.isEmpty ? "签名" : log.state)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = log.plainText()
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: stateIcon)
                .font(.title)
                .foregroundStyle(stateColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(log.state.isEmpty ? "进行中" : log.state)
                    .font(.headline)
                Text(log.fileName.isEmpty ? log.title : log.fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            TimelineView(.periodic(from: Date(), by: 1)) { _ in
                Text(log.elapsedText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var logBody: some View {
        ScrollViewReader { proxy in
            // 只做纵向滚动：双向滚动会把每一行挤窄，时间戳会被折成两行。
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(log.lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(SignLog.lineFormatter.string(from: line.time))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                            Text("I")
                                .foregroundStyle(.blue)
                                .fixedSize()
                            Text(line.module)
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .leading)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(line.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("logEnd")
                }
                .padding(12)
            }
            .background(Color(.secondarySystemBackground))
            .onChange(of: log.lines.count) {
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("logEnd", anchor: .bottom)
                }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let file = log.signedFile {
            HStack(spacing: 12) {
                Text(file.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
}
