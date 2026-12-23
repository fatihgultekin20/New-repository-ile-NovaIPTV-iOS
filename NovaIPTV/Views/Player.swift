import SwiftUI
import AVKit
import Photos
import ReplayKit
import CoreImage
import MobileVLCKit

// MARK: - Oynatma listesi

/// Oynatıcıya verilen öğe: kanal, film ya da bölüm
struct QueueItem {
    let title: String
    let live: Bool
    var content: Content? = nil   // kanal/film: kalite kopyaları buradan bulunur
    var url: URL? = nil           // bölüm gibi doğrudan adresler
    var ext: String? = nil
    var durationSec: Double = 0
    var resumeKey: String? = nil    // kaldığı yer / izlendi kaydı
    var seriesKey: String? = nil    // bölümse ait olduğu dizi ("İzleniyor" işareti)
}

/// Tam ekran oynatıcıyı açan öğe (kategori listesiyle birlikte)
struct PlayItem: Identifiable {
    let id = UUID()
    let items: [QueueItem]
    let index: Int
    var hidden: Set<String> = []
}

// MARK: - Motorlar

@MainActor
protocol PlayerEngine: AnyObject {
    var name: String { get }
    var onBuffering: (() -> Void)? { get set }
    var onReady: (() -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var onEnded: (() -> Void)? { get set }
    var view: UIView { get }
    func play(_ url: URL, start: Double)
    func pause()
    func resume()
    var isPlaying: Bool { get }
    var position: Double { get }
    var duration: Double { get }
    var seekable: Bool { get }
    func seek(to: Double)
    var videoHeight: Int { get }
    func snapshot(_ done: @escaping (UIImage?) -> Void)
    func applyQualityCap()
    func stop()
}

/// iOS'un kendi oynatıcısı (HLS canlı yayınlar için en verimlisi)
final class AVPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

@MainActor
final class NativeEngine: NSObject, PlayerEngine {
    let name = "iOS"
    var onBuffering: (() -> Void)?
    var onReady: (() -> Void)?
    var onError: ((String) -> Void)?
    var onEnded: (() -> Void)?
    let player = AVPlayer()
    private let pv = AVPlayerView()
    var view: UIView { pv }
    private var output: AVPlayerItemVideoOutput?
    private var statusObs: NSKeyValueObservation?
    private var itemObs: NSKeyValueObservation?
    private var endObs: NSObjectProtocol?

    override init() {
        super.init()
        pv.backgroundColor = .black
        pv.playerLayer.player = player
        pv.playerLayer.videoGravity = .resizeAspect
        player.automaticallyWaitsToMinimizeStalling = true
        statusObs = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let st = p.timeControlStatus, reason = p.reasonForWaitingToPlay
            Task { @MainActor in
                guard let self else { return }
                if st == .playing { self.onReady?() }
                else if st == .waitingToPlayAtSpecifiedRate, reason == .toMinimizeStalls { self.onBuffering?() }
            }
        }
    }

