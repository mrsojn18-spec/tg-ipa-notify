import SwiftUI

struct WorkspaceView: View {
    @ObservedObject private var queue = BatchQueue.shared
    @ObservedObject private var pluginManager = PluginManager.shared
    @StateObject private var cert = CertStore()
    @State private var projects = ProjectStore.list()
    @State private var showClearConfirm = false
    @State private var pendingDelete: ProjectMeta?
    @State private var message = ""
    @State private var importing = false

    var body: some View {
        List {
            Section("工作区") {
                LabeledContent("项目工作目录", value: "\(projects.count) 个")
                LabeledContent("批量任务", value: "\(queue.tasks.count) 条")
                LabeledContent("已签名文件", value: "\(SignedLibrary.shared.records.count) 个")
                LabeledContent("全局插件", value: "\(pluginManager.enabledPlugins.count) 个启用")
                Text("项目目录保存解包内容、项目插件和项目元数据；批量任务的下载、签名产物与队列记录独立保存。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("项目") {
                if projects.isEmpty {
                    ContentUnavailableView("还没有项目", systemImage: "shippingbox",
                        description: Text("点右上角 + 导入 IPA，解包成项目后可改名、加插件、选证书再签名。"))
                } else {
                    ForEach(projects) { project in
                        NavigationLink {
                            ProjectDetailView(meta: project, cert: cert)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(project.name).font(.subheadline)
                                Text("v\(project.version) · \(project.bundleId)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(project.useGlobalPlugins
                                     ? "全局插件 \(pluginManager.enabledPlugins.count) 个"
                                     : "项目插件 \(project.plugins.count) 个")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                pendingDelete = project
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Section("清理") {
                Button("清理项目解包缓存", role: .destructive) {
                    showClearConfirm = true
                }
                Text("只删除项目的 work 解包目录，不删除项目元数据、插件、已签名 IPA 或批量队列。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("工作区")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $importing) {
            DocumentPicker { urls in
                guard let url = urls.first else { return }
                do {
                    let meta = try ProjectStore.create(from: url)
                    message = ""
                    TaskDiagnostics.shared.record(
                        taskID: meta.id,
                        taskName: meta.name,
                        stage: "导入项目",
                        message: url.lastPathComponent
                    )
                } catch {
                    message = "导入失败：\(error.localizedDescription)"
                }
                projects = ProjectStore.list()
            }
        }
        .onAppear {
            projects = ProjectStore.list()
            pluginManager.refreshMetadata()
        }
        .alert("清理项目解包缓存？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) { cleanWorkDirectories() }
        } message: {
            Text("不会删除已签名文件、插件或任务记录。")
        }
        .alert("删除项目？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                guard let project = pendingDelete else { return }
                TaskDiagnostics.shared.record(
                    taskID: project.id,
                    taskName: project.name,
                    stage: "删除项目",
                    message: "项目目录、元数据和项目插件将被删除"
                )
                ProjectStore.delete(project)
                projects = ProjectStore.list()
                pendingDelete = nil
            }
        } message: {
            Text("将删除该项目的本地目录、元数据和项目插件；已签名 IPA 与批量队列记录不受影响。")
        }
    }

    private func cleanWorkDirectories() {
        var removed = 0
        for project in projects {
            let work = ProjectStore.workDir(project.id)
            if FileManager.default.fileExists(atPath: work.path) {
                do {
                    try FileManager.default.removeItem(at: work)
                    removed += 1
                } catch {}
            }
        }
        message = "已清理 \(removed) 个解包目录"
        TaskDiagnostics.shared.record(
            taskID: "workspace",
            taskName: "工作区",
            stage: "清理缓存",
            message: "\(removed) 个解包目录"
        )
    }
}
