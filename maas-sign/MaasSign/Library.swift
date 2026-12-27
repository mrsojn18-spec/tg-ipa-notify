import Foundation

struct SignedRecord: Codable, Identifiable {
    var id: String { fileName }
    let name: String
    let bundleId: String
    let version: String
    let fileName: String
    let date: Date
    let iconURL: String?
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
        records = list.filter {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.fileName).path)
        }.sorted { $0.date > $1.date }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    /// Move a freshly signed IPA into the library and record it.
    func add(signed: SignedApp, iconURL: String?) throws -> URL {
        let fileName = signed.ipaURL.lastPathComponent
        let dest = dir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: signed.ipaURL, to: dest)

        let attributes = try FileManager.default.attributesOfItem(atPath: dest.path)
        guard let fileSize = attributes[.size] as? Int, fileSize > 0 else {
            try? FileManager.default.removeItem(at: dest)
            throw SignError.signFailed("签名文件保存失败：文件为空")
        }

        records.removeAll { $0.fileName == fileName }
        records.insert(SignedRecord(name: signed.name, bundleId: signed.bundleId,
                                    version: signed.version, fileName: fileName,
                                    date: Date(), iconURL: iconURL), at: 0)
        save()
        return dest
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
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("maassign.log")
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