    func play(_ url: URL, start: Double) {
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": "NovaIPTV/1.0"]])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = Settings.bufferHigh ? 60 : 0
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(out)
        output = out
        itemObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            let failed = it.status == .failed
            let msg = it.error?.localizedDescription ?? "Açılamadı"
            Task { @MainActor in if failed { self?.onError?(msg) } }
        }
        if let endObs { NotificationCenter.default.removeObserver(endObs) }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onEnded?() }
        }
        player.replaceCurrentItem(with: item)
        applyQualityCap()
        if start > 0 { player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        player.play()
    }
    func pause() { player.pause() }
    func resume() { player.play() }
    var isPlaying: Bool { player.timeControlStatus != .paused }
    var position: Double { let s = player.currentTime().seconds; return s.isFinite ? s : 0 }
    var duration: Double { let d = player.currentItem?.duration.seconds ?? 0; return d.isFinite && d > 0 ? d : 0 }
    var seekable: Bool { duration > 0 }
    func seek(to t: Double) { player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    var videoHeight: Int { Int(player.currentItem?.presentationSize.height ?? 0) }
    func applyQualityCap() {
        guard let item = player.currentItem else { return }
        let mode = Settings.qualityMode
        let h = mode == "auto" ? (Settings.qualityAllowed.map(\.height).max() ?? 2160) : (Quality(rawValue: mode)?.height ?? 2160)
        item.preferredMaximumResolution = CGSize(width: Double(h) * 16 / 9 + 40, height: Double(h) + 20)
    }
    func snapshot(_ done: @escaping (UIImage?) -> Void) {
        guard let out = output, let item = player.currentItem,
              let pb = out.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) else { done(nil); return }
        let ci = CIImage(cvPixelBuffer: pb)
        done(CIContext().createCGImage(ci, from: ci.extent).map { UIImage(cgImage: $0) })
    }
    func stop() {
        statusObs = nil; itemObs = nil
        if let endObs { NotificationCenter.default.removeObserver(endObs) }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

/// VLC: süresi/atlama bilgisi olmayan film dosyalarında, MKV ve TS'de de ileri-geri sarma
@MainActor
final class VlcEngine: NSObject, PlayerEngine, VLCMediaPlayerDelegate {
    let name = "VLC"
    var onBuffering: (() -> Void)?
    var onReady: (() -> Void)?
    var onError: ((String) -> Void)?
    var onEnded: (() -> Void)?
    private let mp = VLCMediaPlayer()
    private let container = UIView()
    var view: UIView { container }

    override init() {
        super.init()
        container.backgroundColor = .black
        mp.drawable = container
        mp.delegate = self
    }

    func play(_ url: URL, start: Double) {
        let m = VLCMedia(url: url)
        m.addOption(":http-user-agent=NovaIPTV/1.0")
        m.addOption(":network-caching=\(Settings.bufferHigh ? 8000 : 3000)")
        if start > 0 { m.addOption(":start-time=\(start)") }
        mp.media = m
        mp.play()
    }
    func pause() { mp.pause() }
    func resume() { mp.play() }
    var isPlaying: Bool { mp.isPlaying }
    var position: Double { Double(mp.time.intValue) / 1000 }
    var duration: Double { Double(mp.media?.length.intValue ?? 0) / 1000 }
    var seekable: Bool { mp.isSeekable && duration > 0 }
    func seek(to t: Double) {
        let ms = Int32(max(0, min(t, max(0, duration - 1))) * 1000)
        mp.time = VLCTime(int: ms)
    }
    var videoHeight: Int { Int(mp.videoSize.height) }
    func applyQualityCap() {}
    func snapshot(_ done: @escaping (UIImage?) -> Void) {
        let path = NSTemporaryDirectory() + "nova-\(UUID().uuidString).png"
        mp.saveVideoSnapshot(at: path, withWidth: 0, andHeight: 0)
        // VLC görüntüyü arka planda yazar
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let img = UIImage(contentsOfFile: path)
            try? FileManager.default.removeItem(atPath: path)
            done(img)
        }
    }
    func stop() {
        mp.delegate = nil
        mp.stop()
    }

    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor in
            switch self.mp.state {
            case .buffering: if !self.mp.isPlaying { self.onBuffering?() } else { self.onReady?() }
            case .playing: self.onReady?()
            case .error: self.onError?("VLC bu yayını açamadı")
            case .ended: self.onEnded?()
            default: break
            }
        }
    }
}

// MARK: - Oynatıcı mantığı

@MainActor
final class PlayerModel: ObservableObject {
    let items: [QueueItem]
    let hidden: Set<String>
    @Published private(set) var index: Int
    @Published private(set) var engine: PlayerEngine
    @Published private(set) var variants: [(Quality?, URL)] = []
    @Published private(set) var cur = 0
    @Published var osd: String?
    @Published private(set) var recording = false
    @Published private(set) var recSeconds = 0
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = true
    @Published var scrubbing = false
    /// Daha önce yarıda bırakıldıysa sorulacak konum (sn)
    @Published var resumeAsk: Double?
    private var saveTick = 0

    var item: QueueItem { items[index] }
    var hasVariants: Bool { variants.count > 1 && variants.allSatisfy { $0.0 != nil } }

