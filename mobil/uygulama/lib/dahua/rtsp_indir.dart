// Kayıttan bir aralığı yeniden kodlamadan indirir: kendi RTSP istemcimiz kaydı cihazdan
// "Rate-Control: no" ile (ağın izin verdiği hızda) ister, RTP paketlerinden H.264/H.265
// karelerini toplar ve ham akış + kare dizini olarak diske yazar. MP4'e Android'in
// MediaMuxer'ı çevirir (Donustur.kt). Telefondaki libmpv'de dosya yazıcı olmadığı için.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cihaz.dart';

class HamKayit {
  final String kodek; // 'avc' ya da 'hevc'
  final List<Uint8List> parametreler; // SPS/PPS(/VPS), başlangıç kodu olmadan
  final String akisYolu; // Annex-B (00 00 00 01 + NAL) kareler art arda
  final List<List<int>> kareler; // [ofset, boyut, zaman_us, anahtar(0/1)]
  HamKayit(this.kodek, this.parametreler, this.akisYolu, this.kareler);
}

class RtspIndirici {
  final Cihaz cihaz;
  final int kanal;
  final DateTime bas, son;
  final void Function(double oran) ilerleme;
  bool iptal = false;

  RtspIndirici(this.cihaz, this.kanal, this.bas, this.son, this.ilerleme);

  late Socket _s;
  final _gelen = BytesBuilder(copy: false);
  Uint8List _tampon = Uint8List(0);
  int _okunan = 0;
  Completer<void>? _bekle;
  bool _bitti = false;
  int _cseq = 0;
  String? _oturum;
  DigestOzet? _ozet;

  Future<HamKayit> indir(String akisYolu) async {
    final (h, p) = await cihaz.rtspUcu();
    _s = await Socket.connect(h, p, timeout: const Duration(seconds: 15));
    _s.listen((d) {
      _gelen.add(d);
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
    });
    final dosya = await File(akisYolu).open(mode: FileMode.write);
    try {
      final url = cihaz.kayitYolu(kanal, bas, son);
      await _iste('OPTIONS', url);
      final (_, sdp) = await _iste('DESCRIBE', url, ek: 'Accept: application/sdp\r\n');
      final iz = _sdpCoz(sdp, url);
      final (basliklar, _) = await _iste('SETUP', iz.kontrol,
          ek: 'Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n');
      _oturum = RegExp(r'^Session:\s*([^;\r\n]+)', multiLine: true, caseSensitive: false).firstMatch(basliklar)?.group(1);
      await _iste('PLAY', url, ek: 'Range: npt=0.000-\r\nRate-Control: no\r\n');
      return await _topla(iz, dosya, akisYolu);
    } finally {
      await dosya.close();
      try {
        _s.write('TEARDOWN ${cihaz.kayitYolu(kanal, bas, son)} RTSP/1.0\r\nCSeq: ${++_cseq}\r\n'
            '${_oturum != null ? 'Session: $_oturum\r\n' : ''}\r\n');
        await _s.flush();
      } catch (_) {}
      _s.destroy();
    }
  }

  // ------------------------------------------------ RTSP istekleri

  Future<(String, String)> _iste(String yontem, String url, {String ek = ''}) async {
    for (var deneme = 0; deneme < 2; deneme++) {
      final yetki = _ozet?.baslik(yontem, url, cihaz.a.kullanici, cihaz.a.sifre);
      _s.write('$yontem $url RTSP/1.0\r\nCSeq: ${++_cseq}\r\nUser-Agent: GuvenlikKamerasi\r\n'
          '${yetki != null ? 'Authorization: $yetki\r\n' : ''}'
          '${_oturum != null ? 'Session: $_oturum\r\n' : ''}$ek\r\n');
      await _s.flush();
      final (kod, basliklar, govde) = await _yanit();
      if (kod == 401 && deneme == 0) {
        final h = RegExp(r'^WWW-Authenticate:\s*(Digest .*)$', multiLine: true, caseSensitive: false)
            .firstMatch(basliklar)
            ?.group(1);
        if (h != null) {
          _ozet = DigestOzet.coz(h.trim());
          continue;
        }
      }
      if (kod == 401) throw CihazHatasi('Kullanıcı adı veya şifre hatalı.');
      if (kod >= 400) throw CihazHatasi('Cihaz kaydı vermedi ($yontem $kod)');
      return (basliklar, govde);
    }
    throw CihazHatasi('Cihaz kaydı vermedi');
  }

