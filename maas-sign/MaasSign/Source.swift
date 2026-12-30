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


// MARK: - AltStore / Quantum Source v2 适配模型
private struct AltStoreSource: Decodable {
    let iconURL: String?
    let website: String?
    let apps: [Failable<AltStoreApp>]
}

private struct AltStoreApp: Decodable {
    let name: String
    let subtitle: String?
    let developerName: String?
    let iconURL: String?
    let bundleIdentifier: String?
    let appID: String?
    let versions: [AltStoreVersion]?
}

private struct AltStoreVersion: Decodable {
    let absoluteVersion: String?
    let version: String?
    let buildVersion: String?
    let date: String?
    let size: Int64?
    let downloadURL: String?
    let minOSVersion: String?
}

/// 单个条目解码失败时跳过，不拖垮整个源。
private struct Failable<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

// MARK: - 外部源转换为 MaasSign 内部模型
private enum SourceJSONAdapter {
    static func decode(_ data: Data) throws -> [SourceApp] {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw SourceError.invalidJSON
        }
        // 兼容 MaasSign 原有根数组格式
        if root is [Any] {
            let apps = try JSONDecoder().decode([SourceApp].self, from: data)
            guard !apps.isEmpty else { throw SourceError.noUsableApps }
            return apps
        }
        // 兼容 AltStore / Quantum Source v2 根对象格式
        if let object = root as? [String: Any] {
            guard object["apps"] is [Any] else {
                throw SourceError.missingApps
            }
            let source = try JSONDecoder().decode(
                AltStoreSource.self,
                from: data
            )
            let apps = source.apps.compactMap { item in
                item.value.flatMap { convert($0, source: source) }
            }
            guard !apps.isEmpty else { throw SourceError.noUsableApps }
            return apps
        }
        throw SourceError.unsupportedFormat
    }

    private static func convert(
        _ app: AltStoreApp,
        source: AltStoreSource
    ) -> SourceApp? {
        // 版本数组按新到旧排列（已核 Quantum 源数据），
        // 优先使用有 IPA 下载地址的最新版本。
        guard let versionInfo =
            app.versions?.first(where: {
                guard let url = $0.downloadURL,
                      let parsed = URL(string: url),
                      let scheme = parsed.scheme?.lowercased()
                else { return false }
                return scheme == "http" || scheme == "https"
            })
            ?? app.versions?.first
        else {
            return nil
        }
        let version =
            versionInfo.absoluteVersion
            ?? versionInfo.version
            ?? versionInfo.buildVersion
            ?? "未知"
        let size: String
        if let bytes = versionInfo.size, bytes > 0 {
            size = ByteCountFormatter.string(
                fromByteCount: bytes,
                countStyle: .file
            )
        } else {
            size = "未知"
        }
        let icon = app.iconURL ?? source.iconURL ?? ""
        var buttons: [[String]] = []
        if let downloadURL = versionInfo.downloadURL,
           let parsed = URL(string: downloadURL),
           let scheme = parsed.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            buttons.append(["下载 IPA", downloadURL])
        }
        return SourceApp(
            name: app.name,
            subtitle: app.subtitle
                ?? app.developerName
                ?? app.bundleIdentifier
                ?? app.appID
                ?? "",
            icon: icon,
            version: version,
            date: versionInfo.date ?? "",
            size: size,
            min_os: versionInfo.minOSVersion ?? "未知",
            source: source.website ?? "",
            buttons: buttons
        )
    }
}


/// 应用源模型。选中项存 id 不存下标，增删后身份稳定。
struct AppSource: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case standard   // 普通源：详情页可下载签名
        case telegram   // Telegram 源：详情页跳 Telegram 下载后分享导入
    }

    let id: UUID
    var name: String
    var url: String
    var kind: Kind
    var isBuiltIn: Bool

    static let builtInOpenSource = AppSource(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
        name: "开源源",
        url: "https://ipa-latest.pages.dev/github-apps.json",
        kind: .standard,
        isBuiltIn: true
    )
    static let builtInTelegram = AppSource(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
        name: "Telegram",
        url: "https://ipa-latest.pages.dev/telegram-apps.json",
        kind: .telegram,
        isBuiltIn: true
    )
    static let builtIns = [builtInOpenSource, builtInTelegram]
}

