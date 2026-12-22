import Foundation

enum APIError: LocalizedError {
    case badURL, http(Int), auth, empty
    var errorDescription: String? {
        switch self {
        case .badURL: return "Sunucu adresi geçersiz"
        case .http(let c): return "Sunucu hatası: HTTP \(c)"
        case .auth: return "Kullanıcı adı/şifre hatalı veya hesap aktif değil"
        case .empty: return "Liste boş veya okunamadı"
        }
    }
}

func fetchData(_ url: URL) async throws -> Data {
    var req = URLRequest(url: url, timeoutInterval: 60)
    req.setValue("NovaIPTV/1.0", forHTTPHeaderField: "User-Agent")
    let (d, r) = try await URLSession.shared.data(for: req)
    if let h = r as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw APIError.http(h.statusCode) }
    return d
}

/// Xtream Codes player_api.php istemcisi
struct XtreamAPI {
    let acc: Account
    var base: String { acc.server.hasSuffix("/") ? String(acc.server.dropLast()) : acc.server }

    private func url(_ action: String?, _ extra: [String: String] = [:]) throws -> URL {
        guard var c = URLComponents(string: base + "/player_api.php") else { throw APIError.badURL }
        var q = [URLQueryItem(name: "username", value: acc.username), URLQueryItem(name: "password", value: acc.password)]
        if let action { q.append(URLQueryItem(name: "action", value: action)) }
        for (k, v) in extra { q.append(URLQueryItem(name: k, value: v)) }
        c.queryItems = q
        guard let u = c.url else { throw APIError.badURL }
        return u
    }

    private func json(_ u: URL) async throws -> Any {
        try JSONSerialization.jsonObject(with: try await fetchData(u), options: [.fragmentsAllowed])
    }

    func login() async throws -> Bool {
        let o = try await json(url(nil)) as? [String: Any]
        let info = o?["user_info"] as? [String: Any]
        return info?.str("auth") == "1"
    }

    func categories(_ t: ContentType) async throws -> [Category] {
        let action = ["live": "get_live_categories", "movie": "get_vod_categories", "series": "get_series_categories"][t.rawValue]!
        let arr = (try await json(url(action)) as? [[String: Any]]) ?? []
        var seen = Set<String>()
        return arr.compactMap { o in
            guard let id = o.str("category_id"), seen.insert(id).inserted else { return nil }
            return Category(id: id, name: o.str("category_name") ?? "Kategori")
        }
    }

    func streams(_ t: ContentType, category: String?) async throws -> [Content] {
        let action = ["live": "get_live_streams", "movie": "get_vod_streams", "series": "get_series"][t.rawValue]!
        let arr = (try await json(url(action, category.map { ["category_id": $0] } ?? [:])) as? [[String: Any]]) ?? []
        var seen = Set<String>()
        return arr.compactMap { parse($0, t) }.filter { seen.insert($0.id).inserted }
    }

    private func rating(_ o: [String: Any]) -> Double? {
        if let r = o.dbl("rating"), r > 0 { return min(r, 10) }
        if let r = o.dbl("rating_5based"), r > 0 { return min(r * 2, 10) }
        return nil
    }

    private func year(_ s: String?) -> String? {
        guard let s, s.count >= 4 else { return nil }
        let y = String(s.prefix(4))
        return y.allSatisfy(\.isNumber) ? y : nil
    }

    private func parse(_ o: [String: Any], _ t: ContentType) -> Content? {
        switch t {
        case .live:
            guard let id = o.str("stream_id") else { return nil }
            return Content(id: id, name: o.str("name") ?? "Kanal", icon: o.str("stream_icon"), categoryId: o.str("category_id"),
                           providerRating: nil, added: o.dbl("added") ?? 0, year: nil, ext: nil, type: .live)
        case .movie:
            guard let id = o.str("stream_id") else { return nil }
            return Content(id: id, name: o.str("name") ?? "Film", icon: o.str("stream_icon"), categoryId: o.str("category_id"),
                           providerRating: rating(o), added: o.dbl("added") ?? 0, year: year(o.str("year")),
                           ext: o.str("container_extension"), type: .movie)
        case .series:
            guard let id = o.str("series_id") else { return nil }
            return Content(id: id, name: o.str("name") ?? "Dizi", icon: o.str("cover"), categoryId: o.str("category_id"),
                           providerRating: rating(o), added: o.dbl("last_modified") ?? 0,
                           year: year(o.str("releaseDate") ?? o.str("release_date")), ext: nil, type: .series)
        }
    }

    private func backdrop(_ info: [String: Any]) -> String? {
        if let arr = info["backdrop_path"] as? [Any], let f = arr.first as? String, f.hasPrefix("http") { return f }
        if let s = info.str("backdrop_path"), s.hasPrefix("http") { return s }
        return nil
    }

