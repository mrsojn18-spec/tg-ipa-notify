import Foundation
import UIKit
import CommonCrypto
import ZIPFoundation

enum AppIconExtractor {
    private static let cacheDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("icon-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func cachedIconURL(for file: URL) -> URL? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date else {
            return nil
        }
        let key = "\(file.path)-\(size.int64Value)-\(modified.timeIntervalSince1970)"
        let hash = StableHash.sha256Hex(key)
        let destination = cacheDirectory.appendingPathComponent(hash + ".png")
        guard FileManager.default.fileExists(atPath: destination.path),
              let data = try? Data(contentsOf: destination),
              UIImage(data: data) != nil else {
            return nil
        }
        return destination
    }

    static func iconURL(for file: URL) async -> URL? {
        if let cached = cachedIconURL(for: file) { return cached }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }

        return await Task.detached(priority: .utility) {
            guard let image = extractIcon(from: file) else { return nil }
            guard let data = image.pngData() else { return nil }
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let size = attributes[.size] as? NSNumber,
                  let modified = attributes[.modificationDate] as? Date else {
                return nil
            }
            let key = "\(file.path)-\(size.int64Value)-\(modified.timeIntervalSince1970)"
            let destination = cacheDirectory.appendingPathComponent(StableHash.sha256Hex(key) + ".png")
            do {
                try data.write(to: destination, options: .atomic)
                return destination
            } catch {
                return nil
            }
        }.value
    }

    /// 直接从已解包的 .app 目录取图标（项目工作区里就是解包后的结构）。
    static func iconURL(forAppBundle app: URL) async -> URL? {
        let modified = (try? FileManager.default.attributesOfItem(atPath: app.path))?[.modificationDate] as? Date
        let key = "\(app.path)-\(modified?.timeIntervalSince1970 ?? 0)"
        let destination = cacheDirectory.appendingPathComponent(StableHash.sha256Hex(key) + ".png")
        if let data = try? Data(contentsOf: destination), UIImage(data: data) != nil {
            return destination
        }
        return await Task.detached(priority: .utility) {
            guard let image = extractIconFromApp(app), let data = image.pngData() else { return nil }
            do {
                try data.write(to: destination, options: .atomic)
                return destination
            } catch {
                return nil
            }
        }.value
    }

    static func extractIcon(from file: URL) -> UIImage? {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("icon-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            try FileManager.default.unzipItem(at: file, to: work)
            let payload = work.appendingPathComponent("Payload", isDirectory: true)
            let apps = try FileManager.default.contentsOfDirectory(atPath: payload.path)
                .filter { $0.hasSuffix(".app") }
            guard let appName = apps.first else { return nil }
            return extractIconFromApp(payload.appendingPathComponent(appName))
        } catch {
            return nil
        }
    }

    /// 从一个 .app 目录里按 Info.plist 的图标声明找图片并归一化。
    static func extractIconFromApp(_ app: URL) -> UIImage? {
        let infoURL = app.appendingPathComponent("Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL) as? [String: Any] else { return nil }
        let iconNames = preferredIconNames(from: info)
        let candidates = iconNames.flatMap { name in
            iconCandidates(in: app, baseName: name)
        }
        for candidate in candidates {
            if let image = UIImage(contentsOfFile: candidate.path),
               let normalized = normalize(image) {
                return normalized
            }
        }
        return nil
    }

    private static func preferredIconNames(from info: [String: Any]) -> [String] {
        var names: [String] = []
        if let icons = info["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String] {
            names.append(contentsOf: files)
        }
        if let icons = info["CFBundleIcons~ipad"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String] {
            names.append(contentsOf: files)
        }
        if let files = info["CFBundleIconFiles"] as? [String] {
            names.append(contentsOf: files)
        }
        if let single = info["CFBundleIconFile"] as? String {
            names.append(single)
        }
        return Array(Set(names))
    }

    private static func iconCandidates(in app: URL, baseName: String) -> [URL] {
        let fm = FileManager.default
        let base = baseName.hasSuffix(".png")
            ? String(baseName.dropLast(4))
            : baseName
        let direct = app.appendingPathComponent(base + ".png")
        var result: [URL] = []
        if fm.fileExists(atPath: direct.path) { result.append(direct) }

        let suffixes = ["@3x", "@2x", "@1x", ""]
        for suffix in suffixes {
            for scale in ["", "-60", "-40", "-29"] {
                let name = "\(base)\(scale)\(suffix).png"
                let url = app.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path), !result.contains(url) {
                    result.append(url)
                }
            }
        }

        let contents = (try? fm.contentsOfDirectory(atPath: app.path)) ?? []
        let matching = contents.filter {
            $0.lowercased().hasPrefix(base.lowercased()) && $0.lowercased().hasSuffix(".png")
        }.map { app.appendingPathComponent($0) }
        result.append(contentsOf: matching)
        return result
    }

    private static func normalize(_ image: UIImage) -> UIImage? {
        let size = CGSize(width: 120, height: 120)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

enum StableHash {
    static func sha256Hex(_ string: String) -> String {
        let data = Data(string.utf8)
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { bytes in
            _ = CC_SHA256(bytes.baseAddress, CC_LONG(data.count), &hash)
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}

