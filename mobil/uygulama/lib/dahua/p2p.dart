// Dahua P2P (Easy4IP) bağlantısı ve PTCP tüneli.
//
// Masaüstü sürümdeki app/p2p.py'nin Dart karşılığıdır; protokol ayrıntıları için oraya bakın.
// Cihaz SN ile Dahua bulutunda bulunur, UDP üzerinde PTCP oturumu kurulur ve cihazın TCP
// portları (80, 554) telefonda 127.0.0.1 üzerindeki yerel portlara köprülenir.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'sifre.dart';

const _anaSunucu = 'www.easy4ipcloud.com';
const _anaPort = 8800;
const _bulutKullanici = 'cba1b29e32cb17aa46b8ff9e73c7f40b';
const _bulutAnahtar = '996103384cdf19179e19243e959bbf8b';
final _addrIv = utf8.encode('2z52*lk9o6HRyJrf');
final _infoKey = utf8.encode(r'kRjmsUB&ezmdGLL67H#$ojw@XflcaIaf');
final _infoIv = utf8.encode('MydvJw*Iw1w&i^kk');

final _syncBody = Uint8List.fromList([0, 3, 1, 0]);
const _maxParca = 1300;

class P2PHatasi implements Exception {
  final String mesaj;
  P2PHatasi(this.mesaj);
  @override
  String toString() => mesaj;
}

class _KimlikGerekli extends P2PHatasi {
  _KimlikGerekli(super.m);
}

class _Adres {
  final InternetAddress ip;
  final int port;
  _Adres(this.ip, this.port);
  static _Adres coz(String t) {
    final i = t.lastIndexOf(':');
    return _Adres(InternetAddress(t.substring(0, i)), int.parse(t.substring(i + 1)));
  }

  @override
  String toString() => '${ip.address}:$port';
}

// ------------------------------------------------------------------ yardımcılar

