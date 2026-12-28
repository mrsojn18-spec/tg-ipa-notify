import SwiftUI
import UniformTypeIdentifiers

struct BatchView: View {
    @Binding var segment: Int
    @ObservedObject var queue = BatchQueue.shared
    @StateObject var sourceStore = SourceStore.shared
    @State private var showSourcePicker = false
    @State private var showFilePicker = false
    @State private var showPluginPicker = false
    @State private var selectedSourceApps: Set<String> = []
    @State private var onlyNewVersions = false
    @State private var showClearConfirm = false
    @State private var showStopConfirm = false


    var body: some View {
        List {
            Section {
                queueHeader
                if queue.tasks.isEmpty {
                    emptyState
                } else {
                    ForEach(queue.tasks) { task in
                        BatchTaskRow(task: task)
                            .appCardRow()
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if !task.status.isActive {
                                    Button(role: .destructive) {
                                        queue.remove(task)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                    .tint(.red)
                                }
                            }
                            .contextMenu {
                                if task.status.canRetry {
                                    Button("重试") { queue.retry(task) }
                                }
                                if task.status.isActive {
                                    Button("取消任务", role: .destructive) { queue.cancel(task) }
                                }
                                if !task.status.isActive {
                                    Button("删除记录", role: .destructive) { queue.remove(task) }
                                }
                            }
                    }
                }
            } header: {
                FloatingSegmentHeader(selection: $segment, titles: appSegmentTitles)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .softTopEdge()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("从应用源添加") { showSourcePicker = true }
                    Button("从本地文件添加") { showFilePicker = true }
                    Button("批量设置") { queue.showSettings = true }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
        .sheet(isPresented: $showSourcePicker) {
            BatchSourcePicker(
                sourceStore: sourceStore,
                selection: $selectedSourceApps,
                onlyNewVersions: $onlyNewVersions,
                existingTasks: queue.tasks
            ) { apps in
                queue.addSourceApps(apps)
                selectedSourceApps.removeAll()
            }
        }
        .sheet(isPresented: $showFilePicker) {
            DocumentPicker { urls in
                queue.addLocalFiles(urls)
            }
        }
        .centeredDialog(isPresented: $queue.showSettings) {
            BatchSettingsDialog(showPluginPicker: $showPluginPicker)
        }
        .centeredDialog(isPresented: $queue.showTaskSettings) {
            if let task = queue.tasks.first(where: { $0.id == queue.selectedTaskID }) {
                BatchTaskSettingsDialog(task: task)
            }
        }
        .sheet(isPresented: $showPluginPicker) {
            DocumentPicker { urls in
                queue.importPlugins(urls)
            }
        }
        .alert("清空已结束任务？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { queue.clearFinished() }
        } message: {
            Text("只会删除已完成、失败或取消的记录，不会删除已签名文件。")
        }
        .alert("停止整个队列？", isPresented: $showStopConfirm) {
            Button("继续运行", role: .cancel) {}
            Button("停止", role: .destructive) { queue.stopQueue() }
        } message: {
            Text("正在执行的任务会被标记为已取消，已完成的文件不会删除。")
        }
        .sheet(isPresented: $queue.showInstallSheet) {
            NavigationStack {
                VStack(spacing: 16) {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.system(size: 44))
                        .foregroundStyle(.blue)
                    Text("安装状态")
                        .font(.headline)
                    Text(queue.installMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if queue.installNeedsSafari, let url = queue.installURL {
                        SafariView(url: url)
                            .frame(height: 360)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(.secondary.opacity(0.2), lineWidth: 1)
                            )
                    }
                    Spacer()
                    Button("关闭") {
                        queue.showInstallSheet = false
                    }
                        .buttonStyle(.borderedProminent)
                }
                .padding()
            }
        }
    }

    private var queueHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                StatPill(title: "等待", value: queue.queuedCount, color: .orange)
                StatPill(title: "进行", value: queue.activeCount, color: .blue)
                StatPill(title: "成功", value: queue.succeededCount, color: .green)
                StatPill(title: "失败", value: queue.failedCount, color: .red)
            }
            .padding(.vertical, 4)