    private var timer: Timer?
    private var osdTask: Task<Void, Never>?
    private var loadToken = 0
    private var stalls: [Date] = []
    private var stallStart: Date?
    private var wasReady = false
    private var ignoreUntil = Date()
    private var lastDown = Date.distantPast, lastUp = Date.distantPast, lastStall = Date.distantPast
    private var warned = false
    private var triedVlc = false
    private var recStart = Date()
    private var pendingSeek: Double?

    init(_ p: PlayItem) {
        items = p.items
        hidden = p.hidden
        index = min(max(0, p.index), max(0, p.items.count - 1))
        engine = PlayerModel.makeEngine(vlc: PlayerModel.wantsVlc(live: p.items.isEmpty ? true : p.items[min(max(0, p.index), p.items.count - 1)].live))
        bind(engine)
        startItem()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    static func wantsVlc(live: Bool) -> Bool {
        switch Settings.engine {
        case "vlc": return true
        case "native": return false
        default: return !live   // otomatik: filmler VLC, canlı iOS oynatıcısı
        }
    }
    static func makeEngine(vlc: Bool) -> PlayerEngine { vlc ? VlcEngine() : NativeEngine() }

    private func bind(_ e: PlayerEngine) {
        e.onBuffering = { [weak self] in self?.buffering() }
        e.onReady = { [weak self] in self?.ready() }
        e.onError = { [weak self] m in self?.failed(m) }
        e.onEnded = { [weak self] in self?.ended() }
    }

    private func switchEngine(vlc: Bool) {
        engine.stop()
        let e = PlayerModel.makeEngine(vlc: vlc)
        bind(e)
        engine = e
    }

    func close() {
        savePosition()
        UserStore.shared.flush()
        if recording { toggleRecord() }
        timer?.invalidate(); timer = nil
        engine.stop()
    }

    // MARK: oynatma
    private func startItem() {
        if recording { toggleRecord() }
        loadToken += 1
        let token = loadToken
        let it = item
        warned = false
        Task {
            let vs = await resolve(it)
            guard token == loadToken else { return }
            variants = vs
            cur = hasVariants ? Variants.pick(vs.compactMap(\.0), mode: Settings.qualityMode, allowed: Settings.qualityAllowed) : 0
            guard !variants.isEmpty else { show("Yayın adresi bulunamadı"); return }
            // Yarıda bırakıldıysa sor: kaldığı yerden mi, baştan mı?
            if !it.live, let k = it.resumeKey, let w = UserStore.shared.entry(k),
               !w.watched, w.pos > 30, w.dur <= 0 || w.pos < w.dur * 0.95 {
                resumeAsk = w.pos
                return
            }
            playCurrent(0)
        }
    }

    private func resolve(_ it: QueueItem) async -> [(Quality?, URL)] {
        guard let c = it.content else { return it.url.map { [(nil, $0)] } ?? [] }
        let store = AppStore.shared
        let vs = await store.variants(c, hidden: hidden)
        if vs.isEmpty { return store.playURL(c, ext: it.ext).map { [(nil, $0)] } ?? [] }
        return vs.compactMap { v in store.playURL(v.c, ext: v.c.key == c.key ? it.ext : nil).map { (v.q, $0) } }
    }

    private func playCurrent(_ start: Double) {
        stalls = []; stallStart = nil; wasReady = false; ignoreUntil = Date().addingTimeInterval(4)
        engine.play(variants[cur].1, start: start)
        playing = true
    }

    /// Devam sorusunun cevabı
    func answerResume(_ fromSaved: Bool) {
        let pos = resumeAsk ?? 0
        resumeAsk = nil
        playCurrent(fromSaved ? pos : 0)
    }

    /// Kalınan yeri kaydeder; %92'yi geçince "izlendi" olur
    func savePosition() {
        guard !items.isEmpty, !item.live, let k = item.resumeKey, wasReady else { return }
        let pos = pendingSeek ?? engine.position
        guard pos > 5 else { return }
        UserStore.shared.save(k, pos: pos, dur: knownDuration)
        if let s = item.seriesKey { UserStore.shared.touchSeries(s) }
    }

    func step(_ d: Int) {
        guard items.count > 1 else { show("Listede başka öğe yok"); return }
        savePosition()
        resumeAsk = nil
        index = (index + d + items.count) % items.count
        triedVlc = false
        let wantVlc = PlayerModel.wantsVlc(live: item.live)
        if (engine is VlcEngine) != wantVlc { switchEngine(vlc: wantVlc) }
        show("\(d > 0 ? "▲" : "▼")  \(index + 1)/\(items.count)   \(item.title)", 2.5)
        startItem()
    }

    func seekBy(_ delta: Double) {
        if item.live { show("Canlı yayında sarma yok"); return }
        if !engine.seekable {
            if engine is NativeEngine && !triedVlc {
                triedVlc = true
                let target = max(0, engine.position + delta)
                show("VLC motoruna geçiliyor (ileri sarma için)…", 2.5)
                switchEngine(vlc: true)
                playCurrent(target)
                return
            }
            if knownDuration <= 0 { show("Bu yayın ileri sarmayı desteklemiyor"); return }
        }
        let base = pendingSeek ?? engine.position
        let dur = knownDuration
        let target = max(0, min(base + delta, dur > 0 ? dur - 1 : .greatestFiniteMagnitude))
        seek(to: target)
        show("\(delta > 0 ? "⏩" : "⏪")  \(fmt(target)) / \(dur > 0 ? fmt(dur) : "--:--")")
    }

    func seek(to t: Double) {
        pendingSeek = t
        engine.seek(to: t)
        position = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.pendingSeek = nil }
    }

