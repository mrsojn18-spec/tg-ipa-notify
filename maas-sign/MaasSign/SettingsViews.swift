import SwiftUI
import Security
import UIKit
import ZIPFoundation

enum AccentColor {
    static func color(_ name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "green": return .green
        case "purple": return .purple
        case "orange": return .orange
        default: return .red
        }
    }
}

/// 设置 main page, card rows like the reference.
struct SettingsView: View {
    @ObservedObject var cert: CertStore
    @AppStorage("accent") private var accent = "red"
    @State private var copied = ""

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
    private var deviceUDID: String {
        guard let data = try? Data(contentsOf: cert.profileURL),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>"),
              let plistData = String(text[start.lowerBound..<end.upperBound])
                .data(using: .isoLatin1),
              let plist = try? PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil) as? [String: Any],
              let devices = plist["ProvisionedDevices"] as? [String],
              let first = devices.first else {
            return "描述文件里没有设备（企业证书或未导入）"
        }
        return first
    }

    var body: some View {
        NavigationStack {
            List {
                VStack(spacing: 14) {
                    card(icon: "iphone", title: "当前设备 UDID",
                         subtitle: deviceUDID) {
                        Button {
                            UIPasteboard.general.string = deviceUDID
                            copied = "已复制 UDID"
                        } label: { Image(systemName: "doc.on.doc") }
                    }
                    NavigationLink { CertView(cert: cert) } label: {
                        cardLabel(icon: "key.fill", title: "签名证书",
                                  subtitle: cert.hasP12 && cert.hasProfile
                                    ? "已导入 \(cert.slots.count) 张" : "未就绪",
                                  trailing: "checkmark.circle.fill")
                    }
                    card(icon: "bolt.fill", title: "注入引擎",
                         subtitle: "Zsign 签名 / 注入引擎") {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AccentColor.color(accent))
                    }
                    NavigationLink { ThemeView() } label: {
                        cardLabel(icon: "paintpalette", title: "软件主题",
                                  subtitle: "强调色", trailing: "chevron.right")
                    }
                    NavigationLink { AppConfigView() } label: {
                        cardLabel(icon: "gearshape", title: "应用配置",
                                  subtitle: "签名、安装与分享导入默认行为",
                                  trailing: "chevron.right")
                    }
                    NavigationLink { PluginManagerView() } label: {
                        cardLabel(icon: "puzzlepiece.extension", title: "插件管理",
                                  subtitle: "启用、排序、依赖和架构检查",
                                  trailing: "chevron.right")
                    }
                    NavigationLink { TaskDiagnosticsView() } label: {
                        cardLabel(icon: "list.bullet.rectangle", title: "任务诊断",
                                  subtitle: "按任务查看分阶段日志",
                                  trailing: "chevron.right")
                    }
                    NavigationLink { CrashDiagnosticsView() } label: {
                        cardLabel(icon: "exclamationmark.triangle", title: "崩溃诊断",
                                  subtitle: "本机异常记录与复制排查",
                                  trailing: "chevron.right")
                    }
                    NavigationLink { FeedbackView() } label: {
                        cardLabel(icon: "envelope.fill", title: "工单反馈",
                                  subtitle: "导出日志，排查问题用",
                                  trailing: "chevron.right")
                    }
                    NavigationLink { SoftwareSettingsView(cert: cert) } label: {
                        cardLabel(icon: "exclamationmark.circle", title: "软件设置",
                                  subtitle: "更新、导航栏、备份、存储、日志和关于",
                                  trailing: "chevron.right")
                    }
                    if !copied.isEmpty {
                        Text(copied).textSecondary(.caption)
                    }
                    VStack(spacing: 4) {
                        Text("Version: \(version)")
                        Text("MaasSign 自用签名工具，搭配自己的 IPA 源")
                        Text("证书和密码只存在本机")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 8)
                }
                .padding()
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            .topEdgeBlur()
            .navigationLinkIndicatorVisibility(.hidden)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { cert.refresh() }
        }
    }

    private func card<Trailing: View>(
        icon: String, title: String, subtitle: String,
        @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(AccentColor.color(accent))
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(subtitle).textSecondary(.caption)
                    .lineLimit(2)
            }
            Spacer()
            trailing()
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
    private func cardLabel(icon: String, title: String, subtitle: String,
                           trailing: String) -> some View {
        card(icon: icon, title: title, subtitle: subtitle) {
            Image(systemName: trailing)
                .foregroundStyle(trailing.hasPrefix("checkmark") ? AccentColor.color(accent) : .secondary)
        }
    }
}

