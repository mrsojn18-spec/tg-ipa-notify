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
    @State private var sourceSegment = 0
    @State private var importMessage = ""

    init() {
        GlassChrome.applyNavigationBar()
        Self.applyTabBarTint(UserDefaults.standard.string(forKey: "accent") ?? "red")
    }

    /// 只把底栏的选中图标与文字染成主题色，正文文字保持系统色。
    private static func applyTabBarTint(_ name: String) {
        let color = UIColor(AccentColor.color(name))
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

    private func filtered(for segment: Int) -> [SourceApp] {
        let list = segment == 0 ? store.apps : store.tgApps
        return query.isEmpty ? list
            : list.filter { $0.name.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query) }
    }

    /// 分段条跟着内容一起滚；滑到导航栏下沿就吸附停住。
    /// 只有胶囊这一层液态玻璃，四周透明，卡片从它两侧和上下穿过去。
    private var sourceSegmentHeader: some View {
        FloatingSegmentHeader(selection: $sourceSegment,
                             titles: ["开源源", "Telegram"],
                             topPadding: 0)
    }

    private var sourceListContent: some View {
        VStack(spacing: 0) {
            sourceSegmentHeader
                .padding(.top, 6)
                .padding(.bottom, 2)
            GeometryReader { geo in
                ZStack {
                    sourceList(for: 0)
                        .offset(x: CGFloat(0 - sourceSegment) * geo.size.width)
                        .allowsHitTesting(sourceSegment == 0)
                    sourceList(for: 1)
                        .offset(x: CGFloat(1 - sourceSegment) * geo.size.width)
                        .allowsHitTesting(sourceSegment == 1)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .animation(.snappy(duration: 0.38), value: sourceSegment)
            }
        }
        .background(Color(.systemGroupedBackground))
        .topEdgeBlur()
        .navigationTitle("应用源")
        .navigationBarTitleDisplayMode(.inline)
        .controlledTopSearch(text: $query, placeholder: "搜索 App", fieldWidth: 270)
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

    private func sourceList(for segment: Int) -> some View {
        List {
                Section {
                    if filtered(for: segment).isEmpty && !query.isEmpty {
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
                    }

                    ForEach(filtered(for: segment)) { app in
                        NavigationLink {
                            if segment == 0 {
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
                        .transition(.asymmetric(
                            insertion: .move(edge: sourceSegment == 1 ? .trailing : .leading),
                            removal: .move(edge: sourceSegment == 1 ? .leading : .trailing)
                        ))
                    }
                }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.load() }
        .navigationLinkIndicatorVisibility(.hidden)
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