    func togglePlay() {
        if engine.isPlaying { engine.pause(); playing = false; show("⏸ Duraklatıldı") }
        else { engine.resume(); playing = true; show("▶ Oynatılıyor") }
    }

    var knownDuration: Double { engine.duration > 0 ? engine.duration : item.durationSec }

    // MARK: motor olayları
    private func buffering() {
        if wasReady, Date() > ignoreUntil, stallStart == nil { stallStart = Date() }
    }
    private func ready() {
        if stallStart != nil { stalls.append(Date()); lastStall = Date(); stallStart = nil }
        wasReady = true
    }
    private func ended() {
        if let k = item.resumeKey { UserStore.shared.markWatched(k, dur: knownDuration) }
        if let s = item.seriesKey { UserStore.shared.touchSeries(s) }
        if !item.live && items.count > 1 { step(1) }
    }
    private func failed(_ msg: String) {
        if Settings.qualityMode == "auto", let lower = lowerIndex(), !recording {
            switchTo(lower, "Açılamadı, düşük kaliteye geçildi")
        } else if engine is NativeEngine && !triedVlc {
            triedVlc = true
            show("iOS oynatıcısı açamadı, VLC ile deneniyor…", 3)
            switchEngine(vlc: true)
            playCurrent(0)
        } else {
            show("Oynatma hatası (\(msg)). Kalite menüsünden başka kalite deneyin ya da yukarı/aşağı kaydırıp başka içeriğe geçin.", 6)
        }
    }

