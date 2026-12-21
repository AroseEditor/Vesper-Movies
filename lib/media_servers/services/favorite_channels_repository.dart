import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/livetv_channel.dart';
import 'base_shared_preferences_service.dart';
import 'prefs_recovery.dart';

abstract class FavoriteChannelsRepository {
  Future<List<FavoriteChannel>> read({
    required String key,
    required String legacyKey,
    bool migrate = true,
    void Function()? checkCurrent,
  });

  Future<void> write(String key, List<FavoriteChannel> channels, {void Function()? checkCurrent});
}

class SharedPreferencesFavoriteChannelsRepository implements FavoriteChannelsRepository {
  const SharedPreferencesFavoriteChannelsRepository();

  @override
  Future<List<FavoriteChannel>> read({
    required String key,
    required String legacyKey,
    bool migrate = true,
    void Function()? checkCurrent,
  }) async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    var raw = readTolerantString(prefs, key);
    if (raw == null) {
      final sources = <(String?, Future<void> Function())>[
        (readTolerantString(prefs, legacyKey), () => prefs.remove(legacyKey)),
      ];
      if (PrefsRecovery.isSupportedPlatform) {
        for (final slot in [key, legacyKey]) {
          final prefixed = '$legacyKeyPrefix$slot';
          sources.add((readTolerantString(prefs, prefixed), () => prefs.remove(prefixed)));
        }
      } else {
        final legacyStore = await SharedPreferences.getInstance();
        sources.addAll([
          (legacyStore.getString(key), () => _removeLegacy(legacyStore, key)),
          (legacyStore.getString(legacyKey), () => _removeLegacy(legacyStore, legacyKey)),
        ]);
      }
      for (final (value, clear) in sources) {
        if (value == null) continue;
        if (migrate) {
          checkCurrent?.call();
          await prefs.setString(key, value);
          checkCurrent?.call();
          await clear();
        }
        raw = value;
        break;
      }
    }
    if (raw == null || raw.isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List || decoded.any((row) => row is! Map<String, dynamic>)) {
      throw const FormatException('Invalid favorite channel list');
    }
    return decoded.cast<Map<String, dynamic>>().map(FavoriteChannel.fromJson).toList();
  }

  @override
  Future<void> write(String key, List<FavoriteChannel> channels, {void Function()? checkCurrent}) async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    checkCurrent?.call();
    await prefs.setString(key, jsonEncode(channels.map((c) => c.toJson()).toList()));
  }

  static Future<void> _removeLegacy(SharedPreferences legacyStore, String key) async {
    if (!await legacyStore.remove(key)) throw StateError('Favorite migration cleanup failed');
  }
}
