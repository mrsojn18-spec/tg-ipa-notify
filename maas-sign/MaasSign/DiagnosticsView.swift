import SwiftUI

struct TaskDiagnosticsView: View {
    @ObservedObject private var diagnostics = TaskDiagnostics.shared
    @ObservedObject private var queue = BatchQueue.shared
    @State private var selectedTaskID: String?
    @State private var selectedOtherEvent: TaskStageEvent?
    @State private var copied = false
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section("任务") {
                    if queue.tasks.isEmpty {
                        Text("暂无批量任务；项目、插件和工作区操作也会记录在这里。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(queue.tasks) { task in
                            Button {
                                selectedTaskID = task.id
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(task.name).font(.subheadline)
                                        Text(task.stageText).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }

                Section("其他操作") {
                    let otherEvents = diagnostics.events.filter { event in
                        !queue.tasks.contains { $0.id == event.taskID }
                    }
                    if otherEvents.isEmpty {
                        Text("暂无项目、插件或工作区操作记录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(otherEvents.prefix(50)) { event in
                            Button {
                                selectedOtherEvent = event
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(event.taskName)
                                            .font(.caption.weight(.semibold))
                                        Spacer()
                                        Text(event.at.formatted(date: .omitted, time: .standard))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(event.stage)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if !event.message.isEmpty {
                                        Text(event.message)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let task = queue.tasks.first(where: { $0.id == selectedTaskID }) {
                    Section("阶段记录") {
                        if diagnostics.events(for: task.id).isEmpty {
                            Text("暂无阶段记录，重新执行任务后会生成。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(diagnostics.events(for: task.id)) { event in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(event.stage)
                                            .font(.caption.weight(.semibold))
                                        Spacer()
                                        Text(event.at.formatted(date: .omitted, time: .standard))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    if !event.message.isEmpty {
                                        Text(event.message)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }

                    Section {
                        Button {
                            UIPasteboard.general.string = diagnostics.summary(for: task)
                            copied = true
                        } label: {
                            Label("复制完整诊断", systemImage: "doc.on.doc")
                        }
                        if copied {
                            Text("已复制")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
            .navigationTitle("任务诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) { showClearConfirm = true }
                        .disabled(diagnostics.events.isEmpty)
                }
            }
            .sheet(item: $selectedOtherEvent) { event in
                NavigationStack {
                    Form {
                        LabeledContent("对象", value: event.taskName)
                        LabeledContent("阶段", value: event.stage)
                        LabeledContent("时间", value: event.at.formatted(date: .abbreviated, time: .standard))
                        if !event.message.isEmpty {
                            Section("详情") {
                                Text(event.message)
                                    .font(.caption)
                                    .textSelection(.enabled)
                            }
                        }
                        Section {
                            Button {
                                UIPasteboard.general.string = """
                                MaasSign 操作诊断
                                对象：\(event.taskName)
                                阶段：\(event.stage)
                                时间：\(event.at.formatted(date: .abbreviated, time: .standard))
                                详情：\(event.message)
                                """
                                copied = true
                            } label: {
                                Label("复制这条记录", systemImage: "doc.on.doc")
                            }
                            if copied {
                                Text("已复制")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    .navigationTitle("操作记录")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { selectedOtherEvent = nil }
                        }
                    }
                }
            }
            .alert("清空全部任务诊断？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    diagnostics.clear()
                    selectedTaskID = nil
                    selectedOtherEvent = nil
                }
            } message: {
                Text("只清除本机阶段日志，不影响任务、签名文件或证书。")
            }
        }
    }
}

struct CrashDiagnosticsView: View {
    @ObservedObject private var diagnostics = CrashDiagnostics.shared
    @State private var copied = false
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("崩溃记录只保存在本机，不会自动上传。可复制后发给开发者排查。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        UIPasteboard.general.string = diagnostics.exportText()
                        copied = true
                    } label: {
                        Label("复制全部崩溃报告", systemImage: "doc.on.doc")
                    }
                    .disabled(diagnostics.reports.isEmpty)
                    if copied {
                        Text("已复制")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                if diagnostics.reports.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "暂无崩溃记录",
                            systemImage: "checkmark.shield",
                            description: Text("发生未捕获异常或原生信号中断后，会在这里生成记录。")
                        )
                    }
                } else {
                    ForEach(diagnostics.reports) { report in
                        Section {
                            LabeledContent("时间", value: report.date.formatted(date: .abbreviated, time: .shortened))
                            LabeledContent("版本", value: "\(report.appVersion) (\(report.build))")
                            LabeledContent("系统", value: report.osVersion)
                            LabeledContent("异常", value: report.exception)
                            Text(report.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(report.stack)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("崩溃诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) { showClearConfirm = true }
                        .disabled(diagnostics.reports.isEmpty)
                }
            }
            .alert("清空全部崩溃报告？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) { diagnostics.clear() }
            } message: {
                Text("只删除本机保存的崩溃记录，不影响签名和安装。")
            }
        }
    }
}
