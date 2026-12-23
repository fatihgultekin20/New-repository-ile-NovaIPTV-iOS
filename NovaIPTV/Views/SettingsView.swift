import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ratings: RatingService
    @State private var key = Settings.omdbKey
    @State private var sort = Settings.defaultSort
    @State private var fmt = Settings.liveFormat
    @State private var qMode = Settings.qualityMode
    @State private var allowed = Settings.qualityAllowed
    @State private var bufferHigh = Settings.bufferHigh
    @State private var engine = Settings.engine
    @State private var poster = Settings.posterSize
    @State private var autoAdult = Settings.autoAdult
    @State private var hasPin = Locks.hasPin()
    @State private var pinRequest: PinRequest?
    @State private var showLocks = false
    @State private var msg: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("OMDb API anahtarı", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Link("Ücretsiz anahtar al (omdbapi.com)", destination: URL(string: "https://www.omdbapi.com/apikey.aspx")!)
                } header: { Text("IMDb puanları") } footer: {
                    Text("Gerçek IMDb puanları OMDb API ile alınır (ücretsiz: günde 1000 sorgu). Anahtar yoksa sağlayıcının (TMDB) puanı kullanılır.")
                }

                Section("Afiş boyutu") {
                    Picker("Afiş boyutu", selection: $poster) {
                        Text("Küçük").tag("S"); Text("Orta").tag("M"); Text("Büyük").tag("L")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Varsayılan sıralama") {
                    Picker("Sıralama", selection: $sort) { ForEach(SortOption.allCases) { Text($0.label).tag($0) } }
                }

                Section {
                    Picker("Kalite modu", selection: $qMode) {
                        Text("Otomatik (internete göre)").tag("auto")
                        ForEach(Quality.selectable, id: \.self) { Text("Her zaman \($0.label)").tag($0.rawValue) }
                    }
                    ForEach(Quality.selectable, id: \.self) { q in
                        Toggle("Otomatikte \(q.label) kullan", isOn: Binding(
                            get: { allowed.contains(q) },
                            set: { on in if on { allowed.insert(q) } else if allowed.count > 1 { allowed.remove(q) } }))
                    }
                    Toggle("Yüksek tampon (yavaş internette daha az donar)", isOn: $bufferHigh)
                } header: { Text("Görüntü kalitesi") } footer: {
                    Text("Sağlayıcınız aynı kanalı/filmi birden fazla kalitede veriyorsa (ör. \"ATV 4K\", \"ATV FHD\", \"ATV HD\", \"ATV SD\") uygulama bunları gruplar. Otomatik modda en iyi kaliteyle başlar; görüntü takılırsa bir alt kaliteye geçer, bağlantı düzelince yükseltir. Tek kalitedeki yayınlarda yüksek tampon donmaları azaltır.")
                }

                Section {
                    Picker("Oynatıcı", selection: $engine) {
                        Text("Otomatik").tag("auto")
                        Text("Hep VLC").tag("vlc")
                        Text("Hep iOS oynatıcısı").tag("native")
                    }
                } header: { Text("Oynatıcı motoru") } footer: {
                    Text("Otomatik: filmler ve diziler VLC ile (her formatta ileri-geri sarma), canlı yayınlar iOS oynatıcısıyla.")
                }

                Section {
                    Picker("Format", selection: $fmt) {
                        Text("HLS (m3u8) – önerilen").tag("m3u8")
                        Text("MPEG-TS").tag("ts")
                    }
                } header: { Text("Canlı yayın formatı") }

                Section {
                    Toggle("Yetişkin (+18) her zaman şifreli", isOn: Binding(
                        get: { autoAdult },
                        set: { on in
                            if on || !Locks.hasPin() { autoAdult = on; Settings.autoAdult = on }
                            else {
                                pinRequest = PinRequest(title: "Şifre gerekli", message: "Bu ayarı kapatmak için şifrenizi girin.") { _ in
                                    autoAdult = false; Settings.autoAdult = false
                                }
                            }
                        }))
                    Button(hasPin ? "Şifreyi değiştir" : "Şifre belirle") { startSetPin() }
                    if hasPin {
                        Button("Kilitli kategorileri yönet") {
                            pinRequest = PinRequest(title: "Şifre gerekli", message: "Kilitleri yönetmek için şifrenizi girin.") { _ in showLocks = true }
                        }
                        Button("Şifreyi kaldır", role: .destructive) {
                            pinRequest = PinRequest(title: "Şifreyi kaldır", message: "Tüm kilitler devre dışı kalır. Mevcut şifrenizi girin.") { _ in
                                Locks.removePin(); hasPin = false; msg = "Şifre kaldırıldı."
                            }
                        }
                    }
                } header: { Text("Kategori şifresi (ebeveyn kilidi)") } footer: {
                    Text(hasPin ? "Şifre ayarlı. Kategori şeridinde bir kategoriye basılı tutarak da kilitleyebilirsiniz."
                         : "4 veya 6 haneli bir şifre belirledikten sonra istediğiniz kategorileri kilitleyebilirsiniz.")
                }

                Section {
                    Text("Oynatıcıdaki 📷 düğmesi görüntüyü, ⏺ düğmesi izlediğinizi sesiyle birlikte Fotoğraflar uygulamasına kaydeder.")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text("Ekran görüntüsü ve kayıt") }

                Section {
                    Button("IMDb önbelleğini temizle", role: .destructive) { ratings.clear(); msg = "Önbellek temizlendi" }
                    if let msg { Text(msg).foregroundStyle(.secondary) }
                }
                if let a = store.account {
                    Section("Hesap") {
                        Text(a.type == "xtream" ? "\(a.server) (\(a.username))" : "M3U listesi").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showLocks) { LocksView() }
            .pinPrompt($pinRequest)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        Settings.omdbKey = key
                        Settings.defaultSort = sort
                        Settings.liveFormat = fmt
                        Settings.qualityMode = qMode
                        Settings.qualityAllowed = allowed
                        Settings.bufferHigh = bufferHigh
                        Settings.engine = engine
                        Settings.posterSize = poster
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } }
            }
        }
    }

    /// Şifre belirleme: (mevcut) -> yeni -> tekrar
    private func startSetPin() {
        let askNew = {
            pinRequest = PinRequest(title: "Yeni şifre", message: "4 veya 6 haneli bir şifre belirleyin.", verify: false) { first in
                pinRequest = PinRequest(title: "Şifreyi tekrar girin", message: "Onaylamak için aynı şifreyi yazın.", verify: false) { second in
                    if first == second { Locks.setPin(first); hasPin = true; msg = "Şifre kaydedildi." }
                    else { msg = "Şifreler aynı değil, tekrar deneyin." }
                }
            }
        }
        if Locks.hasPin() {
            pinRequest = PinRequest(title: "Mevcut şifre", message: "Değiştirmek için mevcut şifrenizi girin.") { _ in askNew() }
        } else { askNew() }
    }
}

