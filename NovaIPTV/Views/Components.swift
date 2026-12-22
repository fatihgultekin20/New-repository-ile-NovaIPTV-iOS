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

    var body: some View {
        let live = content.type == .live
        VStack(alignment: .leading, spacing: 6) {
            Color(white: 0.12)
                .aspectRatio(live ? 1.4 : 2.0 / 3.0, contentMode: .fit)
                .overlay {
                    AsyncImage(url: content.icon.flatMap { URL(string: $0) }) { phase in
                        if let img = phase.image {
                            img.resizable().aspectRatio(contentMode: live ? .fit : .fill)
                        } else {
                            Text(String(content.name.prefix(2)).uppercased())
                                .font(.title2.bold()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(live ? 10 : 0)
                }
                .overlay(alignment: .topTrailing) {
                    if let rating, !live { RatingBadge(value: rating, imdb: isIMDb).padding(6) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(content.name).font(.caption).lineLimit(2).foregroundStyle(.primary)
        }
        .contentShape(Rectangle())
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
