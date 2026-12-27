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

    var body: some View {
        List {
            Section("应用信息") {
                TextField("名称", text: metaBinding.name)
                TextField("包名", text: metaBinding.bundleId)
                    .autocapitalization(.none)
                TextField("版本号", text: metaBinding.version)
            }
            Section("输出") {
                TextField("输出文件名", text: metaBinding.outputName)
                Picker("导出格式", selection: metaBinding.outputFormat) {
                    Text("IPA").tag("ipa")
                    Text("TIPA").tag("tipa")
                }.pickerStyle(.segmented)
                Picker("压缩级别", selection: metaBinding.fastCompression) {
                    Text("快速").tag(true)
                    Text("标准").tag(false)
                }.pickerStyle(.segmented)
            }
            Section("插件") {
                Toggle("使用全局插件", isOn: metaBinding.useGlobalPlugins)
                if meta.useGlobalPlugins {
                    if !meta.plugins.isEmpty {
                        Text("项目内仍保留 \(meta.plugins.count) 个插件；开启全局后，签名时只使用全局启用列表。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    NavigationLink { PluginManagerView() } label: {
                        LabeledContent("全局启用", value: "\(PluginManager.shared.enabledPlugins.count) 个")
                    }
                    Text("全局插件的启用、排序、依赖和架构检查统一在插件管理中维护。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    if meta.plugins.isEmpty {
                        Text("还没有插件，点下面添加 dylib。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(meta.plugins, id: \.self) { name in
                        let arch = pluginArchitecture(for: name)
                        let missingDependencies = pluginDependencyIssues(for: name)
                        let mismatch = !arch.isEmpty
                            && !arch.localizedCaseInsensitiveContains("arm64")
                            && !arch.localizedCaseInsensitiveContains("universal")
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(name).lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(arch.isEmpty ? "架构未知" : arch)
                                    if mismatch {
                                        Text("架构可能不匹配")
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                if !missingDependencies.isEmpty {
                                    Text("缺少依赖：\(missingDependencies.joined(separator: ", "))")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                            Button(role: .destructive) {
                                removeProjectPlugin(name)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button("添加插件") { addingPlugin = true }
                }
                Toggle("同时注入扩展", isOn: metaBinding.injectIntoExtensions)
                Toggle("移除扩展", isOn: metaBinding.removeExtensions)
            }
            Section("签名证书") {
                Picker("证书", selection: metaBinding.certSlotId) {
                    Text("当前证书").tag("")
                    ForEach(cert.slots) { slot in
                        Text(slot.name).tag(slot.id)
                    }
                }
            }
            Section {
                Button("主程序依赖（\(deps.count) 条）") { showDeps = true }
                NavigationLink("浏览工作区文件夹") {
                    FileBrowserView(root: ProjectStore.workDir(meta.id),
                                    title: "工作区", cert: cert)
                }
            }
            Section {
                Button {
                    sign()
                } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView() }
                        Text(busy ? "处理中…" : "签名并安装").bold()
                        Spacer()
                    }
                }
                .disabled(busy)
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("项目详情")
        .navigationBarTitleDisplayMode(.inline)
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
                    .navigationTitle("主程序依赖")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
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

/// 应用-已签名: signed packages list with multi-select delete.
struct SignedAppsView: View {
    @ObservedObject private var library = SignedLibrary.shared
    @State private var selection = Set<String>()
    @State private var editing = false
    @State private var infoRecord: SignedRecord?

    var body: some View {
        List(selection: $selection) {
            if library.records.isEmpty {
                Text("还没有签好的应用").foregroundStyle(.secondary)
            }
            ForEach(library.records) { record in
                NavigationLink {
                    RecordDetailView(record: record)
                } label: {
                    HStack(spacing: 12) {
                        SignedIconView(url: SignedLibrary.shared.fileURL(record),
                                       remoteURL: record.iconURL.flatMap(URL.init))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(record.name)  \(record.version)")
                                .font(.headline).lineLimit(1)
                            Text("\(record.bundleId)  已签名")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(sizeText(record)) · 签名时间 \(record.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            infoRecord = record
                        } label: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .tag(record.id)
            }
            .onDelete { offsets in
                for i in offsets { library.delete(library.records[i]) }
            }
        }
        .environment(\.editMode, .constant(editing ? .active : .inactive))
        .toolbar {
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
        .sheet(item: $infoRecord) { record in
            SignedInfoView(record: record)
        }
        .onAppear { library.load() }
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
    @State private var localIcon: URL?
    @State private var remoteIcon: URL?

    var body: some View {
        Group {
            if let localIcon, let image = UIImage(contentsOfFile: localIcon.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let remoteIcon {
                AsyncImage(url: remoteIcon) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.gray.opacity(0.3)
                }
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
            guard let remoteURL else { return }
            let (data, _) = try? await URLSession.shared.data(from: remoteURL)
            remoteIcon = data.flatMap { UIImage(data: $0) }.flatMap {
                let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("icon-cache", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file = dir.appendingPathComponent(StableHash.sha256Hex(remoteURL.absoluteString) + ".png")
                try? data.write(to: file, options: .atomic)
                return file
            }
        }
    }
}

/// 文件: search + 应用/插件/下载/其他 segments.
struct FilesView: View {
    @State private var searchShown = false
    @FocusState private var searchFocused: Bool
    @ObservedObject var cert: CertStore
    @State private var segment = 0
    @State private var query = ""
    @State private var items: [URL] = []
    @State private var importing = false
    @State private var message = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $segment) {
                    Text("应用").tag(0)
                    Text("插件").tag(1)
                    Text("下载").tag(2)
                    Text("其他").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                if searchShown {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("搜索", text: $query)
                            .focused($searchFocused)
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(10)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
                List {
                    if filtered.isEmpty {
                        Text("暂无文件，点左上角菜单导入").foregroundStyle(.secondary)
                    }
                    ForEach(filtered, id: \.path) { url in
                        fileRow(url)
                            .swipeActions {
                                Button("删除", role: .destructive) {
                                    try? FileManager.default.removeItem(at: url)
                                    SignedLibrary.shared.load()
                                    reload()
                                }
                            }
                    }
                    if !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                    Section("文件夹") {
                        NavigationLink("InputFile") {
                            FileBrowserView(root: FileStore.input, title: "InputFile", cert: cert)
                        }
                        NavigationLink("Output") {
                            FileBrowserView(root: FileStore.output, title: "Output", cert: cert)
                        }
                        NavigationLink("Projects") {
                            FileBrowserView(root: FileStore.projects, title: "Projects", cert: cert)
                        }
                        NavigationLink("Downloads") {
                            FileBrowserView(root: FileStore.downloads, title: "Downloads", cert: cert)
                        }
                    }
                }
            }
            .navigationTitle("文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("导入文件") { importing = true }
                        Button("刷新") { reload() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation { searchShown.toggle() }
                        if searchShown { searchFocused = true }
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { urls in
                    for url in urls {
                        let scoped = url.startAccessingSecurityScopedResource()
                        let dest = FileStore.input.appendingPathComponent(url.lastPathComponent)
                        try? FileManager.default.removeItem(at: dest)
                        try? FileManager.default.copyItem(at: url, to: dest)
                        if scoped { url.stopAccessingSecurityScopedResource() }
                    }
                    reload()
                }
            }
            .onAppear { reload() }
        }
    }

    private var filtered: [URL] {
        items.filter { url in
            let ext = url.pathExtension.lowercased()
            let inSegment: Bool
            switch segment {
            case 0: inSegment = ["ipa", "tipa"].contains(ext)
            case 1: inSegment = ["dylib", "deb"].contains(ext)
            case 2: inSegment = url.path.contains("/Downloads/")
            default: inSegment = !["ipa", "tipa", "dylib", "deb"].contains(ext)
            }
            return inSegment && (query.isEmpty
                || url.lastPathComponent.localizedCaseInsensitiveContains(query))
        }
    }

    @ViewBuilder
    private func fileRow(_ url: URL) -> some View {
        let ext = url.pathExtension.lowercased()
        if ["ipa", "tipa"].contains(ext) {
            Button {
                do {
                    let meta = try ProjectStore.create(from: url)
                    message = "已创建工作区项目「\(meta.name)」，去「应用-工作区」签名"
                } catch {
                    message = "创建项目失败：\(error.localizedDescription)"
                }
            } label: { fileLabel(url) }
            .buttonStyle(.plain)
        } else {
            HStack {
                fileLabel(url)
                Spacer()
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }
    private func fileLabel(_ url: URL) -> some View {
        HStack(spacing: 12) {
            if ["ipa", "tipa"].contains(url.pathExtension.lowercased()) {
                SignedIconView(url: url)
            } else {
                Image(systemName: "doc.fill").foregroundStyle(.secondary)
                    .frame(width: 48, height: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(1)
                Text(metaText(url))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
    private func metaText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        guard let date else { return sizeText }
        return "\(sizeText) · 导入时间 \(date.formatted(date: .abbreviated, time: .shortened))"
    }
    private func reload() {
        var all: [URL] = []
        for dir in [FileStore.input, FileStore.output, FileStore.downloads] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            all += names.filter { !$0.hasPrefix(".") && $0 != "index.json" }
                .map { dir.appendingPathComponent($0) }
        }
        items = all.sorted { $0.lastPathComponent < $1.lastPathComponent }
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
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            try? FileManager.default.removeItem(at: url)
                            SignedLibrary.shared.load()
                            reload()
                        }
                        Button("重命名") {
                            renameTarget = url
                            renameText = url.lastPathComponent
                        }
                    }
            }
            if !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索文件")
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
                    let dest = root.appendingPathComponent(url.lastPathComponent)
                    try? FileManager.default.removeItem(at: dest)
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
                Text(url.lastPathComponent).lineLimit(1)
                Text(detail(url, isDir: isDir))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
    private func detail(_ url: URL, isDir: Bool) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        let dateText = date?.formatted(date: .abbreviated, time: .shortened) ?? ""
        if isDir { return "\(dateText) · 文件夹" }
        let size = (attrs?[.size] as? Int) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        return "\(sizeText) · 导入时间 \(dateText)"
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
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Button("删除这个项目", role: .destructive) {
                    SignedLibrary.shared.delete(record)
                    dismiss()
                }
            }
        }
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
            ("unsigned", "未签名原始 IPA", "导入和下载的原始包", .yellow),
            ("plugins", "文件页插件文件", "导入的 dylib / deb 插件", .purple),
            ("other", "其他导入文件", "其他导入文件与日志", .blue),
            ("cache", "网络与系统缓存", "网络图片、URL 缓存和其他运行缓存，可清理", .blue),
        ]
    }
    private var appTotal: Int64 { sizes.values.reduce(0, +) }
    private var deviceUsed: Int64 { max(0, deviceTotal - deviceFree) }
    private var otherSystem: Int64 { max(0, deviceUsed - appTotal) }

    var body: some View {
        List {
            Section("存储空间") {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.gray.opacity(0.25))
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.gray)
                            .frame(width: geo.size.width * usedFraction)
                    }
                }
                .frame(height: 14)
                Text("已用 \(sizeText(deviceUsed)) / 共 \(sizeText(deviceTotal))")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                ForEach(categories, id: \.key) { cat in
                    HStack {
                        Circle().fill(cat.color).frame(width: 10, height: 10)
                        Text(cat.title)
                        Spacer()
                        Text(sizeText(sizes[cat.key] ?? 0))
                            .foregroundStyle(.secondary)
                        Text(percentText(sizes[cat.key] ?? 0))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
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
                HStack(spacing: 12) {
                    statCard("手机总空间", sizeText(deviceTotal))
                    statCard("本应用占用", sizeText(appTotal))
                    statCard("剩余空间", sizeText(deviceFree))
                }
            }
            Section {
                ForEach(categories, id: \.key) { cat in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cat.title).font(.headline)
                            Text(cat.detail).font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            Text(sizeText(sizes[cat.key] ?? 0)).bold()
                            Button("清理") { confirm = cat.key }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled((sizes[cat.key] ?? 0) == 0)
                        }
                    }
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
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Text("建议项目只清缓存和临时文件；证书和密码不会被删。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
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

    private var usedFraction: CGFloat {
        deviceTotal > 0 ? CGFloat(deviceUsed) / CGFloat(deviceTotal) : 0
    }
    private func statCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// 应用 tab: 未签名 / 工作区 / 已签名 segments.
struct AppsTabView: View {
    @ObservedObject var cert: CertStore
    @Binding var tab: Int
    @State private var segment = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $segment) {
                    Text("未签名").tag(0)
                    Text("工作区").tag(1)
                    Text("已签名").tag(2)
                    Text("批量").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                switch segment {
                case 1:
                    WorkspaceView()
                case 2:
                    SignedAppsView()
                case 3:
                    BatchView()
                default:
                    UnsignedAppsView(cert: cert, tab: $tab, segment: $segment)
                }
            }
            .navigationTitle("应用")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// 未签名: IPA files in InputFile/Downloads waiting to sign.
struct UnsignedAppsView: View {
    @ObservedObject var cert: CertStore
    @Binding var tab: Int
    @Binding var segment: Int
    @State private var files: [URL] = []
    @State private var importing = false
    @State private var message = ""

    var body: some View {
        Group {
            if files.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "tray")
                        .font(.system(size: 52))
                        .foregroundStyle(.secondary)
                    Text("还没有未签名的应用").font(.headline)
                    Text("从应用源下载，或在文件中选择 IPA 导入应用库")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("去应用源") { tab = 0 }
                            .buttonStyle(.borderedProminent)
                        Button("去文件导入") { tab = 2 }
                            .buttonStyle(.bordered)
                    }
                    if !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(files, id: \.path) { url in
                        Button {
                            do {
                                _ = try ProjectStore.create(from: url)
                                segment = 1
                            } catch {
                                message = "创建工作区失败：\(error.localizedDescription)"
                            }
                        } label: {
                            HStack(spacing: 12) {
                                SignedIconView(url: url)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(url.lastPathComponent).lineLimit(1)
                                    Text(metaText(url)).font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Text("去签名").font(.caption).foregroundStyle(.blue)
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                try? FileManager.default.removeItem(at: url)
                                reload()
                            }
                        }
                    }
                    if !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $importing) {
            DocumentPicker { urls in
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    let dest = FileStore.input.appendingPathComponent(url.lastPathComponent)
                    try? FileManager.default.removeItem(at: dest)
                    try? FileManager.default.copyItem(at: url, to: dest)
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
                reload()
            }
        }
        .onAppear { reload() }
    }
    private func metaText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        guard let date else { return sizeText }
        return "\(sizeText) · 导入时间 \(date.formatted(date: .abbreviated, time: .shortened))"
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
    @State private var message = ""
    @State private var files: [URL] = []

    var body: some View {
        NavigationStack {
            List {
                Section("通过链接下载") {
                    TextField("粘贴 IPA 下载链接", text: $urlText)
                        .autocapitalization(.none)
                        .keyboardType(.URL)
                    Button {
                        download()
                    } label: {
                        HStack {
                            if downloading { ProgressView() }
                            Text(downloading ? "下载中…" : "开始下载")
                        }
                    }
                    .disabled(downloading || urlText.isEmpty)
                    if !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("已下载") {
                    if files.isEmpty {
                        Text("暂无下载文件").foregroundStyle(.secondary)
                    }
                    ForEach(files, id: \.path) { url in
                        Button {
                            do {
                                let meta = try ProjectStore.create(from: url)
                                message = "已创建工作区项目「\(meta.name)」，去「应用-工作区」签名"
                            } catch {
                                message = "创建项目失败：\(error.localizedDescription)"
                            }
                        } label: {
                            HStack(spacing: 12) {
                                SignedIconView(url: url)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(url.lastPathComponent).lineLimit(1)
                                    Text(metaText(url)).font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                try? FileManager.default.removeItem(at: url)
                                reload()
                            }
                        }
                    }
                }
            }
            .navigationTitle("下载")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { reload() }
        }
    }
    private func metaText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        guard let date else { return sizeText }
        return "\(sizeText) · 下载时间 \(date.formatted(date: .abbreviated, time: .shortened))"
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
    private func download() {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespaces)) else {
            message = "链接不对"
            return
        }
        downloading = true
        message = "下载中…"
        Task {
            do {
                let (tmp, response) = try await URLSession.shared.download(from: url)
                let name = response.suggestedFilename
                    ?? url.lastPathComponent
                let dest = FileStore.downloads.appendingPathComponent(
                    name.isEmpty ? "download.ipa" : name)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                await MainActor.run {
                    downloading = false
                    message = "下载完成：\(dest.lastPathComponent)"
                    urlText = ""
                    reload()
                }
            } catch {
                await MainActor.run {
                    downloading = false
                    message = "下载失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
