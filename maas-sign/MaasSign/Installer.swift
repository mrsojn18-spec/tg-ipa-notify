import Foundation
import SwiftUI
import SafariServices
import UIKit

/// Semi-local install (same route as Feather's semi-local mode):
/// local HTTP server hosts the IPA, an HTTPS endpoint (user's own
/// Cloudflare Worker) generates the manifest plist, and the local
/// /install page is opened in SFSafariViewController so the
/// itms-services redirect is handled by Safari's URL handler.
/// WKWebView silently blocks the itms-services scheme — do not use it.
final class Installer: ObservableObject {
    static let plistEndpoint = "https://maas-plist.massjun818.workers.dev/genPlist"

    let server = LocalServer()
    @Published var installURL: URL?
    @Published var installStatus = ""
    @Published var payloadStarted = false
    @Published var needsSafari = false
    var onFinish: (() -> Void)?
    /// 安装阶段日志回调（module, text），由调用方转发到 SignLog。
    var onLog: ((String, String) -> Void)?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private func emit(_ text: String) {
        onLog?("Install", text)
        // 必须同步写进日志：用 Task 异步会插到「全部完成」之后，顺序全乱。
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                SignLog.shared.log("Install", text)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    SignLog.shared.log("Install", text)
                }
            }
        }
    }

    func prepare(_ signed: SignedApp) throws {
        // onFinish 由调用方在 prepare 前绑定；这里不清除，只保证只触发一次。
        payloadStarted = false
        installStatus = "已签名，正在唤起系统安装…"
        emit("IPA \(signed.ipaURL.lastPathComponent)")
        server.ipaURL = signed.ipaURL
        server.onPayloadStart = { [weak self] in
            DispatchQueue.main.async {
                guard let self, !self.payloadStarted else { return }
                self.payloadStarted = true
                self.installStatus = "系统正在下载安装包，别切走 MaasSign…"
                self.emit("系统正在下载安装包")
            }
        }
        server.onPayloadFinish = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.installStatus = "安装包已交给系统，正在安装。装完回桌面看图标。"
                self.emit("安装包已交给系统，正在安装")
                let finish = self.onFinish
                self.onFinish = nil
                finish?()
            }
        }
        try server.start()
        emit("安装通道已启动：本地 HTTP 服务")
        beginKeepAlive()
        let fetch = "\(server.baseURL)/app.ipa"
        var comps = URLComponents(string: Self.plistEndpoint)!
        comps.queryItems = [
            URLQueryItem(name: "bundleid", value: signed.bundleId),
            URLQueryItem(name: "name", value: signed.name),
            URLQueryItem(name: "version", value: signed.version),
            URLQueryItem(name: "fetchurl", value: fetch),
        ]
        let manifest = comps.url!.absoluteString
        emit("安装 manifest 元数据：bundleID=\(signed.bundleId)，version=\(signed.version)，title=\(signed.name)")
        let encoded = manifest.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? manifest
        let itms = "itms-services://?action=download-manifest&url=\(encoded)"
        server.installPageHTML = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>安装</title></head><body style="font-family:-apple-system;text-align:center;padding-top:80px">
        <p>正在唤起安装…</p>
        <p><a href="\(itms)" style="font-size:20px">点这里安装</a></p>
        <script>window.location.href = "\(itms)";</script>
        </body></html>
        """
        installURL = URL(string: "\(server.baseURL)/install")
        // Trigger the system install prompt directly in-app, like
        // other signing tools. Safari sheet is only a fallback.
        needsSafari = false
        if let itmsURL = URL(string: itms) {
            emit("使用安装节点：itms-services，等待系统安装弹窗…")
            UIApplication.shared.open(itmsURL, options: [:]) { [weak self] ok in
                DispatchQueue.main.async {
                    if !ok {
                        self?.emit("直接唤起失败，改用 Safari 打开安装页")
                        self?.needsSafari = true
                    }
                }
            }
        } else {
            emit("清单地址无效，改用 Safari 打开安装页")
            needsSafari = true
        }
    }

    /// Keep the local server alive while installd downloads the IPA.
    private func beginKeepAlive() {
        endKeepAlive()
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "MaasSignInstall") { [weak self] in
            self?.endKeepAlive()
        }
        emit("安装保活已启动")
    }

    private func endKeepAlive() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func stop() {
        server.stop()
        endKeepAlive()
    }
}

/// Safari view for the local install page. SFSafariViewController
/// follows itms-services redirects; WKWebView does not.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.dismissButtonStyle = .close
        return vc
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
