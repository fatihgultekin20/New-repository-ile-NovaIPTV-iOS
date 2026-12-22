import Foundation

/// Gerçek IMDb puanlarını OMDb API (omdbapi.com) ile getirir ve cihazda saklar.
@MainActor
final class RatingService: ObservableObject {
    static let shared = RatingService()

    @Published private(set) var ratings: [String: Double] = [:]
    private var missing = Set<String>()
    private var cache: [String: Double]
    private let cacheKey = "imdb_cache"
    private(set) var lastError: String?

    init() {
        cache = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: Double] ?? [:]
        for (k, v) in cache { if v >= 0 { ratings[k] = v } else { missing.insert(k) } }
    }

    var hasKey: Bool { !Settings.omdbKey.isEmpty }

    private func store(_ k: String, _ v: Double?) {
        if let v { ratings[k] = v } else { missing.insert(k) }
        cache[k] = v ?? -1
        UserDefaults.standard.set(cache, forKey: cacheKey)
    }

    @discardableResult
    func fetch(_ c: Content, force: Bool = false) async -> Double? {
        guard c.type != .live else { return nil }
        let k = c.key
        if !force {
            if let r = ratings[k] { return r }
            if missing.contains(k) { return nil }
        }
        let key = Settings.omdbKey
        guard !key.isEmpty else { return nil }
        let (title, y) = TitleCleaner.clean(c.name)
        let year = c.year ?? y
        let type = c.type == .series ? "series" : "movie"

        guard var o = await query(key, title, type, year) else { return nil }
        if (o["Response"] as? String) == "False", year != nil {
            guard let o2 = await query(key, title, type, nil) else { return nil }
            o = o2
        }
        let r = (o["imdbRating"] as? String).flatMap(Double.init)
        store(k, r)
        return r
    }

    /// nil = ağ hatası / limit / geçersiz anahtar (önbelleğe yazılmaz)
    private func query(_ key: String, _ title: String, _ type: String, _ year: String?) async -> [String: Any]? {
        var c = URLComponents(string: "https://www.omdbapi.com/")!
        c.queryItems = [URLQueryItem(name: "apikey", value: key), URLQueryItem(name: "t", value: title),
                        URLQueryItem(name: "type", value: type)] + (year.map { [URLQueryItem(name: "y", value: $0)] } ?? [])
        guard let u = c.url,
              let res = try? await URLSession.shared.data(from: u),
              let o = (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any] else {
            lastError = "OMDb'ye ulaşılamadı"; return nil
        }
        if (o["Response"] as? String) == "False", let e = o["Error"] as? String,
           e.lowercased().contains("limit") || e.lowercased().contains("api key") {
            lastError = e; return nil
        }
        return o
    }

    /// Listede puanı bilinmeyenler için toplu sorgu (6 paralel)
    func enrich(_ items: [Content], limit: Int = 400, progress: @escaping (Int, Int) -> Void) async {
        let todo = Array(items.filter { $0.type != .live && ratings[$0.key] == nil && !missing.contains($0.key) }.prefix(limit))
        let total = todo.count
        guard total > 0 else { progress(0, 0); return }
        var done = 0
        var it = todo.makeIterator()
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<6 { if let c = it.next() { g.addTask { _ = await self.fetch(c) } } }
            while await g.next() != nil {
                done += 1
                progress(done, total)
                if let c = it.next() { g.addTask { _ = await self.fetch(c) } }
            }
        }
    }

    func clear() {
        cache = [:]; ratings = [:]; missing = []
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }
}
