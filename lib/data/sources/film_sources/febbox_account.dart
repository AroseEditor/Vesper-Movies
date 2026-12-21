import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'febbox.dart';
import 'film_sources.dart';
import 'source_settings.dart';

class FebBox {
  static const _storage = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  static const _key = 'febbox.ui';

  static FilmSource get source => filmSources.firstWhere((s) => s.id == 'febbox');

  static final signedIn = ValueNotifier<bool>(false);

  static final user = ValueNotifier<FebBoxUser?>(null);

  static Future<void> initialize() async {
    try {
      final v = await _storage.read(key: _key);
      if (v != null && v.isNotEmpty) febboxToken = v;
    } catch (_) {}
    signedIn.value = febboxReady();
  }

  static Future<FebBoxUser?> signIn(String raw) async {
    final token = febboxTidy(raw);
    final u = await febboxUser(token);
    if (u == null) return null;
    febboxToken = token;
    try {
      await _storage.write(key: _key, value: token);
    } catch (_) {}
    user.value = u;
    signedIn.value = true;
    final s = source;
    setFilmSourceOn(s, true);
    setFilmSourceOrder([s, for (final x in orderedFilmSources()) if (x != s) x]);
    return u;
  }

  static Future<FebBoxUser?> check() async {
    final t = febboxToken;
    if (t == null || t.isEmpty) return null;
    final u = await febboxUser(t);
    if (febboxToken == t) user.value = u;
    return u;
  }

  static Future<void> signOut() async {
    febboxToken = null;
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
    user.value = null;
    signedIn.value = false;
  }

  static Future<String?> exportTokenForBackup() async {
    if (febboxToken != null && febboxToken!.trim().isNotEmpty) return febboxToken!.trim();
    try {
      final v = await _storage.read(key: _key);
      return (v != null && v.trim().isNotEmpty) ? v.trim() : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> restoreTokenFromBackup(String? raw) async {
    final clean = raw == null ? '' : febboxTidy(raw);
    if (clean.isEmpty) {
      await signOut();
      return;
    }
    febboxToken = clean;
    try {
      await _storage.write(key: _key, value: clean);
    } catch (_) {}
    signedIn.value = febboxReady();
  }
}
