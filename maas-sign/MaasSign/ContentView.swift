import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        init(_ parent: DocumentPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
            parent.dismiss()
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

struct ContentView: View {
    @StateObject private var store = SourceStore()
    @StateObject private var cert = CertStore()
    @State private var query = ""
    @State private var tab = 0
    @State private var appSegment = 0

    var body: some View {
        TabView(selection: $tab) {
            ProjectsView(cert: cert)
                .tabItem { Label("项目", systemImage: "shippingbox") }
                .tag(0)
            appsTab
                .tabItem { Label("应用", systemImage: "square.grid.2x2") }
                .tag(1)
            FilesView(cert: cert)
                .tabItem { Label("文件", systemImage: "folder") }
                .tag(2)
            SettingsView(cert: cert)
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(3)
        }
    }

    private var appsTab: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $appSegment) {
                    Text("源").tag(0)
                    Text("已签名").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                if appSegment == 0 {
                    sourceListContent
                } else {
                    SignedAppsView()
                }
            }
            .navigationTitle("应用")
        }
    }

    private var filtered: [SourceApp] {
        query.isEmpty ? store.apps
            : store.apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var sourceListContent: some View {
            List(filtered) { app in
                NavigationLink {
                    AppDetailView(app: app, cert: cert)
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: app.iconURL) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            Color.gray.opacity(0.3)
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name).font(.headline).lineLimit(1)
                            Text(app.subtitle)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("v\(app.version) · \(app.size) · iOS \(app.min_os)+")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索 App")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        tab = 3
                    } label: {
                        Image(systemName: cert.hasP12 && cert.hasProfile
                              ? "checkmark.seal.fill" : "seal")
                    }
                }
            }
            .refreshable { await store.load() }
            .task { if store.apps.isEmpty { await store.load() } }
            .overlay {
                if store.loading && store.apps.isEmpty {
                    ProgressView("加载源…")
                } else if let error = store.error, store.apps.isEmpty {
                    ContentUnavailableView("加载失败", systemImage: "wifi.slash",
                                           description: Text(error))
                }
            }
    }
}

struct AppDetailView: View {
    let app: SourceApp
    @ObservedObject var cert: CertStore
    @State private var status = ""
    @State private var busy = false
    @StateObject private var installer = Installer()
    @State private var showInstall = false
    @AppStorage("auto-install") private var autoInstall = true
    @State private var options = SignOptions()
    @State private var showDylibPicker = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AsyncImage(url: app.iconURL) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { Color.gray.opacity(0.3) }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.title3.bold())
                        Text(app.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("信息") {
                LabeledContent("版本", value: app.version)
                LabeledContent("大小", value: app.size)
                LabeledContent("最低系统", value: "iOS \(app.min_os)+")
                LabeledContent("更新", value: String(app.date.prefix(10)))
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
                    Task { await downloadAndSign() }
                } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView() }
                        Text(busy ? "处理中…" : "签名安装").bold()
                        Spacer()
                    }
                }
                .disabled(busy || app.downloadURL == nil)
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let repo = app.repoURL {
                Section {
                    Link("作者仓库", destination: repo)
                }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInstall) {
            if let url = installer.installURL {
                SafariView(url: url)
                    .ignoresSafeArea()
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

    private func downloadAndSign() async {
        guard cert.hasP12, cert.hasProfile else {
            status = "先在「设置 → 签名证书」导入证书（p12 + 描述文件）"
            return
        }
        busy = true
        defer { busy = false }
        do {
            let signed = try await SigningService().downloadSignPack(
                app: app, cert: cert, options: options) { stage in
                Task { @MainActor in status = stage.rawValue + "…" }
            }
            if autoInstall {
                try installer.prepare(signed)
                status = installer.installStatus
                showInstall = true
            } else {
                status = "已签名，已存入「项目」，可在项目页安装或导出"
            }
        } catch {
            status = "失败：\(error.localizedDescription)"
            LogStore.append("签名失败 \(app.name)：\(error.localizedDescription)")
        }
    }
}

struct CertView: View {
    @ObservedObject var cert: CertStore
    @State private var importing = false
    @State private var password = ""
    @State private var message = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("证书列表（点选当前使用）") {
                    ForEach(cert.slots) { slot in
                        Button {
                            cert.selectSlot(slot.id)
                            validateMessage(prefix: "")
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(slot.name).foregroundStyle(.primary)
                                    Text(cert.slotSummary(slot))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if slot.id == cert.activeId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { cert.deleteSlot(cert.slots[i]) }
                    }
                    Button("新增一张证书") { cert.addSlot() }
                }
                Section("当前证书文件") {
                    LabeledContent("p12 证书", value: cert.hasP12 ? "已导入" : "未导入")
                    LabeledContent("描述文件", value: cert.hasProfile ? "已导入" : "未导入")
                    if let name = cert.certName {
                        LabeledContent("证书名称", value: name)
                    }
                    if let summary = cert.profileSummary {
                        LabeledContent("描述文件信息", value: summary)
                    }
                    if let info = cert.profileInfo(),
                       info.bundleScope != "*",
                       !info.bundleScope.hasSuffix(".*") {
                        Text("注意：这张描述文件只能签一个包名，签不同应用会互相覆盖。多应用共存需要包名范围为通配（*）的企业描述文件。")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Button("导入 p12 / 描述文件") { importing = true }
                }
                Section("p12 密码") {
                    SecureField(cert.passwordSaved ? "已保存，重新输入可更换" : "密码（存钥匙串）",
                                text: $password)
                    Button("保存并校验") { saveAndValidate() }
                }
                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("签名证书")
            .sheet(isPresented: $importing) {
                DocumentPicker { urls in
                    var failures: [String] = []
                    for url in urls {
                        do { try cert.importFile(url) }
                        catch { failures.append(error.localizedDescription) }
                    }
                    cert.refresh()
                    if !failures.isEmpty {
                        message = failures.joined(separator: "；")
                    } else {
                        validateMessage(prefix: "已导入。")
                    }
                }
            }
            .onAppear {
                if cert.hasP12 && cert.hasProfile {
                    validateMessage(prefix: "")
                }
            }
            .onDisappear {
                if !password.isEmpty { cert.savePassword(password) }
            }
        }
    }

    private func saveAndValidate() {
        let inKeychain = cert.savePassword(password)
        validateMessage(prefix: inKeychain ? "密码已保存。" : "密码没能存进钥匙串，本次运行内有效。")
    }

    private func validateMessage(prefix: String) {
        guard cert.hasP12, cert.hasProfile else {
            message = prefix + "p12 和描述文件都导入后会自动校验。"
            return
        }
        do {
            let info = try cert.validate()
            message = prefix + "校验通过：\(info.name)，包名范围 \(info.bundleScope)，可以签名。"
        } catch {
            message = prefix + "校验没过：\(error.localizedDescription)"
        }
    }
}
