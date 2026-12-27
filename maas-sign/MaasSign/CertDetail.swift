import SwiftUI
import Security
import CryptoKit
import UIKit

/// 证书详情: P12 fields, profile fields, entitlements by category
/// (present/absent/unknown), provisioned device UDIDs.
struct CertDetailView: View {
    @ObservedObject var cert: CertStore
    @State private var profile: [String: Any] = [:]
    @State private var entitlements: [String: Any] = [:]
    @State private var subject: [String: String] = [:]
    @State private var issuer = ""
    @State private var notBefore: Date?
    @State private var notAfter: Date?
    @State private var serial = ""
    @State private var sha1 = ""
    @State private var ocsp = "检测中…"
    @State private var copied = ""

    var body: some View {
        List {
            headerSection
            p12Section
            profileSection
            entitlementSections
            devicesSection
            if !copied.isEmpty {
                Text(copied).font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("证书详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { load() }
    }

    private var profileType: String {
        if (profile["ProvisionsAllDevices"] as? Bool) == true { return "Enterprise" }
        let devices = profile["ProvisionedDevices"] as? [String] ?? []
        let debug = entitlements["get-task-allow"] as? Bool ?? false
        if !devices.isEmpty { return debug ? "Development" : "Ad Hoc" }
        return "App Store"
    }
    private var isValid: Bool {
        if let exp = profile["ExpirationDate"] as? Date, exp < Date() { return false }
        if let notAfter, notAfter < Date() { return false }
        return true
    }
    private var headerSection: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: isValid ? "checkmark.shield.fill" : "xmark.shield.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(isValid ? .green : .red)
                VStack(alignment: .leading, spacing: 4) {
                    Text(subject["CN"] ?? (profile["Name"] as? String ?? "证书"))
                        .font(.headline)
                    Text(subject["O"] ?? teamName).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        badge(isValid ? "有效" : "已过期", isValid ? .green : .red)
                        badge(profileType, .red)
                        if issuer.contains("G3") { badge("G3", .blue) }
                    }
                }
            }
        }
    }
    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption).bold()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.15)).foregroundStyle(color)
            .clipShape(Capsule())
    }
    private var teamName: String { profile["TeamName"] as? String ?? "" }
    private var teamID: String {
        (profile["TeamIdentifier"] as? [String])?.first ?? ""
    }

    private var p12Section: some View {
        Section("证书 (P12)") {
            row("Common Name", subject["CN"])
            row("Organization", subject["O"])
            row("OU", subject["OU"])
            row("UID / Team ID", subject["UID"] ?? teamID)
            row("Country", subject["C"])
            row("Serial", serial.isEmpty ? nil : serial)
            copyRow("SHA-1", sha1)
            row("Not Before", dateText(notBefore))
            row("Not After", dateText(notAfter))
            row("Issuer", issuer.isEmpty ? nil : issuer)
            row("OCSP", ocsp)
        }
    }
    private var profileSection: some View {
        Section("描述文件") {
            row("Name", profile["Name"] as? String)
            row("App ID Name", profile["AppIDName"] as? String)
            copyRow("Bundle ID", bundleID)
            row("Team", teamName.isEmpty ? nil : teamName)
            row("Team ID", teamID.isEmpty ? nil : teamID)
            row("Type", profileType)
            copyRow("UUID", profile["UUID"] as? String ?? "")
            row("Version", (profile["Version"] as? NSNumber)?.stringValue)
            row("Creation", dateText(profile["CreationDate"] as? Date))
            row("Expiration", dateText(profile["ExpirationDate"] as? Date))
            row("Devices", "\((profile["ProvisionedDevices"] as? [String] ?? []).count) devices")
        }
    }
    private var bundleID: String {
        let appID = entitlements["application-identifier"] as? String ?? ""
        if appID.hasPrefix(teamID + ".") {
            return String(appID.dropFirst(teamID.count + 1))
        }
        return appID
    }
    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .top) {
                Text(label).foregroundStyle(.secondary)
                    .frame(width: 110, alignment: .leading)
                Text(value).textSelection(.enabled)
            }
        }
    }
    @ViewBuilder
    private func copyRow(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .top) {
                Text(label).foregroundStyle(.secondary)
                    .frame(width: 110, alignment: .leading)
                Text(value).textSelection(.enabled)
                Spacer()
                Button {
                    UIPasteboard.general.string = value
                    copied = "已复制 \(label)"
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.plain)
            }
        }
    }
    private func dateText(_ date: Date?) -> String? {
        guard let date else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f.string(from: date)
    }

    @ViewBuilder
    private var entitlementSections: some View {
        Section("权限 / 能力") {
            ForEach(Self.catalog, id: \.category) { group in
                Text(group.category).font(.subheadline).bold()
                    .foregroundStyle(.secondary)
                ForEach(group.items, id: \.key) { item in
                    entitlementRow(item)
                }
            }
            let unknown = entitlements.keys.filter { key in
                !Self.catalog.flatMap { $0.items }.contains { $0.key == key }
            }.sorted()
            if !unknown.isEmpty {
                Text("其他 / 未识别").font(.subheadline).bold()
                    .foregroundStyle(.secondary)
                ForEach(unknown, id: \.self) { key in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(key).font(.callout)
                            Text(valueText(entitlements[key]))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
    private func entitlementRow(_ item: EntitlementItem) -> some View {
        let present = entitlements[item.key] != nil
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: present ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(present ? .green : .gray)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.detail).font(.caption).foregroundStyle(.secondary)
                if present {
                    Text(valueText(entitlements[item.key]))
                        .font(.caption)
                }
                Text(item.key).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
    private func valueText(_ value: Any?) -> String {
        switch value {
        case let bool as Bool: return bool ? "true" : "false"
        case let string as String: return string
        case let array as [Any]:
            return array.map { "\($0)" }.joined(separator: ", ")
        case let number as NSNumber: return number.stringValue
        default: return value.map { "\($0)" } ?? ""
        }
    }

    @ViewBuilder
    private var devicesSection: some View {
        let devices = profile["ProvisionedDevices"] as? [String] ?? []
        if !devices.isEmpty {
            Section("设备 UDID (\(devices.count) 台)") {
                ForEach(devices, id: \.self) { udid in
                    HStack {
                        Text(udid).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = udid
                            copied = "已复制 UDID"
                        } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }


    private func load() {
        if let data = try? Data(contentsOf: cert.profileURL),
           let plist = Self.parsePlist(data) {
            profile = plist
            entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
        }
        loadP12()
    }
    private static func parsePlist(_ data: Data) -> [String: Any]? {
        guard let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>"),
              let plistData = String(text[start.lowerBound..<end.upperBound])
                .data(using: .isoLatin1) else { return nil }
        return try? PropertyListSerialization.propertyList(
            from: plistData, options: [], format: nil) as? [String: Any]
    }
    private func loadP12() {
        guard let data = try? Data(contentsOf: cert.p12URL) else {
            ocsp = "未导入 p12"
            return
        }
        let pass = cert.password() ?? ""
        var certificate: SecCertificate?
        for candidate in [pass, ""] {
            var items: CFArray?
            let options = [kSecImportExportPassphrase as String: candidate]
            if SecPKCS12Import(data as CFData, options as CFDictionary, &items)
                == errSecSuccess,
               let list = items as? [[String: Any]],
               let identity = list.first?[kSecImportItemIdentity as String] {
                var found: SecCertificate?
                if SecIdentityCopyCertificate(identity as! SecIdentity, &found)
                    == errSecSuccess {
                    certificate = found
                    break
                }
            }
        }
        guard let certificate else {
            ocsp = "p12 打不开（密码不对？）"
            return
        }
        let certData = SecCertificateCopyData(certificate) as Data
        sha1 = Insecure.SHA1.hash(data: certData)
            .map { String(format: "%02X", $0) }.joined()
        if let serialData = SecCertificateCopySerialNumberData(certificate, nil) as Data? {
            serial = serialData.map { String(format: "%02X", $0) }.joined()
        }
        let parsed = CertDER.parse(certData)
        subject = parsed.subject
        issuer = parsed.issuer["CN"] ?? ""
        notBefore = parsed.notBefore
        notAfter = parsed.notAfter
        if subject["CN"] == nil {
            subject["CN"] = SecCertificateCopySubjectSummary(certificate) as String?
        }
        checkRevocation(certificate)
    }
    private func checkRevocation(_ certificate: SecCertificate) {
        DispatchQueue.global(qos: .utility).async {
            var status = "无法确认（网络或证书链问题）"
            if let policy = SecPolicyCreateRevocation(
                kSecRevocationOCSPMethod | kSecRevocationRequirePositiveResponse) {
                var trust: SecTrust?
                if SecTrustCreateWithCertificates(
                    certificate, policy, &trust) == errSecSuccess, let trust {
                    var error: CFError?
                    if SecTrustEvaluateWithError(trust, &error) {
                        status = "有效（OCSP 验证通过）"
                    } else if let error {
                        let text = CFErrorCopyDescription(error) as String
                        status = text.localizedCaseInsensitiveContains("revok")
                            ? "已吊销" : "无法确认（\(text)）"
                    }
                }
            }
            DispatchQueue.main.async { ocsp = status }
        }
    }
}

struct EntitlementItem {
    let key: String
    let title: String
    let detail: String
}
struct EntitlementGroup {
    let category: String
    let items: [EntitlementItem]
}

extension CertDetailView {
    static let catalog: [EntitlementGroup] = [
        EntitlementGroup(category: "身份与共享", items: [
            .init(key: "application-identifier", title: "应用标识",
                  detail: "唯一应用标识，由 TEAMID + bundle id 组成。"),
            .init(key: "com.apple.developer.team-identifier", title: "团队标识",
                  detail: "签名团队 ID。"),
            .init(key: "keychain-access-groups", title: "钥匙串共享组",
                  detail: "可访问的 Keychain Access Group。"),
            .init(key: "com.apple.security.application-groups", title: "应用组",
                  detail: "App Groups 共享容器。"),
            .init(key: "com.apple.developer.associated-domains", title: "关联域名",
                  detail: "Universal Links / 密码自动填充域名。"),
            .init(key: "com.apple.developer.applesignin", title: "通过 Apple 登录",
                  detail: "Sign in with Apple。"),
        ]),
        EntitlementGroup(category: "iCloud / CloudKit", items: [
            .init(key: "com.apple.developer.icloud-services", title: "iCloud 服务",
                  detail: "声明启用了 CloudKit / Documents / Key-Value Store。"),
            .init(key: "com.apple.developer.icloud-container-identifiers",
                  title: "iCloud 容器", detail: "可访问的 iCloud Container 列表。"),
            .init(key: "com.apple.developer.icloud-container-environment",
                  title: "iCloud 环境", detail: "Development / Production CloudKit 环境。"),
            .init(key: "com.apple.developer.ubiquity-container-identifiers",
                  title: "Ubiquity 容器", detail: "iCloud Documents 容器（旧 API）。"),
            .init(key: "com.apple.developer.ubiquity-kvstore-identifier",
                  title: "iCloud Key-Value 存储", detail: "用于 NSUbiquitousKeyValueStore。"),
            .init(key: "com.apple.developer.icloud-container-development-container-identifiers",
                  title: "CloudKit 开发容器", detail: "开发期使用的 CloudKit 容器。"),
        ]),
        EntitlementGroup(category: "推送通知", items: [
            .init(key: "aps-environment", title: "Apple 推送通知",
                  detail: "推送环境：development / production。"),
            .init(key: "com.apple.developer.aps-environment", title: "APNs 环境 (macOS)",
                  detail: "macOS 推送环境字段。"),
            .init(key: "com.apple.developer.usernotifications.communication",
                  title: "通讯类通知", detail: "可发送 Communication Notification。"),
            .init(key: "com.apple.developer.usernotifications.time-sensitive",
                  title: "时效性通知", detail: "Time-Sensitive Notifications，可穿透专注模式。"),
            .init(key: "com.apple.developer.usernotifications.critical-alerts",
                  title: "紧急通知", detail: "Critical Alert，可在静音 / 勿扰下出声。"),
            .init(key: "com.apple.developer.usernotifications.filtering",
                  title: "通知过滤扩展", detail: "Notification Service Extension。"),
            .init(key: "com.apple.developer.push-to-talk", title: "一键通话",
                  detail: "对讲机 / 语音群组类应用。"),
        ]),
        EntitlementGroup(category: "钱包与支付", items: [
            .init(key: "com.apple.developer.in-app-payments", title: "Apple Pay",
                  detail: "Apple Pay 商户标识。"),
            .init(key: "com.apple.developer.pass-type-identifiers", title: "Wallet 卡券",
                  detail: "PassKit / Wallet 卡券类型。"),
            .init(key: "com.apple.developer.payment-pass-provisioning",
                  title: "钱包卡片配发", detail: "Wallet 增发银行卡 / 交通卡能力。"),
            .init(key: "com.apple.developer.storekit.external-purchase",
                  title: "外部购买", detail: "App Store 外部购买链接（特定地区）。"),
            .init(key: "com.apple.developer.storekit.external-purchase-link",
                  title: "外部购买链接", detail: "外部支付链接的展示能力。"),
        ]),
        EntitlementGroup(category: "网络与 VPN", items: [
            .init(key: "com.apple.developer.networking.networkextension",
                  title: "网络扩展", detail: "VPN / 内容过滤 / DNS 代理 / Hotspot Helper。"),
            .init(key: "com.apple.developer.networking.vpn.api", title: "个人 VPN",
                  detail: "Personal VPN 配置。"),
            .init(key: "com.apple.developer.networking.HotspotConfiguration",
                  title: "热点配置", detail: "添加 / 移除 WiFi 配置。"),
            .init(key: "com.apple.developer.networking.wifi-info", title: "WiFi 信息",
                  detail: "读取当前连接的 SSID / BSSID。"),
            .init(key: "com.apple.developer.networking.multipath", title: "多路径 TCP",
                  detail: "使用多路径 TCP（蜂窝 + WiFi）。"),
            .init(key: "com.apple.developer.networking.custom-protocol",
                  title: "自定义网络协议", detail: "Custom Network Protocol (DriverKit)。"),
            .init(key: "com.apple.developer.networking.slicing.appcategory",
                  title: "网络切片分类", detail: "5G Network Slicing 应用类别。"),
            .init(key: "com.apple.developer.associated-domains.mdm-managed",
                  title: "应用链接", detail: "Universal Links 子能力。"),
        ]),
        EntitlementGroup(category: "媒体与播放", items: [
            .init(key: "com.apple.developer.avfoundation.multitasking-camera-access",
                  title: "多任务相机", detail: "前后后台同时访问摄像头。"),
            .init(key: "com.apple.developer.media-device-discovery-extension",
                  title: "媒体设备发现", detail: "外接媒体设备扩展。"),
            .init(key: "com.apple.developer.shared-with-you", title: "与你共享",
                  detail: "iMessage 共享内容回流。"),
            .init(key: "com.apple.developer.group-session", title: "群组活动",
                  detail: "FaceTime SharePlay 群组会话。"),
            .init(key: "com.apple.developer.media.hls.low-latency", title: "HLS 低延迟",
                  detail: "Low-Latency HLS 直播能力。"),
            .init(key: "inter-app-audio", title: "应用间音频",
                  detail: "iOS 旧版本的应用间音频路由（已弃用）。"),
        ]),
        EntitlementGroup(category: "近场与配件", items: [
            .init(key: "com.apple.developer.carplay-audio", title: "CarPlay 音频",
                  detail: "CarPlay 音频应用。"),
            .init(key: "com.apple.developer.carplay-communication", title: "CarPlay 通讯",
                  detail: "CarPlay 通话 / 消息。"),
            .init(key: "com.apple.developer.carplay-maps", title: "CarPlay 导航",
                  detail: "CarPlay 导航类应用。"),
            .init(key: "com.apple.developer.carplay-charging", title: "CarPlay 充电",
                  detail: "CarPlay 电动车充电类应用。"),
            .init(key: "com.apple.developer.carplay-parking", title: "CarPlay 停车",
                  detail: "CarPlay 停车类应用。"),
            .init(key: "com.apple.developer.carplay-quick-ordering",
                  title: "CarPlay 快速点餐", detail: "CarPlay 餐饮 / 外卖。"),
            .init(key: "com.apple.developer.homekit", title: "HomeKit",
                  detail: "HomeKit 智能家居访问。"),
            .init(key: "com.apple.developer.nfc.readersession.formats",
                  title: "NFC 标签读取", detail: "Core NFC 读取支持。"),
            .init(key: "com.apple.developer.proximity-reader.payment.acceptance",
                  title: "在 iPhone 上轻触支付", detail: "用 iPhone 受理银行卡。"),
            .init(key: "com.apple.external-accessory.wireless-configuration",
                  title: "WAC 无线配件配置", detail: "Wireless Accessory Configuration。"),
            .init(key: "com.apple.developer.matter.allow-setup-payload",
                  title: "Matter 配网", detail: "Matter 智能家居配网能力。"),
        ]),
        EntitlementGroup(category: "健康与教育", items: [
            .init(key: "com.apple.developer.healthkit", title: "HealthKit",
                  detail: "健康数据读 / 写。"),
            .init(key: "com.apple.developer.healthkit.access",
                  title: "HealthKit 访问类型", detail: "声明可读的 HealthKit 数据类。"),
            .init(key: "com.apple.developer.healthkit.background-delivery",
                  title: "HealthKit 后台递送", detail: "允许 HealthKit 在后台派发样本更新。"),
            .init(key: "com.apple.developer.healthkit.recalibrate-estimates",
                  title: "HealthKit 重新校准", detail: "对设备测量值进行重新校准。"),
            .init(key: "com.apple.developer.game-center", title: "Game Center",
                  detail: "Game Center 排行榜 / 成就。"),
            .init(key: "com.apple.developer.siri", title: "Siri",
                  detail: "SiriKit 意图集成。"),
            .init(key: "com.apple.developer.weatherkit", title: "WeatherKit",
                  detail: "天气数据访问。"),
            .init(key: "com.apple.developer.user-fonts", title: "用户字体",
                  detail: "安装自定义字体。"),
        ]),
        EntitlementGroup(category: "开发与调试", items: [
            .init(key: "get-task-allow", title: "可被调试",
                  detail: "Development 描述文件特有：允许 lldb / Xcode 附着。"),
            .init(key: "com.apple.security.app-sandbox", title: "应用沙盒",
                  detail: "macOS 沙盒。"),
            .init(key: "com.apple.security.network.client", title: "Sandbox 网络客户端",
                  detail: "App Sandbox 出站连接。"),
            .init(key: "com.apple.security.network.server", title: "Sandbox 网络服务端",
                  detail: "App Sandbox 监听端口。"),
            .init(key: "com.apple.developer.system-extension.install",
                  title: "系统扩展安装", detail: "用户态系统扩展 (macOS)。"),
        ]),
    ]
}

import ZIPFoundation

/// 签名信息 sheet for a signed IPA: app, signing cert, app info.
struct SignedInfoView: View {
    let record: SignedRecord
    @Environment(\.dismiss) private var dismiss
    @State private var certName = ""
    @State private var teamName = ""
    @State private var profileType = ""
    @State private var build = ""
    @State private var copied = ""

    /// 优先用包内描述文件里的证书，读不到时退回签名记录里存下的信息。
    private var displayCertName: String {
        certName.isEmpty ? (record.certName ?? "") : certName
    }
    private var displayTeam: String {
        teamName.isEmpty ? (record.teamID ?? "") : teamName
    }
    private var displayProfileName: String {
        record.profileName ?? ""
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        AsyncImage(url: record.iconURL.flatMap(URL.init)) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(.red)
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.name).font(.headline)
                            HStack(spacing: 6) {
                                if !profileType.isEmpty {
                                    Text(profileType).font(.caption).bold()
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(Color.blue.opacity(0.15))
                                        .foregroundStyle(.blue)
                                        .clipShape(Capsule())
                                }
                                Text(displayTeam).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("签名证书") {
                    HStack {
                        Text(displayCertName.isEmpty
                             ? "旧版本签的名，没有记录证书"
                             : displayCertName)
                            .oneLineFit()
                            .textSelection(.enabled)
                        Spacer()
                        if !displayCertName.isEmpty {
                            Button {
                                UIPasteboard.general.string = displayCertName
                                copied = "已复制证书名"
                            } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 12) {
                        Text("描述文件")
                        Spacer(minLength: 8)
                        Text(displayProfileName.isEmpty ? "—" : displayProfileName)
                            .foregroundStyle(.secondary)
                            .oneLineFit()
                    }
                    LabeledContent("团队",
                                   value: displayTeam.isEmpty ? "—" : displayTeam)
                    if displayCertName.isEmpty {
                        Text("这条记录是旧版本签的，当时没保存证书信息，重新签名一次就会显示。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if certName.isEmpty {
                        Text("这些信息来自签名记录（包内没有描述文件）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("应用信息") {
                    LabeledContent("名称", value: record.name)
                    HStack {
                        Text("Bundle ID").foregroundStyle(.secondary)
                        Spacer()
                        Text(record.bundleId).textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = record.bundleId
                            copied = "已复制 Bundle ID"
                        } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.plain)
                    }
                    LabeledContent("版本", value: record.version)
                    if !build.isEmpty {
                        LabeledContent("Build", value: build)
                    }
                }
                if !copied.isEmpty {
                    Text(copied).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("签名信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { load() }
        }
    }
    private func load() {
        let url = SignedLibrary.shared.fileURL(record)
        guard let archive = try? Archive(url: url, accessMode: .read) else { return }
        for entry in archive {
            if entry.path.hasSuffix(".app/Info.plist") {
                var data = Data()
                _ = try? archive.extract(entry) { data.append($0) }
                if let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) as? [String: Any] {
                    build = plist["CFBundleVersion"] as? String ?? ""
                }
            }
            if entry.path.hasSuffix(".app/embedded.mobileprovision") {
                var data = Data()
                _ = try? archive.extract(entry) { data.append($0) }
                parseProfile(data)
            }
        }
    }
    private func parseProfile(_ data: Data) {
        guard let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>"),
              let plistData = String(text[start.lowerBound..<end.upperBound])
                .data(using: .isoLatin1),
              let plist = try? PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil) as? [String: Any]
        else { return }
        teamName = plist["TeamName"] as? String ?? ""
        if (plist["ProvisionsAllDevices"] as? Bool) == true {
            profileType = "Enterprise"
        } else if let devices = plist["ProvisionedDevices"] as? [String],
                  !devices.isEmpty {
            let ent = plist["Entitlements"] as? [String: Any] ?? [:]
            profileType = (ent["get-task-allow"] as? Bool) == true
                ? "Development" : "Ad Hoc"
        } else {
            profileType = "App Store"
        }
        if let certs = plist["DeveloperCertificates"] as? [Data],
           let first = certs.first,
           let certificate = SecCertificateCreateWithData(nil, first as CFData) {
            certName = SecCertificateCopySubjectSummary(certificate) as String? ?? ""
        }
    }
}


/// Minimal X.509 DER parser (SecCertificateCopyValues is macOS-only).
enum CertDER {
    struct Node { let tag: UInt8; let content: [UInt8]; let children: [Node] }
    static func parse(_ data: Data) -> (subject: [String: String],
        issuer: [String: String], notBefore: Date?, notAfter: Date?) {
        let bytes = [UInt8](data)
        guard let root = readNode(bytes, at: 0).node,
              let tbs = root.children.first else { return ([:], [:], nil, nil) }
        var fields = tbs.children
        if fields.first?.tag == 0xA0 { fields.removeFirst() }
        // serial, sigAlg, issuer, validity, subject
        guard fields.count >= 5 else { return ([:], [:], nil, nil) }
        let validity = fields[3].children
        return (nameFields(fields[4]), nameFields(fields[2]),
                validity.count > 0 ? date(validity[0]) : nil,
                validity.count > 1 ? date(validity[1]) : nil)
    }
    private static func nameFields(_ name: Node) -> [String: String] {
        let labels = ["2.5.4.3": "CN", "2.5.4.10": "O", "2.5.4.11": "OU",
                      "2.5.4.6": "C", "0.9.2342.19200300.100.1.1": "UID"]
        var result: [String: String] = [:]
        for rdn in name.children {
            for pair in rdn.children where pair.children.count == 2 {
                let oid = oidString(pair.children[0].content)
                if let label = labels[oid] {
                    result[label] = String(bytes: pair.children[1].content,
                                           encoding: .utf8) ?? ""
                }
            }
        }
        return result
    }
    private static func oidString(_ content: [UInt8]) -> String {
        guard let first = content.first else { return "" }
        var parts = [Int(first / 40), Int(first % 40)]
        var value = 0
        for byte in content.dropFirst() {
            value = (value << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 { parts.append(value); value = 0 }
        }
        return parts.map(String.init).joined(separator: ".")
    }
    private static func date(_ node: Node) -> Date? {
        let text = String(bytes: node.content, encoding: .ascii) ?? ""
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = node.tag == 0x17
            ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
        return formatter.date(from: text)
    }
    private static func readNode(_ bytes: [UInt8], at start: Int)
        -> (node: Node?, next: Int) {
        guard start + 2 <= bytes.count else { return (nil, start) }
        let tag = bytes[start]
        var index = start + 1
        var length = Int(bytes[index]); index += 1
        if length & 0x80 != 0 {
            let count = length & 0x7F
            length = 0
            for _ in 0..<count {
                guard index < bytes.count else { return (nil, start) }
                length = (length << 8) | Int(bytes[index]); index += 1
            }
        }
        guard index + length <= bytes.count else { return (nil, start) }
        let content = Array(bytes[index..<(index + length)])
        var children: [Node] = []
        if tag & 0x20 != 0 {
            var offset = 0
            while offset < content.count {
                let (child, next) = readNode(content, at: offset)
                guard let child, next > offset else { break }
                children.append(child)
                offset = next
            }
        }
        return (Node(tag: tag, content: content, children: children),
                index + length)
    }
}
