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
    @AppStorage("default-tab") private var tab = 0
    @AppStorage("accent") private var accent = "red"
    @AppStorage("tab-order") private var tabOrder = "0,1,2,3,4"
    @State private var appSegment = 0
    @State private var sourceSegment = 0
    @State private var importMessage = ""
    @State private var searchCollapsed = true
    @FocusState private var searchFocused: Bool

    init() {
        Self.applyTabBarTint(UserDefaults.standard.string(forKey: "accent") ?? "red")
    }

    /// 只把底栏的选中图标与文字染成主题色，正文文字保持系统色。
    private static func applyTabBarTint(_ name: String) {
        let color = UIColor(AccentColor.color(name))
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        let item = UITabBarItemAppearance()
        item.selected.iconColor = color
        item.selected.titleTextAttributes = [.foregroundColor: color]
        appearance.stackedLayoutAppearance = item
        appearance.inlineLayoutAppearance = item
        appearance.compactInlineLayoutAppearance = item
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        TabView(selection: $tab) {
            ForEach(tabOrder.split(separator: ",").compactMap { Int($0) },
                    id: \.self) { id in
                tabContent(id)
            }
        }
        // 文字与按钮保持系统默认色，主题色只作用到底栏与图标。
        .tint(.primary)
        .id(accent)
        .onChange(of: accent) { _, newValue in
            Self.applyTabBarTint(newValue)
        }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let dest = FileStore.input.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                importMessage = "已导入 \(url.lastPathComponent)，在「应用-未签名」里签名"
                tab = 1
            }
        }
        .alert("导入", isPresented: .constant(!importMessage.isEmpty)) {
            Button("好") { importMessage = "" }
        } message: { Text(importMessage) }
        .onChange(of: tab) { _, _ in
            searchFocused = false
        }
    }

    @ViewBuilder
    private func tabContent(_ id: Int) -> some View {
        switch id {
        case 1:
            AppsTabView(cert: cert)
                .tabItem { Label("应用", systemImage: "square.grid.2x2") }
                .tag(1)
        case 2:
            FilesView(cert: cert)
                .tabItem { Label("文件", systemImage: "folder") }
                .tag(2)
        case 3:
            DownloadsView(cert: cert)
                .tabItem { Label("下载", systemImage: "arrow.down.circle") }
                .tag(3)
        case 4:
            SettingsView(cert: cert)
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
        default:
            NavigationStack { sourceListContent }
                .tabItem { Label("应用源", systemImage: "bag") }
                .tag(0)
        }
    }

    private var filtered: [SourceApp] {
        let list = sourceSegment == 0 ? store.apps : store.tgApps
        return query.isEmpty ? list
            : list.filter { $0.name.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query) }
    }

    private var sourceListContent: some View {
        VStack(spacing: 0) {
            Picker("", selection: $sourceSegment) {
                Text("开源源").tag(0)
                Text("Telegram").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            // 搜索框常驻挂载：只改高度与透明度，绝不销毁 TextField，
            // 否则聚焦时一旦被移除，焦点丢失、键盘闪退。
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索 App", text: $query)
                    .focused($searchFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .padding(.bottom, 8)
            .frame(height: searchCollapsed ? 0 : nil, alignment: .top)
            .opacity(searchCollapsed ? 0 : 1)
            .clipped()
            .allowsHitTesting(!searchCollapsed)
            .animation(.easeInOut(duration: 0.2), value: searchCollapsed)
            ScrollView {
                LazyVStack(spacing: 12) {
                    if filtered.isEmpty && !query.isEmpty {
                        VStack(spacing: 10) {
                            Text("没有匹配的 App")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("清除搜索") { query = "" }
                                .buttonStyle(.bordered)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                    }
                    ForEach(filtered) { app in
                        NavigationLink {
                            if sourceSegment == 0 {
                                AppDetailView(app: app, cert: cert)
                            } else {
                                TelegramAppDetailView(app: app)
                            }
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
                                        .foregroundStyle(.primary)
                                    Text(app.subtitle)
                                        .font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    Text("v\(app.version) · \(app.size) · iOS \(app.min_os)+")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                            .contentShape(Rectangle())
                        }
                        .simultaneousGesture(TapGesture().onEnded {
                            searchFocused = false
                        })
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.immediately)
            .simultaneousGesture(TapGesture().onEnded {
                searchFocused = false
            })
            .onDisappear { searchFocused = false }
            .refreshable { await store.load() }
        }
        .navigationTitle("应用源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        searchCollapsed = false
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        searchFocused = true
                    }
                } label: {
                    // 查询还在生效时用实心图标提示，收起的只是输入框本身。
                    Image(systemName: query.isEmpty ? "magnifyingglass"
                                                    : "magnifyingglass.circle.fill")
                }
            }
        }
        .task { if store.apps.isEmpty { await store.load() } }
        .onChange(of: sourceSegment) { _, _ in
            searchFocused = false
        }
        .onChange(of: searchFocused) { _, focused in
            if focused {
                withAnimation(.easeInOut(duration: 0.2)) { searchCollapsed = false }
            } else {
                collapseSearch()
            }
        }
        .overlay {
            if store.loading && store.apps.isEmpty {
                ProgressView("加载源…")
            } else if let error = store.error, store.apps.isEmpty {
                ContentUnavailableView("加载失败", systemImage: "wifi.slash",
                                       description: Text(error))
            }
        }
    }

    /// 只要不是打字（滚列表、点空白、点卡片、切分段、切 Tab、键盘收起）
    /// 都会失去焦点，统一在这里把搜索框收回导航栏，并清掉输入内容，
    /// 下次展开要重新输入。
    private func collapseSearch() {
        guard !searchCollapsed else { return }
        query = ""
        withAnimation(.easeInOut(duration: 0.2)) {
            searchCollapsed = true
        }
    }
}

struct AppDetailView: View {
    @State private var signLogShow = false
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
        .keyboardDismissOnScroll()
        .keyboardDoneBar()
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
        .onChange(of: installer.needsSafari) { needed in
            if needed { showInstall = true }
        }
        .onChange(of: installer.installStatus) { text in
            if !text.isEmpty { status = text }
        }
        .sheet(isPresented: $signLogShow) { SignLogView() }
        .onChange(of: SignLog.shared.show) { show in
            if show { signLogShow = true }
        }
    }

    private func downloadAndSign() async {
        guard cert.hasP12, cert.hasProfile else {
            status = "先在「设置 → 签名证书」导入证书（p12 + 描述文件）"
            return
        }
        busy = true
        defer { busy = false }
        SignLog.shared.begin(app.name)
        SignLog.shared.log("System", "版本 \(app.version)")
        do {
            let signed = try await SigningService().downloadSignPack(
                app: app, cert: cert, options: options) { stage in
                Task { @MainActor in
                    status = stage.rawValue + "…"
                    SignLog.shared.log("Signer", stage.rawValue)
                }
            }
            SignLog.shared.log("Signer", "签名完成 \(signed.name) \(signed.version)")
            SignLog.shared.installAction = { [installer] in
                try? installer.prepare(signed)
            }
            if autoInstall {
                SignLog.shared.log("Install", "唤起系统安装…")
                try installer.prepare(signed)
                status = installer.installStatus
            } else {
                status = "已签名，已存入「应用-已签名」"
            }
            SignLog.shared.finish(ok: true, file: signed.ipaURL)
        } catch {
            status = "失败：\(error.localizedDescription)"
            SignLog.shared.log("System", "失败：\(error.localizedDescription)")
            SignLog.shared.finish(ok: false)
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
                    Button("导入 p12 / 描述文件") { importing = true }
                    if cert.hasProfile {
                        NavigationLink("证书详情") { CertDetailView(cert: cert) }
                    }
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
            .keyboardDismissOnScroll()
            .keyboardDoneBar()
            .navigationTitle("签名证书")
            .navigationBarTitleDisplayMode(.inline)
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


/// Telegram channel app detail: file lives inside Telegram, no direct IPA link.
struct TelegramAppDetailView: View {
    let app: SourceApp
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
                        Text(app.name).font(.headline)
                        Text(app.subtitle).font(.caption)
                            .foregroundStyle(.secondary)
                        Text("v\(app.version) · \(app.size)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                if let url = app.telegramURL {
                    Link(destination: url) {
                        Label("去 Telegram 下载", systemImage: "paperplane.fill")
                    }
                }
                if let url = app.officialURL {
                    Link(destination: url) {
                        Label("官方源", systemImage: "arrow.up.forward.app")
                    }
                }
            }
            Section {
                Text("Telegram 里的 IPA 没有直链，没法在 MaasSign 里直接下载签名。在 Telegram 里下载完，点文件分享到 MaasSign，或存到「文件」后在 MaasSign「文件」页导入，就能签名安装。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
    }
}
