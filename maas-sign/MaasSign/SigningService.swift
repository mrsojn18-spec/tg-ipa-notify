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

struct SignedApp {
    let ipaURL: URL
    let bundleId: String
    let name: String
    let version: String
}

enum SignError: LocalizedError {
    case noApp
    case signFailed
    var errorDescription: String? {
        switch self {
        case .noApp: return "IPA 里找不到 .app"
        case .signFailed: return "签名失败，检查证书/描述文件是否匹配"
        }
    }
}

final class SigningService {
    func downloadSignPack(app: SourceApp, cert: CertStore,
                          progress: @escaping (SignStage) -> Void) async throws -> SignedApp {
        guard let url = app.downloadURL else { throw SignError.noApp }
        progress(.downloading)
        let (tmp, _) = try await URLSession.shared.download(from: url)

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
        let bundleId = info["CFBundleIdentifier"] as? String ?? "com.maas.signed"
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String) ?? app.name
        let version = (info["CFBundleShortVersionString"] as? String) ?? app.version

        progress(.signing)
        let password = cert.password() ?? ""
        let ok: Bool = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var result = false
                let sem = DispatchSemaphore(value: 0)
                _ = Zsign.sign(appPath: appPath.path,
                               provisionPath: cert.profileURL.path,
                               p12Path: cert.p12URL.path,
                               p12Password: password,
                               entitlementsPath: "",
                               customIdentifier: "",
                               customName: "",
                               customVersion: "",
                               adhoc: false,
                               removeProvision: false) { success in
                    result = success
                    sem.signal()
                }
                sem.wait()
                cont.resume(returning: result)
            }
        }
        guard ok else { throw SignError.signFailed }

        progress(.packing)
        let signedIPA = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(app.name)-signed.ipa")
        try? FileManager.default.removeItem(at: signedIPA)
        try FileManager.default.zipItem(at: payload, to: signedIPA,
                                        shouldKeepParent: true)
        progress(.ready)
        return SignedApp(ipaURL: signedIPA, bundleId: bundleId,
                         name: name, version: version)
    }
}
