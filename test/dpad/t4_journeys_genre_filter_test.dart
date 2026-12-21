
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/section_chrome.dart' show GenreChip;

import 'bed/phase6_pages.dart' show pressOn;
import 'harness.dart';

GenreChip? get _chip => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<GenreChip>();

Finder _chipOf(String genre) => find.byWidgetPredicate((w) => w is GenreChip && w.label == genre);

GenreMode _mode(WidgetTester t, String genre) => t.widget<GenreChip>(_chipOf(genre)).mode;

({String? all, String? none}) _asked() {
  final uri = [for (final s in Bed.http.seen) if (s.contains('/discover/movie')) Uri.parse(s.substring(s.indexOf(' ') + 1))].last;
  return (all: uri.queryParameters['with_genres'], none: uri.queryParameters['without_genres']);
}

void main() {
  group('on a TV', () {
    setUpAll(() async {
      await Bed.boot(as: TargetPlatform.android);
      await TvDetectionService.getInstance(forceTv: true);
    });
    final tv = OnScreens([Screens.tv]);

    testWidgets("Discover's filters: Down reaches the genres, and OK on one goes any of, must have, not, off, focus staying on it", (t) async {
      await Bed.pumpShell(t);
      await Bed.push(t, const DiscoverPage());
      await pressOn(t, find.widgetWithText(Pressable, 'Filters'));
      for (var i = 0; i < 12 && _chip == null; i++) {
        await Bed.down(t);
      }
      expect(_chip, isNotNull, reason: 'Down from the type reaches the genres');
      for (var i = 0; i < 8 && _chip?.label != 'Action'; i++) {
        await Bed.left(t);
      }
      expect(_chip?.label, 'Action', reason: 'Left goes back along them to the first');
      expect(_mode(t, 'Action'), GenreMode.off);

      await Bed.ok(t);
      expect(_mode(t, 'Action'), GenreMode.or, reason: 'OK: any of');
      expect(_chip?.label, 'Action', reason: 'focus stays on the chip');
      expect(_asked(), (all: '28', none: null));
      await Bed.picture(t, 'genre_filter/discover_any_tv');

      await Bed.right(t);
      expect(_chip?.label, 'Adventure');
      await Bed.ok(t);
      expect(_asked(), (all: '28|12', none: null), reason: 'two any-ofs: either');

      await Bed.left(t);
      await Bed.ok(t);
      expect(_mode(t, 'Action'), GenreMode.and, reason: 'OK again: must have');
      expect(_chip?.label, 'Action');
      expect(_asked(), (all: '28,12', none: null), reason: 'one any-of beside a must-have: both');

      await Bed.ok(t);
      expect(_mode(t, 'Action'), GenreMode.not, reason: 'OK again: not');
      expect(_asked(), (all: '12', none: '28'));
      await Bed.picture(t, 'genre_filter/discover_not_tv');

      await Bed.ok(t);
      expect(_mode(t, 'Action'), GenreMode.off, reason: 'and OK once more: off');
      expect(_chip?.label, 'Action');
      expect(_asked(), (all: '12', none: null));
      await Bed.back(t);
      expect(find.byType(DiscoverPage), findsOneWidget);
    }, variant: tv);

    testWidgets("Search's Mix genres: OK on genres, and their titles come up in a row that Down reaches", (t) async {
      await Bed.pumpShell(t);
      await Bed.openSection(t, 'search');
      await Bed.settle(t, rounds: 5);
      await Bed.dpadMode(t);
      await Bed.focus(t, _chipOf('Comedy'));
      expect(_chip?.label, 'Comedy');
      await Bed.ok(t);
      expect(_mode(t, 'Comedy'), GenreMode.or);
      await Bed.right(t);
      expect(_chip?.label, 'Crime');
      await Bed.ok(t);
      await Bed.ok(t);
      expect(_mode(t, 'Crime'), GenreMode.and);
      expect(_chip?.label, 'Crime', reason: 'focus stays on the chip through its changes');
      await t.pump(const Duration(milliseconds: 500));
      await Bed.settle(t, rounds: 6);
      expect(_asked(), (all: '80,35', none: null));
      expect(find.text('Comedy, with Crime'), findsOneWidget, reason: "the row's heading says the mix");
      await Bed.picture(t, 'genre_filter/search_mix_tv');
      for (var i = 0; i < 6 && !Bed.focused().contains('PosterCard'); i++) {
        await Bed.down(t);
      }
      expect(Bed.focused(), contains('PosterCard'), reason: "Down from the chips reaches the row's titles");
    }, variant: tv);
  });
}
