import Foundation
import Zsign
import ZIPFoundation

enum SignStage: String {
    case downloading = "下载中"
    case unzipping = "解包中"
    case signing = "签名中"
    case packing = "打包中"
    case ready = "准备安装"
}

struct SignOptions {
    var customName = ""
    var customBundleId = ""
    var customVersion = ""
    var removeExtensions = false
    var injectionFiles: [URL] = []
    var injectIntoExtensions = false
    var outputName = ""
    var outputFormat = "ipa"
    var fastCompression = false
}

struct SignedApp {
    let ipaURL: URL
    let bundleId: String
    let name: String
    let version: String
}

enum SignError: LocalizedError {
    case noApp
    case signFailed(String)
    case bundleMismatch(String)
    var errorDescription: String? {
        switch self {
        case .noApp: return "IPA 里找不到 .app"
        case .signFailed(let log):
            return log.isEmpty
                ? "签名失败（Zsign 没给出原因）"
                : "签名失败：\(log)"
        case .bundleMismatch(let why):
            return why
        }
    }
}

/// Zsign writes its real error to stdout. Capture it during signing so a
/// failure can show the actual reason instead of a generic message.
final class StdoutCapture {
    private var savedFD: Int32 = -1
    private var readFD: Int32 = -1
    private var thread: Thread?
    private let lock = NSLock()
    private var buffer = Data()

    func start() {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return }
        readFD = fds[0]
        savedFD = dup(STDOUT_FILENO)
        dup2(fds[1], STDOUT_FILENO)
        close(fds[1])
        let readFD = self.readFD
        thread = Thread { [weak self] in
            var chunk = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = read(readFD, &chunk, chunk.count)
                if n <= 0 { break }
                self?.lock.lock()
                self?.buffer.append(chunk, count: n)
                self?.lock.unlock()
            }
        }
        thread?.start()
    }

    func stop() -> String {
        if savedFD >= 0 {
            dup2(savedFD, STDOUT_FILENO)
            close(savedFD)
            savedFD = -1
        }
        // Closing our write side happens via dup2 restore; give the
        // reader a moment to drain, then close the read end.
        Thread.sleep(forTimeInterval: 0.2)
        if readFD >= 0 {
            close(readFD)
            readFD = -1
        }
        lock.lock()
        let data = buffer
        lock.unlock()
        let text = String(data: data, encoding: .utf8) ?? ""
        // Keep only the lines that explain a failure.
        let interesting = text.split(separator: "\n").map(String.init).filter {
            $0.contains(">>>") && ($0.lowercased().contains("fail")
                || $0.lowercased().contains("can't")
                || $0.lowercased().contains("error")
                || $0.lowercased().contains("invalid"))
        }
        return interesting.suffix(3).joined(separator: "；")
    }
}

final class SigningService {
    func downloadSignPack(app: SourceApp, cert: CertStore,
                          options: SignOptions = SignOptions(),
                          progress: @escaping (SignStage) -> Void) async throws -> SignedApp {
        guard let url = app.downloadURL else { throw SignError.noApp }
        _ = try cert.validate()
        progress(.downloading)
        let (tmp, _) = try await URLSession.shared.download(from: url)
        return try await signIPA(at: tmp, fallbackName: app.name,
                                 fallbackVersion: app.version, icon: app.icon,
                                 cert: cert, options: options, progress: progress)
    }

    func signLocalPack(file: URL, cert: CertStore,
                       options: SignOptions = SignOptions(),
                       progress: @escaping (SignStage) -> Void) async throws -> SignedApp {
        _ = try cert.validate()
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        // Copy out of the security-scoped location before unzipping.
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".ipa")
        try FileManager.default.copyItem(at: file, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        return try await signIPA(at: copy, fallbackName: file.deletingPathExtension().lastPathComponent,
                                 fallbackVersion: "1.0", icon: nil,
                                 cert: cert, options: options, progress: progress)
    }