bool _ayni(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Uint8List _bayt(List<List<int>> parcalar) {
  final b = BytesBuilder(copy: false);
  for (final p in parcalar) {
    b.add(p);
  }
  return b.toBytes();
}

Uint8List _u32(List<int> degerler) {
  final d = ByteData(degerler.length * 4);
  for (var i = 0; i < degerler.length; i++) {
    d.setUint32(i * 4, degerler[i] & 0xFFFFFFFF);
  }
  return d.buffer.asUint8List();
}

Map<String, dynamic> _bilgiCoz(String? info) {
  if (info == null || info.isEmpty) return {};
  try {
    return jsonDecode(utf8.decode(aesOfb(_infoKey, _infoIv, base64.decode(info)))) as Map<String, dynamic>;
  } catch (_) {
    return {};
  }
}

List<int> _parolaAnahtari(String kullanici, String sifre, String tuz) =>
    utf8.encode(md5Hex('$kullanici:Login to $tuz:$sifre').toUpperCase());

Uint8List _tureT(List<int> key, Object nonce) => pbkdf2Sha256(key, utf8.encode('$nonce'), 20000, 32);

String _adresSifrele(List<int> key, Object nonce, String t) =>
    base64.encode(aesOfb(_tureT(key, nonce), _addrIv, utf8.encode(t)));

String _adresCoz(List<int> key, Object nonce, String t) =>
    utf8.decode(aesOfb(_tureT(key, nonce), _addrIv, base64.decode(t)));

String _cihazKimligi(String kullanici, List<int> key, Object nonce, String tuz, [String yuk = '']) {
  final simdi = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final imza = base64.encode(hmacSha256(key, '$nonce$simdi$yuk'));
  final t = tuz.isNotEmpty ? '<RandSalt>$tuz</RandSalt>' : '';
  return '<CreateDate>$simdi</CreateDate><DevAuth>$imza</DevAuth><Nonce>$nonce</Nonce>'
      '$t<UserName>$kullanici</UserName>';
}

String? _xml(String govde, String etiket) =>
    RegExp('<$etiket>(.*?)</$etiket>', dotAll: true).firstMatch(govde)?.group(1);

Uint8List _tersAdres(InternetAddress ip, int port) =>
    Uint8List.fromList([(port >> 8) & 0xFF, port & 0xFF, ...ip.rawAddress].map((b) => 0xFF - b).toList());

class _DHYanit {
  late final int kod;
  late final String durum;
  late final String govde;
  _DHYanit(List<int> ham) {
    final t = utf8.decode(ham, allowMalformed: true);
    final i = t.indexOf('\r\n\r\n');
    final bas = i < 0 ? t : t.substring(0, i);
    govde = i < 0 ? '' : t.substring(i + 4);
    final parca = bas.split('\r\n').first.split(' ');
    kod = parca.length > 1 ? int.tryParse(parca[1]) ?? 0 : 0;
    durum = parca.length > 2 ? parca.sublist(2).join(' ') : '';
  }
  String? al(String etiket) => _xml(govde, etiket);
}

// ------------------------------------------------------------------ UDP katmanı

class _Paket {
  final Uint8List veri;
  final InternetAddress ip;
  final int port;
  _Paket(this.veri, this.ip, this.port);
}

/// Tek bir UDP soketi; gelen paketler kuyruğa düşer ya da [paketGeldi]'ye iletilir.
class _Udp {
  final RawDatagramSocket s;
  final _kuyruk = Queue<_Paket>();
  Completer<void>? _bekleyen;
  void Function(_Paket)? paketGeldi;
  bool kapali = false;

  _Udp(this.s) {
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      Datagram? d;
      while ((d = s.receive()) != null) {
        final p = _Paket(d!.data, d.address, d.port);
        if (paketGeldi != null) {
          paketGeldi!(p);
        } else {
          _kuyruk.add(p);
          _bekleyen?.complete();
          _bekleyen = null;
        }
      }
    }, onError: (_) {});
  }

  static Future<_Udp> ac() async => _Udp(await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0));

  int get port => s.port;

  void gonder(List<int> veri, _Adres a) {
    if (!kapali) s.send(veri, a.ip, a.port);
  }

  Future<_Paket> al(Duration sure, [_Adres? kaynak]) async {
    final son = DateTime.now().add(sure);
    while (true) {
      while (_kuyruk.isNotEmpty) {
        final p = _kuyruk.removeFirst();
        if (kaynak == null || p.port == kaynak.port) return p;
      }
      final kalan = son.difference(DateTime.now());
      if (kalan <= Duration.zero) throw TimeoutException('udp');
      _bekleyen ??= Completer<void>();
      await _bekleyen!.future.timeout(kalan, onTimeout: () {});
    }
  }

  void kapat() {
    kapali = true;
    s.close();
  }
}

class _Bulut {
  int _cseq = 0;

  Uint8List kur(String yol, [String govde = '']) {
    _cseq++;
    final nonce = rastgeleSayi(1 << 31);
    final created = '${DateTime.now().toUtc().toIso8601String().substring(0, 19)}Z';
    final ozet = base64.encode(sha1Bytes('$nonce${created}DHP2P:$_bulutKullanici:$_bulutAnahtar'));
    var r = '${govde.isNotEmpty ? 'DHPOST' : 'DHGET'} $yol HTTP/1.1\r\n'
        'CSeq: $_cseq\r\n'
        'Authorization: WSSE profile="UsernameToken"\r\n'
        'X-WSSE: UsernameToken Username="$_bulutKullanici", PasswordDigest="$ozet", '
        'Nonce="$nonce", Created="$created"\r\n';
    if (govde.isNotEmpty) r += 'Content-Type: \r\nContent-Length: ${utf8.encode(govde).length}\r\n';
    return Uint8List.fromList(utf8.encode('$r\r\n$govde'));
  }

  Future<_DHYanit> sor(_Udp udp, _Adres a, String yol,
      {String govde = '', Duration sure = const Duration(seconds: 6), int deneme = 2}) async {
    for (var i = 0; i < deneme; i++) {
      udp.gonder(kur(yol, govde), a);
      try {
        return await _dhOku(udp, sure);
      } on TimeoutException {
        if (i == deneme - 1) throw P2PHatasi('Bulut sunucusu yanıt vermedi ($yol)');
      }
    }
    throw P2PHatasi('Bulut sunucusu yanıt vermedi ($yol)');
  }
}

