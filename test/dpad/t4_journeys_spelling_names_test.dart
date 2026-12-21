import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/spelling.dart';
import 'package:vyse_tv/data/catalog/tmdb_key.dart';
import 'package:vyse_tv/data/catalog/tmdb_reach.dart';
import 'package:vyse_tv/screens/anime/anime_page.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/screens/library/my_list_page.dart';
import 'package:vyse_tv/screens/search/search_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/dialogs/tmdb_help.dart';
import 'package:vyse_tv/widgets/media_rows.dart';

import 'harness.dart';

const _typos = {'intersteller': 'interstellar', 'harry poter': 'harry potter'};
const _thins = {'the boyz': 'the boys', 'stranger thigns': 'stranger things'};
String get _typo => OnScreens.current == Screens.tv ? 'intersteller' : 'harry poter';
String get _thin => OnScreens.current == Screens.tv ? 'the boyz' : 'stranger thigns';
const _key = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';

Map<String, Object> _none() => {'results': <Object>[], 'page': 1, 'total_pages': 1, 'total_results': 0};

Map<String, Object> _obscure() => {
  'results': [
    for (var i = 0; i < 2; i++)
      {'id': 9100 + i, 'title': ['The Roez Boyz', 'Mission Boyz'][i], 'poster_path': '/p${9100 + i}.jpg', 'vote_count': 3, 'vote_average': 5.0, 'release_date': '2019-01-01'},
  ],
  'page': 1,
  'total_pages': 1,
  'total_results': 2,
};

