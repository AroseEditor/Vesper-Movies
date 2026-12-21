import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/music/music_player.dart';
import 'package:vyse_tv/screens/music/music_detail_pages.dart';
import 'package:vyse_tv/screens/music/music_player_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/music_widgets.dart';

import 'bed/phase7_pages.dart' show quiet;
import 'harness.dart';

final _screenOff = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ScreenOff');
final _offButton = find.byWidgetPredicate((w) => w is PillButton && w.label == 'Screen off', skipOffstage: false);

final _pageShown = find.text('NOW PLAYING');

List<String> _stops() => [
      for (final c in Bed.audioCalls)
        if (c.startsWith('mpv_audio_player ') && (c.contains('[stop]') || c.contains('pause') || c.contains('loadfile'))) c,
    ];

Future<void> _playlist(WidgetTester t) async {
  await Bed.pumpShell(t);
  await Bed.openSection(t, 'music');
  final songs = Bed.tracks.skip(40).take(8).toList();
  await Bed.push(
    t,
    MusicCollectionPage(
      kind: 'Playlist',
      title: 'Night drive',
      load: () async => MusicCollection(title: 'Night drive', subtitle: 'Made for the test', cover: null, tracks: songs),
    ),
  );
  await Bed.settle(t, rounds: 4);
  expect(find.byType(TrackRow), findsWidgets);
}

