import SwiftUI
import AVKit
import Photos
import ReplayKit
import CoreImage

let imdbYellow = Color(red: 0.96, green: 0.77, blue: 0.09)

struct RatingBadge: View {
    let value: Double
    let imdb: Bool
    var body: some View {
        HStack(spacing: 4) {
            Text(imdb ? "IMDb" : "★").font(.system(size: 10, weight: .black))
                .foregroundStyle(imdb ? Color.black : imdbYellow)
            Text(String(format: "%.1f", value)).font(.system(size: 12, weight: .bold))
                .foregroundStyle(imdb ? Color.black : Color.white)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(imdb ? imdbYellow : Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct PosterCard: View {
    let content: Content
    let rating: Double?
    let isIMDb: Bool
    @EnvironmentObject var user: UserStore

    var body: some View {
        let live = content.type == .live
        let w = content.type == .movie ? user.watch[content.key] : nil
        let seriesStarted = content.type == .series && user.series[content.key] != nil
        VStack(alignment: .leading, spacing: 4) {
            Color(white: 0.12)
                .aspectRatio(live ? 1.5 : 2.0 / 3.0, contentMode: .fit)
                .overlay {
                    AsyncImage(url: content.icon.flatMap { URL(string: $0) }) { phase in
                        if let img = phase.image {
                            img.resizable().aspectRatio(contentMode: live ? .fit : .fill)
                        } else {
                            Text(String(content.name.prefix(2)).uppercased())
                                .font(.headline.bold()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(live ? 8 : 0)
                }
                .overlay(alignment: .topLeading) {
                    if user.favs[content.key] != nil { Text("⭐").font(.caption).padding(4) }
                }
                .overlay(alignment: .topTrailing) {
                    if let rating, !live { RatingBadge(value: rating, imdb: isIMDb).scaleEffect(0.85).padding(3) }
                }
                .overlay(alignment: .bottomLeading) {
                    if w?.watched == true { StatusPill(text: "✓ İzlendi", color: .green).padding(4) }
                    else if seriesStarted { StatusPill(text: "▶ İzleniyor", color: .blue).padding(4) }
                }
                .overlay(alignment: .bottom) {
                    if let w, !w.watched, let p = w.progress, p > 0.01 { ProgressLine(progress: p) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(content.name).font(.caption2).lineLimit(2).foregroundStyle(.primary)
        }
        .contentShape(Rectangle())
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(color.opacity(0.9), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// İzleme ilerlemesi (afişin altında ince kırmızı çizgi)
struct ProgressLine: View {
    let progress: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Color.black.opacity(0.5)
                Color.red.frame(width: g.size.width * progress)
            }
        }
        .frame(height: 3)
    }
}

@ViewBuilder
func checkLabel(_ text: String, _ on: Bool) -> some View {
    if on { Label(text, systemImage: "checkmark") } else { Text(text) }
}

// MARK: - Şifre sorusu (4 veya 6 hane)

struct PinRequest: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var verify = true
    var onOK: (String) -> Void
}

struct PinPromptModifier: ViewModifier {
    @Binding var request: PinRequest?
    @State private var text = ""

    func body(content: Self.Content) -> some View {
        content.alert(request?.title ?? "", isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }), presenting: request) { r in
            SecureField("4 veya 6 haneli şifre", text: $text).keyboardType(.numberPad)
            Button("Tamam") {
                let pin = text
                text = ""
                let ok = Locks.valid(pin) && (!r.verify || Locks.check(pin))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if ok { r.onOK(pin) }
                    else {
                        request = PinRequest(title: r.title,
                                             message: Locks.valid(pin) ? "Şifre yanlış, tekrar deneyin." : "Şifre 4 veya 6 haneli rakam olmalı.",
                                             verify: r.verify, onOK: r.onOK)
                    }
                }
            }
            Button("Vazgeç", role: .cancel) { text = "" }
        } message: { r in Text(r.message) }
    }
}

extension View {
    func pinPrompt(_ request: Binding<PinRequest?>) -> some View { modifier(PinPromptModifier(request: request)) }
}

/// MKV/AVI gibi iOS'un açamadığı formatlar için VLC uygulamasına gönder
func openInVLC(_ url: URL) {
    let enc = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    if let vlc = URL(string: "vlc-x-callback://x-callback-url/stream?url=\(enc)") {
        UIApplication.shared.open(vlc)
    }
}
