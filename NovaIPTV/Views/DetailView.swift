import SwiftUI

struct DetailView: View {
    let content: Content
    @EnvironmentObject var ratings: RatingService
    @EnvironmentObject var user: UserStore
    @State private var detail: Detail?
    @State private var error: String?
    @State private var season = 0
    @State private var playItem: PlayItem?

    private var canPlay: Bool { content.type == .movie || content.directURL != nil }
    private var movieURL: URL? { AppStore.shared.playURL(content, ext: detail?.ext) }
    private var riskyFormat: Bool {
        let e = (detail?.ext ?? content.ext ?? "").lowercased()
        return ["mkv", "avi", "flv", "wmv"].contains(e)
    }

    var body: some View {
        let seasons = detail?.seasons ?? [:]
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    Color(white: 0.12).frame(width: 130, height: 195)
                        .overlay {
                            AsyncImage(url: (detail?.poster ?? content.icon).flatMap { URL(string: $0) }) {
                                $0.resizable().scaledToFill()
                            } placeholder: { Color.clear }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 10) {
                        Text(content.name).font(.title3.bold())
                        HStack(spacing: 8) {
                            if let r = ratings.ratings[content.key] { RatingBadge(value: r, imdb: true) }
                            else if !ratings.hasKey { Text("IMDb: Ayarlar'dan anahtar girin").font(.caption2).foregroundStyle(.secondary) }
                            if let r = detail?.rating ?? content.providerRating {
                                RatingBadge(value: r, imdb: false)
                                Text("TMDB").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        let meta = [detail?.releaseDate ?? content.year, detail?.genre, detail?.duration].compactMap { $0 }
                        if !meta.isEmpty { Text(meta.joined(separator: " • ")).font(.subheadline).foregroundStyle(.secondary) }

                        if canPlay {
                            Button {
                                // Kategorideki filmler sıraya konur: yukarı/aşağı kaydırarak sonraki/önceki film
                                var list = AppStore.shared.lastList.filter { $0.type == content.type }
                                if !list.contains(where: { $0.key == content.key }) { list = [content] }
                                let dur = parseDuration(detail?.duration)
                                let ext = detail?.ext
                                playItem = PlayItem(items: list.map {
                                    $0.key == content.key ? QueueItem(title: $0.name, live: false, content: $0, ext: ext, durationSec: dur, resumeKey: $0.key)
                                                          : QueueItem(title: $0.name, live: false, content: $0, resumeKey: $0.key)
                                }, index: list.firstIndex(where: { $0.key == content.key }) ?? 0)
                            } label: {
                                let w = user.watch[content.key]
                                Label(w != nil && !(w!.watched) && w!.pos > 30 ? "Devam et" : "İzle", systemImage: "play.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            Button { if let u = movieURL { openInVLC(u) } } label: {
                                Label("VLC ile aç", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            if riskyFormat {
                                Text("Bu dosya formatı iPhone oynatıcısında açılmayabilir, VLC ile açmayı deneyin.")
                                    .font(.caption2).foregroundStyle(.orange)
                            }
                        }
                        Button { user.toggleFav(content) } label: {
                            Label(user.isFav(content) ? "Favorilerde" : "Favorilere ekle", systemImage: user.isFav(content) ? "star.fill" : "star")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        if let w = user.watch[content.key] {
                            if w.watched { StatusPill(text: "✓ İzlendi", color: .green) }
                            else if let p = w.progress { Text("%\(Int(p * 100)) izlendi").font(.caption).foregroundStyle(.secondary) }
                        }
                        if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    }
                }

                if let p = detail?.plot { Text(p).font(.body) }
                if let d = detail?.director { Text("Yönetmen: \(d)").font(.subheadline).foregroundStyle(.secondary) }
                if let c = detail?.cast { Text("Oyuncular: \(c)").font(.subheadline).foregroundStyle(.secondary) }

                if !seasons.isEmpty {
                    Picker("Sezon", selection: $season) {
                        ForEach(seasons.keys.sorted(), id: \.self) { Text("\($0). Sezon").tag($0) }
                    }
                    .pickerStyle(.menu)

                    ForEach(seasons[season] ?? []) { e in
                        Button {
                            // Sezonun bölümleri sıraya konur
                            let eps = seasons[season] ?? []
                            playItem = PlayItem(items: eps.map { x in
                                QueueItem(title: "\(content.name) S\(x.season)B\(x.number) – \(x.title)", live: false,
                                          url: AppStore.shared.episodeURL(x),
                                          resumeKey: UserStore.episodeKey(x.id), seriesKey: content.key)
                            }, index: eps.firstIndex(where: { $0.id == e.id }) ?? 0)
                        } label: { episodeRow(e) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("VLC ile aç") { if let u = AppStore.shared.episodeURL(e) { openInVLC(u) } }
                        }
                    }
                }
            }
            .padding()
        }
        .background {
            AsyncImage(url: (detail?.backdrop ?? detail?.poster ?? content.icon).flatMap { URL(string: $0) }) {
                $0.resizable().scaledToFill()
            } placeholder: { Color.clear }
            .opacity(0.18).ignoresSafeArea()
        }
        .navigationTitle(content.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                detail = try await AppStore.shared.detail(content)
                if let f = detail?.seasons.keys.sorted().first { season = f }
            } catch { self.error = error.localizedDescription }
            await ratings.fetch(content)   // IMDb puanı
        }
        .fullScreenCover(item: $playItem) { PlayerScreen(item: $0) }
    }

    private func episodeRow(_ e: Episode) -> some View {
        HStack(spacing: 12) {
            let w = user.watch[UserStore.episodeKey(e.id)]
            Color.black.frame(width: 110, height: 62)
                .overlay {
                    AsyncImage(url: e.image.flatMap { URL(string: $0) }) { $0.resizable().scaledToFill() }
                        placeholder: { Image(systemName: "play.fill").foregroundStyle(.secondary) }
                }
                .overlay(alignment: .topLeading) { if w?.watched == true { StatusPill(text: "✓", color: .green).padding(3) } }
                .overlay(alignment: .bottom) {
                    if let w, !w.watched, let p = w.progress, p > 0.01 { ProgressLine(progress: p) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text("\(e.number). \(e.title)").font(.subheadline.bold()).lineLimit(2)
                if let p = e.plot { Text(p).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            if let r = e.rating { RatingBadge(value: r, imdb: false) }
        }
        .padding(8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}


/// "01:45:30" -> saniye
func parseDuration(_ s: String?) -> Double {
    guard let s, !s.isEmpty else { return 0 }
    let p = s.split(separator: ":").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    switch p.count {
    case 3: return p[0] * 3600 + p[1] * 60 + p[2]
    case 2: return p[0] * 60 + p[1]
    default: return 0
    }
}
