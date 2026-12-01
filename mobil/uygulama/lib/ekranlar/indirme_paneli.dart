// "Kırp ve indir": aralık seçimi ve süren indirmelerin listesi.
import 'package:flutter/material.dart';

import '../indirme.dart';
import '../tema.dart';

String _2(int n) => n.toString().padLeft(2, '0');
String _saat(DateTime t) => '${_2(t.hour)}:${_2(t.minute)}:${_2(t.second)}';

/// Başlangıç ve bitiş saatini seçtirir. Dönen değer: (başlangıç, bitiş).
/// [anlik] verilirse "Oynatılan an" düğmesi o anı yazar.
Future<(DateTime, DateTime)?> indirmeAraligiSec(BuildContext context,
    {required DateTime gun, required DateTime bas, DateTime? anlik}) {
  var b = bas;
  var s = bas.add(const Duration(minutes: 1));
  String? uyari;

  Widget satir(BuildContext ctx, String ad, DateTime t, void Function(DateTime) degis) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          SizedBox(width: 72, child: Text(ad)),
          IconButton.filledTonal(
            tooltip: '10 sn geri',
            onPressed: () => degis(t.subtract(const Duration(seconds: 10))),
            icon: const Icon(Icons.remove),
          ),
          Expanded(
            child: TextButton(
              onPressed: () async {
                final x = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(t));
                if (x != null) degis(DateTime(gun.year, gun.month, gun.day, x.hour, x.minute));
              },
              child: Text(_saat(t), style: const TextStyle(fontSize: 20, fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ),
          IconButton.filledTonal(
            tooltip: '10 sn ileri',
            onPressed: () => degis(t.add(const Duration(seconds: 10))),
            icon: const Icon(Icons.add),
          ),
          if (anlik != null)
            IconButton(
              tooltip: 'Oynatılan anı yaz',
              onPressed: () => degis(anlik),
              icon: const Icon(Icons.my_location),
            ),
        ]),
      );

  return showModalBottomSheet<(DateTime, DateTime)>(
    context: context,
    backgroundColor: Renk.panel,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, ayarla) {
        final sure = s.difference(b);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Kırp ve indir', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              const Text('Video galeriye MP4 olarak kaydedilir (sessiz). Saate dokunarak saat seçebilirsiniz.',
                  style: TextStyle(color: Renk.soluk)),
              const SizedBox(height: 16),
              satir(ctx, 'Başlangıç', b, (t) => ayarla(() => b = t)),
              satir(ctx, 'Bitiş', s, (t) => ayarla(() => s = t)),
              const SizedBox(height: 4),
              Text(
                sure.inSeconds > 0
                    ? 'Süre: ${sure.inMinutes > 0 ? '${sure.inMinutes} dk ' : ''}${sure.inSeconds % 60} sn'
                    : 'Bitiş, başlangıçtan sonra olmalı',
                style: TextStyle(color: sure.inSeconds > 0 ? Renk.soluk : Renk.hata),
              ),
              if (uyari != null) Text(uyari!, style: const TextStyle(color: Renk.hata)),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç'))),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      if (sure.inSeconds <= 0) return;
                      if (sure > const Duration(hours: 2)) {
                        ayarla(() => uyari = 'En çok 2 saatlik bölüm indirilebilir');
                        return;
                      }
                      Navigator.pop(ctx, (b, s));
                    },
                    icon: const Icon(Icons.download),
                    label: const Text('İndir'),
                  ),
                ),
              ]),
            ]),
          ),
        );
      },
    ),
  );
}

/// Süren ve biten indirmeler.
class IndirmeListesi extends StatelessWidget {
  final Indirmeler indirmeler;
  const IndirmeListesi({super.key, required this.indirmeler});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: indirmeler,
      builder: (context, _) {
        if (indirmeler.liste.isEmpty) return const SizedBox();
        return Card(
          child: Column(children: [
            ListTile(
              title: const Text('İndirmeler'),
              trailing: indirmeler.liste.any((i) => i.durum != IndirmeDurumu.suruyor)
                  ? TextButton(onPressed: indirmeler.temizle, child: const Text('Temizle'))
                  : null,
            ),
            for (final i in indirmeler.liste)
              ListTile(
                leading: switch (i.durum) {
                  IndirmeDurumu.suruyor => SizedBox(
                      width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3, value: i.oran > 0 ? i.oran : null)),
                  IndirmeDurumu.bitti => const Icon(Icons.check_circle, color: Renk.tamam),
                  IndirmeDurumu.hata => const Icon(Icons.error, color: Renk.hata),
                  IndirmeDurumu.iptal => const Icon(Icons.cancel, color: Renk.soluk),
                },
                title: Text('${_saat(i.bas)} – ${_saat(i.son)}'),
                subtitle: Text(i.mesaj,
                    style: TextStyle(color: i.durum == IndirmeDurumu.hata ? Renk.hata : Renk.soluk)),
                trailing: i.durum == IndirmeDurumu.suruyor
                    ? IconButton(tooltip: 'İptal', onPressed: i.iptal, icon: const Icon(Icons.close))
                    : null,
              ),
          ]),
        );
      },
    );
  }
}
