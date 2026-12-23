import Foundation

let favCategory = "__fav__"
let recentCategory = "__recent__"

/// Favorilere kaydedilen içerik (liste yüklenmeden de gösterilebilsin diye bilgileriyle)
struct FavItem: Codable {
    let id: String, name: String, icon: String?, cat: String?, rating: Double?
    let added: Double, year: String?, ext: String?, type: String, url: String?

    init(_ c: Content) {
        id = c.id; name = c.name; icon = c.icon; cat = c.categoryId; rating = c.providerRating
        added = c.added; year = c.year; ext = c.ext; type = c.type.rawValue; url = c.directURL
    }
    var content: Content? {
        guard let t = ContentType(rawValue: type) else { return nil }
        return Content(id: id, name: name, icon: icon, categoryId: cat, providerRating: rating,
                       added: added, year: year, ext: ext, type: t, directURL: url)
    }
}

/// Kalınan yer / izlendi bilgisi
struct WatchEntry: Codable {
    var pos: Double
    var dur: Double
    var watched: Bool
    var progress: Double? { dur > 0 ? min(1, max(0, pos / dur)) : nil }
}

/// Favoriler ve izleme geçmişi (cihazda saklanır)
@MainActor
final class UserStore: ObservableObject {
    static let shared = UserStore()
    @Published private(set) var favs: [String: FavItem] = [:]
    @Published private(set) var watch: [String: WatchEntry] = [:]
    /// İzlenmeye başlanan diziler
    @Published private(set) var series: [String: Double] = [:]
    private let d = UserDefaults.standard
    private var saveTask: Task<Void, Never>?

    init() {
        if let data = d.data(forKey: "favs"), let v = try? JSONDecoder().decode([String: FavItem].self, from: data) { favs = v }
        if let data = d.data(forKey: "watch"), let v = try? JSONDecoder().decode([String: WatchEntry].self, from: data) { watch = v }
        series = d.dictionary(forKey: "watchSeries") as? [String: Double] ?? [:]
    }

    // MARK: favoriler
    func isFav(_ c: Content) -> Bool { favs[c.key] != nil }
    @discardableResult
    func toggleFav(_ c: Content) -> Bool {
        let add = favs[c.key] == nil
        if add { favs[c.key] = FavItem(c) } else { favs.removeValue(forKey: c.key) }
        if let data = try? JSONEncoder().encode(favs) { d.set(data, forKey: "favs") }
        return add
    }
    func favList(_ t: ContentType) -> [Content] {
        favs.values.filter { $0.type == t.rawValue }.compactMap(\.content).sorted { $0.sortKey < $1.sortKey }
    }

    // MARK: izleme
    func entry(_ key: String) -> WatchEntry? { watch[key] }
    func save(_ key: String, pos: Double, dur: Double) {
        let watched = (dur > 0 && pos >= dur * 0.92) || (watch[key]?.watched ?? false)
        watch[key] = WatchEntry(pos: pos, dur: dur, watched: watched)
        persist()
    }
    func markWatched(_ key: String, dur: Double) {
        watch[key] = WatchEntry(pos: dur, dur: dur, watched: true)
        persist()
    }
    func touchSeries(_ key: String) {
        series[key] = Date().timeIntervalSince1970
        d.set(series, forKey: "watchSeries")
    }
    private func persist() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            self.flush()
        }
    }
    func flush() {
        if let data = try? JSONEncoder().encode(watch) { d.set(data, forKey: "watch") }
        d.set(series, forKey: "watchSeries")
    }
    static func episodeKey(_ id: String) -> String { "EP_\(id)" }
}
