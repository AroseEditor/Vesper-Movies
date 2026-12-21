import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/data/sources/film_sources/source_settings.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart';
import 'package:vyse_tv/screens/player/player_page.dart';

import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
  });
  final phone = OnScreens([Screens.phone]);
  late FakeRoute route;
  setUp(() {
    PlayerPage.debugTouch = true;
    debugFilmSources = [
      FilmSource(id: 'first', name: 'First', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/film.mkv', type: 'mkv')]),
    ];
    route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host == 'files.test' ? const FakeReply(206, [0, 0, 0, 0], type: 'video/x-matroska') : route(method, uri);
  });
  tearDown(() {
    PlayerPage.debugTouch = null;
    debugFilmSources = null;
    Bed.http.route = route;
  });

  var mark = 0;

  Future<void> playing(WidgetTester t) async {
    Bed.videoCalls.clear();
    await Bed.openPlayer(t);
    await Bed.videoProperty(t, 'duration', 6000.0);
    await Bed.videoProperty(t, 'pause', false);
    await Bed.videoProperty(t, 'paused-for-cache', false);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 260)));
    await Bed.videoProperty(t, 'time-pos', 100.0);
    await t.pump(const Duration(seconds: 5));
    mark = Bed.videoCalls.length;
  }

  List<double> seeks() => [
    for (final c in Bed.videoCalls.skip(mark))
      if (c.startsWith('command') && c.contains('[seek, ')) double.parse(RegExp(r'\[seek, ([\d.]+)').firstMatch(c)![1]!),
  ];

  List<String> speeds() => [for (final c in Bed.videoCalls.skip(mark)) if (c.contains('name: speed,')) RegExp(r'value: ([\d.]+)').firstMatch(c)![1]!];

  Future<void> tap(WidgetTester t, double x) async {
    final size = t.view.physicalSize / t.view.devicePixelRatio;
    await t.tapAt(Offset(size.width * x, size.height * .45));
    await t.pump(const Duration(milliseconds: 80));
  }

  Future<void> leave(WidgetTester t) async {
    await Bed.closePlayer(t);
    t.takeException();
    await t.pump(const Duration(seconds: 31));
  }

  testWidgets('a double tap on the right skips forward, each tap after it skips again, and the controls stay hidden', (t) async {
    await playing(t);
    await tap(t, .8);
    expect(seeks(), isEmpty, reason: 'one tap only shows the controls');
    await tap(t, .8);
    expect(seeks(), [110.0]);
    expect(find.text('+10s'), findsOneWidget);
    await tap(t, .75);
    expect(seeks(), [110.0], reason: 'a tap while the seek before is still on its way only moves the target');
    expect(find.text('+20s'), findsOneWidget);
    expect(find.byTooltip('Lock').hitTestable(), findsNothing, reason: 'the controls stay as they were: hidden');
    await Bed.videoEvent(t, 'playback-restart');
    await t.pump(const Duration(seconds: 1));
    expect(seeks(), [110.0, 120.0], reason: 'once the taps pause, mpv gets where they ended');
    expect(find.text('+20s'), findsNothing, reason: 'the note goes once the taps stop');
    await leave(t);
  }, variant: phone);

  testWidgets('ten quick taps: the first skips at once, the bar is at +100 s at once, and mpv gets one more seek, to where the taps ended', (t) async {
    await playing(t);
    await tap(t, .8);
    for (var i = 0; i < 10; i++) {
      await tap(t, .8);
    }
    expect(seeks(), [110.0], reason: 'one seek in flight: the nine taps after the first only move the target');
    expect(find.text('+100s'), findsOneWidget);
    expect(t.widget<PlayerRail>(find.byType(PlayerRail)).position.value, const Duration(seconds: 200), reason: 'the bar shows where the taps are, at once');
    await t.pump(const Duration(seconds: 1));
    expect(seeks(), [110.0], reason: 'the first has not shown a frame yet: the next waits for it (or 3 s)');
    await Bed.videoEvent(t, 'playback-restart');
    await t.pump(const Duration(milliseconds: 50));
    expect(seeks(), [110.0, 200.0], reason: 'one seek, to the summed target');
    await Bed.videoEvent(t, 'playback-restart');
    await t.pump(const Duration(seconds: 4));
    expect(seeks(), [110.0, 200.0], reason: 'and nothing after it');
    await leave(t);
  }, variant: phone);

  testWidgets('a seek whose picture does not come back: sought again just before the spot after 5 s, then opened again there', (t) async {
    await playing(t);
    await tap(t, .8);
    await tap(t, .8);
    expect(seeks(), [110.0]);
    await Bed.videoProperty(t, 'demuxer-cache-state', '{"cache-end": 140.0, "seekable-ranges": [{"start": 100.0, "end": 140.0}]}');
    final opens = Bed.videoCalls.where((c) => c.contains('loadfile')).length;
    await t.pump(const Duration(seconds: 3));
    expect(seeks(), [110.0], reason: 'not yet: a picture may take a moment after a seek');
    await t.pump(const Duration(seconds: 3));
    expect(seeks(), [110.0, 109.75], reason: 'sought again, a little before the spot (a fresh flush of the decoder)');
    await t.pump(const Duration(seconds: 6));
    expect(Bed.videoCalls.where((c) => c.contains('loadfile')).length, greaterThan(opens), reason: 'still nothing: opened again there (a new decoder)');
    final calls = Bed.videoCalls.length;
    await Bed.videoEvent(t, 'playback-restart');
    await t.pump(const Duration(seconds: 12));
    expect(seeks().where((s) => s < 110), [109.75], reason: 'the picture is back: nothing more is done');
    expect(Bed.videoCalls.skip(calls).where((c) => c.contains('loadfile')), isEmpty);
    await leave(t);
  }, variant: phone);

  testWidgets('while mpv loads after a seek (paused for its cache, or the video not there yet) the picture is not taken for stuck', (t) async {
    await playing(t);
    await tap(t, .8);
    await tap(t, .8);
    final opens = Bed.videoCalls.where((c) => c.contains('loadfile')).length;
    await Bed.videoProperty(t, 'paused-for-cache', true);
    await t.pump(const Duration(seconds: 12));
    await Bed.videoProperty(t, 'paused-for-cache', false);
    await t.pump(const Duration(seconds: 12));
    expect(seeks(), [110.0]);
    expect(Bed.videoCalls.where((c) => c.contains('loadfile')).length, opens);
    await leave(t);
  }, variant: phone);

  testWidgets('a double tap on the left skips back', (t) async {
    await playing(t);
    await tap(t, .2);
    await tap(t, .2);
    expect(seeks(), [90.0]);
    expect(find.text('−10s'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await leave(t);
  }, variant: phone);

  testWidgets('a tap on each side is two taps, not a skip', (t) async {
    await playing(t);
    await tap(t, .2);
    await tap(t, .8);
    expect(seeks(), isEmpty);
    await t.pump(const Duration(seconds: 1));
    await leave(t);
  }, variant: phone);

  testWidgets('held down: 2x, and the speed it had once let go', (t) async {
    await playing(t);
    final size = t.view.physicalSize / t.view.devicePixelRatio;
    final finger = await t.startGesture(Offset(size.width * .5, size.height * .3));
    await t.pump(const Duration(milliseconds: 700));
    expect(speeds().last, '2.0', reason: '${Bed.videoCalls}');
    expect(find.text('2x'), findsOneWidget);
    await finger.up();
    await t.pump();
    expect(speeds().last, '1.0');
    expect(find.text('2x'), findsNothing);
    await leave(t);
  }, variant: phone);

  testWidgets('held down while paused: nothing', (t) async {
    await playing(t);
    await Bed.videoProperty(t, 'pause', true);
    final size = t.view.physicalSize / t.view.devicePixelRatio;
    final finger = await t.startGesture(Offset(size.width * .5, size.height * .3));
    await t.pump(const Duration(milliseconds: 700));
    await finger.up();
    await t.pump();
    expect(speeds(), isEmpty);
    expect(find.text('2x'), findsNothing);
    await leave(t);
  }, variant: phone);
}
