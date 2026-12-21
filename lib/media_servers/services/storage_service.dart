import 'dart:convert';
import '../media/ids.dart';
import '../media/library_filter_selection.dart';
import '../media/library_query.dart';

import 'package:uuid/uuid.dart';

import '../models/profile.dart';
import '../utils/log_redaction_manager.dart';
import 'base_shared_preferences_service.dart';

enum LibraryPreference { filters, sort, grouping, tab }

class StorageService extends BaseSharedPreferencesService {
  static const String _keyPlexToken = 'plex_token';
  static const String _keyClientId = 'client_identifier';
  static const String _keySelectedLibraryKey = 'selected_library_key';
  static const String _keyLibraryFilters = 'library_filters';
  static const String _keyLibraryOrder = 'library_order';
  static const String _keyCurrentUserUUID = 'current_user_uuid';
  static const String _keyHiddenLibraries = 'hidden_libraries';
  static const String _keyServersList = 'servers_list';
  static const String _keyServerOrder = 'server_order';
  static const String _keyActiveProfileId = 'active_app_profile_id';

  static const String _prefixServerEndpoint = 'server_endpoint_';
  static const String _prefixLibraryFilters = 'library_filters_';
  static const String _prefixLibrarySort = 'library_sort_';
  static const String _prefixLibraryGrouping = 'library_grouping_';
  static const String _prefixLibraryTab = 'library_tab_';
  static const String _prefixPlexHomeUsers = 'plex_home_users_';
  static const String _prefixProfileLastUsed = 'profile_last_used_';
  static const List<String> _credentialKeys = [_keyPlexToken, _keyClientId, _keyCurrentUserUUID];

  static const List<String> _libraryPreferenceKeys = [_keyLibraryFilters, _keyLibraryOrder, _keyHiddenLibraries];

  StorageService._();

  static Future<StorageService> getInstance() {
    return BaseSharedPreferencesService.initializeInstance(() => StorageService._());
  }

  @override
  Future<void> onInit() async {
    // ignore: deprecated_member_use_from_same_package
    LogRedactionManager.registerToken(getPlexToken());
    await _migratePlexHomeUserScopes();
  }

  Future<void> _migratePlexHomeUserScopes() async {
    const scopePrefix = 'user_plex-home-';
    final keys = prefs.keys.where((k) => k.startsWith(scopePrefix)).toList(growable: false);
    for (final key in keys) {
      final withoutUserPrefix = key.substring('user_'.length);
      final sep = withoutUserPrefix.indexOf('_');
      if (sep <= 0) continue;
      final parsed = parsePlexHomeProfileId(withoutUserPrefix.substring(0, sep));
      if (parsed == null) continue;
      final newKey = 'user_${parsed.homeUserUuid}_${withoutUserPrefix.substring(sep + 1)}';
      switch (prefs.get(key)) {
        case final List<Object?> v:
          await prefs.setStringList(newKey, v.cast<String>());
        case final String v:
          await prefs.setString(newKey, v);
        case final bool v:
          await prefs.setBool(newKey, v);
        case final int v:
          await prefs.setInt(newKey, v);
        case final double v:
          await prefs.setDouble(newKey, v);
        default:
          continue;
      }
      await prefs.remove(key);
    }
  }


  String? activeUserScope() => _activeUserScope();

  String userScopeForProfileId(String profileId) => profileUserScope(profileId);

  String? _activeUserScope() {
    final id = getActiveProfileId();
    if (id == null) return null;
    return profileUserScope(id);
  }

  String get _userPrefix {
    final scope = _activeUserScope();
    return scope != null ? 'user_${scope}_' : '';
  }

  String _userPrefixForProfileId(String profileId) => 'user_${userScopeForProfileId(profileId)}_';

  String _prefixFor(String? profileId) => profileId == null ? _userPrefix : _userPrefixForProfileId(profileId);

  static String _prefPrefix(LibraryPreference preference) => switch (preference) {
    LibraryPreference.filters => _prefixLibraryFilters,
    LibraryPreference.sort => _prefixLibrarySort,
    LibraryPreference.grouping => _prefixLibraryGrouping,
    LibraryPreference.tab => _prefixLibraryTab,
  };

