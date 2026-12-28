import Foundation
import ZIPFoundation

struct ProjectMeta: Codable, Identifiable, Hashable {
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
    /// 由哪个 IPA 解出来的。复用项目时同时核对文件名、大小和修改时间，
    /// 同名新包不会再误打开旧工作区。
    var sourceFile: String?
    var sourceSize: Int64?
    var sourceModifiedAt: Date?
}

enum FileStore {
    static var docs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var input: URL { ensure(docs.appendingPathComponent("InputFile", isDirectory: true)) }
    static var output: URL { SignedLibrary.shared.dir }
    static var projects: URL { ensure(docs.appendingPathComponent("Projects", isDirectory: true)) }
    static var downloads: URL { ensure(docs.appendingPathComponent("Downloads", isDirectory: true)) }

    /// 导入/下载落盘时不覆盖同名旧文件：同名就加 -2、-3。
    static func uniqueDestination(in dir: URL, preferredName: String) -> URL {
        let safe = preferredName.isEmpty ? "download.ipa" : preferredName
        var candidate = dir.appendingPathComponent(safe)
        guard FileManager.default.fileExists(atPath: candidate.path) else {
            return candidate
        }
        let ext = candidate.pathExtension
        let base = candidate.deletingPathExtension().lastPathComponent
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = dir.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    /// 应用自身状态（批量队列、批量设置、插件配置、运行日志、任务诊断、插件目录）。
    /// 放在 Application Support 里，用户可见的 Documents 根目录只留真正的文件。
    static var state: URL {
        ensure(FileManager.default.urls(for: .applicationSupportDirectory,
                                        in: .userDomainMask)[0]
            .appendingPathComponent("MaasSign", isDirectory: true))
    }

    /// 旧版本直接写在 Documents 根下的状态文件与目录，需要搬进 state。
    static let legacyStateNames = ["batch-queue.json", "batch-settings.json",
                                   "batch-plugins.json", "task-diagnostics.json",
                                   "maassign.log"]
    private static let legacyStateDirName = "BatchPlugins"

    /// 首次运行把旧位置的状态搬走，避免升级后队列/设置/插件丢失。
    static func migrateStateIfNeeded() {
        let flag = "FileStore.stateMigrated.v1"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        let fm = FileManager.default
        for name in legacyStateNames {
            let old = docs.appendingPathComponent(name)
            let new = state.appendingPathComponent(name)
            guard fm.fileExists(atPath: old.path),
                  !fm.fileExists(atPath: new.path) else { continue }
            try? fm.moveItem(at: old, to: new)
        }
        let oldPlugins = docs.appendingPathComponent(legacyStateDirName)
        let newPlugins = state.appendingPathComponent(legacyStateDirName)
        if fm.fileExists(atPath: oldPlugins.path),
           !fm.fileExists(atPath: newPlugins.path) {
            try? fm.moveItem(at: oldPlugins, to: newPlugins)
        }
        UserDefaults.standard.set(true, forKey: flag)
    }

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
    private static func sourceSignature(_ file: URL) -> (size: Int64, modified: Date)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = attrs[.size] as? NSNumber,
              let modified = attrs[.modificationDate] as? Date else { return nil }
        return (size.int64Value, modified)
    }

    /// 同一个 IPA 已经解过就直接复用；同名但大小/修改时间不同的是新包，重新解。
    static func existing(for file: URL) -> ProjectMeta? {
        guard let sig = sourceSignature(file) else { return nil }
        return list().first {
            $0.sourceFile == file.lastPathComponent
                && $0.sourceSize == sig.size
                && $0.sourceModifiedAt == sig.modified
        }
    }

