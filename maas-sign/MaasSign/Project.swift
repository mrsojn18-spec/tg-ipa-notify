import Foundation
import ZIPFoundation

struct ProjectMeta: Codable, Identifiable {
    var id: String
    var name: String
    var bundleId: String
    var version: String
    var outputName: String
    var outputFormat: String = "ipa"
    var fastCompression: Bool = false
    var certSlotId: String = ""
    var plugins: [String] = []
    var useGlobalPlugins: Bool = false
    var injectIntoExtensions: Bool = false
    var removeExtensions: Bool = false
    var date: Date = Date()
}

enum FileStore {
    static var docs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var input: URL { ensure(docs.appendingPathComponent("InputFile", isDirectory: true)) }
    static var output: URL { SignedLibrary.shared.dir }
    static var projects: URL { ensure(docs.appendingPathComponent("Projects", isDirectory: true)) }
    static var downloads: URL { ensure(docs.appendingPathComponent("Downloads", isDirectory: true)) }
    @discardableResult
    static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum ProjectStore {
    static func dir(_ id: String) -> URL {
        FileStore.projects.appendingPathComponent(id, isDirectory: true)
    }
    static func workDir(_ id: String) -> URL {
        dir(id).appendingPathComponent("work", isDirectory: true)
    }
    static func pluginsDir(_ id: String) -> URL {
        FileStore.ensure(dir(id).appendingPathComponent("plugins", isDirectory: true))
    }
    static func appURL(_ meta: ProjectMeta) -> URL? {
        let payload = workDir(meta.id).appendingPathComponent("Payload", isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(atPath: payload.path)) ?? []
        guard let app = items.first(where: { $0.hasSuffix(".app") }) else { return nil }
        return payload.appendingPathComponent(app)
    }
    static func list() -> [ProjectMeta] {
        let fm = FileManager.default
        let ids = (try? fm.contentsOfDirectory(atPath: FileStore.projects.path)) ?? []
        return ids.compactMap { id in
            let url = dir(id).appendingPathComponent("meta.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(ProjectMeta.self, from: data)
        }.sorted { $0.date > $1.date }
    }
    static func save(_ meta: ProjectMeta) {
        if let data = try? JSONEncoder().encode(meta) {
            try? data.write(to: dir(meta.id).appendingPathComponent("meta.json"), options: .atomic)
        }
    }
    static func create(from file: URL) throws -> ProjectMeta {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let id = UUID().uuidString
        let work = workDir(id)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            try FileManager.default.unzipItem(at: file, to: work)
        } catch {
            try? FileManager.default.removeItem(at: dir(id))
            throw error
        }
        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(atPath: payload.path)) ?? []
        guard let appName = items.first(where: { $0.hasSuffix(".app") }) else {
            try? FileManager.default.removeItem(at: dir(id))
            throw SignError.noApp
        }
        let info = NSDictionary(contentsOf: payload.appendingPathComponent(appName)
            .appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? file.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? "1.0"
        let meta = ProjectMeta(
            id: id, name: name,
            bundleId: (info["CFBundleIdentifier"] as? String) ?? "",
            version: version,
            outputName: "\(name)-\(version)-signed")
        _ = pluginsDir(id)
        save(meta)
        LogStore.append("创建项目 \(name) \(version)")
        return meta
    }
    static func delete(_ meta: ProjectMeta) {
        try? FileManager.default.removeItem(at: dir(meta.id))
    }
}

/// Read LC_LOAD_DYLIB-style load commands from the main executable.
enum MachODeps {
    static func list(appURL: URL) -> [String] {
        guard let exe = Bundle(url: appURL)?.executableURL else { return [] }
        return list(executableURL: exe)
    }

    static func list(dylibURL: URL) -> [String] {
        list(executableURL: dylibURL)
    }

    private static func list(executableURL: URL) -> [String] {
        guard let data = try? Data(contentsOf: executableURL) else { return [] }
        let bytes = [UInt8](data.prefix(2 * 1024 * 1024))
        func u32(_ off: Int, bigEndian: Bool = false) -> UInt32 {
            guard off + 4 <= bytes.count else { return 0 }
            let b = Array(bytes[off..<off + 4])
            return bigEndian
                ? (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
                : (UInt32(b[3]) << 24) | (UInt32(b[2]) << 16) | (UInt32(b[1]) << 8) | UInt32(b[0])
        }
        var bases: [Int] = []
        let magic = u32(0, bigEndian: true)
        if magic == 0xcafebabe {
            let count = Int(u32(4, bigEndian: true))
            for i in 0..<min(count, 32) {
                let off = 8 + i * 8
                let cputype = u32(off, bigEndian: true)
                if cputype == 0x0100000c || cputype == 0x01000007 {
                    bases.append(Int(u32(off + 8, bigEndian: true)))
                }
            }
        } else if magic == 0xfeedfacf || magic == 0xfeedface {
            bases = [0]
        }
        var deps: [String] = []
        let loadCmds: Set<UInt32> = [0xc, 0x80000018, 0x1f, 0x80000023, 0x8000001c]
        for base in bases {
            guard base + 32 <= bytes.count else { continue }
            guard u32(base) == 0xfeedfacf || u32(base) == 0xfeedface else { continue }
            let ncmds = Int(u32(base + 16))
            var cursor = base + 32
            for _ in 0..<ncmds {
                guard cursor + 8 <= bytes.count else { break }
                let cmd = u32(cursor)
                let size = Int(u32(cursor + 4))
                guard size > 0, cursor + size <= bytes.count else { break }
                if loadCmds.contains(cmd) {
                    let nameOff = Int(u32(cursor + 8))
                    var end = cursor + nameOff
                    var chars: [UInt8] = []
                    while end < bytes.count, bytes[end] != 0 {
                        chars.append(bytes[end]); end += 1
                    }
                    if let s = String(bytes: chars, encoding: .utf8), !deps.contains(s) {
                        deps.append(s)
                    }
                }
                cursor += size
            }
        }
        return deps
    }
}
