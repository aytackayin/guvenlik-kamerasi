// Ayarlar: cihaz bağlantısı, kameralar, kapı zili, hakkında.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../ayarlar.dart';
import '../durum.dart';
import '../guncelleme.dart';
import '../tema.dart';
import '../zil_kopru.dart';
import 'qr_okuyucu.dart';

class AyarlarEkrani extends StatefulWidget {
  final Durum durum;
  const AyarlarEkrani({super.key, required this.durum});

  @override
  State<AyarlarEkrani> createState() => _AyarlarEkraniState();
}

class _AyarlarEkraniState extends State<AyarlarEkrani> with WidgetsBindingObserver {
  Ayarlar get a => widget.durum.ayarlar;
  late final _sn = TextEditingController(text: a.sn);
  late final _kul = TextEditingController(text: a.kullanici);
  late final _sif = TextEditingController(text: a.sifre);
  late final _ip = TextEditingController(text: a.ip);
  late final _sunucu = TextEditingController(text: a.zilSunucu);
  late final _konu = TextEditingController(text: a.zilKonu);
  bool _sifreGoster = false;
  Map<String, bool> _izin = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _izinleriOku();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _izinleriOku(); // izin ekranından dönünce
  }

  Future<void> _izinleriOku() async {
    final i = await ZilKopru.izinler();
    if (mounted) setState(() => _izin = i);
  }

  void _mesaj(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _cihaziKaydet() async {
    if (_sn.text.trim() != a.sn || _ip.text.trim() != a.ip) a.aktifKanallar = null; // başka cihaz: yeniden tara
    a.sn = _sn.text.trim();
    a.kullanici = _kul.text.trim();
    a.sifre = _sif.text;
    a.ip = _ip.text.trim();
    if (a.sn.isEmpty && a.ip.isEmpty) return _mesaj('SN numarasını girin');
    await a.kaydet();
    FocusManager.instance.primaryFocus?.unfocus();
    widget.durum.baglan();
    _mesaj('Kaydedildi, bağlanılıyor…');
  }

  Future<void> _zilKaydet() async {
    a.zilSunucu = _sunucu.text.trim().isEmpty ? 'https://ntfy.sh' : _sunucu.text.trim();
    a.zilKonu = _konu.text.trim();
    await a.kaydet();
    await ZilKopru.servisiGuncelle();
    setState(() {});
  }

  Future<void> _zilDuzenle([Zil? z]) async {
    final kanallar = widget.durum.cihaz?.kanallar ?? [];
    final ad = TextEditingController(text: z?.ad ?? '');
    final id = TextEditingController(text: z?.id ?? '');
    var kanal = z?.kanal ?? (kanallar.isNotEmpty ? kanallar.first.id : 1);
    final sonuc = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, ayarla) => AlertDialog(
          title: Text(z == null ? 'Zil ekle' : 'Zili düzenle'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: ad, decoration: const InputDecoration(labelText: 'Ad (ör. Ön kapı)')),
              const SizedBox(height: 12),
              TextField(
                controller: id,
                decoration: const InputDecoration(labelText: 'Kimlik (ör. on-kapi)', helperText: 'Boşluksuz, küçük harf'),
              ),
              const SizedBox(height: 12),
              if (kanallar.isEmpty)
                TextField(
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Kamera numarası'),
                  controller: TextEditingController(text: '$kanal'),
                  onChanged: (v) => kanal = int.tryParse(v) ?? kanal,
                )
              else
                DropdownButtonFormField<int>(
                  initialValue: kanallar.any((k) => k.id == kanal) ? kanal : kanallar.first.id,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Açılacak kamera'),
                  items: [for (final k in kanallar) DropdownMenuItem(value: k.id, child: Text(k.ad))],
                  onChanged: (v) => ayarla(() => kanal = v ?? kanal),
                ),
            ]),
          ),
          actions: [
            if (z != null)
              TextButton(onPressed: () => Navigator.pop(ctx, 'sil'), child: const Text('Sil', style: TextStyle(color: Renk.hata))),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'kaydet'), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    if (sonuc == null) return;
    if (sonuc == 'sil') {
      a.ziller.remove(z);
    } else {
      final kimlik = _kimlik(id.text.isEmpty ? ad.text : id.text);
      if (kimlik.isEmpty) return _mesaj('Zil için bir ad girin');
      final isim = ad.text.trim().isEmpty ? kimlik : ad.text.trim();
      if (z == null) {
        a.ziller.add(Zil(kimlik, isim, kanal));
      } else {
        z
          ..id = kimlik
          ..ad = isim
          ..kanal = kanal;
      }
    }
    await _zilKaydet();
  }

  String _kimlik(String t) {
    const tr = {'ç': 'c', 'ğ': 'g', 'ı': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u'};
    final s = t.trim().toLowerCase().split('').map((c) => tr[c] ?? c).join();
    return s.replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');
  }

  Future<void> _zilDene(Zil z) async {
    try {
      final r = await http.get(Uri.parse(a.zilAdresi(z.id))).timeout(const Duration(seconds: 10));
      _mesaj(r.statusCode < 300 ? 'Deneme gönderildi, birkaç saniye içinde zil çalmalı' : 'Sunucu hata verdi (${r.statusCode})');
    } catch (e) {
      _mesaj('Gönderilemedi: internet bağlantısını kontrol edin');
    }
  }

  Widget _baslik(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
        child: Text(t, style: const TextStyle(color: Renk.soluk, fontWeight: FontWeight.w600, letterSpacing: .3)),
      );

  @override
  Widget build(BuildContext context) {
    final kanallar = widget.durum.cihaz?.kanallar ?? [];
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      _baslik('CİHAZ BAĞLANTISI'),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            TextField(
                controller: _sn,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'SN (Seri numarası)',
                  hintText: 'Örn. 1A2B3C4D5E6F7G8',
                  suffixIcon: IconButton(
                    tooltip: 'QR ile oku',
                    icon: const Icon(Icons.qr_code_scanner),
                    onPressed: () async {
                      final q = await qrIleOku(context);
                      if (q == null) return;
                      final okunan = <String>[];
                      if (q.sn != null) {
                        _sn.text = q.sn!;
                        okunan.add('SN');
                      }
                      if (q.ip != null) {
                        _ip.text = q.ip!;
                        okunan.add('IP');
                      }
                      if (q.kullanici != null) {
                        _kul.text = q.kullanici!;
                        okunan.add('kullanıcı adı');
                      }
                      if (q.sifre != null) {
                        _sif.text = q.sifre!;
                        okunan.add('şifre');
                      }
                      setState(() {});
                      _mesaj('${q.ad ?? 'Cihaz'}: ${okunan.join(', ')} dolduruldu. "Kaydet ve bağlan"a basın.');
                    },
                  ),
                )),
            const SizedBox(height: 12),
            TextField(controller: _kul, decoration: const InputDecoration(labelText: 'Kullanıcı adı')),
            const SizedBox(height: 12),
            TextField(
              controller: _sif,
              obscureText: !_sifreGoster,
              decoration: InputDecoration(
                labelText: 'Şifre',
                suffixIcon: IconButton(
                  tooltip: _sifreGoster ? 'Gizle' : 'Göster',
                  icon: Icon(_sifreGoster ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _sifreGoster = !_sifreGoster),
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: a.mod,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Bağlantı yolu'),
              items: const [
                DropdownMenuItem(value: 'auto', child: Text('Otomatik (önerilen)')),
                DropdownMenuItem(value: 'p2p', child: Text('Sadece internet (P2P, SN ile)')),
                DropdownMenuItem(value: 'lan', child: Text('Sadece yerel ağ (IP ile)')),
              ],
              onChanged: (v) => setState(() => a.mod = v ?? 'auto'),
            ),
            if (a.mod == 'lan') ...[
              const SizedBox(height: 12),
              TextField(
                  controller: _ip,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Yerel IP adresi', hintText: 'Boş bırakılırsa SN ile aranır')),
            ],
            const SizedBox(height: 16),
            SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                    onPressed: _cihaziKaydet, icon: const Icon(Icons.link), label: const Text('Kaydet ve bağlan'))),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: widget.durum,
              builder: (_, _) => Text(widget.durum.mesaj,
                  style: TextStyle(color: widget.durum.baglanti == Baglanti.hata ? Renk.hata : Renk.soluk)),
            ),
          ]),
        ),
      ),
      if (kanallar.isNotEmpty) ...[
        _baslik('KAMERALAR'),
        Card(
          child: Column(children: [
            for (final k in kanallar)
              SwitchListTile(
                title: Text(k.ad),
                subtitle: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (!k.aktif) const Text('Son 2 günde kayıt yok', style: TextStyle(color: Renk.soluk)),
                  DropdownButton<String>(
                    value: a.oranSecimi(k.id),
                    isDense: true,
                    underline: const SizedBox(),
                    items: [
                      DropdownMenuItem(
                          value: 'oto', child: Text('Oran: otomatik (${k.gorunumOrani < 1.5 ? '4:3' : '16:9'})')),
                      const DropdownMenuItem(value: '4:3', child: Text('Oran: 4:3')),
                      const DropdownMenuItem(value: '16:9', child: Text('Oran: 16:9')),
                    ],
                    onChanged: (v) async {
                      await a.oranSec(k.id, v ?? 'oto');
                      setState(() {});
                      widget.durum.yenile();
                    },
                  ),
                ]),
                value: (a.bosKanallariGoster || k.aktif) && !a.gizliKanallar.contains(k.id),
                onChanged: (v) async {
                  if (v && !k.aktif) a.bosKanallariGoster = true;
                  v ? a.gizliKanallar.remove(k.id) : a.gizliKanallar.add(k.id);
                  await a.kaydet();
                  setState(() {});
                  widget.durum.yenile();
                },
              ),
          ]),
        ),
      ],
      _baslik('KAPI ZİLİ'),
      Card(
        child: Column(children: [
          SwitchListTile(
            title: const Text('Zil çalınca telefonu çaldır'),
            subtitle: const Text('Shelly ya da Home Assistant zil bildirimini gönderir, telefonda gelen arama gibi çalar.'),
            value: a.zilAcik,
            onChanged: (v) async {
              a.zilAcik = v;
              if (v && _izin['bildirim'] == false) await ZilKopru.izinIste('bildirim');
              await _zilKaydet();
              _izinleriOku();
            },
          ),
          if (a.zilAcik) ...[
            for (final (tur, metin) in [
              ('bildirim', 'Bildirim izni verilmemiş'),
              ('tamEkran', 'Kilit ekranında tam ekran zil izni verilmemiş'),
              ('pil', 'Pil tasarrufu zili geciktirebilir'),
            ])
              if (_izin[tur] == false)
                ListTile(
                  leading: const Icon(Icons.warning_amber, color: Renk.uyari),
                  title: Text(metin),
                  trailing: TextButton(onPressed: () => ZilKopru.izinIste(tur), child: const Text('Düzelt')),
                ),
            const Divider(height: 1),
            for (final z in a.ziller)
              ListTile(
                leading: const Icon(Icons.doorbell_outlined),
                title: Text(z.ad),
                subtitle: Text('${z.id} · ${widget.durum.kanal(z.kanal)?.ad ?? 'Kamera ${z.kanal}'}'),
                onTap: () => _zilDuzenle(z),
                trailing: TextButton(onPressed: () => _zilDene(z), child: const Text('Dene')),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Zil ekle'),
              onTap: () => _zilDuzenle(),
            ),
            if (a.ziller.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Shelly\'de: Ayarlar → Actions (Eylemler) → zil girişine "URL çağır" ekleyip aşağıdaki adresi yapıştırın.',
                      style: TextStyle(color: Renk.soluk)),
                  for (final z in a.ziller)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(children: [
                        Expanded(
                          child: SelectableText(a.zilAdresi(z.id),
                              style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                        ),
                        IconButton(
                          tooltip: 'Kopyala',
                          icon: const Icon(Icons.copy, size: 20),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: a.zilAdresi(z.id)));
                            _mesaj('${z.ad} adresi kopyalandı');
                          },
                        ),
                      ]),
                    ),
                ]),
              ),
            ],
            ExpansionTile(
              title: const Text('Gelişmiş'),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                const Text(
                    'Bildirimler ntfy üzerinden gelir. Konu adı parola gibidir; kimseyle paylaşmayın. '
                    'İsterseniz Home Assistant ya da kendi ntfy sunucunuzu yazabilirsiniz.',
                    style: TextStyle(color: Renk.soluk)),
                const SizedBox(height: 12),
                TextField(controller: _sunucu, decoration: const InputDecoration(labelText: 'ntfy sunucusu')),
                const SizedBox(height: 12),
                TextField(controller: _konu, decoration: const InputDecoration(labelText: 'Konu (gizli)')),
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: _zilKaydet, child: const Text('Kaydet'))),
              ],
            ),
          ],
        ]),
      ),
      _baslik('HAKKINDA'),
      Card(
        child: ListenableBuilder(
          listenable: widget.durum.guncelleme,
          builder: (context, _) {
            final g = widget.durum.guncelleme;
            final sur = g.durum;
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Güvenlik Kamerası ${g.surum}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                const Text('© Aytaç KAYIN · github.com/aytackayin/guvenlik-kamerasi', style: TextStyle(color: Renk.soluk)),
                const SizedBox(height: 12),
                if (g.mesaj != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(g.mesaj!,
                        style: TextStyle(color: sur == GuncellemeDurumu.hata ? Renk.hata : sur == GuncellemeDurumu.var_ ? Renk.tamam : Renk.soluk)),
                  ),
                if (sur == GuncellemeDurumu.indiriliyor) ...[
                  LinearProgressIndicator(value: g.oran > 0 ? g.oran : null),
                  const SizedBox(height: 8),
                ],
                if (sur == GuncellemeDurumu.var_ && (g.notlar ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(g.notlar!, style: const TextStyle(color: Renk.soluk)),
                  ),
                Wrap(spacing: 12, runSpacing: 8, children: [
                  if (sur == GuncellemeDurumu.var_)
                    FilledButton.icon(
                      onPressed: g.indirVeKur,
                      icon: const Icon(Icons.system_update),
                      label: Text('Güncelle${g.boyutMb > 0 ? ' (${g.boyutMb} MB)' : ''}'),
                    )
                  else if (sur == GuncellemeDurumu.kuruluyor)
                    FilledButton.icon(onPressed: () => g.kur(), icon: const Icon(Icons.install_mobile), label: const Text('Kur'))
                  else
                    OutlinedButton.icon(
                      onPressed: sur == GuncellemeDurumu.denetleniyor || sur == GuncellemeDurumu.indiriliyor ? null : g.denetle,
                      icon: sur == GuncellemeDurumu.denetleniyor
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.refresh),
                      label: const Text('Güncellemeleri denetle'),
                    ),
                ]),
              ]),
            );
          },
        ),
      ),
    ]);
  }
}