    static func create(from file: URL) throws -> ProjectMeta {
        if let reused = existing(for: file) {
            NotificationCenter.default.post(name: .filesChanged, object: nil)
            return reused
        }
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
        let sig = sourceSignature(file)
        var meta = ProjectMeta(
            id: id, name: name,
            bundleId: (info["CFBundleIdentifier"] as? String) ?? "",
            version: version,
            outputName: "\(name)-\(version)-signed",
            sourceFile: file.lastPathComponent,
            sourceSize: sig?.size,
            sourceModifiedAt: sig?.modified)
        // 应用配置里的两个默认开关在新建项目时生效；已有项目保留自己的设置。
        meta.removeExtensions = UserDefaults.standard.bool(forKey: "default-remove-extensions")
        meta.injectIntoExtensions = UserDefaults.standard.bool(forKey: "default-inject-extensions")
        _ = pluginsDir(id)
        save(meta)
        LogStore.append("创建项目 \(name) \(version)")
        NotificationCenter.default.post(name: .filesChanged, object: nil)
        return meta
    }
    static func delete(_ meta: ProjectMeta) {
        try? FileManager.default.removeItem(at: dir(meta.id))
        NotificationCenter.default.post(name: .filesChanged, object: nil)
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

    /// 读取 Mach-O 的 dylib 加载命令。
    /// 单架构包（绝大多数 IPA）是小端，fat 包头是大端，这里两种都认，
    /// 否则 arm64 单架构包会被误判成「0 条依赖」。
    private static func list(executableURL: URL) -> [String] {
        guard let data = try? Data(contentsOf: executableURL) else { return [] }
        let bytes = [UInt8](data.prefix(2 * 1024 * 1024))

        func u32(_ off: Int, big: Bool) -> UInt32 {
            guard off >= 0, off + 4 <= bytes.count else { return 0 }
            let b = Array(bytes[off..<off + 4])
            return big
                ? (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
                : (UInt32(b[3]) << 24) | (UInt32(b[2]) << 16) | (UInt32(b[1]) << 8) | UInt32(b[0])
        }

        let magicLE = u32(0, big: false)
        let magicBE = u32(0, big: true)
        // (起始偏移, 该架构头是否大端)
        var slices: [(base: Int, big: Bool)] = []

        if magicBE == 0xcafebabe {
            // fat 头字段固定大端；里面的单个架构一般是小端。
            let count = Int(u32(4, big: true))
            for i in 0..<min(count, 32) {
                // fat_arch 每条 20 字节：cputype/cpusubtype/offset/size/align。
                let off = 8 + i * 20
                slices.append((Int(u32(off + 8, big: true)), false))
            }
        } else if magicLE == 0xfeedfacf || magicLE == 0xfeedface {
            slices = [(0, false)]
        } else if magicBE == 0xfeedfacf || magicBE == 0xfeedface {
            slices = [(0, true)]
        }

        var deps: [String] = []
        let loadCmds: Set<UInt32> = [
            0xc,          // LC_LOAD_DYLIB
            0x80000018,   // LC_LOAD_WEAK_DYLIB
            0x1f, 0x8000001f, // LC_REEXPORT_DYLIB
            0x20, 0x80000020, // LC_LAZY_LOAD_DYLIB
            0x80000023    // LC_LOAD_UPWARD_DYLIB
        ]

        for slice in slices {
            let base = slice.base
            let big = slice.big
            guard base + 28 <= bytes.count else { continue }
            let magic = u32(base, big: big)
            guard magic == 0xfeedfacf || magic == 0xfeedface else { continue }
            let headerSize = magic == 0xfeedfacf ? 32 : 28
            let ncmds = Int(u32(base + 16, big: big))
            var cursor = base + headerSize
            for _ in 0..<ncmds {
                guard cursor + 8 <= bytes.count else { break }
                let cmd = u32(cursor, big: big)
                let size = Int(u32(cursor + 4, big: big))
                guard size > 0, cursor + size <= bytes.count else { break }
                if loadCmds.contains(cmd) {
                    let nameOff = Int(u32(cursor + 8, big: big))
                    var end = cursor + nameOff
                    var chars: [UInt8] = []
                    while end < bytes.count, bytes[end] != 0 {
                        chars.append(bytes[end]); end += 1
                    }
                    if let s = String(bytes: chars, encoding: .utf8),
                       !s.isEmpty, !deps.contains(s) {
                        deps.append(s)
                    }
                }
                cursor += size
            }
        }
        return deps
    }
}