Future<_DHYanit> _dhOku(_Udp udp, Duration sure) async {
  final son = DateTime.now().add(sure);
  while (true) {
    final kalan = son.difference(DateTime.now());
    final p = await udp.al(kalan > Duration.zero ? kalan : Duration.zero);
    if (p.veri.length >= 4 && _ayni(p.veri.sublist(0, 4), ascii.encode('PTCP'))) continue;
    final r = _DHYanit(p.veri);
    if (r.kod != 100) return r;
  }
}

// ------------------------------------------------------------------ PTCP

Uint8List _ptcpPaketle(int gonderilen, int alinan, int pid, int lmid, int rmid, List<int> govde) =>
    _bayt([ascii.encode('PTCP'), _u32([gonderilen, alinan, pid, lmid, rmid]), govde]);

class _PtcpPaket {
  final int gonderilen, alinan, pid, lmid, rmid;
  final Uint8List govde;
  _PtcpPaket(this.gonderilen, this.alinan, this.pid, this.lmid, this.rmid, this.govde);

  static _PtcpPaket? coz(Uint8List d) {
    if (d.length < 24 || d[0] != 0x50 || d[1] != 0x54 || d[2] != 0x43 || d[3] != 0x50) return null;
    final b = ByteData.sublistView(d);
    return _PtcpPaket(b.getUint32(4), b.getUint32(8), b.getUint32(12), b.getUint32(16), b.getUint32(20),
        Uint8List.sublistView(d, 24));
  }
}

int _pid(List<int> govde, int sayac) =>
    _ayni(govde, _syncBody) ? 0x0002FFFF : (0x0000FFFF - sayac) & 0xFFFFFFFF;

/// El sıkışma sırasında kullanılan basit, sırayla çalışan PTCP sayaçları.
class _Basit {
  final _Udp udp;
  final _Adres adres;
  int gonderilen = 0, alinan = 0, sayac = 0, id = 0, rmid = 0;
  _Basit(this.udp, this.adres);

  void gonder([List<int> govde = const []]) {
    udp.gonder(_ptcpPaketle(gonderilen, alinan, _pid(govde, sayac), id, rmid, govde), adres);
    gonderilen += govde.length;
    id++;
    if (govde.isNotEmpty && !_ayni(govde, _syncBody)) sayac++;
  }

  Future<_PtcpPaket> oku(Duration sure, {bool bosuAtla = false}) async {
    final son = DateTime.now().add(sure);
    while (true) {
      final kalan = son.difference(DateTime.now());
      final d = await udp.al(kalan > Duration.zero ? kalan : Duration.zero, adres);
      final p = _PtcpPaket.coz(d.veri);
      if (p == null) continue;
      alinan += p.govde.length;
      rmid = p.lmid;
      if (bosuAtla && p.govde.isEmpty) continue;
      return p;
    }
  }
}

class _Bekleyen {
  final Uint8List govde;
  DateTime zaman;
  int deneme = 0;
  final int lmid;
  _Bekleyen(this.govde, this.zaman, this.lmid);
}

/// Kurulmuş bir PTCP oturumu; içinde birden çok mantıksal TCP bağlantısı (realm) taşır.
class PtcpOturumu {
  static const _rto = 600; // ms
  static const _maxTampon = 24 * 1024 * 1024;

  final _Udp udp;
  final _Adres adres;
  int gonderilen, alinan, sayac, id, rmid;
  final _onaysiz = SplayTreeMap<int, _Bekleyen>();
  int _karsiOnay;
  final _siraDisi = <int, (Uint8List, int)>{};
  final _baglantilar = <int, P2PBaglanti>{};
  final _acilan = <int, Completer<void>>{};
  DateTime _sonAlim = DateTime.now();
  bool kapali = false;
  void Function()? kapaninca;
  Timer? _zamanlayici;
  DateTime _sonKalp = DateTime.now();

  PtcpOturumu(this.udp, this.adres, _Basit b, {this.kapaninca})
      : gonderilen = b.gonderilen,
        alinan = b.alinan,
        sayac = b.sayac,
        id = b.id,
        rmid = b.rmid,
        _karsiOnay = b.gonderilen {
    udp.paketGeldi = _paketGeldi;
    while (udp._kuyruk.isNotEmpty) {
      _paketGeldi(udp._kuyruk.removeFirst());
    }
    _zamanlayici = Timer.periodic(const Duration(milliseconds: 200), (_) => _tik());
  }

