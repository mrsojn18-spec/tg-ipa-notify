import SwiftUI
import UniformTypeIdentifiers

struct PluginManagerView: View {
    @ObservedObject private var manager = PluginManager.shared
    @State private var showPicker = false
    @State private var selected: PluginItem?
    @State private var message = ""
    @State private var pendingDelete: PluginItem?

    var body: some View {
        List {
            Section {
                Text("启用的插件会按当前顺序注入。依赖缺失或架构不匹配只做提示，不会自动停用；请确认目标 App 支持后再签名。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    showPicker = true
                } label: {
                    Label("导入 dylib", systemImage: "plus.circle.fill")
                }
                Button {
                    manager.refreshMetadata()
                    message = "已重新读取依赖和架构信息"
                    TaskDiagnostics.shared.record(
                        taskID: "plugins",
                        taskName: "全局插件",
                        stage: "重新检测",
                        message: "已刷新 \(manager.plugins.count) 个插件的依赖和架构"
                    )
                } label: {
                    Label("重新检测依赖", systemImage: "arrow.clockwise")
                }
            }

            if manager.plugins.isEmpty {
                Section {
                    ContentUnavailableView(
                        "暂无插件",
                        systemImage: "puzzlepiece.extension",
                        description: Text("导入 dylib 后，可在这里启用、排序和检查依赖。")
                    )
                }
            } else {
                Section("启用顺序（\(manager.enabledPlugins.count) 个）") {
                    ForEach(manager.enabledPlugins) { plugin in
                        PluginRow(
                            plugin: plugin,
                            issueCount: manager.dependencyIssues(for: plugin).count,
                            architectureMismatch: manager.architectureMismatches(for: "arm64").contains(plugin),
                            onToggle: {
                                manager.toggle(plugin)
                                TaskDiagnostics.shared.record(
                                    taskID: "plugins",
                                    taskName: "全局插件",
                                    stage: plugin.enabled ? "停用插件" : "启用插件",
                                    message: plugin.fileName
                                )
                            },
                            onSelect: { selected = plugin }
                        )
                    }
                    .onMove { source, destination in
                        manager.move(from: source, to: destination)
                        TaskDiagnostics.shared.record(
                            taskID: "plugins",
                            taskName: "全局插件",
                            stage: "调整顺序",
                            message: "新顺序：\(manager.enabledPlugins.map(\.fileName).joined(separator: ", "))"
                        )
                    }
                }

                Section("未启用（\(manager.plugins.count - manager.enabledPlugins.count) 个）") {
                    ForEach(manager.plugins.filter { !$0.enabled }) { plugin in
                        PluginRow(
                            plugin: plugin,
                            issueCount: manager.dependencyIssues(for: plugin).count,
                            architectureMismatch: false,
                            onToggle: {
                                manager.toggle(plugin)
                                TaskDiagnostics.shared.record(
                                    taskID: "plugins",
                                    taskName: "全局插件",
                                    stage: plugin.enabled ? "停用插件" : "启用插件",
                                    message: plugin.fileName
                                )
                            },
                            onSelect: { selected = plugin }
                        )
                    }
                }
            }

            if !message.isEmpty {
                Section {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("插件管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditButton()
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker { urls in
                manager.importFiles(urls)
                TaskDiagnostics.shared.record(
                    taskID: "plugins",
                    taskName: "全局插件",
                    stage: "导入插件",
                    message: urls.map(\.lastPathComponent).joined(separator: ", ")
                )
            }
        }
        .sheet(item: $selected) { plugin in
            PluginDetailView(plugin: plugin) {
                pendingDelete = plugin
            }
        }
        .confirmationDialog(
            "删除插件？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除文件", role: .destructive) {
                if let pendingDelete {
                    TaskDiagnostics.shared.record(
                        taskID: "plugins",
                        taskName: "全局插件",
                        stage: "删除插件",
                        message: pendingDelete.fileName
                    )
                    manager.remove(pendingDelete)
                    selected = nil
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            if let pendingDelete {
                Text("将删除 \(pendingDelete.fileName)，并从插件列表移除。")
            }
        }
    }
}

private struct PluginRow: View {
    let plugin: PluginItem
    let issueCount: Int
    let architectureMismatch: Bool
    let onToggle: () -> Void
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension.fill")
                .foregroundStyle(plugin.enabled ? .blue : .secondary)
                .frame(width: 28)
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(plugin.fileName)
                        .font(.subheadline)
                        .foregroundStyle(plugin.enabled ? .primary : .secondary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(plugin.architecture.isEmpty ? "架构未知" : plugin.architecture)
                        Text(formatSize(plugin.size))
                        if issueCount > 0 {
                            Text("\(issueCount) 个依赖缺失")
                                .foregroundStyle(.orange)
                        }
                        if architectureMismatch {
                            Text("架构可能不匹配")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Toggle("", isOn: Binding(
                get: { plugin.enabled },
                set: { _ in onToggle() }
            ))
            .labelsHidden()
        }
        .contentShape(Rectangle())
    }

    private func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct PluginDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = PluginManager.shared
    let plugin: PluginItem
    var onDelete: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("文件") {
                    LabeledContent("名称", value: plugin.fileName)
                    LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: plugin.size, countStyle: .file))
                    LabeledContent("架构", value: plugin.architecture.isEmpty ? "未知" : plugin.architecture)
                    LabeledContent("导入时间", value: DateFormatter.localizedString(from: plugin.importedAt, dateStyle: .medium, timeStyle: .short))
                }

                Section("依赖") {
                    if plugin.dependencies.isEmpty {
                        Text("未读取到额外动态库依赖。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(plugin.dependencies, id: \.self) { dependency in
                            HStack {
                                Text(dependency)
                                    .font(.caption.monospaced())
                                    .lineLimit(2)
                                Spacer()
                                if manager.dependencyIssues(for: plugin).contains(dependency) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        onDelete()
                        dismiss()
                    } label: {
                        Label("删除插件文件", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("插件详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
