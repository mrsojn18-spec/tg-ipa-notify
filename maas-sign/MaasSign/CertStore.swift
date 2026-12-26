import Foundation
import Security

struct ProfileInfo {
    let name: String
    let teamID: String
    let applicationID: String
    let expiration: Date?
    let entitlements: [String: Any]
    let developerCertificates: [Data]

    /// Bundle ID scope from application-identifier, e.g. "TEAMID.*" -> "*",
    /// "TEAMID.com.example.app" -> "com.example.app".
    var bundleScope: String {
        if applicationID.hasPrefix(teamID + ".") {
            return String(applicationID.dropFirst(teamID.count + 1))
        }
        return applicationID
    }
    var isExpired: Bool {
        if let expiration { return expiration < Date() }
        return false
    }
}

enum CertError: LocalizedError {
    case unsupportedFile(String)
    case invalidProfile(String)
    case invalidP12(String)
    case wrongPassword
    case pairMismatch
    case expired(String)
    var errorDescription: String? {
        switch self {
        case .unsupportedFile(let name):
            return "不支持的文件：\(name)（只要 .p12/.pfx 和 .mobileprovision）"
        case .invalidProfile(let why):
            return "描述文件读不了：\(why)"
        case .invalidP12(let why):
            return "p12 读不了：\(why)"
        case .wrongPassword:
            return "p12 密码不对"
        case .pairMismatch:
            return "p12 和描述文件不是一套的（证书对不上）"
        case .expired(let name):
            return "描述文件已过期：\(name)"
        }
    }
}

/// Stores the user's signing certificate (p12 + provisioning profile)
/// in the app sandbox / keychain. The certificate never leaves the device.
final class CertStore: ObservableObject {
    @Published var hasP12 = false
    @Published var hasProfile = false
    @Published var certName: String?
    @Published var profileSummary: String?
    @Published var passwordSaved = false

    private var memoryPassword: String?

    private var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cert", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    var p12URL: URL { dir.appendingPathComponent("cert.p12") }
    var profileURL: URL { dir.appendingPathComponent("cert.mobileprovision") }

    init() { refresh() }

    func refresh() {
        hasP12 = FileManager.default.fileExists(atPath: p12URL.path)
        hasProfile = FileManager.default.fileExists(atPath: profileURL.path)
        let info = hasProfile ? profileInfo() : nil
        certName = info?.name
        if let info {
            var parts = ["团队 \(info.teamID)", "包名范围 \(info.bundleScope)"]
            if let exp = info.expiration {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM-dd"
                parts.append("到期 \(f.string(from: exp))")
            }
            profileSummary = parts.joined(separator: " · ")
        } else {
            profileSummary = nil
        }
        passwordSaved = UserDefaults.standard.bool(forKey: "p12-password-saved")
            || memoryPassword != nil
    }

    func importFile(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        let data = try Data(contentsOf: url)
        switch ext {
        case "p12", "pfx":
            try data.write(to: p12URL, options: .atomic)
        case "mobileprovision":
            // Validate before overwriting a good profile.
            _ = try Self.parseProfile(data)
            try data.write(to: profileURL, options: .atomic)
        default:
            throw CertError.unsupportedFile(url.lastPathComponent)
        }
        refresh()
    }

    /// Returns true when the password reached the keychain. When the
    /// keychain refuses (entitlement mismatch), keep it in memory for
    /// this session so signing still works, and say so to the caller.
    @discardableResult
    func savePassword(_ password: String) -> Bool {
        memoryPassword = password
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "p12-password",
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(password.utf8)
        let status = SecItemAdd(add as CFDictionary, nil)
        let ok = status == errSecSuccess
        UserDefaults.standard.set(ok, forKey: "p12-password-saved")
        refresh()
        return ok
    }

    func password() -> String? {
        if let memoryPassword { return memoryPassword }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "p12-password",
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func profileInfo() -> ProfileInfo? {
        guard let data = try? Data(contentsOf: profileURL) else { return nil }
        return try? Self.parseProfile(data)
    }

    static func parseProfile(_ data: Data) throws -> ProfileInfo {
        // A .mobileprovision is a CMS blob wrapping an XML plist.
        guard let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>"),
              let plistData = String(text[start.lowerBound..<end.upperBound])
                .data(using: .isoLatin1),
              let plist = try? PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil) as? [String: Any]
        else {
            throw CertError.invalidProfile("里面找不到配置内容，可能选错文件了")
        }
        let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
        let teamID = (plist["TeamIdentifier"] as? [String])?.first ?? ""
        let appID = entitlements["application-identifier"] as? String ?? ""
        guard !teamID.isEmpty, !appID.isEmpty else {
            throw CertError.invalidProfile("缺团队或包名信息")
        }
        return ProfileInfo(
            name: plist["Name"] as? String ?? "未命名",
            teamID: teamID,
            applicationID: appID,
            expiration: plist["ExpirationDate"] as? Date,
            entitlements: entitlements,
            developerCertificates: plist["DeveloperCertificates"] as? [Data] ?? [])
    }

    /// Full preflight: profile parses and is in date, p12 opens with the
    /// saved password, and the p12 certificate is one of the profile's
    /// developer certificates. Throws a specific CertError otherwise.
    func validate() throws -> ProfileInfo {
        guard hasProfile else {
            throw CertError.invalidProfile("还没导入描述文件")
        }
        guard hasP12 else {
            throw CertError.invalidP12("还没导入 p12")
        }
        let info = try Self.parseProfile(try Data(contentsOf: profileURL))
        if info.isExpired {
            throw CertError.expired(info.name)
        }
        let pass = password() ?? ""
        let p12Data = try Data(contentsOf: p12URL)
        let certData = try Self.p12CertificateData(p12Data, password: pass)
        if !info.developerCertificates.isEmpty,
           !info.developerCertificates.contains(certData) {
            throw CertError.pairMismatch
        }
        return info
    }

    private static func p12CertificateData(_ data: Data, password: String) throws -> Data {
        // Try the given password, then empty (some p12s have no password
        // but a MAC that only verifies with the empty string).
        var lastStatus: OSStatus = errSecParam
        for candidate in [password, ""] {
            var items: CFArray?
            let options = [kSecImportExportPassphrase as String: candidate]
            let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
            lastStatus = status
            if status == errSecSuccess,
               let list = items as? [[String: Any]],
               let first = list.first,
               let identity = first[kSecImportItemIdentity as String] {
                var cert: SecCertificate?
                if SecIdentityCopyCertificate(identity as! SecIdentity, &cert) == errSecSuccess,
                   let cert {
                    return SecCertificateCopyData(cert) as Data
                }
                throw CertError.invalidP12("里面没有证书")
            }
            if candidate == "" { break }
        }
        if lastStatus == errSecAuthFailed {
            throw CertError.wrongPassword
        }
        throw CertError.invalidP12("系统打不开这个文件（错误码 \(lastStatus)），可能不是 p12 或已损坏")
    }
}
