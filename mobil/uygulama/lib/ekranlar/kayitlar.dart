// Kayıtlar: kamera ve gün seçilir, zaman çizelgesinde dokunulan andan oynatılır.
// Telefon yan çevrilince (ya da tam ekran düğmesiyle) görüntü canlıdaki gibi tam ekran olur.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../dahua/cihaz.dart';
import '../durum.dart';
import '../kare.dart';
import '../oynatici.dart';
import '../tema.dart';
import '../yon.dart';
import 'canli.dart';
import 'indirme_paneli.dart';
import 'kayit_denetim.dart';

/// Kayıtlar ekranı ayrı sayfa olarak açıldığında (ör. tek kameradan): tam ekranda başlık gizlenir.
class KayitlarSayfasi extends StatelessWidget {
  final Durum durum;
  final int? ilkKanal;
  const KayitlarSayfasi({super.key, required this.durum, this.ilkKanal});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: durum.kayitTamEkran,
      builder: (context, tam, _) => Scaffold(
        backgroundColor: tam ? Colors.black : null,
        appBar: tam ? null : AppBar(title: const Text('Kayıtlar')),
        body: KayitlarEkrani(durum: durum, ilkKanal: ilkKanal),
      ),
    );
  }
}

class KayitlarEkrani extends StatefulWidget {
  final Durum durum;
  final int? ilkKanal;
  final VoidCallback? ayarlaraGit;
  const KayitlarEkrani({super.key, required this.durum, this.ilkKanal, this.ayarlaraGit});

  @override
  State<KayitlarEkrani> createState() => _KayitlarEkraniState();
}

class _KayitlarEkraniState extends State<KayitlarEkrani> {
  int? _kanal;
  DateTime _gun = DateTime.now();
  List<KayitParcasi> _parcalar = [];
  bool _yukleniyor = false;
  String? _hata;
  DateTime? _bas; // açık akışın başladığı an
  Duration _konum = Duration.zero;
  Player? _p;
  double _hiz = 1;
  bool _baslat = true; // yeni akış oynayarak mı, duraklatılmış mı açılsın
  String? _adres;
  StreamSubscription? _konumAbone;
  final _kaydir = ScrollController();
  bool _cubuk = true; // tam ekranda denetimler görünür mü
  Timer? _gizle;
  static const _saatGenislik = 96.0;

  @override
  void initState() {
    super.initState();
    _kanal = widget.ilkKanal;
    final c = widget.durum.cihaz;
    if (c != null) _gun = c.simdi();
    WidgetsBinding.instance.addPostFrameCallback((_) => _yukle());
  }

  @override
  void dispose() {
    final tam = widget.durum.kayitTamEkran;
    WidgetsBinding.instance.addPostFrameCallback((_) => tam.value = false);
    _konumAbone?.cancel();
    _gizle?.cancel();
    _kaydir.dispose();
    super.dispose();
  }