  Future<(int, String, String)> _yanit() async {
    // araya karışmış RTP paketlerini atla
    while (true) {
      final ilk = (await _oku(1))[0];
      if (ilk == 0x24) {
        final b = await _oku(3);
        await _oku((b[1] << 8) | b[2]);
        continue;
      }
      final bas = BytesBuilder()..addByte(ilk);
      while (true) {
        bas.addByte((await _oku(1))[0]);
        final t = bas.length;
        if (t >= 4) {
          final x = bas.toBytes();
          if (x[t - 4] == 13 && x[t - 3] == 10 && x[t - 2] == 13 && x[t - 1] == 10) break;
        }
      }
      final metin = latin1.decode(bas.toBytes());
      final uz = int.tryParse(RegExp(r'^Content-Length:\s*(\d+)', multiLine: true, caseSensitive: false)
                  .firstMatch(metin)
                  ?.group(1) ??
              '0') ??
          0;
      final govde = uz > 0 ? utf8.decode(await _oku(uz), allowMalformed: true) : '';
      final kod = int.tryParse(metin.split(' ').elementAtOrNull(1) ?? '') ?? 0;
      return (kod, metin, govde);
    }
  }

  Future<Uint8List> _oku(int n) async {
    while (_tampon.length - _okunan < n) {
      if (_gelen.isNotEmpty) {
        final yeni = _gelen.takeBytes();
        final kalan = _tampon.length - _okunan;
        final b = Uint8List(kalan + yeni.length)
          ..setRange(0, kalan, _tampon, _okunan)
          ..setRange(kalan, kalan + yeni.length, yeni);
        _tampon = b;
        _okunan = 0;
        continue;
      }
      if (_bitti) throw const SocketException('bağlantı kapandı');
      await (_bekle ??= Completer<void>()).future.timeout(const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException('Cihazdan veri gelmiyor'));
    }
    final out = Uint8List.sublistView(_tampon, _okunan, _okunan + n);
    _okunan += n;
    return out;
  }

  // ------------------------------------------------ SDP

  _Iz _sdpCoz(String sdp, String url) {
    String? kodek, kontrol, fmtp;
    var videoda = false;
    for (final s in const LineSplitter().convert(sdp)) {
      if (s.startsWith('m=')) videoda = s.startsWith('m=video');
      if (!videoda) continue;
      final rtpmap = RegExp(r'^a=rtpmap:\d+\s+(H264|H265|HEVC)/', caseSensitive: false).firstMatch(s);
      if (rtpmap != null) kodek = rtpmap.group(1)!.toUpperCase() == 'H264' ? 'avc' : 'hevc';
      if (s.startsWith('a=control:')) kontrol = s.substring(10).trim();
      if (s.startsWith('a=fmtp:')) fmtp = s;
    }
    if (kodek == null) throw CihazHatasi('Kayıttaki video biçimi desteklenmiyor');
    var k = kontrol ?? '';
    if (!k.startsWith('rtsp://')) k = url.endsWith('/') ? '$url$k' : '$url/$k';
    final ps = <Uint8List>[];
    if (fmtp != null) {
      final anahtarlar = kodek == 'avc' ? ['sprop-parameter-sets'] : ['sprop-vps', 'sprop-sps', 'sprop-pps'];
      for (final a in anahtarlar) {
        final m = RegExp('$a=([^;\\s]+)').firstMatch(fmtp);
        if (m == null) continue;
        for (final b in m.group(1)!.split(',')) {
          try {
            ps.add(base64.decode(base64.normalize(b)));
          } catch (_) {}
        }
      }
    }
    return _Iz(kodek, k, ps);
  }

  // ------------------------------------------------ RTP -> kareler

