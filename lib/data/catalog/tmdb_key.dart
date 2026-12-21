import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../net.dart';
import 'tmdb_reach.dart';

const builtInTmdbKey = String.fromEnvironment('TMDB_API_KEY', defaultValue: 'b3556f3b206e16f82df4d1f6fd4545e6');

const _host = 'api.themoviedb.org';

class TmdbKey {
  static const _storage = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  static const _key = 'tmdb.key';

  static String? _own;

  static final own = ValueNotifier<bool>(false);

  static final stale = ValueNotifier<bool>(false);

  static Future<void> initialize() async {
    try {
      final v = await _storage.read(key: _key);
      if (v != null && v.isNotEmpty) _own = v;
    } catch (_) {}
    own.value = _own != null;
  }

  static String get current => _own != null && !stale.value ? _own! : builtInTmdbKey;

  static String tidy(String raw) => raw
      .trim()
      .replaceFirst(RegExp(r'^(authorization:\s*)?bearer\s+', caseSensitive: false), '')
      .replaceFirst(RegExp(r'^api_key=', caseSensitive: false), '')
      .replaceAll(RegExp('["\'\\s]'), '');

  static bool isToken(String key) => key.startsWith('eyJ');

  static (Uri, Map<String, String>) authorize(Uri uri, {String? key}) {
    final k = key ?? current;
    if (isToken(k)) return (uri, {'Authorization': 'Bearer $k', 'Accept': 'application/json'});
    return (uri.replace(queryParameters: {'api_key': k, ...uri.queryParameters}), const {});
  }

  static Future<http.Response> get(String path, {Map<String, String> query = const {}, Duration timeout = const Duration(seconds: 15)}) async {
    final uri = Uri.https(_host, '/3$path', query.isEmpty ? null : query);
    final key = current;
    final started = DateTime.now();
    final http.Response res;
    try {
      res = await _send(uri, key, timeout);
    } catch (e) {
      TmdbReach.failed(e, started);
      rethrow;
    }
    TmdbReach.answered();
    if (key == _own && key != builtInTmdbKey && _refused(res)) {
      stale.value = true;
      return _send(uri, builtInTmdbKey, timeout);
    }
    if (key == builtInTmdbKey && _refused(res)) TmdbReach.keyRefused();
    return res;
  }

  static Future<http.Response> _send(Uri uri, String key, Duration timeout) {
    final (url, headers) = authorize(uri, key: key);
    return netClient.get(url, headers: headers).timeout(timeout);
  }

  static bool _refused(http.Response res) => res.statusCode == 401;

  static Future<bool> verify(String raw) async {
    final key = tidy(raw);
    if (key.isEmpty) return false;
    final res = await _send(Uri.https(_host, '/3/authentication'), key, const Duration(seconds: 12));
    if (_refused(res)) return false;
    if (res.statusCode != 200) throw http.ClientException('TMDB answered ${res.statusCode}', res.request?.url);
    final body = json.decode(utf8.decode(res.bodyBytes, allowMalformed: true));
    return body is Map && body['success'] == true;
  }

  static Future<bool> save(String raw) async {
    final key = tidy(raw);
    if (!await verify(key)) return false;
    _own = key;
    try {
      await _storage.write(key: _key, value: key);
    } catch (_) {}
    stale.value = false;
    own.value = true;
    TmdbReach.retry.value++;
    return true;
  }

  static Future<void> remove() async {
    _own = null;
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
    stale.value = false;
    own.value = false;
  }

  static Future<String?> exportKeyForBackup() async {
    if (_own != null && _own!.trim().isNotEmpty) return _own!.trim();
    try {
      final v = await _storage.read(key: _key);
      return (v != null && v.trim().isNotEmpty) ? v.trim() : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> restoreKeyFromBackup(String? raw) async {
    final key = raw == null ? '' : tidy(raw);
    if (key.isEmpty) {
      await remove();
      return;
    }
    _own = key;
    try {
      await _storage.write(key: _key, value: key);
    } catch (_) {}
    stale.value = false;
    own.value = true;
  }
}