  void _yay(List<int> govde, {int? ofset, int? lmid}) {
    udp.gonder(_ptcpPaketle(ofset ?? gonderilen, alinan, _pid(govde, sayac), lmid ?? id, rmid, govde), adres);
  }

  void gonder(Uint8List govde) {
    if (kapali) throw const SocketException('P2P oturumu kapalı');
    if (govde.isNotEmpty) _onaysiz[gonderilen] = _Bekleyen(govde, DateTime.now(), id);
    _yay(govde);
    gonderilen += govde.length;
    id++;
    if (govde.isNotEmpty) sayac++;
  }

  void _onayla() {
    _yay(const []);
    id++;
  }

  int get _tampon => _baglantilar.values.fold(0, (t, c) => t + c._tamponBayt);

  void _paketGeldi(_Paket d) {
    if (d.port != adres.port) return;
    final p = _PtcpPaket.coz(d.veri);
    if (p == null) return;
    _sonAlim = DateTime.now();
    // karşı tarafın onayı: bizden aldığı toplam bayt
    if (p.alinan > _karsiOnay || (_karsiOnay - p.alinan) > 0x7FFFFFFF) {
      _karsiOnay = p.alinan;
      _onaysiz.removeWhere((o, _) => o < p.alinan);
    }
    final g = p.govde;
    if (g.isEmpty) return;
    if (p.gonderilen == alinan && g[0] == 0x10 && _tampon > _maxTampon) {
      return; // tüketici yavaş: cihaz daha sonra yeniden gönderir
    }
    if (p.gonderilen == alinan) {
      _kabul(p.lmid, g);
      while (_siraDisi.containsKey(alinan)) {
        final (b, l) = _siraDisi.remove(alinan)!;
        _kabul(l, b);
      }
    } else if (((p.gonderilen - alinan) & 0xFFFFFFFF) < 0x7FFFFFFF) {
      if (_siraDisi.length < 4096) _siraDisi[p.gonderilen] = (Uint8List.fromList(g), p.lmid);
    }
    _onayla();
  }

  void _kabul(int lmid, Uint8List g) {
    alinan = (alinan + g.length) & 0xFFFFFFFF;
    rmid = lmid;
    if (g.length < 12) return;
    final b = ByteData.sublistView(g);
    final realm = b.getUint32(4);
    if (g[0] == 0x10) {
      final uzunluk = b.getUint32(0) & 0xFFFF;
      _baglantilar[realm]?._besle(Uint8List.fromList(g.sublist(12, (12 + uzunluk).clamp(12, g.length))));
    } else if (g[0] == 0x12) {
      final durum = g.length >= 16 ? ascii.decode(g.sublist(12, 16), allowInvalid: true) : '';
      final c = _acilan.remove(realm);
      if (durum == 'CONN') {
        if (c != null && !c.isCompleted) c.complete();
      } else {
        if (c != null && !c.isCompleted) c.completeError(const SocketException('Cihaz bağlantıyı reddetti'));
        _baglantilar.remove(realm)?._uzaktanKapandi();
      }
    }
    // 0x13 kalp atışı ve diğer komutlar için yalnızca onay yeterli
  }

  void _tik() {
    if (kapali) return;
    final simdi = DateTime.now();
    var n = 0;
    for (final e in _onaysiz.entries.toList()) {
      if (n++ >= 64) break;
      final b = e.value;
      if (simdi.difference(b.zaman).inMilliseconds > _rto * (1 + (b.deneme < 4 ? b.deneme : 4))) {
        if (b.deneme > 25) {
          kapat();
          return;
        }
        _yay(b.govde, ofset: e.key, lmid: b.lmid);
        b.zaman = simdi;
        b.deneme++;
      }
    }
    if (simdi.difference(_sonKalp).inSeconds > 5) {
      _sonKalp = simdi;
      gonder(Uint8List.fromList([0x13, 0, 0, 0, ...List.filled(8, 0)]));
    }
    if (simdi.difference(_sonAlim).inSeconds > 30) kapat();
  }

