// Dahua cihaz bağlantısı: yerel ağ (IP) ya da P2P (SN) üzerinden HTTP API ve RTSP adresleri.
// Masaüstü app/dahua.py'deki Device sınıfının mobilde gereken kısmı.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'p2p.dart';
import 'sifre.dart';

class CihazHatasi implements Exception {
  final String mesaj;
  CihazHatasi(this.mesaj);
  @override
  String toString() => mesaj;
}

class Kanal {
  final int id;
  String ad;
  double? oran; // ana akışın en/boy oranı
  int? genislik, yukseklik; // ana akış çözünürlüğü

  /// Ekranda olması gereken en/boy oranı. Dahua "N" kipleri (ör. 5M-N 1296×1944, 4M-N 1280×1440)
  /// görüntüyü yatayda yarı genişlikte kodlar; pikseller kare değildir, genişlik 2 kat gösterilmeli.
  /// Sonuç en yakın 4:3 ya da 16:9 oranına oturtulur (masaüstündeki "Otomatik" ile aynı sonuç).
  double get gorunumOrani {
    final w = genislik, h = yukseklik;
    if (w == null || h == null || h == 0) return 16 / 9;
    var r = w / h;
    if (r < 1.2) r *= 2;
    return (r - 4 / 3).abs() < (r - 16 / 9).abs() ? 4 / 3 : 16 / 9;
  }
  bool aktif = true;
  Kanal(this.id, this.ad);
}

class KayitParcasi {
  final DateTime bas, son;
  final bool olay;
  KayitParcasi(this.bas, this.son, this.olay);
}

class CihazAyarlari {
  final String sn, kullanici, sifre, mod, ip;
  const CihazAyarlari({this.sn = '', this.kullanici = 'admin', this.sifre = '', this.mod = 'auto', this.ip = ''});
}

// ------------------------------------------------------------------ yerel ağ keşfi

Uint8List _kesifPaketi() {
  final govde = utf8.encode(jsonEncode({
    'method': 'DHDiscover.search',
    'params': {'mac': '', 'uni': 1}
  }));
  final b = ByteData(8)..setUint32(0, govde.length, Endian.little);
  return Uint8List.fromList(
      [0x20, 0, 0, 0, ...ascii.encode('DHIP'), ...List.filled(8, 0), ...b.buffer.asUint8List(), ...b.buffer.asUint8List(), ...govde]);
}

/// Yerel ağda SN'ye sahip Dahua cihazını arar; bulursa IP adresini döndürür.
Future<String?> yerelAgdaAra(String sn, {Duration sure = const Duration(seconds: 2)}) async {
  final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  s.broadcastEnabled = true;
  final bulundu = Completer<String?>();
  s.listen((e) {
    if (e != RawSocketEvent.read) return;
    final d = s.receive();
    if (d == null) return;
    final i = d.data.indexOf(0x7B); // '{'
    if (i < 0) return;
    try {
      final j = jsonDecode(utf8.decode(d.data.sublist(i), allowMalformed: true));
      final info = j['params']?['deviceInfo'] ?? {};
      if ('${info['SerialNo'] ?? ''}'.toUpperCase() == sn.toUpperCase() && !bulundu.isCompleted) {
        bulundu.complete(info['IPv4Address']?['IPAddress'] ?? d.address.address);
      }
    } catch (_) {}
  });
  try {
    final p = _kesifPaketi();
    for (final h in ['255.255.255.255', '239.255.255.251']) {
      try {
        s.send(p, InternetAddress(h), 37810);
      } catch (_) {}
    }
    return await bulundu.future.timeout(sure, onTimeout: () => null);
  } finally {
    s.close();
  }
}

