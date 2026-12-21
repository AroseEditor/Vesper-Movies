import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/dpad/focusable_wrapper.dart';
import 'package:vyse_tv/screens/novel/novel_reader_page.dart';
import 'package:vyse_tv/screens/novel/novel_sources_page.dart';

import 'bed/fake_fork.dart';
import 'bed/fork_pages.dart';
import 'bed/phase8_pages.dart' show openSettings;
import 'harness.dart';

Future<List<String>> _walk(WidgetTester t, List<Future<void> Function(WidgetTester)> steps) async {
  String here() => '${Bed.focused()} #${identityHashCode(_focus)}';
  final seen = <String>[here()];
  for (final s in steps) {
    await s(t);
    seen.add(here());
    expect(Bed.focusInView(), isTrue, reason: 'the ring stays on screen: ${seen.last}');
  }
  return seen;
}

FocusNode _node(WidgetTester t, {String? text, String? tooltip}) => text != null
    ? Bed.nodeOf(t, find.ancestor(of: find.text(text), matching: find.byType(FocusableWrapper)).first)
    : Bed.nodeOf(t, find.byTooltip(tooltip!).first);

FocusNode? get _focus => FocusManager.instance.primaryFocus;

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android, route: fakeRadio);
    await TvDetectionService.getInstance(forceTv: true);
    await installFakeNovels();
  });
  final tv = OnScreens([Screens.tv]);

  testWidgets('Radio: Down reaches the categories, Right goes along them, Down reaches the stations', (t) async {
    await Bed.pumpShell(t);
    await openRadio(t);
    await Bed.dpadMode(t);
    expect(find.text('Back'), findsOneWidget);
    final seen = await _walk(t, [Bed.down, Bed.down, Bed.right, Bed.right, Bed.left, Bed.down, Bed.right, Bed.down]);
    expect(seen.toSet().length, greaterThan(3), reason: 'the arrows move the ring: $seen');
    await Bed.picture(t, 'fork/radio_tv');
  }, variant: tv);

  testWidgets('Radio with a station playing: Up from the categories reaches its controls, they are a row', (t) async {
    showFakeStation();
    await Bed.pumpShell(t);
    await openRadio(t);
    await Bed.dpadMode(t);
    final deck = [
      for (final tip in const ['Play', 'Pause', 'Add to favorites', 'Sleep timer (15, 30, 60 minutes)', 'Stop'])
        if (find.byTooltip(tip).evaluate().isNotEmpty) _node(t, tooltip: tip),
    ];
    expect(deck.length, 4, reason: 'the station playing shows its controls');
    expect(find.byTooltip('Play on another device'), findsNothing);
    for (var i = 0; i < 4 && !deck.contains(_focus); i++) {
      await Bed.up(t);
    }
    expect(deck, contains(_focus), reason: 'Up reaches the station playing: ${Bed.focused()}');
    final first = _focus;
    await _walk(t, [Bed.right, Bed.right, Bed.right]);
    expect(deck, contains(_focus), reason: 'Right keeps to its controls: ${Bed.focused()}');
    expect(_focus, isNot(first), reason: 'Right goes along them');
    await Bed.picture(t, 'fork/radio_playing_tv');
    await stopRadio(t);
  }, variant: tv);

  testWidgets('Novels: the shelves are walked with arrows, and the page has one Back', (t) async {
    await Bed.pumpShell(t);
    await openNovels(t);
    await Bed.dpadMode(t);
    expect(find.text('Back'), findsOneWidget, reason: "one Back, the page header's");
    final seen = await _walk(t, [Bed.down, Bed.down, Bed.down, Bed.right, Bed.right, Bed.down, Bed.down, Bed.up]);
    expect(seen.toSet().length, greaterThan(4), reason: 'the arrows move the ring: $seen');
    await Bed.picture(t, 'fork/novels_tv');
  }, variant: tv);

  testWidgets('A novel source: one Back, its chips and grid walked, Filters opens a sheet a remote works', (t) async {
    await Bed.pumpShell(t);
    await openNovelSource(t);
    await Bed.dpadMode(t);
    expect(find.text('Back'), findsOneWidget, reason: 'one Back, never two');

    final filters = Bed.nodeOf(t, find.ancestor(of: find.text('Filters'), matching: find.byType(FocusableWrapper)).first);
    await Bed.focus(t, find.ancestor(of: find.text('Filters'), matching: find.byType(FocusableWrapper)).first);
    await Bed.left(t);
    expect(_focus, isNot(filters), reason: 'Left goes along the chips');
    await Bed.right(t);
    expect(_focus, filters, reason: 'Right comes back to Filters: ${Bed.focused()}');
    await Bed.ok(t);
    expect(find.text('Apply'), findsOneWidget, reason: 'OK on Filters opens them');
    await _walk(t, [Bed.down, Bed.right, Bed.down, Bed.down]);
    await Bed.picture(t, 'fork/novel_filters_tv');
    await Bed.back(t);
    expect(find.text('Apply'), findsNothing, reason: 'Back closes the filters');
    expect(_focus, filters, reason: 'focus back on Filters: ${Bed.focused()}');

    final seen = await _walk(t, [Bed.down, Bed.down, Bed.down, Bed.right, Bed.down, Bed.down]);
    expect(seen.toSet().length, greaterThan(3), reason: 'the arrows move the ring: $seen');
    await Bed.picture(t, 'fork/novel_source_tv');
  }, variant: tv);

  testWidgets('Novel sources: one Back, the list walked, a pin beside each source', (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, const NovelSourcesPage());
    await Bed.dpadMode(t);
    expect(find.text('Back'), findsOneWidget, reason: 'one Back, never two');
    final seen = await _walk(t, [Bed.down, Bed.down, Bed.down, Bed.down, Bed.right, Bed.down]);
    expect(seen.toSet().length, greaterThan(3), reason: 'the arrows move the ring: $seen');
    await Bed.picture(t, 'fork/novel_sources_tv');
  }, variant: tv);

  testWidgets('A novel: starts on Continue, chapters walked; the reader reads with arrows, OK brings its bars, Back undoes each step', (t) async {
    await Bed.pumpShell(t);
    await openNovelDetails(t);
    await Bed.dpadMode(t);
    await Bed.settle(t, rounds: 2);
    expect(_focus, _node(t, text: 'Continue chapter 7'), reason: 'the page starts on Continue: ${Bed.focused()}');
    final seen = await _walk(t, [Bed.down, Bed.down, Bed.down, Bed.right, Bed.down, Bed.down]);
    expect(seen.toSet().length, greaterThan(4), reason: 'the arrows move the ring: $seen');
    await Bed.picture(t, 'fork/novel_details_tv');

    await Bed.ok(t);
    await Bed.realIo(t, until: () => find.textContaining('Paragraph 1.').evaluate().isNotEmpty);
    await Bed.settle(t);
    expect(find.byType(NovelReaderPage), findsOneWidget);
    final page = t.state<ScrollableState>(find.descendant(of: find.byType(NovelReaderPage), matching: find.byType(Scrollable)).first).position;
    final was = page.pixels;
    await Bed.down(t);
    await Bed.settle(t, rounds: 2);
    expect(page.pixels, greaterThan(was), reason: 'Down reads on');
    await Bed.picture(t, 'fork/novel_reader_tv');

    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await Bed.settle(t, rounds: 3);
    expect(_focus, _node(t, tooltip: 'Chapters'), reason: 'OK puts focus on the bar: ${Bed.focused()}');
    await Bed.picture(t, 'fork/novel_reader_bar_tv');

    await Bed.ok(t);
    expect(Bed.focusInView(), isTrue, reason: 'the chapter being read is in view: ${Bed.focused()}');
    await _walk(t, [Bed.down, Bed.down, Bed.up]);
    await Bed.picture(t, 'fork/novel_reader_chapters_tv');
    await Bed.back(t);
    expect(_focus, _node(t, tooltip: 'Chapters'), reason: 'Back closes the list, focus back on Chapters');

    await Bed.right(t);
    expect(_focus, _node(t, tooltip: 'Reader settings'));
    await Bed.ok(t);
    await _walk(t, [Bed.down, Bed.down, Bed.down, Bed.down, Bed.right, Bed.down]);
    await Bed.picture(t, 'fork/novel_reader_settings_tv');
    await Bed.back(t);

    await Bed.back(t);
    expect(find.byTooltip('Chapters'), findsNothing, reason: 'Back hides the bars');
    expect(find.byType(NovelReaderPage), findsOneWidget);
    await Bed.back(t);
    expect(find.byType(NovelReaderPage), findsNothing, reason: 'Back again leaves the reader');
  }, variant: tv);

  for (final tab in const ['LAN Sync', 'Backup & Restore', 'AI Translation']) {
    testWidgets('Settings > $tab: Right goes into it, Down walks it', (t) async {
      await openSettings(t, tab);
      await Bed.dpadMode(t);
      await Bed.right(t);
      expect(Bed.focused(), isNot(contains('_SideItem')), reason: 'Right goes into what the tab shows');
      final seen = await _walk(t, [Bed.down, Bed.down, Bed.down, Bed.down, Bed.down, Bed.down, Bed.up]);
      expect(seen.toSet().length, greaterThan(3), reason: 'Down moves the ring: $seen');
      await Bed.picture(t, 'fork/settings_${tab.split(' ').first.toLowerCase()}_tv');
    }, variant: tv);
  }
}