  int get onaysizSayisi => _onaysiz.length;

  Future<P2PBaglanti> ac(int port) async {
    for (var i = 0; i < 3; i++) {
      try {
        return await _ac(port);
      } on TimeoutException {
        if (kapali || i == 2) throw const SocketException('Cihazda bağlantı açılamadı (zaman aşımı)');
      }
    }
    throw const SocketException('Cihazda bağlantı açılamadı');
  }

  Future<P2PBaglanti> _ac(int port) async {
    var realm = 1 + rastgeleSayi(0xFFFFFFFE);
    while (_baglantilar.containsKey(realm)) {
      realm = 1 + rastgeleSayi(0xFFFFFFFE);
    }
    final c = P2PBaglanti._(this, realm);
    _baglantilar[realm] = c;
    final tamam = Completer<void>();
    _acilan[realm] = tamam;
    gonder(_bayt([
      [0x11, 0, 0, 0],
      _u32([realm, 0, port]),
      [127, 0, 0, 1]
    ]));
    try {
      await tamam.future.timeout(const Duration(seconds: 6));
    } catch (_) {
      _baglantilar.remove(realm);
      _acilan.remove(realm);
      rethrow;
    }
    return c;
  }

  void kapat() {
    if (kapali) return;
    // cihaza açık bağlantıları kapattığımızı bildir (yoksa akışlar cihazda bir süre daha sürer)
    for (final realm in _baglantilar.keys.toList()) {
      final g = _bayt([
        [0x12, 0, 0, 0],
        _u32([realm, 0]),
        ascii.encode('DISC')
      ]);
      _yay(g);
      gonderilen += g.length;
      id++;
      sayac++;
    }
    kapali = true;
    for (final c in _baglantilar.values.toList()) {
      c._uzaktanKapandi();
    }
    _baglantilar.clear();
    _zamanlayici?.cancel();
    udp.kapat();
    kapaninca?.call();
  }
}

/// PTCP içindeki tek bir TCP bağlantısı.
class P2PBaglanti {
  final PtcpOturumu _s;
  final int realm;
  final _gelen = StreamController<Uint8List>();
  int _tamponBayt = 0;
  bool kapali = false;

  P2PBaglanti._(this._s, this.realm);

  /// Cihazdan gelen veri. Tüketici her parçayı işledikten sonra [tuketildi] çağırmalı.
  Stream<Uint8List> get veri => _gelen.stream;

  void tuketildi(int n) => _tamponBayt -= n;

  void _besle(Uint8List d) {
    if (kapali) return;
    _tamponBayt += d.length;
    _gelen.add(d);
  }

  void _uzaktanKapandi() {
    if (!kapali) {
      kapali = true;
      _gelen.close();
    }
  }

  Future<void> yaz(List<int> d) async {
    for (var i = 0; i < d.length; i += _maxParca) {
      final parca = d.sublist(i, i + _maxParca > d.length ? d.length : i + _maxParca);
      // tıkanıklık kontrolü: çok fazla onaylanmamış veri varsa bekle
      while (_s.onaysizSayisi > 256 && !_s.kapali) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      _s.gonder(_bayt([
        _u32([0x10000000 | parca.length, realm, 0]),
        parca
      ]));
    }
  }

  void kapat() {
    if (kapali) return;
    kapali = true;
    _s._baglantilar.remove(realm);
    if (!_s.kapali) {
      _s.gonder(_bayt([
        [0x12, 0, 0, 0],
        _u32([realm, 0]),
        ascii.encode('DISC')
      ]));
    }
    _gelen.close();
  }
}

// ------------------------------------------------------------------ el sıkışma

typedef DurumBildir = void Function(String mesaj);