    // MARK: kalite
    private func allowed(_ i: Int) -> Bool {
        guard let q = variants[i].0 else { return false }
        return q == .std || Settings.qualityAllowed.contains(q)
    }
    private func lowerIndex() -> Int? {
        guard hasVariants else { return nil }
        return (cur + 1 ..< variants.count).first(where: allowed)
    }
    func switchTo(_ i: Int, _ reason: String) {
        guard variants.indices.contains(i) else { return }
        if recording { toggleRecord() }
        let pos = item.live ? 0 : engine.position
        cur = i
        playCurrent(pos)
        show("\(reason): \(variants[i].0?.label ?? "")")
    }
    private func degrade() {
        lastDown = Date()
        if Settings.qualityMode == "auto", !recording, let next = lowerIndex() {
            switchTo(next, "🐢 İnternet yavaş, kalite düşürüldü"); return
        }
        if !warned {
            warned = true
            show(hasVariants ? "🐢 İnternet yavaş (en düşük kalitedesiniz)"
                 : "🐢 İnternet yavaş. Bu yayının başka kalitesi yok; Ayarlar > Yüksek tampon deneyin.", 6)
        }
    }
    private func upgrade() {
        guard hasVariants, !recording, let best = variants.indices.first(where: allowed), best < cur,
              let up = stride(from: cur - 1, through: best, by: -1).first(where: allowed) else { return }
        lastUp = Date()
        switchTo(up, "🚀 Bağlantı düzeldi, kalite yükseltildi")
    }
    func setMode(_ mode: String) {
        Settings.qualityMode = mode
        applyPref()
    }
    func toggleAllowed(_ q: Quality) {
        var a = Settings.qualityAllowed
        if a.contains(q) { if a.count > 1 { a.remove(q) } } else { a.insert(q) }
        Settings.qualityAllowed = a
        if Settings.qualityMode == "auto" { applyPref() }
        objectWillChange.send()
    }
    private func applyPref() {
        if hasVariants {
            let t = Variants.pick(variants.compactMap(\.0), mode: Settings.qualityMode, allowed: Settings.qualityAllowed)
            if t != cur { switchTo(t, "Kalite"); return }
        }
        engine.applyQualityCap()
        objectWillChange.send()
    }
    func toggleEngine() {
        let pos = item.live ? 0 : engine.position
        switchEngine(vlc: !(engine is VlcEngine))
        playCurrent(pos)
        show("Oynatıcı: \(engine.name)")
    }
    var qualityLabel: String {
        let m = Settings.qualityMode == "auto" ? "Otomatik" : (Quality(rawValue: Settings.qualityMode)?.label ?? "Otomatik")
        let h = engine.videoHeight
        let c = variants.indices.contains(cur) ? (variants[cur].0?.label ?? (h > 0 ? "\(h)p" : "")) : ""
        return c.isEmpty ? m : "\(m) · \(c)"
    }

    // MARK: zamanlayıcı
    private func tick() {
        let now = Date()
        stalls.removeAll { now.timeIntervalSince($0) > 60 }
        let long = stallStart.map { now.timeIntervalSince($0) > 6 } ?? false
        if long || stalls.count >= 3 {
            stalls = []; if long { stallStart = now }
            degrade()
        } else if Settings.qualityMode == "auto", stallStart == nil, wasReady,
                  now.timeIntervalSince(lastDown) > 600, now.timeIntervalSince(lastStall) > 300, now.timeIntervalSince(lastUp) > 600 {
            upgrade()
        }
        if !scrubbing { position = pendingSeek ?? engine.position }
        duration = knownDuration
        playing = engine.isPlaying
        if recording { recSeconds = Int(now.timeIntervalSince(recStart)) }
        saveTick += 1
        if saveTick % 10 == 0 { savePosition() }   // 5 sn'de bir kalınan yeri kaydet
    }