/// Tüm türlerin kategorileri; işaretlenenler şifreyle korunur
struct LocksView: View {
    @State private var type: ContentType = .live
    @State private var cats: [Category]?
    @State private var error: String?
    @State private var version = 0

    var body: some View {
        List {
            Section {
                Picker("Tür", selection: $type) {
                    ForEach(ContentType.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: { Text("İşaretli kategorilere girmek için şifre sorulur. Kilitli kategoriler \"Tümü\" listesinde görünmez.") }

            if let error { Text(error).foregroundStyle(.red) }
            if let cats {
                let adults = cats.filter { isAdultName($0.name) }
                let normal = cats.filter { !isAdultName($0.name) }
                Section {
                    if !adults.isEmpty {
                        let auto = Settings.autoAdult
                        Toggle("🔞 Yetişkin (+18) – \(adults.count) kategori" + (auto ? " (her zaman şifreli)" : ""), isOn: Binding(
                            get: { _ = version; return auto || Locks.isExplicit(type, adultGroup) },
                            set: { Locks.setLocked(type, adultGroup, $0); version += 1 }))
                        .disabled(auto)
                    }
                    ForEach(normal) { c in
                        Toggle(c.name, isOn: Binding(
                            get: { _ = version; return Locks.isExplicit(type, c.id) },
                            set: { Locks.setLocked(type, c.id, $0); version += 1 }))
                    }
                }
            } else if error == nil {
                ProgressView()
            }
        }
        .navigationTitle("Kilitli kategoriler")
        .task(id: type) {
            cats = nil; error = nil
            do { cats = try await AppStore.shared.categories(type).filter { $0.id != allCategory } }
            catch { self.error = error.localizedDescription }
        }
    }
}