/// SN üzerinden cihaza P2P oturumu kurar.
Future<(PtcpOturumu, Map<String, dynamic>)> p2pBaglan(String sn, String kullanici, String sifre,
    {DurumBildir? durum}) async {
  final say = durum ?? (_) {};
  final ip = (await InternetAddress.lookup(_anaSunucu, type: InternetAddressType.IPv4)).first;
  final ana = _Adres(ip, _anaPort);
  final bulut = _Bulut();

  var a = await _Udp.ac();
  Map<String, dynamic> bilgi = {};
  late _Adres aktarma;
  try {
    say('Dahua bulut sunucusuna bağlanılıyor…');
    await bulut.sor(a, ana, '/probe/p2psrv');
    var r = await bulut.sor(a, ana, '/online/p2psrv/$sn');
    if (r.kod >= 400 || r.al('US') == null) {
      throw P2PHatasi('Cihaz bulutta bulunamadı. SN numarasını ve cihazın internet bağlantısını kontrol edin.');
    }
    final p2psrv = _Adres.coz(r.al('US')!);

    say('Cihaz aranıyor…');
    final b = await _Udp.ac();
    try {
      r = await bulut.sor(b, p2psrv, '/probe/device/$sn');
      if (r.kod >= 400) throw P2PHatasi('Cihaz çevrimdışı görünüyor.');
      try {
        r = await bulut.sor(b, p2psrv, '/info/device/$sn', deneme: 1, sure: const Duration(seconds: 4));
        if (r.kod < 300) bilgi = _bilgiCoz(r.al('Info'));
      } on P2PHatasi {
        // bilgi alınamazsa tuzsuz devam edilir
      }
    } finally {
      b.kapat();
    }
    r = await bulut.sor(a, ana, '/online/relay');
    aktarma = _Adres.coz(r.al('Address')!);
  } catch (_) {
    a.kapat();
    rethrow;
  }

  final tuz = '${bilgi['randsalt'] ?? ''}';
  P2PHatasi? sonHata;
  for (final kimlikli in [false, true]) {
    try {
      return await _kanal(bulut, ana, aktarma, a, sn, kullanici, sifre, tuz, kimlikli, bilgi, say);
    } on _KimlikGerekli catch (e) {
      sonHata = e;
      a.kapat();
      a = await _Udp.ac();
    }
  }
  throw P2PHatasi(sonHata.toString());
}

Future<(PtcpOturumu, Map<String, dynamic>)> _kanal(_Bulut bulut, _Adres ana, _Adres aktarma, _Udp ajanUdp,
    String sn, String kullanici, String sifre, String tuz, bool kimlikli, Map<String, dynamic> bilgi,
    DurumBildir say) async {
  final dev = await _Udp.ac(); // cihazla konuşacak soket (p2p-channel aynı porttan gitmeli)
  try {
    final aid = rastgeleBayt(8);
    final yerel = '127.0.0.1:${dev.port}';
    var ipAdres = '<IpEncrpt>true</IpEncrpt><LocalAddr>$yerel</LocalAddr>';
    var kimlik = '';
    List<int>? key;
    int? nonce;
    if (kimlikli) {
      key = _parolaAnahtari(kullanici, sifre, tuz);
      nonce = rastgeleSayi(1 << 31);
      final enc = _adresSifrele(key, nonce, yerel);
      ipAdres = '<IpEncrptV2>true</IpEncrptV2><LocalAddr>$enc</LocalAddr>';
      kimlik = _cihazKimligi(kullanici, key, nonce, tuz, enc);
    }

    say('P2P kanalı açılıyor…');
    final kimlikHex = aid.map((x) => x.toRadixString(16)).join(' ');
    dev.gonder(
        bulut.kur('/device/$sn/p2p-channel',
            '<body>$kimlik<Identify>$kimlikHex</Identify>$ipAdres<version>5.0.0</version></body>'),
        ana);

    var r = await bulut.sor(ajanUdp, aktarma, '/relay/agent');
    final jeton = r.al('Token');
    final ajan = _Adres.coz(r.al('Agent')!);
    await bulut.sor(ajanUdp, ajan, '/relay/start/$jeton', govde: '<body><Client>:0</Client></body>');

    try {
      r = await _dhOku(dev, const Duration(seconds: 10));
    } on TimeoutException {
      throw P2PHatasi('Cihaz P2P isteğine yanıt vermedi.');
    }
    if (r.kod == 403 && !kimlikli) throw _KimlikGerekli('Cihaz kimlik doğrulaması istiyor');
    if (r.kod == 403 || r.kod == 401) throw P2PHatasi('Kullanıcı adı veya şifre hatalı.');
    if (r.kod >= 400) throw P2PHatasi('Cihaz bağlantıyı reddetti: ${r.kod} ${r.durum}');

    var cihazYerel = r.al('LocalAddr') ?? '';
    if (kimlikli && r.al('Nonce') != null) {
      try {
        cihazYerel = _adresCoz(key!, r.al('Nonce')!, cihazYerel);
      } catch (_) {}
    }
    final pub = _Adres.coz(r.al('PubAddr')!);
    if (kimlikli) kimlik = _cihazKimligi(kullanici, key!, r.al('Nonce') ?? nonce!, tuz);

    ajanUdp.gonder(
        bulut.kur('/device/$sn/relay-channel', '<body>$kimlik<agentAddr>$ajan</agentAddr></body>'), ana);
    // ajan sunucusundan "Server Nat Info" gelmesini bekle
    await _dhOku(ajanUdp, const Duration(seconds: 10));
    final aktarmaS = _Basit(ajanUdp, ajan);
    aktarmaS.gonder(_syncBody);
    await aktarmaS.oku(const Duration(seconds: 5));

    // ---- doğrudan delik açma (hole punching) dene
    say('Cihaza doğrudan bağlanılıyor…');
    try {
      final s = await _dogrudan(dev, pub, cihazYerel, aid, aktarmaS, kimlikli);
      ajanUdp.kapat();
      return (s, {'mode': 'p2p', ...bilgi});
    } on TimeoutException {
      // aktarma moduna geç
    } on P2PHatasi {
      // aktarma moduna geç
    }

    say('Aktarma sunucusu üzerinden bağlanılıyor…');
    dev.kapat();
    return (PtcpOturumu(ajanUdp, ajan, aktarmaS), {'mode': 'relay', ...bilgi});
  } catch (_) {
    dev.kapat();
    rethrow;
  }
}

