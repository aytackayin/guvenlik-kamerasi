# Güvenlik Kamerası — proje haritası

Dahua XVR/NVR izleme programı. Masaüstü (Windows, Python + web arayüz) ve mobil (Flutter: Android, iOS).

## Masaüstü (`app/`, `web/`)
- `app/main.py` giriş; tek kopya, tray, pencere (Edge/Chrome app modu). `--no-ui` ile yalnız sunucu.
- `app/server.py` aiohttp: `/api/*` uçları ve `/ws/stream` (canlı/kayıt fMP4 akışı). `routes()` içinde.
- `app/dahua.py` `Device`: bağlantı (LAN keşfi `discover`, yoksa P2P), CGI çağrıları (`cgi`), kanallar, kayıt arama (`find_records`, `rec_files`), kullanıcılar, kamera ayarları, `rtsp_url`. `RtspProxy` hızlı oynatma için.
- `app/p2p.py` Dahua Easy4IP P2P + PTCP tüneli (`Tunnel.expose(port)` → 127.0.0.1 yerel port).
- `app/media.py` ffmpeg ile canlı akış (`LiveStream`) ve indirme (`Downloader`, `Job`).
- `app/config.py` ayarlar `%APPDATA%\GuvenlikKamera\ayarlar.json`, şifre DPAPI ile.
- `app/files.py` indirilenler kütüphanesi; `app/updater.py` GitHub güncelleme; `app/tray.py` Win32 tray.
- `web/qr.js` QR (DMSS biçimi base64(gzip(JSON)), `ip`=SN): `qrMetni`/`qrCoz`/`qrDosyadanOku`, Kullanıcılar'da `userQr`, Ayarlar'da `#f-qr`. Kütüphaneler `web/vendor/` (qrcode.js, jsQR.js).
- Tarayıcıda API'siz arayüz önizleme: `.claude/launch.json` → `web-onizleme` (statik sunucu, scratch betiği).
- `web/app.js` ana arayüz (canlı ızgara, kayıt zaman çizelgesi, ayarlar); `cameras.js` kamera ayarları, `library.js` indirilenler, `explorer.js` disk/kayıt listesi, `users.js` kullanıcılar.
- Çalıştırma: `python app/main.py`. Paketleme: `paketleme\derle.bat` (PyInstaller) → `dist\Güvenlik Kamerası`.
- Tarayıcıda deneme: `.claude/launch.json` → `guvenlik` (port 47801).