  T? _readScopedWithLegacyMigration<T extends Object>(
    String baseKey, {
    required String prefix,
    required T? Function(String key) read,
    required void Function(String key, T value) write,
    bool allowLegacyAdoption = true,
  }) {
    final scopedKey = '$prefix$baseKey';
    final value = read(scopedKey);
    if (value != null || prefix.isEmpty || !allowLegacyAdoption) return value;
    final legacy = read(baseKey);
    if (legacy != null) {
      write(scopedKey, legacy);
      prefs.remove(baseKey);
    }
    return legacy;
  }

  String? _getScopedString(String baseKey) => _readScopedWithLegacyMigration<String>(
    baseKey,
    prefix: _userPrefix,
    read: readNullableString,
    write: prefs.setString,
  );

  Future<void> saveServerEndpoint(ServerId serverId, String url) async {
    await prefs.setString('$_prefixServerEndpoint$serverId', url);
    LogRedactionManager.registerServerUrl(url);
  }

  String? getServerEndpoint(ServerId serverId) {
    return readNullableString('$_prefixServerEndpoint$serverId');
  }

  Future<void> clearServerEndpoint(ServerId serverId) async {
    await prefs.remove('$_prefixServerEndpoint$serverId');
  }

  @Deprecated(
    'Read PlexAccountConnection.accountToken from ConnectionRegistry instead. '
    'Only ConnectionBootstrap.migrateLegacyPlexAccount may use this.',
  )
  String? getPlexToken() {
    return readNullableString(_keyPlexToken);
  }

  Future<void> clearLegacyPlexToken() async {
    await prefs.remove(_keyPlexToken);
  }

  Future<String> getOrCreateClientIdentifier() async {
    final existing = readNullableString(_keyClientId);
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = const Uuid().v4();
    await prefs.setString(_keyClientId, generated);
    return generated;
  }

  Future<void> clearCredentials() async {
    await Future.wait([..._credentialKeys.map((k) => prefs.remove(k)), clearMultiServerData()]);
    LogRedactionManager.clearTrackedValues();
  }

  Future<void> saveSelectedLibraryKey(String key, {String? profileId}) async {
    final prefix = _prefixFor(profileId);
    await prefs.setString('$prefix$_keySelectedLibraryKey', key);
  }

  String? getSelectedLibraryKey() {
    return _getScopedString(_keySelectedLibraryKey);
  }

  Future<void> clearSelectedLibraryKey({required String profileId, void Function()? checkCurrent}) =>
      _resetScopedPreference(_keySelectedLibraryKey, profileId: profileId, checkCurrent: checkCurrent);

  Future<void> resetLibraryPreference(
    String sectionId,
    LibraryPreference preference, {
    required String profileId,
    void Function()? checkCurrent,
  }) =>
      _resetScopedPreference('${_prefPrefix(preference)}$sectionId', profileId: profileId, checkCurrent: checkCurrent);

  Future<void> _resetScopedPreference(
    String baseKey, {
    required String profileId,
    void Function()? checkCurrent,
  }) async {
    checkCurrent?.call();
    if (getActiveProfileId() == profileId && prefs.containsKey(baseKey)) {
      await prefs.remove(baseKey);
      checkCurrent?.call();
    }
    await prefs.remove('${_userPrefixForProfileId(profileId)}$baseKey');
  }

  Object? getLibraryPreferenceOverride(String sectionId, LibraryPreference preference, {required String profileId}) {
    final key = '${_userPrefixForProfileId(profileId)}${_prefPrefix(preference)}$sectionId';
    return switch (preference) {
      LibraryPreference.filters => () {
        final raw = readNullableString(key);
        if (raw == null) return null;
        final clauses = decodeLibraryFilterSelection(raw);
        return clauses.isEmpty ? null : clauses;
      }(),
      LibraryPreference.sort => _readJsonMap(key, legacyStringOk: true),
      LibraryPreference.grouping || LibraryPreference.tab => readNullableString(key),
    };
  }

  Future<void> saveLibraryFilters(List<LibraryFilter> filters, {String? sectionId, String? profileId}) async {
    final baseKey = sectionId != null ? '$_prefixLibraryFilters$sectionId' : _keyLibraryFilters;
    final jsonString = encodeLibraryFilterSelection(filters);
    final prefix = _prefixFor(profileId);
    await prefs.setString('$prefix$baseKey', jsonString);
  }

  List<LibraryFilter> getLibraryFilters({String? sectionId, bool legacyGlobalFallback = true}) {
    final baseKey = sectionId != null ? '$_prefixLibraryFilters$sectionId' : _keyLibraryFilters;

    var jsonString = _getScopedString(baseKey);
    if (jsonString == null && sectionId != null && legacyGlobalFallback) {
      jsonString = _getScopedString(_keyLibraryFilters);
    }
    if (jsonString == null) return const [];
    return decodeLibraryFilterSelection(jsonString);
  }

