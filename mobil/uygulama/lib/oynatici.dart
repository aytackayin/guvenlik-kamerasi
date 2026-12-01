// RTSP görüntü kutusu (media_kit / libmpv). Bağlantı koparsa kendiliğinden yeniden dener.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'tema.dart';

class Oynatici extends StatefulWidget {
  final String adres;
  /// Ekrandaki en/boy oranı (ör. 4/3). Verilirse görüntü bu orana gerilir: Dahua "N" kiplerinde
  /// pikseller kare olmadığından görüntü uzun görünür.
  final double? gorunum;
  final BoxFit sigdir;
  final void Function(Player)? hazir;
  final bool boyutGoster; // köşede çözünürlük (ör. 1280×720)
  final bool kayit; // kayıt oynatma: geri sarılabilir önbellek (kare geri, kısa atlamalar)
  final bool baslat; // false: ilk kareyi gösterip duraklatılmış bekler
  final VoidCallback? acilamadi; // cihaz akışı hiç vermediyse (ör. kaydedilmemiş alt akış)

  const Oynatici({super.key, required this.adres, this.gorunum, this.sigdir = BoxFit.contain, this.hazir, this.boyutGoster = false, this.kayit = false, this.baslat = true, this.acilamadi});

  @override
  State<Oynatici> createState() => _OynaticiState();
}

class _OynaticiState extends State<Oynatici> {
  late final Player _p;
  late final VideoController _vc;
  final _abonelik = <StreamSubscription>[];
  bool _oynuyor = false;
  String? _boyut;
  String? _hata;
  Timer? _bekci;
  Duration _sonKonum = Duration.zero;
  DateTime _sonIlerleme = DateTime.now();

  @override
  void initState() {
    super.initState();
    _p = Player(configuration: const PlayerConfiguration(bufferSize: 8 * 1024 * 1024, logLevel: MPVLogLevel.warn));
    _vc = VideoController(_p);
    _ayarla();
    _abonelik.add(_p.stream.width.listen((w) {
      if (w != null && w > 0 && !_oynuyor && mounted) setState(() => _oynuyor = true);
    }));
    _abonelik.add(_p.stream.height.listen((h) {
      final w = _p.state.width;
      if (w != null && h != null && w > 0 && mounted) setState(() => _boyut = '$w×$h');
    }));
    // libmpv uyarıları logcat'e (adb logcat | grep mpv) — sorun ayıklamak için
    _abonelik.add(_p.stream.log.listen((l) {
      debugPrint('mpv ${l.level} ${l.prefix}: ${l.text.trim()}');
      if (l.text.contains('avformat_open_input() failed') && !_oynuyor) widget.acilamadi?.call();
    }));
    _abonelik.add(_p.stream.position.listen((d) {
      if (d != _sonKonum) {
        _sonKonum = d;
        _sonIlerleme = DateTime.now();
      }
    }));
    // libmpv çözücü uyarılarını da "error" olarak bildirir; bunlar akışı durdurmaz.
    // Yeniden açma kararını yalnızca bekçi verir: görüntü gerçekten donarsa ya da akış biterse.
    _abonelik.add(_p.stream.completed.listen((bitti) {
      if (bitti && mounted) _yenidenAc('Bağlantı koptu, tekrar deneniyor…');
    }));
    _bekci = Timer.periodic(const Duration(seconds: 3), (_) {
      // duraklatılmışken konum ilerlemez; bu bir donma değildir
      if (!_p.state.playing && _oynuyor) _sonIlerleme = DateTime.now();
      final dur = DateTime.now().difference(_sonIlerleme);
      if (dur > Duration(seconds: _oynuyor ? 12 : 25)) _yenidenAc('Görüntü alınamadı, tekrar deneniyor…');
    });
    widget.hazir?.call(_p);
  }

  Future<void> _ayarla() async {
    final n = _p.platform;
    if (n is NativePlayer) {
      // canlı görüntüde gecikmeyi düşük tut; RTSP'yi TCP üzerinden iste (P2P tüneli yalnız TCP taşır)
      await n.setProperty('demuxer-lavf-o', 'rtsp_transport=tcp');
      if (widget.kayit) {
        // geri sarılabilir önbellek: kare geri ve kısa atlamalar akışı yeniden açmadan yapılır
        await n.setProperty('cache', 'yes');
        await n.setProperty('demuxer-seekable-cache', 'yes');
        await n.setProperty('demuxer-max-bytes', '64MiB');
        await n.setProperty('demuxer-max-back-bytes', '128MiB');
      } else {
        await n.setProperty('profile', 'low-latency');
        await n.setProperty('cache', 'no');
      }
      await n.setProperty('network-timeout', '15');
    }
    await _p.setVolume(0);
    await _p.open(Media(widget.adres), play: widget.baslat);
  }

  void _yenidenAc(String mesaj) {
    if (!mounted) return;
    setState(() {
      _hata = mesaj;
      _oynuyor = false;
    });
    _sonIlerleme = DateTime.now();
    _p.open(Media(widget.adres), play: widget.baslat);
  }

  @override
  void didUpdateWidget(Oynatici old) {
    super.didUpdateWidget(old);
    if (old.adres != widget.adres) {
      setState(() {
        _oynuyor = false;
        _hata = null;
      });
      _sonIlerleme = DateTime.now();
      _p.open(Media(widget.adres), play: widget.baslat);
    }
  }

  @override
  void dispose() {
    _bekci?.cancel();
    for (final a in _abonelik) {
      a.cancel();
    }
    _p.dispose();
    super.dispose();
  }

  Widget _goruntu() {
    final g = widget.gorunum;
    if (g == null) return Video(controller: _vc, controls: NoVideoControls, fit: widget.sigdir, fill: Colors.black);
    final v = Video(controller: _vc, controls: NoVideoControls, fit: BoxFit.fill, fill: Colors.black);
    if (widget.sigdir == BoxFit.cover) {
      return ClipRect(child: FittedBox(fit: BoxFit.cover, child: SizedBox(width: 1000 * g, height: 1000, child: v)));
    }
    return Center(child: AspectRatio(aspectRatio: g, child: v));
  }

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(color: Colors.black, child: _goruntu()),
      if (widget.boyutGoster && _oynuyor && _boyut != null)
        Positioned(
          top: 8,
          left: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
            child: Text(_boyut!, style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ),
        ),
      if (!_oynuyor)
        Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(height: 8),
            Text(_hata ?? 'Görüntü açılıyor…', style: const TextStyle(color: Renk.soluk, fontSize: 12)),
          ]),
        ),
    ]);
  }
}

/// Görüntü alanı: kameranın oranında, ama dikey kameralarda ekranın en çok ~%42'si kadar yüksek
/// (altındaki denetimler ekranın dışına itilmesin diye).
class GoruntuKutusu extends StatelessWidget {
  final double oran;
  final Widget child;
  const GoruntuKutusu({super.key, required this.oran, required this.child});

  @override
  Widget build(BuildContext context) {
    final ekran = MediaQuery.of(context).size;
    final yukseklik = (ekran.width / oran).clamp(0.0, ekran.height * .42);
    return SizedBox(width: double.infinity, height: yukseklik, child: ColoredBox(color: Colors.black, child: child));
  }
}
