import Foundation
import CommonCrypto
import ZIPFoundation

struct SignedRecord: Codable, Identifiable, Hashable {
    var id: String { fileName }
    let name: String
    let bundleId: String
    let version: String
    let fileName: String
    let date: Date
    let iconURL: String?
    let fileSize: Int64?
    let modifiedAt: Date?
    let sha256: String?
    /// 签名时使用的证书名；包内描述文件读不到时用它兜底展示。
    var certName: String?
    /// 签名时使用的描述文件名称与团队，同样用于兜底。
    var profileName: String?
    var teamID: String?
}

/// Signed IPA library ("项目"): signed packages persist in
/// Documents/signed so they can be reinstalled or exported.
final class SignedLibrary: ObservableObject {
    static let shared = SignedLibrary()
    @Published var records: [SignedRecord] = []

    var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("signed", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private var indexURL: URL { dir.appendingPathComponent("index.json") }

    init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([SignedRecord].self, from: data)
        else { records = []; return }
        var valid: [SignedRecord] = []
        var changed = false
        for record in list {
            do {
                try verify(record, deep: false)
                valid.append(record)
            } catch {
                changed = true
            }
        }
        records = valid.sorted { $0.date > $1.date }
        if changed { save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    /// Move a freshly signed IPA into the library and record it.
    func add(signed: SignedApp, iconURL: String?,
             certName: String? = nil, profileName: String? = nil,
             teamID: String? = nil) throws -> URL {
        let baseName = signed.ipaURL.deletingPathExtension().lastPathComponent
        let fileName = uniqueFileName(for: baseName)
        let dest = dir.appendingPathComponent(fileName)
        let tempDest = dir.appendingPathComponent(".\(fileName).\(UUID().uuidString).tmp")
        try? FileManager.default.removeItem(at: tempDest)
        do {
            try FileManager.default.copyItem(at: signed.ipaURL, to: tempDest)
            try validateIPA(tempDest)
            let attributes = try FileManager.default.attributesOfItem(atPath: tempDest.path)
            guard let fileSize = attributes[.size] as? Int64, fileSize > 0 else {
                throw SignError.signFailed("签名文件保存失败：文件为空")
            }
            let modifiedAt = attributes[.modificationDate] as? Date
            let digest = try sha256(of: tempDest)
            try FileManager.default.moveItem(at: tempDest, to: dest)

            records.removeAll { $0.fileName == fileName }
            records.insert(SignedRecord(name: signed.name, bundleId: signed.bundleId,
                                        version: signed.version, fileName: fileName,
                                        date: Date(), iconURL: iconURL,
                                        fileSize: fileSize, modifiedAt: modifiedAt,
                                        sha256: digest, certName: certName,
                                        profileName: profileName,
                                        teamID: teamID), at: 0)
            save()
            return dest
        } catch {
            try? FileManager.default.removeItem(at: tempDest)
            throw error
        }
    }

    private func uniqueFileName(for baseName: String) -> String {
        let safe = baseName.isEmpty ? "signed" : baseName
        var candidate = "\(safe).ipa"
        var index = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path)
                || records.contains(where: { $0.fileName == candidate }) {
            candidate = "\(safe)-\(index).ipa"
            index += 1
        }
        return candidate
    }

    func validateIPA(_ url: URL) throws {
        guard let archive = Archive(url: url, accessMode: .read) else {
            throw SignError.signFailed("签名文件不是有效的 IPA：无法读取压缩包")
        }
        let hasPayloadApp = archive.contains { entry in
            entry.path.hasPrefix("Payload/") && entry.path.contains(".app/")
        }
        let hasPayloadDir = archive.contains { $0.path == "Payload/" || $0.path == "Payload" }
        guard hasPayloadApp || hasPayloadDir else {
            throw SignError.signFailed("签名文件不是有效的 IPA：缺少 Payload 应用目录")
        }
    }

    func verify(_ record: SignedRecord, deep: Bool = true) throws {
        let url = fileURL(record)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SignError.signFailed("签名文件不存在，请重新签名")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? Int64, size > 0 else {
            throw SignError.signFailed("签名文件为空，请重新签名")
        }
        if let expectedSize = record.fileSize, expectedSize != size {
            throw SignError.signFailed("签名文件大小不一致，请重新签名")
        }
        if !deep { return }
        try validateIPA(url)
        if let expectedHash = record.sha256 {
            let actual = try sha256(of: url)
            guard actual == expectedHash else {
                throw SignError.signFailed("签名文件校验值不一致，请重新签名")
            }
        }
    }

    private func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        while true {
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            data.withUnsafeBytes { bytes in
                _ = CC_SHA256_Update(&context, bytes.baseAddress, CC_LONG(data.count))
            }
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func delete(_ record: SignedRecord) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(record.fileName))
        records.removeAll { $0.fileName == record.fileName }
        save()
    }

    func fileURL(_ record: SignedRecord) -> URL {
        dir.appendingPathComponent(record.fileName)
    }
}

enum LogStore {
    static var url: URL {
        FileStore.migrateStateIfNeeded()
        return FileStore.state.appendingPathComponent("maassign.log")
    }
    static func append(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = "[\(f.string(from: Date()))] \(line)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }
}