            HStack {
                Button(queue.isPaused ? "继续队列" : (queue.isRunning ? "暂停队列" : "开始队列")) {
                    if queue.isPaused {
                        queue.resume()
                    } else if queue.isRunning {
                        queue.pause()
                    } else {
                        queue.startIfNeeded()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!queue.canStart && !queue.isRunning)

                Button("重试失败") { queue.retryFailed() }
                    .buttonStyle(.bordered)
                    .disabled(queue.failedCount == 0)

                Spacer()

                if queue.isRunning || queue.isPaused {
                    Button("停止") { showStopConfirm = true }
                        .buttonStyle(.bordered)
                        .foregroundStyle(.red)
                }

                Button("清空") { showClearConfirm = true }
                    .buttonStyle(.bordered)
                    .disabled(queue.tasks.allSatisfy(\.status.isActive))
            }
        }
        .appCardRow()
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
                Image(systemName: "tray.full")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("还没有批量任务")
                    .font(.headline)
                Text("从应用源选择多个应用，或导入多个 IPA。任务会按顺序下载、签名，并保留每个文件的独立结果。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("选择应用源") { showSourcePicker = true }
                    .buttonStyle(.borderedProminent)
                Button("导入本地 IPA") { showFilePicker = true }
                    .buttonStyle(.bordered)
            }
            .appCardRow(padding: 24)
    }
}

