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
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    func prepare(_ signed: SignedApp) throws {
        payloadStarted = false
        installStatus = "已签名，正在唤起系统安装…"
        server.ipaURL = signed.ipaURL
        server.onPayloadStart = { [weak self] in
            DispatchQueue.main.async {
                guard let self, !self.payloadStarted else { return }
                self.payloadStarted = true
                self.installStatus = "系统正在下载安装包，别切走 MaasSign…"
            }
        }
        server.onPayloadFinish = { [weak self] in
            DispatchQueue.main.async {
                self?.installStatus = "安装包已交给系统，正在安装。装完回桌面看图标。"
                self?.onFinish?()
            }
        }
        try server.start()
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
            UIApplication.shared.open(itmsURL, options: [:]) { [weak self] ok in
                DispatchQueue.main.async {
                    if !ok { self?.needsSafari = true }
                }
            }
        } else {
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
