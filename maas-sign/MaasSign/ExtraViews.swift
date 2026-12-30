import SwiftUI
import UIKit

@MainActor
final class ProjectMetaStore: ObservableObject {
    @Published var meta: ProjectMeta

    init(meta: ProjectMeta) {
        self.meta = meta
    }

    func save() {
        ProjectStore.save(meta)
    }
}


/// 列表统一右滑删除：中文「删除」、固定红色，不受全局 tint(.primary) 影响。
extension View {
    func swipeDelete(action: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive, action: action) {
                Label("删除", systemImage: "trash")
            }
            .tint(.red)
        }
    }
}

struct ProjectDetailView: View {
    @StateObject private var metaStore: ProjectMetaStore
    @ObservedObject var cert: CertStore
    private var meta: ProjectMeta { metaStore.meta }

    private var metaBinding: Binding<ProjectMeta> {
        Binding(
            get: { metaStore.meta },
            set: { metaStore.meta = $0 }
        )
    }

    init(meta: ProjectMeta, cert: CertStore) {
        _metaStore = StateObject(wrappedValue: ProjectMetaStore(meta: meta))
        self.cert = cert
    }
    @StateObject private var installer = Installer()
    @State private var signLogShow = false
    @State private var addingPlugin = false
    @State private var showInstall = false
    @State private var showDeps = false
    @State private var busy = false
    @State private var status = ""
    @AppStorage("auto-install") private var autoInstall = true
    @AppStorage("accent") private var accent = "red"
    @State private var editingField: EditField?
    @State private var editText = ""
    @State private var showSort = false
    @State private var depsExpanded = false
    @State private var confirmDelete = false
    @State private var selectingPlugins = false
    @State private var selectedPlugins = Set<String>()
    @State private var confirmDeletePlugins = false
    @Environment(\.dismiss) private var dismiss