Future<void> _key(WidgetTester t, LogicalKeyboardKey key, PhysicalKeyboardKey physical) async {
  await t.sendKeyDownEvent(key, physicalKey: physical, platform: 'android');
  await t.pump(const Duration(milliseconds: 400));
  for (var i = 0; i < 3; i++) {
    await t.sendKeyRepeatEvent(key, physicalKey: physical, platform: 'android');
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.sendKeyUpEvent(key, physicalKey: physical, platform: 'android');
  await Bed.settle(t, rounds: 3);
}

Future<void> _turnOff(WidgetTester t) async {
  await Bed.focus(t, _offButton);
  await Bed.ok(t);
  expect(_screenOff, findsOneWidget, reason: 'OK on Screen off blacks the screen out');
  expect(_pageShown, findsNothing, reason: 'nothing of the page is drawn while the screen is off');
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
    MusicPlayer.debugLookup = (s) async => (url: 'https://audio.example/${s.id}.m4a', userAgent: null);
  });
  tearDownAll(() => MusicPlayer.debugLookup = null);
  final tv = OnScreens([Screens.tv]);

  testWidgets('on a TV, OK on a song in a list plays it and brings the full player up, on Play; Back returns to the song', (t) async {
    expect(PlatformDetector.isTV(), isTrue);
    await _playlist(t);
    final row = find.byType(TrackRow).at(2);
    final rowNode = Bed.nodeOf(t, row);
    await Bed.focus(t, row);
    await Bed.ok(t);
    expect(MusicPlayer.instance.current?.id, Bed.tracks[42].id, reason: 'the song pressed is the one on');
    expect(find.byType(MusicPlayerPage), findsOneWidget, reason: 'the full player comes up for it (it stayed on the list)');
    expect(find.byType(MusicPlayerPage), findsOneWidget, reason: 'only one');
    final play = find.descendant(of: find.byType(MusicPlayerPage), matching: find.byType(PlayBubble));
    expect(Bed.nodeOf(t, play).hasPrimaryFocus, isTrue, reason: 'focus starts on Play, while the song is still being found too (${Bed.focused()})');
    await Bed.back(t);
    expect(find.byType(MusicPlayerPage), findsNothing);
    expect(MusicPlayer.instance.current?.id, Bed.tracks[42].id, reason: 'the song plays on under the list');
    expect(rowNode.hasPrimaryFocus, isTrue, reason: 'Back returns to the song it was opened from (${Bed.focused()})');

    await Bed.ok(t);
    expect(find.byType(MusicPlayerPage), findsOneWidget, reason: 'OK on the song playing brings its player up');
    expect(MusicPlayer.instance.current?.id, Bed.tracks[42].id);
    await Bed.back(t);

    await Bed.focus(t, find.byWidgetPredicate((w) => w is PillButton && w.label == 'Play'));
    await Bed.ok(t);
    expect(MusicPlayer.instance.current?.id, Bed.tracks[40].id);
    expect(find.byType(MusicPlayerPage), findsOneWidget, reason: 'Play on a playlist brings the player up too');
    await Bed.back(t);
    expect(find.byType(MusicPlayerPage), findsNothing);
    await t.pumpWidget(const SizedBox());
    await quiet(t);
  }, variant: tv);

  testWidgets('on a TV the music player has Screen off: the screen goes black, the song plays on, and any key brings it back doing nothing else', (t) async {
    await _playlist(t);
    await Bed.focus(t, find.byType(TrackRow).at(1));
    await Bed.ok(t);
    expect(find.byType(MusicPlayerPage), findsOneWidget);
    expect(_offButton, findsOneWidget, reason: 'Screen off is on the player, in words');

    bool on() => Bed.nodeOf(t, _offButton).hasPrimaryFocus;
    final path = <String>[Bed.focused()];
    for (var i = 0; i < 6 && !on(); i++) {
      await Bed.up(t);
      path.add(Bed.focused());
    }
    for (final step in [Bed.right, Bed.left]) {
      for (var i = 0; i < 4 && !on(); i++) {
        await step(t);
        path.add(Bed.focused());
      }
    }
    expect(on(), isTrue, reason: 'the remote gets to Screen off: ${path.join(' > ')}');

    final song = MusicPlayer.instance.current!.id;
    expect(Bed.audioCalls.where((c) => c.startsWith('mpv_audio_player ') && c.contains('loadfile') && c.contains('$song.m4a')), isNotEmpty,
        reason: 'the song went to the engine (what is watched below)');
    Bed.audioCalls.clear();
    await Bed.ok(t);
    expect(_screenOff, findsOneWidget, reason: 'OK on Screen off blacks the screen out');
    expect(_pageShown, findsNothing);
    final black = t.widget<ColoredBox>(find.descendant(of: _screenOff, matching: find.byType(ColoredBox)).first);
    expect(black.color, Colors.black);
    expect(Bed.focused(), 'nothing', reason: 'no ring anywhere while the screen is off');

    await t.pump(const Duration(minutes: 1));
    await Bed.settle(t, rounds: 2);
    expect(_screenOff, findsOneWidget);
    expect(MusicPlayer.instance.current?.id, song);
    expect(_stops(), isEmpty, reason: 'the music plays on (${Bed.audioCalls})');

    await _key(t, LogicalKeyboardKey.audioVolumeUp, PhysicalKeyboardKey.audioVolumeUp);
    expect(_screenOff, findsOneWidget, reason: 'volume leaves the screen off');

    await _key(t, LogicalKeyboardKey.arrowDown, PhysicalKeyboardKey.arrowDown);
    expect(_screenOff, findsNothing, reason: 'an arrow brings the screen back');
    expect(_pageShown, findsOneWidget);
    expect(Bed.nodeOf(t, _offButton).hasPrimaryFocus, isTrue, reason: 'back on Screen off, not moved by the arrow (${Bed.focused()})');

    await _turnOff(t);
    await _key(t, LogicalKeyboardKey.goBack, PhysicalKeyboardKey.escape);
    expect(_screenOff, findsNothing, reason: 'Back brings the screen back');
    expect(find.byType(MusicPlayerPage), findsOneWidget, reason: 'and does not also leave the player');
    await _turnOff(t);
    await Bed.back(t);
    expect(_screenOff, findsNothing);
    expect(find.byType(MusicPlayerPage), findsOneWidget);

    await _turnOff(t);
    await _key(t, LogicalKeyboardKey.select, PhysicalKeyboardKey.select);
    expect(_screenOff, findsNothing, reason: 'OK brings the screen back');
    expect(find.byType(MusicPlayerPage), findsOneWidget);
    await Bed.settle(t, rounds: 2);
    expect(_screenOff, findsNothing, reason: 'and does not turn it off again');

    await _turnOff(t);
    await _key(t, LogicalKeyboardKey.mediaPlayPause, PhysicalKeyboardKey.mediaPlayPause);
    expect(_screenOff, findsNothing);

    await _turnOff(t);
    await t.tapAt(const Offset(480, 270));
    await Bed.settle(t, rounds: 2);
    expect(_screenOff, findsNothing, reason: 'a touch brings it back');

    expect(MusicPlayer.instance.current?.id, song, reason: 'the same song all along');
    expect(_stops(), isEmpty, reason: 'never paused, stopped or started again (${Bed.audioCalls})');

    await Bed.back(t);
    expect(find.byType(MusicPlayerPage), findsNothing);
    expect(MusicPlayer.instance.current?.id, song);
    await t.pumpWidget(const SizedBox());
    await quiet(t);
  }, variant: tv);
}