enum SourceError: LocalizedError {
    case invalidURL
    case duplicate
    case emptyName
    case httpStatus(Int)
    case invalidJSON
    case unsupportedFormat
    case missingApps
    case noUsableApps
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "地址无效，请输入 http/https 开头的 JSON 地址"
        case .duplicate: return "该应用源已存在，不能重复添加"
        case .emptyName: return "请填写源名称"
        case .httpStatus(let code): return "服务器返回错误（\(code)）"
        case .invalidJSON: return "该地址返回的内容不是有效的应用源 JSON"
        case .unsupportedFormat: return "不支持的源格式"
        case .missingApps: return "该源缺少应用列表（apps）"
        case .noUsableApps: return "该源没有可用应用"
        case .network(let message): return "网络请求失败：\(message)"
        }
    }
}

final class SourceStore: ObservableObject {
    static let shared = SourceStore()

    /// 内置源在前、自定义源在后；自定义源独立键持久化，App 更新不丢失。
    @Published private(set) var sources: [AppSource] = AppSource.builtIns
    @Published private(set) var selectedSourceID: UUID
    /// 按源 id 缓存数据/加载状态/错误，非当前源不重复请求。
    @Published private(set) var cache: [UUID: [SourceApp]] = [:]
    @Published private(set) var loadingIDs: Set<UUID> = []
    @Published private(set) var errors: [UUID: String] = [:]

    private static let customSourcesKey = "custom-app-sources-v1"
    private static let selectedSourceKey = "selected-app-source-id-v1"

    init() {
        let defaults = UserDefaults.standard
        var custom: [AppSource] = []
        if let data = defaults.data(forKey: Self.customSourcesKey),
           let decoded = try? JSONDecoder().decode([AppSource].self, from: data) {
            // 过滤与内置源 id/地址重复的记录，防止重复添加与脏数据。
            let builtInIDs = Set(AppSource.builtIns.map(\.id))
            let builtInURLs = Set(AppSource.builtIns.map { Self.normalized($0.url) })
            custom = decoded.filter {
                !$0.isBuiltIn
                    && !builtInIDs.contains($0.id)
                    && !builtInURLs.contains(Self.normalized($0.url))
            }
        }
        let allSources = AppSource.builtIns + custom
        sources = allSources

        if let saved = defaults.string(forKey: Self.selectedSourceKey),
           let id = UUID(uuidString: saved),
           allSources.contains(where: { $0.id == id }) {
            selectedSourceID = id
        } else {
            selectedSourceID = AppSource.builtInOpenSource.id
        }
    }

    // MARK: - 兼容旧调用（批量页选源仍读内置两源）

    var apps: [SourceApp] { cache[AppSource.builtInOpenSource.id] ?? [] }
    var tgApps: [SourceApp] { cache[AppSource.builtInTelegram.id] ?? [] }
    var loading: Bool { loadingIDs.contains(selectedSourceID) }
    var error: String? { errors[selectedSourceID] }

    // MARK: - 选中

    var selectedSource: AppSource {
        sources.first(where: { $0.id == selectedSourceID }) ?? sources[0]
    }

    var selectedIndex: Int {
        sources.firstIndex(where: { $0.id == selectedSourceID }) ?? 0
    }

    func select(index: Int) {
        guard sources.indices.contains(index) else { return }
        select(id: sources[index].id)
    }

    func select(id: UUID) {
        guard sources.contains(where: { $0.id == id }) else { return }
        selectedSourceID = id
        UserDefaults.standard.set(id.uuidString, forKey: Self.selectedSourceKey)
    }

