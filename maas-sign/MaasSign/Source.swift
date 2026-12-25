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
        for b in buttons where b.first == "下载 IPA" {
            return URL(string: b[1])
        }
        return nil
    }
    var repoURL: URL? {
        for b in buttons where b.first == "作者仓库" {
            return URL(string: b[1])
        }
        return nil
    }
    var iconURL: URL? { URL(string: icon) }
}

@MainActor
final class SourceStore: ObservableObject {
    @Published var apps: [SourceApp] = []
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
        } catch {
            self.error = "源加载失败：\(error.localizedDescription)"
        }
    }
}
