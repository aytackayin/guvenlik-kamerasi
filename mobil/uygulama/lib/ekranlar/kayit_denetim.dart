// Kayıt oynatma denetimleri: kare geri/ileri, ±3 sn, ±10 sn, oynat/duraklat, hız (1×–8×).
// Kayıtlar ekranının dik ve tam ekran görünümü aynı denetimleri kullanır.
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../dahua/cihaz.dart';

const hizlar = [1.0, 2.0, 4.0, 8.0];

/// Oynatma adresi. 1×'ten hızlıda cihaz kaydı hızlı göndermeli (Rate-Control: no),
/// yoksa mpv'nin hızlanacak verisi olmaz.
Future<String> kayitAdresi(Cihaz c, int kanal, DateTime bas, double hiz) async {
  if (hiz <= 1) return c.rtspAdresi(kanal, bas: bas);
  return c.hizliKayitAdresi(kanal, bas, bas.add(const Duration(hours: 6)));
}

class KayitDenetim extends StatelessWidget {
  final Player? oynatici;
  final bool etkin;
  final void Function(int saniye) atla;
  final VoidCallback kareGeri, kareIleri;
  final double hiz;
  final void Function(double) hizSec;
  final bool koyu; // tam ekranda yarı saydam zemin

  const KayitDenetim({
    super.key,
    required this.oynatici,
    required this.etkin,
    required this.atla,
    required this.kareGeri,
    required this.kareIleri,
    required this.hiz,
    required this.hizSec,
    this.koyu = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = oynatici;
    final stil = IconButton.styleFrom(
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.all(8),
      backgroundColor: koyu ? Colors.black54 : null,
    );
    Widget dugme(String ipucu, Widget simge, VoidCallback f, {bool dolgulu = true}) => dolgulu
        ? IconButton.filledTonal(tooltip: ipucu, style: stil, onPressed: etkin ? f : null, icon: simge)
        : IconButton(tooltip: ipucu, style: stil, onPressed: etkin ? f : null, icon: simge);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, runSpacing: 4, children: [
        dugme('Bir kare geri', const Icon(Icons.skip_previous), kareGeri, dolgulu: false),
        dugme('10 sn geri', const Icon(Icons.replay_10), () => atla(-10)),
        dugme('3 sn geri', const _SayiliSimge(Icons.replay, '3'), () => atla(-3)),
        StreamBuilder<bool>(
          stream: p?.stream.playing,
          initialData: p?.state.playing ?? false,
          builder: (_, s) => IconButton.filled(
            tooltip: s.data == true ? 'Duraklat' : 'Oynat',
            style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
            iconSize: 30,
            onPressed: etkin && p != null ? p.playOrPause : null,
            icon: Icon(s.data == true ? Icons.pause : Icons.play_arrow),
          ),
        ),
        dugme('3 sn ileri', const _SayiliSimge(Icons.replay, '3', ayna: true), () => atla(3)),
        dugme('10 sn ileri', const Icon(Icons.forward_10), () => atla(10)),
        dugme('Bir kare ileri', const Icon(Icons.skip_next), kareIleri, dolgulu: false),
      ]),
      const SizedBox(height: 8),
      Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 8, children: [
        SegmentedButton<double>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            backgroundColor: koyu ? Colors.black54 : null,
          ),
          segments: [for (final h in hizlar) ButtonSegment(value: h, label: Text('${h.toInt()}×'))],
          selected: {hiz},
          onSelectionChanged: etkin ? (s) => hizSec(s.first) : null,
        ),
      ]),
    ]);
  }
}

/// Ortasında saniye yazan döndürme simgesi (3 sn için hazır simge yok).
class _SayiliSimge extends StatelessWidget {
  final IconData simge;
  final String sayi;
  final bool ayna;
  const _SayiliSimge(this.simge, this.sayi, {this.ayna = false});

  @override
  Widget build(BuildContext context) {
    final renk = IconTheme.of(context).color;
    return SizedBox(
      width: 24,
      height: 24,
      child: Stack(alignment: Alignment.center, children: [
        Transform.flip(flipX: ayna, child: Icon(simge, size: 24)),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(sayi, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: renk)),
        ),
      ]),
    );
  }
}