  Future<void> saveLibrarySort(String sectionId, String sortKey, {bool descending = false, String? profileId}) async {
    final sortData = {'key': sortKey, 'descending': descending};
    final prefix = _prefixFor(profileId);
    await _setJsonMap('$prefix$_prefixLibrarySort$sectionId', sortData);
  }

  Map<String, dynamic>? getLibrarySort(String sectionId) => _readScopedWithLegacyMigration<Map<String, dynamic>>(
    '$_prefixLibrarySort$sectionId',
    prefix: _userPrefix,
    read: (key) => _readJsonMap(key, legacyStringOk: true),
    write: _setJsonMap,
  );

  Future<void> clearLibrarySort(String sectionId) async {
    await prefs.remove('$_userPrefix$_prefixLibrarySort$sectionId');
    await prefs.remove('$_prefixLibrarySort$sectionId');
  }

  Future<void> saveLibraryGrouping(String sectionId, String grouping, {String? profileId}) async {
    final prefix = _prefixFor(profileId);
    await prefs.setString('$prefix$_prefixLibraryGrouping$sectionId', grouping);
  }

  String? getLibraryGrouping(String sectionId) {
    return _getScopedString('$_prefixLibraryGrouping$sectionId');
  }

  Future<void> saveLibraryTab(String sectionId, String tabName, {String? profileId}) async {
    final prefix = _prefixFor(profileId);
    await prefs.setString('$prefix$_prefixLibraryTab$sectionId', tabName);
  }

  String? getLibraryTab(String sectionId) {
    return readNullableString('$_userPrefix$_prefixLibraryTab$sectionId');
  }

  Future<void> saveHiddenLibraries(Set<String> libraryKeys) async {
    await _setStringList('$_userPrefix$_keyHiddenLibraries', libraryKeys.toList());
  }

  Future<void> saveHiddenLibrariesForProfile(String profileId, Set<String> libraryKeys) async {
    await _setStringList('${_userPrefixForProfileId(profileId)}$_keyHiddenLibraries', libraryKeys.toList());
  }

  Set<String> getHiddenLibraries() {
    final jsonString = _getScopedString(_keyHiddenLibraries);
    return _decodeStringSet(jsonString);
  }

  Set<String> getHiddenLibrariesForProfile(String profileId) => _decodeStringSet(
    _readScopedWithLegacyMigration<String>(
      _keyHiddenLibraries,
      prefix: _userPrefixForProfileId(profileId),
      read: readNullableString,
      write: prefs.setString,
      allowLegacyAdoption: getActiveProfileId() == profileId,
    ),
  );

  Set<String> _decodeStringSet(String? jsonString) {
    if (jsonString == null) return {};

    try {
      final list = json.decode(jsonString) as List<dynamic>;
      return list.map((e) => e.toString()).toSet();
    } catch (e) {
      return {};
    }
  }

  Future<void> clearLibraryPreferences() async {
    final prefixes = <String>{_userPrefix, ''};
    await Future.wait([
      for (final prefix in prefixes) ...[
        ..._libraryPreferenceKeys.map((k) => prefs.remove('$prefix$k')),
        prefs.remove('$prefix$_keySelectedLibraryKey'),
        _clearKeysWithPrefix('$prefix$_prefixLibrarySort'),
        _clearKeysWithPrefix('$prefix$_prefixLibraryFilters'),
        _clearKeysWithPrefix('$prefix$_prefixLibraryGrouping'),
        _clearKeysWithPrefix('$prefix$_prefixLibraryTab'),
      ],
    ]);
  }

  Future<void> clearLibraryPreferencesForServer(
    ServerId serverId, {
    required String profileId,
    bool includeLegacy = false,
  }) async {
    final prefixes = <String>{_userPrefixForProfileId(profileId), if (includeLegacy) ''};
    await Future.wait(prefixes.map((prefix) => _clearLibraryPreferencesForServerPrefix(prefix, serverId)));
  }