    func signProject(meta: ProjectMeta, cert: CertStore,
                     progress: @escaping (SignStage) -> Void) async throws -> SignedApp {
        if !meta.certSlotId.isEmpty { cert.selectSlot(meta.certSlotId) }
        _ = try cert.validate()
        progress(.packing)
        let payload = ProjectStore.workDir(meta.id)
            .appendingPathComponent("Payload", isDirectory: true)
        let tmpIPA = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".ipa")
        try FileManager.default.zipItem(at: payload, to: tmpIPA,
                                        shouldKeepParent: true)
        defer { try? FileManager.default.removeItem(at: tmpIPA) }
        var options = SignOptions()
        options.customName = meta.name
        options.customBundleId = meta.bundleId
        options.customVersion = meta.version
        options.removeExtensions = meta.removeExtensions
        options.injectionFiles = meta.plugins.map {
            ProjectStore.pluginsDir(meta.id).appendingPathComponent($0)
        }
        options.injectIntoExtensions = meta.injectIntoExtensions
        options.outputName = meta.outputName
        options.outputFormat = meta.outputFormat
        options.fastCompression = meta.fastCompression
        return try await signIPA(at: tmpIPA, fallbackName: meta.name,
                                 fallbackVersion: meta.version, icon: nil,
                                 cert: cert, options: options, progress: progress)
    }

    private func signIPA(at tmp: URL, fallbackName: String, fallbackVersion: String,
                         icon: String?, cert: CertStore, options: SignOptions,
                         progress: @escaping (SignStage) -> Void) async throws -> SignedApp {
        let profile = try cert.validate()

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        progress(.unzipping)
        let unzipDir = work.appendingPathComponent("unzipped", isDirectory: true)
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: tmp, to: unzipDir)

        let payload = unzipDir.appendingPathComponent("Payload", isDirectory: true)
        let contents = try FileManager.default.contentsOfDirectory(atPath: payload.path)
        guard let appName = contents.first(where: { $0.hasSuffix(".app") }) else {
            throw SignError.noApp
        }
        let appPath = payload.appendingPathComponent(appName)

        let infoURL = appPath.appendingPathComponent("Info.plist")
        let info = NSDictionary(contentsOf: infoURL) as? [String: Any] ?? [:]
        var bundleId = info["CFBundleIdentifier"] as? String ?? "com.maas.signed"
        let originalBundleId = bundleId
        if !options.customBundleId.isEmpty { bundleId = options.customBundleId }
        let name = options.customName.isEmpty
            ? ((info["CFBundleDisplayName"] as? String)
               ?? (info["CFBundleName"] as? String) ?? fallbackName)
            : options.customName
        let version = options.customVersion.isEmpty
            ? ((info["CFBundleShortVersionString"] as? String) ?? fallbackVersion)
            : options.customVersion

        // Bundle ID must match the profile's application-identifier:
        // wildcard keeps the original ID (apps coexist); an explicit
        // profile only allows its one ID, so apps overwrite each
        // other — keeping the original ID fails integrity instead.
        var customIdentifier = bundleId != originalBundleId ? bundleId : ""
        let scope = profile.bundleScope
        if scope == "*" {
            // wildcard, keep original
        } else if scope.hasSuffix(".*") {
            let prefix = String(scope.dropLast(1))
            if !bundleId.hasPrefix(prefix) {
                customIdentifier = prefix + bundleId
                bundleId = customIdentifier
            }
        } else if scope != bundleId {
            customIdentifier = scope
            bundleId = scope
        }

        // Entitlements from the profile with wildcards resolved to the
        // final bundle ID (same approach as Feather's merge step).
        let entitlementsPath = try Self.writeEntitlements(
            profile: profile, bundleId: bundleId, in: work)

        if options.removeExtensions {
            for sub in ["PlugIns", "Extensions", "Watch"] {
                try? FileManager.default.removeItem(
                    at: appPath.appendingPathComponent(sub, isDirectory: true))
            }
        }
        Self.prepareBundle(appPath)
        if !options.injectionFiles.isEmpty {
            try Self.injectDylibs(options.injectionFiles, into: appPath,
                                  extensions: options.injectIntoExtensions)
        }

        progress(.signing)
        let password = cert.password() ?? ""
        let (ok, log): (Bool, String) = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let capture = StdoutCapture()
                capture.start()
                let result = Zsign.sign(appPath: appPath.path,
                               provisionPath: cert.profileURL.path,
                               p12Path: cert.p12URL.path,
                               p12Password: password,
                               entitlementsPath: entitlementsPath,
                               customIdentifier: customIdentifier,
                               customName: options.customName,
                               customVersion: options.customVersion,
                               adhoc: false,
                               removeProvision: true) { _ in }
                let captured = capture.stop()
                cont.resume(returning: (result, captured))
            }
        }
        guard ok else { throw SignError.signFailed(log) }

        progress(.packing)
        let outName = options.outputName.isEmpty ? "\(name)-signed" : options.outputName
        let signedIPA = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(outName).\(options.outputFormat)")
        try? FileManager.default.removeItem(at: signedIPA)
        try FileManager.default.zipItem(
            at: payload, to: signedIPA, shouldKeepParent: true,
            compressionMethod: options.fastCompression ? .none : .deflate)
        progress(.ready)
        let signed = SignedApp(ipaURL: signedIPA, bundleId: bundleId,
                               name: name, version: version)
        let stored = SignedLibrary.shared.add(signed: signed, iconURL: icon)
        LogStore.append("签名成功 \(name) \(version) (\(bundleId))")
        return SignedApp(ipaURL: stored, bundleId: bundleId,
                         name: name, version: version)
    }

    /// Copy dylibs into Frameworks/ and add load commands to the main
    /// executable (and optionally extensions), mirroring Feather.
    private static func injectDylibs(_ files: [URL], into appPath: URL,
                                     extensions: Bool) throws {
        let fm = FileManager.default
        let frameworks = appPath.appendingPathComponent("Frameworks", isDirectory: true)
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
        guard let mainExe = Bundle(url: appPath)?.executableURL else {
            throw SignError.noApp
        }
        var names: [String] = []
        for file in files where file.pathExtension.lowercased() == "dylib" {
            let scoped = file.startAccessingSecurityScopedResource()
            let dest = frameworks.appendingPathComponent(file.lastPathComponent)
            try? fm.removeItem(at: dest)
            try fm.copyItem(at: file, to: dest)
            if scoped { file.stopAccessingSecurityScopedResource() }
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
            _ = Zsign.changeDylibPath(
                appExecutable: dest.path,
                for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
                with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate")
            let ok = Zsign.injectDyLib(
                appExecutable: mainExe.path,
                with: "@executable_path/Frameworks/\(file.lastPathComponent)")
            if !ok {
                throw SignError.signFailed("注入 \(file.lastPathComponent) 失败（主程序没有足够空间加加载命令）")
            }
            names.append(file.lastPathComponent)
            LogStore.append("已注入 \(file.lastPathComponent)")
        }
        if extensions {
            for sub in ["PlugIns", "Extensions"] {
                let dir = appPath.appendingPathComponent(sub, isDirectory: true)
                let contents = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
                for item in contents where item.hasSuffix(".appex") {
                    let appex = dir.appendingPathComponent(item)
                    guard let exe = Bundle(url: appex)?.executableURL else { continue }
                    for name in names {
                        _ = Zsign.injectDyLib(
                            appExecutable: exe.path,
                            with: "@executable_path/../../Frameworks/\(name)")
                    }
                }
            }
        }
    }

    private static func writeEntitlements(profile: ProfileInfo, bundleId: String,
                                          in work: URL) throws -> String {
        var entitlements = profile.entitlements
        func resolve(_ value: Any) -> Any {
            if let string = value as? String {
                return string.replacingOccurrences(of: "*", with: bundleId)
            }
            if let array = value as? [Any] {
                return array.map(resolve)
            }
            return value
        }
        for key in ["application-identifier", "keychain-access-groups",
                    "com.apple.developer.team-identifier"] {
            if let value = entitlements[key] {
                entitlements[key] = resolve(value)
            }
        }
        entitlements["application-identifier"] = "\(profile.teamID).\(bundleId)"
        let data = try PropertyListSerialization.data(
            fromPropertyList: entitlements, format: .xml, options: 0)
        let url = work.appendingPathComponent("entitlements.plist")
        try data.write(to: url, options: .atomic)
        return url.path
    }

    /// Remove stale code signatures and make Mach-O files writable and
    /// executable, mirroring Feather's preset cleanup. Some IPAs ship
    /// framework binaries without the execute bit, which makes Zsign
    /// fail to parse them.
    private static func prepareBundle(_ appPath: URL) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(atPath: appPath.path) else { return }
        var signatureDirs: [String] = []
        while let relative = enumerator.nextObject() as? String {
            let full = appPath.appendingPathComponent(relative)
            if relative.hasSuffix("_CodeSignature") {
                signatureDirs.append(full.path)
                continue
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full.path, isDirectory: &isDir),
                  !isDir.boolValue else { continue }
            let ext = full.pathExtension.lowercased()
            if ext.isEmpty || ext == "dylib" {
                try? fm.setAttributes([.posixPermissions: 0o755],
                                      ofItemAtPath: full.path)
            }
        }
        for dir in signatureDirs {
            try? fm.removeItem(atPath: dir)
        }
    }
}
