import Foundation

let trLocale = Locale(identifier: "tr_TR")
let allCategory = "__all__"

enum ContentType: String, Codable, CaseIterable, Hashable {
    case live, movie, series
    var title: String {
        switch self {
        case .live: return "Canlı TV"
        case .movie: return "Filmler"
        case .series: return "Diziler"
        }
    }
    var symbol: String {
        switch self {
        case .live: return "tv"
        case .movie: return "film"
        case .series: return "play.rectangle.on.rectangle"
        }
    }
}

struct Category: Identifiable, Hashable {
    let id: String
    let name: String
    var adult = false
    var group = false
    var children: [Category] = []
}

let adultGroup = "__adult__"
let backId = "__back__"
func isAdultName(_ n: String) -> Bool {
    n.range(of: #"(adult|xxx|18\s*\+|\+\s*18|porn|erotik|erotic|yeti[sş]kin|for\s*adults|\bsex)"#,
            options: [.regularExpression, .caseInsensitive]) != nil
}

struct Content: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String?
    let categoryId: String?
    /// Sağlayıcının verdiği puan (çoğunlukla TMDB, 0-10)
    let providerRating: Double?
    let added: Double
    let year: String?
    let ext: String?
    let type: ContentType
    let directURL: String?
    /// A-Z sıralaması için temizlenmiş isim ("TR: Film (2020)" -> "film")
    let sortName: String
    /// Hızlı Türkçe sıralama anahtarı (ç, ğ, ı, ö, ş, ü doğru yerde)
    let sortKey: String
    /// Kalite kopyalarını eşleştirme anahtarı ("ATV HD" ve "ATV 4K" -> "atv")
    let groupKey: String
    /// Arama için küçük harfli isim
    let lname: String

    init(id: String, name: String, icon: String?, categoryId: String?, providerRating: Double?,
         added: Double, year: String?, ext: String?, type: ContentType, directURL: String? = nil) {
        self.id = id; self.name = name; self.icon = icon; self.categoryId = categoryId
        self.providerRating = providerRating; self.added = added; self.year = year
        self.ext = ext; self.type = type; self.directURL = directURL
        let clean = TitleCleaner.clean(name).0.lowercased(with: trLocale)
        self.sortName = clean
        self.groupKey = clean.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        self.lname = name.lowercased(with: trLocale)
        var k = ""
        k.reserveCapacity(clean.count + 4)
        for ch in clean {
            switch ch {
            case "ç": k += "c\u{7F}"
            case "ğ": k += "g\u{7F}"
            case "ı": k += "h\u{7F}"
            case "ö": k += "o\u{7F}"
            case "ş": k += "s\u{7F}"
            case "ü": k += "u\u{7F}"
            default: k.append(ch)
            }
        }
        self.sortKey = k
    }

    var key: String { "\(type.rawValue)_\(id)" }
}

struct Episode: Identifiable, Hashable {
    let id: String
    let season: Int
    let number: Int
    let title: String
    let ext: String
    let plot: String?
    let image: String?
    let rating: Double?
}

struct Detail {
    var plot: String?
    var cast: String?
    var director: String?
    var genre: String?
    var releaseDate: String?
    var rating: Double?
    var poster: String?
    var backdrop: String?
    var duration: String?
    var ext: String?
    var seasons: [Int: [Episode]] = [:]
}

struct Account: Codable {
    var type: String          // "xtream" | "m3u"
    var server = ""
    var username = ""
    var password = ""
    var m3uURL = ""
}

enum SortOption: String, CaseIterable, Identifiable {
    case def, nameAsc, nameDesc, ratingDesc, ratingAsc, newest
    var id: String { rawValue }
    var label: String {
        switch self {
        case .def: return "Varsayılan"
        case .nameAsc: return "A → Z"
        case .nameDesc: return "Z → A"
        case .ratingDesc: return "Puan ↓ (yüksek)"
        case .ratingAsc: return "Puan ↑ (düşük)"
        case .newest: return "En yeni"
        }
    }
    var forLive: Bool { self != .ratingDesc && self != .ratingAsc }
}

enum Sorter {
    static func lessKey(_ a: Content, _ b: Content) -> Bool { a.sortKey < b.sortKey }
    static func less(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive], range: nil, locale: trLocale) == .orderedAscending
    }

    static func apply(_ list: [Content], _ sort: SortOption, rating: (Content) -> Double?) -> [Content] {
        switch sort {
        case .def: return list
        case .nameAsc: return list.sorted { $0.sortKey < $1.sortKey }
        case .nameDesc: return list.sorted { $0.sortKey > $1.sortKey }
        case .ratingDesc:   // puansızlar en sonda
            return list.sorted {
                let a = rating($0) ?? -1, b = rating($1) ?? -1
                return a != b ? a > b : $0.sortKey < $1.sortKey
            }
        case .ratingAsc:
            return list.sorted {
                let a = rating($0) ?? 99, b = rating($1) ?? 99
                return a != b ? a < b : $0.sortKey < $1.sortKey
            }
        case .newest: return list.sorted { $0.added > $1.added }
        }
    }
}

