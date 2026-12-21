import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences/util/legacy_to_async_migration_util.dart';

import '../../core/logs/app_logger.dart';
import 'prefs_recovery.dart';
import 'sensitive_prefs.dart';

abstract class BaseSharedPreferencesService {
  static final Map<Type, BaseSharedPreferencesService> _instances = {};
  static final Map<Type, Future<BaseSharedPreferencesService>> _initializations = {};
  static int _resetGeneration = 0;
  static Future<SharedPreferencesWithCache>? _cacheFuture;
  static Future<SharedPreferencesWithCache> Function() _cacheLoader = _loadSharedCache;

  late SharedPreferencesWithCache _cache;

  BaseSharedPreferencesService();

  SharedPreferencesWithCache get prefs => _cache;

  static Future<T> initializeInstance<T extends BaseSharedPreferencesService>(T Function() constructor) {
    final initialized = _instances[T];
    if (initialized != null) return Future<T>.value(initialized as T);

    final inFlight = _initializations[T];
    if (inFlight != null) return inFlight.then((instance) => instance as T);

    final generation = _resetGeneration;
    final initialization = () async {
      final instance = constructor();
      instance._cache = await sharedCache();
      await instance.onInit();
      if (generation != _resetGeneration) {
        return initializeInstance<T>(constructor);
      }
      _instances[T] = instance;
      return instance;
    }();
    _initializations[T] = initialization;
    return initialization.whenComplete(() {
      if (identical(_initializations[T], initialization)) {
        _initializations.remove(T);
      }
    });
  }

