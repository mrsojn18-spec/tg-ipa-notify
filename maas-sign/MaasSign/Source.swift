import Foundation

struct SourceApp: Identifiable, Decodable {
    var id: String { name + version }
    let name: String
    let subtitle: String
    let icon: String
    let version: String
    let date: String
    let size: String
    let min_os: String
    let source: String
    let buttons: [[String]]

    var downloadURL: URL? {
        for b in buttons where b.count > 1 && b.first == "下载 IPA" {
            return URL(string: b[1])
        }
        return nil
    }
    var repoURL: URL? {
        for b in buttons where b.count > 1 && b.first == "作者仓库" {
            return URL(string: b[1])
        }
        return nil
    }
    var iconURL: URL? { URL(string: icon) }
    var telegramURL: URL? {
        for b in buttons where b.count > 1 && b.first == "Telegram" {
            return URL(string: b[1])
        }
        return nil
    }
    var officialURL: URL? {
        for b in buttons where b.count > 2 && b[2] == "official" {
            return URL(string: b[1])
        }
        return nil
    }
}

final class SourceStore: ObservableObject {
    static let shared = SourceStore()

    @Published var apps: [SourceApp] = []
    @Published var tgApps: [SourceApp] = []
    @Published var loading = false
    @Published var error: String?

    static let sourceURL = URL(string: "https://ipa-latest.pages.dev/github-apps.json")!

    func load() async {
        loading = true
        defer { loading = false }
        do {
            var req = URLRequest(url: Self.sourceURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, _) = try await URLSession.shared.data(for: req)
            apps = try JSONDecoder().decode([SourceApp].self, from: data)
            error = nil
            let tgURL = URL(string: "https://ipa-latest.pages.dev/telegram-apps.json")!
            var tgReq = URLRequest(url: tgURL)
            tgReq.cachePolicy = .reloadIgnoringLocalCacheData
            if let (tgData, _) = try? await URLSession.shared.data(for: tgReq),
               let decoded = try? JSONDecoder().decode([SourceApp].self, from: tgData) {
                tgApps = decoded
            }
        } catch {
            self.error = "源加载失败：\(error.localizedDescription)"
        }
    }
}
