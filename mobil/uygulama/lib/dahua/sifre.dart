// P2P el sıkışmasında kullanılan şifreleme yardımcıları (masaüstü app/p2p.py ile aynı).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

final _rnd = Random.secure();

Uint8List rastgeleBayt(int n) =>
    Uint8List.fromList(List.generate(n, (_) => _rnd.nextInt(256)));

int rastgeleSayi(int ust) => _rnd.nextInt(ust);

Uint8List aesOfb(List<int> key, List<int> iv, List<int> data) {
  final c = OFBBlockCipher(AESEngine(), 16)
    ..init(true, ParametersWithIV(KeyParameter(Uint8List.fromList(key)), Uint8List.fromList(iv)));
  final inp = Uint8List.fromList(data);
  final out = Uint8List(inp.length);
  // OFB bir akış şifresidir: son eksik blok da aynı anahtar akışıyla işlenir
  var off = 0;
  while (off < inp.length) {
    final n = min(16, inp.length - off);
    if (n == 16) {
      c.processBlock(inp, off, out, off);
    } else {
      final a = Uint8List(16)..setRange(0, n, inp, off);
      final b = Uint8List(16);
      c.processBlock(a, 0, b, 0);
      out.setRange(off, off + n, b);
    }
    off += n;
  }
  return out;
}

Uint8List pbkdf2Sha256(List<int> key, List<int> salt, int iter, int len) {
  final d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(Uint8List.fromList(salt), iter, len));
  return d.process(Uint8List.fromList(key));
}

String md5Hex(String s) => md5.convert(utf8.encode(s)).toString();

List<int> hmacSha256(List<int> key, String msg) =>
    Hmac(sha256, key).convert(utf8.encode(msg)).bytes;

List<int> sha1Bytes(String s) => sha1.convert(utf8.encode(s)).bytes;
