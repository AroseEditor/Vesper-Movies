import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/seerr/seerr_session.dart';
import '../../core/logs/app_logger.dart';
import '../utils/log_redaction_manager.dart';
import 'sensitive_prefs.dart';
import 'trackers/tracker_constants.dart';
import 'trackers/tracker_session.dart';

const String prefsStoreFileName = 'shared_preferences.json';

const String legacyKeyPrefix = 'flutter.';

class PrefsStoreShape {
  const PrefsStoreShape({required this.length, required this.validUtf8, required this.allZero});

  factory PrefsStoreShape.of(List<int> bytes) => PrefsStoreShape(
    length: bytes.length,
    validUtf8: _decodesAsUtf8(bytes),
    allZero: bytes.isNotEmpty && bytes.every((byte) => byte == 0),
  );

  final int length;
  final bool validUtf8;
  final bool allZero;

  static bool _decodesAsUtf8(List<int> bytes) {
    try {
      utf8.decode(bytes);
      return true;
    } on FormatException {
      return false;
    }
  }

  @override
  String toString() => '$length bytes, ${validUtf8 ? 'valid' : 'invalid'} UTF-8${allZero ? ', every byte zero' : ''}';
}

class CorruptPreferenceStoreException implements Exception {
  CorruptPreferenceStoreException(Object cause, this.causeStackTrace, {this.reopenSafe = true, this.shape})
    : causeType = cause.runtimeType.toString(),
      offset = cause is FormatException ? cause.offset : null;

  final String causeType;

  final int? offset;

  final StackTrace causeStackTrace;

  final bool reopenSafe;

  final PrefsStoreShape? shape;

  @override
  String toString() =>
      'CorruptPreferenceStoreException: the preference store could not be parsed'
      ' ($causeType${offset == null ? '' : ' at offset $offset'};'
      ' ${shape ?? 'shape unavailable'}; reopenSafe: $reopenSafe)';
}

class UnreadableSensitivePreferenceException implements Exception {
  UnreadableSensitivePreferenceException(this.key, Object cause) : causeType = cause.runtimeType.toString();

  final String key;
  final String causeType;

  @override
  String toString() =>
      'UnreadableSensitivePreferenceException: credential preference "$key"'
      ' has an unreadable stored type ($causeType)';
}

class PrefsRepairOutcome {
  const PrefsRepairOutcome({
    required this.backupPath,
    required this.vaultKeySalvaged,
    required this.sessionsLost,
    this.backupHoldsCredentials = true,
    this.requiresRestart = false,
  });

  final String? backupPath;

  final bool backupHoldsCredentials;

  final bool vaultKeySalvaged;

  final int sessionsLost;

  bool get sessionsAffected => sessionsLost > 0;

  final bool requiresRestart;
}

class SalvagedPrefsCredentials {
  const SalvagedPrefsCredentials({required this.vaultKey, required this.sessions, required this.losses});

  static const SalvagedPrefsCredentials empty = SalvagedPrefsCredentials(vaultKey: null, sessions: {}, losses: 0);

  final String? vaultKey;

  final Map<String, String> sessions;

  final int losses;

}

abstract final class PrefsRecovery {
  static bool get isSupportedPlatform => _supportedPlatformOverride ?? (Platform.isWindows || Platform.isLinux);

  static bool? _supportedPlatformOverride;

  @visibleForTesting
  static void debugSetSupportedPlatformOverride(bool? value) => _supportedPlatformOverride = value;