  static Future<SharedPreferencesWithCache> sharedCache() {
    final cached = _cacheFuture;
    if (cached != null) return cached;

    late final Future<SharedPreferencesWithCache> loading;
    loading = _cacheLoader().then(
      (cache) => cache,
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_cacheFuture, loading)) _cacheFuture = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _cacheFuture = loading;
    return loading;
  }

  static Future<SharedPreferencesWithCache> _loadSharedCache() async {
    await PrefsRecovery.assertStoreReadable();
    try {
      return await _openSharedCache();
    } catch (error, stackTrace) {
      final damage = await PrefsRecovery.describeCurrentStoreDamage(reopenSafe: false);
      if (damage == null) rethrow;
      appLogger.e('Preference store could not be parsed', error: error, stackTrace: stackTrace);
      throw damage;
    }
  }

  static Future<SharedPreferencesWithCache> _openSharedCache() async {
    final legacy = await SharedPreferences.getInstance();
    await migrateLegacySharedPreferencesToSharedPreferencesAsyncIfNecessary(
      legacySharedPreferencesInstance: legacy,
      sharedPreferencesAsyncOptions: const SharedPreferencesOptions(),
      migrationCompletedKey: 'plezy_legacy_prefs_migrated_v1',
    );
    return SharedPreferencesWithCache.create(cacheOptions: const SharedPreferencesWithCacheOptions());
  }

  static Future<PrefsRepairOutcome> repairCorruptStore({bool reopenSafe = true}) async {
    final (:salvaged, :backupPath, :shape) = await PrefsRecovery.quarantine();
    final backupHoldsCredentials = !(shape?.allZero ?? false);

    _resetGeneration++;
    _initializations.clear();
    _instances.clear();

    if (!reopenSafe) {
      final seeded = await PrefsRecovery.seedStore(salvaged);
      appLogger.w('Preference store quarantined; a restart is required before it can be reopened');
      return PrefsRepairOutcome(
        backupPath: backupPath,
        backupHoldsCredentials: backupHoldsCredentials,
        vaultKeySalvaged: seeded && salvaged.vaultKey != null,
        sessionsLost: seeded ? salvaged.losses : salvaged.losses + salvaged.sessions.length,
        requiresRestart: true,
      );
    }

    _cacheFuture = null;
    late final Future<SharedPreferencesWithCache> repaired;
    repaired = _cacheLoader()
        .then((cache) async {
          final vaultKey = salvaged.vaultKey;
          if (vaultKey != null) await cache.setString(credentialVaultKeyPref, vaultKey);
          for (final entry in salvaged.sessions.entries) {
            await cache.setString(entry.key, entry.value);
          }
          return cache;
        })
        .onError<Object>((error, stackTrace) {
          if (identical(_cacheFuture, repaired)) _cacheFuture = null;
          Error.throwWithStackTrace(error, stackTrace);
        });
    _cacheFuture = repaired;
    await repaired;

    return PrefsRepairOutcome(
      backupPath: backupPath,
      backupHoldsCredentials: backupHoldsCredentials,
      vaultKeySalvaged: salvaged.vaultKey != null,
      sessionsLost: salvaged.losses,
    );
  }

  static Future<PrefsRepairOutcome> dropUnreadableCredential(String key) async {
    final backupPath = await PrefsRecovery.backupStore();

    final cache = await sharedCache();
    await cache.remove(key);

    _resetGeneration++;
    _initializations.clear();
    _instances.clear();

    appLogger.w('Removed unreadable credential preference "$key"');
    return PrefsRepairOutcome(
      backupPath: backupPath,
      vaultKeySalvaged: key != credentialVaultKeyPref,
      sessionsLost: key == credentialVaultKeyPref ? 0 : 1,
    );
  }

  @visibleForTesting
  static void setCacheLoaderForTesting(Future<SharedPreferencesWithCache> Function() loader) {
    _cacheFuture = null;
    _cacheLoader = loader;
  }

  @visibleForTesting
  static void resetForTesting() {
    _resetGeneration++;
    _initializations.clear();
    _instances.clear();
    _cacheFuture = null;
    _cacheLoader = _loadSharedCache;
  }

  T? _readTolerant<T>(String key, T? Function() read) => readPreferenceTolerantly(_cache, key, read);

  String? readNullableString(String key) => readTolerantString(_cache, key);
  bool? readNullableBool(String key) => _readTolerant(key, () => _cache.getBool(key));
  int? readNullableInt(String key) => _readTolerant(key, () => _cache.getInt(key));

  bool readBool(String key, {bool defaultValue = false}) =>
      _readTolerant(key, () => _cache.getBool(key)) ?? defaultValue;
  int readInt(String key, {int defaultValue = 0}) => _readTolerant(key, () => _cache.getInt(key)) ?? defaultValue;
  double readDouble(String key, {double defaultValue = 0.0}) =>
      _readTolerant(key, () => _cache.getDouble(key)) ?? defaultValue;
  String readString(String key, {String defaultValue = ''}) => readNullableString(key) ?? defaultValue;
  List<String> readStringList(String key, {List<String> defaultValue = const []}) =>
      _readTolerant(key, () => _cache.getStringList(key)) ?? defaultValue;

  Future<void> writeBool(String key, bool value) => _cache.setBool(key, value);
  Future<void> writeInt(String key, int value) => _cache.setInt(key, value);
  Future<void> writeDouble(String key, double value) => _cache.setDouble(key, value);
  Future<void> writeString(String key, String value) => _cache.setString(key, value);
  Future<void> writeStringList(String key, List<String> value) => _cache.setStringList(key, value);

  Map<String, dynamic> decodeJsonStringToMap(String jsonString, {bool legacyStringOk = false}) {
    try {
      return json.decode(jsonString) as Map<String, dynamic>;
    } catch (e) {
      if (legacyStringOk) {
        return {'key': jsonString, 'descending': false};
      }
      return {};
    }
  }

  T read<T>(Pref<T> pref) => pref.readFrom(this);

  Future<void> write<T>(Pref<T> pref, T value, {void Function()? checkCurrent}) async {
    checkCurrent?.call();
    await pref.writeTo(this, value);
    checkCurrent?.call();
    final n = _listenables[pref.key];
    if (n != null) (n as ValueNotifier<T>).value = read(pref);
  }

  Future<void> reset<T>(Pref<T> pref, {void Function()? checkCurrent}) async {
    await pref.removeFrom(this, checkCurrent: checkCurrent);
    checkCurrent?.call();
    pref.refreshListenable(this);
  }

  final Map<String, ValueNotifier<dynamic>> _listenables = {};
  final Map<String, Pref<dynamic>> _listenablePrefs = {};

  ValueNotifier<T> listenable<T>(Pref<T> pref) => pref.bindListenable(this);

  Listenable listenableOf(Pref<Object?> pref) => pref.bindListenable(this);

  void refreshActiveListenables() {
    for (final pref in _listenablePrefs.values.toList(growable: false)) {
      pref.refreshListenable(this);
    }
  }

  Future<void> onInit() async {}
}

