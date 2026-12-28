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
    /// 「默认」表示跟随原包扩展名，统一按 ipa 处理。
    var resolvedFormat: String {
        let f = outputFormat.lowercased()
        return (f.isEmpty || f == "default") ? "ipa" : f
    }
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

    func signLocalPack(file: URL, cert: CertStore,
                       options: SignOptions = SignOptions(),
                       progress: @escaping (SignStage) -> Void) async throws -> SignedApp {
        try await signLocalPack(file: file, cert: cert, options: options,
                                persist: true, progress: progress)
    }

    func signLocalPack(file: URL, cert: CertStore,
                       options: SignOptions = SignOptions(),
                       persist: Bool,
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
                                 cert: cert, options: options, persist: persist,
                                 progress: progress)
    }

    func signProject(meta: ProjectMeta, cert: CertStore,
                     progress: @escaping (SignStage) -> Void) async throws -> SignedApp {
        if !meta.certSlotId.isEmpty, !cert.selectSlot(meta.certSlotId) {
            throw CertError.invalidProfile("项目选的证书已被删除，请在项目里重新选证书")
        }
        _ = try cert.validate()
        TaskDiagnostics.shared.record(
            taskID: meta.id,
            taskName: meta.name,
            stage: "开始签名",
            message: "证书：\(meta.certSlotId.isEmpty ? "当前证书" : meta.certSlotId)"
        )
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
        if meta.useGlobalPlugins {
            options.injectionFiles = PluginManager.shared.enabledURLs
            TaskDiagnostics.shared.record(
                taskID: meta.id,
                taskName: meta.name,
                stage: "全局插件",
                message: options.injectionFiles.map(\.lastPathComponent).joined(separator: ", ")
            )
        } else {
            options.injectionFiles = meta.plugins.map {
                ProjectStore.pluginsDir(meta.id).appendingPathComponent($0)
            }
            TaskDiagnostics.shared.record(
                taskID: meta.id,
                taskName: meta.name,
                stage: "项目插件",
                message: options.injectionFiles.map(\.lastPathComponent).joined(separator: ", ")
            )
        }
        let architectureIssues = options.injectionFiles.compactMap { url in
            let arch = MachOInspector.architecture(at: url)
            return arch.isEmpty || arch.localizedCaseInsensitiveContains("arm64") || arch.localizedCaseInsensitiveContains("universal")
                ? nil
                : "\(url.lastPathComponent)(\(arch))"
        }
        if !architectureIssues.isEmpty {
            TaskDiagnostics.shared.record(
                taskID: meta.id,
                taskName: meta.name,
                stage: "架构检查",
                message: "可能不匹配：\(architectureIssues.joined(separator: ", "))",
                level: "warning"
            )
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
                         persist: Bool = true,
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

        TaskDiagnostics.shared.record(
            taskID: fallbackName,
            taskName: fallbackName,
            stage: "解包完成",
            message: appName
        )
        let infoURL = appPath.appendingPathComponent("Info.plist")
        let info = NSDictionary(contentsOf: infoURL) as? [String: Any] ?? [:]
        var bundleId = info["CFBundleIdentifier"] as? String ?? "com.maas.signed"
        let originalBundleId = bundleId
        if !options.customBundleId.isEmpty { bundleId = options.customBundleId }
        let name = options.customName.isEmpty
            ? ((info["CFBundleDisplayName"] as? String)
               ?? (info["CFBundleName"] as? String) ?? fallbackName)
            : options.customName
        let originalShortVersion = (info["CFBundleShortVersionString"] as? String) ?? ""
        let version = options.customVersion.isEmpty
            ? (originalShortVersion.isEmpty ? fallbackVersion : originalShortVersion)
            : options.customVersion
        // zsign 只要拿到版本号就会把 CFBundleVersion 一起改成短版本号（build 号丢失）。
        // 版本号和原包一致时就不传，让 build 号原样保留。
        let zsignVersion = options.customVersion == originalShortVersion
            ? "" : options.customVersion

        // Keep the original bundle ID so apps coexist. The profile's
        // application-identifier stays in entitlements (see
        // writeEntitlements); rewriting it to the bundle ID made iOS
        // reject installs with an integrity error.
        let customIdentifier = bundleId != originalBundleId ? bundleId : ""

        // Entitlements from the profile with wildcards resolved to the
        // final bundle ID (same approach as Feather's merge step).
        let entitlementsPath = try Self.writeEntitlements(
            profile: profile, bundleId: bundleId, in: work)

        if options.removeExtensions {
            var removedExtensions: [String] = []
            for sub in ["PlugIns", "Extensions", "Watch"] {
                let directory = appPath.appendingPathComponent(sub, isDirectory: true)
                if FileManager.default.fileExists(atPath: directory.path) {
                    removedExtensions.append(sub)
                    try? FileManager.default.removeItem(at: directory)
                }
            }
            if !removedExtensions.isEmpty {
                TaskDiagnostics.shared.record(
                    taskID: fallbackName,
                    taskName: fallbackName,
                    stage: "移除扩展",
                    message: removedExtensions.joined(separator: ", ")
                )
            }
        }
        Self.prepareBundle(appPath)
        if !options.injectionFiles.isEmpty {
            TaskDiagnostics.shared.record(
                taskID: fallbackName,
                taskName: fallbackName,
                stage: "注入插件",
                message: "\(options.injectionFiles.count) 个，扩展注入：\(options.injectIntoExtensions ? "开启" : "关闭")"
            )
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
                               customVersion: zsignVersion,
                               adhoc: false,
                               // 必须保留 embedded.mobileprovision：
                               // 删掉后「签名信息」读不到证书，真机安装也会缺描述文件。
                               removeProvision: false) { _ in }
                let captured = capture.stop()
                cont.resume(returning: (result, captured))
            }
        }
        guard ok else {
            TaskDiagnostics.shared.record(
                taskID: fallbackName,
                taskName: fallbackName,
                stage: "签名失败",
                message: log,
                level: "error"
            )
            throw SignError.signFailed(log)
        }
        TaskDiagnostics.shared.record(
            taskID: fallbackName,
            taskName: fallbackName,
            stage: "签名完成",
            message: "Bundle ID：\(bundleId)"
        )

        progress(.packing)
        TaskDiagnostics.shared.record(
            taskID: fallbackName,
            taskName: name,
            stage: "开始打包",
            message: "\(options.resolvedFormat.uppercased())，压缩：\(options.fastCompression ? "快速" : "标准")"
        )
        let outName = options.outputName.isEmpty ? "\(name)-signed" : options.outputName
        let signedIPA = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(outName).\(options.resolvedFormat)")
        try? FileManager.default.removeItem(at: signedIPA)
        try FileManager.default.zipItem(
            at: payload, to: signedIPA, shouldKeepParent: true,
            compressionMethod: options.fastCompression ? .none : .deflate)
        progress(.ready)
        let signed = SignedApp(ipaURL: signedIPA, bundleId: bundleId,
                               name: name, version: version)
        let stored: URL
        if persist {
            stored = try SignedLibrary.shared.add(
                signed: signed, iconURL: icon,
                certName: cert.certName
                    ?? cert.slots.first(where: { $0.id == cert.activeId })?.name,
                profileName: profile.name,
                teamID: profile.teamID)
            guard let record = SignedLibrary.shared.records.first(where: {
                $0.fileName == stored.lastPathComponent
            }) else {
                throw SignError.signFailed("签名记录保存失败")
            }
            try SignedLibrary.shared.verify(record)
        } else {
            stored = signedIPA
        }
        LogStore.append("签名成功 \(name) \(version) (\(bundleId))")
        TaskDiagnostics.shared.record(
            taskID: fallbackName,
            taskName: name,
            stage: "打包完成",
            message: stored.lastPathComponent
        )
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


