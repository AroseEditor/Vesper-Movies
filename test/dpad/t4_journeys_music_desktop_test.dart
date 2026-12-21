import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/music/music_player.dart';
import 'package:vyse_tv/screens/music/music_detail_pages.dart';
import 'package:vyse_tv/screens/music/music_player_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/music_widgets.dart';

import 'bed/phase7_pages.dart' show quiet;
import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows);
    MusicPlayer.debugLookup = (s) async => (url: 'https://audio.example/${s.id}.m4a', userAgent: null);
  });
  tearDownAll(() => MusicPlayer.debugLookup = null);

  testWidgets('on a computer, a song started from a list plays there and the list stays; the full player has no Screen off', (t) async {
    expect(PlatformDetector.isTV(), isFalse);
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'music');
    final songs = Bed.tracks.skip(60).take(6).toList();
    await Bed.push(
      t,
      MusicCollectionPage(
        kind: 'Playlist',
        title: 'Desk mix',
        load: () async => MusicCollection(title: 'Desk mix', subtitle: '', cover: null, tracks: songs),
      ),
    );
    await Bed.settle(t, rounds: 4);
    await t.tap(find.byType(TrackRow).at(1));
    await Bed.settle(t, rounds: 4);
    expect(MusicPlayer.instance.current?.id, songs[1].id);
    expect(find.byType(MusicPlayerPage), findsNothing, reason: 'the list stays (the bar along the bottom shows the song)');
    await Bed.dpadMode(t);
    await Bed.focus(t, find.byWidgetPredicate((w) => w is PillButton && w.label == 'Shuffle'));
    await Bed.ok(t);
    expect(find.byType(MusicPlayerPage), findsNothing, reason: 'Shuffle too');
    openMusicPlayer(t.element(find.byType(TrackRow).first)).ignore();
    await Bed.settle(t, rounds: 4);
    expect(find.byType(MusicPlayerPage), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is PillButton && w.label == 'Screen off'), findsNothing, reason: 'Screen off is a TV’s');
    await Bed.back(t);
    expect(find.byType(MusicPlayerPage), findsNothing);
    await t.pumpWidget(const SizedBox());
    await quiet(t);
  }, variant: OnScreens([Screens.desktop]));
}