    func show(_ text: String, _ seconds: Double = 2) {
        osd = text
        osdTask?.cancel()
        osdTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            if !Task.isCancelled { self?.osd = nil }
        }
    }

    // MARK: ekran görüntüsü / kayıt -> Fotoğraflar
    func screenshot() {
        engine.snapshot { [weak self] img in
            guard let self else { return }
            guard let img else { self.show("Görüntü alınamadı (yayın başlamış olmalı)"); return }
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    Task { @MainActor in self.show("Fotoğraflar izni gerekli (Ayarlar > Nova IPTV)", 4) }
                    return
                }
                PHPhotoLibrary.shared().performChanges({ _ = PHAssetChangeRequest.creationRequestForAsset(from: img) }) { ok, _ in
                    Task { @MainActor in self.show(ok ? "📷 Fotoğraflar'a kaydedildi" : "Kaydedilemedi", 3) }
                }
            }
        }
    }

    func toggleRecord() {
        let r = RPScreenRecorder.shared()
        if recording {
            recording = false
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("NovaIPTV-\(UUID().uuidString).mp4")
            r.stopRecording(withOutput: url) { err in
                if let err { Task { @MainActor in self.show("Kayıt durdurulamadı: \(err.localizedDescription)", 4) }; return }
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                    guard status == .authorized || status == .limited else {
                        Task { @MainActor in self.show("Fotoğraflar izni gerekli (Ayarlar > Nova IPTV)", 4) }
                        return
                    }
                    PHPhotoLibrary.shared().performChanges({
                        _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    }) { ok, _ in
                        try? FileManager.default.removeItem(at: url)
                        Task { @MainActor in self.show(ok ? "💾 Kayıt Fotoğraflar'a kaydedildi" : "Kayıt kaydedilemedi", 4) }
                    }
                }
            }
            return
        }
        guard r.isAvailable else { show("Bu cihazda kayıt kullanılamıyor"); return }
        r.isMicrophoneEnabled = false
        r.startRecording { err in
            Task { @MainActor in
                if let err { self.show("Kayıt başlatılamadı: \(err.localizedDescription)", 4); return }
                self.recording = true
                self.recStart = Date()
                self.recSeconds = 0
                self.show("⏺ Kayıt başladı (görüntü + ses)")
            }
        }
    }
}

func fmt(_ t: Double) -> String {
    let s = Int(max(0, t))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
}

// MARK: - Oynatıcı ekranı

struct EngineView: UIViewRepresentable {
    let engine: PlayerEngine
    func makeUIView(context: Context) -> UIView {
        let box = UIView(); box.backgroundColor = .black
        return box
    }
    func updateUIView(_ box: UIView, context: Context) {
        let v = engine.view
        if v.superview !== box {
            box.subviews.forEach { $0.removeFromSuperview() }
            v.frame = box.bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            box.addSubview(v)
        }
    }
}

/**
 Dokunma hareketleri:
 - Tek dokunuş: kontrol paneli aç/kapat
 - Sağa/sola kaydır: film/dizide 10 sn ileri/geri · canlıda sonraki/önceki kanal
 - Yukarı/aşağı kaydır: sonraki/önceki kanal, film veya bölüm
 - Ekranın sağına/soluna çift dokunuş: 10 sn ileri/geri (YouTube gibi)
 */
struct PlayerScreen: View {
    @StateObject private var m: PlayerModel
    @Environment(\.dismiss) private var dismiss
    @State private var panel = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubValue: Double = 0