  static Future<File> storeFile() async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, prefsStoreFileName));
  }

  static Future<void> assertStoreReadable({File? storeFileOverride}) async {
    final damage = await describeCurrentStoreDamage(reopenSafe: true, storeFileOverride: storeFileOverride);
    if (damage != null) throw damage;
  }

  static Future<CorruptPreferenceStoreException?> describeCurrentStoreDamage({
    required bool reopenSafe,
    File? storeFileOverride,
  }) async {
    if (storeFileOverride == null && !isSupportedPlatform) return null;

    final File file;
    try {
      file = storeFileOverride ?? await storeFile();
      if (!await file.exists()) return null;
    } on Object {
      return null;
    }

    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException {
      return null;
    }

    return describeStoreDamage(bytes, reopenSafe: reopenSafe);
  }

  @visibleForTesting
  static CorruptPreferenceStoreException? describeStoreDamage(List<int> bytes, {bool reopenSafe = true}) {
    final shape = PrefsStoreShape.of(bytes);

    final String raw;
    try {
      raw = utf8.decode(bytes);
    } on FormatException catch (error, stackTrace) {
      return CorruptPreferenceStoreException(error, stackTrace, reopenSafe: reopenSafe, shape: shape);
    }
    if (raw.isEmpty) return null;

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (error, stackTrace) {
      return CorruptPreferenceStoreException(error, stackTrace, reopenSafe: reopenSafe, shape: shape);
    }

    if (decoded is! Map) {
      return CorruptPreferenceStoreException(
        const FormatException('Preference store is not a JSON object'),
        StackTrace.current,
        reopenSafe: reopenSafe,
        shape: shape,
      );
    }
    for (final entry in decoded.entries) {
      if (entry.key is! String || !_isStorableValue(entry.value)) {
        return CorruptPreferenceStoreException(
          const FormatException('Preference store holds a value of an unsupported type'),
          StackTrace.current,
          reopenSafe: reopenSafe,
          shape: shape,
        );
      }
    }
    return null;
  }

  static bool _isStorableValue(Object? value) {
    if (value is bool || value is int || value is double || value is String) return true;
    return value is List && value.every((element) => element is String);
  }

  static Future<bool> seedStore(SalvagedPrefsCredentials salvaged, {File? storeFileOverride}) async {
    final vaultKey = salvaged.vaultKey;
    if (vaultKey == null && salvaged.sessions.isEmpty) return false;
    final values = <String, Object>{credentialVaultKeyPref: ?vaultKey, ...salvaged.sessions};

    try {
      final file = storeFileOverride ?? await storeFile();
      if (!await file.parent.exists()) await file.parent.create(recursive: true);
      final staged = File('${file.path}.seed');
      await staged.writeAsString(jsonEncode(values), flush: true);
      await staged.rename(file.path);
      return true;
    } catch (error, stackTrace) {
      appLogger.e('Could not seed a repaired preference store', error: error, stackTrace: stackTrace);
      return false;
    }
  }

  @visibleForTesting
  static SalvagedPrefsCredentials salvage(String raw) {
    String? vaultKey;
    var vaultKeyFromLegacy = false;
    final sessions = <String, String>{};
    final sessionFromLegacy = <String, bool>{};
    var losses = 0;

    for (final match in _stringEntryPattern.allMatches(raw)) {
      final rawKey = _unescape(match.group(1)!);
      if (rawKey == null) continue;
      final legacy = rawKey.startsWith(legacyKeyPrefix);
      final key = legacy ? rawKey.substring(legacyKeyPrefix.length) : rawKey;
      if (!isSensitivePrefKey(key)) continue;
      final value = _unescape(match.group(2)!);

      if (key == credentialVaultKeyPref) {
        if (value == null || !_isVaultKey(value)) {
          losses++;
        } else if (vaultKey == null || (vaultKeyFromLegacy && !legacy)) {
          vaultKey = value;
          vaultKeyFromLegacy = legacy;
        }
        continue;
      }

      final valid =
          value != null &&
          value.isNotEmpty &&
          (key == legacyPlexTokenPref ? _registerLegacyPlexToken(value) : _validateAndRegisterSession(key, value));
      if (!valid) {
        losses++;
        continue;
      }
      if (!sessions.containsKey(key) || ((sessionFromLegacy[key] ?? false) && !legacy)) {
        sessions[key] = value;
        sessionFromLegacy[key] = legacy;
      }
      LogRedactionManager.registerCustomValue(value);
    }

    if (vaultKey != null) {
      LogRedactionManager.registerCustomValue(vaultKey);
    }

    return SalvagedPrefsCredentials(vaultKey: vaultKey, sessions: sessions, losses: losses);
  }

  static Future<String?> backupStore({File? storeFileOverride}) async {
    final file = storeFileOverride ?? await storeFile();
    if (!await file.exists()) return null;
    final backup = File(p.join(file.parent.path, 'shared_preferences.backup-${_stamp()}.json'));
    try {
      await file.copy(backup.path);
    } on FileSystemException catch (error, stackTrace) {
      appLogger.w('Could not back up the preference store before repair', error: error, stackTrace: stackTrace);
      return null;
    }
    return backup.path;
  }

  static String _stamp() => DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');

  static Future<SalvagedPrefsCredentials> previewSalvage({File? storeFileOverride}) async {
    final File file;
    try {
      file = storeFileOverride ?? await storeFile();
      if (!await file.exists()) return SalvagedPrefsCredentials.empty;
    } on Object {
      return SalvagedPrefsCredentials.empty;
    }

    try {
      return salvage(_decodeForSalvage(await file.readAsBytes()));
    } on FileSystemException catch (error, stackTrace) {
      appLogger.w('Could not preview the damaged preference store', error: error, stackTrace: stackTrace);
      return SalvagedPrefsCredentials.empty;
    }
  }

  static String _decodeForSalvage(List<int> bytes) => const Utf8Decoder(allowMalformed: true).convert(bytes);

  static Future<({SalvagedPrefsCredentials salvaged, String? backupPath, PrefsStoreShape? shape})> quarantine({
    File? storeFileOverride,
  }) async {
    final file = storeFileOverride ?? await storeFile();
    if (!await file.exists()) {
      return (salvaged: SalvagedPrefsCredentials.empty, backupPath: null, shape: null);
    }

    final bytes = await file.readAsBytes();
    final shape = PrefsStoreShape.of(bytes);
    final salvaged = salvage(_decodeForSalvage(bytes));

    final stamp = _stamp();
    final backup = File(p.join(file.parent.path, 'shared_preferences.corrupt-$stamp.json'));
    try {
      await file.rename(backup.path);
    } on FileSystemException catch (error, stackTrace) {
      appLogger.w(
        'Preference store quarantine could not rename; copying instead',
        error: error,
        stackTrace: stackTrace,
      );
      await file.copy(backup.path);
      await file.delete();
    }

    appLogger.w(
      'Quarantined a corrupt preference store'
      ' ($shape; vault key salvaged: ${salvaged.vaultKey != null},'
      ' sessions salvaged: ${salvaged.sessions.length}, lost: ${salvaged.losses})',
    );
    return (salvaged: salvaged, backupPath: backup.path, shape: shape);
  }

  static Future<void> deleteBackup(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  static final RegExp _stringEntryPattern = RegExp(r'"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"');

  static bool _isVaultKey(String value) {
    if (value.isEmpty) return false;
    try {
      return base64Decode(value).length == 32;
    } catch (_) {
      return false;
    }
  }

  static bool _registerLegacyPlexToken(String value) {
    LogRedactionManager.registerToken(value);
    return true;
  }

  static bool _validateAndRegisterSession(String key, String encoded) {
    try {
      if (isSeerrSessionPrefKey(key)) {
        final session = SeerrSession.decode(encoded);
        LogRedactionManager.registerToken(session.cookie);
        LogRedactionManager.registerCustomValue(session.secret);
        LogRedactionManager.registerServerUrl(session.baseUrl);
        return true;
      }
      final base = profileScopedCredentialBaseKey(key);
      final service = TrackerService.values.where((s) => base == '${s.name}_session').firstOrNull;
      if (service == null) return false;
      final session = TrackerSession.decode(encoded, service: service);
      LogRedactionManager.registerToken(session.accessToken);
      LogRedactionManager.registerToken(session.refreshToken);
      return true;
    } catch (_) {
      return false;
    }
  }

  static String? _unescape(String rawInner) {
    try {
      return jsonDecode('"$rawInner"') as String;
    } catch (_) {
      return null;
    }
  }
}