private struct StatPill: View {
    let title: String
    let value: Int
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.headline)
                .foregroundStyle(color)
            Text(title)
                .textSecondary(.caption)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct BatchTaskRow: View {
    @ObservedObject var queue = BatchQueue.shared
    let task: BatchTask

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                AsyncImage(url: task.iconURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.gray.opacity(0.25)
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(task.version.isEmpty ? "未填写版本" : "v\(task.version)")
                        .textSecondary(.caption)
                    if let original = task.originalBundleId, let current = task.bundleId, original != current {
                        Text("\(original) → \(current)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    } else if let bundleId = task.bundleId {
                        Text(bundleId)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                StatusBadge(status: task.status)
            }

            if task.status.isActive || task.status == .succeeded {
                ProgressView(value: task.progress)
                    .tint(task.status == .succeeded ? .green : .blue)
            }

            Text(task.stageText)
                .textSecondary(.caption)

            if let error = task.error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            HStack {
                if queue.override(for: task).hasChanges {
                    Text("单任务覆盖")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                        .foregroundStyle(.orange)
                }
                Spacer()
                if task.status.canRetry {
                    Button("重试") { queue.retry(task) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if task.status.isActive {
                    Button(task.cancelRequested ? "取消中" : "取消") { queue.cancel(task) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(task.cancelRequested)
                }
                Button("设置") {
                    queue.selectedTaskID = task.id
                    queue.showTaskSettings = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if task.status == .succeeded, task.signedFileURL != nil {
                    Button("安装") { queue.install(task) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("导出") { exportTask(task) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func exportTask(_ task: BatchTask) {
        guard let url = task.signedFileURL else { return }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.windows.first?.rootViewController {
            controller.popoverPresentationController?.sourceView = root.view
            root.present(controller, animated: true)
        }
    }
}

private struct StatusBadge: View {
    let status: BatchTaskStatus

    var body: some View {
        Text(status.title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch status {
        case .queued: return .orange
        case .downloading, .signing, .packing, .installing: return .blue
        case .succeeded: return .green
        case .failed: return .red
        case .cancelled: return .gray
        }
    }
}

private struct BatchSourcePicker: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var sourceStore: SourceStore
    @Binding var selection: Set<String>
    @Binding var onlyNewVersions: Bool
    let existingTasks: [BatchTask]
    let onAdd: ([SourceApp]) -> Void
    @State private var query = ""
    @State private var searching = false
    @State private var sourceSegment = 0

    var filtered: [SourceApp] {
        let apps = sourceSegment == 0 ? sourceStore.apps : sourceStore.tgApps
        var result = apps
        if !query.isEmpty {
            result = result.filter {
                $0.name.localizedCaseInsensitiveContains(query) ||
                $0.subtitle.localizedCaseInsensitiveContains(query)
            }
        }
        if onlyNewVersions {
            result = result.filter { isNewVersion($0) }
        }
        return result
    }

    private func isNewVersion(_ app: SourceApp) -> Bool {
        let current = existingTasks
            .filter { $0.name == app.name }
            .compactMap { versionNumber($0.version) }
            .max(by: { compareVersions($0, $1) == .orderedAscending })
        guard let current else { return true }
        return compareVersions(versionNumber(app.version), current) == .orderedDescending
    }

    private func versionNumber(_ value: String) -> [Int] {
        value.split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
    }

    private func rowContent(_ app: SourceApp) -> some View {
        HStack(spacing: 12) {
            Button {
                if app.downloadURL != nil {
                    if selection.contains(app.id) {
                        selection.remove(app.id)
                    } else {
                        selection.insert(app.id)
                    }
                }
            } label: {
                Image(systemName: selection.contains(app.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selection.contains(app.id) ? .blue : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(app.downloadURL == nil)

            AsyncImage(url: app.iconURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.gray.opacity(0.3)
            }
            .frame(width: 38, height: 38)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).textPrimary(.subheadline)
                Text(app.version).textMeta()
            }

            Spacer()

            if let existing = existingTasks
                .filter({ $0.name == app.name })
                .max(by: { compareVersions(versionNumber($0.version), versionNumber($1.version)) == .orderedAscending }) {
                Text("队列已有 \(existing.version)")
                    .textSecondary(.caption)
            } else if app.downloadURL == nil {
                Text("无直链")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if app.downloadURL != nil {
                if selection.contains(app.id) {
                    selection.remove(app.id)
                } else {
                    selection.insert(app.id)
                }
            }
        }
    }

    private func compareVersions(_ lhs: [Int], _ rhs: [Int]) -> ComparisonResult {
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
        }
        return .orderedSame
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("", selection: $sourceSegment) {
                        Text("开源源").tag(0)
                        Text("Telegram").tag(1)
                    }
                    .pickerStyle(.segmented)
                    Toggle("只显示比队列新的版本", isOn: $onlyNewVersions)
                        .font(.subheadline)
                }

                ForEach(filtered) { app in
                    rowContent(app)
                }
            }
            .background(Color(.systemGroupedBackground))
            .softTopEdge()
            .safeAreaInset(edge: .top, spacing: 0) {
                if searching {
                    FixedSearchBar(text: $query, placeholder: "搜索名称")
                        .transition(.opacity)
                }
            }
            .navigationTitle("选择应用")
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Text("已选 \(selection.count) 个")
                        .textSecondary(.caption)
                    Spacer()
                    Button("全选当前") {
                        selection.formUnion(filtered.filter { $0.downloadURL != nil }.map(\.id))
                    }
                    .disabled(filtered.allSatisfy { $0.downloadURL == nil })
                    Button("清空选择") { selection.removeAll() }
                        .disabled(selection.isEmpty)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    InlineSearchButton(searching: $searching, query: $query)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入队列(\(selection.count))") {
                        let selected = (sourceSegment == 0 ? sourceStore.apps : sourceStore.tgApps)
                            .filter { selection.contains($0.id) }
                        onAdd(selected)
                        dismiss()
                    }
                    .disabled(selection.isEmpty)
                }
            }
            .task {
                await sourceStore.load()
            }
            .refreshable {
                await sourceStore.load()
            }
        }
    }
}

struct BatchTaskSettingsDialog: View {
    @ObservedObject var queue = BatchQueue.shared
    let task: BatchTask
    @State private var override: BatchTaskOverride

    init(task: BatchTask) {
        self.task = task
        _override = State(initialValue: BatchQueue.shared.override(for: task))
    }

    var body: some View {
        DialogPanel(
            title: "单任务设置",
            subtitle: "\(task.name) · \(task.version)",
            onCancel: { queue.showTaskSettings = false },
            onConfirm: {
                queue.saveOverride(override, for: task)
                queue.showTaskSettings = false
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                DialogSectionTitle("覆盖应用信息（留空跟随批量设置）")
                DialogField(placeholder: "应用名称", text: $override.customName)
                DialogField(placeholder: "Bundle ID", text: $override.customBundleId)
                DialogField(placeholder: "版本号", text: $override.customVersion)

                DialogSectionTitle("覆盖选项")
                    .padding(.top, 4)
                Toggle("移除扩展", isOn: binding(for: \.removeExtensions,
                                              defaultValue: queue.settings.removeExtensions))
                    .font(.subheadline)
                Toggle("同时注入扩展", isOn: binding(for: \.injectIntoExtensions,
                                                defaultValue: queue.settings.injectIntoExtensions))
                    .font(.subheadline)
                Text("留空的文本沿用批量设置；开关改动即单独覆盖。")
                    .textSecondary(.caption)

                Button(role: .destructive) {
                    queue.clearOverride(for: task)
                    override = BatchTaskOverride()
                } label: {
                    Text("恢复跟随批量设置")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
    }

    private func binding(for keyPath: WritableKeyPath<BatchTaskOverride, Bool?>,
                         defaultValue: Bool) -> Binding<Bool> {
        Binding(
            get: { override[keyPath: keyPath] ?? defaultValue },
            set: { override[keyPath: keyPath] = $0 }
        )
    }
}

struct BatchSettingsDialog: View {
    @ObservedObject var queue = BatchQueue.shared
    @StateObject private var certStore = CertStore()
    @Binding var showPluginPicker: Bool
    @State private var showPluginManager = false

    var body: some View {
        DialogPanel(
            title: "批量设置",
            subtitle: "队列默认参数，单个任务可单独覆盖",
            confirmTitle: "完成",
            showsCancel: false,
            onCancel: { queue.showSettings = false },
            onConfirm: { queue.showSettings = false }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                certSection
                fieldSection
                pluginSection
                outputSection
            }
        }
        .sheet(isPresented: $showPluginManager) {
            NavigationStack { PluginManagerView() }
        }
    }

    private var certSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            DialogSectionTitle("签名证书")
            Picker("证书", selection: $queue.settings.certSlotId) {
                Text("未选择").tag("")
                ForEach(certStore.slots) { slot in
                    Text(slot.name).oneLineFit().tag(slot.id)
                }
            }
            .pickerStyle(.menu)
            .font(.subheadline)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var fieldSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DialogSectionTitle("覆盖应用信息").padding(.top, 4)
            DialogField(placeholder: "应用名称（留空保留原名称）", text: $queue.settings.customName)
            DialogField(placeholder: "Bundle ID（留空保留原 ID）", text: $queue.settings.customBundleId)
            DialogField(placeholder: "版本号（留空保留原版本）", text: $queue.settings.customVersion)
            Toggle("移除扩展", isOn: $queue.settings.removeExtensions)
                .font(.subheadline)
            Toggle("同时注入扩展", isOn: $queue.settings.injectIntoExtensions)
                .font(.subheadline)
        }
    }

    private var pluginSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                DialogSectionTitle("插件")
                Spacer()
                Button("管理") { showPluginManager = true }
                    .font(.caption.weight(.medium))
            }
            .padding(.top, 4)

            if queue.pluginURLs().isEmpty {
                Text("暂无启用插件").textSecondary(.caption)
            } else {
                ForEach(queue.pluginURLs(), id: \.self) { url in
                    HStack(spacing: 8) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(url.lastPathComponent)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            queue.removePlugin(url.lastPathComponent)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button("添加 dylib") { showPluginPicker = true }
                .font(.caption.weight(.medium))
        }
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DialogSectionTitle("输出与安装").padding(.top, 4)
            Picker("输出格式", selection: $queue.settings.outputFormat) {
                Text("IPA").tag("ipa")
                Text("TIPA").tag("tipa")
            }
            .pickerStyle(.segmented)
            Toggle("快速压缩", isOn: $queue.settings.fastCompression)
                .font(.subheadline)
            Toggle("签名完成后自动安装", isOn: $queue.settings.autoInstall)
                .font(.subheadline)
            Text("批量安装会逐个唤起系统安装，避免同时打开多个安装服务。")
                .textSecondary(.caption)
        }
    }
}
