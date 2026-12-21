import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/catalog/tmdb_key.dart';
import 'package:vyse_tv/data/phone_edit/phone_settings.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';

import 'bed/phase8_pages.dart';
import 'harness.dart';

const _v3 = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
const _v4 = 'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJtYWRlLXVwIn0.bWFkZS11cC1zaWduYXR1cmU';
const _wrong = '0000000000000000000000000000dead';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  late FakeRoute route;
  final revoked = <String>{};
  var down = false;
  setUp(() {
    revoked.clear();
    down = false;
    Bed.http.seen.clear();
    Bed.http.sent.clear();
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host != 'api.themoviedb.org') return route(method, uri);
      if (down) return const FakeReply(503, <int>[]);
      final bearer = Bed.http.sent['$method $uri']?['authorization'];
      final key = bearer != null && bearer.startsWith('Bearer ') ? bearer.substring(7) : uri.queryParameters['api_key'];
      final takes = key == builtInTmdbKey || ((key == _v3 || key == _v4) && !revoked.contains(key));
      if (!takes) return FakeReply.json({'status_code': 7, 'status_message': 'Invalid API key: You must be granted a valid key.', 'success': false}, status: 401);
      if (uri.path == '/3/authentication') return FakeReply.json({'success': true, 'status_code': 1, 'status_message': 'Success.'});
      return route(method, uri);
    };
  });
  tearDown(() async {
    Bed.http.route = route;
    await TmdbKey.remove();
  });

  List<String> tmdbSince(int from) => [for (final s in Bed.http.seen.skip(from)) if (s.contains('//api.themoviedb.org/')) s];
  String? bearerOf(String request) => Bed.http.sent[request]?['authorization'];

  test("no key of your own: every TMDB request goes with VyseTV's, in the address", () async {
    expect((TmdbKey.own.value, TmdbKey.current), (false, builtInTmdbKey));
    await Tmdb.get('/movie/1001');
    final asked = tmdbSince(0).single;
    expect(asked, 'GET https://api.themoviedb.org/3/movie/1001?api_key=$builtInTmdbKey&language=en-US');
    expect(bearerOf(asked), isNull);
  });

  test('a v3 API key: checked with TMDB, then in the address of every request (catalog, film sources, subtitles)', () async {
    expect(await TmdbKey.save('  api_key=$_v3 '), isTrue, reason: 'pasted with what was around it');
    expect(tmdbSince(0).single, 'GET https://api.themoviedb.org/3/authentication?api_key=$_v3');
    expect((TmdbKey.own.value, TmdbKey.current, TmdbKey.stale.value), (true, _v3, false));

    var from = Bed.http.seen.length;
    await Tmdb.get('/movie/1002');
    expect(tmdbSince(from).single, 'GET https://api.themoviedb.org/3/movie/1002?api_key=$_v3&language=en-US');

    from = Bed.http.seen.length;
    final meta = await getTmdbMetadata('1003', false);
    expect(meta.imdbId, 'tt7001003');
    expect(tmdbSince(from).single, startsWith('GET https://api.themoviedb.org/3/movie/1003?api_key=$_v3&append_to_response='));

    from = Bed.http.seen.length;
    await fetchSubtitles(Bed.catalogue[4]);
    expect(tmdbSince(from), contains('GET https://api.themoviedb.org/3/movie/1004?api_key=$_v3&append_to_response=external_ids'));
    expect(tmdbSince(from).where((s) => s.contains(builtInTmdbKey)), isEmpty);
  });

  test('a v4 API Read Access Token: in a Bearer header, and not in the address', () async {
    expect(await TmdbKey.save('Bearer $_v4'), isTrue);
    expect(TmdbKey.current, _v4);
    for (final ask in [() => Tmdb.get('/movie/1005'), () => tmdbJson('/tv/2005')]) {
      final from = Bed.http.seen.length;
      await ask();
      final asked = tmdbSince(from).single;
      expect(asked, isNot(contains('api_key')));
      expect(bearerOf(asked), 'Bearer $_v4');
    }
  });

  test("a key TMDB doesn't take is not saved; TMDB not answering is not a wrong key", () async {
    expect(await TmdbKey.save(_wrong), isFalse);
    expect((TmdbKey.own.value, TmdbKey.current), (false, builtInTmdbKey));
    down = true;
    await expectLater(TmdbKey.save(_v3), throwsA(anything));
    expect(TmdbKey.own.value, isFalse);
  });

  test("TMDB stops taking your key (401): that request is asked again with VyseTV's, the next go with VyseTV's, and stale is set until a new key", () async {
    expect(await TmdbKey.save(_v3), isTrue);
    revoked.add(_v3);
    var from = Bed.http.seen.length;
    final json = await Tmdb.get('/movie/popular');
    expect(json['results'], isNotEmpty, reason: 'the answer still comes');
    expect(tmdbSince(from), [contains('api_key=$_v3'), contains('api_key=$builtInTmdbKey')]);
    expect((TmdbKey.stale.value, TmdbKey.own.value, TmdbKey.current), (true, true, builtInTmdbKey));

    from = Bed.http.seen.length;
    await Tmdb.get('/movie/top_rated');
    expect(tmdbSince(from).single, contains('api_key=$builtInTmdbKey'), reason: 'not asked with yours again this session');

    expect(await TmdbKey.save(_v4), isTrue);
    expect((TmdbKey.stale.value, TmdbKey.current), (false, _v4));
  });

  test('a key saved earlier is read from the keychain as the app starts', () async {
    const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'read' && (call.arguments as Map)['key'] == 'tmdb.key' ? _v3 : null);
    try {
      await TmdbKey.initialize();
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
    }
    expect((TmdbKey.own.value, TmdbKey.current), (true, _v3));
  });

  test('Edit on your phone: the TMDB key is a secret in Addons, checked with TMDB, and never sent back', () async {
    final item = phoneSections(fonts: const []).firstWhere((s) => s.id == 'addons').items.firstWhere((i) => i.id == 'tmdb.key');
    expect((item.id, item.kind, item.toJson()['value'], item.toJson()['href']), ('tmdb.key', 'secret', '', 'https://www.themoviedb.org/settings/api'));

    final bad = await item.take({'id': 'tmdb.key', 'v': _wrong});
    expect((bad?.what, bad?.note?.bad), (null, true));
    expect(TmdbKey.own.value, isFalse);

    final ok = await item.take({'id': 'tmdb.key', 'v': ' $_v3 '});
    expect(ok?.what, 'Your TMDB key is used now');
    expect(ok?.note?.bad, isFalse);
    expect((TmdbKey.own.value, TmdbKey.current), (true, _v3));
    expect(item.toJson()['value'], 'saved');
    expect(jsonEncode(item.toJson()), isNot(contains(_v3)));

    down = true;
    final off = await item.take({'id': 'tmdb.key', 'v': _v4});
    expect(off?.note?.text, "Couldn't reach TMDB. Try again in a moment.");
  });

  testWidgets("Settings > Addons: TMDB key above Your addons. With a remote: Add your key, a wrong one stays in the box with the reason, the right one is used; a key TMDB stops taking is said; Remove", (t) async {
    await openSettings(t, 'Addons');
    Rect at(String text) => t.getRect(find.text(text).first);
    expect(at('TMDB key').top < at('Your addons').top, isTrue, reason: 'above Your addons');
    expect(at('Find plugins').top < at('TMDB key').top, isTrue);
    expect(find.text("Vesper Movies's key is used"), findsOneWidget);

    await Bed.right(t);
    for (var i = 0; i < 20 && !Bed.focused().contains('Add your key'); i++) {
      await Bed.down(t);
    }
    expect(Bed.focused(), contains('Add your key'), reason: 'reached with Down from the top of the tab');
    expect(Bed.focusInView(), isTrue);
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    expect(find.text('Paste your API key or API Read Access Token'), findsOneWidget, reason: 'the box is open');

    await t.enterText(find.byType(TextField).last, _wrong);
    await t.pump();
    await t.tap(find.text('Check and save'));
    await Bed.settle(t, rounds: 4);
    expect(find.textContaining("TMDB didn't accept that key"), findsOneWidget);
    expect(TmdbKey.own.value, isFalse);

    await t.enterText(find.byType(TextField).last, _v3);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await Bed.settle(t, rounds: 6);
    expect(find.text('Paste your API key or API Read Access Token'), findsNothing, reason: 'the box closed');
    expect(find.text('Your TMDB key is used now'), findsOneWidget);
    expect(find.text('Your key'), findsOneWidget);
    expect(TmdbKey.current, _v3);
    await t.pump(const Duration(seconds: 10));

    revoked.add(_v3);
    await t.runAsync(() => Tmdb.get('/movie/popular'));
    await Bed.settle(t, rounds: 2);
    expect(find.text('Key not accepted'), findsOneWidget);
    expect(find.text("TMDB no longer accepts your key, so Vesper Movies's is used. Add a new one"), findsOneWidget);

    await t.ensureVisible(find.text('Remove'));
    await t.tap(find.text('Remove'));
    await Bed.settle(t, rounds: 4);
    expect((TmdbKey.own.value, TmdbKey.stale.value, TmdbKey.current), (false, false, builtInTmdbKey));
    expect(find.text('Add your key'), findsOneWidget);
  }, variant: OnScreens([Screens.laptop, Screens.tv]));
}
