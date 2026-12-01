// Tek kamera: ana akış, iki parmakla yakınlaştırma, kare alma, HD/SD seçimi.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../durum.dart';
import '../kare.dart';
import '../oynatici.dart';
import '../tema.dart';
import '../yon.dart';
import 'kayitlar.dart';

class TekKameraEkrani extends StatefulWidget {
  final Durum durum;
  final int kanalId;
  final String? baslik; // zil ekranından açılınca ör. "Ön kapı"
  const TekKameraEkrani({super.key, required this.durum, required this.kanalId, this.baslik});

  @override
  State<TekKameraEkrani> createState() => _TekKameraEkraniState();
}

class _TekKameraEkraniState extends State<TekKameraEkrani> {
  Player? _p;
  late bool _hd = widget.durum.ayarlar.hd(widget.kanalId); // kamera başına hatırlanır
  GlobalKey _anahtar = GlobalKey();
  bool _cubukGizli = false;

  @override
  void initState() {
    super.initState();
    donmeyeIzinVer();
  }

  @override
  void dispose() {
    dikKal();
    super.dispose();
  }

  Future<void> _kareAl() async {
    final p = _p;
    final k = widget.durum.kanal(widget.kanalId);
    if (p == null || k == null) return;
    final m = ScaffoldMessenger.of(context);
    try {
      await kareKaydet(p, widget.durum.ayarlar.gorunum(k), kareAdi(k.ad, widget.durum.cihaz?.simdi() ?? DateTime.now()));
      m.showSnackBar(const SnackBar(content: Text('Kare galeriye kaydedildi')));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Kare kaydedilemedi: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.durum.cihaz;
    final k = widget.durum.kanal(widget.kanalId);
    if (c == null || k == null) {
      return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Cihaza bağlı değil', style: TextStyle(color: Renk.soluk))));
    }
    final yatay = MediaQuery.of(context).orientation == Orientation.landscape;
    sistemCubuklari(yatay);
    final gorsel = InteractiveViewer(
      maxScale: 6,
      child: Oynatici(
        key: _anahtar, // dönünce aynı oynatıcı kalsın (yeniden bağlanmasın)
        adres: c.rtspAdresi(k.id, alt: _hd ? 0 : 1),
        gorunum: widget.durum.ayarlar.gorunum(k),
        hazir: (p) => _p = p,
      ),
    );
    final arac = [
      IconButton(
        tooltip: _hd ? 'Düşük kaliteye geç (daha az veri)' : 'Yüksek kaliteye geç',
        onPressed: () {
          setState(() {
            _hd = !_hd;
            _anahtar = GlobalKey();
          });
          widget.durum.ayarlar.hdSec(k.id, _hd);
        },
        icon: Text(_hd ? 'HD' : 'SD', style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
      IconButton(tooltip: 'Kare al', onPressed: _kareAl, icon: const Icon(Icons.photo_camera_outlined)),
      IconButton(
        tooltip: 'Kayıtlar',
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => KayitlarSayfasi(durum: widget.durum, ilkKanal: k.id))),
        icon: const Icon(Icons.history),
      ),
    ];
    if (yatay) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          onTap: () => setState(() => _cubukGizli = !_cubukGizli),
          child: Stack(children: [
            Positioned.fill(child: gorsel),
            if (!_cubukGizli)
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
                      Expanded(child: Text(widget.baslik ?? k.ad, overflow: TextOverflow.ellipsis)),
                      ...arac,
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.baslik ?? k.ad), actions: arac),
      body: Column(children: [
        GoruntuKutusu(
          oran: widget.durum.ayarlar.gorunum(k),
          child: Stack(fit: StackFit.expand, children: [
            ClipRect(child: gorsel),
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
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('İki parmakla yakınlaştırın. Tam ekran için telefonu yan çevirin ya da ⛶ düğmesine basın.',
              textAlign: TextAlign.center, style: TextStyle(color: Renk.soluk)),
        ),
      ]),
    );
  }
}

