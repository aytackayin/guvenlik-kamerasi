// Canlı izleme: tüm kameralar ızgarada (alt akış), dokununca tek kamera (ana akış).
import 'package:flutter/material.dart';

import '../dahua/cihaz.dart';
import '../durum.dart';
import '../oynatici.dart';
import '../tema.dart';
import 'tek_kamera.dart';

class CanliEkrani extends StatelessWidget {
  final Durum durum;
  final VoidCallback ayarlaraGit;
  const CanliEkrani({super.key, required this.durum, required this.ayarlaraGit});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: durum,
      builder: (context, _) {
        final c = durum.cihaz;
        if (durum.baglanti != Baglanti.bagli || c == null) return BosDurum(durum: durum, ayarlaraGit: ayarlaraGit);
        final k = durum.gorunenKanallar;
        if (k.isEmpty) {
          return const Center(child: Text('Gösterilecek kamera yok.', style: TextStyle(color: Renk.soluk)));
        }
        return LayoutBuilder(builder: (context, s) {
          // telefonda dik: 1-2 sütun, yatay ya da tablet: daha fazla
          final sutun = k.length == 1 ? 1 : (s.maxWidth / 340).floor().clamp(2, 4);
          return GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: sutun, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 16 / 10),
            itemCount: k.length,
            itemBuilder: (context, i) => _Karo(cihaz: c, kanal: k[i], durum: durum),
          );
        });
      },
    );
  }
}

class _Karo extends StatelessWidget {
  final Cihaz cihaz;
  final Kanal kanal;
  final Durum durum;
  const _Karo({required this.cihaz, required this.kanal, required this.durum});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Material(
        color: Colors.black,
        child: InkWell(
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => TekKameraEkrani(durum: durum, kanalId: kanal.id))),
          child: Stack(fit: StackFit.expand, children: [
            IgnorePointer(child: Oynatici(adres: cihaz.rtspAdresi(kanal.id, alt: durum.ayarlar.hd(kanal.id, varsayilan: false) ? 0 : 1), sigdir: BoxFit.cover, gorunum: durum.ayarlar.gorunum(kanal))),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                decoration: const BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87])),
                child: Text(kanal.ad,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Bağlı değilken gösterilen durum ekranı (bağlanıyor / hata / ayar yok).
class BosDurum extends StatelessWidget {
  final Durum durum;
  final VoidCallback ayarlaraGit;
  const BosDurum({super.key, required this.durum, required this.ayarlaraGit});

  @override
  Widget build(BuildContext context) {
    final b = durum.baglanti;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (b == Baglanti.baglaniyor)
            const CircularProgressIndicator()
          else
            Icon(b == Baglanti.hata ? Icons.error_outline : Icons.videocam_off_outlined,
                size: 48, color: b == Baglanti.hata ? Renk.hata : Renk.soluk),
          const SizedBox(height: 16),
          Text(durum.mesaj.isEmpty ? 'Bağlı değil' : durum.mesaj,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 20),
          if (b != Baglanti.baglaniyor)
            Wrap(spacing: 12, runSpacing: 12, alignment: WrapAlignment.center, children: [
              if (durum.ayarlar.cihazTanimli)
                FilledButton.icon(onPressed: durum.baglan, icon: const Icon(Icons.refresh), label: const Text('Tekrar dene')),
              OutlinedButton.icon(onPressed: ayarlaraGit, icon: const Icon(Icons.settings), label: const Text('Ayarlar')),
            ]),
        ]),
      ),
    );
  }
}
