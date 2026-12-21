
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

const updatePublicKey =
    '045314265afc8abd8ea303521b3b8ec6116803e28021d88538f8a45fc17f6e2a4701eb3c83ba2baae85e5a8ad5c111ca0f76ab6792779a671e354599a31a72f35a';

Uint8List _hex(String s) => Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

BigInt _int(List<int> bytes) => bytes.fold(BigInt.zero, (v, b) => (v << 8) | BigInt.from(b));

(BigInt, BigInt)? _der(Uint8List sig) {
  var i = 0;
  int? length() {
    if (i >= sig.length) return null;
    var n = sig[i++];
    if (n < 0x80) return n;
    final count = n & 0x7f;
    if (count == 0 || count > 2 || i + count > sig.length) return null;
    n = 0;
    for (var k = 0; k < count; k++) {
      n = (n << 8) | sig[i++];
    }
    return n;
  }

  BigInt? integer() {
    if (i >= sig.length || sig[i++] != 0x02) return null;
    final n = length();
    if (n == null || n == 0 || i + n > sig.length) return null;
    final v = _int(sig.sublist(i, i + n));
    i += n;
    return v;
  }

  if (sig.isEmpty || sig[i++] != 0x30) return null;
  final total = length();
  if (total == null || i + total != sig.length) return null;
  final r = integer(), s = integer();
  if (r == null || s == null || i != sig.length) return null;
  return (r, s);
}

bool updateSignatureIsValid(Uint8List message, Uint8List signature, {String publicKey = updatePublicKey}) {
  try {
    final rs = _der(signature);
    if (rs == null) return false;
    final params = pc.ECDomainParameters('prime256v1');
    final point = params.curve.decodePoint(_hex(publicKey));
    if (point == null) return false;
    final signer = pc.ECDSASigner(pc.SHA256Digest())..init(false, pc.PublicKeyParameter<pc.ECPublicKey>(pc.ECPublicKey(point, params)));
    return signer.verifySignature(message, pc.ECSignature(rs.$1, rs.$2));
  } catch (_) {
    return false;
  }
}

int compareVersions(String a, String b) {
  List<int> parts(String v) => [for (final p in v.trim().split(RegExp(r'[+\-]')).first.split('.')) int.tryParse(p.trim()) ?? 0];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final c = (i < x.length ? x[i] : 0).compareTo(i < y.length ? y[i] : 0);
    if (c != 0) return c;
  }
  return 0;
}