    private enum EditField: String, Identifiable {
        case name, bundleId, version, outputName
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: return "应用名称"
            case .bundleId: return "包名 Bundle ID"
            case .version: return "版本号"
            case .outputName: return "输出文件名"
            }
        }
    }

    private var resolvedFormat: String {
        meta.outputFormat == "default" || meta.outputFormat.isEmpty
            ? "ipa" : meta.outputFormat
    }

    private var currentCertName: String {
        if let slot = cert.slots.first(where: { $0.id == meta.certSlotId }) {
            return slot.name
        }
        return cert.certName ?? "当前证书"
    }

    var body: some View {
        pageState
            .sheet(isPresented: $addingPlugin) {
                DocumentPicker { urls in
                    for url in urls where url.pathExtension.lowercased() == "dylib" {
                        let scoped = url.startAccessingSecurityScopedResource()
                        let dest = ProjectStore.pluginsDir(meta.id)
                            .appendingPathComponent(url.lastPathComponent)
                        try? FileManager.default.removeItem(at: dest)
                        try? FileManager.default.copyItem(at: url, to: dest)
                        if scoped { url.stopAccessingSecurityScopedResource() }
                        if !meta.plugins.contains(url.lastPathComponent) {
                            var updated = meta
                            updated.plugins.append(url.lastPathComponent)
                            metaStore.meta = updated
                        }
                    }
                    save()
                    TaskDiagnostics.shared.record(
                        taskID: meta.id,
                        taskName: meta.name,
                        stage: "导入项目插件",
                        message: urls.map(\.lastPathComponent).joined(separator: ", ")
                    )
                }
            }
            .sheet(isPresented: $showDeps) {
                NavigationStack {
                    List(deps, id: \.self) { Text($0).font(.caption).lineLimit(2) }
                        .topEdgeBlur()
                        .navigationTitle("主程序依赖")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .sheet(isPresented: $signLogShow) { SignLogView() }
            .alert(editingField?.title ?? "编辑", isPresented: Binding(
                get: { editingField != nil },
                set: { if !$0 { editingField = nil } }
            )) {
                TextField(editingField?.title ?? "", text: $editText)
                Button("取消", role: .cancel) { editingField = nil }
                Button("保存") {
                    if let field = editingField { applyEdit(field) }
                    editingField = nil
                }
            }
            .sheet(isPresented: $showSort) { sortSheet }
            .sheet(isPresented: $showInstall) {
                if let url = installer.installURL {
                    SafariView(url: url).ignoresSafeArea()
                }
            }
            .onChange(of: installer.payloadStarted) { started in
                if started { showInstall = false }
            }
            .onChange(of: installer.needsSafari) { needed in
                if needed { showInstall = true }
            }
            .onChange(of: installer.installStatus) { text in
                if !text.isEmpty { status = text }
            }
    
    }

    private var pageContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                headerCard
                outputCard
                pluginCard
                certCard
                depsCard
                if !status.isEmpty {
                    Text(status)
                        .textSecondary(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
        .background(Color(.systemGroupedBackground))
        .topEdgeBlur()
        .navigationTitle("项目详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 导航栏、弹窗与状态监听。
    private var pageState: some View {
        pageContent
            .toolbar { detailToolbar }
            .confirmationDialog("删除这个工作区？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    ProjectStore.delete(metaStore.meta)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会删除解包目录、项目插件与项目元数据，不影响已签名 IPA。")
            }
            .confirmationDialog("删除插件？", isPresented: $confirmDeletePlugins, titleVisibility: .visible) {
                Button(deletePluginTitle, role: .destructive) {
                    deleteSelectedPlugins()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除项目里的插件文件，不影响主程序。")
            }
            .keyboardAwareBottomBar { actionBar }
            .onChange(of: meta.name) { _, _ in save() }
            .onChange(of: meta.bundleId) { _, _ in save() }
            .onChange(of: meta.version) { _, _ in save() }
            .onChange(of: meta.outputName) { _, _ in save() }
            .onChange(of: meta.outputFormat) { _, _ in save() }
            .onChange(of: meta.fastCompression) { _, _ in save() }
            .onChange(of: meta.certSlotId) { _, _ in save() }
            .onChange(of: meta.plugins) { _, _ in save() }
            .onChange(of: meta.useGlobalPlugins) { _, enabled in
                save()
                TaskDiagnostics.shared.record(
                    taskID: meta.id,
                    taskName: meta.name,
                    stage: enabled ? "启用全局插件" : "启用项目插件",
                    message: enabled
                        ? "签名将使用全局启用列表，项目内 \(meta.plugins.count) 个插件保留但不注入"
                        : "签名将使用项目内 \(meta.plugins.count) 个插件"
                )
            }
            .onChange(of: meta.injectIntoExtensions) { _, _ in save() }
            .onChange(of: meta.removeExtensions) { _, _ in save() }
    }

    private var deletePluginTitle: String {
        selectedPlugins.isEmpty ? "删除全部插件" : "删除选中的 \(selectedPlugins.count) 个"
    }

    // MARK: - 卡片

    private func cardBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18))
    }

    private var headerCard: some View {
        cardBox {
            HStack(spacing: 14) {
                ProjectIconView(meta: meta)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meta.name).font(.title2.bold()).lineLimit(1)
                    Text(meta.bundleId.isEmpty ? "未设置包名" : meta.bundleId)
                        .textMeta()
                        .lineLimit(1)
                }
                Spacer()
                Menu {
                    Button("应用名称") { startEdit(.name) }
                    Button("包名 Bundle ID") { startEdit(.bundleId) }
                    Button("版本号") { startEdit(.version) }
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
            HStack(spacing: 8) {
                Button {
                    startEdit(.version)
                } label: {
                    HStack(spacing: 4) {
                        Text("v\(meta.version)")
                        Image(systemName: "pencil").font(.caption)
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AccentColor.color(accent).opacity(0.15), in: Capsule())
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                chip(meta.useGlobalPlugins
                     ? "全局插件 \(PluginManager.shared.enabledPlugins.count)"
                     : "插件 \(meta.plugins.count)")
                if meta.injectIntoExtensions { chip("注入扩展") }
                if meta.removeExtensions { chip("移除扩展") }
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.gray.opacity(0.14), in: Capsule())
            .foregroundStyle(.secondary)
    }

    private var outputCard: some View {
        cardBox {
            HStack {
                Text("输出文件名").font(.headline)
                Spacer()
                Button { startEdit(.outputName) } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
            Text("\(meta.outputName.isEmpty ? meta.name : meta.outputName).\(resolvedFormat)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Divider()
            labeledRow("导出格式") {
                Picker("", selection: metaBinding.outputFormat) {
                    Text("默认").tag("default")
                    Text("IPA").tag("ipa")
                    Text("TIPA").tag("tipa")
                }
                .pickerStyle(.segmented)
            }
            Divider()
            labeledRow("压缩级别") {
                Picker("", selection: metaBinding.fastCompression) {
                    Text("快速").tag(true)
                    Text("标准").tag(false)
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private func labeledRow<Content: View>(_ title: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            content().frame(maxWidth: 210)
        }
    }

    private var pluginCard: some View {
        cardBox {
            HStack(spacing: 12) {
                Text("已注入插件").font(.headline)
                Spacer()
                Button { showSort = true } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .disabled(meta.plugins.count < 2)
                ShareLink(items: exportingPlugins) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(exportingPlugins.isEmpty)
                Button {
                    confirmDeletePlugins = true
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(meta.plugins.isEmpty)
                Button { addingPlugin = true } label: {
                    Label("添加", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                        .font(.body)
                }
            }
            Toggle("使用全局插件", isOn: metaBinding.useGlobalPlugins)
                .font(.callout)
            Toggle("同时注入扩展", isOn: metaBinding.injectIntoExtensions)
                .font(.callout)
            Toggle("移除扩展", isOn: metaBinding.removeExtensions)
                .font(.callout)
            if meta.useGlobalPlugins {
                Text("签名只使用插件管理里的全局启用列表，项目内 \(meta.plugins.count) 个插件保留但不注入。")
                    .textSecondary(.caption)
                NavigationLink {
                    PluginManagerView()
                } label: {
                    HStack {
                        Text("打开插件管理")
                        Spacer()
                        Text("\(PluginManager.shared.enabledPlugins.count) 个")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .font(.callout)
                }
                .navigationLinkIndicatorVisibility(.hidden)
            } else if meta.plugins.isEmpty {
                Text("还没有插件，点右上角「添加」导入 dylib。")
                    .textSecondary(.caption)
            } else {
                ForEach(meta.plugins, id: \.self) { name in
                    pluginRow(name)
                }
            }
        }
    }

    private func pluginRow(_ name: String) -> some View {
        let arch = pluginArchitecture(for: name)
        let missing = pluginDependencyIssues(for: name)
        let mismatch = !arch.isEmpty
            && !arch.localizedCaseInsensitiveContains("arm64")
            && !arch.localizedCaseInsensitiveContains("universal")
        return HStack(spacing: 10) {
            Image(systemName: "puzzlepiece.extension.fill")
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                Text("通过主程序")
                    .textSecondary(.caption)
                if mismatch || !missing.isEmpty {
                    Text(mismatch
                         ? "架构可能不匹配（\(arch)）"
                         : "缺少依赖：\(missing.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
            }
            Spacer()
            if selectingPlugins {
                Image(systemName: selectedPlugins.contains(name)
                      ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedPlugins.contains(name) ? .blue : .secondary)
            } else {
                Button {
                    removeProjectPlugin(name)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            guard selectingPlugins else { return }
            if selectedPlugins.contains(name) { selectedPlugins.remove(name) }
            else { selectedPlugins.insert(name) }
        }
    }

    /// 导航栏：有插件时多一个「选择」，右侧固定「⋯」菜单。
    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        if meta.plugins.isEmpty == false {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selectingPlugins ? "完成" : "选择") { togglePluginSelection() }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("删除工作区", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private func togglePluginSelection() {
        selectingPlugins.toggle()
        if selectingPlugins == false { selectedPlugins = [] }
    }

    private var certCard: some View {
        cardBox {
            Text("签名证书").font(.headline)
            Menu {
                Button("当前证书") { metaBinding.certSlotId.wrappedValue = "" }
                ForEach(cert.slots) { slot in
                    Button {
                        metaBinding.certSlotId.wrappedValue = slot.id
                    } label: {
                        Text(slot.name).oneLineFit()
                    }
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentCertName).font(.callout).oneLineFit()
                        Text(meta.certSlotId.isEmpty ? "跟随设置里的当前证书" : "已固定该证书")
                            .textSecondary(.caption)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .textSecondary(.caption)
                }
                .padding(12)
                .background(Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var depsCard: some View {
        cardBox {
            HStack {
                Text("主二进制依赖").font(.headline)
                Spacer()
                Button(depsExpanded ? "收起" : "展开") {
                    withAnimation(.easeInOut(duration: 0.2)) { depsExpanded.toggle() }
                }
                .font(.caption)
                .disabled(deps.isEmpty)
                .opacity(deps.isEmpty ? 0.4 : 1)
            }
            Text(deps.isEmpty ? "未解析到依赖，可能不是标准 Mach-O 包" : "\(deps.count) 条依赖项")
                .textSecondary(.caption)
            if depsExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(deps.prefix(20), id: \.self) { item in
                        Text(item)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                    if deps.count > 20 {
                        Button("查看全部 \(deps.count) 条") { showDeps = true }
                            .font(.caption)
                    }
                }
            }
        }
    }

    /// 底部两个悬浮胶囊按钮：左边玻璃「浏览工作区」，右边主题色「签名并安装」，
    /// 不做通栏底板，内容能从按钮之间和身后透出来。
    private var actionBar: some View {
        HStack(spacing: 12) {
            NavigationLink {
                FileBrowserView(root: ProjectStore.workDir(meta.id),
                                title: "工作区", cert: cert)
            } label: {
                Label("浏览工作区", systemImage: "folder")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .glassButtonStyle()

            Button {
                sign()
            } label: {
                HStack(spacing: 6) {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "wrench.and.screwdriver.fill")
                    }
                    Text(busy ? "处理中…" : "签名并安装").bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .glassButtonStyle(prominent: true)
            .tint(AccentColor.color(accent))
            .disabled(busy)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - 编辑与排序

    private func startEdit(_ field: EditField) {
        editText = currentValue(field)
        editingField = field
    }

    private func currentValue(_ field: EditField) -> String {
        switch field {
        case .name: return meta.name
        case .bundleId: return meta.bundleId
        case .version: return meta.version
        case .outputName: return meta.outputName
        }
    }

    private func applyEdit(_ field: EditField) {
        let value = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        var updated = meta
        switch field {
        case .name: updated.name = value
        case .bundleId: updated.bundleId = value
        case .version: updated.version = value
        case .outputName: updated.outputName = value
        }
        metaStore.meta = updated
        save()
    }

    private var sortSheet: some View {
        NavigationStack {
            List {
                ForEach(meta.plugins, id: \.self) { name in
                    Text(name)
                }
                .onMove { from, to in
                    var list = meta.plugins
                    list.move(fromOffsets: from, toOffset: to)
                    var updated = meta
                    updated.plugins = list
                    metaStore.meta = updated
                    save()
                }
            }
            .environment(\.editMode, .constant(.active))
            .topEdgeBlur()
            .navigationTitle("插件顺序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSort = false }
                }
            }
        }
    }

    private var deps: [String] {
        guard let app = ProjectStore.appURL(meta) else { return [] }
        return MachODeps.list(appURL: app)
    }

    private func pluginArchitecture(for name: String) -> String {
        MachOInspector.architecture(at: ProjectStore.pluginsDir(meta.id).appendingPathComponent(name))
    }

    private func pluginDependencyIssues(for name: String) -> [String] {
        let url = ProjectStore.pluginsDir(meta.id).appendingPathComponent(name)
        let dependencies = MachODeps.list(dylibURL: url)
        let pluginDirectory = ProjectStore.pluginsDir(meta.id)
        return dependencies.filter { dependency in
            guard dependency.hasPrefix("@rpath/")
                || dependency.hasPrefix("@executable_path/")
                || dependency.hasPrefix("@loader_path/") else { return false }
            let fileName = (dependency as NSString).lastPathComponent
            let systemPrefixes = [
                "libSystem", "libc++", "libobjc", "libz.", "libsqlite3",
                "libiconv", "libresolv", "libc.", "libdispatch", "libnetwork"
            ]
            if systemPrefixes.contains(where: { fileName.hasPrefix($0) }) { return false }
            return !FileManager.default.fileExists(
                atPath: pluginDirectory.appendingPathComponent(fileName).path)
        }
    }

    private func save() {
        metaStore.save()
    }

    /// 导出插件：多选时导出选中的，否则导出全部。
    private var exportingPlugins: [URL] {
        let names = (selectingPlugins && !selectedPlugins.isEmpty)
            ? meta.plugins.filter { selectedPlugins.contains($0) }
            : meta.plugins
        return names
            .map { ProjectStore.pluginsDir(meta.id).appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func deleteSelectedPlugins() {
        let names = selectedPlugins.isEmpty
            ? meta.plugins
            : meta.plugins.filter { selectedPlugins.contains($0) }
        for name in names { removeProjectPlugin(name) }
        selectedPlugins = []
        selectingPlugins = false
    }

    private func removeProjectPlugin(_ name: String) {
        try? FileManager.default.removeItem(
            at: ProjectStore.pluginsDir(meta.id).appendingPathComponent(name))
        var updated = meta
        updated.plugins.removeAll { $0 == name }
        metaStore.meta = updated
        save()
        TaskDiagnostics.shared.record(
            taskID: meta.id,
            taskName: meta.name,
            stage: "移除项目插件",
            message: name
        )
    }

    private func sign() {
        save()
        TaskDiagnostics.shared.record(
            taskID: meta.id,
            taskName: meta.name,
            stage: "开始签名",
            message: "证书：\(meta.certSlotId.isEmpty ? "当前证书" : meta.certSlotId)"
        )
        busy = true
        status = "准备中…"
        SignLog.shared.begin(meta.name)
        signLogShow = true
        Task {
            do {
                let signed = try await SigningService().signProject(
                    meta: meta, cert: cert) { stage in
                    Task { @MainActor in
                        status = stage.rawValue
                        SignLog.shared.log("Signer", stage.rawValue)
                    }
                }
                await MainActor.run {
                    busy = false
                    SignLog.shared.log("Signer",
                        "签名完成 \(signed.name) \(signed.version)")
                    SignLog.shared.installAction = { [installer] in
                        try? installer.prepare(signed)
                    }
                    if autoInstall {
                        do {
                            SignLog.shared.log("Install", "唤起系统安装…")
                            try installer.prepare(signed)
                            status = installer.installStatus
                        } catch {
                            status = "已签名，安装准备失败：\(error.localizedDescription)"
                            SignLog.shared.log("Install", status)
                        }
                    } else {
                        status = "签名完成，已存入「应用-已签名」"
                    }
                    SignLog.shared.finish(ok: true, file: signed.ipaURL)
                    TaskDiagnostics.shared.record(
                        taskID: meta.id,
                        taskName: meta.name,
                        stage: "签名完成",
                        message: signed.ipaURL.lastPathComponent
                    )
                }
            } catch {
                await MainActor.run {
                    busy = false
                    status = "失败：\(error.localizedDescription)"
                    SignLog.shared.log("System", status)
                    SignLog.shared.finish(ok: false)
                    TaskDiagnostics.shared.record(
                        taskID: meta.id,
                        taskName: meta.name,
                        stage: "失败",
                        message: error.localizedDescription,
                        level: "error"
                    )
                }
            }
        }
    }
}

/// 项目图标：直接从工作区解包好的 .app 取图标，取不到用占位。
struct ProjectIconView: View {
    let meta: ProjectMeta
    @AppStorage("accent") private var accent = "red"
    @State private var icon: URL?

    var body: some View {
        Group {
            if let icon, let image = UIImage(contentsOfFile: icon.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 14)
                    .fill(AccentColor.color(accent).opacity(0.15))
                    .overlay {
                        Image(systemName: "app.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(AccentColor.color(accent))
                    }
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .task(id: meta.id) {
            guard let app = ProjectStore.appURL(meta) else { return }
            icon = await AppIconExtractor.iconURL(forAppBundle: app)
        }
    }
}

/// 列表里用的状态小胶囊，例如绿色的「已签名」。
struct TagPill: View {
    let text: String
    var color: Color = .green

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color, in: Capsule())
    }
}

/// 应用-已签名: signed packages list with multi-select delete.
struct SignedAppsView: View {
    @Binding var segment: Int
    @ObservedObject private var library = SignedLibrary.shared
    @State private var selection = Set<String>()
    @State private var editing = false
    @State private var infoRecord: SignedRecord?
    @State private var detailRecord: SignedRecord?

    var body: some View {
        List {
            Section {
                if library.records.isEmpty {
                    Text("还没有签好的应用").foregroundStyle(.secondary)
                }
                ForEach(library.records) { record in
                    row(record)
                        .swipeDelete { library.delete(record) }
                }
            } header: {
                FloatingSegmentHeader(
                    selection: $segment,
                    titles: appSegmentTitles,
                    topPadding: 0,
                    bottomPadding: 0
                )
            }
        }
        .listStyle(.plain)
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .scrollContentBackground(.hidden)
        .topEdgeBlur()
        .background(Color(.systemGroupedBackground))
        .toolbar {
            if segment == 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    if editing {
                        Button("删除所选", role: .destructive) {
                            for record in library.records where selection.contains(record.id) {
                                library.delete(record)
                            }
                            selection = []
                            editing = false
                        }
                    }
                    Button(editing ? "完成" : "选择") {
                        editing.toggle()
                        if !editing { selection = [] }
                    }
                }
            }
        }
        .sheet(item: $infoRecord) { record in
            SignedInfoView(record: record)
        }
        .navigationDestination(item: $detailRecord) { record in
            RecordDetailView(record: record)
        }
        .onAppear { library.load() }
    }
    @ViewBuilder
    private func row(_ record: SignedRecord) -> some View {
        if editing {
            Button {
                if selection.contains(record.id) { selection.remove(record.id) }
                else { selection.insert(record.id) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selection.contains(record.id)
                          ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selection.contains(record.id) ? .blue : .secondary)
                        .font(.title3)
                    rowContent(record, withInfo: false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .appCardRow()
        } else {
            // 行尾不再挂箭头，点整行进详情。
            Button {
                detailRecord = record
            } label: {
                rowContent(record, withInfo: true)
            }
            .buttonStyle(.plain)
            .appCardRow()
        }
    }

    private func rowContent(_ record: SignedRecord, withInfo: Bool) -> some View {
        HStack(spacing: 12) {
            SignedIconView(url: SignedLibrary.shared.fileURL(record),
                           remoteURL: record.iconURL.flatMap(URL.init))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(record.name).textPrimary().lineLimit(1)
                    Text(record.version).textSecondary(.subheadline.weight(.semibold)).lineLimit(1)
                    TagPill(text: "已签名")
                }
                HStack(spacing: 8) {
                    Text(record.bundleId).textMeta().lineLimit(1)
                    Text(sizeText(record)).textMeta().lineLimit(1)
                }
                Text(Stamp.date(record.date)).textMeta()
            }
            Spacer(minLength: 8)
            if withInfo {
                Button {
                    infoRecord = record
                } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sizeText(_ record: SignedRecord) -> String {
        let size = (try? FileManager.default.attributesOfItem(
            atPath: library.fileURL(record).path)[.size] as? Int) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

struct SignedIconView: View {
    let url: URL
    var remoteURL: URL?
    @AppStorage("accent") private var accent = "red"
    @State private var localIcon: URL?
    @State private var remoteImage: UIImage?

    var body: some View {
        Group {
            if let localIcon, let image = UIImage(contentsOfFile: localIcon.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let remoteImage {
                Image(uiImage: remoteImage)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.gray.opacity(0.25))
                    .overlay {
                        Image(systemName: "doc.fill")
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .task(id: url) {
            localIcon = await AppIconExtractor.iconURL(for: url)
        }
        .task(id: remoteURL) {
            remoteImage = nil
            guard let remoteURL else { return }
            guard let result = try? await URLSession.shared.data(from: remoteURL) else { return }
            remoteImage = UIImage(data: result.0)
        }
    }
}

/// 文件：常驻搜索框 + 顶层文件夹，不再用分段把同一批文件拍平重复。
struct FilesView: View {
    @ObservedObject var cert: CertStore
    @AppStorage("accent") private var accent = "red"
    @State private var query = ""
    @State private var importing = false
    @State private var message = ""
    @State private var results: [URL] = []
    @State private var loose: [URL] = []

    private struct FolderRow: Identifiable {
        let id: String
        let name: String
        let root: URL
    }

    /// 文件页固定这三个位置，空目录也保留并显示「0 项」，点进去就是空文件夹。
    /// 下载已有单独的「下载」页，这里不再重复列 Downloads。
    private var folders: [FolderRow] {
        [
            FolderRow(id: "input", name: "InputFile", root: FileStore.input),
            FolderRow(id: "output", name: "Output", root: FileStore.output),
            FolderRow(id: "projects", name: "Projects", root: FileStore.projects)
        ]
    }


    private func count(_ url: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [])
            .filter { !$0.hasPrefix(".") && $0 != "index.json" }.count
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    ForEach(folders) { folder in
                        NavigationLink {
                            FileBrowserView(root: folder.root, title: folder.name, cert: cert)
                        } label: {
                            folderLabel(folder)
                        }
                    }
                    if !loose.isEmpty {
                        Section("根目录文件") {
                            ForEach(loose, id: \.path) { url in
                                looseRow(url)
                            }
                        }
                    }
                    if !message.isEmpty {
                        Text(message).textSecondary(.caption)
                    }
                } else {
                    if results.isEmpty {
                        Text("没有匹配的文件").foregroundStyle(.secondary)
                    }
                    ForEach(results, id: \.path) { url in
                        NavigationLink {
                            let parent = url.deletingLastPathComponent()
                            FileBrowserView(root: parent,
                                            title: parent.lastPathComponent,
                                            cert: cert)
                        } label: {
                            fileLabel(url, subtitle: relativePath(url))
                        }
                        .swipeDelete {
                            try? FileManager.default.removeItem(at: url)
                            SignedLibrary.shared.load()
                            reload()
                        }
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .keyboardDismissOnScroll()
            .topEdgeBlur()
            .controlledTopSearch(text: $query, placeholder: "搜索文件", fieldWidth: 215)
            .topEdgeBlur()
            .navigationTitle("文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 三点菜单放在导航栏右侧，和其他页面的按钮同一个位置。
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("导入文件") { importing = true }
                        Button("刷新") { reload() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { urls in
                    for url in urls {
                        let scoped = url.startAccessingSecurityScopedResource()
                        let dest = FileStore.uniqueDestination(in: FileStore.input,
                                                               preferredName: url.lastPathComponent)
                        try? FileManager.default.copyItem(at: url, to: dest)
                        if scoped { url.stopAccessingSecurityScopedResource() }
                    }
                    reload()
                }
            }
            .onAppear { reload() }
            .onChange(of: query) { _, _ in
                search()
            }
        }
    }

    private func folderLabel(_ folder: FolderRow) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.system(size: 22))
                .foregroundStyle(AccentColor.color(accent))
                .frame(width: 44, height: 44)
                .background(AccentColor.color(accent).opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                Text(folderNote(folder.root))
                    .textSecondary(.caption)
            }
        }
    }

    private func fileLabel(_ url: URL, subtitle: String? = nil) -> some View {
        HStack(spacing: 12) {
            if ["ipa", "tipa"].contains(url.pathExtension.lowercased()) {
                SignedIconView(url: url)
            } else {
                Image(systemName: "doc.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).textPrimary().lineLimit(1)
                Text(subtitle ?? metaText(url))
                    .textMeta()
                    .lineLimit(2)
            }
        }
    }

    private func folderNote(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let date = (attrs?[.modificationDate] as? Date).map(Stamp.date) ?? ""
        return "\(date) · 文件夹 · \(count(url)) 项"
    }

    private func metaText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        guard let date else { return sizeText }
        return "\(sizeText) · \(Stamp.date(date))"
    }

    private func relativePath(_ url: URL) -> String {
        let base = FileStore.docs.path
        let path = url.path
        guard path.hasPrefix(base) else { return url.deletingLastPathComponent().lastPathComponent }
        let trimmed = String(path.dropFirst(base.count))
        return trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
    }

    /// 根目录里的真实文件：IPA 可直接建项目，其它文件可分享；应用自身状态文件不进列表。
    @ViewBuilder
    private func looseRow(_ url: URL) -> some View {
        if ["ipa", "tipa"].contains(url.pathExtension.lowercased()) {
            Button {
                makeProject(url)
            } label: {
                fileLabel(url)
            }
            .buttonStyle(.plain)
            .swipeDelete { delete(url) }
        } else {
            HStack {
                fileLabel(url)
                Spacer()
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            }
            .swipeDelete { delete(url) }
        }
    }

    private func makeProject(_ url: URL) {
        do {
            let meta = try ProjectStore.create(from: url)
            message = "已创建工作区「\(meta.name)」，在「应用 → 未签名」点它开始签名"
        } catch {
            message = "创建项目失败：\(error.localizedDescription)"
        }
    }

    private func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        SignedLibrary.shared.load()
        reload()
    }

    private func reload() {
        let skip = Set(["InputFile", "Output", "Projects", "Downloads", "index.json",
                        "signed", "BatchPlugins"] + FileStore.legacyStateNames)
        loose = ((try? FileManager.default.contentsOfDirectory(atPath: FileStore.docs.path)) ?? [])
            .filter { !$0.hasPrefix(".") && !skip.contains($0) }
            .map { FileStore.docs.appendingPathComponent($0) }
            .filter { url in
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                return !isDir.boolValue
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        search()
    }

    private func search() {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { results = []; return }
        var found: [URL] = []
        collect(FileStore.docs, keyword: keyword, depth: 0, into: &found)
        results = Array(found.prefix(200))
    }

    private func collect(_ dir: URL, keyword: String, depth: Int,
                         into found: inout [URL]) {
        guard depth <= 3, found.count < 200 else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in names where !name.hasPrefix(".") && name != "index.json"
            && name != "BatchPlugins" && !FileStore.legacyStateNames.contains(name) {
            let url = dir.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                collect(url, keyword: keyword, depth: depth + 1, into: &found)
            } else if name.localizedCaseInsensitiveContains(keyword) {
                found.append(url)
            }
        }
    }
}

struct FileBrowserView: View {
    let root: URL
    let title: String
    @ObservedObject var cert: CertStore
    @State private var items: [URL] = []
    @State private var query = ""
    @State private var importing = false
    @State private var message = ""
    @State private var renameTarget: URL?
    @State private var renameText = ""

    var body: some View {
        List {
            ForEach(filtered, id: \.path) { url in
                row(url)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            try? FileManager.default.removeItem(at: url)
                            SignedLibrary.shared.load()
                            reload()
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        .tint(.red)
                        Button("重命名") {
                            renameTarget = url
                            renameText = url.lastPathComponent
                        }
                        .tint(.blue)
                    }
            }
            if !message.isEmpty {
                Text(message).textSecondary(.caption)
            }
        }
        .keyboardDismissOnScroll()
        .topEdgeBlur()
        .controlledTopSearch(text: $query, placeholder: "搜索文件", fieldWidth: 215)
        .topEdgeBlur()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: {
                    Image(systemName: "square.and.arrow.down")
                }
            }
        }
        .sheet(isPresented: $importing) {
            DocumentPicker { urls in
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    let dest = FileStore.uniqueDestination(in: root,
                                                           preferredName: url.lastPathComponent)
                    try? FileManager.default.copyItem(at: url, to: dest)
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
                reload()
            }
        }
        .alert("重命名", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } })) {
            TextField("新名称", text: $renameText)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("确定") {
                if let target = renameTarget, !renameText.isEmpty {
                    try? FileManager.default.moveItem(
                        at: target,
                        to: root.appendingPathComponent(renameText))
                }
                renameTarget = nil
                reload()
            }
        }
        .onAppear { reload() }
    }

    private var filtered: [URL] {
        query.isEmpty ? items
            : items.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder
    private func row(_ url: URL) -> some View {
        var isDir: ObjCBool = false
        let _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if isDir.boolValue {
            NavigationLink {
                FileBrowserView(root: url, title: url.lastPathComponent, cert: cert)
            } label: { label(url, isDir: true) }
        } else if url.pathExtension.lowercased() == "ipa"
                    || url.pathExtension.lowercased() == "tipa" {
            Button {
                do {
                    let meta = try ProjectStore.create(from: url)
                    message = "已创建项目「\(meta.name)」，去「项目」页签名"
                } catch {
                    message = "创建项目失败：\(error.localizedDescription)"
                }
            } label: { label(url, isDir: false) }
            .buttonStyle(.plain)
        } else {
            HStack {
                label(url, isDir: false)
                Spacer()
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }

    private func label(_ url: URL, isDir: Bool) -> some View {
        HStack(spacing: 12) {
            if !isDir, ["ipa", "tipa"].contains(url.pathExtension.lowercased()) {
                SignedIconView(url: url)
            } else {
                Image(systemName: isDir ? "folder.fill" : "doc.fill")
                    .foregroundStyle(isDir ? .orange : .secondary)
                    .frame(width: 48, height: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).textPrimary().lineLimit(1)
                Text(detail(url, isDir: isDir))
                    .textMeta()
                    .lineLimit(2)
            }
        }
    }
    private func detail(_ url: URL, isDir: Bool) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        let dateText = date.map(Stamp.date) ?? ""
        if isDir { return "\(dateText) · 文件夹" }
        let size = (attrs?[.size] as? Int) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        return "\(sizeText) · \(dateText)"
    }
    private func reload() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        items = names.sorted().map { root.appendingPathComponent($0) }
    }
}

struct RecordDetailView: View {
    let record: SignedRecord
    @StateObject private var installer = Installer()
    @State private var showInstall = false
    @State private var status = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("信息") {
                LabeledContent("名称", value: record.name)
                LabeledContent("版本", value: record.version)
                LabeledContent("包名", value: record.bundleId)
                LabeledContent("签名时间",
                               value: record.date.formatted(date: .abbreviated, time: .shortened))
            }
            Section {
                Button {
                    reinstall()
                } label: {
                    HStack { Spacer(); Text("重新安装").bold(); Spacer() }
                }
                ShareLink(item: SignedLibrary.shared.fileURL(record)) {
                    HStack { Spacer(); Text("导出 IPA"); Spacer() }
                }
                if !status.isEmpty {
                    Text(status).textSecondary(.caption)
                }
            }
            Section {
                Button("删除这个项目", role: .destructive) {
                    SignedLibrary.shared.delete(record)
                    dismiss()
                }
            }
        }
        .topEdgeBlur()
        .navigationTitle(record.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInstall) {
            if let url = installer.installURL {
                SafariView(url: url).ignoresSafeArea()
            }
        }
        .onChange(of: installer.payloadStarted) { started in
            if started { showInstall = false }
        }
        .onChange(of: installer.needsSafari) { needed in
            if needed { showInstall = true }
        }
        .onChange(of: installer.installStatus) { text in
            if !text.isEmpty { status = text }
        }
    }

    private func reinstall() {
        let signed = SignedApp(ipaURL: SignedLibrary.shared.fileURL(record),
                               bundleId: record.bundleId,
                               name: record.name, version: record.version)
        do {
            try installer.prepare(signed)
            status = installer.installStatus
                    } catch {
            status = "失败：\(error.localizedDescription)"
        }
    }
}

/// 设置: certificates, defaults, storage, update check, logs, about.
/// 清理空间: device storage bar, category breakdown, cleanup.
struct StorageView: View {
    @State private var sizes: [String: Int64] = [:]
    @State private var deviceTotal: Int64 = 0
    @State private var deviceFree: Int64 = 0
    @State private var confirm: String?
    @State private var message = ""

    private var categories: [(key: String, title: String, detail: String, color: Color)] {
        [
            ("projects", "应用库解压缓存", "工作区解包文件与插件", .yellow),
            ("temp", "系统临时文件", "系统和签名任务产生的临时内容，可清理", .orange),
            ("output", "已签名 IPA", "签好的包", .green),
            ("unsigned", "未签名原始 IPA", "导入和下载的原始包", .teal),
            ("plugins", "文件页插件文件", "导入的 dylib / deb 插件", .purple),
            ("other", "其他导入文件", "其他导入文件与日志", .blue),
            ("cache", "网络与系统缓存", "网络图片、URL 缓存和其他运行缓存，可清理", .pink),
        ]
    }
    private var appTotal: Int64 { sizes.values.reduce(0, +) }
    private var deviceUsed: Int64 { max(0, deviceTotal - deviceFree) }
    private var otherSystem: Int64 { max(0, deviceUsed - appTotal) }

    var body: some View {
        List {
            // 进度条、已用/共、分类明细、其他应用与系统放在同一段里，
            // 不再用三张卡片重复展示同样的数字。
            Section("存储空间") {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.gray.opacity(0.25))
                        // 整条只表示「本应用占用」，按各分类占比铺满上色，
                        // 不再混进手机总占用那部分。
                        HStack(spacing: 0) {
                            ForEach(barSegments) { seg in
                                Rectangle()
                                    .fill(seg.color)
                                    .frame(width: geo.size.width * seg.share)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .frame(height: 14)
                HStack(spacing: 6) {
                    Text("已用 \(sizeText(deviceUsed)) / 共 \(sizeText(deviceTotal))")
                    Spacer()
                    Text("本应用 \(sizeText(appTotal))")
                    Text("剩余 \(sizeText(deviceFree))")
                }
                .textSecondary(.caption)
                ForEach(categories, id: \.key) { cat in
                    HStack(spacing: 10) {
                        Circle().fill(cat.color).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cat.title)
                            Text(cat.detail)
                                .textSecondary(.caption)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("\(sizeText(sizes[cat.key] ?? 0)) · \(percentText(sizes[cat.key] ?? 0))")
                                .textSecondary(.caption)
                            Button("清理") { confirm = cat.key }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled((sizes[cat.key] ?? 0) == 0)
                        }
                    }
                }
                HStack {
                    Circle().fill(Color.gray).frame(width: 10, height: 10)
                    Text("其他应用与系统")
                    Spacer()
                    Text(sizeText(otherSystem)).foregroundStyle(.secondary)
                }
            }
            Section {
                Button {
                    confirm = "suggested"
                } label: {
                    HStack { Spacer(); Text("清理建议项目").bold(); Spacer() }
                }
                .buttonStyle(.borderedProminent)
                if !message.isEmpty {
                    Text(message).textSecondary(.caption)
                }
                Text("建议项目只清缓存和临时文件；证书和密码不会被删。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .topEdgeBlur()
        .navigationTitle("清理空间")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
        .alert("确认清理？", isPresented: Binding(
            get: { confirm != nil },
            set: { if !$0 { confirm = nil } })) {
            Button("取消", role: .cancel) { confirm = nil }
            Button("清理", role: .destructive) {
                if let key = confirm { clean(key) }
                confirm = nil
            }
        } message: {
            Text("清理后不能恢复。")
        }
    }

    private struct BarSegment: Identifiable {
        let id: String
        let color: Color
        let share: CGFloat
    }

    /// 进度条分段：以「本应用占用」为 100%，各分类按占比上色，
    /// 百分比和下面每行的占比完全对得上。
    private var barSegments: [BarSegment] {
        let total = max(1, appTotal)
        return categories.compactMap { cat in
            let value = sizes[cat.key] ?? 0
            guard value > 0 else { return nil }
            return BarSegment(id: cat.key, color: cat.color,
                              share: CGFloat(value) / CGFloat(total))
        }
    }
    private func percentText(_ bytes: Int64) -> String {
        guard appTotal > 0 else { return "0%" }
        return "\(Int((Double(bytes) / Double(appTotal) * 100).rounded()))%"
    }
    private func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    private func dirSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }
    private func filesSize(in dirs: [URL], matching: (String) -> Bool) -> Int64 {
        var total: Int64 = 0
        for dir in dirs {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names where matching(URL(fileURLWithPath: name).pathExtension.lowercased()) {
                let url = dir.appendingPathComponent(name)
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
        }
        return total
    }
    private func reload() {
        let values = try? FileStore.docs.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        deviceTotal = Int64(values?.volumeTotalCapacity ?? 0)
        deviceFree = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let inputDirs = [FileStore.input, FileStore.downloads]
        sizes = [
            "projects": dirSize(FileStore.projects),
            "temp": dirSize(FileManager.default.temporaryDirectory),
            "output": dirSize(FileStore.output),
            "unsigned": filesSize(in: inputDirs) { ["ipa", "tipa"].contains($0) },
            "plugins": filesSize(in: inputDirs) { ["dylib", "deb"].contains($0) },
            "other": filesSize(in: inputDirs) {
                !["ipa", "tipa", "dylib", "deb"].contains($0)
            } + Int64((try? LogStore.url.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize ?? 0),
            "cache": dirSize(FileManager.default.urls(
                for: .cachesDirectory, in: .userDomainMask)[0]),
        ]
    }
    private func clearContents(_ url: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] {
            try? fm.removeItem(at: url.appendingPathComponent(name))
        }
    }
    private func clearFiles(in dirs: [URL], matching: (String) -> Bool) {
        for dir in dirs {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names
            where matching(URL(fileURLWithPath: name).pathExtension.lowercased()) {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }
    private func clean(_ key: String) {
        let inputDirs = [FileStore.input, FileStore.downloads]
        switch key {
        case "projects":
            clearContents(FileStore.projects)
        case "temp":
            clearContents(FileManager.default.temporaryDirectory)
        case "output":
            for record in SignedLibrary.shared.records {
                SignedLibrary.shared.delete(record)
            }
            clearContents(FileStore.output)
            SignedLibrary.shared.load()
        case "unsigned":
            clearFiles(in: inputDirs) { ["ipa", "tipa"].contains($0) }
        case "plugins":
            clearFiles(in: inputDirs) { ["dylib", "deb"].contains($0) }
        case "other":
            clearFiles(in: inputDirs) {
                !["ipa", "tipa", "dylib", "deb"].contains($0)
            }
            try? FileManager.default.removeItem(at: LogStore.url)
        case "cache":
            clearContents(FileManager.default.urls(
                for: .cachesDirectory, in: .userDomainMask)[0])
            URLCache.shared.removeAllCachedResponses()
        case "suggested":
            clean("cache")
            clean("temp")
        default:
            break
        }
        message = "已清理"
        reload()
    }
}

/// 应用 tab: 未签名 / 已签名 / 批量。工作区不再单独成段，点未签名条目直接进入该项目工作区。
struct AppsTabView: View {
    @ObservedObject var cert: CertStore
    @State private var segment = 0

    var body: some View {
        NavigationStack {
            // 与应用源页统一：顶部栏 VStack 正常流承载（top 6 / bottom 2），
            // 内容三页并排常驻、整体平移，保留各页状态与滚动位置。
            ZStack(alignment: .top) {
                GeometryReader { geo in
                    ZStack {
                        UnsignedAppsView(cert: cert, segment: $segment)
                            .offset(x: CGFloat(0 - segment) * geo.size.width)
                            .allowsHitTesting(segment == 0)
                        SignedAppsView(segment: $segment)
                            .offset(x: CGFloat(1 - segment) * geo.size.width)
                            .allowsHitTesting(segment == 1)
                        BatchView(segment: $segment)
                            .offset(x: CGFloat(2 - segment) * geo.size.width)
                            .allowsHitTesting(segment == 2)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .animation(.snappy(duration: 0.38), value: segment)
                }
            }
            .ignoresSafeArea(.container, edges: [.top, .bottom])
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .topEdgeBlur()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("应用").font(.headline)
                }
            }
        }
    }
}

/// 未签名: IPA files in InputFile/Downloads waiting to sign.
struct UnsignedAppsView: View {
    @ObservedObject var cert: CertStore
    @Binding var segment: Int
    @State private var files: [URL] = []
    @State private var importing = false
    @State private var message = ""
    @State private var openedProject: ProjectMeta?

    var body: some View {
        List {
            Section {
                if files.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "tray")
                            .font(.system(size: 52))
                            .foregroundStyle(.secondary)
                        Text("还没有未签名的应用").font(.headline)
                        if !message.isEmpty {
                            Text(message).textSecondary(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .appCardRow(padding: 28)
                } else {
                    ForEach(files, id: \.path) { url in
                        Button {
                            do {
                                openedProject = try ProjectStore.create(from: url)
                            } catch {
                                message = "创建工作区失败：\(error.localizedDescription)"
                            }
                        } label: {
                            HStack(spacing: 12) {
                                SignedIconView(url: url)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(url.lastPathComponent)
                                        .textPrimary()
                                        .lineLimit(1)
                                    Text(ipaSize(url)).textMeta()
                                    Text(ipaDate(url)).textMeta()
                                }
                                Spacer(minLength: 8)
                            }
                        }
                        .buttonStyle(.plain)
                        .appCardRow()
                        .swipeDelete {
                            try? FileManager.default.removeItem(at: url)
                            reload()
                        }
                    }
                    if !message.isEmpty {
                        Text(message).textSecondary(.caption)
                    }
                }
            } header: {
                FloatingSegmentHeader(
                    selection: $segment,
                    titles: appSegmentTitles,
                    topPadding: 0,
                    bottomPadding: 0
                )
            }
        }
        .listStyle(.plain)
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .scrollContentBackground(.hidden)
        .topEdgeBlur()
        .background(Color(.systemGroupedBackground))
        .toolbar {
            if segment == 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { importing = true } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $importing) {
            DocumentPicker { urls in
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    let dest = FileStore.uniqueDestination(in: FileStore.input,
                                                           preferredName: url.lastPathComponent)
                    try? FileManager.default.copyItem(at: url, to: dest)
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
                reload()
            }
        }
        .navigationDestination(item: $openedProject) { meta in
            ProjectDetailView(meta: meta, cert: cert)
        }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .filesChanged)) { _ in
            reload()
        }
    }
    private func ipaSize(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
    private func ipaDate(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        else { return "" }
        return Stamp.date(date)
    }
    private func importDate(_ url: URL) -> Date {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date) ?? .distantPast
    }
    private func reload() {
        var all: [URL] = []
        for dir in [FileStore.input, FileStore.downloads] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            all += names.filter {
                ["ipa", "tipa"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
            }.map { dir.appendingPathComponent($0) }
        }
        files = all.sorted {
            let l = importDate($0), r = importDate($1)
            if l == r { return $0.lastPathComponent < $1.lastPathComponent }
            return l > r
        }
    }
}

/// 下载 tab: download IPA by URL into Downloads, list downloaded files.
struct DownloadsView: View {
    @ObservedObject var cert: CertStore
    @State private var urlText = ""
    @State private var downloading = false
    @State private var percent = -1
    @State private var message = ""
    @State private var files: [URL] = []
    @State private var showLinkDialog = false
    @State private var downloader = IPAFileDownloader()

    var body: some View {
        NavigationStack {
            List {
                Section("已下载") {
                    // 下载任务只在下载进行中出现，平时不占位置。
                    if downloading {
                        VStack(spacing: 10) {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(downloadLabel).font(.subheadline)
                                Spacer()
                            }
                            Button(role: .destructive) {
                                downloader.cancel()
                            } label: {
                                HStack {
                                    Spacer()
                                    Text("取消下载")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                }
                            }
                        }
                    }
                    if !message.isEmpty {
                        Text(message).textSecondary(.caption)
                    }
                    if files.isEmpty {
                        Text("暂无下载文件").foregroundStyle(.secondary)
                    }
                    ForEach(files, id: \.path) { url in
                        Button {
                            do {
                                let meta = try ProjectStore.create(from: url)
                                message = "已创建工作区「\(meta.name)」，在「应用 → 未签名」点它开始签名"
                            } catch {
                                message = "创建项目失败：\(error.localizedDescription)"
                            }
                        } label: {
                            HStack(spacing: 12) {
                                SignedIconView(url: url)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(url.lastPathComponent).textPrimary().lineLimit(1)
                                    Text(metaText(url)).textMeta().lineLimit(2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeDelete {
                            try? FileManager.default.removeItem(at: url)
                            reload()
                        }
                    }
                }
            }
            .keyboardDismissOnScroll()
            .topEdgeBlur()
            .navigationTitle("下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showLinkDialog = true
                    } label: {
                        Image(systemName: "link.badge.plus")
                    }
                    .disabled(downloading)
                    .accessibilityLabel("添加下载链接")
                }
            }
            .onAppear { reload() }
            .onReceive(NotificationCenter.default.publisher(for: .filesChanged)) { _ in
                reload()
            }
            .alert("通过链接下载", isPresented: $showLinkDialog) {
                TextField("IPA 下载链接", text: $urlText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("取消", role: .cancel) {}
                Button("开始下载") { download() }
            }
        }
    }
    private func metaText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        guard let date else { return sizeText }
        return "\(sizeText) · \(Stamp.date(date))"
    }
    private func downloadDate(_ url: URL) -> Date {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date) ?? .distantPast
    }
    private func reload() {
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: FileStore.downloads.path)) ?? []
        files = names.map { FileStore.downloads.appendingPathComponent($0) }
            .sorted { downloadDate($0) > downloadDate($1) }
    }
    private var downloadLabel: String {
        percent >= 0 ? "下载中 \(percent)%" : "下载中…"
    }

    /// 「12.4 MB / 28.9 MB · 3.2 MB/s」
    /// 短链（如 .../s/UX4JmGjZLe）没有扩展名，落盘时补成 .ipa，
    /// 否则未签名/文件/批量按扩展名过滤时看不到这个文件。
    private func localName(for url: URL) -> String {
        var name = url.lastPathComponent
        if name.isEmpty || name == "/" { name = "download" }
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        if !["ipa", "tipa"].contains(ext) { name += ".ipa" }
        return name
    }

    private func downloadLine(received: Int64, total: Int64, speed: Double) -> String {
        var line = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        if total > 0 {
            line += " / " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        }
        if speed > 0 {
            line += " · " + ByteCountFormatter.string(fromByteCount: Int64(speed),
                                                      countStyle: .file) + "/s"
        }
        return "正在下载 " + line
    }

    private func download() {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespaces)) else {
            message = "链接不对"
            return
        }
        let guess = localName(for: url)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("download-\(UUID().uuidString).ipa")
        downloading = true
        percent = 0
        message = "正在下载 0 B"
        Task {
            do {
                _ = try await downloader.download(from: url, to: tmp) { received, total, speed in
                    if total > 0 {
                        percent = Int((Double(received) / Double(total) * 100).rounded())
                    }
                    message = downloadLine(received: received, total: total, speed: speed)
                }
                try SignedLibrary.shared.validateIPA(tmp)
                let dest = FileStore.uniqueDestination(in: FileStore.downloads,
                                                       preferredName: guess)
                try FileManager.default.moveItem(at: tmp, to: dest)
                downloading = false
                percent = -1
                message = "下载完成：\(dest.lastPathComponent)"
                urlText = ""
                reload()
                NotificationCenter.default.post(name: .filesChanged, object: nil)
            } catch {
                downloading = false
                percent = -1
                message = IPAFileDownloader.isCancelled(error)
                    ? "已取消下载" : "下载失败：\(error.localizedDescription)"
            }
        }
    }
}
