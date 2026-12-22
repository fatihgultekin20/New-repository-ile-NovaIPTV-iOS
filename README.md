# Nova IPTV – Android (Telefon + Android TV) ve iOS

İki ayrı uygulama:
- **NovaIPTV-Android**: tek APK, hem Android telefonda hem Android TV'de (kumanda/D-pad desteği, TV ana ekran banner'ı) çalışır.
- **NovaIPTV-iOS**: iPhone + iPad (SwiftUI, iOS 16+).


## Sürüm 2 – yeni özellikler (PC, Android/TV, iOS)

### Kalite seçici (YouTube gibi)
- Oynatıcıda **⚙ Kalite** düğmesi: **Otomatik**, **4K**, **FHD**, **HD**, **SD**.
- **Otomatik**: en iyi kaliteyle başlar. Görüntü 60 saniyede 3 kez takılırsa ya da 6 saniyeden uzun donarsa bir alt kaliteye geçer (4K → FHD → HD → SD).
  Bağlantı 5 dakika sorunsuz giderse tekrar yükseltir.
- "Otomatikte kullanılacak kaliteler" kutucuklarıyla hangilerinin kullanılacağını kendiniz işaretlersiniz (ör. 4K'yı kapatıp en fazla FHD).
- **Nasıl çalışır:** Sağlayıcılar genelde aynı kanalı ayrı ayrı verir ("ATV 4K", "ATV FHD", "ATV HD", "ATV SD"). Uygulama bunları isimden tanıyıp gruplar.
  HLS yayınında içeride birden fazla kalite varsa onları da listeler.
- **Sınır:** Sağlayıcı bir yayını tek kalitede veriyorsa çözünürlük değiştirilemez. Bu durumda **Ayarlar → Tampon: Yüksek** donmaları azaltır.

### Yetişkin (+18) tek kategori
- İsminde adult / xxx / 18+ / for adults / porn / erotik / yetişkin geçen tüm kategoriler tek bir **🔞 Yetişkin (+18)** grubunda toplanır.
  İçine girince alt kategoriler listelenir.
- Bu içerikler "Tümü" listesinde görünmez.

### Kategori şifresi (4 veya 6 hane)
- **Ayarlar → Kategori şifresi → Şifre belirle.** Varsayılan olarak +18 grubu "her zaman şifreli" olur.
- İstediğiniz kategoriyi kilitlemek için: PC'de kategoriye **sağ tık**, telefonda/TV'de **uzun bas**, iPhone'da **basılı tut**.
  Ya da **Ayarlar → Kilitli kategorileri yönet** (Canlı TV / Filmler / Diziler).
- Kilitli kategorilere girerken şifre sorulur. Doğru girilince uygulama kapanana kadar açık kalır.
  Kilitli kategoriler "Tümü" listesinde ve aramada görünmez. Şifre cihazda şifrelenmiş (SHA-256) olarak saklanır.

### Ekran görüntüsü ve sesli video kaydı
| | Ekran görüntüsü 📷 | Kayıt ⏺ |
|---|---|---|
| **PC** | `C` tuşu → Resimler\Nova IPTV (.png) | `R` tuşu → Videolar\Nova IPTV (.webm, görüntü + ses; canlı ve film) |
| **Android / TV** | Galeri → Pictures/NovaIPTV | Canlı yayın → Movies/NovaIPTV (.ts, orijinal kalite + ses; VLC/MX Player açar). Film/dizi → **⬇ İndir** (İndirilenler/NovaIPTV) |
| **iPhone / iPad** | Fotoğraflar | Ekran kaydı (ReplayKit) → Fotoğraflar (.mp4, yayının sesiyle) |

- TV kumandasında: **MENÜ** tuşu kalite menüsünü açar, **KAYIT** (veya kırmızı) tuşu kaydı başlatır, yeşil tuş ekran görüntüsü alır.
- Kayıt sırasında otomatik kalite değişimi yapılmaz, çünkü kayıt bölünmesin.
- Kayıtlar yalnızca kişisel kullanım içindir. Sağlayıcınız tek bağlantıya izin veriyorsa Android'deki "İndir" sırasında izleme durabilir.

## Özellikler
- Xtream Codes (sunucu/kullanıcı/şifre) ve M3U liste ile giriş
- Canlı TV, Filmler, Diziler; kategoriler + "Tümü"
- **Her film/dizi kartında puan rozeti**: sarı "IMDb 8.1" = gerçek IMDb puanı, siyah "★ 7.9" = sağlayıcının (TMDB) puanı
- **Sıralama**: Varsayılan, A→Z, Z→A, **Puan ↓ (yüksekten düşüğe)**, Puan ↑, En yeni
- Minimum puan filtresi (5+, 6+, 7+, 8+)
- "IMDb puanlarını getir" butonu: kategorideki tüm içeriklerin IMDb puanını toplu çeker (cihazda saklanır)
- Kategori içi arama, film detayı (konu, oyuncular, yönetmen), dizi sezon/bölüm listesi
- Oynatıcı: Android'de ExoPlayer (TS, m3u8, mp4, mkv), iOS'ta AVPlayer + "VLC ile aç"

## IMDb puanı nasıl çalışıyor?
IMDb'nin ücretsiz resmi API'si yok. Uygulama OMDb API'yi kullanır:
1. https://www.omdbapi.com/apikey.aspx → FREE seçin, e-postanıza anahtar gelir (günde 1000 sorgu).
2. Uygulamada **Ayarlar → OMDb API anahtarı** alanına yapıştırıp kaydedin.
3. Filmler'de bir kategori açıp **IMDb puanlarını getir**'e basın, sonra **Puan ↓** seçin.
Anahtar girmezseniz sağlayıcının gönderdiği puan ile sıralama yine çalışır.

## Android derleme
1. Android Studio'yu (Koala veya daha yeni) kurun.
2. `NovaIPTV-Android` klasörünü **File → Open** ile açın, Gradle senkronizasyonunu bekleyin.
3. **Build → Build APK(s)** → `app/build/outputs/apk/debug/app-debug.apk`
4. Telefona veya Android TV'ye APK'yı yükleyin (TV için "Downloader" uygulaması ya da `adb install app-debug.apk`).
Google Play'e yüklemek için kendi imza anahtarınızı oluşturun (Build → Generate Signed Bundle).

## iOS derleme (Mac + Xcode 15+ gerekir)
1. `brew install xcodegen`
2. `cd NovaIPTV-iOS && xcodegen` → `NovaIPTV.xcodeproj` oluşur.
3. Xcode'da açın, Signing & Capabilities'ten Apple ID'nizi (Team) seçin, iPhone'a çalıştırın.
Not: iPhone'un yerleşik oynatıcısı MKV/AVI açmaz; bu dosyalarda "VLC ile aç" kullanın. Tüm formatların uygulama içinde oynaması için ileride MobileVLCKit eklenebilir.

## Önemli
Bu uygulama yalnızca bir oynatıcıdır; içerik içermez. Kullanıcı kendi yasal IPTV aboneliğinin bilgilerini girer.
Apple App Store, IPTV oynatıcılarını içerik barındırmadığı ve hazır liste sunmadığı sürece kabul eder.
