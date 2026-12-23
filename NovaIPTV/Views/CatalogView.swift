import SwiftUI

@MainActor
final class CatalogVM: ObservableObject {
    let type: ContentType
    @Published var categories: [Category] = []
    @Published var selected: Category?
    @Published var items: [Content] = []
    @Published var loading = true
    @Published var error: String?
    @Published var sort: SortOption
    @Published var query = ""
    @Published var minRating = 0
    @Published var progress: (Int, Int)?
    @Published var group: Category?
    @Published var pinRequest: PinRequest?
    @Published var lockVersion = 0
    private(set) var rawCats: [Category] = []
    private var itemsVersion = 0
    private var loadTask: Task<Void, Never>?

    init(type: ContentType) {
        self.type = type
        let s = Settings.defaultSort
        sort = (type == .live && !s.forLive) ? .def : s
    }

    func rating(_ c: Content, _ imdb: [String: Double]) -> Double? { imdb[c.key] ?? c.providerRating }

    /// Kategori şeridinde gösterilecekler (grup açıksa çocukları)
    var shownCats: [Category] {
        if let g = group { return [Category(id: backId, name: "← Tüm kategoriler")] + g.children }
        return categories
    }

    /// "Tümü" listesinde gizlenecekler: yetişkin + şifresi girilmemiş kilitliler
    func hiddenIds() -> Set<String> {
        Set(rawCats.filter { $0.id != allCategory && $0.id != favCategory && $0.id != recentCategory && ($0.adult || Locks.needsPin(type, $0)) }.map(\.id))
    }

    func lockIcon(_ c: Category) -> String {
        guard Locks.isLocked(type, c) else { return "" }
        return Locks.isOpen(type, c) ? "🔓 " : "🔒 "
    }

    func open(_ c: Category) {
        if c.id == backId { group = nil; return }
        if Locks.needsPin(type, c) {
            pinRequest = PinRequest(title: "🔒 Şifreli kategori", message: "“\(c.name)” için şifrenizi girin.") { [weak self] _ in
                guard let self else { return }
                Locks.unlocked.insert(Locks.key(self.type, c.id))
                self.lockVersion += 1
                self.proceed(c)
            }
            return
        }
        proceed(c)
    }
    private func proceed(_ c: Category) { if c.group { group = c } else { select(c) } }

    func toggleLock(_ c: Category) {
        guard ![allCategory, backId, favCategory, recentCategory].contains(c.id) else { return }
        guard Locks.hasPin() else { error = "Önce Ayarlar > Kategori şifresi bölümünden şifre belirleyin."; return }
        let on = !Locks.isExplicit(type, c.id)
        if !on && c.adult && Settings.autoAdult { error = "Yetişkin kategorisi \"her zaman şifreli\". Kapatmak için Ayarlar'ı kullanın."; return }
        pinRequest = PinRequest(title: "Şifre gerekli", message: "Kilit ayarını değiştirmek için şifrenizi girin.") { [weak self] _ in
            guard let self else { return }
            Locks.setLocked(self.type, c.id, on)
            self.lockVersion += 1
            self.error = on ? "“\(c.name)” şifrelendi." : "“\(c.name)” kilidi kaldırıldı."
        }
    }

    private var memoKey = ""
    private var memo: [Content] = []

