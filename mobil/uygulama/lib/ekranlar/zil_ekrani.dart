// Zil çaldığında açılan tam ekran: "Kamerayı aç" ya da "Kapat".
import 'package:flutter/material.dart';

import '../ayarlar.dart';
import '../durum.dart';
import '../tema.dart';
import '../zil_kopru.dart';
import 'tek_kamera.dart';

class ZilEkrani extends StatefulWidget {
  final Durum durum;
  final Zil zil;
  const ZilEkrani({super.key, required this.durum, required this.zil});

  @override
  State<ZilEkrani> createState() => _ZilEkraniState();
}

class _ZilEkraniState extends State<ZilEkrani> with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void initState() {
    super.initState();
    // görüntü hazır olsun diye bağlantıyı şimdiden kur
    if (widget.durum.baglanti != Baglanti.bagli) widget.durum.baglan();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _ac() {
    ZilKopru.sustur();
    Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => TekKameraEkrani(durum: widget.durum, kanalId: widget.zil.kanal, baslik: widget.zil.ad)));
  }

  void _kapat() {
    ZilKopru.sustur();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Renk.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Spacer(),
            ScaleTransition(
              scale: Tween(begin: .9, end: 1.1).animate(CurvedAnimation(parent: _anim, curve: Curves.easeInOut)),
              child: Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(shape: BoxShape.circle, color: Renk.vurgu.withValues(alpha: .18)),
                child: const Icon(Icons.doorbell, size: 72, color: Renk.vurgu),
              ),
            ),
            const SizedBox(height: 28),
            Text(widget.zil.ad, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            const Text('Kapı zili çalıyor', style: TextStyle(color: Renk.soluk, fontSize: 16)),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: widget.durum,
              builder: (_, _) => Text(
                  widget.durum.baglanti == Baglanti.bagli ? 'Kamera hazır' : widget.durum.mesaj,
                  style: const TextStyle(color: Renk.soluk, fontSize: 12)),
            ),
            const Spacer(),
            SizedBox(
              width: double.infinity,
              height: 64,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Renk.tamam, foregroundColor: Colors.white, textStyle: const TextStyle(fontSize: 18)),
                onPressed: _ac,
                icon: const Icon(Icons.videocam, size: 28),
                label: const Text('Kamerayı aç'),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: OutlinedButton.icon(onPressed: _kapat, icon: const Icon(Icons.close), label: const Text('Kapat')),
            ),
          ]),
        ),
      ),
    );
  }
}