Future<bool> _tcpAcik(String host, int port) async {
  try {
    final s = await Socket.connect(host, port, timeout: const Duration(seconds: 2));
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

// ------------------------------------------------------------------ cihaz

class Cihaz {
  final CihazAyarlari a;
  final DurumBildir durum;
  P2PTuneli? tunel;
  String? mod; // lan / p2p / relay
  late String _httpTaban;
  late String _rtspHost;
  late int _rtspPort;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  DigestOzet? _ozet;
  Map<String, String> bilgi = {};
  List<Kanal> kanallar = [];
  Duration saatFarki = Duration.zero; // cihaz saati - telefon saati

  Cihaz(this.a, {DurumBildir? durum}) : durum = durum ?? ((_) {});

  String get modAdi => switch (mod) { 'lan' => 'Yerel ağ', 'p2p' => 'İnternet (P2P)', _ => 'İnternet (aktarma)' };

  Future<void> baglan() async {
    if (a.sn.isEmpty && a.ip.isEmpty) throw CihazHatasi('Ayarlardan cihaz SN numarasını girin.');
    if (a.sifre.isEmpty) throw CihazHatasi('Ayarlardan cihaz şifresini girin.');

    var ip = a.ip.trim();
    if (a.mod == 'auto' || a.mod == 'lan') {
      if (ip.isEmpty && a.sn.isNotEmpty) {
        durum('Yerel ağda cihaz aranıyor…');
        ip = await yerelAgdaAra(a.sn) ?? '';
      }
      if (ip.isNotEmpty && await _tcpAcik(ip, 80)) {
        mod = 'lan';
        _httpTaban = 'http://$ip';
        _rtspHost = ip;
        _rtspPort = 554;
      } else if (a.mod == 'lan') {
        throw CihazHatasi('Cihaz yerel ağda bulunamadı. IP adresini kontrol edin.');
      }
    }
    if (mod == null) {
      if (a.sn.isEmpty) throw CihazHatasi('P2P bağlantısı için SN numarası gerekli.');
      final t = tunel = P2PTuneli(a.sn, a.kullanici, a.sifre, durum: durum);
      try {
        await t.hazirla();
      } on P2PHatasi catch (e) {
        throw CihazHatasi(e.mesaj);
      } on SocketException {
        throw CihazHatasi('İnternet bağlantısı yok ya da Dahua sunucusuna ulaşılamıyor.');
      } on TimeoutException {
        throw CihazHatasi('İnternet bağlantısı yok ya da Dahua sunucusuna ulaşılamıyor.');
      }
      final hp = await t.ac(80);
      _rtspPort = await t.ac(554);
      _rtspHost = '127.0.0.1';
      mod = t.bilgi['mode'] == 'p2p' ? 'p2p' : 'relay';
      _httpTaban = 'http://127.0.0.1:$hp';
    }

    durum('Cihaz bilgileri alınıyor…');
    bilgi['model'] = _kv(await cgi('/cgi-bin/magicBox.cgi?action=getDeviceType'))['type'] ?? '';
    await saatEsitle();
    await kanallariYukle();
  }

  void kapat() {
    _hizli?.kapat();
    _http.close(force: true);
    tunel?.kapat();
    tunel = null;
  }

  // ------------------------------------------------ HTTP API (Digest kimlik doğrulamalı)
  Future<String> cgi(String yol, {int tekrar = 1}) async {
    for (var i = 0;; i++) {
      try {
        if (tunel != null) await tunel!.hazirla();
        final (kod, metin) = await _iste(yol);
        if (kod == 401) throw CihazHatasi('Kullanıcı adı veya şifre hatalı.');
        if (kod >= 400) throw CihazHatasi('Cihaz isteği reddetti ($kod)');
        return metin;
      } on CihazHatasi {
        rethrow;
      } catch (e) {
        if (i >= tekrar) throw CihazHatasi('Cihaza ulaşılamadı: ${e.runtimeType}');
        await Future.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  /// İstekler sırayla gönderilir: Digest'in nonce sayacı (nc) aynı anda giden isteklerde
  /// karışırsa cihaz 401 döner; art arda 401'ler de cihazda hesabı kilitleyebilir.
  Future<void> _sira = Future.value();

  Future<(int, String)> _iste(String yol) {
    final once = _sira;
    final bitti = Completer<void>();
    _sira = bitti.future;
    return once.then((_) => _isteSirali(yol)).whenComplete(bitti.complete);
  }

  Future<(int, String)> _isteSirali(String yol) async {
    for (var deneme = 0; deneme < 2; deneme++) {
      final req = await _http.getUrl(Uri.parse(_httpTaban + yol));
      final oz = _ozet;
      if (oz != null) req.headers.set('Authorization', oz.baslik('GET', yol, a.kullanici, a.sifre));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final govde = await res.fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d)).timeout(const Duration(seconds: 20));
      final metin = utf8.decode(govde.toBytes(), allowMalformed: true);
      if (res.statusCode == 401 && deneme == 0) {
        final h = res.headers.value('www-authenticate');
        if (h != null && h.toLowerCase().startsWith('digest')) {
          _ozet = DigestOzet.coz(h);
          continue;
        }
      }
      return (res.statusCode, metin);
    }
    return (401, '');
  }

  Future<void> kanallariYukle() async {
    final ad = _kv(await cgi('/cgi-bin/configManager.cgi?action=getConfig&name=ChannelTitle'));
    final k = <Kanal>[];
    for (var i = 0; ad.containsKey('table.ChannelTitle[$i].Name'); i++) {
      final n = ad['table.ChannelTitle[$i].Name']!;
      k.add(Kanal(i + 1, n.isEmpty ? 'Kamera ${i + 1}' : n));
    }
    try {
      final enc = _kv(await cgi('/cgi-bin/configManager.cgi?action=getConfig&name=Encode'));
      for (final c in k) {
        final w = int.tryParse(enc['table.Encode[${c.id - 1}].MainFormat[0].Video.Width'] ?? '');
        final h = int.tryParse(enc['table.Encode[${c.id - 1}].MainFormat[0].Video.Height'] ?? '');
        if (w != null && h != null && h > 0) {
          c.oran = w / h;
          c.genislik = w;
          c.yukseklik = h;
        }
      }
    } on CihazHatasi {
      // oran bilinmezse 16:9 varsayılır
    }
    kanallar = k;
  }

  /// Son 2 günde kaydı olan kanalları "kamera bağlı" sayar (masaüstündeki detect_active).
  Future<void> aktifleriBul() async {
    final son = simdi().add(const Duration(minutes: 5));
    final bas = son.subtract(const Duration(days: 2));
    final sira = List.of(kanallar);
    Future<void> isci() async {
      while (sira.isNotEmpty) {
        final c = sira.removeLast();
        var yanitVerdi = false;
        for (var d = 0; d < 3; d++) {
          try {
            if ((await kayitlariBul(c.id, bas, son)).isNotEmpty) {
              c.aktif = true;
              yanitVerdi = false;
              break;
            }
            yanitVerdi = true;
            if (d > 0) break;
          } on CihazHatasi {
            // tekrar dene
          }
          await Future.delayed(const Duration(milliseconds: 800));
        }
        if (yanitVerdi) c.aktif = false;
      }
    }

    await Future.wait([isci(), isci(), isci()]);
    if (!kanallar.any((c) => c.aktif)) {
      for (final c in kanallar) {
        c.aktif = true;
      }
    }
  }

  Future<void> saatEsitle() async {
    try {
      final t0 = DateTime.now();
      final r = _kv(await cgi('/cgi-bin/global.cgi?action=getCurrentTime'));
      final t1 = DateTime.now();
      final dev = DateTime.parse(r['result']!.replaceFirst(' ', 'T'));
      final orta = t0.add(t1.difference(t0) ~/ 2);
      saatFarki = dev.difference(orta);
    } catch (_) {
      saatFarki = Duration.zero;
    }
  }

  /// Cihazın yerel saati.
  DateTime simdi() => DateTime.now().add(saatFarki);

  Future<List<KayitParcasi>> kayitlariBul(int kanal, DateTime bas, DateTime son) async {
    final oid = _kv(await cgi('/cgi-bin/mediaFileFind.cgi?action=factory.create'))['result'];
    if (oid == null) return [];
    final out = <KayitParcasi>[];
    try {
      try {
        await cgi('/cgi-bin/mediaFileFind.cgi?action=findFile&object=$oid&condition.Channel=$kanal'
            '&condition.StartTime=${Uri.encodeComponent(_saat(bas))}&condition.EndTime=${Uri.encodeComponent(_saat(son))}'
            '&condition.Types[0]=dav');
      } on CihazHatasi catch (e) {
        if (e.mesaj.contains('(400)')) return []; // bu aralıkta kayıt yok
        rethrow;
      }
      for (var tur = 0; tur < 50; tur++) {
        final r = _kv(await cgi('/cgi-bin/mediaFileFind.cgi?action=findNextFile&object=$oid&count=100'));
        final n = int.tryParse(r['found'] ?? '0') ?? 0;
        for (var i = 0; i < n; i++) {
          final a = DateTime.tryParse((r['items[$i].StartTime'] ?? '').replaceFirst(' ', 'T'));
          final b = DateTime.tryParse((r['items[$i].EndTime'] ?? '').replaceFirst(' ', 'T'));
          if (a == null || b == null) continue;
          final olay = r.entries.any((e) =>
              e.key.startsWith('items[$i].Flags') && const {'Event', 'Alarm', 'Motion', 'VideoMotion'}.contains(e.value));
          out.add(KayitParcasi(a, b, olay));
        }
        if (n < 100) break;
      }
    } on CihazHatasi {
      if (out.isEmpty) rethrow;
    } finally {
      try {
        await cgi('/cgi-bin/mediaFileFind.cgi?action=close&object=$oid', tekrar: 0);
        await cgi('/cgi-bin/mediaFileFind.cgi?action=destroy&object=$oid', tekrar: 0);
      } on CihazHatasi {
        // nesne zaten kapanmış olabilir
      }
    }
    out.sort((x, y) => x.bas.compareTo(y.bas));
    return out;
  }

  // ------------------------------------------------ RTSP
  HizliRtspAraci? _hizli;

  /// RTSP sunucusunun (yerel ağda cihaz, P2P'de tünel) adresi.
  Future<(String, int)> rtspUcu() async {
    if (tunel != null) await tunel!.hazirla();
    return (_rtspHost, _rtspPort);
  }

  String kayitYolu(int kanal, DateTime bas, DateTime son) =>
      Uri.parse(rtspAdresi(kanal, bas: bas, son: son)).replace(userInfo: '').toString();

  /// Kaydı ağın izin verdiği en yüksek hızda isteyen adres (indirme için).
  Future<String> hizliKayitAdresi(int kanal, DateTime bas, DateTime son, {int alt = 0}) async {
    final h = _hizli ??= HizliRtspAraci(() async {
      if (tunel != null) await tunel!.hazirla();
      return (_rtspHost, _rtspPort);
    });
    final port = await h.baslat();
    return rtspAdresi(kanal, bas: bas, son: son, port: port, alt: alt);
  }

  String rtspAdresi(int kanal, {int alt = 0, DateTime? bas, DateTime? son, int? port}) {
    final k = Uri.encodeComponent(a.kullanici), s = Uri.encodeComponent(a.sifre);
    final taban = port == null ? 'rtsp://$k:$s@$_rtspHost:$_rtspPort' : 'rtsp://$k:$s@127.0.0.1:$port';
    if (bas == null) return '$taban/cam/realmonitor?channel=$kanal&subtype=$alt';
    son ??= bas.add(const Duration(hours: 24));
    String f(DateTime t) => '${t.year}_${_2(t.month)}_${_2(t.day)}_${_2(t.hour)}_${_2(t.minute)}_${_2(t.second)}';
    return '$taban/cam/playback?channel=$kanal&subtype=$alt&starttime=${f(bas)}&endtime=${f(son)}';
  }
}

String _2(int n) => n.toString().padLeft(2, '0');

String _saat(DateTime t) => '${t.year}-${_2(t.month)}-${_2(t.day)} ${_2(t.hour)}:${_2(t.minute)}:${_2(t.second)}';

Map<String, String> _kv(String metin) {
  final out = <String, String>{};
  for (final satir in const LineSplitter().convert(metin)) {
    final i = satir.indexOf('=');
    if (i > 0) out[satir.substring(0, i).trim()] = satir.substring(i + 1).trim();
  }
  return out;
}

/// HTTP Digest (RFC 2617, MD5, qop=auth) başlığı üretir; sunucunun son meydan okumasını saklar.
class DigestOzet {
  final String realm, nonce, qop;
  final String? opaque;
  int _nc = 0;
  DigestOzet(this.realm, this.nonce, this.qop, this.opaque);

  static DigestOzet coz(String h) {
    final m = <String, String>{};
    for (final e in RegExp(r'(\w+)=(?:"([^"]*)"|([^,\s]+))').allMatches(h)) {
      m[e.group(1)!.toLowerCase()] = e.group(2) ?? e.group(3) ?? '';
    }
    final qop = (m['qop'] ?? '').split(',').map((s) => s.trim()).contains('auth') ? 'auth' : '';
    return DigestOzet(m['realm'] ?? '', m['nonce'] ?? '', qop, m['opaque']);
  }

  /// RTSP 401 yanıtındaki WWW-Authenticate başlığından da kurulabilir.
  String baslik(String yontem, String uri, String kullanici, String sifre) {
    _nc++;
    final nc = _nc.toRadixString(16).padLeft(8, '0');
    final cnonce = rastgeleBayt(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final ha1 = md5Hex('$kullanici:$realm:$sifre');
    final ha2 = md5Hex('$yontem:$uri');
    final yanit = qop.isEmpty ? md5Hex('$ha1:$nonce:$ha2') : md5Hex('$ha1:$nonce:$nc:$cnonce:$qop:$ha2');
    var s = 'Digest username="$kullanici", realm="$realm", nonce="$nonce", uri="$uri", response="$yanit"';
    if (qop.isNotEmpty) s += ', qop=$qop, nc=$nc, cnonce="$cnonce"';
    if (opaque != null) s += ', opaque="$opaque"';
    return s;
  }
}

// ------------------------------------------------------------------ hızlı RTSP aracısı

/// Yerel RTSP aracısı (masaüstü RtspProxy'nin hızlı modu). PLAY isteğine `Rate-Control: no`
/// ekleyerek cihazın kaydı ağın izin verdiği en yüksek hızda göndermesini sağlar.
/// Hızlı modda cihazın RTCP raporları gerçek saati taşır ve zaman damgalarını bozar;
/// bu yüzden RTCP (tek numaralı interleaved kanallar) ayıklanır.
class HizliRtspAraci {
  final Future<(String, int)> Function() ust;
  ServerSocket? _srv;
  HizliRtspAraci(this.ust);

  Future<int> baslat() async {
    var s = _srv;
    if (s == null) {
      s = _srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      s.listen(_karsila);
    }
    return s.port;
  }

  Future<void> _karsila(Socket istemci) async {
    Socket cihaz;
    try {
      final (h, p) = await ust();
      cihaz = await Socket.connect(h, p, timeout: const Duration(seconds: 10));
    } catch (_) {
      istemci.destroy();
      return;
    }
    istemci.setOption(SocketOption.tcpNoDelay, true);
    // istemci -> cihaz: PLAY'e Rate-Control ekle
    final yukari = _Okuyucu(istemci);
    () async {
      try {
        while (true) {
          final ilk = await yukari.oku(1);
          if (ilk[0] == 0x24) {
            final b = await yukari.oku(3);
            final veri = await yukari.oku((b[1] << 8) | b[2]);
            cihaz.add([...ilk, ...b, ...veri]);
            continue;
          }
          var bas = ascii.decode([...ilk, ...await yukari.satiraKadar()], allowInvalid: true);
          if (bas.startsWith('PLAY ')) bas = bas.replaceFirst('\r\n\r\n', '\r\nRate-Control: no\r\n\r\n');
          final govde = await yukari.oku(_uzunluk(bas));
          cihaz.add([...ascii.encode(bas), ...govde]);
        }
      } catch (_) {
        cihaz.destroy();
      }
    }();
    // cihaz -> istemci: RTCP'yi ayıkla
    final asagi = _Okuyucu(cihaz);
    try {
      while (true) {
        final ilk = await asagi.oku(1);
        if (ilk[0] == 0x24) {
          final b = await asagi.oku(3);
          final veri = await asagi.oku((b[1] << 8) | b[2]);
          if (b[0] % 2 == 0) istemci.add([...ilk, ...b, ...veri]);
        } else {
          final bas = [...ilk, ...await asagi.satiraKadar()];
          final govde = await asagi.oku(_uzunluk(ascii.decode(bas, allowInvalid: true)));
          istemci.add([...bas, ...govde]);
        }
        await istemci.flush();
      }
    } catch (_) {
      istemci.destroy();
      cihaz.destroy();
    }
  }

  static int _uzunluk(String baslik) {
    for (final s in baslik.split('\r\n')) {
      if (s.toLowerCase().startsWith('content-length:')) return int.tryParse(s.substring(15).trim()) ?? 0;
    }
    return 0;
  }

  void kapat() {
    _srv?.close();
    _srv = null;
  }
}

/// Soketten tam uzunlukta / boş satıra kadar okuma.
class _Okuyucu {
  final _parcalar = <Uint8List>[];
  int _mevcut = 0;
  Completer<void>? _bekle;
  bool _bitti = false;

  _Okuyucu(Socket s) {
    s.listen((d) {
      _parcalar.add(d);
      _mevcut += d.length;
      _bekle?.complete();
      _bekle = null;
    }, onDone: () {
      _bitti = true;
      _bekle?.complete();
      _bekle = null;
    }, onError: (_) {
      _bitti = true;
      _bekle?.complete();
      _bekle = null;
    }, cancelOnError: true);
  }

  Future<void> _dahaFazla() {
    if (_bitti) throw const SocketException('bağlantı kapandı');
    return (_bekle ??= Completer<void>()).future;
  }

  Uint8List _al(int n) {
    final out = Uint8List(n);
    var i = 0;
    while (i < n) {
      final p = _parcalar.first;
      final k = (n - i) < p.length ? n - i : p.length;
      out.setRange(i, i + k, p);
      i += k;
      if (k == p.length) {
        _parcalar.removeAt(0);
      } else {
        _parcalar[0] = Uint8List.sublistView(p, k);
      }
    }
    _mevcut -= n;
    return out;
  }

  Future<Uint8List> oku(int n) async {
    while (_mevcut < n) {
      await _dahaFazla();
    }
    return _al(n);
  }

  /// "\r\n\r\n" dahil olmak üzere başlığın kalanını okur.
  Future<Uint8List> satiraKadar() async {
    final b = BytesBuilder();
    while (true) {
      final c = await oku(1);
      b.add(c);
      final t = b.length;
      if (t >= 4 && c[0] == 10) {
        final x = b.toBytes();
        if (x[t - 4] == 13 && x[t - 3] == 10 && x[t - 2] == 13) return x;
      }
    }
  }
}