  Future<void> clearLibraryPreferencesForServerEverywhere(ServerId serverId) async {
    await Future.wait([
      _clearLibraryPreferencesForServerPrefix('', serverId),
      _filterServerEntriesFromAllStringListKeys(_keyLibraryOrder, serverId),
      _filterServerEntriesFromAllStringListKeys(_keyHiddenLibraries, serverId),
      _clearServerSelectedLibraryKeysEverywhere(serverId),
      _clearServerPerLibraryKeysEverywhere(_prefixLibrarySort, serverId),
      _clearServerPerLibraryKeysEverywhere(_prefixLibraryFilters, serverId),
      _clearServerPerLibraryKeysEverywhere(_prefixLibraryGrouping, serverId),
      _clearServerPerLibraryKeysEverywhere(_prefixLibraryTab, serverId),
    ]);
  }

  Future<void> _clearLibraryPreferencesForServerPrefix(String prefix, ServerId serverId) async {
    await Future.wait([
      _filterServerEntriesFromStringList('$prefix$_keyLibraryOrder', serverId),
      _filterServerEntriesFromStringList('$prefix$_keyHiddenLibraries', serverId),
      _clearSelectedLibraryForServer('$prefix$_keySelectedLibraryKey', serverId),
      _clearKeysWithPrefixForServer('$prefix$_prefixLibrarySort', serverId),
      _clearKeysWithPrefixForServer('$prefix$_prefixLibraryFilters', serverId),
      _clearKeysWithPrefixForServer('$prefix$_prefixLibraryGrouping', serverId),
      _clearKeysWithPrefixForServer('$prefix$_prefixLibraryTab', serverId),
    ]);
  }

  Future<void> saveLibraryOrder(List<String> libraryKeys, {String? profileId}) async {
    final prefix = _prefixFor(profileId);
    await _setStringList('$prefix$_keyLibraryOrder', libraryKeys);
  }

  List<String>? getLibraryOrder() => _readScopedWithLegacyMigration<List<String>>(
    _keyLibraryOrder,
    prefix: _userPrefix,
    read: _getStringList,
    write: _setStringList,
  );

  Future<void> clearLibraryOrder({required String profileId, void Function()? checkCurrent}) =>
      _resetScopedPreference(_keyLibraryOrder, profileId: profileId, checkCurrent: checkCurrent);

  @Deprecated(
    'Use setActiveProfileId / getActiveProfileId. '
    'Only ConnectionBootstrap._promoteActiveProfileFromLegacy may read this.',
  )
  String? getCurrentUserUUID() {
    return readNullableString(_keyCurrentUserUUID);
  }

  Future<void> clearCurrentUserUUID() async {
    await prefs.remove(_keyCurrentUserUUID);
  }

  Future<void> clearUserData() async {
    await Future.wait([clearCredentials(), clearLibraryPreferences()]);
  }


  @Deprecated(
    'Read PlexAccountConnection.servers from ConnectionRegistry. '
    'Only ConnectionBootstrap.migrateLegacyPlexAccount may use this.',
  )
  String? getServersListJson() {
    return readNullableString(_keyServersList);
  }

  Future<void> clearServersList() async {
    await prefs.remove(_keyServersList);
  }

  Future<void> clearMultiServerData() async {
    await Future.wait([clearServersList(), clearServerOrder(), _clearKeysWithPrefix(_prefixServerEndpoint)]);
  }

  Future<void> clearServerOrder() async {
    await prefs.remove(_keyServerOrder);
  }


  String? getActiveProfileId() => readNullableString(_keyActiveProfileId);

  Future<void> setActiveProfileId(String id) async {
    await prefs.setString(_keyActiveProfileId, id);
  }

  Future<void> clearActiveProfileId() async {
    await prefs.remove(_keyActiveProfileId);
  }

  Future<void> savePlexHomeUsersCache(String connectionId, List<Map<String, dynamic>> users) async {
    await prefs.setString('$_prefixPlexHomeUsers$connectionId', json.encode(users));
  }

  String? getPlexHomeUsersCacheJson(String connectionId) {
    return readNullableString('$_prefixPlexHomeUsers$connectionId');
  }

  Future<void> clearPlexHomeUsersCache(String connectionId) async {
    await prefs.remove('$_prefixPlexHomeUsers$connectionId');
  }

  Future<void> clearAllPlexHomeUsersCache() async {
    await _clearKeysWithPrefix(_prefixPlexHomeUsers);
  }

  Future<void> markProfileUsed(String profileId, DateTime at) async {
    await prefs.setInt('$_prefixProfileLastUsed$profileId', at.millisecondsSinceEpoch);
  }

