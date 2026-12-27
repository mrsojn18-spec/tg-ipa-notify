import Foundation
import UIKit

struct TaskStageEvent: Identifiable, Codable, Equatable {
    var id: String
    var taskID: String
    var taskName: String
    var stage: String
    var message: String
    var at: Date
    var level: String
}

@MainActor
final class TaskDiagnostics: ObservableObject {
    static let shared = TaskDiagnostics()

    @Published private(set) var events: [TaskStageEvent] = []
    @Published var selectedTaskID: String?

    private let storeURL: URL = {
        FileStore.migrateStateIfNeeded()
        return FileStore.state.appendingPathComponent("task-diagnostics.json")
    }()

    init() { load() }

    nonisolated func record(taskID: String, taskName: String, stage: String, message: String = "", level: String = "info") {
        let event = TaskStageEvent(
            id: UUID().uuidString,
            taskID: taskID,
            taskName: taskName,
            stage: stage,
            message: message,
            at: Date(),
            level: level
        )
        Task { @MainActor in
            self.append(event)
        }
    }

    private func append(_ event: TaskStageEvent) {
        events.append(event)
        if events.count > 500 {
            events.removeFirst(events.count - 500)
        }
        save()
    }

    func clear() {
        events.removeAll()
        save()
    }

    func events(for taskID: String) -> [TaskStageEvent] {
        events.filter { $0.taskID == taskID }
    }

    func summary(for task: BatchTask) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines: [String] = []
        lines.append("MaasSign 任务诊断")
        lines.append("任务：\(task.name)")
        lines.append("版本：\(task.version)")
        lines.append("状态：\(task.status.title) / \(task.stageText)")
        if let original = task.originalBundleId {
            lines.append("原 Bundle ID：\(original)")
        }
        if let current = task.bundleId {
            lines.append("当前 Bundle ID：\(current)")
        }
        if let error = task.error, !error.isEmpty {
            lines.append("错误：\(error)")
        }
        lines.append("创建：\(formatter.string(from: task.createdAt))")
        if let finished = task.finishedAt {
            lines.append("结束：\(formatter.string(from: finished))")
        }
        lines.append("")
        lines.append("阶段记录：")
        let taskEvents = events(for: task.id)
        if taskEvents.isEmpty {
            lines.append("暂无阶段记录")
        } else {
            for event in taskEvents {
                lines.append("[\(formatter.string(from: event.at))] \(event.level.uppercased()) \(event.stage) \(event.message)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(events) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([TaskStageEvent].self, from: data) else { return }
        events = decoded
    }
}

struct CrashReport: Identifiable, Codable {
    var id: String
    var date: Date
    var appVersion: String
    var build: String
    var osVersion: String
    var device: String
    var exception: String
    var reason: String
    var stack: String
}

@MainActor
final class CrashDiagnostics: ObservableObject {
    static let shared = CrashDiagnostics()

    @Published private(set) var reports: [CrashReport] = []
    private let storeURL: URL = {
        FileStore.docs.appendingPathComponent("crash-reports.json")
    }()

    init() {
        load()
        installHandlers()
    }

    func clear() {
        reports.removeAll()
        save()
    }

    func exportText() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return reports.map { report in
            """
            MaasSign 崩溃诊断
            时间：\(formatter.string(from: report.date))
            版本：\(report.appVersion) (\(report.build))
            系统：\(report.osVersion)
            设备：\(report.device)
            异常：\(report.exception)
            原因：\(report.reason)
            堆栈：
            \(report.stack)
            """
        }.joined(separator: "\n\n---\n\n")
    }

    private func installHandlers() {
        NSSetUncaughtExceptionHandler { exception in
            let report = CrashReport(
                id: UUID().uuidString,
                date: Date(),
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
                build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown",
                osVersion: UIDevice.current.systemVersion,
                device: UIDevice.current.model,
                exception: exception.name.rawValue,
                reason: exception.reason ?? "unknown",
                stack: exception.callStackSymbols.joined(separator: "\n")
            )
            CrashDiagnostics.persist(report)
        }

        Self.installSignalHandler(SIGABRT, name: "SIGABRT")
        Self.installSignalHandler(SIGSEGV, name: "SIGSEGV")
        Self.installSignalHandler(SIGBUS, name: "SIGBUS")
        Self.installSignalHandler(SIGTRAP, name: "SIGTRAP")
    }

    private static var signalNames: [Int32: String] = [:]

    private static func installSignalHandler(_ signal: Int32, name: String) {
        signalNames[signal] = name
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { receivedSignal in
            let signalName = CrashDiagnostics.signalNames[receivedSignal] ?? "SIG\(receivedSignal)"
            CrashDiagnostics.persistSignal(signalName)
            _ = Darwin.signal(receivedSignal, SIG_DFL)
            raise(receivedSignal)
        }
        sigemptyset(&action.sa_mask)
        action.sa_flags = 0
        sigaction(signal, &action, nil)
    }

    private static func persistSignal(_ name: String) {
        let report = CrashReport(
            id: UUID().uuidString,
            date: Date(),
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown",
            osVersion: UIDevice.current.systemVersion,
            device: UIDevice.current.model,
            exception: name,
            reason: "原生信号中断",
            stack: Thread.callStackSymbols.joined(separator: "\n")
        )
        persist(report)
    }

    private static func persist(_ report: CrashReport) {
        let url = FileStore.docs.appendingPathComponent("crash-reports.json")
        var reports: [CrashReport] = []
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([CrashReport].self, from: data) {
            reports = decoded
        }
        reports.append(report)
        if reports.count > 20 { reports.removeFirst(reports.count - 20) }
        if let data = try? JSONEncoder().encode(reports) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(reports) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([CrashReport].self, from: data) else { return }
        reports = decoded
    }
}
