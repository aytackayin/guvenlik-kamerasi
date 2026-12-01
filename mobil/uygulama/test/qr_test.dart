import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guvenlik_kamerasi/ekranlar/qr_okuyucu.dart';

String _dmss(Map<String, Object> cihaz) => base64.encode(GZipCodec().encode(utf8.encode(jsonEncode([cihaz]))));

void main() {
  test('DMSS paylaşım QR kodu: SN, kullanıcı ve şifre', () {
    final q = qrCoz(_dmss({'ip': '1a2b3c4d5e6f7g8', 'port': '37777', 'deviceName': 'Ev', 'userName': 'admin', 'passWord': 'gizli123'}))!;
    expect(q.sn, '1A2B3C4D5E6F7G8');
    expect(q.ip, isNull);
    expect(q.kullanici, 'admin');
    expect(q.sifre, 'gizli123');
    expect(q.ad, 'Ev');
  });

  test('DMSS QR kodunda IP adresi', () {
    final q = qrCoz(_dmss({'ip': '192.168.1.108', 'userName': 'admin', 'passWord': 'x'}))!;
    expect(q.ip, '192.168.1.108');
    expect(q.sn, isNull);
  });

  test('etiket QR kodu', () {
    expect(qrCoz('7M07B17PAZ7AF04')!.sn, '7M07B17PAZ7AF04');
    expect(qrCoz('SN:7M07B17PAZ7AF04,DT:XVR')!.sn, '7M07B17PAZ7AF04');
  });

  test('tanınmayan uzun içerikte SN uydurulmaz', () {
    expect(qrCoz('H4sIAAAAAAAA/0WOzQrCMBCEX0X2XCFVS0pvVeitIrQgVjxs26jFNAlJo1TxoXwHH8wU'), isNull);
  });
}
