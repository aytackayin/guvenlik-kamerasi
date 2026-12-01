// Uygulama içi güncelleme: GitHub sürümlerinden (releases) yeni Android sürümünü bulur,
// telefonun mimarisine uygun APK'yi indirir ve sistem kurucusunu açar.
//
// Mobil sürümler "android-v1.2.3" etiketiyle ve "latest" işaretlenmeden yayınlanır: masaüstü
// programın güncelleyicisi releases/latest'e baktığı için mobil sürümleri kendi sürümü sanmasın.
// APK adları: GuvenlikKamerasi-<sürüm>-android-<mimari>.apk (mimari: arm64-v8a, armeabi-v7a, x86_64).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'zil_kopru.dart';

const depo = 'aytackayin/guvenlik-kamerasi';
const _etiketOnEki = 'android-v';

enum GuncellemeDurumu { bos, denetleniyor, guncel, var_, indiriliyor, kuruluyor, hata }

class Guncelleme extends ChangeNotifier {
  GuncellemeDurumu durum = GuncellemeDurumu.bos;
  String surum = ''; // kurulu sürüm
  String? yeniSurum, notlar, mesaj;
  double oran = 0;
  String? _apkAdresi;
  int _apkBoyut = 0;

  Future<void> surumuOku() async {
    surum = (await PackageInfo.fromPlatform()).version;
    notifyListeners();
  }

  /// [sessiz]: açılışta arka planda denetlerken hata gösterme.
  Future<void> denetle({bool sessiz = false}) async {
    if (durum == GuncellemeDurumu.denetleniyor || durum == GuncellemeDurumu.indiriliyor) return;
    durum = GuncellemeDurumu.denetleniyor;
    mesaj = null;
    notifyListeners();
    try {
      if (surum.isEmpty) await surumuOku();
      final r = await http
          .get(Uri.parse('https://api.github.com/repos/$depo/releases?per_page=30'),
              headers: {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw Exception('GitHub yanıt vermedi (${r.statusCode})');
      final liste = (jsonDecode(r.body) as List).cast<Map<String, dynamic>>();
      final mimariler = await ZilKopru.mimariler();
      Map<String, dynamic>? sec;
      for (final rel in liste) {
        final etiket = '${rel['tag_name']}';
        if (rel['draft'] == true || rel['prerelease'] == true || !etiket.startsWith(_etiketOnEki)) continue;
        if (sec == null || _karsilastir(etiket.substring(_etiketOnEki.length), '${sec['tag_name']}'.substring(_etiketOnEki.length)) > 0) {
          sec = rel;
        }
      }
      if (sec == null || _karsilastir('${sec['tag_name']}'.substring(_etiketOnEki.length), surum) <= 0) {
        durum = GuncellemeDurumu.guncel;
        mesaj = 'Uygulama güncel';
        notifyListeners();
        return;
      }
      // telefonun desteklediği ilk mimariye uygun APK, yoksa tek (evrensel) APK
      final varliklar = (sec['assets'] as List).cast<Map<String, dynamic>>().where((a) => '${a['name']}'.endsWith('.apk')).toList();
      Map<String, dynamic>? apk;
      for (final m in mimariler) {
        apk = varliklar.where((a) => '${a['name']}'.contains('-$m.apk')).firstOrNull;
        if (apk != null) break;
      }
      apk ??= varliklar.where((a) => !RegExp(r'-(arm64-v8a|armeabi-v7a|x86_64|x86)\.apk$').hasMatch('${a['name']}')).firstOrNull;
      if (apk == null) throw Exception('Bu telefona uygun dosya bulunamadı');
      _apkAdresi = '${apk['browser_download_url']}';
      _apkBoyut = (apk['size'] as num?)?.toInt() ?? 0;
      yeniSurum = '${sec['tag_name']}'.substring(_etiketOnEki.length);
      notlar = (sec['body'] as String?)?.trim();
      durum = GuncellemeDurumu.var_;
      mesaj = 'Yeni sürüm var: $yeniSurum';
    } catch (e) {
      durum = sessiz ? GuncellemeDurumu.bos : GuncellemeDurumu.hata;
      mesaj = 'Denetlenemedi: ${e.toString().replaceFirst('Exception: ', '')}';
    }
    notifyListeners();
  }

  int get boyutMb => (_apkBoyut / 1024 / 1024).round();

  Future<void> indirVeKur() async {
    final adres = _apkAdresi;
    if (adres == null) return;
    durum = GuncellemeDurumu.indiriliyor;
    oran = 0;
    mesaj = 'İndiriliyor…';
    notifyListeners();
    final klasor = Directory('${(await getTemporaryDirectory()).path}/guncelleme');
    final dosya = File('${klasor.path}/GuvenlikKamerasi-$yeniSurum.apk');
    try {
      await klasor.create(recursive: true);
      for (final f in klasor.listSync()) {
        f.deleteSync(); // eski indirmeler
      }
      final istemci = http.Client();
      try {
        final yanit = await istemci.send(http.Request('GET', Uri.parse(adres)));
        if (yanit.statusCode != 200) throw Exception('İndirme başarısız (${yanit.statusCode})');
        final toplam = yanit.contentLength ?? _apkBoyut;
        final yaz = dosya.openWrite();
        var alinan = 0;
        await for (final parca in yanit.stream) {
          yaz.add(parca);
          alinan += parca.length;
          if (toplam > 0) {
            oran = alinan / toplam;
            mesaj = '%${(oran * 100).round()} indirildi';
            notifyListeners();
          }
        }
        await yaz.close();
      } finally {
        istemci.close();
      }
      await kur(dosya.path);
    } catch (e) {
      durum = GuncellemeDurumu.hata;
      mesaj = 'Güncellenemedi: ${e.toString().replaceFirst('Exception: ', '')}';
      notifyListeners();
    }
  }

  /// Sistem kurucusunu açar. İzin yoksa önce izin ekranı açılır; kullanıcı dönünce tekrar denenebilir.
  Future<void> kur([String? yol]) async {
    final klasor = Directory('${(await getTemporaryDirectory()).path}/guncelleme');
    final f = yol ?? klasor.listSync().whereType<File>().where((f) => f.path.endsWith('.apk')).firstOrNull?.path;
    if (f == null) return;
    final sonuc = await ZilKopru.apkKur(f);
    if (sonuc == 'izin') {
      durum = GuncellemeDurumu.kuruluyor;
      mesaj = 'Açılan ekranda "Bu kaynaktan izin ver"i açıp geri dönün, sonra "Kur"a basın';
    } else {
      durum = GuncellemeDurumu.kuruluyor;
      mesaj = 'Kurulum ekranında "Güncelle"ye basın';
    }
    notifyListeners();
  }
}

/// "1.2.10" > "1.2.9" gibi sayısal karşılaştırma.
int _karsilastir(String a, String b) {
  final x = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final y = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}
