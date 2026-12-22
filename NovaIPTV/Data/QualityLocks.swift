import Foundation
import CryptoKit

// MARK: - Kalite

enum Quality: String, CaseIterable {
    case uhd, fhd, hd, std, sd

    var label: String {
        switch self {
        case .uhd: return "4K"
        case .fhd: return "FHD"
        case .hd: return "HD"
        case .std: return "Standart"
        case .sd: return "SD"
        }
    }
    var height: Int {
        switch self {
        case .uhd: return 2160
        case .fhd: return 1080
        case .hd: return 720
        case .std: return 600
        case .sd: return 480
        }
    }
    var rank: Int { Quality.allCases.firstIndex(of: self)! }
    static let selectable: [Quality] = [.uhd, .fhd, .hd, .sd]

    private static func has(_ n: String, _ p: String) -> Bool {
        n.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func detect(_ n: String) -> Quality {
        if has(n, #"\b(4K|UHD|2160p?)\b"#) { return .uhd }
        if has(n, #"\b(FHD|FULL\s?HD|1080[pi]?)\b"#) { return .fhd }
        if has(n, #"\b(HD|720p?)\b"#) { return .hd }
        if has(n, #"\b(SD|480p?|576p?)\b"#) { return .sd }
        return .std
    }
}

struct Variant { let q: Quality; let c: Content }

enum Variants {
    static func groupKey(_ c: Content) -> String {
        TitleCleaner.clean(c.name).0.lowercased(with: trLocale)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    /// Aynı kanal/filmin farklı kalitedeki kopyaları (iyiden kötüye); tek kopyada boş
    static func find(_ c: Content, in pool: [Content]) -> [Variant] {
        let k = groupKey(c)
        var byQ: [Quality: Content] = [:]
        for x in pool where x.type == c.type && groupKey(x) == k {
            let q = Quality.detect(x.name)
            if byQ[q] == nil || x.key == c.key { byQ[q] = x }
        }
        guard byQ.count > 1 else { return [] }
        return byQ.map { Variant(q: $0.key, c: $0.value) }.sorted { $0.q.rank < $1.q.rank }
    }

    /// Tercihe göre kalite: otomatikte izin verilen en iyisi; sabitte istenen, yoksa bir alt, yoksa en yakın üst
    static func pick(_ qs: [Quality], mode: String, allowed: Set<Quality>) -> Int {
        guard !qs.isEmpty else { return 0 }
        if mode == "auto" { return qs.firstIndex { allowed.contains($0) || $0 == .std } ?? 0 }
        guard let t = Quality(rawValue: mode) else { return 0 }
        if let i = qs.firstIndex(of: t) { return i }
        if let i = qs.firstIndex(where: { $0.rank > t.rank }) { return i }
        return qs.lastIndex(where: { $0.rank < t.rank }) ?? 0
    }
}

// MARK: - Kategori şifresi (4 veya 6 hane, SHA-256 ile saklanır)

enum Locks {
    /// Bu oturumda şifresi girilenler (uygulama kapanınca sıfırlanır)
    static var unlocked = Set<String>()

    static func hasPin() -> Bool { !Settings.pinHash.isEmpty }
    static func key(_ t: ContentType, _ id: String) -> String { "\(t.rawValue):\(id)" }
    static func valid(_ p: String) -> Bool { (p.count == 4 || p.count == 6) && p.allSatisfy { $0.isASCII && $0.isNumber } }

    private static func hash(_ pin: String, _ salt: String) -> String {
        SHA256.hash(data: Data("\(salt):\(pin)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func setPin(_ p: String) {
        let s = UUID().uuidString
        Settings.pinSalt = s
        Settings.pinHash = hash(p, s)
    }
    static func check(_ p: String) -> Bool { hasPin() && hash(p, Settings.pinSalt) == Settings.pinHash }
    static func removePin() { Settings.pinHash = ""; unlocked.removeAll() }

    static func isLocked(_ t: ContentType, _ c: Category) -> Bool {
        guard hasPin(), c.id != allCategory, c.id != backId else { return false }
        if Settings.locks.contains(key(t, c.id)) { return true }
        if c.adult && (Settings.autoAdult || Settings.locks.contains(key(t, adultGroup))) { return true }
        return false
    }
    static func isOpen(_ t: ContentType, _ c: Category) -> Bool {
        unlocked.contains(key(t, c.id)) || (c.adult && unlocked.contains(key(t, adultGroup)))
    }
    static func needsPin(_ t: ContentType, _ c: Category) -> Bool { isLocked(t, c) && !isOpen(t, c) }
    static func isExplicit(_ t: ContentType, _ id: String) -> Bool { Settings.locks.contains(key(t, id)) }
    static func setLocked(_ t: ContentType, _ id: String, _ on: Bool) {
        let k = key(t, id)
        var l = Settings.locks
        if on { l.insert(k); unlocked.remove(k) } else { l.remove(k) }
        Settings.locks = l
    }
}
