import Foundation
import Security

/// Stores the user's signing certificate (p12 + provisioning profile)
/// in the app sandbox / keychain. The certificate never leaves the device.
final class CertStore: ObservableObject {
    @Published var hasP12 = false
    @Published var hasProfile = false
    @Published var certName: String?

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
        certName = hasProfile ? profileName() : nil
    }

    func importFile(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        let dest = ext == "p12" ? p12URL : profileURL
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: url, to: dest)
        refresh()
    }

    func savePassword(_ password: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "p12-password",
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(password.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    func password() -> String? {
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

    private func profileName() -> String? {
        guard let data = try? Data(contentsOf: profileURL),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<key>Name</key>"),
              let s = text.range(of: "<string>", range: start.upperBound..<text.endIndex),
              let e = text.range(of: "</string>", range: s.upperBound..<text.endIndex)
        else { return nil }
        return String(text[s.upperBound..<e.lowerBound])
    }
}
