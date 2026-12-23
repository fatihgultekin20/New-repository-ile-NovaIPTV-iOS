import Foundation

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published private(set) var account: Account? = Settings.account
    private var m3uItems: [Content]?
    private var catCache: [ContentType: [Category]] = [:]
    private var itemCache: [String: [Content]] = [:]
    /// Son açılan kategori listesi (film oynatıcıda sonraki/önceki için)
    var lastList: [Content] = []

    private var api: XtreamAPI? {
        guard let a = account, a.type == "xtream" else { return nil }
        return XtreamAPI(acc: a)
    }

    func login(_ a: Account) async throws {
        if a.type == "xtream" {
            guard try await XtreamAPI(acc: a).login() else { throw APIError.auth }
            m3uItems = nil
        } else {
            let list = try await M3UParser.load(a.m3uURL)
            guard !list.isEmpty else { throw APIError.empty }
            m3uItems = list
        }
        clearCache()
        Settings.account = a
        account = a
    }

    func logout() {
        Settings.account = nil
        account = nil
        m3uItems = nil
        clearCache()
    }

    private func clearCache() { catCache = [:]; itemCache = [:] }

    private func m3u() async throws -> [Content] {
        if let m = m3uItems { return m }
        let list = try await M3UParser.load(account?.m3uURL ?? "")
        m3uItems = list
        return list
    }

    func categories(_ t: ContentType) async throws -> [Category] {
        if let c = catCache[t] { return c }
        var list = [Category(id: allCategory, name: "Tümü")]
        if let api {
            list += try await api.categories(t)
        } else {
            var seen = Set<String>()
            list += try await m3u().filter { $0.type == t }.compactMap(\.categoryId)
                .filter { seen.insert($0).inserted }.map { Category(id: $0, name: $0) }
        }
        catCache[t] = list
        return list
    }

    func items(_ t: ContentType, _ cat: String) async throws -> [Content] {
        let k = "\(t.rawValue)|\(cat)"
        if let c = itemCache[k] { return c }
        let list: [Content]
        if let api {
            list = try await api.streams(t, category: cat == allCategory ? nil : cat)
        } else {
            list = try await m3u().filter { $0.type == t && (cat == allCategory || $0.categoryId == cat) }
        }
        itemCache[k] = list
        return list
    }

    func detail(_ c: Content) async throws -> Detail {
        if let api, c.type == .movie { return try await api.vodInfo(c.id) }
        if let api, c.type == .series { return try await api.seriesInfo(c.id) }
        return Detail(poster: c.icon)
    }

    func playURL(_ c: Content, ext: String? = nil) -> URL? {
        if let d = c.directURL { return URL(string: d) }
        guard let api else { return nil }
        switch c.type {
        case .live: return api.liveURL(c.id, Settings.liveFormat)
        case .movie: return api.movieURL(c.id, ext ?? c.ext)
        case .series: return nil
        }
    }

    func episodeURL(_ e: Episode) -> URL? { api?.episodeURL(e.id, e.ext) }

    /// "Son Eklenenler": sağlayıcının en son eklediği içerikler (yeniden eskiye)
    func recent(_ t: ContentType, hidden: Set<String>, limit: Int = 300) async throws -> [Content] {
        let all = try await items(t, allCategory)
        return await Task.detached(priority: .userInitiated) {
            Array(all.filter { !hidden.contains($0.categoryId ?? "") }.sorted { $0.added > $1.added }.prefix(limit))
        }.value
    }

    /// Bellekteki listelerden kalite kopyalarını bulur (canlıda "Tümü" listesi yüklenir)
    func variants(_ c: Content, hidden: Set<String> = []) async -> [Variant] {
        var pool: [Content]
        if c.type == .live, let all = try? await items(.live, allCategory) { pool = all }
        else { pool = itemCache.filter { $0.key.hasPrefix("\(c.type.rawValue)|") }.flatMap(\.value) }
        let p = pool
        // Eşleştirme arka planda (ekran takılmasın)
        return await Task.detached(priority: .userInitiated) {
            Variants.find(c, in: p.filter { $0.key == c.key || !hidden.contains($0.categoryId ?? "") })
        }.value
    }
}
