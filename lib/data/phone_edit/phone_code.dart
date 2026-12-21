import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/export.dart';

class PhoneCode {
  PhoneCode._(this.code, this.id, this._key);

  static const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const _prefix = 'vysetv-phone/1';

  final String code;
  final String id;
  final Uint8List _key;

  factory PhoneCode.random([Random? random]) {
    final r = random ?? Random.secure();
    return PhoneCode.of(String.fromCharCodes([for (var i = 0; i < 16; i++) alphabet.codeUnitAt(r.nextInt(alphabet.length))]));
  }

  static PhoneCode? parse(String text) {
    final s = text.toUpperCase().replaceAll(RegExp(r'[\s-]'), '').replaceAll('O', '0').replaceAll(RegExp('[IL]'), '1');
    if (s.length != 16 || s.split('').any((c) => !alphabet.contains(c))) return null;
    return PhoneCode.of(s);
  }

  factory PhoneCode.of(String code) {
    final id = sha256.convert(utf8.encode('$_prefix/id/$code')).toString();
    final hkdf = HKDFKeyDerivator(SHA256Digest())
      ..init(HkdfParameters(Uint8List.fromList(utf8.encode(code)), 32, Uint8List.fromList(utf8.encode(_prefix)), Uint8List.fromList(utf8.encode('aes-gcm key'))));
    final key = Uint8List(32);
    hkdf.deriveKey(null, 0, key, 0);
    return PhoneCode._(code, id, key);
  }

  String get grouped => [for (var i = 0; i < 16; i += 4) code.substring(i, i + 4)].join('-');

  String seal(String kind, Object? value, [Random? random]) {
    final r = random ?? Random.secure();
    final iv = Uint8List.fromList([for (var i = 0; i < 12; i++) r.nextInt(256)]);
    final out = _gcm(true, iv, kind).process(Uint8List.fromList(utf8.encode(jsonEncode(value))));
    return '${_b64(iv)}.${_b64(out)}';
  }

  Object? open(String kind, String box) {
    final parts = box.split('.');
    if (parts.length != 2) throw const FormatException('Not a sealed box');
    final plain = _gcm(false, _unb64(parts[0]), kind).process(_unb64(parts[1]));
    return jsonDecode(utf8.decode(plain));
  }

  GCMBlockCipher _gcm(bool seal, Uint8List iv, String kind) =>
      GCMBlockCipher(AESEngine())..init(seal, AEADParameters(KeyParameter(_key), 128, iv, Uint8List.fromList(utf8.encode('$id/$kind'))));

  static String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
  static Uint8List _unb64(String s) => base64Url.decode(base64Url.normalize(s));
}