struct ThemeView: View {
    @AppStorage("accent") private var accent = "red"
    private let choices: [(String, String, Color)] = [
        ("red", "红色", .red), ("blue", "蓝色", .blue),
        ("green", "绿色", .green), ("purple", "紫色", .purple),
        ("orange", "橙色", .orange),
    ]
    @State private var currentIcon = UIApplication.shared.alternateIconName
    private let icons: [(String?, String, Color)] = [
        (nil, "浅天蓝", Color(red: 0.65, green: 0.85, blue: 1)),
        ("AppIcon-mint", "薄荷绿", Color(red: 0.67, green: 0.92, blue: 0.80)),
        ("AppIcon-peach", "蜜桃橙", Color(red: 1, green: 0.80, blue: 0.67)),
        ("AppIcon-lavender", "薰衣草紫", Color(red: 0.80, green: 0.75, blue: 0.98)),
        ("AppIcon-pink", "浅粉", Color(red: 1, green: 0.75, blue: 0.84)),
        ("AppIcon-lemon", "柠檬黄", Color(red: 0.98, green: 0.90, blue: 0.59)),
        ("AppIcon-teal", "青绿", Color(red: 0.55, green: 0.88, blue: 0.88)),
        ("AppIcon-gray", "浅灰", Color(red: 0.75, green: 0.76, blue: 0.80)),
        ("AppIcon-coral", "珊瑚红", Color(red: 1, green: 0.67, blue: 0.63)),
        ("AppIcon-lime", "青柠绿", Color(red: 0.80, green: 0.94, blue: 0.63)),
        ("AppIcon-violet", "紫罗兰", Color(red: 0.75, green: 0.67, blue: 1)),
        ("AppIcon-sand", "沙色", Color(red: 0.92, green: 0.84, blue: 0.73)),
    ]
    var body: some View {
        List {
            Section("图标颜色") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))],
                          spacing: 16) {
                    ForEach(icons, id: \.1) { icon in
                        Button {
                            UIApplication.shared.setAlternateIconName(icon.0) { _ in
                                currentIcon = icon.0
                            }
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(icon.2)
                                    .frame(width: 56, height: 56)
                                    .overlay {
                                        if currentIcon == icon.0 {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(.white)
                                                .font(.headline)
                                        }
                                    }
                                Text(icon.1).font(.caption)
                                    .foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("图标主题色") {
                ForEach(choices, id: \.0) { choice in
                    Button { accent = choice.0 } label: {
                        HStack {
                            Circle().fill(choice.2).frame(width: 24, height: 24)
                            Text(choice.1).foregroundStyle(.primary)
                            Spacer()
                            if accent == choice.0 {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                }
            }
        }
        .topEdgeBlur()
        .navigationTitle("软件主题")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct AppConfigView: View {
    @AppStorage("auto-install") private var autoInstall = true
    @AppStorage("default-remove-extensions") private var removeExtensions = false
    @AppStorage("default-inject-extensions") private var injectExtensions = false
    var body: some View {
        Form {
            Toggle("签名后自动安装", isOn: $autoInstall)
            Toggle("默认移除扩展", isOn: $removeExtensions)
            Toggle("注入时默认同时注入扩展", isOn: $injectExtensions)
            Text("关掉自动安装后签名只存入已签名列表，手动安装或导出。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .topEdgeBlur()
        .navigationTitle("应用配置")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct FeedbackView: View {
    var body: some View {
        Form {
            Section {
                Text("自用版没有工单系统。遇到问题导出日志发给 Muse 排查。")
                    .font(.subheadline).foregroundStyle(.secondary)
                ShareLink(item: LogStore.url) {
                    Label("导出日志", systemImage: "doc.text")
                }
            }
        }
        .topEdgeBlur()
        .navigationTitle("工单反馈")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// 软件设置 subpage.
struct SoftwareSettingsView: View {
    @ObservedObject var cert: CertStore
    @AppStorage("accent") private var accent = "red"
    @State private var updateText = ""
    @State private var checking = false
    @State private var newVersion = ""
    @State private var newAssetURL: URL?
    @State private var showUpdateAlert = false
    @State private var updating = false
    @StateObject private var installer = Installer()
    @AppStorage("default-tab") private var defaultTab = 0

    var body: some View {
        List {
            Section {
                Button {
                    Task { await checkUpdate() }
                } label: {
                    settingRow("arrow.triangle.2.circlepath", "检查更新",
                               "手动检查 MaasSign 新版本")
                }
                .disabled(checking)
                if checking { ProgressView() }
                if !updateText.isEmpty {
                    Text(updateText).textSecondary(.caption)
                }
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    settingRow("globe", "语言配置",
                               "在系统设置里调整语言与地区")
                }
                NavigationLink { TabOrderView() } label: {
                    settingRow("menubar.rectangle", "导航栏调整",
                               "拖动调整底部 5 个标签顺序")
                }
                NavigationLink { BackupView() } label: {
                    settingRow("externaldrive", "备份与还原",
                               "工作区与文件的本地备份（不含证书）")
                }
                NavigationLink { StorageView() } label: {
                    settingRow("internaldrive", "存储空间",
                               "分析本软件文件、缓存与占用")
                }
            }
            Section {
                Link(destination: URL(string: "https://ipa-latest.pages.dev")!) {
                    settingRow("globe", "软件官网", "自己的 IPA 源网页")
                }
                NavigationLink { URLSchemeView() } label: {
                    settingRow("link", "URL Scheme",
                               "通过 maassign:// 调用 MaasSign 说明")
                }
                NavigationLink { LogView() } label: {
                    settingRow("list.bullet", "日志", "查看实时操作记录")
                }
                NavigationLink { GitHubTokenView() } label: {
                    settingRow("key", "GitHub 令牌",
                               "提高 GitHub API 速率上限")
                }
                NavigationLink {
                    TextPageView(title: "服务协议", text: Self.agreement)
                } label: {
                    settingRow("doc.text.fill", "服务协议", "使用本应用前请阅读")
                }
                NavigationLink {
                    TextPageView(title: "隐私政策", text: Self.privacy)
                } label: {
                    settingRow("lock.shield.fill", "隐私政策",
                               "我们如何收集与使用数据")
                }
                NavigationLink {
                    TextPageView(title: "开源许可证", text: Self.licenses)
                } label: {
                    settingRow("doc.on.doc", "开源许可证",
                               "第三方组件及其许可证")
                }
            }
        }
        .topEdgeBlur()
        .navigationTitle("软件设置")
            .navigationBarTitleDisplayMode(.inline)
        .alert("发现新版本 v\(newVersion)", isPresented: $showUpdateAlert) {
            Button("取消", role: .cancel) {}
            Button("更新") { Task { await performUpdate() } }
        } message: {
            Text("下载后自动用当前证书签名安装，装完自动删除安装包。")
        }
        .sheet(isPresented: $installer.needsSafari) {
            if let url = installer.installURL { SafariView(url: url) }
        }
    }
    private func performUpdate() async {
        guard let assetURL = newAssetURL, !updating else {
            updateText = "没拿到更新包地址"
            return
        }
        updating = true
        defer { updating = false }
        do {
            updateText = "正在下载 v\(newVersion)…"
            let (tmp, _) = try await URLSession.shared.download(from: assetURL)
            let downloaded = FileManager.default.temporaryDirectory
                .appendingPathComponent("MaasSign-update.ipa")
            try? FileManager.default.removeItem(at: downloaded)
            try FileManager.default.moveItem(at: tmp, to: downloaded)
            updateText = "正在签名…"
            let signed = try await SigningService().signLocalPack(
                file: downloaded, cert: cert, persist: false) { _ in }
            installer.onFinish = {
                try? FileManager.default.removeItem(at: downloaded)
                try? FileManager.default.removeItem(at: signed.ipaURL)
                if let record = SignedLibrary.shared.records.first(where: {
                    $0.bundleId == signed.bundleId && $0.version == signed.version
                }) {
                    SignedLibrary.shared.delete(record)
                }
            }
            try installer.prepare(signed)
            updateText = "已唤起安装，装完自动删除安装包"
        } catch {
            updateText = "更新失败：\(error.localizedDescription)"
        }
    }
    private func settingRow(_ icon: String, _ title: String,
                            _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(AccentColor.color(accent)).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(subtitle).textSecondary(.caption)
            }
        }
    }
    private func checkUpdate() async {
        checking = true
        defer { checking = false }
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"]
            as? String ?? "0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        updateText = "正在检查更新，当前 v\(current)（\(build)）"

        do {
            let release = try await fetchLatestRelease()
            guard let tag = release["tag_name"] as? String,
                  let latest = normalizedVersion(tag) else {
                updateText = "已连接更新源，但未识别版本标签（当前 v\(current)）"
                return
            }
            let assets = release["assets"] as? [[String: Any]] ?? []
            let asset = assets.first { item in
                let name = item["name"] as? String ?? ""
                return name.lowercased().hasSuffix(".ipa")
            }
            if let urlText = asset?["browser_download_url"] as? String,
               let url = URL(string: urlText) {
                newAssetURL = url
            } else {
                newAssetURL = nil
            }

            if compareVersion(latest, current) == .orderedDescending {
                newVersion = latest
                updateText = "发现新版本 v\(latest)（当前 v\(current)）"
                showUpdateAlert = true
            } else {
                updateText = "已是最新 v\(current)（远端 v\(latest)）"
            }
        } catch {
            updateText = "检查失败：\(error.localizedDescription)"
        }
    }

    private func fetchLatestRelease() async throws -> [String: Any] {
        let apiURL = URL(string:
            "https://api.github.com/repos/mrsojn18-spec/tg-ipa-notify/releases/latest")!
        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let token = GitHubToken.load(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 403 || http.statusCode == 429 {
                return try await fetchLatestReleaseFromWeb()
            }
            throw NSError(domain: "MaasSignUpdate", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "GitHub API HTTP \(http.statusCode)"])
        }
        if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return json
        }
        return try await fetchLatestReleaseFromWeb()
    }

    private func fetchLatestReleaseFromWeb() async throws -> [String: Any] {
        let url = URL(string:
            "https://github.com/mrsojn18-spec/tg-ipa-notify/releases/latest")!
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "MaasSignUpdate", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "无法读取 Release 页面"])
        }
        let pattern = #"(?:tag_name|/releases/tag/)([^"\\\s<>]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: html.utf16.count)),
              let range = Range(match.range(at: 1), in: html),
              let tag = normalizedVersion(String(html[range])) else {
            throw NSError(domain: "MaasSignUpdate", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "Release 页面未找到版本标签"])
        }
        // 网页兜底拿不到 assets 列表，按固定命名拼 Release 直链，
        // 否则只提示有新版、点更新却没包可下。
        let assetURL = "https://github.com/mrsojn18-spec/tg-ipa-notify/releases/download/maas-sign-v\(tag)/MaasSign-unsigned.ipa"
        return ["tag_name": tag,
                "assets": [["name": "MaasSign-unsigned.ipa",
                            "browser_download_url": assetURL]]]
    }

    private func normalizedVersion(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["maas-sign-v", "release-v", "v"]
        for prefix in prefixes where value.lowercased().hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
            break
        }
        guard !value.isEmpty else { return nil }
        return value.split(separator: "-").first.map(String.init)
    }

    private func compareVersion(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: ".").compactMap { Int($0) }
        let right = rhs.split(separator: ".").compactMap { Int($0) }
        let count = max(left.count, right.count)
        for index in 0..<count {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
    static let agreement = """
    MaasSign 是自用签名工具，只用于给自己有权使用的 App 签名安装。
    签名证书由使用者自行提供并保管，证书失效、被吊销或账号受限的后果由使用者承担。
    本应用不提供任何 App 内容，源里的 App 来自各自作者的公开仓库。
    """
    static let privacy = """
    MaasSign 不收集、不上传任何个人数据。
    证书文件只存在本机沙盒，p12 密码只存在本机钥匙串。
    网络请求只有：读取自己的 IPA 源、下载你选择的 IPA、检查更新、证书 OCSP 吊销检测。
    """
    static let licenses = """
    Zsign (khcrysalis/Zsign-Package) — MIT License
    ZIPFoundation (weichsel/ZIPFoundation) — MIT License

    MIT License: Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files, to deal in the Software without restriction, subject to including the copyright notice and this permission notice in all copies.
    """
}

struct TextPageView: View {
    let title: String
    let text: String
    var body: some View {
        ScrollView {
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .topEdgeBlur()
        .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct URLSchemeView: View {
    @State private var copied = ""
    var body: some View {
        Form {
            Section {
                Text("其他 App 或快捷指令可用 maassign:// 打开 MaasSign。")
                Button("复制 maassign://") {
                    UIPasteboard.general.string = "maassign://"
                    copied = "已复制"
                }
                if !copied.isEmpty {
                    Text(copied).textSecondary(.caption)
                }
            }
        }
        .topEdgeBlur()
        .navigationTitle("URL Scheme")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct LogView: View {
    @State private var text = ""
    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "暂无日志" : text)
                .font(.caption.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .topEdgeBlur()
        .navigationTitle("日志")
            .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: LogStore.url) {
                Image(systemName: "square.and.arrow.up")
            }
        }
        .onAppear {
            text = (try? String(contentsOf: LogStore.url, encoding: .utf8)) ?? ""
        }
    }
}

enum GitHubToken {
    static func save(_ token: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "github-token",
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "github-token",
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

struct GitHubTokenView: View {
    @State private var token = ""
    @State private var saved = false
    var body: some View {
        Form {
            Section {
                SecureField("GitHub Token（存钥匙串）", text: $token)
                Button("保存") {
                    GitHubToken.save(token)
                    saved = true
                }
                if saved {
                    Text("已保存，检查更新时会带上。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("不填也能用，只是 GitHub API 匿名限额低。令牌只存在本机钥匙串。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .keyboardDismissOnScroll()
        .topEdgeBlur()
        .navigationTitle("GitHub 令牌")
            .navigationBarTitleDisplayMode(.inline)
        .onAppear { saved = GitHubToken.load() != nil }
    }
}

struct BackupView: View {
    @State private var message = ""
    @State private var importing = false
    @State private var backupURL: URL?

    var body: some View {
        Form {
            Section {
                Button("导出备份") { exportBackup() }
                if let backupURL {
                    ShareLink(item: backupURL) {
                        Label("分享备份文件", systemImage: "square.and.arrow.up")
                    }
                }
                Button("导入备份还原") { importing = true }
                if !message.isEmpty {
                    Text(message).textSecondary(.caption)
                }
                Text("备份包含工作区、导入文件、已签名包和下载文件，不含证书和密码。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .topEdgeBlur()
        .navigationTitle("备份与还原")
            .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $importing) {
            DocumentPicker { urls in
                if let url = urls.first { restore(url) }
            }
        }
    }
    private func exportBackup() {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("MaasSign-backup.zip")
        try? FileManager.default.removeItem(at: dest)
        do {
            let archive = try Archive(url: dest, accessMode: .create)
            for dir in [FileStore.input, FileStore.output,
                        FileStore.projects, FileStore.downloads] {
                let base = dir.deletingLastPathComponent()
                if let enumerator = FileManager.default.enumerator(
                    at: dir, includingPropertiesForKeys: [.isRegularFileKey]) {
                    for case let file as URL in enumerator {
                        let isFile = (try? file.resourceValues(
                            forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
                        guard isFile else { continue }
                        let relative = String(file.path.dropFirst(base.path.count + 1))
                        try archive.addEntry(with: relative, fileURL: file)
                    }
                }
            }
            backupURL = dest
            message = "备份已生成，点分享保存"
        } catch {
            message = "备份失败：\(error.localizedDescription)"
        }
    }
    private func restore(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let docs = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask)[0]
            try FileManager.default.unzipItem(at: url, to: docs, skipCRC32: true)
            SignedLibrary.shared.load()
            message = "还原完成"
        } catch {
            message = "还原失败：\(error.localizedDescription)"
        }
    }
}


/// 导航栏调整: drag to reorder bottom tabs.
struct TabOrderView: View {
    @AppStorage("tab-order") private var tabOrder = "0,1,2,3,4"
    @State private var order: [Int] = []
    private let names = ["应用源", "应用", "文件", "下载", "设置"]
    private let icons = ["bag", "square.grid.2x2", "folder",
                         "arrow.down.circle", "gearshape"]
    var body: some View {
        List {
            ForEach(order, id: \.self) { id in
                Label(names[id], systemImage: icons[id])
            }
            .onMove { from, to in
                order.move(fromOffsets: from, toOffset: to)
                tabOrder = order.map(String.init).joined(separator: ",")
            }
        }
        .environment(\.editMode, .constant(.active))
        .topEdgeBlur()
        .navigationTitle("导航栏调整")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            order = tabOrder.split(separator: ",").compactMap { Int($0) }
            if order.count != 5 { order = [0, 1, 2, 3, 4] }
        }
    }
}
