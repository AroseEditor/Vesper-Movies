
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/section_chrome.dart' show GenreChip;

import 'bed/phase6_pages.dart' show pressOn;
import 'harness.dart';

Finder _chipOf(String genre) => find.byWidgetPredicate((w) => w is GenreChip && w.label == genre);

GenreMode _mode(WidgetTester t, String genre) => t.widget<GenreChip>(_chipOf(genre)).mode;

void main() {
  group('on a computer', () {
    setUpAll(() => Bed.boot(as: TargetPlatform.windows));
    final desktop = OnScreens([Screens.desktop]);

    for (final style in const ['glow', 'solid']) {
      testWidgets("Discover's filters, the $style style: each state on its chip and its pill", (t) async {
        AppSettings.themeStyle.set(style);
        addTearDown(() => AppSettings.themeStyle.set('glow'));
        await Bed.pumpShell(t);
        await Bed.push(t, const DiscoverPage(initial: DiscoverQuery(genres: {'Comedy', 'Crime'}, genresAnd: {'Drama'}, genresNot: {'Horror'})));
        expect(find.text('Must have Drama'), findsOneWidget);
        expect(find.text('Not Horror'), findsOneWidget);
        await pressOn(t, find.widgetWithText(Pressable, 'Filters'));
        expect([for (final g in ['Comedy', 'Drama', 'Horror', 'Action']) _mode(t, g)], [GenreMode.or, GenreMode.and, GenreMode.not, GenreMode.off]);
        await Bed.picture(t, 'genre_filter/discover_$style');
      }, variant: desktop);

      testWidgets("Search's Mix genres, the $style style", (t) async {
        AppSettings.themeStyle.set(style);
        addTearDown(() => AppSettings.themeStyle.set('glow'));
        await Bed.pumpShell(t);
        await Bed.openSection(t, 'search');
        await Bed.settle(t, rounds: 5);
        await Bed.dpadMode(t);
        for (final (genre, oks) in const [('Comedy', 1), ('Drama', 2), ('Horror', 3)]) {
          await Bed.focus(t, _chipOf(genre));
          for (var i = 0; i < oks; i++) {
            await Bed.ok(t);
          }
        }
        await t.pump(const Duration(milliseconds: 500));
        await Bed.settle(t, rounds: 6);
        expect(find.text('Comedy, with Drama, without Horror'), findsOneWidget);
        await Bed.focus(t, _chipOf('Drama'));
        await Bed.picture(t, 'genre_filter/search_mix_$style');
      }, variant: desktop);
    }
  });
}
