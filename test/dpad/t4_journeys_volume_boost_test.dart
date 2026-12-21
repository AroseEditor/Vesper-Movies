import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/theme.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart';
import 'package:vyse_tv/screens/player/volume_slider.dart';

import 'harness.dart';

List<double> volumes() => [
  for (final c in Bed.videoCalls)
    if (c.startsWith('setProperty {name: volume,')) double.parse(RegExp(r'value: ([\d.]+)').firstMatch(c)![1]!),
];

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final screen = OnScreens([Screens.laptop]);

  test('a slider or a swipe let go close to 100% rests on it, only where there is a boost', () {
    expect(snapToFullVolume(101.5, 130), 100);
    expect(snapToFullVolume(97.5, 130), 100);
    expect(snapToFullVolume(96, 130), 96);
    expect(snapToFullVolume(115, 130), 115);
    expect(snapToFullVolume(98, 100), 98, reason: 'no boost: nothing to rest on');
    expect(volumeBoosted(100.4), isFalse, reason: 'reads 100%');
    expect(volumeBoosted(100.6), isTrue, reason: 'reads 101%');
  });

  testWidgets('mpv starts with volume-max 130; the dock slider runs to 130, marked at 100%; dragged to its end the sound is boosted, in the accent', (t) async {
    Bed.videoCalls.clear();
    await Bed.openPlayer(t);
    expect(Bed.videoCalls, contains('setProperty {name: volume-max, value: 130}'), reason: '${Bed.videoCalls.where((c) => c.contains('volume'))}');
    expect(volumes(), [80.0], reason: 'the player starts where it always did');

    final slider = find.descendant(of: find.byType(PlayerDock), matching: find.byType(Slider));
    expect(slider, findsOneWidget);
    expect(t.widget<Slider>(slider).max, 130);
    expect(t.widget<Slider>(slider).value, 80);
    expect(
      SliderTheme.of(t.element(slider)).trackShape,
      isA<VolumeTrackShape>().having((s) => s.mark, 'mark', closeTo(100 / 130, 1e-9)),
      reason: 'the track is marked at 100%',
    );
    Icon speaker() => t.widget<Icon>(find.descendant(of: find.byType(PlayerDock), matching: find.byIcon(Icons.volume_up_rounded)));
    expect(speaker().color, isNot(VesperColors.accent), reason: 'not boosted at 80%');

    await t.drag(slider, const Offset(400, 0));
    await t.pump();
    expect(volumes().last, 130.0, reason: 'mpv is asked for 130%');
    expect(volumes().every((v) => v <= 130), isTrue);
    expect(t.widget<Slider>(slider).value, 130);
    expect(speaker().color, VesperColors.accent, reason: 'boosted: the speaker wears the accent');
    expect(SliderTheme.of(t.element(slider)).thumbColor, VesperColors.accent);
    await Bed.picture(t, 'volume/boost_dock');

    await t.drag(slider, const Offset(-400, 0));
    await t.pump();
    expect(volumes().last, 0.0, reason: 'and all the way down');
    expect(t.widget<Slider>(slider).value, 0);
    await Bed.closePlayer(t);
    t.takeException();
  }, variant: screen);
}