  Future<HamKayit> _topla(_Iz iz, RandomAccessFile dosya, String yol) async {
    final hevc = iz.kodek == 'hevc';
    final parametre = <int, Uint8List>{}; // NAL türü -> son görülen
    for (final p in iz.parametreler) {
      parametre[_tur(p, hevc)] = p;
    }
    final kareler = <List<int>>[];
    var ofset = 0;
    int? ilkZaman;
    var sonZamanUs = -1;
    final toplamUs = son.difference(bas).inMicroseconds;
    // birikmekte olan kare
    int? kareZamani;
    final kareNal = <Uint8List>[];
    var kareAnahtar = false;
    BytesBuilder? parca; // bölünmüş NAL (FU)

    Future<void> kareyiYaz() async {
      if (kareZamani == null || kareNal.isEmpty) {
        kareNal.clear();
        return;
      }
      if (kareler.isEmpty && !kareAnahtar) {
        kareNal.clear(); // ilk anahtar kareye kadar atla
        return;
      }
      ilkZaman ??= kareZamani;
      var us = (((kareZamani! - ilkZaman!) & 0xFFFFFFFF) * 1000000 ~/ 90000);
      if (us <= sonZamanUs) us = sonZamanUs + 1;
      sonZamanUs = us;
      final b = BytesBuilder(copy: false);
      for (final n in kareNal) {
        b.add(const [0, 0, 0, 1]); // MediaMuxer başlangıç kodlu (Annex-B) girdi bekler
        b.add(n);
      }
      final veri = b.takeBytes();
      await dosya.writeFrom(veri);
      kareler.add([ofset, veri.length, us, kareAnahtar ? 1 : 0]);
      ofset += veri.length;
      kareNal.clear();
      kareAnahtar = false;
      ilerleme((us / toplamUs).clamp(0, 1).toDouble());
    }

    void nalEkle(Uint8List n) {
      if (n.isEmpty) return;
      final t = _tur(n, hevc);
      final parametreMi = hevc ? (t >= 32 && t <= 34) : (t == 7 || t == 8);
      if (parametreMi) {
        parametre[t] = n;
        return; // MP4'te kodek bilgisine yazılır
      }
      if (hevc ? (t >= 16 && t <= 21) : t == 5) kareAnahtar = true;
      if (hevc ? t == 35 : t == 9) return; // erişim birimi ayıracı
      kareNal.add(n);
    }

    try {
      while (!iptal) {
        final ilk = (await _oku(1))[0];
        if (ilk != 0x24) {
          // RTSP iletisi (ör. akış bitti bildirimi): başlığı atla
          continue;
        }
        final b = await _oku(3);
        final paket = await _oku((b[1] << 8) | b[2]);
        if (b[0] != 0 || paket.length < 12) continue; // yalnız video RTP (kanal 0)
        final cc = paket[0] & 0x0F;
        final uzanti = (paket[0] & 0x10) != 0;
        final zaman = (paket[4] << 24) | (paket[5] << 16) | (paket[6] << 8) | paket[7];
        var i = 12 + cc * 4;
        if (uzanti && paket.length >= i + 4) i += 4 + ((paket[i + 2] << 8) | paket[i + 3]) * 4;
        if (i >= paket.length) continue;
        final yuk = Uint8List.sublistView(paket, i);

        if (kareZamani != null && zaman != kareZamani) await kareyiYaz();
        kareZamani = zaman;

        if (!hevc) {
          final t = yuk[0] & 0x1F;
          if (t == 24) {
            var j = 1;
            while (j + 2 <= yuk.length) {
              final n = (yuk[j] << 8) | yuk[j + 1];
              j += 2;
              if (j + n > yuk.length) break;
              nalEkle(Uint8List.fromList(yuk.sublist(j, j + n)));
              j += n;
            }
          } else if (t == 28 && yuk.length > 2) {
            final basla = (yuk[1] & 0x80) != 0, bit = (yuk[1] & 0x40) != 0;
            if (basla) parca = BytesBuilder()..addByte((yuk[0] & 0xE0) | (yuk[1] & 0x1F));
            parca?.add(Uint8List.sublistView(yuk, 2));
            if (bit && parca != null) {
              nalEkle(parca!.takeBytes());
              parca = null;
            }
          } else {
            nalEkle(Uint8List.fromList(yuk));
          }
        } else {
          final t = (yuk[0] >> 1) & 0x3F;
          if (t == 48 && yuk.length > 2) {
            var j = 2;
            while (j + 2 <= yuk.length) {
              final n = (yuk[j] << 8) | yuk[j + 1];
              j += 2;
              if (j + n > yuk.length) break;
              nalEkle(Uint8List.fromList(yuk.sublist(j, j + n)));
              j += n;
            }
          } else if (t == 49 && yuk.length > 3) {
            final basla = (yuk[2] & 0x80) != 0, bit = (yuk[2] & 0x40) != 0;
            final tur = yuk[2] & 0x3F;
            if (basla) {
              parca = BytesBuilder()
                ..addByte((yuk[0] & 0x81) | (tur << 1))
                ..addByte(yuk[1]);
            }
            parca?.add(Uint8List.sublistView(yuk, 3));
            if (bit && parca != null) {
              nalEkle(parca!.takeBytes());
              parca = null;
            }
          } else {
            nalEkle(Uint8List.fromList(yuk));
          }
        }
        if (ilkZaman != null && ((zaman - ilkZaman!) & 0xFFFFFFFF) * 1000000 ~/ 90000 >= toplamUs) break;
      }
    } on SocketException {
      // cihaz akışı bitirdi
    } on TimeoutException {
      if (kareler.isEmpty) rethrow;
    }
    await kareyiYaz();
    final ps = hevc ? [32, 33, 34] : [7, 8];
    if (ps.any((t) => !parametre.containsKey(t))) throw CihazHatasi('Kayıtta kodek bilgisi bulunamadı');
    if (kareler.isEmpty) throw CihazHatasi('Bu aralıkta kayıt alınamadı');
    return HamKayit(iz.kodek, [for (final t in ps) parametre[t]!], yol, kareler);
  }

  static int _tur(Uint8List n, bool hevc) => hevc ? (n[0] >> 1) & 0x3F : n[0] & 0x1F;
}

class _Iz {
  final String kodek, kontrol;
  final List<Uint8List> parametreler;
  _Iz(this.kodek, this.kontrol, this.parametreler);
}
