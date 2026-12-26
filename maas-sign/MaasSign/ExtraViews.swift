import SwiftUI

/// 项目: signed packages that can be reinstalled or exported.
struct ProjectsView: View {
    @ObservedObject var cert: CertStore
    @ObservedObject private var library = SignedLibrary.shared
    @State private var importing = false
    @State private var importFile: IdentifiableFile?

    var body: some View {
        NavigationStack {
            List {
                if library.records.isEmpty {
                    ContentUnavailableView("还没有项目", systemImage: "shippingbox",
                        description: Text("在「应用」里签名安装后，签好的包会存在这里，可重新安装或导出。"))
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
                                Text(record.name).font(.headline).lineLimit(1)
                                Text("v\(record.version) · \(record.bundleId)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { library.delete(library.records[i]) }
                }
            }
            .navigationTitle("项目")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importing = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { urls in
                    importFile = urls.first.map(IdentifiableFile.init)
                }
            }
            .sheet(item: $importFile) { file in
                ImportSignView(file: file.url, cert: cert)
            }
            .onAppear { library.load() }
        }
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

/// 文件: local signed packages and storage cleanup.
struct FilesView: View {
    @State private var files: [(name: String, size: Int)] = []
    @State private var message = ""

    var body: some View {
        NavigationStack {
            List {
                Section("已签名包（\(totalText)）") {
                    if files.isEmpty {
                        Text("暂无文件").foregroundStyle(.secondary)
                    }
                    ForEach(files, id: \.name) { file in
                        HStack {
                            Text(file.name).lineLimit(1)
                            Spacer()
                            Text(sizeText(file.size))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets {
                            try? FileManager.default.removeItem(
                                at: SignedLibrary.shared.dir.appendingPathComponent(files[i].name))
                        }
                        SignedLibrary.shared.load()
                        reload()
                    }
                }
                Section {
                    Button("清理临时文件") { cleanTemp() }
                    if !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("文件")
            .onAppear { reload() }
        }
    }

    private var totalText: String {
        sizeText(files.reduce(0) { $0 + $1.size })
    }
    private func sizeText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    private func reload() {
        let dir = SignedLibrary.shared.dir
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        files = names.filter { $0.hasSuffix(".ipa") }.sorted().map { name in
            let size = (try? FileManager.default.attributesOfItem(
                atPath: dir.appendingPathComponent(name).path)[.size] as? Int) ?? 0
            return (name, size)
        }
    }
    private func cleanTemp() {
        let tmp = FileManager.default.temporaryDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? []
        var removed = 0
        for name in names {
            if (try? FileManager.default.removeItem(
                at: tmp.appendingPathComponent(name))) != nil { removed += 1 }
        }
        message = "已清理 \(removed) 项临时文件"
        reload()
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