  DateTime? getProfileLastUsed(String profileId) {
    final ms = readNullableInt('$_prefixProfileLastUsed$profileId');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> clearAllProfileLastUsed() async {
    await _clearKeysWithPrefix(_prefixProfileLastUsed);
  }

  Future<void> clearProfileLastUsed(String profileId) async {
    await prefs.remove('$_prefixProfileLastUsed$profileId');
  }

  Future<void> clearUserScopedPreferencesForProfile(String profileId) async {
    await _clearKeysWithPrefix(_userPrefixForProfileId(profileId));
  }

  Future<void> clearAllUserScopedPreferences() async {
    await _clearKeysWithPrefix('user_');
  }


  List<String>? _getStringList(String key) {
    final jsonString = readNullableString(key);
    if (jsonString == null) return null;

    try {
      final decoded = json.decode(jsonString) as List<dynamic>;
      return decoded.map((e) => e.toString()).toList();
    } catch (e) {
      return null;
    }
  }

  Map<String, dynamic>? _readJsonMap(String key, {bool legacyStringOk = false}) {
    final jsonString = readNullableString(key);
    if (jsonString == null) return null;

    return decodeJsonStringToMap(jsonString, legacyStringOk: legacyStringOk);
  }

  Future<void> _clearKeysWithPrefix(String prefix) async {
    final keys = prefs.keys.where((k) => k.startsWith(prefix)).toList(growable: false);
    await Future.wait(keys.map((k) => prefs.remove(k)));
  }

  bool _belongsToServer(String value, ServerId serverId) => value.startsWith('$serverId:');

  Future<void> _filterServerEntriesFromStringList(String key, ServerId serverId) async {
    final values = _getStringList(key);
    if (values == null || values.isEmpty) return;
    final filtered = values.where((value) => !_belongsToServer(value, serverId)).toList(growable: false);
    if (filtered.length == values.length) return;
    if (filtered.isEmpty) {
      await prefs.remove(key);
    } else {
      await _setStringList(key, filtered);
    }
  }

  Future<void> _forEachScopedKey(String baseKey, Future<void> Function(String key) op) async {
    final keys = prefs.keys
        .where((key) => key == baseKey || (key.startsWith('user_') && key.endsWith('_$baseKey')))
        .toList(growable: false);
    await Future.wait(keys.map(op));
  }

  Future<void> _filterServerEntriesFromAllStringListKeys(String baseKey, ServerId serverId) =>
      _forEachScopedKey(baseKey, (key) => _filterServerEntriesFromStringList(key, serverId));

  Future<void> _clearSelectedLibraryForServer(String key, ServerId serverId) async {
    final selected = readNullableString(key);
    if (selected != null && _belongsToServer(selected, serverId)) {
      await prefs.remove(key);
    }
  }

  Future<void> _clearServerSelectedLibraryKeysEverywhere(ServerId serverId) =>
      _forEachScopedKey(_keySelectedLibraryKey, (key) => _clearSelectedLibraryForServer(key, serverId));

  Future<void> _clearKeysWithPrefixForServer(String keyPrefix, ServerId serverId) async {
    final serverPrefix = '$serverId:';
    final keys = prefs.keys
        .where((key) => key.startsWith(keyPrefix) && key.substring(keyPrefix.length).startsWith(serverPrefix))
        .toList(growable: false);
    await Future.wait(keys.map((key) => prefs.remove(key)));
  }

  Future<void> _clearServerPerLibraryKeysEverywhere(String basePrefix, ServerId serverId) async {
    final serverPrefix = '$serverId:';
    final scopedMarker = '_$basePrefix';
    final keys = prefs.keys
        .where((key) {
          if (key.startsWith(basePrefix)) {
            return key.substring(basePrefix.length).startsWith(serverPrefix);
          }
          if (!key.startsWith('user_')) return false;
          final markerIndex = key.lastIndexOf(scopedMarker);
          if (markerIndex == -1) return false;
          final suffix = key.substring(markerIndex + scopedMarker.length);
          return suffix.startsWith(serverPrefix);
        })
        .toList(growable: false);
    await Future.wait(keys.map((key) => prefs.remove(key)));
  }


  Future<void> _setJsonMap(String key, Map<String, dynamic> data) async {
    final jsonString = json.encode(data);
    await prefs.setString(key, jsonString);
  }

  Future<void> _setStringList(String key, List<String> list) async {
    final jsonString = json.encode(list);
    await prefs.setString(key, jsonString);
  }
}
