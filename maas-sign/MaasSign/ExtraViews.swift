import SwiftUI

/// 项目: imported IPA workspaces, like LCSign project detail.
struct ProjectsView: View {
    @ObservedObject var cert: CertStore
    @State private var projects: [ProjectMeta] = []
    @State private var importing = false
    @State private var message = ""

    var body: some View {
        NavigationStack {
            List {
                if projects.isEmpty {
                    ContentUnavailableView("还没有项目", systemImage: "shippingbox",
                        description: Text("点右上角 + 导入 IPA，解包成项目后可改名、加插件、选证书再签名。"))
                }
                ForEach(projects) { meta in
                    NavigationLink {
                        ProjectDetailView(meta: meta, cert: cert)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(meta.name).font(.headline).lineLimit(1)
                            Text("v\(meta.version) · \(meta.bundleId) · 插件 \(meta.plugins.count)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { ProjectStore.delete(projects[i]) }
                    reload()
                }
                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("项目")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { importing = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { urls in
                    guard let url = urls.first else { return }
                    do {
                        _ = try ProjectStore.create(from: url)
                        message = ""
                    } catch {
                        message = "导入失败：\(error.localizedDescription)"
                    }
                    reload()
                }
            }
            .onAppear { reload() }
        }
    }
    private func reload() { projects = ProjectStore.list() }
}

struct ProjectDetailView: View {
    @State var meta: ProjectMeta
    @ObservedObject var cert: CertStore
    @StateObject private var installer = Installer()
    @State private var addingPlugin = false
    @State private var showInstall = false
    @State private var showDeps = false
    @State private var busy = false
    @State private var status = ""
    @AppStorage("auto-install") private var autoInstall = true

    var body: some View {
        List {
            Section("应用信息") {
                TextField("名称", text: $meta.name)
                TextField("包名", text: $meta.bundleId)
                    .autocapitalization(.none)
                TextField("版本号", text: $meta.version)
            }
            Section("输出") {
                TextField("输出文件名", text: $meta.outputName)
                Picker("导出格式", selection: $meta.outputFormat) {
                    Text("IPA").tag("ipa")
                    Text("TIPA").tag("tipa")
                }.pickerStyle(.segmented)
                Picker("压缩级别", selection: $meta.fastCompression) {
                    Text("快速").tag(true)
                    Text("标准").tag(false)
                }.pickerStyle(.segmented)
            }
            Section("已注入插件") {
                if meta.plugins.isEmpty {
                    Text("还没有插件，点下面添加 dylib。")
                        .foregroundStyle(.secondary)
                }
                ForEach(meta.plugins, id: \.self) { name in
                    Text(name).lineLimit(1)
                }
                .onDelete { offsets in
                    for i in offsets {
                        try? FileManager.default.removeItem(
                            at: ProjectStore.pluginsDir(meta.id)
                                .appendingPathComponent(meta.plugins[i]))
                    }
                    meta.plugins.remove(atOffsets: offsets)
                    save()
                }
                Button("添加插件") { addingPlugin = true }
                Toggle("同时注入扩展", isOn: $meta.injectIntoExtensions)
                Toggle("移除扩展", isOn: $meta.removeExtensions)
            }
            Section("签名证书") {
                Picker("证书", selection: $meta.certSlotId) {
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
        .onChange(of: meta.name) { save() }
        .onChange(of: meta.bundleId) { save() }
        .onChange(of: meta.version) { save() }
        .onChange(of: meta.outputName) { save() }
        .onChange(of: meta.outputFormat) { save() }
        .onChange(of: meta.fastCompression) { save() }
        .onChange(of: meta.certSlotId) { save() }
        .onChange(of: meta.injectIntoExtensions) { save() }
        .onChange(of: meta.removeExtensions) { save() }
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
                        meta.plugins.append(url.lastPathComponent)
                    }
                }
                save()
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
        .onChange(of: installer.installStatus) { text in
            if !text.isEmpty { status = text }
        }
    }

    private var deps: [String] {
        guard let app = ProjectStore.appURL(meta) else { return [] }
        return MachODeps.list(appURL: app)
    }
    private func save() { ProjectStore.save(meta) }
    private func sign() {
        save()
        busy = true
        status = "准备中…"
        Task {
            do {
                let signed = try await SigningService().signProject(
                    meta: meta, cert: cert) { stage in
                    Task { @MainActor in status = stage.rawValue }
                }
                await MainActor.run {
                    busy = false
                    if autoInstall {
                        do {
                            try installer.prepare(signed)
                            status = installer.installStatus
                            showInstall = true
                        } catch {
                            status = "已签名，安装准备失败：\(error.localizedDescription)"
                        }
                    } else {
                        status = "签名完成，已存入「应用-已签名」"
                    }
                }
            } catch {
                await MainActor.run {
                    busy = false
                    status = "失败：\(error.localizedDescription)"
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
                        AsyncImage(url: record.iconURL.flatMap(URL.init)) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { Color.gray.opacity(0.3) }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(record.name)  \(record.version)")
                                .font(.headline).lineLimit(1)
                            Text("\(record.bundleId)  已签名")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(sizeText(record)) · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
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
        .onAppear { library.load() }
    }
    private func sizeText(_ record: SignedRecord) -> String {
        let size = (try? FileManager.default.attributesOfItem(
            atPath: library.fileURL(record).path)[.size] as? Int) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

/// 文件: InputFile / Output / Projects folders.
struct FilesView: View {
    @ObservedObject var cert: CertStore
    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    FileBrowserView(root: FileStore.input, title: "InputFile", cert: cert)
                } label: { folderRow("InputFile", "导入的 IPA / dylib") }
                NavigationLink {
                    FileBrowserView(root: FileStore.output, title: "Output", cert: cert)
                } label: { folderRow("Output", "签好的包") }
                NavigationLink {
                    FileBrowserView(root: FileStore.projects, title: "Projects", cert: cert)
                } label: { folderRow("Projects", "项目工作区") }
            }
            .navigationTitle("文件")
        }
    }
    private func folderRow(_ name: String, _ sub: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(sub).font(.caption).foregroundStyle(.secondary)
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
            Image(systemName: isDir ? "folder.fill" : "doc.fill")
                .foregroundStyle(isDir ? .orange : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(1)
                Text(detail(url, isDir: isDir))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func detail(_ url: URL, isDir: Bool) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let date = (attrs?[.modificationDate] as? Date)?
            .formatted(date: .abbreviated, time: .shortened) ?? ""
        if isDir { return "\(date) · 文件夹" }
        let size = (attrs?[.size] as? Int) ?? 0
        return "\(date) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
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
            showInstall = true
        } catch {
            status = "失败：\(error.localizedDescription)"
        }
    }
}

/// 设置: certificates, defaults, storage, update check, logs, about.
struct SettingsView: View {
    @ObservedObject var cert: CertStore
    @AppStorage("auto-install") private var autoInstall = true
    @State private var updateText = ""
    @State private var checking = false

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        CertView(cert: cert)
                    } label: {
                        HStack {
                            Label("签名证书", systemImage: "key.fill")
                            Spacer()
                            Text(cert.hasP12 && cert.hasProfile
                                 ? "已导入 \(cert.slots.count) 张" : "未就绪")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let summary = cert.profileSummary {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("应用配置") {
                    Toggle("签名后自动安装", isOn: $autoInstall)
                    Text("关掉后签名只存入「项目」，在项目页手动安装或导出。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("软件设置") {
                    LabeledContent("版本", value: version)
                    Button {
                        Task { await checkUpdate() }
                    } label: {
                        HStack {
                            Text("检查更新")
                            if checking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(checking)
                    if !updateText.isEmpty {
                        Text(updateText).font(.caption).foregroundStyle(.secondary)
                    }
                    ShareLink(item: LogStore.url) {
                        Label("导出日志", systemImage: "doc.text")
                    }
                }
                Section {
                    Text("MaasSign 自用签名工具，搭配自己的 IPA 源。证书只存在本机。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .onAppear { cert.refresh() }
        }
    }

    private func checkUpdate() async {
        checking = true
        defer { checking = false }
        let url = URL(string: "https://api.github.com/repos/mrsojn18-spec/tg-ipa-notify/releases?per_page=10")!
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
            let tags = list.compactMap { $0["tag_name"] as? String }
                .filter { $0.hasPrefix("maas-sign-v") }
            let latest = tags.first?.replacingOccurrences(of: "maas-sign-v", with: "") ?? ""
            if latest.isEmpty {
                updateText = "没查到版本信息"
            } else if latest == version {
                updateText = "已是最新版 v\(version)"
            } else {
                updateText = "有新版 v\(latest)（当前 v\(version)），到 GitHub Release 下载"
            }
        } catch {
            updateText = "检查失败：\(error.localizedDescription)"
        }
    }
}


struct IdentifiableFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Import a local IPA, sign it with options, install or store it.
struct ImportSignView: View {
    let file: URL
    @ObservedObject var cert: CertStore
    @State private var options = SignOptions()
    @State private var showDylibPicker = false
    @State private var status = ""
    @State private var busy = false
    @StateObject private var installer = Installer()
    @State private var showInstall = false
    @AppStorage("auto-install") private var autoInstall = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("文件") {
                    Text(file.lastPathComponent)
                }
                Section("签名选项（留空用原值）") {
                    TextField("自定义名称", text: $options.customName)
                    TextField("自定义包名 Bundle ID", text: $options.customBundleId)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("自定义版本号", text: $options.customVersion)
                        .autocorrectionDisabled()
                    Toggle("移除扩展（PlugIns/Watch）", isOn: $options.removeExtensions)
                }
                Section("注入 dylib") {
                    ForEach(options.injectionFiles, id: \.path) { file in
                        Text(file.lastPathComponent)
                    }
                    .onDelete { options.injectionFiles.remove(atOffsets: $0) }
                    Button("添加 dylib 文件") { showDylibPicker = true }
                    Toggle("同时注入扩展", isOn: $options.injectIntoExtensions)
                }
                Section {
                    Button {
                        Task { await sign() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() }
                            Text(busy ? "处理中…" : "签名").bold()
                            Spacer()
                        }
                    }
                    .disabled(busy)
                    if !status.isEmpty {
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("导入 IPA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .sheet(isPresented: $showInstall) {
                if let url = installer.installURL {
                    SafariView(url: url).ignoresSafeArea()
                }
            }
            .sheet(isPresented: $showDylibPicker) {
                DocumentPicker { urls in
                    options.injectionFiles.append(contentsOf:
                        urls.filter { $0.pathExtension.lowercased() == "dylib" })
                }
            }
            .onChange(of: installer.payloadStarted) { started in
                if started { showInstall = false }
            }
            .onChange(of: installer.installStatus) { text in
                if !text.isEmpty { status = text }
            }
        }
    }

    private func sign() async {
        guard cert.hasP12, cert.hasProfile else {
            status = "先在「设置 → 签名证书」导入证书"
            return
        }
        busy = true
        defer { busy = false }
        do {
            let signed = try await SigningService().signLocalPack(
                file: file, cert: cert, options: options) { stage in
                Task { @MainActor in status = stage.rawValue + "…" }
            }
            if autoInstall {
                try installer.prepare(signed)
                status = installer.installStatus
                showInstall = true
            } else {
                status = "已签名，已存入「项目」"
            }
        } catch {
            status = "失败：\(error.localizedDescription)"
            LogStore.append("导入签名失败 \(file.lastPathComponent)：\(error.localizedDescription)")
        }
    }
}
