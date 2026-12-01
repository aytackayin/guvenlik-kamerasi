// Cihaz bilgisini QR koddan okur: kamerayla ya da galerideki bir resimden.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../tema.dart';

class QrBilgi {
  final String? sn, ip, kullanici, sifre, ad;
  const QrBilgi({this.sn, this.ip, this.kullanici, this.sifre, this.ad});
}

/// QR içeriğini çözer. İki biçim tanınır:
/// - DMSS "cihazı paylaş" kodu: base64(gzip(JSON listesi)); `ip` alanı P2P cihazlarda SN'dir,
///   `userName` / `passWord` / `deviceName` da gelir.
/// - Cihaz etiketi: SN tek başına ya da "SN:xxx" / "sn=xxx" biçiminde.
QrBilgi? qrCoz(String metin) {
  final t = metin.trim();
  try {
    final j = jsonDecode(utf8.decode(GZipCodec().decode(base64.decode(t))));
    final c = (j is List ? j.first : j) as Map<String, dynamic>;
    final adres = '${c['ip'] ?? c['sn'] ?? c['SN'] ?? ''}'.trim();
    final ipMi = InternetAddress.tryParse(adres) != null;
    String? bos(Object? v) => v == null || '$v'.isEmpty ? null : '$v';
    return QrBilgi(
      sn: ipMi ? null : bos(adres.toUpperCase()),
      ip: ipMi ? adres : null,
      kullanici: bos(c['userName']),
      sifre: bos(c['passWord']),
      ad: bos(c['deviceName']),
    );
  } catch (_) {
    // DMSS biçimi değil: düz SN aranır
  }
  final sn = snCikar(t);
  return sn == null ? null : QrBilgi(sn: sn);
}

/// Düz metinden SN'yi çıkarır.
String? snCikar(String metin) {
  final t = metin.trim();
  final m = RegExp(r'(?:^|[^A-Za-z])(?:SN|S/N|serial(?:No)?)\s*[:=]\s*"?([A-Za-z0-9]{8,24})', caseSensitive: false)
      .firstMatch(t);
  if (m != null) return m.group(1)!.toUpperCase();
  if (RegExp(r'^[A-Za-z0-9]{8,24}$').hasMatch(t)) return t.toUpperCase();
  // kısa metinlerde: içinde rakam ve harf karışık, SN uzunluğunda ilk parça (uzun/şifreli içerikte tahmin yapılmaz)
  if (t.length > 64) return null;
  for (final p in RegExp(r'[A-Za-z0-9]{10,24}').allMatches(t)) {
    final s = p.group(0)!;
    if (RegExp(r'\d').hasMatch(s) && RegExp(r'[A-Za-z]').hasMatch(s)) return s.toUpperCase();
  }
  return null;
}

/// "Kamerayla tara" / "Resimden seç" seçeneklerini gösterir, okunan cihaz bilgisini döndürür.
Future<QrBilgi?> qrIleOku(BuildContext context) async {
  final secim = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Renk.panel,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text('Cihazın üzerindeki ya da DMSS\'teki QR kodu okutun', style: TextStyle(color: Renk.soluk)),
        ),
        ListTile(
          leading: const Icon(Icons.qr_code_scanner),
          title: const Text('Kamerayla tara'),
          onTap: () => Navigator.pop(ctx, 'kamera'),
        ),
        ListTile(
          leading: const Icon(Icons.image_outlined),
          title: const Text('Resimden seç'),
          onTap: () => Navigator.pop(ctx, 'resim'),
        ),
      ]),
    ),
  );
  if (secim == null || !context.mounted) return null;
  if (secim == 'kamera') {
    return Navigator.of(context).push<QrBilgi>(MaterialPageRoute(builder: (_) => const _KameraTarayici()));
  }
  final dosya = await ImagePicker().pickImage(source: ImageSource.gallery);
  if (dosya == null || !context.mounted) return null;
  final c = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  try {
    final sonuc = await c.analyzeImage(dosya.path);
    for (final b in sonuc?.barcodes ?? const <Barcode>[]) {
      final q = qrCoz(b.rawValue ?? '');
      if (q != null) return q;
    }
  } catch (_) {
    // aşağıda kullanıcıya bildirilir
  } finally {
    c.dispose();
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Resimde SN içeren bir QR kod bulunamadı')));
  }
  return null;
}

class _KameraTarayici extends StatefulWidget {
  const _KameraTarayici();

  @override
  State<_KameraTarayici> createState() => _KameraTarayiciState();
}

class _KameraTarayiciState extends State<_KameraTarayici> {
  final _c = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _bitti = false;
  String? _uyari;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _algilandi(BarcodeCapture b) {
    if (_bitti) return;
    for (final k in b.barcodes) {
      final q = qrCoz(k.rawValue ?? '');
      if (q != null) {
        _bitti = true;
        Navigator.of(context).pop(q);
        return;
      }
    }
    setState(() => _uyari = 'Bu QR kodda SN bulunamadı');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('QR kodu okutun'),
        actions: [
          IconButton(tooltip: 'Fener', onPressed: _c.toggleTorch, icon: const Icon(Icons.flashlight_on_outlined)),
        ],
      ),
      body: Stack(fit: StackFit.expand, children: [
        MobileScanner(
          controller: _c,
          onDetect: _algilandi,
          errorBuilder: (context, e) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                e.errorCode == MobileScannerErrorCode.permissionDenied
                    ? 'Kamera izni verilmedi. Telefon ayarlarından izin verin ya da "Resimden seç"i kullanın.'
                    : 'Kamera açılamadı.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(border: Border.all(color: Renk.vurgu, width: 3), borderRadius: BorderRadius.circular(16)),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 32,
          child: Text(_uyari ?? 'QR kodu çerçevenin içine getirin',
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
        ),
      ]),
    );
  }
}