    func vodInfo(_ id: String) async throws -> Detail {
        let o = (try await json(url("get_vod_info", ["vod_id": id])) as? [String: Any]) ?? [:]
        let info = o["info"] as? [String: Any] ?? [:]
        let md = o["movie_data"] as? [String: Any] ?? [:]
        return Detail(plot: info.str("plot") ?? info.str("description"), cast: info.str("cast") ?? info.str("actors"),
                      director: info.str("director"), genre: info.str("genre"),
                      releaseDate: info.str("releasedate") ?? info.str("release_date"),
                      rating: info.dbl("rating").flatMap { $0 > 0 ? $0 : nil },
                      poster: info.str("movie_image") ?? info.str("cover_big"), backdrop: backdrop(info),
                      duration: info.str("duration"), ext: md.str("container_extension"))
    }

    func seriesInfo(_ id: String) async throws -> Detail {
        let o = (try await json(url("get_series_info", ["series_id": id])) as? [String: Any]) ?? [:]
        let info = o["info"] as? [String: Any] ?? [:]
        var seasons: [Int: [Episode]] = [:]

        func add(_ arr: [[String: Any]], hint: Int?) {
            for (i, e) in arr.enumerated() {
                guard let eid = e.str("id") else { continue }
                let s = e.str("season").flatMap(Int.init) ?? hint ?? 1
                let ei = e["info"] as? [String: Any]
                seasons[s, default: []].append(Episode(
                    id: eid, season: s, number: e.str("episode_num").flatMap(Int.init) ?? i + 1,
                    title: e.str("title") ?? "Bölüm \(i + 1)", ext: e.str("container_extension") ?? "mp4",
                    plot: ei?.str("plot"), image: ei?.str("movie_image"),
                    rating: ei?.dbl("rating").flatMap { $0 > 0 ? $0 : nil }))
            }
        }
        if let eps = o["episodes"] as? [String: Any] {
            for (k, v) in eps { if let arr = v as? [[String: Any]] { add(arr, hint: Int(k)) } }
        } else if let eps = o["episodes"] as? [[[String: Any]]] {
            for (i, arr) in eps.enumerated() { add(arr, hint: i + 1) }
        }
        for k in seasons.keys { seasons[k]?.sort { $0.number < $1.number } }

        return Detail(plot: info.str("plot"), cast: info.str("cast"), director: info.str("director"), genre: info.str("genre"),
                      releaseDate: info.str("releaseDate") ?? info.str("release_date"),
                      rating: info.dbl("rating").flatMap { $0 > 0 ? $0 : nil }, poster: info.str("cover"),
                      backdrop: backdrop(info), seasons: seasons)
    }

    func liveURL(_ id: String, _ fmt: String) -> URL? { URL(string: "\(base)/live/\(acc.username)/\(acc.password)/\(id).\(fmt)") }
    func movieURL(_ id: String, _ ext: String?) -> URL? { URL(string: "\(base)/movie/\(acc.username)/\(acc.password)/\(id).\(ext ?? "mp4")") }
    func episodeURL(_ id: String, _ ext: String) -> URL? { URL(string: "\(base)/series/\(acc.username)/\(acc.password)/\(id).\(ext)") }
}

enum M3UParser {
    static func load(_ urlString: String) async throws -> [Content] {
        guard let u = URL(string: urlString) else { throw APIError.badURL }
        let text = String(decoding: try await fetchData(u), as: UTF8.self)
        return parse(text)
    }

    private static let attr = try! NSRegularExpression(pattern: #"([\w-]+)="([^"]*)""#)

    static func parse(_ text: String) -> [Content] {
        var out: [Content] = []
        var seen = Set<String>()
        var name: String?, logo: String?, group: String?
        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.uppercased().hasPrefix("#EXTINF") {
                var attrs: [String: String] = [:]
                for m in attr.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    if let k = Range(m.range(at: 1), in: line), let v = Range(m.range(at: 2), in: line) {
                        attrs[line[k].lowercased()] = String(line[v])
                    }
                }
                let afterQuote = line.lastIndex(of: "\"") ?? line.startIndex
                if let comma = line[afterQuote...].firstIndex(of: ",") {
                    name = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                } else { name = attrs["tvg-name"] }
                logo = attrs["tvg-logo"].flatMap { $0.isEmpty ? nil : $0 }
                group = attrs["group-title"].flatMap { $0.isEmpty ? nil : $0 }
            } else if !line.isEmpty, !line.hasPrefix("#"), let n = name {
                let type: ContentType = line.contains("/movie/") ? .movie : line.contains("/series/") ? .series : .live
                let id = stableHash(line)
                if seen.insert("\(type.rawValue)_\(line)").inserted {
                    out.append(Content(id: id, name: n.isEmpty ? "Kanal" : n, icon: logo, categoryId: group ?? "Diğer",
                                       providerRating: nil, added: Double(out.count), year: TitleCleaner.clean(n).1,
                                       ext: nil, type: type, directURL: line))
                }
                name = nil
            }
        }
        return out
    }
}

/// Uygulama her açıldığında aynı kalan kimlik (IMDb önbelleği için)
func stableHash(_ s: String) -> String {
    var h: UInt64 = 5381
    for b in s.utf8 { h = (h &* 33) &+ UInt64(b) }
    return String(h, radix: 36)
}
