// Kare alma (canlı ve kayıt): oynatıcının çözdüğü tam çözünürlüklü kare alınır, ekrandaki
// orana getirilir (kare olmayan pikseller) ve galeriye PNG olarak kaydedilir.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:gal/gal.dart';
import 'package:media_kit/media_kit.dart';

/// Kareyi galeriye kaydeder. [ad] uzantısız dosya adı.
Future<void> kareKaydet(Player p, double oran, String ad) async {
  final ham = await p.screenshot(format: 'image/png');
  if (ham == null) throw Exception('görüntü yok');
  final png = await oranaGetir(ham, oran);
  if (!await Gal.hasPermission(toAlbum: true)) await Gal.requestPermission(toAlbum: true);
  await Gal.putImageBytes(png, name: ad, album: 'Güvenlik Kamerası');
}

/// Kareyi ekrandaki orana getirir (yükseklik korunur, genişlik ölçeklenir). PNG döndürür.
Future<Uint8List> oranaGetir(Uint8List png, double oran) async {
  final kod = await ui.instantiateImageCodec(png);
  final img = (await kod.getNextFrame()).image;
  final w = (img.height * oran).round();
  if ((w - img.width).abs() < 4) return png;
  final kayit = ui.PictureRecorder();
  ui.Canvas(kayit).drawImageRect(
    img,
    ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, w.toDouble(), img.height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final yeni = await kayit.endRecording().toImage(w, img.height);
  final veri = await yeni.toByteData(format: ui.ImageByteFormat.png);
  return veri!.buffer.asUint8List();
}

/// Dosya adı için kamera adı + zaman (ör. Channel1_20261202_002725).
String kareAdi(String kamera, DateTime t) {
  String f(int n) => n.toString().padLeft(2, '0');
  final temiz = kamera.replaceAll(RegExp(r'[^\w\-]+'), '_');
  return '${temiz}_${t.year}${f(t.month)}${f(t.day)}_${f(t.hour)}${f(t.minute)}${f(t.second)}';
}
