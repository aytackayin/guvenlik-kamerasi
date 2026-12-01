// Uygulamanın ortak durumu: ayarlar, cihaz bağlantısı ve ekranda görünen durum mesajı.
import 'package:flutter/foundation.dart';

import 'ayarlar.dart';
import 'dahua/cihaz.dart';
import 'guncelleme.dart';
import 'indirme.dart';

enum Baglanti { yok, baglaniyor, bagli, hata }

class Durum extends ChangeNotifier {
  final Ayarlar ayarlar;
  final indirmeler = Indirmeler();
  final guncelleme = Guncelleme();
  /// Kayıtlar tam ekranda oynatıyor mu (ana ekran başlığı ve alt menüyü gizler).
  final kayitTamEkran = ValueNotifier<bool>(false);
  Cihaz? cihaz;
  Baglanti baglanti = Baglanti.yok;
  String mesaj = '';
  Future<void>? _sure;

  Durum(this.ayarlar);

  List<Kanal> get gorunenKanallar {
    final c = cihaz;
    if (c == null) return [];
    return c.kanallar
        .where((k) => (ayarlar.bosKanallariGoster || k.aktif) && !ayarlar.gizliKanallar.contains(k.id))
        .toList();
  }

  Kanal? kanal(int id) {
    for (final k in cihaz?.kanallar ?? <Kanal>[]) {
      if (k.id == id) return k;
    }
    return null;
  }

  Future<void> baglan() => _sure ??= _baglan().whenComplete(() => _sure = null);

  Future<void> _baglan() async {
    cihaz?.kapat();
    cihaz = null;
    if (!ayarlar.cihazTanimli) {
      baglanti = Baglanti.yok;
      mesaj = 'Cihaz bilgilerini Ayarlar\'dan girin.';
      notifyListeners();
      return;
    }
    baglanti = Baglanti.baglaniyor;
    mesaj = 'Cihaza bağlanılıyor…';
    notifyListeners();
    final c = Cihaz(ayarlar.cihaz, durum: (m) {
      mesaj = m;
      notifyListeners();
    });
    try {
      await c.baglan();
      final onceki = ayarlar.aktifKanallar;
      if (onceki != null) {
        // önceki taramanın sonucuyla hemen aç; tarama arka planda yenilenir
        for (final k in c.kanallar) {
          k.aktif = onceki.contains(k.id);
        }
        cihaz = c;
        baglanti = Baglanti.bagli;
        mesaj = 'Bağlı · ${c.modAdi}';
        notifyListeners();
        _taramayiYenile(c);
        return;
      }
      mesaj = 'Kameralar taranıyor…';
      notifyListeners();
      await c.aktifleriBul();
      await _taramayiKaydet(c);
      cihaz = c;
      baglanti = Baglanti.bagli;
      mesaj = 'Bağlı · ${c.modAdi}';
    } catch (e) {
      c.kapat();
      baglanti = Baglanti.hata;
      mesaj = e is CihazHatasi ? e.mesaj : 'Bağlanılamadı: $e';
    }
    notifyListeners();
  }

  Future<void> _taramayiYenile(Cihaz c) async {
    try {
      await c.aktifleriBul();
    } catch (_) {
      return; // eski sonuç geçerli kalır
    }
    if (cihaz != c) return;
    await _taramayiKaydet(c);
    notifyListeners();
  }

  Future<void> _taramayiKaydet(Cihaz c) async {
    ayarlar.aktifKanallar = [for (final k in c.kanallar) if (k.aktif) k.id];
    await ayarlar.kaydet();
  }

  void yenile() => notifyListeners();

  void kes() {
    cihaz?.kapat();
    cihaz = null;
    baglanti = Baglanti.yok;
    mesaj = 'Bağlantı kapalı';
    notifyListeners();
  }
}