Future<PtcpOturumu> _dogrudan(
    _Udp dev, _Adres pub, String cihazYerel, Uint8List aid, _Basit aktarmaS, bool kimlikli) async {
  aktarmaS.gonder([0x17, 0, 0, 0, ...List.filled(8, 0)]);
  final p = await aktarmaS.oku(const Duration(seconds: 5), bosuAtla: true);
  final imza = p.govde.sublist(12);
  aktarmaS.gonder();

  final caid = aid.map((x) => 0xFF - x).toList();
  final cerez = rastgeleBayt(4);
  final tid = rastgeleBayt(12);
  const sabit = [0xff, 0xfb, 0xff, 0xf7, 0xff, 0xfe];
  dev.gonder(
      _bayt([
        [0xff, 0xfe, 0xff, 0xe7],
        cerez,
        tid,
        [0x7f, 0xd5, 0xff, 0xf7],
        caid,
        sabit,
        _tersAdres(pub.ip, pub.port)
      ]),
      pub);
  final d = await dev.al(const Duration(seconds: 5), pub);
  final rtid = d.veri.sublist(8, 20);
  final yerel = _Adres.coz(cihazYerel);
  dev.gonder(
      _bayt([
        [0xfe, 0xfe, 0xff, 0xe7],
        cerez,
        rtid,
        [0x7f, 0xd6, 0xff, 0xf7],
        caid,
        sabit,
        _tersAdres(yerel.ip, yerel.port)
      ]),
      pub);
  if (kimlikli) {
    await dev.al(const Duration(seconds: 5), pub);
    final m = _bayt([
      [0xfe, 0xfe, 0xff, 0xf3],
      cerez,
      rtid,
      [0x7f, 0xd6, 0xff, 0xf7],
      caid,
      sabit,
      [0xa8, 0x13, 0x3f, 0x57, 0xfe, 0x37]
    ]);
    for (var i = 0; i < 5; i++) {
      dev.gonder(m, pub);
    }
  }
  // STUN benzeri yanıtları boşalt
  final son = DateTime.now().add(const Duration(seconds: 3));
  var n = 0;
  while (n < 5) {
    final kalan = son.difference(DateTime.now());
    if (kalan <= Duration.zero) break;
    try {
      await dev.al(kalan, pub);
      n++;
    } on TimeoutException {
      break;
    }
  }

  final s = _Basit(dev, pub);
  s.gonder(_syncBody);
  while (true) {
    final p = await s.oku(const Duration(seconds: 5));
    if (_ayni(p.govde, _syncBody)) break;
  }
  s.gonder([0x19, 0, 0, 0, ...List.filled(8, 0), ...imza]);
  final y = await s.oku(const Duration(seconds: 5), bosuAtla: true);
  if (y.govde.isEmpty || y.govde[0] != 0x1A) throw P2PHatasi('Cihaz doğrulaması başarısız');
  s.gonder([0x1b, 0, 0, 0, ...List.filled(8, 0)]);
  try {
    await s.oku(const Duration(seconds: 3));
  } on TimeoutException {
    // son onay gelmese de oturum kurulmuştur
  }
  return PtcpOturumu(dev, pub, s);
}

