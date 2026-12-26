import Foundation
import SwiftUI
import WebKit

/// Semi-local install: local HTTP server hosts the IPA, an HTTPS endpoint
/// (user's own Cloudflare Worker) generates the manifest plist.
final class Installer: ObservableObject {
    // User's own Cloudflare Worker; filled in after deployment.
    static let plistEndpoint = "https://maas-plist.massjun818.workers.dev/genPlist"

    let server = LocalServer()
    @Published var installURL: URL?

    func prepare(_ signed: SignedApp) throws {
        server.ipaURL = signed.ipaURL
        try server.start()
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
    }

    func stop() { server.stop() }
}

struct InstallWebView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
