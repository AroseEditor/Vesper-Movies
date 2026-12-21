import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/player/sources_page.dart';
import 'package:vyse_tv/widgets/media_rows.dart' show PosterCard, RankTag;

import 'harness.dart';

Media _film(int id) => Media.fromJson(fakeTitle(id % 1000, tv: false), tv: false);

Future<void> _seek(WidgetTester t, String what, Future<void> Function(WidgetTester t) key, {int times = 6}) async {
  for (var i = 0; i < times && !Bed.focused().contains(what); i++) {
    await key(t);
  }
  expect(Bed.focused(), contains(what));
}

Media? _focusedFilm() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterCard>()?.media;

bool _focusedShows(IconData icon) {
  final c = FocusManager.instance.primaryFocus?.context;
  if (c == null) return false;
  var found = false;
  void visit(Element e) {
    if (found) return;
    final w = e.widget;
    if (w is Icon && w.icon == icon) {
      found = true;
    } else {
      e.visitChildren(visit);
    }
  }

  (c as Element).visitChildren(visit);
  return found;
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);

  testWidgets('a film in a series: Down to the tabs, Right to Franchise, Down into its films in release order, this one marked Viewing; OK opens another and Back comes back to it', (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: _film(1302)));
    await Bed.dpadMode(t);
    await Bed.settle(t);
    expect(find.text('Franchise'), findsOneWidget, reason: 'the series was worked out and has a tab of its own');
    expect(find.text('More like this'), findsOneWidget, reason: 'More like this stays as it was, beside it');
    if (!Bed.focused().contains("'Play'")) await Bed.down(t);
    expect(Bed.focused(), contains("'Play'"));

    await _seek(t, '_SectionTab', Bed.down, times: 4);
    await _seek(t, "'Franchise'", Bed.right);
    await Bed.ok(t);
    await Bed.down(t);
    expect(Bed.focused(), contains('in release order'), reason: 'the row of films is under its tab');
    expect(Bed.focusInView(), isTrue);

    final cards = t.widgetList<PosterCard>(find.byType(PosterCard)).toList();
    expect([for (final c in cards) c.media.id], [1300, 1301, 1302, 1303], reason: 'release order, not the order TMDB lists them in');
    expect([for (final r in t.widgetList<RankTag>(find.byType(RankTag))) r.rank], [1, 2, 3, 4]);
    final viewing = t.widget<PosterCard>(find.ancestor(of: find.text('Viewing'), matching: find.byType(PosterCard)));
    expect(viewing.media.id, 1302, reason: 'the film whose page this is');
    expect(_focusedFilm(), isNotNull, reason: 'focus is on a film of the series');
    for (var i = 0; i < 4 && _focusedFilm()?.id != 1300; i++) {
      await Bed.left(t);
    }
    expect(_focusedFilm()?.id, 1300, reason: 'Left along the row reaches the first film, #1');
    expect(Bed.focusInView(), isTrue);

    await Bed.right(t);
    final card = Bed.focused();
    expect(_focusedFilm()?.title, 'The Lamplighter');
    await Bed.ok(t);
    expect(find.byType(DetailsPage, skipOffstage: false), findsNWidgets(2), reason: 'a film of the series opens its own page');
    expect(Bed.focused(), contains("'Play'"));
    await Bed.back(t);
    expect(Bed.focused(), card, reason: 'R6: back on the film you opened');
  }, variant: tv);

  testWidgets('Complete franchise off in Settings: no Franchise tab', (t) async {
    AppSettings.franchise.value = false;
    addTearDown(() => AppSettings.franchise.value = true);
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: _film(1303)));
    await Bed.settle(t);
    expect(find.text('Franchise'), findsNothing);
    expect(find.text('More like this'), findsOneWidget);
  }, variant: tv);

  testWidgets('a show: Right from Play reaches Random episode; OK plays an episode that is out (with Streaming mode off, its sources); Back comes back to it', (t) async {
    final streaming = AppSettings.streamingMode.value;
    AppSettings.streamingMode.value = false;
    addTearDown(() => AppSettings.streamingMode.value = streaming);
    final show = Bed.freshTitle(series: true);
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: show));
    await Bed.dpadMode(t);
    if (!Bed.focused().contains("'Play'")) await Bed.down(t);
    expect(Bed.focused(), contains("'Play'"));
    for (var i = 0; i < 6 && !_focusedShows(Icons.shuffle_rounded); i++) {
      await Bed.right(t);
    }
    expect(_focusedShows(Icons.shuffle_rounded), isTrue, reason: 'Random episode is in the row of buttons, Right from Play');
    expect(Bed.focusInView(), isTrue);
    final button = Bed.focused();

    await Bed.ok(t);
    await Bed.settle(t);
    expect(find.byType(SourcesPage), findsOneWidget, reason: 'the episode picked goes where Play would take it');
    final ep = t.widget<SourcesPage>(find.byType(SourcesPage)).episode;
    expect(ep, isNotNull);
    expect(ep!.season, inInclusiveRange(1, 3), reason: 'a real season, never the specials');
    expect(ep.number, inInclusiveRange(1, 8));
    await Bed.back(t);
    expect(find.byType(SourcesPage), findsNothing);
    expect(Bed.focused(), button, reason: 'back on Random episode');
    expect(_focusedShows(Icons.shuffle_rounded), isTrue);
  }, variant: tv);

  testWidgets('a film has no Random episode', (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: _film(1300)));
    await Bed.settle(t, rounds: 2);
    expect(find.byIcon(Icons.shuffle_rounded), findsNothing);
  }, variant: tv);
}