/// 可取消的 IPA 下载：回传（已收字节、总字节、瞬时速度 字节/秒），中途可取消。
final class IPAFileDownloader {
    private var session: URLSession?

    func download(from url: URL, to dest: URL,
                  progress: @escaping @MainActor (Int64, Int64, Double) -> Void)
    async throws -> URL {
        try? FileManager.default.removeItem(at: dest)
        let delegate = DownloadDelegate(dest: dest, onProgress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        self.session = session
        defer {
            session.invalidateAndCancel()
            self.session = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    /// 取消下载：中断会话，`download` 会抛取消错误。
    func cancel() {
        session?.invalidateAndCancel()
    }

    static func isCancelled(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}

/// 下载进度代理：统计已收字节与瞬时速度，完成后把临时文件挪到目标路径。
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let dest: URL
    private let onProgress: @MainActor (Int64, Int64, Double) -> Void
    private var lastBytes: Int64 = 0
    private var lastTime = Date()
    private var finished = false
    var continuation: CheckedContinuation<URL, Error>?

    init(dest: URL, onProgress: @escaping @MainActor (Int64, Int64, Double) -> Void) {
        self.dest = dest
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let now = Date()
        let dt = now.timeIntervalSince(lastTime)
        var speed = 0.0
        // 每 0.3 秒算一次速度，避免刷新过密。
        if dt >= 0.3 {
            speed = Double(totalBytesWritten - lastBytes) / dt
            lastBytes = totalBytesWritten
            lastTime = now
        }
        let total = totalBytesExpectedToWrite
        let cb = onProgress
        Task { @MainActor in cb(totalBytesWritten, total, speed) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard !finished else { return }
        finished = true
        // 404/错误页的 HTML 不能当 IPA 存下来显示下载完成。
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            continuation?.resume(throwing: SignError.signFailed(
                "下载失败：服务器返回 HTTP \(http.statusCode)，链接可能已失效"))
            continuation = nil
            return
        }
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            continuation?.resume(returning: dest)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard !finished else { return }
        finished = true
        continuation?.resume(throwing: error ?? SignError.noApp)
        continuation = nil
    }
}
