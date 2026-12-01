// Tam ekran: canlı ve kayıt ekranlarında aynı davranış. Telefon yan çevrilince görüntü tam ekran
// olur; düğme de ekranı yan çevirir. Çıkış düğmesi dik konuma döndürür, kısa süre sonra yine
// döndürmeye izin verir (telefon dik tutulduğu için geri dönmez).
import 'dart:async';

import 'package:flutter/services.dart';

Timer? _serbest;

/// Görüntü ekranlarında telefonun dönmesine izin ver.
void donmeyeIzinVer() {
  _serbest?.cancel();
  SystemChrome.setPreferredOrientations([]);
}

/// Diğer ekranlar dik kalır.
void dikKal() {
  _serbest?.cancel();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
}

void tamEkranaGec() {
  _serbest?.cancel();
  SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
}

void tamEkrandanCik() {
  _serbest?.cancel();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  _serbest = Timer(const Duration(seconds: 3), () => SystemChrome.setPreferredOrientations([]));
}

/// Yatayda sistem çubuklarını gizle, dikte göster.
void sistemCubuklari(bool yatay) =>
    SystemChrome.setEnabledSystemUIMode(yatay ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