    func apps(for source: AppSource) -> [SourceApp] {
        cache[source.id] ?? []
    }

    func isLoading(_ source: AppSource) -> Bool {
        loadingIDs.contains(source.id)
    }

    func error(for source: AppSource) -> String? {
        errors[source.id]
    }

    func hasLoaded(_ source: AppSource) -> Bool {
        cache[source.id] != nil
    }

    // MARK: - 加载（缓存优先，force 才重新请求）

    @MainActor
    func loadSelected(force: Bool = false) async {
        await load(selectedSource, force: force)
    }

    @MainActor
    func load(_ source: AppSource, force: Bool = false) async {
        if !force, cache[source.id] != nil { return }
        if loadingIDs.contains(source.id) { return }
        loadingIDs.insert(source.id)
        defer { loadingIDs.remove(source.id) }
        do {
            let decoded = try await Self.fetchApps(urlString: source.url)
            cache[source.id] = decoded
            errors[source.id] = nil
        } catch {
            // 失败保留旧缓存，只记录错误供页面提示。
            errors[source.id] = "源加载失败：\(error.localizedDescription)"
        }
    }

    /// 旧入口兼容（批量页选源）：按缓存加载内置两源，已缓存不重复请求。
    @MainActor
    func load() async {
        await load(AppSource.builtInOpenSource)
        await load(AppSource.builtInTelegram)
    }

    // MARK: - 增删

    /// 验证地址可达且 JSON 可解析为 [SourceApp] 后才保存并选中。
    @MainActor
    func addSource(name: String, urlString: String) async throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw SourceError.emptyName }
        guard Self.validURL(trimmedURL) != nil else { throw SourceError.invalidURL }
        guard !sources.contains(where: {
            Self.normalized($0.url) == Self.normalized(trimmedURL)
        }) else { throw SourceError.duplicate }

        let decoded = try await Self.fetchApps(urlString: trimmedURL)

        let source = AppSource(
            id: UUID(),
            name: trimmedName,
            url: trimmedURL,
            kind: .standard,
            isBuiltIn: false
        )
        sources.append(source)
        cache[source.id] = decoded
        persistCustomSources()
        select(id: source.id)
    }

    /// 内置源不可删；删当前源自动切到相邻有效源。
    func deleteSource(id: UUID) {
        guard let index = sources.firstIndex(where: { $0.id == id }),
              !sources[index].isBuiltIn
        else { return }

        let wasSelected = selectedSourceID == id
        sources.remove(at: index)
        cache[id] = nil
        errors[id] = nil
        persistCustomSources()

        if wasSelected {
            let neighbor = sources[min(index, sources.count - 1)]
            select(id: neighbor.id)
        }
    }

    /// 自定义源改名：保留 UUID/URL/kind/缓存/选中状态，不重新请求。
    @MainActor
    func renameSource(id: UUID, newName: String) throws {
        let trimmed = newName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else { throw SourceError.emptyName }
        guard let index = sources.firstIndex(where: { $0.id == id }),
              !sources[index].isBuiltIn
        else { return }
        sources[index].name = trimmed
        persistCustomSources()
    }

    private func persistCustomSources() {
        let custom = sources.filter { !$0.isBuiltIn }
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: Self.customSourcesKey)
        }
    }

    // MARK: - 验证与请求

    private static func normalized(_ urlString: String) -> String {
        urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func validURL(_ urlString: String) -> URL? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else { return nil }
        return url
    }

    private static func fetchApps(urlString: String) async throws -> [SourceApp] {
        guard let url = validURL(urlString) else { throw SourceError.invalidURL }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw SourceError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw SourceError.httpStatus(http.statusCode)
        }
        do {
            return try SourceJSONAdapter.decode(data)
        } catch let error as SourceError {
            throw error
        } catch {
            throw SourceError.invalidJSON
        }
    }
}
