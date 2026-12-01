// Uygulama ayarları. Şifre telefonun güvenli deposunda (Android Keystore) tutulur,
// diğerleri SharedPreferences'ta. Zil ayarlarını Android tarafındaki ZilServisi de okur
// (FlutterSharedPreferences dosyası, "flutter." önekli anahtarlar).
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dahua/cihaz.dart';
import 'dahua/sifre.dart';

class Zil {
  String id; // Shelly'nin gönderdiği kimlik (ör. on-kapi)
  String ad; // ekranda görünen ad (ör. Ön kapı)
  int kanal; // açılacak kamera
  Zil(this.id, this.ad, this.kanal);

  Map<String, dynamic> toJson() => {'id': id, 'ad': ad, 'kanal': kanal};
  static Zil fromJson(Map<String, dynamic> j) => Zil('${j['id']}', '${j['ad']}', (j['kanal'] as num).toInt());
}

class Ayarlar {
  static const _guvenli = FlutterSecureStorage();
  late SharedPreferences _p;

  String sn = '', kullanici = 'admin', sifre = '', mod = 'auto', ip = '';
  bool bosKanallariGoster = false;
  List<int> gizliKanallar = [];
  List<int>? aktifKanallar; // son kamera taramasının sonucu (null: hiç taranmadı)
  final Map<int, bool> _hd = {}; // kamera -> HD (ana akış) seçimi; seçilmemişse varsayılan
  final Map<int, String> _oran = {}; // kamera -> '4:3' / '16:9' (yoksa otomatik)

  bool zilAcik = false;
  String zilSunucu = 'https://ntfy.sh';
  String zilKonu = '';
  List<Zil> ziller = [];

  Future<void> yukle() async {
    _p = await SharedPreferences.getInstance();
    sn = _p.getString('sn') ?? '';
    kullanici = _p.getString('kullanici') ?? 'admin';
    mod = _p.getString('mod') ?? 'auto';
    ip = _p.getString('ip') ?? '';
    bosKanallariGoster = _p.getBool('bos_kanallar') ?? false;
    gizliKanallar = (_p.getStringList('gizli_kanallar') ?? []).map(int.parse).toList();
    aktifKanallar = _p.getStringList('aktif_kanallar')?.map(int.parse).toList();
    for (final e in _p.getStringList('oran') ?? const <String>[]) {
      final p = e.split('=');
      if (p.length == 2) _oran[int.parse(p[0])] = p[1];
    }
    for (final e in _p.getStringList('kalite') ?? const <String>[]) {
      final p = e.split('=');
      if (p.length == 2) _hd[int.parse(p[0])] = p[1] == 'hd';
    }
    zilAcik = _p.getBool('zil_acik') ?? false;
    zilSunucu = _p.getString('zil_sunucu') ?? 'https://ntfy.sh';
    zilKonu = _p.getString('zil_konu') ?? '';
    if (zilKonu.isEmpty) {
      // tahmin edilemeyen konu adı: ntfy'de konu adı parola gibi çalışır
      const harf = 'abcdefghijkmnpqrstuvwxyz23456789';
      zilKonu = 'gk-${List.generate(20, (_) => harf[rastgeleSayi(harf.length)]).join()}';
      await _p.setString('zil_konu', zilKonu);
    }
    final z = _p.getString('ziller');
    ziller = z == null ? [] : (jsonDecode(z) as List).map((e) => Zil.fromJson(e as Map<String, dynamic>)).toList();
    try {
      sifre = await _guvenli.read(key: 'sifre') ?? '';
    } catch (_) {
      sifre = '';
    }
  }

  Future<void> kaydet() async {
    await _p.setString('sn', sn.trim());
    await _p.setString('kullanici', kullanici.trim());
    await _p.setString('mod', mod);
    await _p.setString('ip', ip.trim());
    await _p.setBool('bos_kanallar', bosKanallariGoster);
    await _p.setStringList('gizli_kanallar', gizliKanallar.map((e) => '$e').toList());
    final ak = aktifKanallar;
    ak == null ? await _p.remove('aktif_kanallar') : await _p.setStringList('aktif_kanallar', ak.map((e) => '$e').toList());
    await _p.setBool('zil_acik', zilAcik);
    await _p.setString('zil_sunucu', zilSunucu.trim().replaceAll(RegExp(r'/+$'), ''));
    await _p.setString('zil_konu', zilKonu.trim());
    await _p.setString('ziller', jsonEncode(ziller.map((e) => e.toJson()).toList()));
    await _guvenli.write(key: 'sifre', value: sifre);
  }

  /// Kameranın kalite seçimi: HD (ana akış) mı? Seçim yapılmadıysa [varsayilan].
  bool hd(int kanal, {bool varsayilan = true}) => _hd[kanal] ?? varsayilan;

  Future<void> hdSec(int kanal, bool hd) async {
    _hd[kanal] = hd;
    await _p.setStringList('kalite', [for (final e in _hd.entries) '${e.key}=${e.value ? 'hd' : 'sd'}']);
  }

  /// Kameranın görüntü oranı seçimi: 'oto', '4:3' ya da '16:9'.
  String oranSecimi(int kanal) => _oran[kanal] ?? 'oto';

  Future<void> oranSec(int kanal, String secim) async {
    secim == 'oto' ? _oran.remove(kanal) : _oran[kanal] = secim;
    await _p.setStringList('oran', [for (final e in _oran.entries) '${e.key}=${e.value}']);
  }

  /// Ekranda kullanılacak oran (seçim yoksa çözünürlükten hesaplanan).
  double gorunum(Kanal k) => switch (oranSecimi(k.id)) { '4:3' => 4 / 3, '16:9' => 16 / 9, _ => k.gorunumOrani };

  bool get cihazTanimli => (sn.isNotEmpty || ip.isNotEmpty) && sifre.isNotEmpty;

  CihazAyarlari get cihaz => CihazAyarlari(sn: sn.trim(), kullanici: kullanici.trim(), sifre: sifre, mod: mod, ip: ip.trim());

  /// Shelly / Home Assistant'ın çağıracağı adres (GET ile de çalışır).
  String zilAdresi(String zilId) => '$zilSunucu/$zilKonu/publish?message=${Uri.encodeComponent(zilId)}';

  Zil? zilBul(String id) {
    for (final z in ziller) {
      if (z.id == id) return z;
    }
    return null;
  }
}