## Mobil (`mobil/uygulama`, Flutter)
- `lib/dahua/p2p.dart` = `app/p2p.py`'nin Dart karşılığı (`P2PTuneli.ac(port)`).
- `lib/dahua/cihaz.dart` `Cihaz`: LAN keşfi (`yerelAgdaAra`), Digest kimlikli CGI (`cgi`, `_Ozet`), kanallar, `aktifleriBul`, `kayitlariBul`, `rtspAdresi`.
- `lib/dahua/sifre.dart` AES-OFB, PBKDF2, HMAC, MD5/SHA1 yardımcıları.
- `lib/ayarlar.dart` ayarlar (SharedPreferences; şifre flutter_secure_storage) + `Zil` listesi, ntfy sunucu/konu.
- `lib/durum.dart` `Durum` (ChangeNotifier): bağlan/kes, durum mesajı, görünen kanallar.
- `lib/dahua/cihaz.dart` ayrıca: `HizliRtspAraci` (PLAY'e `Rate-Control: no`, RTCP ayıklar; 2×–8× oynatma için), `DigestOzet` (HTTP+RTSP Digest), istekler `_iste` ile sıralı (paralel Digest → 401 ve hesap kilidi riski).
- `lib/dahua/rtsp_indir.dart` `RtspIndirici`: kendi RTSP istemcisi, RTP → H.264/H.265 kareleri (Annex-B) + dizin. libmpv'de muxer YOK (stream-record çalışmaz); MP4'ü Android `Donustur.kt` (MediaMuxer) yazar, `ZilKopru.mp4Yaz`.
- `lib/indirme.dart` `Indirmeler`/`Indirme`: indir → MP4 → galeri (`Gal.putVideo`), ilerleme/iptal. `Durum.indirmeler`.
- `lib/oynatici.dart` RTSP oynatıcı (media_kit/libmpv, düşük gecikme). Yeniden açma yalnız görüntü 12 sn donarsa (mpv "error" logları zararsız çözücü uyarıları). `GoruntuKutusu` dikey kameralarda yüksekliği sınırlar. `boyutGoster` çözünürlük etiketi.
- `lib/ekranlar/`: `canli.dart` ızgara (alt akış) + `BosDurum`, `tek_kamera.dart` (ana akış, yakınlaştırma, kare al → galeri), `kayitlar.dart` (gün/kamera, çizelge; dokunulan an `_oturt` ile kayda oturtulur), `kayit_denetim.dart` (kare geri/ileri, ±3/±10 sn, oynat/duraklat, 1–8× hız, HD/SD; `kayitAdresi`), `indirme_paneli.dart` (Kırp ve indir), `qr_okuyucu.dart` (DMSS paylaşım QR'ı = base64(gzip(JSON)): `ip`=SN, `userName`, `passWord`), `ayarlar_ekrani.dart` (cihaz, kameralar, kapı zili), `zil_ekrani.dart`.
- Tam ekran: `lib/yon.dart`. Kayıtlar sekmesi ve tek kamera telefonla döner; yatayda tam ekran (`Durum.kayitTamEkran` ana ekran çubuklarını gizler). Oynatıcı `GlobalKey` ile dönüşte yeniden bağlanmaz. Atlama önce mpv önbelleğinde (`seek relative+exact`), yoksa yeni akış; oynat/duraklat korunur (`Oynatici.baslat`).
- HD/SD kamera başına `Ayarlar.hd(kanal)` / `hdSec` (yalnız canlı; kayıt cihazı alt akışı kaydetmediği için kayıtlar hep ana akış).
- Görüntü oranı: Dahua "N" kiplerinde (ör. 1296×1944) pikseller kare değil. `Kanal.gorunumOrani` (genişlik/yükseklik < 1.2 ise ×2, 4:3/16:9'e oturt), `Ayarlar.gorunum(k)` kamera başına seçimle (Ayarlar → Kameralar). `Oynatici.gorunum` görüntüyü bu orana gerer; `lib/kare.dart` kareyi orana getirip PNG kaydeder; `Donustur.oranYaz` MP4'e `pasp` + `tkhd` genişliği yazar (tkhd genişlik ofseti v0: 84).
- Açılış: kamera taraması (`aktifleriBul`) sonucu `Ayarlar.aktifKanallar`'da saklanır; sonraki açılışta hemen gösterilip arka planda yenilenir.
- Telefonda ayıklama: `adb logcat | grep "mpv "` (oynatıcı logları). uiautomator dökümü Flutter metnini geç günceller; saat vb. için ekran görüntüsüne bak.
- `lib/zil_kopru.dart` ↔ Android `MethodChannel("guvenlik/zil")`.
- Android: `android/app/src/main/kotlin/.../ZilServisi.kt` ön plan servisi; ntfy `/<konu>/json` akışını dinler, zil gelince tam ekran bildirim + `res/raw/zil.wav`. `MainActivity.kt` kanal yöntemleri, kilit ekranı üstünde açılma. `SusturAlici`, `AcilisAlici` (açılışta yeniden başlat).
- Zil akışı: Shelly/HA → `GET <sunucu>/<konu>/publish?message=<zil-id>` → ntfy → ZilServisi → `ZilEkrani` → `TekKameraEkrani(kanal)`.

### Mobil derleme / deneme
- Araçlar `H:\Gelistirme` altında (jdk21, android-sdk, flutter, avd). Proje yolundaki Türkçe harfler gen_snapshot/Kotlin'i bozar (junction da çözmez): proje `H:\Gelistirme\gk`'ya robocopy ile aynalanıp orada derlenir; `TMP` ve `-Djdk.net.unixdomain.tmpdir` basit yola ayarlanmalı (yoksa "Unable to establish loopback connection").
- Sürüm APK: `mobil\derle.bat` → `dist\GuvenlikKamerasi-android.apk`.
- Emülatör: `ANDROID_AVD_HOME=H:\Gelistirme\avd`, AVD adı `Telefon`. Bash'ten adb'ye yol verirken `MSYS_NO_PATHCONV=1` ve `H:/...` yolları kullan.
- Zil testi dışarı göndermeden: host'ta sahte ntfy (node) çalıştırıp uygulamada sunucuyu `http://10.0.2.2:<port>` yap.
- `flutter analyze` (aynalanmış `H:\Gelistirme\gk` içinde).
- Telefona yükleme: `adb -s <seri> install -r <apk>`. Xiaomi/MIUI'de Geliştirici seçenekleri → "USB üzerinden yükle" açık olmalı.
