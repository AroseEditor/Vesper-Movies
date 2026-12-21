import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/spelling.dart';
import 'package:vyse_tv/screens/anime/anime_page.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/screens/library/my_list_page.dart';
import 'package:vyse_tv/screens/search/search_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/media_rows.dart';

import 'harness.dart';

const _typos = {'intersteller': 'interstellar', 'oppenhimer': 'oppenheimer'};
String get _typo => OnScreens.current == Screens.desktop ? 'intersteller' : 'oppenhimer';

void main() {
  late FakeRoute route;
  setUpAll(() async {
    SearchPage.spellingPause = Duration.zero;
    await Bed.boot(as: TargetPlatform.windows);
    await Bed.withContent();
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host == 'suggestqueries.google.com') {
        final q = uri.queryParameters['q'] ?? '';
        final fixed = _typos[q];
        return FakeReply.json([q, if (fixed != null) [fixed, '$fixed cast'] else <String>[]]);
      }
      if (uri.host == 'en.wikipedia.org') return FakeReply.json({'query': {'searchinfo': <String, Object>{}, 'search': <Object>[]}});
      if (uri.host == 'api.themoviedb.org' && uri.path.startsWith('/3/search/') && _typos.containsKey(uri.queryParameters['query'])) {
        return FakeReply.json({'results': <Object>[], 'page': 1, 'total_pages': 1, 'total_results': 0});
      }
      return route(method, uri);
    };
  });
  tearDownAll(() => Bed.http.route = route);
  tearDown(() {
    AppSettings.homeNames.value = false;
    Spelling.debugReset();
  });
  final screens = OnScreens(Screens.windows);

  testWidgets('a misspelling: the better spelling\'s results, pictured', (t) async {
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await Bed.openSection(t, 'search');
      final box = find.descendant(of: find.byType(SearchPage), matching: find.byType(EditableText)).first;
      t.widget<EditableText>(box).focusNode.requestFocus();
      await Bed.settle(t, rounds: 2);
      t.testTextInput.enterText(_typo);
      await Bed.settle(t, rounds: 10);
      expect(find.byWidgetPredicate((w) => w is Text && (w.textSpan?.toPlainText() ?? '') == 'Showing results for ${_typos[_typo]}'), findsOneWidget);
      await Bed.picture(t, 'spelling/showing_results_for');
    });
    expect(problems, isEmpty);
  }, variant: screens);

  testWidgets('out of the box a computer\'s grids have no names under them', (t) async {
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'movies');
    await Bed.settle(t, rounds: 4);
    expect(find.descendant(of: find.byType(DiscoverPage), matching: find.byType(CardName)), findsNothing);
  }, variant: screens);

  for (final (section, name, page) in const [('movies', 'movies', DiscoverPage), ('anime', 'anime', AnimePage), ('list', 'my_list', MyListPage)]) {
    testWidgets('names under posters on: $name, pictured, every card one height, the ring round the poster', (t) async {
      AppSettings.homeNames.value = true;
      await Bed.pumpShell(t);
      final problems = await Bed.overflows(() async {
        await Bed.openSection(t, section);
        await Bed.settle(t, rounds: 6);
        final names = find.descendant(of: find.byType(page), matching: find.byType(CardName));
        expect(names, findsWidgets);
        final cards = [for (final e in names.evaluate()) e.findAncestorStateOfType<State<Pressable>>()!];
        for (final card in cards) {
          expect(card.context.size!.height, cards.first.context.size!.height);
          expect(card.widget.focusInset.bottom, CardName.height);
        }
        await Bed.picture(t, 'names/$name');
        await Bed.dpadMode(t);
        await Bed.focus(t, find.byWidget(cards.first.widget));
        await Bed.picture(t, 'names/${name}_focus');
      });
      expect(problems, isEmpty);
    }, variant: screens);
  }
}
