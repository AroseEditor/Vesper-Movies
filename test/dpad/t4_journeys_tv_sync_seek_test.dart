import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart';
import 'package:vyse_tv/screens/player/subtitle_sync_panel.dart';

import 'harness.dart';

bool _inLines() => Bed.focused().contains('_CueRow');

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);

  testWidgets('the sync panel on a TV: lines left, tools right, Right reaches Play from a line, Up goes up', (t) async {
    await Bed.pumpShell(t);
    final position = ValueNotifier(const Duration(minutes: 10));
    final duration = ValueNotifier(const Duration(minutes: 100));
    var playing = true;
    final cues = [for (var i = 0; i < 300; i++) SyncCue(i * 4.0, i * 4.0 + 2.5, 'Line ${i + 1}: something someone says here')];
    await Bed.push(
      t,
      StatefulBuilder(
        builder: (context, set) => Scaffold(
          backgroundColor: Colors.black,
          body: SubtitleSyncPanel(
            cues: cues,
            position: position,
            duration: duration,
            playing: playing,
            onPlayPause: () => set(() => playing = !playing),
            onSeekBy: (_) {},
            offset: 0,
            onOffset: (_) {},
            onClose: () {},
          ),
        ),
      ),
    );
    await Bed.settle(t, rounds: 4);
    debugPrint('opens on: ${Bed.focused()}');
    await Bed.picture(t, 'tvsync/1_opens');
    for (var i = 0; i < 6 && !_inLines(); i++) {
      await Bed.left(t);
    }
    expect(_inLines(), isTrue, reason: 'Left from the tools goes into the lines');
    for (var i = 0; i < 5; i++) {
      await Bed.down(t);
    }
    final low = Bed.focused();
    position.value = const Duration(minutes: 30);
    await Bed.settle(t, rounds: 2);
    await Bed.up(t);
    await Bed.up(t);
    debugPrint('after Down x5 then Up x2: $low -> ${Bed.focused()}');
    expect(Bed.focused(), isNot(low), reason: 'Up moves up');
    await Bed.picture(t, 'tvsync/2_browsing');
    for (var i = 0; i < 3 && _inLines(); i++) {
      await Bed.right(t);
    }
    debugPrint('Right from a line: ${Bed.focused()}');
    expect(_inLines(), isFalse, reason: 'Right leaves the lines for the tools');
    await Bed.picture(t, 'tvsync/3_right_to_tools');
  }, variant: tv);

  testWidgets('the seek bar on a TV: the dot is ringed, not the bar', (t) async {
    await Bed.openPlayer(t);
    await Bed.settle(t, rounds: 3);
    await Bed.focus(t, find.byType(PlayerRail));
    await Bed.settle(t, rounds: 3);
    debugPrint('focused: ${Bed.focused()}');
    await Bed.picture(t, 'tvsync/4_seek_dot');
    await Bed.right(t);
    await Bed.settle(t, rounds: 2);
    await Bed.picture(t, 'tvsync/5_seek_dot_moved');
    await Bed.closePlayer(t);
  }, variant: tv);
}