  Future<void> _yukle() async {
    final c = widget.durum.cihaz;
    final kanallar = widget.durum.gorunenKanallar;
    if (c == null || kanallar.isEmpty) return;
    _kanal ??= kanallar.first.id;
    setState(() {
      _yukleniyor = true;
      _hata = null;
      _parcalar = [];
    });
    final bas = DateTime(_gun.year, _gun.month, _gun.day);
    try {
      final p = await c.kayitlariBul(_kanal!, bas, bas.add(const Duration(days: 1)));
      if (!mounted) return;
      setState(() => _parcalar = p);
    } on CihazHatasi catch (e) {
      if (mounted) setState(() => _hata = e.mesaj);
    } finally {
      if (mounted) setState(() => _yukleniyor = false);
    }
    // en son kayda kaydır (çizelge yükleme bitince çizildiği için bir kare sonra)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _parcalar.isEmpty || !_kaydir.hasClients) return;
      final x = _xKonumu(_parcalar.last.son) - MediaQuery.of(context).size.width * .75;
      _kaydir.jumpTo(x.clamp(0, _kaydir.position.maxScrollExtent));
    });
  }

  double _xKonumu(DateTime t) =>
      (t.difference(DateTime(_gun.year, _gun.month, _gun.day)).inSeconds / 3600) * _saatGenislik;

  DateTime? get _anlik => _bas?.add(_konum);

  bool get _oynuyor => _p?.state.playing ?? false;

  /// Dokunulan anı kayda oturtur ve oradan oynatır.
  void _oynat(DateTime t) {
    if (_parcalar.isEmpty) {
      _bilgi('Bu gün için kayıt yok');
      return;
    }
    final hedef = _oturt(t);
    if (hedef == null) {
      _bilgi('Bu saatten sonra kayıt yok');
      return;
    }
    if (hedef != t) _bilgi('O anda kayıt yok, ${_saatYazi(hedef)} kaydı açılıyor');
    _ac(hedef, oynat: true);
  }

  /// Kayıt varsa o an, boşluksa sonraki kaydın başı; sonrasında kayıt yoksa null.
  DateTime? _oturt(DateTime t) {
    for (final p in _parcalar) {
      if (!t.isBefore(p.bas) && t.isBefore(p.son)) return t;
      if (p.bas.isAfter(t)) return p.bas;
    }
    return null;
  }

  /// Verilen andan yeni akış açar. [oynat] verilmezse şimdiki oynat/duraklat durumu korunur.
  Future<void> _ac(DateTime t, {bool? oynat}) async {
    final c = widget.durum.cihaz;
    final k = _kanal;
    if (c == null || k == null) return;
    final baslat = oynat ?? (_adres == null || _oynuyor);
    final adres = await kayitAdresi(c, k, t, _hiz); // kayıt cihazı yalnız ana akışı (HD) kaydeder
    if (!mounted) return;
    setState(() {
      _bas = t;
      _konum = Duration.zero;
      _baslat = baslat;
      _adres = adres;
    });
  }

  /// İleri/geri atlama. Önce mpv'nin önbelleğinde denenir (anında, duraklatma bozulmaz);
  /// önbellekte yoksa o andan yeni akış açılır, oynat/duraklat durumu korunur.
  Future<void> _atla(int sn) async {
    final p = _p, a = _anlik;
    if (p == null || a == null) return;
    final once = p.state.position;
    try {
      await (p.platform as NativePlayer).command(['seek', '$sn', 'relative+exact']);
      await Future.delayed(const Duration(milliseconds: 500));
      final fark = p.state.position - once;
      if ((fark.inMilliseconds - sn * 1000).abs() < 1500) return;
    } catch (_) {
      // önbellekte değil
    }
    final hedef = _oturt(a.add(Duration(seconds: sn)));
    if (hedef != null) _ac(hedef);
  }

  void _kare(bool ileri) {
    final p = _p;
    if (p == null) return;
    // kare adımı oynatmayı duraklatır; geri adım mpv'nin geri sarılabilir önbelleğiyle yapılır
    (p.platform as NativePlayer).command([ileri ? 'frame-step' : 'frame-back-step']);
  }

  void _hizSec(double h) {
    _hiz = h;
    final a = _anlik;
    if (a != null) _ac(a);
    setState(() {});
  }


  Future<void> _indirmePaneli(Cihaz c, Kanal k) async {
    final varsayilan = _anlik ?? _parcalar.last.son.subtract(const Duration(minutes: 1));
    final secim = await indirmeAraligiSec(context, gun: _gun, bas: varsayilan, anlik: _anlik);
    if (secim == null || !mounted) return;
    widget.durum.indirmeler.baslat(c, k, secim.$1, secim.$2, widget.durum.ayarlar.gorunum(k));
    _bilgi('İndirme başladı; bitince galeriye kaydedilecek');
  }

  /// Kayıttaki o anın karesini galeriye PNG olarak kaydeder (oynatıcının çözdüğü tam çözünürlüklü kare).
  Future<void> _kareAl(Kanal k) async {
    final p = _p, t = _anlik;
    if (p == null || t == null) return;
    try {
      await kareKaydet(p, widget.durum.ayarlar.gorunum(k), kareAdi(k.ad, t));
      _bilgi('Kare galeriye kaydedildi (${_saatYazi(t)})');
    } catch (e) {
      _bilgi('Kare kaydedilemedi: $e');
    }
  }

  void _bilgi(String t) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t), duration: const Duration(seconds: 2)));
  }

  Future<void> _gunSec() async {
    final c = widget.durum.cihaz;
    final simdi = c?.simdi() ?? DateTime.now();
    final g = await showDatePicker(
        context: context, initialDate: _gun, firstDate: simdi.subtract(const Duration(days: 365)), lastDate: simdi);
    if (g != null) {
      setState(() {
        _gun = g;
        _bas = null;
        _adres = null;
      });
      _yukle();
    }
  }

  void _cubuguGoster() {
    setState(() => _cubuk = true);
    _gizle?.cancel();
    _gizle = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _cubuk = false);
    });
  }

  Widget _oynatici(Kanal k, {bool boyut = true}) => Oynatici(
        key: GlobalObjectKey(_adres!), // dik/yatay geçişte aynı oynatıcı kalsın
        adres: _adres!,
        kayit: true,
        baslat: _baslat,
        boyutGoster: boyut,
        gorunum: widget.durum.ayarlar.gorunum(k),
        hazir: (Player p) {
          _p = p;
          p.setRate(_hiz);
          _konumAbone?.cancel();
          _konumAbone = p.stream.position.listen((d) {
            if (mounted) setState(() => _konum = d);
          });
        },
      );

  Widget _denetim({bool koyu = false}) => KayitDenetim(
        oynatici: _p,
        etkin: _anlik != null,
        atla: (sn) {
          _atla(sn);
          if (koyu) _cubuguGoster();
        },
        kareGeri: () => _kare(false),
        kareIleri: () => _kare(true),
        hiz: _hiz,
        hizSec: _hizSec,
        koyu: koyu,
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.durum,
      builder: (context, _) {
        final c = widget.durum.cihaz;
        if (widget.durum.baglanti != Baglanti.bagli || c == null) {
          return BosDurum(durum: widget.durum, ayarlaraGit: widget.ayarlaraGit ?? () {});
        }
        final kanallar = widget.durum.gorunenKanallar;
        if (_kanal == null && kanallar.isNotEmpty) {
          _kanal = kanallar.first.id;
          WidgetsBinding.instance.addPostFrameCallback((_) => _yukle());
        }
        final k = widget.durum.kanal(_kanal ?? 0);
        final yatay = MediaQuery.of(context).orientation == Orientation.landscape;
        final tam = yatay && _adres != null;
        sistemCubuklari(tam);
        if (widget.durum.kayitTamEkran.value != tam) {
          WidgetsBinding.instance.addPostFrameCallback((_) => widget.durum.kayitTamEkran.value = tam);
        }
        if (yatay && _adres != null && k != null) return _tamEkran(k);
        return _dik(c, k, kanallar);
      },
    );
  }

  Widget _tamEkran(Kanal k) {
    final t = _anlik;
    return ColoredBox(
      color: Colors.black,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _cubuk ? setState(() => _cubuk = false) : _cubuguGoster(),
        child: Stack(fit: StackFit.expand, children: [
          InteractiveViewer(maxScale: 6, child: _oynatici(k, boyut: false)),
          if (_cubuk) ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                color: Colors.black54,
                child: SafeArea(
                  bottom: false,
                  child: Row(children: [
                    IconButton(
                      tooltip: 'Tam ekrandan çık',
                      icon: const Icon(Icons.fullscreen_exit, color: Colors.white),
                      onPressed: tamEkrandanCik,
                    ),
                    Expanded(child: Text(k.ad, overflow: TextOverflow.ellipsis)),
                    IconButton(
                      tooltip: 'Kare al',
                      icon: const Icon(Icons.photo_camera_outlined, color: Colors.white),
                      onPressed: () => _kareAl(k),
                    ),
                    if (t != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 16),
                        child: Text(_saatYazi(t),
                            style: const TextStyle(fontSize: 18, fontFeatures: [FontFeature.tabularFigures()])),
                      ),
                  ]),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: SafeArea(top: false, child: _denetim(koyu: true)),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _dik(Cihaz c, Kanal? k, List<Kanal> kanallar) {
    return ListView(padding: EdgeInsets.zero, children: [
      GoruntuKutusu(
        oran: k == null ? 16 / 9 : widget.durum.ayarlar.gorunum(k),
        child: _adres == null || k == null
            ? const ColoredBox(
                color: Colors.black,
                child: Center(
                    child: Text('Aşağıdaki çizelgeden bir ana dokunun',
                        style: TextStyle(color: Renk.soluk), textAlign: TextAlign.center)))
            : Stack(fit: StackFit.expand, children: [
                _oynatici(k),
                Positioned(
                  right: 52,
                  bottom: 4,
                  child: IconButton(
                    tooltip: 'Kare al',
                    style: IconButton.styleFrom(backgroundColor: Colors.black45),
                    onPressed: () => _kareAl(k),
                    icon: const Icon(Icons.photo_camera_outlined, color: Colors.white),
                  ),
                ),
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: IconButton(
                    tooltip: 'Tam ekran',
                    style: IconButton.styleFrom(backgroundColor: Colors.black45),
                    onPressed: tamEkranaGec,
                    icon: const Icon(Icons.fullscreen, color: Colors.white),
                  ),
                ),
              ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: Row(children: [
          Expanded(
            child: DropdownButtonFormField<int>(
              initialValue: _kanal,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Kamera', isDense: true),
              items: [for (final x in kanallar) DropdownMenuItem(value: x.id, child: Text(x.ad, overflow: TextOverflow.ellipsis))],
              onChanged: (v) {
                setState(() {
                  _kanal = v;
                  _bas = null;
                  _adres = null;
                });
                _yukle();
              },
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _gunSec,
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text('${_2(_gun.day)}.${_2(_gun.month)}.${_gun.year}'),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: Column(children: [
          Text(_anlik == null ? '--:--:--' : _saatYazi(_anlik!),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(height: 6),
          _denetim(),
        ]),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 76,
        child: _yukleniyor
            ? const Center(child: CircularProgressIndicator())
            : _hata != null
                ? Center(child: Text(_hata!, style: const TextStyle(color: Renk.hata)))
                : SingleChildScrollView(
                    controller: _kaydir,
                    scrollDirection: Axis.horizontal,
                    child: GestureDetector(
                      onTapUp: (d) {
                        final sn = (d.localPosition.dx / _saatGenislik * 3600).round();
                        _oynat(DateTime(_gun.year, _gun.month, _gun.day).add(Duration(seconds: sn)));
                      },
                      child: CustomPaint(
                        size: const Size(_saatGenislik * 24, 76),
                        painter: _Cizelge(_parcalar, DateTime(_gun.year, _gun.month, _gun.day), _anlik),
                      ),
                    ),
                  ),
      ),
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(spacing: 16, runSpacing: 6, children: [
          _isaret(Renk.kayit, 'Kayıt'),
          _isaret(Renk.olay, 'Hareket / olay'),
          if (!_yukleniyor && _hata == null && _parcalar.isEmpty)
            const Text('Bu gün için kayıt yok', style: TextStyle(color: Renk.soluk)),
        ]),
      ),
      if (k != null && _parcalar.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: FilledButton.tonalIcon(
            onPressed: () => _indirmePaneli(c, k),
            icon: const Icon(Icons.download),
            label: const Text('Kırp ve indir'),
          ),
        ),
      IndirmeListesi(indirmeler: widget.durum.indirmeler),
    ]);
  }

  Widget _isaret(Color r, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 12, height: 12, decoration: BoxDecoration(color: r, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(t, style: const TextStyle(color: Renk.soluk)),
      ]);
}

String _2(int n) => n.toString().padLeft(2, '0');
String _saatYazi(DateTime t) => '${_2(t.hour)}:${_2(t.minute)}:${_2(t.second)}';

class _Cizelge extends CustomPainter {
  final List<KayitParcasi> parcalar;
  final DateTime gun;
  final DateTime? imlec;
  _Cizelge(this.parcalar, this.gun, this.imlec);

  @override
  void paint(Canvas c, Size s) {
    final saat = s.width / 24;
    double x(DateTime t) => t.difference(gun).inSeconds / 3600 * saat;
    c.drawRect(Offset.zero & s, Paint()..color = Renk.panel);
    final cubuk = Rect.fromLTWH(0, 30, s.width, 30);
    c.drawRect(cubuk, Paint()..color = Renk.panel3);
    for (final p in parcalar) {
      final r = Rect.fromLTRB(x(p.bas).clamp(0, s.width), cubuk.top, x(p.son).clamp(0, s.width), cubuk.bottom);
      c.drawRect(r, Paint()..color = p.olay ? Renk.olay : Renk.kayit);
    }
    final cizgi = Paint()..color = Renk.cizgi;
    for (var h = 0; h <= 24; h++) {
      final hx = h * saat;
      c.drawLine(Offset(hx, 22), Offset(hx, 30), cizgi);
      if (h < 24) {
        final tp = TextPainter(
            text: TextSpan(text: '${_2(h)}:00', style: const TextStyle(color: Renk.soluk, fontSize: 11)),
            textDirection: TextDirection.ltr)
          ..layout();
        tp.paint(c, Offset(hx + 4, 6));
      }
    }
    final i = imlec;
    if (i != null) {
      final ix = x(i);
      c.drawLine(Offset(ix, 24), Offset(ix, s.height), Paint()
        ..color = Renk.canli
        ..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(_Cizelge o) => o.parcalar != parcalar || o.imlec != imlec || o.gun != gun;
}