void main() {
  late FakeRoute route;
  var blocked = false;
  setUpAll(() async {
    SearchPage.spellingPause = Duration.zero;
    await Bed.boot(as: TargetPlatform.android);
    await Bed.withContent();
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host == 'api.themoviedb.org' && blocked) throw const SocketException('No route to host');
      if (uri.host == 'suggestqueries.google.com') {
        final q = uri.queryParameters['q'] ?? '';
        final fixed = _typos[q];
        return FakeReply.json([
          q,
          if (fixed != null) [fixed, '$fixed cast'] else if (_thins.containsKey(q)) [q, '$q members'] else <String>[],
        ]);
      }
      if (uri.host == 'en.wikipedia.org') {
        final q = uri.queryParameters['srsearch'] ?? '';
        return FakeReply.json({
          'query': {
            'searchinfo': {if (_thins[q] != null) 'suggestion': _thins[q]},
            'search': <Object>[],
          },
        });
      }
      if (uri.host == 'api.themoviedb.org' && uri.path == '/3/authentication') {
        return uri.queryParameters['api_key'] == _key
            ? FakeReply.json({'success': true})
            : FakeReply.json({'status_code': 7, 'success': false}, status: 401);
      }
      if (uri.host == 'api.themoviedb.org' && uri.path.startsWith('/3/search/')) {
        final q = uri.queryParameters['query'];
        if (_typos.containsKey(q)) return FakeReply.json(_none());
        if (_thins.containsKey(q)) return FakeReply.json(uri.path.endsWith('/movie') ? _obscure() : _none());
      }
      return route(method, uri);
    };
  });
  tearDownAll(() => Bed.http.route = route);
  tearDown(() async {
    blocked = false;
    AppSettings.homeNames.value = false;
    AppSettings.dns.value = '';
    TmdbReach.debugReset();
    Spelling.debugReset();
    await TmdbKey.remove();
  });
  final screens = OnScreens(Screens.android);

  Future<void> asDevice(WidgetTester t) async {
    TvDetectionService.debugReset();
    await t.runAsync(() => TvDetectionService.getInstance(forceTv: OnScreens.current == Screens.tv));
    addTearDown(TvDetectionService.debugReset);
  }

  Finder box() => find.descendant(of: find.byType(SearchPage), matching: find.byType(EditableText)).first;
  bool typing() => FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;
  Finder words(String s) => find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText()) == s);
  Finder wordsIn(String s) => find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').contains(s));

  Future<void> search(WidgetTester t, String q) async {
    await Bed.openSection(t, 'search');
    t.widget<EditableText>(box()).focusNode.requestFocus();
    await Bed.settle(t, rounds: 2);
    t.testTextInput.enterText(q);
    await Bed.settle(t, rounds: 10);
  }

  test('a better spelling: close to what was typed, not just more of it', () {
    expect(Spelling.distance('inceptoin', 'inception'), 1, reason: 'two letters swapped are one change');
    expect(Spelling.norm('Spider-Man: No Way Home'), 'spidermannowayhome');
    expect(Spelling.rank('narto', ['narto drama', 'naruto', 'narto drama english']), ['naruto']);
    expect(Spelling.rank('intersteller', ['interstellar', 'interstellar cast', 'interstellar 2']), ['interstellar', 'interstellar 2']);
    expect(Spelling.rank('dune part to', ['dune part two', 'dune part to', 'dune part to cast']), ['dune part two']);
    expect(Spelling.rank('hunterxhunter', ['hunterxhunter 1999']), isEmpty, reason: 'only added to: another search');
    expect(Spelling.rank('spidermn', ['spider man', 'spiderman', 'spider man 2']), ['spider man', 'spider man 2']);
    expect(Spelling.rank('breking bad', ['barbarian', 'breaking bad']), ['breaking bad'], reason: 'far off: left out');
  });

  testWidgets('a misspelling that finds nothing: the better spelling\'s results, a way back to what was typed, with a remote', (t) async {
    await asDevice(t);
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await search(t, _typo);
      await Bed.picture(t, 'spelling/showing_results_for');
      expect(wordsIn('Showing results for ${_typos[_typo]}'), findsOneWidget);
      expect(words('Search instead for '), findsOneWidget);
      expect(find.text('Movies'), findsWidgets, reason: "the better spelling's results");
      expect(Bed.http.seen.where((s) => s.contains('suggestqueries.google.com')), isNotEmpty);

      await Bed.dpadMode(t);
      for (var i = 0; i < 3 && (typing() || !Bed.focused().contains(_typo)); i++) {
        await Bed.down(t);
      }
      expect(Bed.focused(), contains(_typo), reason: 'Down from the search box: "Search instead for"');
      await Bed.picture(t, 'spelling/showing_results_for_focus');
      await Bed.ok(t);
      await Bed.settle(t, rounds: 4);
      expect(find.textContaining('No results for "$_typo"'), findsOneWidget, reason: 'as typed, never respelled');
      expect(t.widget<EditableText>(box()).controller.text, _typo);
    });
    expect(problems, isEmpty);
  }, variant: screens);

  testWidgets('a misspelling that finds a few little-known titles: "Did you mean", which searches for it', (t) async {
    await asDevice(t);
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await search(t, _thin);
      await Bed.picture(t, 'spelling/did_you_mean');
      expect(words('The Roez Boyz'), findsWidgets, reason: 'what was typed found these, and they stay');
      expect(words(_thins[_thin]!), findsOneWidget, reason: "Wikipedia's better spelling");
      expect(words('Did you mean '), findsOneWidget);
      await t.tap(words(_thins[_thin]!));
      await Bed.settle(t, rounds: 8);
      expect(t.widget<EditableText>(box()).controller.text, _thins[_thin]);
      expect(words('Did you mean '), findsNothing);
    });
    expect(problems, isEmpty);
  }, variant: screens);

  testWidgets('a search that finds what it should asks no spelling service', (t) async {
    await asDevice(t);
    await Bed.pumpShell(t);
    final before = Bed.http.seen.length;
    await search(t, OnScreens.current == Screens.tv ? 'long night' : 'low tide');
    final asked = Bed.http.seen.skip(before).where((s) => s.contains('suggestqueries') || s.contains('wikipedia') || s.contains('duckduckgo'));
    expect(asked, isEmpty);
    expect(words('Did you mean '), findsNothing);
    expect(wordsIn('Showing results for'), findsNothing);
  }, variant: screens);

  for (final (section, name, page) in const [('movies', 'movies', DiscoverPage), ('anime', 'anime', AnimePage), ('list', 'my_list', MyListPage)]) {
    testWidgets('names under posters: $name, every card the same height, the ring round the poster', (t) async {
      await asDevice(t);
      AppSettings.homeNames.value = true;
      await Bed.pumpShell(t);
      final problems = await Bed.overflows(() async {
        await Bed.openSection(t, section);
        await Bed.settle(t, rounds: 6);
        final names = find.descendant(of: find.byType(page), matching: find.byType(CardName));
        expect(names, findsWidgets);
        final cards = [for (final e in names.evaluate()) e.findAncestorStateOfType<State<Pressable>>()!];
        final height = cards.first.context.size!.height;
        for (final card in cards) {
          expect(card.context.size!.height, height, reason: 'one height for every card, name and all');
          expect(card.widget.focusInset.bottom, CardName.heightOf(card.context), reason: 'the ring round the poster, not the name');
        }
        await Bed.picture(t, 'names/$name');
        await Bed.dpadMode(t);
        await Bed.focus(t, find.byWidget(cards.first.widget));
        await Bed.picture(t, 'names/${name}_focus');
        expect(PosterNames.on, isTrue);
      });
      expect(problems, isEmpty);
    }, variant: screens);
  }

  testWidgets('names under posters off on a phone: the grid as it was; a TV writes them anyway', (t) async {
    await asDevice(t);
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'movies');
    await Bed.settle(t, rounds: 4);
    final names = find.descendant(of: find.byType(DiscoverPage), matching: find.byType(CardName));
    expect(names, OnScreens.current == Screens.tv ? findsWidgets : findsNothing);
    AppSettings.homeNames.value = true;
    await Bed.settle(t, rounds: 3);
    expect(names, findsWidgets, reason: 'the grid follows the switch at once');
  }, variant: screens);

  testWidgets("TMDB blocked: Encrypted DNS goes on by itself with a toast and TMDB is asked again; still blocked, a key of your own is offered, once", (t) async {
    await asDevice(t);
    final tv = OnScreens.current == Screens.tv;
    TmdbReach.isOnline = () async => true;
    await Bed.pumpShell(t);
    expect(TmdbReach.handler, isNotNull, reason: 'Home put the toast and the box in place');
    blocked = true;
    final problems = await Bed.overflows(() async {
      await search(t, tv ? 'kite season tv' : 'kite season phone');
      expect(AppSettings.dns.value, 'cloudflare', reason: 'Encrypted DNS was off: Cloudflare 1.1.1.1');
      expect(TmdbReach.switchedDns, isTrue);
      expect(find.textContaining('now looks names up with Cloudflare 1.1.1.1'), findsOneWidget, reason: 'the toast says so');
      expect(find.byType(TmdbKeyHelp), findsNothing, reason: 'not over the toast');
      await t.pump(const Duration(seconds: 5));
      await Bed.settle(t, rounds: 4);
      expect(find.byType(TmdbKeyHelp), findsOneWidget, reason: 'asked again after the switch, still nothing: the box');
      expect(find.text("Still can't reach TMDB"), findsOneWidget);
      if (tv) expect(find.text('Paste it on your phone'), findsOneWidget);
      await Bed.picture(t, 'tmdb_reach/key_box');

      await Bed.dpadMode(t);
      await Bed.settle(t, rounds: 2);
      final inBox = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TmdbKeyHelp>();
      expect(inBox, isNotNull, reason: 'focus went into the box: ${FocusManager.instance.primaryFocus}');
      for (var i = 0; i < 2 && find.byType(TmdbKeyHelp).evaluate().isNotEmpty; i++) {
        await Bed.back(t);
      }
      expect(find.byType(TmdbKeyHelp), findsNothing);
      expect(find.text("Couldn't reach TMDB"), findsOneWidget);

      await t.tap(find.text('Retry'));
      await Bed.settle(t, rounds: 6);
      expect(find.byType(TmdbKeyHelp), findsNothing, reason: 'once a run, never a loop');

      blocked = false;
      TmdbReach.retry.value++;
      await Bed.settle(t, rounds: 6);
      expect(find.text("Couldn't reach TMDB"), findsNothing);
    });
    expect(problems, isEmpty);
  }, variant: screens);

  testWidgets('offline: nothing is changed, and the page says offline', (t) async {
    await asDevice(t);
    TmdbReach.isOnline = () async => false;
    await Bed.pumpShell(t);
    blocked = true;
    await search(t, 'offline ${OnScreens.current.name}');
    await Bed.settle(t, rounds: 4);
    expect(AppSettings.dns.value, '', reason: 'Encrypted DNS left alone');
    expect(find.byType(TmdbKeyHelp), findsNothing);
    expect(find.text("You're offline"), findsOneWidget);
    await Bed.picture(t, 'tmdb_reach/offline');
  }, variant: screens);

  testWidgets('the key box: a wrong key stays with the reason; the right one is saved and used', (t) async {
    await asDevice(t);
    await Bed.pumpShell(t);
    final ctx = t.element(find.byType(Scaffold).first);
    final saved = showTmdbKeyHelp(ctx);
    await Bed.settle(t, rounds: 3);
    final field = find.descendant(of: find.byType(TmdbKeyHelp), matching: find.byType(TextField));
    await t.enterText(field, '0000000000000000000000000000dead');
    await Bed.settle(t, rounds: 2);
    await t.tap(find.text('Check and save'));
    await Bed.settle(t, rounds: 3);
    expect(find.textContaining("TMDB didn't accept that key"), findsOneWidget);
    await t.enterText(field, _key);
    await Bed.settle(t, rounds: 2);
    await t.tap(find.text('Check and save'));
    await Bed.settle(t, rounds: 3);
    expect(await saved, isTrue);
    expect(TmdbKey.own.value, isTrue);
    expect(find.byType(TmdbKeyHelp), findsNothing);
    await t.pump(const Duration(seconds: 4));
  }, variant: OnScreens([Screens.phone]));
}
