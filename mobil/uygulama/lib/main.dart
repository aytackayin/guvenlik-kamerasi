import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';

import 'ayarlar.dart';
import 'durum.dart';
import 'ekranlar/ayarlar_ekrani.dart';
import 'ekranlar/canli.dart';
import 'ekranlar/kayitlar.dart';
import 'ekranlar/zil_ekrani.dart';
import 'guncelleme.dart';
import 'tema.dart';
import 'yon.dart';
import 'zil_kopru.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final ayarlar = Ayarlar();
  await ayarlar.yukle();
  final durum = Durum(ayarlar);
  ZilKopru.baslat();
  runApp(Uygulama(durum: durum));
  if (ayarlar.cihazTanimli) durum.baglan();
  ZilKopru.servisiGuncelle();
  // yeni sürüm var mı (sessiz; varsa Ayarlar sekmesinde işaret çıkar)
  durum.guncelleme.denetle(sessiz: true);
}

final gezgin = GlobalKey<NavigatorState>();

class Uygulama extends StatelessWidget {
  final Durum durum;
  const Uygulama({super.key, required this.durum});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Güvenlik Kamerası',
      debugShowCheckedModeBanner: false,
      navigatorKey: gezgin,
      theme: tema(),
      // tarih/saat seçiciler ve sistem metinleri Türkçe
      locale: const Locale('tr'),
      supportedLocales: const [Locale('tr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: AnaEkran(durum: durum),
    );
  }
}

class AnaEkran extends StatefulWidget {
  final Durum durum;
  const AnaEkran({super.key, required this.durum});

  @override
  State<AnaEkran> createState() => _AnaEkranState();
}

class _AnaEkranState extends State<AnaEkran> with WidgetsBindingObserver {
  int _sekme = 0;
  StreamSubscription? _zilAbone;
  DateTime? _arkaPlan;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.durum.ayarlar.cihazTanimli) _sekme = 2;
    _zilAbone = ZilKopru.zilGeldi.listen(_zilGoster);
    ZilKopru.acilisZili().then((id) {
      if (id != null && id.isNotEmpty) _zilGoster(id);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _zilAbone?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // arka planda uzun kalınca P2P oturumu düşmüş olabilir: dönünce yeniden bağlan
    if (s == AppLifecycleState.paused) _arkaPlan = DateTime.now();
    if (s == AppLifecycleState.resumed && _arkaPlan != null) {
      final d = DateTime.now().difference(_arkaPlan!);
      _arkaPlan = null;
      if (d.inSeconds > 30 && widget.durum.ayarlar.cihazTanimli && widget.durum.baglanti != Baglanti.baglaniyor) {
        widget.durum.baglan();
      }
    }
  }

  void _sekmeSec(int i) {
    i == 1 ? donmeyeIzinVer() : dikKal(); // yalnız kayıtlarda döndürme (tam ekran)
    setState(() => _sekme = i);
  }

  void _zilGoster(String id) {
    final z = widget.durum.ayarlar.zilBul(id) ?? Zil(id, id == 'zil' ? 'Kapı zili' : id, 1);
    gezgin.currentState?.push(MaterialPageRoute(builder: (_) => ZilEkrani(durum: widget.durum, zil: z)));
  }

  @override
  Widget build(BuildContext context) {
    final sayfalar = [
      CanliEkrani(durum: widget.durum, ayarlaraGit: () => _sekmeSec(2)),
      KayitlarEkrani(durum: widget.durum, ayarlaraGit: () => _sekmeSec(2)),
      AyarlarEkrani(durum: widget.durum),
    ];
    const basliklar = ['Canlı İzleme', 'Kayıtlar', 'Ayarlar'];
    // kayıtlarda telefon yan çevrilince görüntü tam ekran: başlık ve alt çubuk gizlenir
    return ValueListenableBuilder<bool>(
      valueListenable: widget.durum.kayitTamEkran,
      builder: (context, tamEkran, _) {
    final tam = _sekme == 1 && tamEkran;
    return Scaffold(
      backgroundColor: tam ? Colors.black : null,
      appBar: tam ? null : AppBar(
        title: Text(basliklar[_sekme]),
        actions: [
          ListenableBuilder(
            listenable: widget.durum,
            builder: (_, _) {
              final b = widget.durum.baglanti;
              final renk = switch (b) {
                Baglanti.bagli => Renk.tamam,
                Baglanti.baglaniyor => Renk.uyari,
                Baglanti.hata => Renk.hata,
                Baglanti.yok => Renk.soluk,
              };
              return Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Tooltip(
                  message: widget.durum.mesaj,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(99),
                    onTap: b == Baglanti.baglaniyor ? null : widget.durum.baglan,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Icon(Icons.circle, size: 12, color: renk),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: IndexedStack(index: _sekme, children: [
        // görünmeyen sekmedeki oynatıcılar veri harcamasın
        _sekme == 0 ? sayfalar[0] : const SizedBox(),
        _sekme == 1 ? sayfalar[1] : const SizedBox(),
        sayfalar[2],
      ]),
      bottomNavigationBar: tam ? null : NavigationBar(
        selectedIndex: _sekme,
        onDestinationSelected: _sekmeSec,
        destinations: [
          const NavigationDestination(icon: Icon(Icons.videocam_outlined), selectedIcon: Icon(Icons.videocam), label: 'Canlı'),
          const NavigationDestination(icon: Icon(Icons.history), label: 'Kayıtlar'),
          NavigationDestination(
            icon: ListenableBuilder(
              listenable: widget.durum.guncelleme,
              builder: (_, _) => Badge(
                isLabelVisible: widget.durum.guncelleme.durum == GuncellemeDurumu.var_,
                child: Icon(_sekme == 2 ? Icons.settings : Icons.settings_outlined),
              ),
            ),
            label: 'Ayarlar',
          ),
        ],
      ),
    );
      },
    );
  }
}