// ------------------------------------------------------------------ yerel köprü

/// P2P oturumunu yerel TCP portlarına bağlar: 127.0.0.1:<yerel> -> cihaz:<uzak>.
/// Oturum düşerse ilk yeni bağlantıda kendiliğinden yeniden kurulur.
class P2PTuneli {
  final String sn, kullanici, sifre;
  final DurumBildir? durum;
  PtcpOturumu? oturum;
  Map<String, dynamic> bilgi = {};
  final _portlar = <int, int>{};
  final _sunucular = <ServerSocket>[];
  Future<PtcpOturumu>? _kuruluyor;

  P2PTuneli(this.sn, this.kullanici, this.sifre, {this.durum});

  Future<PtcpOturumu> hazirla() {
    final o = oturum;
    if (o != null && !o.kapali) return Future.value(o);
    return _kuruluyor ??= _kur().whenComplete(() => _kuruluyor = null);
  }

  Future<PtcpOturumu> _kur() async {
    Object? hata;
    for (var deneme = 0; deneme < 3; deneme++) {
      try {
        final (o, b) = await p2pBaglan(sn, kullanici, sifre, durum: durum);
        oturum = o;
        bilgi = b;
        return o;
      } on P2PHatasi catch (e) {
        hata = e;
        if (e.mesaj.contains('hatalı') || e.mesaj.contains('bulunamadı')) break;
      } on TimeoutException {
        hata = P2PHatasi('Cihaza bağlanılamadı, tekrar deneniyor…');
      } on SocketException {
        hata = P2PHatasi('Cihaza bağlanılamadı, tekrar deneniyor…');
      }
      await Future.delayed(Duration(seconds: 1 + deneme));
    }
    throw hata!;
  }

  Future<int> ac(int uzakPort) async {
    final var_ = _portlar[uzakPort];
    if (var_ != null) return var_;
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((soket) => _kopru(soket, uzakPort));
    _sunucular.add(srv);
    return _portlar[uzakPort] = srv.port;
  }

  Future<void> _kopru(Socket soket, int uzakPort) async {
    soket.setOption(SocketOption.tcpNoDelay, true);
    P2PBaglanti c;
    try {
      c = await (await hazirla()).ac(uzakPort);
    } catch (_) {
      soket.destroy();
      return;
    }
    // telefon -> cihaz
    final yukari = soket.listen(null, cancelOnError: true);
    yukari.onData((d) {
      yukari.pause();
      c.yaz(d).then((_) => yukari.resume(), onError: (_) => soket.destroy());
    });
    yukari.onDone(c.kapat);
    yukari.onError((_) => c.kapat());
    // cihaz -> telefon (soket boşaldıkça devam eder)
    final asagi = c.veri.listen(null);
    asagi.onData((d) {
      soket.add(d);
      asagi.pause();
      soket.flush().then((_) {
        c.tuketildi(d.length);
        asagi.resume();
      }, onError: (_) {
        c.kapat();
      });
    });
    asagi.onDone(() => soket.destroy());
  }

  void kapat() {
    for (final s in _sunucular) {
      s.close();
    }
    _sunucular.clear();
    _portlar.clear();
    oturum?.kapat();
    oturum = null;
  }
}