abstract class Pref<T> {
  final String key;
  const Pref(this.key);

  T readFrom(BaseSharedPreferencesService svc);

  Future<void> writeTo(BaseSharedPreferencesService svc, T value);

  T get resolvedDefault => throw UnsupportedError('Preference has no public default');
  T fromJson(Object? value) => value as T;
  Object? toJson(T value) => value is Enum ? value.name : value;
  List<Object?>? get jsonChoices => null;
  String get jsonType => switch (resolvedDefault) {
    bool() => 'boolean',
    int() => 'integer',
    double() => 'number',
    String() => 'string',
    Enum() => 'enum',
    List() => 'array',
    Map() => 'object',
    _ => 'nullable',
  };

  Future<void> removeFrom(BaseSharedPreferencesService svc, {void Function()? checkCurrent}) async {
    checkCurrent?.call();
    await svc.prefs.remove(key);
  }

  ValueNotifier<T> bindListenable(BaseSharedPreferencesService svc) {
    final existing = svc._listenables[key];
    svc._listenablePrefs[key] = this;
    if (existing != null) return existing as ValueNotifier<T>;
    final notifier = ValueNotifier<T>(readFrom(svc));
    svc._listenables[key] = notifier;
    return notifier;
  }

  void refreshListenable(BaseSharedPreferencesService svc) {
    final n = svc._listenables[key];
    if (n != null) (n as ValueNotifier<T>).value = readFrom(svc);
  }
}

class BoolPref extends Pref<bool> {
  final bool defaultValue;

  final bool Function()? defaultValueProvider;
  final void Function(bool)? onWrite;
  const BoolPref(super.key, {this.defaultValue = false, this.defaultValueProvider, this.onWrite});
  @override
  bool get resolvedDefault => defaultValueProvider?.call() ?? defaultValue;
  @override
  Future<void> removeFrom(BaseSharedPreferencesService svc, {void Function()? checkCurrent}) async {
    await super.removeFrom(svc, checkCurrent: checkCurrent);
    checkCurrent?.call();
    onWrite?.call(resolvedDefault);
  }

  @override
  bool readFrom(BaseSharedPreferencesService svc) =>
      svc.readBool(key, defaultValue: defaultValueProvider?.call() ?? defaultValue);
  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, bool value) async {
    await svc.writeBool(key, value);
    onWrite?.call(value);
  }
}

class IntPref extends Pref<int> {
  final int defaultValue;
  final int Function(int)? transform;
  const IntPref(super.key, {this.defaultValue = 0, this.transform});
  @override
  int get resolvedDefault => defaultValue;
  @override
  int readFrom(BaseSharedPreferencesService svc) {
    final raw = svc.readInt(key, defaultValue: defaultValue);
    return transform == null ? raw : transform!(raw);
  }

  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, int value) =>
      svc.writeInt(key, transform == null ? value : transform!(value));
}

class DoublePref extends Pref<double> {
  final double defaultValue;
  final double Function(double)? transform;
  const DoublePref(super.key, {this.defaultValue = 0.0, this.transform});
  @override
  double get resolvedDefault => defaultValue;
  @override
  double fromJson(Object? value) {
    if (value is! num || !value.isFinite) throw const FormatException('Expected a finite number');
    return value.toDouble();
  }

  @override
  double readFrom(BaseSharedPreferencesService svc) {
    final raw = svc.readDouble(key, defaultValue: defaultValue);
    return transform == null ? raw : transform!(raw);
  }

  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, double value) =>
      svc.writeDouble(key, transform == null ? value : transform!(value));
}

class StringPref extends Pref<String> {
  final String defaultValue;
  const StringPref(super.key, {this.defaultValue = ''});
  @override
  String get resolvedDefault => defaultValue;
  @override
  String readFrom(BaseSharedPreferencesService svc) => svc.readString(key, defaultValue: defaultValue);
  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, String value) => svc.writeString(key, value);
}

class NullableStringPref extends Pref<String?> {
  final String? Function(String?)? transform;
  const NullableStringPref(super.key, {this.transform});
  @override
  String? get resolvedDefault => null;
  @override
  String get jsonType => 'string|null';
  @override
  String? fromJson(Object? value) {
    final string = value as String?;
    return transform == null ? string : transform!(string);
  }

