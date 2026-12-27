import Foundation
import SwiftUI

struct PluginItem: Identifiable, Codable, Equatable {
    var id: String
    var fileName: String
    var enabled: Bool
    var order: Int
    var dependencies: [String]
    var architecture: String
    var size: Int64
    var importedAt: Date

    var displayName: String { fileName }
}

final class PluginManager: ObservableObject {
    static let shared = PluginManager()

    @Published private(set) var plugins: [PluginItem] = []
    @Published var selectedID: String?

    private let storeURL: URL = {
        FileStore.migrateStateIfNeeded()
        return FileStore.state.appendingPathComponent("batch-plugins.json")
    }()

    let pluginDirectory: URL = {
        FileStore.ensure(FileStore.state.appendingPathComponent("BatchPlugins", isDirectory: true))
    }()

    init() {
        load()
        reconcileFiles()
    }

    var enabledPlugins: [PluginItem] {
        plugins
            .filter(\.enabled)
            .sorted { $0.order < $1.order }
    }

    var enabledURLs: [URL] {
        enabledPlugins.map { pluginDirectory.appendingPathComponent($0.fileName) }
    }

    func importFiles(_ urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "dylib" {
            let fileName = url.lastPathComponent
            let destination = pluginDirectory.appendingPathComponent(fileName)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                continue
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            let arch = MachOInspector.architecture(at: destination)
            let deps = MachODeps.list(dylibURL: destination)
            if let index = plugins.firstIndex(where: { $0.fileName == fileName }) {
                plugins[index].dependencies = deps
                plugins[index].architecture = arch
                plugins[index].size = size
                plugins[index].importedAt = Date()
            } else {
                plugins.append(PluginItem(
                    id: UUID().uuidString,
                    fileName: fileName,
                    enabled: true,
                    order: plugins.count,
                    dependencies: deps,
                    architecture: arch,
                    size: size,
                    importedAt: Date()
                ))
            }
        }
        normalizeOrder()
        save()
    }

    func remove(_ item: PluginItem) {
        try? FileManager.default.removeItem(at: pluginDirectory.appendingPathComponent(item.fileName))
        plugins.removeAll { $0.id == item.id }
        normalizeOrder()
        save()
    }

    func toggle(_ item: PluginItem) {
        guard let index = plugins.firstIndex(where: { $0.id == item.id }) else { return }
        plugins[index].enabled.toggle()
        normalizeOrder()
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        var moved = plugins
        moved.move(fromOffsets: source, toOffset: destination)
        let enabledOrder = moved.enumerated().filter { $0.element.enabled }.map(\.offset)
        for (position, index) in enabledOrder.enumerated() {
            moved[index].order = position
        }
        plugins = moved
        save()
    }

    func refreshMetadata() {
        for index in plugins.indices {
            let url = pluginDirectory.appendingPathComponent(plugins[index].fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            plugins[index].dependencies = MachODeps.list(dylibURL: url)
            plugins[index].architecture = MachOInspector.architecture(at: url)
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            plugins[index].size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
        save()
    }

    func dependencyIssues(for item: PluginItem) -> [String] {
        let available = Set(plugins.map(\.fileName))
        return item.dependencies.filter { dependency in
            let base = URL(fileURLWithPath: dependency).lastPathComponent
            if available.contains(base) || isSystemDependency(dependency) {
                return false
            }
            if dependency.hasPrefix("@rpath/") ||
                dependency.hasPrefix("@executable_path/") ||
                dependency.hasPrefix("@loader_path/") {
                return !hasBundledDependency(base) && !isSystemLibraryName(base)
            }
            return true
        }
    }

    private func isSystemLibraryName(_ fileName: String) -> Bool {
        let prefixes = [
            "libSystem", "libc++", "libobjc", "libz.", "libsqlite3",
            "libiconv", "libresolv", "libc.", "libdispatch", "libnetwork"
        ]
        return prefixes.contains { fileName.hasPrefix($0) }
    }

    private func hasBundledDependency(_ fileName: String) -> Bool {
        guard let enumerator = FileManager.default.enumerator(
            at: pluginDirectory,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return false }
        for case let url as URL in enumerator where url.lastPathComponent == fileName {
            return true
        }
        return false
    }

    func architectureMismatches(for architecture: String) -> [PluginItem] {
        guard !architecture.isEmpty else { return [] }
        return enabledPlugins.filter { plugin in
            !plugin.architecture.isEmpty &&
            !plugin.architecture.localizedCaseInsensitiveContains(architecture) &&
            !plugin.architecture.localizedCaseInsensitiveContains("universal")
        }
    }

    private func reconcileFiles() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: pluginDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        let existing = Set(plugins.map(\.fileName))
        for url in files where url.pathExtension.lowercased() == "dylib" && !existing.contains(url.lastPathComponent) {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            plugins.append(PluginItem(
                id: UUID().uuidString,
                fileName: url.lastPathComponent,
                enabled: true,
                order: plugins.count,
                dependencies: MachODeps.list(dylibURL: url),
                architecture: MachOInspector.architecture(at: url),
                size: size,
                importedAt: Date()
            ))
        }
        plugins.removeAll { !FileManager.default.fileExists(
            atPath: pluginDirectory.appendingPathComponent($0.fileName).path
        ) }
        normalizeOrder()
        save()
    }

    private func normalizeOrder() {
        var position = 0
        for index in plugins.indices where plugins[index].enabled {
            plugins[index].order = position
            position += 1
        }
    }

    private func isSystemDependency(_ path: String) -> Bool {
        path.hasPrefix("/usr/lib/") ||
        path.hasPrefix("/System/Library/")
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(plugins) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([PluginItem].self, from: data) else { return }
        plugins = decoded.sorted { $0.order < $1.order }
    }
}

enum MachOInspector {
    static func architecture(at url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        let bytes = [UInt8](data.prefix(4096))
        guard bytes.count >= 8 else { return "" }
        let magic = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        if magic == 0xcafebabe {
            guard bytes.count >= 32 else { return "" }
            let count = Int(UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16 | UInt32(bytes[6]) << 8 | UInt32(bytes[7]))
            var architectures: [String] = []
            for index in 0..<min(count, 32) {
                let offset = 8 + index * 8
                guard offset + 8 <= bytes.count else { break }
                let cputype = UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
                    | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
                if let name = cpuName(cputype) { architectures.append(name) }
            }
            return architectures.isEmpty ? "unknown" : architectures.joined(separator: ", ")
        }
        guard magic == 0xfeedfacf || magic == 0xfeedface else { return "" }
        let cputype = UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16
            | UInt32(bytes[6]) << 8 | UInt32(bytes[7])
        return cpuName(cputype) ?? "unknown"
    }

    private static func cpuName(_ cputype: UInt32) -> String? {
        switch cputype {
        case 0x0100000c: return "arm64"
        case 0x01000007: return "x86_64"
        case 0x0000000c: return "armv7"
        case 0x00000007: return "x86"
        default: return nil
        }
    }
}