    /// Görünen liste: yalnızca filtre/sıralama/veri değişince yeniden hesaplanır (hızlı kaydırma için)
    func visible(_ imdb: [String: Double], favCount: Int = 0) -> [Content] {
        let key = "\(selected?.id ?? "")|\(items.count)|\(itemsVersion)|\(sort.rawValue)|\(query)|\(minRating)|\(imdb.count)|\(favCount)|\(lockVersion)"
        if key == memoKey { return memo }
        var list = selected?.id == favCategory ? UserStore.shared.favList(type) : items
        if selected?.id == allCategory {
            let h = hiddenIds()
            if !h.isEmpty { list = list.filter { !h.contains($0.categoryId ?? "") } }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased(with: trLocale)
        if !q.isEmpty { list = list.filter { $0.lname.contains(q) } }
        if minRating > 0 { list = list.filter { (rating($0, imdb) ?? 0) >= Double(minRating) } }
        memo = Sorter.apply(list, sort) { rating($0, imdb) }
        memoKey = key
        return memo
    }

    /// Uzun basınca: favorilere ekle / çıkar
    func toggleFav(_ c: Content) {
        let add = UserStore.shared.toggleFav(c)
        error = add ? "⭐ “\(c.name)” favorilere eklendi" : "“\(c.name)” favorilerden çıkarıldı"
    }

    func start() async {
        guard categories.isEmpty else { return }
        do {
            let raw = try await AppStore.shared.categories(type).map { c -> Category in
                var x = c; x.adult = c.id != allCategory && isAdultName(c.name); return x
            }
            rawCats = raw
            let adults = raw.filter(\.adult)
            categories = [Category(id: favCategory, name: "⭐ Favoriler")]
                + (type != .live ? [Category(id: recentCategory, name: "🆕 Son Eklenenler")] : [])
                + raw.filter { !$0.adult }
            if !adults.isEmpty {
                categories.append(Category(id: adultGroup, name: "🔞 Yetişkin (+18) (\(adults.count))", adult: true, group: true, children: adults))
            }
            // Şifresiz ilk gerçek kategori açılır
            if let c = categories.first(where: { ![allCategory, favCategory, recentCategory].contains($0.id) && !$0.group && !Locks.needsPin(type, $0) }) ?? categories.first { select(c) }
            else { loading = false }
            // Canlı TV'de kalite kopyaları için tüm liste arka planda
            if type == .live { _ = try? await AppStore.shared.items(.live, allCategory) }
        } catch {
            self.error = error.localizedDescription
            loading = false
        }
    }

    func select(_ c: Category) {
        selected = c
        loadTask?.cancel()
        loading = true; error = nil
        if c.id == favCategory { items = []; itemsVersion += 1; loading = false; return }
        loadTask = Task {
            do {
                let r = c.id == recentCategory
                    ? try await AppStore.shared.recent(type, hidden: hiddenIds())
                    : try await AppStore.shared.items(type, c.id)
                if !Task.isCancelled { items = r; itemsVersion += 1; loading = false }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; loading = false }
            }
        }
    }

    func enrich(_ list: [Content]) {
        let rs = RatingService.shared
        guard rs.hasKey else { error = "IMDb puanları için Ayarlar'dan ücretsiz OMDb API anahtarı girin."; return }
        guard progress == nil else { return }
        progress = (0, 0)
        Task {
            await rs.enrich(list) { d, t in self.progress = (d, t) }
            progress = nil
            if let e = rs.lastError { error = "OMDb: \(e)" }
        }
    }
}

struct CatalogView: View {
    let type: ContentType
    @StateObject private var vm: CatalogVM
    @EnvironmentObject var ratings: RatingService
    @State private var playItem: PlayItem?

    init(type: ContentType) {
        self.type = type
        _vm = StateObject(wrappedValue: CatalogVM(type: type))
    }

    @EnvironmentObject var user: UserStore

    private var minWidth: CGFloat {
        switch Settings.posterSize {
        case "L": return type == .live ? 140 : 115
        case "M": return type == .live ? 115 : 95
        default: return type == .live ? 95 : 78
        }
    }

