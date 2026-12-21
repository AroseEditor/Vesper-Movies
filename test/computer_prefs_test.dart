import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:vyse_tv/core/platform/computer_prefs.dart';

const _saved = <String, Object>{
  'flutter.name': 'Sam "the reader" \\ O\'Neil',
  'flutter.count': 3,
  'flutter.ratio': 1.5,
  'flutter.on': true,
  'flutter.off': false,
  'flutter.list': ['one', 'two, with a comma', 'three } with a brace', 'four ] with a bracket'],
  'flutter.session': '{"token":"abc","record":{"id":"u1","tags":["x","y"]}}',
  'flutter.accents': 'café, 日本語, 😀',
  'servers.volume': 80,
};

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vyse_prefs_');
    file = File('${dir.path}${Platform.pathSeparator}${ComputerPrefs.fileName}');
    ComputerPrefs.repair = null;
  });

  final opened = <ComputerPrefs>[];

  tearDown(() async {
    for (final store in opened) {
      await store.copyMade;
    }
    opened.clear();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  ComputerPrefs open() {
    final store = ComputerPrefs(folder: () async => dir);
    opened.add(store);
    return store;
  }
  Future<Map<String, Object>> all(ComputerPrefs s) => s.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: '')));
  Map<String, dynamic> onDisk() => json.decode(file.readAsStringSync()) as Map<String, dynamic>;
  List<String> beside() => [for (final e in dir.listSync()) e.path.substring(e.path.lastIndexOf(Platform.pathSeparator) + 1)]..sort();
  List<int> bytesOf(Map<String, Object> m) => utf8.encode(json.encode(m));

  test('reads the file the package wrote: every kind of value, both kinds of key', () async {
    file.writeAsStringSync(json.encode(_saved));
    final store = open();
    expect(await all(store), _saved);
    expect(ComputerPrefs.repair, isNull);
    final legacy = await store.getAllWithParameters(GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')));
    expect(legacy.keys, isNot(contains('servers.volume')));
    expect(legacy.length, _saved.length - 1);
  });

  test('the first start: no file, nothing saved, and the first change makes the file', () async {
    final store = open();
    expect(await all(store), isEmpty);
    expect(file.existsSync(), isFalse);
    expect(await store.setValue('String', 'flutter.a', 'b'), isTrue);
    expect(onDisk(), {'flutter.a': 'b'});
  });

  test('a change replaces the file whole, and leaves nothing half-made beside it', () async {
    file.writeAsStringSync(json.encode(_saved));
    final store = open();
    await store.setValue('Int', 'flutter.count', 4);
    await store.remove('flutter.on');
    await store.copyMade;
    expect(onDisk(), {..._saved, 'flutter.count': 4}..remove('flutter.on'));
    expect(beside(), [ComputerPrefs.fileName, '${ComputerPrefs.fileName}.bak']);
  });

  test('changes made together are written once', () async {
    final store = open();
    await all(store);
    await Future.wait([for (var i = 0; i < 40; i++) store.setValue('Int', 'flutter.k$i', i)]);
    expect(store.writes, 1);
    expect(onDisk().length, 40);
  });

  test('a value saved as it already is, or a key that was not there, writes nothing', () async {
    file.writeAsStringSync(json.encode(_saved));
    final store = open();
    expect(await store.setValue('String', 'flutter.accents', 'café, 日本語, 😀'), isTrue);
    expect(await store.setValue('StringList', 'flutter.list', List<String>.of(_saved['flutter.list']! as List<String>)), isTrue);
    expect(await store.remove('flutter.never'), isTrue);
    expect(store.writes, 0);
    await store.setValue('String', 'flutter.accents', 'changed');
    expect(store.writes, 1);
  });

  test('a file cut short: what is whole before the cut is kept, the file reads again, the damaged one is set aside', () async {
    final whole = bytesOf(_saved);
    final cut = whole.length - 25;
    file.writeAsBytesSync(whole.sublist(0, cut));
    final store = open();
    final got = await all(store);
    expect(got['flutter.name'], _saved['flutter.name']);
    expect(got['flutter.list'], _saved['flutter.list']);
    expect(got['flutter.ratio'], 1.5);
    expect(got.keys, isNot(contains('servers.volume')));
    expect(ComputerPrefs.repair?.kind, PrefsRepairKind.salvaged);
    expect(ComputerPrefs.repair?.kept, got.length);
    expect(onDisk(), got);
    expect(File('${file.path}.damaged').readAsBytesSync(), whole.sublist(0, cut));
    ComputerPrefs.repair = null;
    expect(await all(open()), got);
    expect(ComputerPrefs.repair, isNull);
  });

  test('cut at every place: never an error, never a value that was not saved', () async {
    final whole = bytesOf(_saved);
    for (var cut = 1; cut < whole.length; cut++) {
      final got = ComputerPrefs.salvage(whole.sublist(0, cut));
      for (final e in got.entries) {
        expect(e.value, _saved[e.key], reason: 'cut at $cut: ${e.key}');
      }
    }
    expect(ComputerPrefs.salvage(whole), _saved);
  });

  test('a whole list with the end of another after it (two copies of VyseTV wrote at once) reads in full', () async {
    final longer = bytesOf({..._saved, 'flutter.more': 'x' * 400});
    final shorter = bytesOf(_saved);
    file.writeAsBytesSync([...shorter, ...longer.sublist(shorter.length)]);
    final store = open();
    expect(await all(store), _saved);
    expect(ComputerPrefs.repair?.kind, PrefsRepairKind.salvaged);
    expect(onDisk(), _saved);
  });

  test('a number cut short at the very end is not taken for the number', () {
    expect(ComputerPrefs.salvage(utf8.encode('{"a":1,"b":12')), {'a': 1});
    expect(ComputerPrefs.salvage(utf8.encode('{"a":1,"b":tru')), {'a': 1});
    expect(ComputerPrefs.salvage(utf8.encode('{"a":1,"b":"whole"')), {'a': 1});
    expect(ComputerPrefs.salvage(utf8.encode('{"a":1,"b":"whole",')), {'a': 1, 'b': 'whole'});
    expect(ComputerPrefs.salvage(utf8.encode('not a settings file at all')), isEmpty);
    expect(ComputerPrefs.salvage(const []), isEmpty);
  });

  test('a file of zeros (what a power cut leaves): the copy made at an earlier start is put back', () async {
    file.writeAsStringSync(json.encode(_saved));
    final first = open();
    await all(first);
    await first.copyMade;
    expect(json.decode(File('${file.path}.bak').readAsStringSync()), _saved);
    await first.setValue('String', 'flutter.later', 'lost with the power');
    file.writeAsBytesSync(List<int>.filled(file.lengthSync(), 0));

    final store = open();
    expect(await all(store), _saved);
    expect(ComputerPrefs.repair?.kind, PrefsRepairKind.fromCopy);
    expect(onDisk(), _saved);
    await store.copyMade;
    expect(json.decode(File('${file.path}.bak').readAsStringSync()), _saved);
  });

  test('a file cut short and a copy: the copy fills in what the cut took', () async {
    file.writeAsStringSync(json.encode(_saved));
    final first = open();
    await all(first);
    await first.copyMade;
    await first.setValue('Int', 'flutter.count', 99);
    final now = file.readAsBytesSync();
    file.writeAsBytesSync(now.sublist(0, now.length - 30));

    final got = await all(open());
    expect(got['flutter.count'], 99);
    expect(got['servers.volume'], 80);
    expect(got.length, _saved.length);
    expect(ComputerPrefs.repair?.kind, PrefsRepairKind.salvaged);
  });

  test('nothing readable and no copy: VyseTV starts as new, keeps the damaged file, and saves again', () async {
    file.writeAsBytesSync(List<int>.filled(5000, 0));
    final store = open();
    expect(await all(store), isEmpty);
    expect(ComputerPrefs.repair?.kind, PrefsRepairKind.startedNew);
    expect(File('${file.path}.damaged').lengthSync(), 5000);
    expect(await store.setValue('Bool', 'flutter.intro_seen', true), isTrue);
    expect(onDisk(), {'flutter.intro_seen': true});
  });

  test('an empty file: the copy when there is one, a first start when there is none', () async {
    file.writeAsBytesSync(const []);
    expect(await all(open()), isEmpty);
    expect(ComputerPrefs.repair, isNull);

    File('${file.path}.bak').writeAsStringSync(json.encode(_saved));
    file.writeAsBytesSync(const []);
    expect(await all(open()), _saved);
    expect(ComputerPrefs.repair?.kind, PrefsRepairKind.fromCopy);
  });

  test('valid JSON that is not a list of settings is a damaged file, not a crash', () async {
    file.writeAsStringSync('["a list"]');
    expect(await all(open()), isEmpty);
    expect(ComputerPrefs.repair?.kind, PrefsRepairKind.startedNew);
  });

  test('odd values in a file that reads are left out, the rest kept', () async {
    file.writeAsStringSync('{"flutter.a":"kept","flutter.b":null,"flutter.c":{"nested":1},"flutter.d":[1,"x"]}');
    expect(await all(open()), {
      'flutter.a': 'kept',
      'flutter.d': ['1', 'x'],
    });
    expect(ComputerPrefs.repair, isNull);
  });

  test('a number the file cannot hold is not kept, and saving goes on working', () async {
    final store = open();
    expect(await store.setValue('Double', 'flutter.bad', double.nan), isFalse);
    expect(await store.setValue('Double', 'flutter.good', 2.5), isTrue);
    expect(onDisk(), {'flutter.good': 2.5});
  });

  test('what an unfinished write left behind is cleared at the next start', () async {
    file.writeAsStringSync(json.encode(_saved));
    final old = File('${file.path}.4242.tmp')..writeAsStringSync('half');
    old.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
    final fresh = File('${file.path}.4343.tmp')..writeAsStringSync('another copy of VyseTV, writing right now');
    final other = File('${dir.path}${Platform.pathSeparator}downloads.json')..writeAsStringSync('[]');
    await all(open());
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(other.existsSync(), isTrue);
  });

  test('SharedPreferences opens on a damaged file (it was this that kept VyseTV from starting)', () async {
    final whole = bytesOf(_saved);
    file.writeAsBytesSync(whole.sublist(0, whole.length - 25));
    final store = open();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferencesAsyncPlatform.instance = ComputerPrefsAsync(store);
    SharedPreferences.resetStatic();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('name'), _saved['flutter.name']);
    expect(prefs.getInt('count'), 3);
    expect(prefs.getDouble('ratio'), 1.5);
    expect(prefs.getBool('on'), isTrue);
    expect(prefs.getStringList('list'), _saved['flutter.list']);
  });

  test('both APIs share one set of values and one file', () async {
    file.writeAsStringSync(json.encode(_saved));
    final store = open();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferencesAsyncPlatform.instance = ComputerPrefsAsync(store);
    SharedPreferences.resetStatic();
    final legacy = await SharedPreferences.getInstance();
    final other = SharedPreferencesAsync();

    expect(await other.getInt('servers.volume'), 80);
    await legacy.setString('theme', 'dark');
    await other.setInt('servers.volume', 55);
    await other.setStringList('servers.order', ['a', 'b']);
    await legacy.setStringList('list', ['changed']);
    await legacy.remove('off');
    expect(await other.getString('flutter.theme'), 'dark');
    expect(await other.getStringList('flutter.list'), ['changed']);
    final expected = {..._saved, 'flutter.theme': 'dark', 'servers.volume': 55, 'servers.order': ['a', 'b'], 'flutter.list': ['changed']}..remove('flutter.off');
    expect(onDisk(), expected);

    final cached = await SharedPreferencesWithCache.create(cacheOptions: const SharedPreferencesWithCacheOptions(allowList: {'servers.volume', 'servers.order'}));
    expect(cached.getInt('servers.volume'), 55);
    await cached.clear();
    expect(onDisk(), {...expected}..remove('servers.volume')..remove('servers.order'));

    expect(await all(open()), onDisk());
  });

  test('a list handed back is a copy: changing it changes nothing saved', () async {
    file.writeAsStringSync(json.encode(_saved));
    final store = open();
    final got = await all(store);
    (got['flutter.list']! as List<String>).add('added outside');
    expect((await all(store))['flutter.list'], _saved['flutter.list']);
  });
}
