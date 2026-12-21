import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences/util/legacy_to_async_migration_util.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:vyse_tv/core/platform/apple_tv_prefs.dart';

class _UserDefaults extends InMemorySharedPreferencesStore {
  _UserDefaults([super.data = const {}]) : super.withData();

  var peak = 0;

  Future<Map<String, Object>> all() => getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: '')));

  Future<int> size() async => (await all()).entries.fold<int>(0, (n, e) => n + AppleTvPrefs.costOf(e.key, e.value));

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    await super.setValue(valueType, key, value);
    final now = await size();
    if (now > peak) peak = now;
    return true;
  }
}

const megabyte = 1024 * 1024;

void main() {
  late Directory dir;
  final stores = <AppleTvPrefs>[];
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vyse_atv_prefs');
  });
  tearDown(() async {
    for (final s in stores) {
      await s.flush();
    }
    stores.clear();
    SharedPreferences.resetStatic();
    await dir.delete(recursive: true);
  });

  File file() => File('${dir.path}${Platform.pathSeparator}${AppleTvPrefs.fileName}');

  Future<(AppleTvPrefs, SharedPreferences)> start(_UserDefaults defaults) async {
    final store = AppleTvPrefs(defaults, folder: () async => dir, flushDelay: const Duration(milliseconds: 20));
    stores.add(store);
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferencesAsyncPlatform.instance = AppleTvPrefsAsync(store);
    SharedPreferences.resetStatic();
    return (store, await SharedPreferences.getInstance());
  }

  test('values of every kind come back from the file alone, as they were', () async {
    final (store, prefs) = await start(_UserDefaults());
    await prefs.setBool('b', true);
    await prefs.setInt('i', 42);
    await prefs.setDouble('d', 2.0);
    await prefs.setDouble('nan', double.nan);
    await prefs.setString('s', 'é' * 20000);
    await prefs.setStringList('l', ['a', 'b']);
    await prefs.remove('i');
    await store.flush();
    expect(file().existsSync(), isTrue);

    final (_, again) = await start(_UserDefaults());
    expect(again.getBool('b'), isTrue);
    expect(again.get('i'), isNull);
    expect(again.get('d'), isA<double>());
    expect(again.getDouble('d'), 2.0);
    expect(again.getDouble('nan')!.isNaN, isTrue);
    expect(again.getString('s'), 'é' * 20000);
    expect(again.getStringList('l'), ['a', 'b']);
  });

  test('Caches cleared: the app starts signed in with its settings, and the account sync remembers nothing (so it takes nothing off the account)', () async {
    final defaults = _UserDefaults();
    final (store, prefs) = await start(defaults);
    await prefs.setString('vyse.auth', '{"token":"t"}');
    await prefs.setString('play.quality', '1080p');
    await prefs.setString('mylist.items', 'x' * 40000);
    await prefs.setString('sync.known.u1', '{"progress":{"movie:1":[1,2]}}');
    await store.flush();

    await file().delete();
    final (_, again) = await start(defaults);
    expect(again.getString('vyse.auth'), '{"token":"t"}');
    expect(again.getString('play.quality'), '1080p');
    expect(again.getString('mylist.items'), isNull);
    expect(again.getString('sync.known.u1'), isNull, reason: 'kept only with the lists it describes');
  });

  test("UserDefaults that already outgrew it (1.0.9) is moved into the file at the first start, the biggest first", () async {
    final defaults = _UserDefaults({
      'flutter.watch.progress': 'w' * (900 * 1024),
      'flutter.music.music_like': 'm' * 60000,
      'flutter.sync.known.u1': '{"progress":{}}',
      'flutter.vyse.auth': '{"token":"t"}',
      'flutter.look.theme': 'bloom',
    });
    final (store, prefs) = await start(defaults);
    expect(prefs.getString('watch.progress')!.length, 900 * 1024);
    expect(prefs.getString('music.music_like')!.length, 60000);
    final kept = await defaults.all();
    expect(kept.keys.toSet(), {'flutter.vyse.auth', 'flutter.look.theme'});
    final saved = (json.decode(await file().readAsString()) as Map)['prefs'] as Map;
    expect(saved['flutter.watch.progress'], hasLength(900 * 1024));
    expect(saved['flutter.sync.known.u1'], '{"progress":{}}');
    expect(store.defaultsCost, lessThanOrEqualTo(AppleTvPrefs.budget));
  });

  test('a setting finds room in UserDefaults by letting go of a big value (which stays in the file)', () async {
    final defaults = _UserDefaults();
    final (store, prefs) = await start(defaults);
    for (var i = 0; i < 20; i++) {
      await prefs.setString('list$i', '${'x' * 16000}$i');
    }
    expect(store.defaultsCost, lessThanOrEqualTo(AppleTvPrefs.budget));
    final before = store.keptInDefaults.length;
    await prefs.setString('look.navOrder', 'n' * 6000);
    expect((await defaults.all())['flutter.look.navOrder'], 'n' * 6000);
    expect(store.keptInDefaults.length, before);
    expect(store.defaultsCost, lessThanOrEqualTo(AppleTvPrefs.budget));

    await store.flush();
    final (_, again) = await start(_UserDefaults(await defaults.all()));
    for (var i = 0; i < 20; i++) {
      expect(again.getString('list$i'), '${'x' * 16000}$i');
    }
    expect(again.getString('look.navOrder'), 'n' * 6000);
  });

  test('a value that grows too big leaves UserDefaults; the file has it first', () async {
    final defaults = _UserDefaults();
    final (_, prefs) = await start(defaults);
    await prefs.setString('mylist.items', 'small');
    expect((await defaults.all())['flutter.mylist.items'], 'small');
    await prefs.setString('mylist.items', 'big' * 10000);
    expect((await defaults.all()).containsKey('flutter.mylist.items'), isFalse);
    final saved = (json.decode(await file().readAsString()) as Map)['prefs'] as Map;
    expect(saved['flutter.mylist.items'], 'big' * 10000);
  });

  test("SharedPreferencesAsync (the media servers' settings) is the same store, and copying the old API's keys over stays small", () async {
    final defaults = _UserDefaults();
    final (store, prefs) = await start(defaults);
    await prefs.setString('watch.progress', 'p' * 300000);
    await prefs.setString('look.theme', 'violet');
    await migrateLegacySharedPreferencesToSharedPreferencesAsyncIfNecessary(
      legacySharedPreferencesInstance: prefs,
      sharedPreferencesAsyncOptions: const SharedPreferencesOptions(),
      migrationCompletedKey: 'migrated',
    );
    final async = SharedPreferencesAsync();
    expect(await async.getString('watch.progress'), hasLength(300000));
    expect(await async.getString('look.theme'), 'violet');
    expect(await async.getBool('migrated'), isTrue);
    await async.setStringList('servers', ['a', 'b']);
    expect(await async.getStringList('servers'), ['a', 'b']);
    expect(await async.getKeys(), containsAll(['watch.progress', 'flutter.watch.progress', 'servers']));
    expect(store.defaultsCost, lessThanOrEqualTo(AppleTvPrefs.budget));
    expect((await defaults.all()).containsKey('watch.progress'), isFalse);

    await async.clear(allowList: {'servers'});
    expect(await async.getStringList('servers'), isNull);
    expect(await async.getString('look.theme'), 'violet');
  });

  test('no folder to write in: the app still starts, and UserDefaults still stays small', () async {
    final defaults = _UserDefaults();
    final store = AppleTvPrefs(defaults, folder: () async => throw const FileSystemException('no folder'));
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('watch.progress', 'p' * (2 * megabyte));
    expect(prefs.getString('watch.progress'), hasLength(2 * megabyte));
    expect(await defaults.size(), lessThanOrEqualTo(AppleTvPrefs.budget));
    await store.flush();
  });
}