    var body: some View {
        let list = vm.visible(ratings.ratings, favCount: user.favs.count)
        VStack(spacing: 0) {
            categoryBar
            if type != .live { filterBar(list) }
            if vm.loading { ProgressView().padding(8) }
            if let e = vm.error { Text(e).font(.footnote).foregroundStyle(.red).padding(.horizontal) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 10)], spacing: 12) {
                    ForEach(list) { c in
                        let card = PosterCard(content: c, rating: vm.rating(c, ratings.ratings), isIMDb: ratings.ratings[c.key] != nil)
                            .contextMenu {
                                Button { vm.toggleFav(c) } label: {
                                    Label(user.isFav(c) ? "Favorilerden çıkar" : "Favorilere ekle", systemImage: user.isFav(c) ? "star.slash" : "star")
                                }
                            }
                        if type == .live {
                            Button {
                                // Kategorideki tüm kanallar sıraya konur: kaydırarak kanal değiştirme
                                let idx = list.firstIndex(where: { $0.key == c.key }) ?? 0
                                playItem = PlayItem(items: list.map { QueueItem(title: $0.name, live: true, content: $0) },
                                                    index: idx, hidden: vm.hiddenIds())
                            } label: { card }.buttonStyle(.plain)
                        } else {
                            NavigationLink(value: c) { card }.buttonStyle(.plain)
                                .simultaneousGesture(TapGesture().onEnded { AppStore.shared.lastList = list })
                        }
                    }
                }
                .padding(12)
                if !vm.loading && list.isEmpty {
                    Text(vm.selected?.id == favCategory ? "Henüz favori yok.\nBir afişe basılı tutup \"Favorilere ekle\" deyin." : "İçerik bulunamadı")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.top, 40)
                }
            }
        }
        .navigationTitle(type.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $vm.query, prompt: "Bu kategoride ara")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack {
                    Text("\(list.count)").font(.caption).foregroundStyle(.secondary)
                    if type == .live {
                        Menu {
                            Picker("Sırala", selection: $vm.sort) {
                                ForEach(SortOption.allCases.filter(\.forLive)) { Text($0.label).tag($0) }
                            }
                        } label: { Image(systemName: "arrow.up.arrow.down") }
                    }
                }
            }
        }
        .task { await vm.start() }
        .pinPrompt($vm.pinRequest)
        .onAppear { vm.lockVersion += 1 }
        .fullScreenCover(item: $playItem) { PlayerScreen(item: $0) }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(vm.shownCats) { c in
                    let sel = vm.selected?.id == c.id
                    Button { vm.open(c) } label: {
                        Text(vm.lockIcon(c) + c.name).font(.subheadline.weight(sel ? .bold : .regular)).lineLimit(1)
                            .foregroundStyle(c.group ? Color(red: 1, green: 0.7, blue: 0.75) : c.id == backId ? .secondary : .primary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(sel ? Color.accentColor : Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if c.id != allCategory && c.id != backId {
                            Button { vm.toggleLock(c) } label: {
                                Label(Locks.isExplicit(type, c.id) ? "Kilidi kaldır" : "Şifreyle kilitle",
                                      systemImage: Locks.isExplicit(type, c.id) ? "lock.open" : "lock")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
    }

    private func filterBar(_ list: [Content]) -> some View {
        HStack(spacing: 10) {
            // Sıralama: Varsayılan, A-Z, Z-A, Puan ↓, Puan ↑, En yeni
            Menu {
                Picker("Sırala", selection: $vm.sort) {
                    ForEach(SortOption.allCases) { Text($0.label).tag($0) }
                }
            } label: {
                Label(vm.sort.label, systemImage: "arrow.up.arrow.down")
                    .font(.subheadline).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            Menu {
                Picker("Minimum puan", selection: $vm.minRating) {
                    Text("Tüm puanlar").tag(0)
                    ForEach([5, 6, 7, 8], id: \.self) { Text("\($0)+ puan").tag($0) }
                }
            } label: {
                Label(vm.minRating == 0 ? "Puan" : "\(vm.minRating)+", systemImage: "star")
                    .font(.subheadline).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            Spacer()
            Button { vm.enrich(list) } label: {
                if let p = vm.progress {
                    Text("IMDb \(p.0)/\(p.1)").font(.subheadline.monospacedDigit())
                } else {
                    Label("IMDb", systemImage: "arrow.clockwise").font(.subheadline.bold())
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(imdbYellow.opacity(0.9), in: Capsule())
            .foregroundStyle(.black)
        }
        .padding(.horizontal).padding(.bottom, 6)
    }
}