    init(item: PlayItem) { _m = StateObject(wrappedValue: PlayerModel(item)) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                EngineView(engine: m.engine).ignoresSafeArea()

                // Hareket katmanı
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 30).onEnded { g in
                        let dx = g.translation.width, dy = g.translation.height
                        if abs(dx) > abs(dy) {
                            if m.item.live { m.step(dx < 0 ? 1 : -1) } else { m.seekBy(dx > 0 ? 10 : -10) }
                        } else {
                            m.step(dy < 0 ? 1 : -1)
                        }
                    })
                    .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { v in
                        m.seekBy(v.location.x > geo.size.width / 2 ? 10 : -10)
                    })
                    .simultaneousGesture(TapGesture().onEnded { togglePanel() })

                if panel { controls }

                VStack {
                    if m.recording {
                        Text(String(format: "● KAYIT %02d:%02d", m.recSeconds / 60, m.recSeconds % 60))
                            .font(.caption.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.red.opacity(0.8), in: Capsule())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading).padding(.top, 8)
                    }
                    if let o = m.osd {
                        Text(o).font(.callout.bold()).multilineTextAlignment(.center).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                            .padding(.top, 50).padding(.horizontal)
                    }
                    Spacer()
                }
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .alert(m.item.title, isPresented: Binding(get: { m.resumeAsk != nil }, set: { if !$0 && m.resumeAsk != nil { m.answerResume(true) } })) {
            Button("▶ Kaldığım yerden devam et (\(fmt(m.resumeAsk ?? 0)))") { m.answerResume(true) }
            Button("⟲ Baştan başla") { m.answerResume(false) }
        } message: {
            Text("Bu içeriği daha önce \(fmt(m.resumeAsk ?? 0)) noktasına kadar izlediniz.")
        }
        .onAppear { poke() }
        .onDisappear { m.close() }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { m.close(); dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 30)) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.item.title).font(.headline).lineLimit(1)
                    Text("\(m.index + 1)/\(m.items.count) · \(m.engine.name)").font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                qualityMenu
                circle("camera.fill") { m.screenshot() }
                circle(m.recording ? "stop.fill" : "record.circle", tint: m.recording ? .red : .white) { m.toggleRecord() }
            }
            .padding(.horizontal).padding(.vertical, 10)
            .background(LinearGradient(colors: [.black.opacity(0.85), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            HStack(spacing: 36) {
                circle("backward.end.fill", size: 22) { m.step(-1) }
                circle("gobackward.10", size: 26) { m.seekBy(-10) }
                circle(m.playing ? "pause.fill" : "play.fill", size: 34) { m.togglePlay() }
                circle("goforward.10", size: 26) { m.seekBy(10) }
                circle("forward.end.fill", size: 22) { m.step(1) }
            }

            Spacer()

            VStack(spacing: 4) {
                if m.item.live {
                    HStack { Text("● CANLI").font(.caption.bold()).foregroundStyle(.red); Spacer() }
                } else {
                    Slider(value: Binding(
                        get: { m.scrubbing ? scrubValue : m.position },
                        set: { scrubValue = $0 }),
                           in: 0...max(1, m.duration),
                           onEditingChanged: { editing in
                               if editing { scrubValue = m.position; m.scrubbing = true; hideTask?.cancel() }
                               else { m.scrubbing = false; m.seek(to: scrubValue); poke() }
                           })
                        .tint(.blue)
                        .disabled(m.duration <= 0)
                    HStack {
                        Text(fmt(m.scrubbing ? scrubValue : m.position))
                        Spacer()
                        Text(m.duration > 0 ? fmt(m.duration) : "--:--")
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal).padding(.vertical, 12)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        }
        .foregroundStyle(.white)
        .transition(.opacity)
    }

    private func circle(_ icon: String, size: CGFloat = 16, tint: Color = .white, _ action: @escaping () -> Void) -> some View {
        Button { action(); poke() } label: {
            Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundStyle(tint)
                .frame(width: size * 2.2, height: size * 2.2)
                .background(.white.opacity(0.15), in: Circle())
        }
    }

    private var qualityMenu: some View {
        Menu {
            Section("Kalite") {
                Button { m.setMode("auto") } label: { checkLabel("Otomatik (internete göre)", Settings.qualityMode == "auto") }
                if m.hasVariants {
                    ForEach(Array(m.variants.enumerated()), id: \.offset) { i, v in
                        if let q = v.0 {
                            Button {
                                if q == .std { m.switchTo(i, "Kalite") } else { m.setMode(q.rawValue) }
                            } label: {
                                checkLabel(q.label + (i == m.cur ? "  ● şu an" : ""), Settings.qualityMode == q.rawValue)
                            }
                        }
                    }
                }
            }
            Section("Otomatikte kullanılacak kaliteler") {
                ForEach(Quality.selectable, id: \.self) { q in
                    Button { m.toggleAllowed(q) } label: {
                        Label(q.label, systemImage: Settings.qualityAllowed.contains(q) ? "checkmark.square" : "square")
                    }
                }
            }
            Section {
                Button { m.toggleEngine() } label: { Label("Oynatıcı: \(m.engine.name) (değiştir)", systemImage: "arrow.triangle.2.circlepath") }
            }
            if !m.hasVariants { Text("Bu yayın tek kalitede. Donma olursa Ayarlar > Yüksek tampon") }
        } label: {
            Label(m.qualityLabel, systemImage: "gearshape").font(.caption.bold())
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(.white.opacity(0.15), in: Capsule())
        }
    }

    private func togglePanel() {
        withAnimation(.easeInOut(duration: 0.2)) { panel.toggle() }
        if panel { poke() }
    }
    private func poke() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled && !m.scrubbing { withAnimation { panel = false } }
        }
    }
}