  @override
  String? readFrom(BaseSharedPreferencesService svc) => svc.readNullableString(key);
  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, String? value) async {
    final normalized = transform == null ? value : transform!(value);
    if (normalized == null) {
      await svc.prefs.remove(key);
    } else {
      await svc.writeString(key, normalized);
    }
  }
}

class StringListPref extends Pref<List<String>> {
  final List<String> defaultValue;
  const StringListPref(super.key, {this.defaultValue = const []});
  @override
  List<String> get resolvedDefault => defaultValue;
  @override
  List<String> fromJson(Object? value) => (value as List).cast<String>().toList(growable: false);
  @override
  List<String> readFrom(BaseSharedPreferencesService svc) => svc.readStringList(key, defaultValue: defaultValue);
  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, List<String> value) => svc.writeStringList(key, value);
}

class EnumPref<T extends Enum> extends Pref<T> {
  final List<T> values;
  final T? defaultValue;
  final T Function()? defaultValueProvider;
  const EnumPref(super.key, {required this.values, this.defaultValue, this.defaultValueProvider})
    : assert((defaultValue != null) != (defaultValueProvider != null));
  T get _default => defaultValueProvider?.call() ?? defaultValue!;
  @override
  T get resolvedDefault => _default;
  @override
  T fromJson(Object? value) => values.firstWhere((v) => v.name == value);
  @override
  List<Object?> get jsonChoices => values.map((v) => v.name).toList(growable: false);
  @override
  T readFrom(BaseSharedPreferencesService svc) {
    final stored = svc.readNullableString(key);
    if (stored == null) return _default;
    return values.firstWhere((v) => v.name == stored, orElse: () => _default);
  }

  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, T value) => svc.writeString(key, value.name);
}

class NullableEnumPref<T extends Enum> extends Pref<T?> {
  final List<T> values;
  const NullableEnumPref(super.key, {required this.values});
  @override
  T? get resolvedDefault => null;
  @override
  T? fromJson(Object? value) => value == null ? null : values.firstWhere((v) => v.name == value);
  @override
  List<Object?> get jsonChoices => [null, ...values.map((v) => v.name)];
  @override
  String get jsonType => 'enum|null';
  @override
  T? readFrom(BaseSharedPreferencesService svc) {
    final stored = svc.readNullableString(key);
    if (stored == null) return null;
    for (final v in values) {
      if (v.name == stored) return v;
    }
    return null;
  }

  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, T? value) async {
    if (value == null) {
      await svc.prefs.remove(key);
    } else {
      await svc.writeString(key, value.name);
    }
  }
}

class JsonPref<T> extends Pref<T> {
  final T defaultValue;
  final String Function(T) encode;
  final T Function(dynamic) decode;
  JsonPref(super.key, {required this.defaultValue, required this.encode, required this.decode});
  @override
  T get resolvedDefault => defaultValue;
  @override
  T fromJson(Object? value) => decode(value);
  @override
  Object? toJson(T value) => json.decode(encode(value));

  @override
  T readFrom(BaseSharedPreferencesService svc) {
    final s = svc.readNullableString(key);
    if (s == null) return defaultValue;
    try {
      return decode(json.decode(s));
    } catch (_) {
      return defaultValue;
    }
  }

  @override
  Future<void> writeTo(BaseSharedPreferencesService svc, T value) => svc.writeString(key, encode(value));
}

T? readPreferenceTolerantly<T>(SharedPreferencesWithCache cache, String key, T? Function() read) {
  try {
    return read();
  } on TypeError catch (error, stackTrace) {
    if (isSensitivePrefKey(key)) {
      appLogger.e('Credential preference "$key" is unreadable', error: error, stackTrace: stackTrace);
      Error.throwWithStackTrace(UnreadableSensitivePreferenceException(key, error), stackTrace);
    }
    appLogger.w('Dropping preference "$key" with an unreadable stored type', error: error, stackTrace: stackTrace);
    unawaited(
      cache.remove(key).catchError((Object e, StackTrace s) {
        appLogger.d('Could not drop unreadable preference "$key"', error: e, stackTrace: s);
      }),
    );
    return null;
  }
}

String? readTolerantString(SharedPreferencesWithCache cache, String key) =>
    readPreferenceTolerantly(cache, key, () => cache.getString(key));
