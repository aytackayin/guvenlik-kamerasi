// Android tarafındaki ZilServisi ile köprü (MethodChannel "guvenlik/zil").
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

class ZilKopru {
  static const _k = MethodChannel('guvenlik/zil');
  static final _gelen = StreamController<String>.broadcast();

  /// Zil bildirimine dokunulduğunda (uygulama açıkken) çalan zilin kimliği.
  static Stream<String> get zilGeldi => _gelen.stream;

  static void baslat() {
    _k.setMethodCallHandler((c) async {
      if (c.method == 'zilGeldi') _gelen.add('${c.arguments}');
    });
  }

  /// Uygulama bir zil bildirimiyle açıldıysa o zilin kimliği.
  static Future<String?> acilisZili() async => _cagir<String>('acilisZili');

  static Future<void> servisiGuncelle() async => _cagir('servisiGuncelle');

  static Future<void> sustur() async => _cagir('sustur');

  /// {bildirim: bool, tamEkran: bool, pil: bool}
  static Future<Map<String, bool>> izinler() async {
    final m = await _cagir<Map>('izinler');
    return {for (final e in (m ?? {}).entries) '${e.key}': e.value == true};
  }

  static Future<void> izinIste(String tur) async => _cagir('izinIste', tur);

  /// Ham H.264/H.265 karelerini yeniden kodlamadan MP4'e yazar (Android MediaMuxer).
  /// Başarılıysa null, değilse hata metni döner.
  static Future<String?> mp4Yaz({
    required String akis,
    required String cikti,
    required String kodek,
    required List<Uint8List> parametreler,
    required Int64List kareler,
    required int genislik,
    required int yukseklik,
    required int ekranGenisligi,
  }) async {
    try {
      return await _k.invokeMethod<String>('mp4Yaz', {
        'akis': akis,
        'cikti': cikti,
        'kodek': kodek,
        'parametreler': parametreler,
        'kareler': kareler,
        'genislik': genislik,
        'yukseklik': yukseklik,
        'ekranGenisligi': ekranGenisligi,
      });
    } on MissingPluginException {
      return 'bu platformda desteklenmiyor';
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    }
  }

  /// Telefonun desteklediği işlemci mimarileri, tercih sırasıyla (ör. arm64-v8a).
  static Future<List<String>> mimariler() async =>
      (await _cagir<List>('mimariler'))?.map((e) => '$e').toList() ?? const ['arm64-v8a'];

  /// Güncelleme APK'sini sistem kurucusuyla açar: 'tamam' ya da izin gerekiyorsa 'izin'.
  static Future<String?> apkKur(String yol) async => _cagir<String>('apkKur', yol);

  static Future<T?> _cagir<T>(String ad, [Object? arg]) async {
    try {
      return await _k.invokeMethod<T>(ad, arg);
    } on MissingPluginException {
      return null; // Android dışı platformlar
    } on PlatformException {
      return null;
    }
  }
}
