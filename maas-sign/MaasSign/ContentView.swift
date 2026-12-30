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
    @StateObject private var store = SourceStore.shared
    @StateObject private var cert = CertStore()
    @State private var query = ""
    @AppStorage("default-tab") private var tab = 0
    @AppStorage("accent") private var accent = "red"
    @AppStorage("tab-order") private var tabOrder = "0,1,2,3,4"
    @State private var showSourceManager = false
    @State private var importMessage = ""

    init() {
        GlassChrome.applyNavigationBar()
        Self.applyTabBarTint(UserDefaults.standard.string(forKey: "accent") ?? "red")
    }

    /// 只把底栏的选中图标与文字染成主题色，正文文字保持系统色。
    private static func applyTabBarTint(_ name: String) {
        let color = UIColor(AccentColor.color(name))
        if #available(iOS 26.0, *) {
            // iOS 26 背景交给系统原生 Liquid Glass，只染选中色，
            // 不用 UIKit 自定义材质覆盖。
            UITabBar.appearance().tintColor = color
            return
        }
        let appearance = UITabBarAppearance()
        // 底栏保持玻璃：背景透明 + 超薄模糊，列表内容能透出来。
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        appearance.backgroundColor = .clear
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
            let dest = FileStore.uniqueDestination(in: FileStore.input,
                                                   preferredName: url.lastPathComponent)
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                importMessage = "已导入 \(dest.lastPathComponent)，在「应用-未签名」里签名"
                tab = 1
            }
        }
        .alert("导入", isPresented: .constant(!importMessage.isEmpty)) {
            Button("好") { importMessage = "" }
        } message: { Text(importMessage) }
        .onChange(of: tab) { _, _ in
            // 切 Tab 时让文件类页面重新扫目录：下载/导入可能发生在别的页。
            NotificationCenter.default.post(name: .filesChanged, object: nil)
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

    /// 顶部栏下标与选中源 id 双向映射，选中身份以 id 为准。
    private var sourceSelection: Binding<Int> {
        Binding(
            get: { store.selectedIndex },
            set: { store.select(index: $0) }
        )
    }

    private func filtered(for source: AppSource) -> [SourceApp] {
        let list = store.apps(for: source)
        return query.isEmpty ? list
            : list.filter { $0.name.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query) }
    }

    private var sourceListContent: some View {
        // 与应用页统一：顶部栏 VStack 正常流承载（top 6 / bottom 2），
        // 各源列表并排常驻、整体平移，保留滚动位置；
        // 数据由 SourceStore 按源缓存，非当前源不重复请求。
        ZStack(alignment: .top) {
            GeometryReader { geo in
                ZStack {
                    ForEach(
                        Array(store.sources.enumerated()),
                        id: \.element.id
                    ) { index, source in
                        sourceList(for: source)
                            .offset(
                                x: CGFloat(index - store.selectedIndex)
                                    * geo.size.width
                            )
                            .allowsHitTesting(index == store.selectedIndex)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .animation(.snappy(duration: 0.38), value: store.selectedIndex)
            }
        }
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .background(Color(.systemGroupedBackground))
        .topEdgeBlur()
        .navigationLinkIndicatorVisibility(.hidden)
        .navigationTitle("应用源")
        .navigationBarTitleDisplayMode(.inline)
        .controlledTopSearch(text: $query, placeholder: "搜索 App", fieldWidth: 270)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSourceManager = true
                } label: {
                    Image(systemName: "list.bullet.rectangle")
                }
                .accessibilityLabel("管理应用源")
            }
        }
        .sheet(isPresented: $showSourceManager) {
            SourceManagerView(store: store)
        }
        .task { await store.loadSelected() }
        .onChange(of: store.selectedSourceID) { _, _ in
            Task { await store.loadSelected() }
        }
    }

    private func sourceList(for source: AppSource) -> some View {
        List {
            Section {
                if store.isLoading(source), !store.hasLoaded(source) {
                    HStack {
                        Spacer()
                        ProgressView("加载源…")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else if let error = store.error(for: source),
                          !store.hasLoaded(source) {
                    ContentUnavailableView(
                        "加载失败",
                        systemImage: "wifi.slash",
                        description: Text(error)
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else if filtered(for: source).isEmpty, !query.isEmpty {
                    VStack(spacing: 10) {
                        Text("没有匹配的 App")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("清除搜索") { query = "" }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                    .padding(.horizontal, 16)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                ForEach(filtered(for: source)) { app in
                    NavigationLink {
                        // 按源类型区分业务：普通源可下载签名，
                        // Telegram 源跳 Telegram 下载后分享导入。
                        if source.kind == .telegram {
                            TelegramAppDetailView(app: app)
                        } else {
                            AppDetailView(app: app, cert: cert)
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
                                Text(app.name).textPrimary().lineLimit(1)
                                Text(app.subtitle).textSecondary()
                                    .lineLimit(2)
                                Text("v\(app.version) · \(app.size) · iOS \(app.min_os)+").textMeta()
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            } header: {
                FloatingSegmentHeader(
                    selection: sourceSelection,
                    titles: store.sources.map(\.name),
                    topPadding: 0,
                    bottomPadding: 0
                )
            }
        }
        .listStyle(.plain)
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.load(source, force: true) }
        .background(Color(.systemGroupedBackground))
        .topEdgeBlur()
    }
}

/// 应用源管理：添加（验证成功才保存）、删除自定义源。内置源不可删。
struct SourceManagerView: View {
    @ObservedObject var store: SourceStore
    @Environment(\.dismiss) private var dismiss

    @State private var newName = ""
    @State private var newURL = ""
    @State private var adding = false
    @State private var addError = ""
    @State private var renaming: AppSource?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section("应用源") {
                    ForEach(store.sources) { source in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                Text(source.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if source.isBuiltIn {
                                Text("内置")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if source.id == store.selectedSourceID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !source.isBuiltIn {
                                Button(role: .destructive) {
                                    store.deleteSource(id: source.id)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                .tint(.red)

                                Button("改名") {
                                    renameText = source.name
                                    renaming = source
                                }
                                .tint(.blue)
                            }
                        }
                        .contextMenu {
                            if !source.isBuiltIn {
                                Button("改名") {
                                    renameText = source.name
                                    renaming = source
                                }
                                Button("删除", role: .destructive) {
                                    store.deleteSource(id: source.id)
                                }
                            }
                        }
                        .onTapGesture { store.select(id: source.id) }
                    }
                }

                Section("添加应用源") {
                    TextField("名称", text: $newName)
                    TextField("JSON 地址（https://…）", text: $newURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        addSource()
                    } label: {
                        if adding {
                            HStack {
                                ProgressView()
                                Text("验证中…")
                            }
                        } else {
                            Text("验证并添加")
                        }
                    }
                    .disabled(adding)
                    if !addError.isEmpty {
                        Text(addError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .alert("修改源名称", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )) {
                TextField("名称", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") {
                    if let renaming {
                        try? store.renameSource(
                            id: renaming.id, newName: renameText
                        )
                    }
                    renaming = nil
                }
                .disabled(
                    renameText.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
                )
            }
            .navigationTitle("管理应用源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func addSource() {
        adding = true
        addError = ""
        Task {
            do {
                try await store.addSource(name: newName, urlString: newURL)
                newName = ""
                newURL = ""
            } catch {
                addError = error.localizedDescription
            }
            adding = false
        }
    }
}

struct AppDetailView: View {
    let app: SourceApp
    @ObservedObject var cert: CertStore
    @State private var status = ""
    @State private var busy = false
    @State private var percent = -1
    @State private var openedProject: ProjectMeta?
    @State private var downloader = IPAFileDownloader()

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
                        Text(app.subtitle).textSecondary()
                    }
                }
            }
            Section("信息") {
                LabeledContent("版本", value: app.version)
                LabeledContent("大小", value: app.size)
                LabeledContent("最低系统", value: "iOS \(app.min_os)+")
                LabeledContent("更新", value: String(app.date.prefix(10)))
            }
            // 这里只负责下载并打开项目；签名参数与签名动作都在「项目详情」里，
            // 不再重复一份表单，也不再直接签名安装。
            Section {
                // 下载按钮和取消按钮放在同一行里上下排开，
                // 避免条件插入的第二行把列表分隔线切成两段。
                VStack(spacing: 12) {
                    Button {
                        Task { await openProject() }
                    } label: {
                        HStack(spacing: 8) {
                            Spacer()
                            if busy { ProgressView() }
                            Text(busy ? busyLabel : "下载并打开项目").bold()
                            Spacer()
                        }
                    }
                    .disabled(busy || app.downloadURL == nil)
                    if busy {
                        Button(role: .destructive) {
                            downloader.cancel()
                        } label: {
                            HStack(spacing: 8) {
                                Spacer()
                                Text("取消下载")
                                Spacer()
                            }
                        }
                    }
                }
                .listRowSeparator(.hidden)
            } footer: {
                if !status.isEmpty {
                    Text(status)
                        .textSecondary(.caption)
                } else {
                    Text("下载后自动解包成项目，在项目详情里改名称/包名/版本、注入插件，再点签名安装。")
                }
            }
            if let repo = app.repoURL {
                Section {
                    Link("作者仓库", destination: repo)
                }
            }
        }
        .topEdgeBlur()
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedProject) { meta in
            ProjectDetailView(meta: meta, cert: cert)
        }
    }

    private var busyLabel: String {
        percent >= 0 ? "下载中 \(percent)%" : "下载中…"
    }

    /// 下载源里的 IPA、落地到 Downloads、解包成项目，然后直接进项目详情。
    private func openProject() async {
        busy = true
        percent = 0
        status = "正在下载 0 B"
        defer { busy = false }
        guard let url = app.downloadURL else {
            status = "这个应用没有可用的下载链接"
            return
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(app.name)-\(app.version).ipa")
        do {
            _ = try await downloader.download(from: url, to: tmp) { received, total, speed in
                if total > 0 {
                    percent = Int((Double(received) / Double(total) * 100).rounded())
                }
                status = downloadLine(received: received, total: total, speed: speed)
            }
            status = "解包中…"
            percent = -1
            try SignedLibrary.shared.validateIPA(tmp)
            let name = "\(app.name)-\(app.version).ipa"
            let dest = FileStore.uniqueDestination(in: FileStore.downloads,
                                                   preferredName: name)
            try FileManager.default.copyItem(at: tmp, to: dest)
            try? FileManager.default.removeItem(at: tmp)
            let meta = try ProjectStore.create(from: dest)
            status = ""
            openedProject = meta
        } catch {
            percent = -1
            if IPAFileDownloader.isCancelled(error) {
                status = "已取消下载"
            } else {
                status = "失败：\(error.localizedDescription)"
                LogStore.append("下载创建项目失败 \(app.name)：\(error.localizedDescription)")
            }
        }
    }

    /// 「12.4 MB / 28.9 MB · 3.2 MB/s」
    private func downloadLine(received: Int64, total: Int64, speed: Double) -> String {
        let got = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        var line = got
        if total > 0 {
            line += " / " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        }
        if speed > 0 {
            line += " · " + ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s"
        }
        return "正在下载 \(line)"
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
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: cert.hasP12 && cert.hasProfile ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(cert.hasP12 && cert.hasProfile ? .green : .orange)
                            Text(cert.certName ?? "尚未导入证书")
                                .font(.headline)
                                .oneLineFit()
                        }
                        if let summary = cert.profileSummary {
                            Text(summary).font(.caption).foregroundStyle(.secondary)
                        }
                        Text("p12 \(cert.hasP12 ? "已导入" : "未导入") · 描述文件 \(cert.hasProfile ? "已导入" : "未导入") · 密码 \(cert.passwordSaved ? "已保存" : "未保存")")
                            .font(.caption).foregroundStyle(.secondary)
                        if !message.isEmpty {
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("证书列表") {
                    ForEach(cert.slots) { slot in
                        Button {
                            cert.selectSlot(slot.id)
                            validateMessage(prefix: "")
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(slot.name).foregroundStyle(.primary).oneLineFit()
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
                Section("操作") {
                    Button("导入 p12 / 描述文件") { importing = true }
                    SecureField(cert.passwordSaved ? "p12 密码已保存，重新输入可更换" : "p12 密码（存钥匙串）",
                                text: $password)
                    Button("保存密码并校验") { saveAndValidate() }
                    if cert.hasProfile {
                        NavigationLink("证书详情") { CertDetailView(cert: cert) }
                    }
                }
            }
            .keyboardDismissOnScroll()
            .topEdgeBlur()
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

        }
    }

    private func saveAndValidate() {
        // 输入框留空时只校验，不拿空密码覆盖已保存的密码。
        if password.isEmpty {
            validateMessage(prefix: cert.passwordSaved ? "" : "还没输入密码。")
            return
        }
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
            message = prefix + "校验通过，可以签名。"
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
                        Text(app.name).textPrimary()
                        Text(app.subtitle).textSecondary()
                        Text("v\(app.version) · \(app.size)").textMeta()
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
        .topEdgeBlur()
        .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
    }
}