/// "TR: Esaretin Bedeli (1994) [4K]" -> ("Esaretin Bedeli", "1994")
enum TitleCleaner {
    private static let prefix = try! NSRegularExpression(pattern: #"^\s*(\[[^\]]*\]|\|[^|]*\||[A-Z0-9]{2,4}\s*[:|\-])\s*"#)
    private static let year = try! NSRegularExpression(pattern: #"[\(\[]?((?:19|20)\d{2})[\)\]]?"#)
    private static let tags = try! NSRegularExpression(pattern: #"\b(4K|UHD|FHD|FULL\s?HD|HD|SD|HDR|2160p|1080[pi]|720p|576p|480p|HEVC|H\.?265|x265|RAW|MULTI|DUAL|(?:50|60)\s?FPS)\b"#,
                                                      options: .caseInsensitive)

    private static func full(_ s: String) -> NSRange { NSRange(s.startIndex..., in: s) }

    static func clean(_ name: String) -> (String, String?) {
        var t = name
        for _ in 0..<3 { t = prefix.stringByReplacingMatches(in: t, range: full(t), withTemplate: "") }
        var y: String?
        if let m = year.matches(in: t, range: full(t)).last,
           let r = Range(m.range, in: t), let yr = Range(m.range(at: 1), in: t) {
            y = String(t[yr])
            t.removeSubrange(r)
        }
        t = tags.stringByReplacingMatches(in: t, range: full(t), withTemplate: " ")
        t = t.replacingOccurrences(of: #"[\[\]()|_]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -:."))
        return (t.isEmpty ? name : t, y)
    }
}

enum Settings {
    private static let d = UserDefaults.standard

    static var account: Account? {
        get { d.data(forKey: "account").flatMap { try? JSONDecoder().decode(Account.self, from: $0) } }
        set {
            if let v = newValue, let data = try? JSONEncoder().encode(v) { d.set(data, forKey: "account") }
            else { d.removeObject(forKey: "account") }
        }
    }
    static var omdbKey: String {
        get { d.string(forKey: "omdb") ?? "" }
        set { d.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "omdb") }
    }
    static var defaultSort: SortOption {
        get { SortOption(rawValue: d.string(forKey: "sort") ?? "") ?? .def }
        set { d.set(newValue.rawValue, forKey: "sort") }
    }
    /// iOS'un yerleşik oynatıcısı HLS ister; bu yüzden varsayılan m3u8
    // Kalite: "auto" veya Quality.rawValue
    static var qualityMode: String {
        get { d.string(forKey: "qMode") ?? "auto" }
        set { d.set(newValue, forKey: "qMode") }
    }
    static var qualityAllowed: Set<Quality> {
        get {
            let s = Set((d.stringArray(forKey: "qAllowed") ?? Quality.selectable.map(\.rawValue)).compactMap(Quality.init(rawValue:)))
            return s.isEmpty ? Set(Quality.selectable) : s
        }
        set { d.set(newValue.map(\.rawValue), forKey: "qAllowed") }
    }
    static var bufferHigh: Bool {
        get { d.bool(forKey: "bufferHigh") }
        set { d.set(newValue, forKey: "bufferHigh") }
    }
    /// Oynatıcı motoru: auto (film VLC, canlı iOS oynatıcısı), vlc, native
    static var engine: String {
        get { d.string(forKey: "engine") ?? "auto" }
        set { d.set(newValue, forKey: "engine") }
    }
    // Kategori şifresi
    static var pinHash: String { get { d.string(forKey: "pinHash") ?? "" } set { d.set(newValue, forKey: "pinHash") } }
    static var pinSalt: String { get { d.string(forKey: "pinSalt") ?? "" } set { d.set(newValue, forKey: "pinSalt") } }
    static var locks: Set<String> {
        get { Set(d.stringArray(forKey: "locks") ?? []) }
        set { d.set(Array(newValue), forKey: "locks") }
    }
    /// Yetişkin (+18) grubu her zaman şifreli
    static var autoAdult: Bool {
        get { d.object(forKey: "autoAdult") == nil ? true : d.bool(forKey: "autoAdult") }
        set { d.set(newValue, forKey: "autoAdult") }
    }

    /// Afiş boyutu: S (küçük), M (orta), L (büyük)
    static var posterSize: String {
        get { d.string(forKey: "posterSize") ?? "S" }
        set { d.set(newValue, forKey: "posterSize") }
    }

    static var liveFormat: String {
        get { d.string(forKey: "liveFormat") ?? "m3u8" }
        set { d.set(newValue, forKey: "liveFormat") }
    }
}

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String? {
        guard let v = self[k], !(v is NSNull) else { return nil }
        let s = "\(v)".trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }
    func dbl(_ k: String) -> Double? { str(k).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } }
}
