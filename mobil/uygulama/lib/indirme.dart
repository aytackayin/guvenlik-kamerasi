// Kayıttan bir aralığı MP4 olarak indirir ve galeriye kaydeder.
//
// Telefondaki libmpv'de dosya yazıcı yok; bu yüzden kaydı kendi RTSP istemcimiz
// (dahua/rtsp_indir.dart) ağın izin verdiği hızda alır, kareleri ham olarak diske yazar,
// Android'in MediaMuxer'ı da yeniden kodlamadan MP4 yapar (Donustur.kt).
// Ses alınmaz: Dahua sesi çoğunlukla G.711'dir ve MP4'e konamaz.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import 'dahua/cihaz.dart';
import 'dahua/rtsp_indir.dart';
import 'zil_kopru.dart';

enum IndirmeDurumu { suruyor, bitti, hata, iptal }

class Indirme extends ChangeNotifier {
  final String ad;
  final Kanal kanal;
  final DateTime bas, son;
  final double gorunum; // ekrandaki en/boy oranı (4:3 / 16:9)
  IndirmeDurumu durum = IndirmeDurumu.suruyor;
  double oran = 0; // 0..1
  String mesaj = 'Hazırlanıyor…';
  RtspIndirici? _indirici;

  Indirme(this.ad, this.kanal, this.bas, this.son, this.gorunum);

  Future<void> baslat(Cihaz c) async {
    final klasor = await getTemporaryDirectory();
    final ham = File('${klasor.path}/$ad.ham');
    final mp4 = File('${klasor.path}/$ad.mp4');
    Future<void> temizle() async {
      for (final f in [ham, mp4]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }

    try {
      await temizle();
      mesaj = 'Cihaza bağlanılıyor…';
      notifyListeners();
      final i = _indirici = RtspIndirici(c, kanal.id, bas, son, (o) {
        oran = o;
        mesaj = '%${(o * 100).round()} indirildi';
        notifyListeners();
      });
      final kayit = await i.indir(ham.path);
      if (i.iptal) {
        durum = IndirmeDurumu.iptal;
        mesaj = 'İptal edildi';
        return;
      }
      mesaj = 'MP4 hazırlanıyor…';
      notifyListeners();
      final hata = await ZilKopru.mp4Yaz(
        akis: kayit.akisYolu,
        cikti: mp4.path,
        kodek: kayit.kodek,
        parametreler: kayit.parametreler,
        kareler: Int64List.fromList([for (final k in kayit.kareler) ...k]),
        genislik: kanal.genislik ?? 1920,
        yukseklik: kanal.yukseklik ?? 1080,
        // kare olmayan pikselli ("N" kipi) kayıtlar galeride doğru oranda görünsün
        ekranGenisligi: (((kanal.yukseklik ?? 1080) * gorunum) / 2).round() * 2,
      );
      if (hata != null) throw Exception('MP4 yazılamadı ($hata)');
      mesaj = 'Galeriye kaydediliyor…';
      notifyListeners();
      if (!await Gal.hasPermission(toAlbum: true)) await Gal.requestPermission(toAlbum: true);
      await Gal.putVideo(mp4.path, album: 'Güvenlik Kamerası');
      durum = IndirmeDurumu.bitti;
      oran = 1;
      mesaj = 'Galeriye kaydedildi';
    } catch (e) {
      durum = _indirici?.iptal == true ? IndirmeDurumu.iptal : IndirmeDurumu.hata;
      mesaj = durum == IndirmeDurumu.iptal
          ? 'İptal edildi'
          : 'İndirilemedi: ${e is CihazHatasi ? e.mesaj : e.toString().replaceFirst('Exception: ', '')}';
    } finally {
      await temizle();
      notifyListeners();
    }
  }

  void iptal() {
    _indirici?.iptal = true;
    mesaj = 'İptal ediliyor…';
    notifyListeners();
  }
}

/// Süren ve biten indirmeler (uygulama açık kaldıkça sayfa değişse de sürer).
class Indirmeler extends ChangeNotifier {
  final liste = <Indirme>[];

  Indirme baslat(Cihaz c, Kanal kanal, DateTime bas, DateTime son, double gorunum) {
    String f(int n) => n.toString().padLeft(2, '0');
    final temiz = kanal.ad.replaceAll(RegExp(r'[^\w\-]+'), '_');
    final ad = '${temiz}_${bas.year}${f(bas.month)}${f(bas.day)}_${f(bas.hour)}${f(bas.minute)}${f(bas.second)}';
    final i = Indirme(ad, kanal, bas, son, gorunum);
    liste.insert(0, i);
    i.addListener(notifyListeners);
    i.baslat(c);
    notifyListeners();
    return i;
  }

  void temizle() {
    liste.removeWhere((i) => i.durum != IndirmeDurumu.suruyor);
    notifyListeners();
  }
}
