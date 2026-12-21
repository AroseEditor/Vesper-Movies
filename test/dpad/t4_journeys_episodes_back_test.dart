import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/screens/player/player_episodes.dart';
import 'package:vyse_tv/screens/player/player_page.dart' show PlayerEpisode;
import 'package:vyse_tv/widgets/common.dart';

import 'harness.dart';

String _focused() {
  final c = FocusManager.instance.primaryFocus?.context;
  if (c == null) return '';
  final texts = <String>[];
  void visit(Element e) {
    final w = e.widget;
    if (w is Text) texts.add(w.data ?? '');
    if (w is RichText) texts.add(w.text.toPlainText());
    e.visitChildElements(visit);
  }

  (c as Element).visitChildElements(visit);
  return texts.join(' ');
}

String _key() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Pressable>()?.tooltip ?? '';

Future<void> _openEpisodes(WidgetTester t) async {
  await Bed.down(t);
  for (var i = 0; i < 12 && _key() != 'Episodes (E)'; i++) {
    await Bed.right(t);
  }
  expect(_key(), 'Episodes (E)');
  await Bed.ok(t);
  await Bed.settle(t, rounds: 4);
  expect(find.byType(EpisodesPanel), findsOneWidget);
}

void main() {
  group('on a TV', () {
    setUpAll(() async {
      await Bed.boot(as: TargetPlatform.android);
      await TvDetectionService.getInstance(forceTv: true);
    });

    testWidgets('from episode 7, Up goes back through the season to episode 1', (t) async {
      await Bed.openPlayer(t, series: true, episode: const PlayerEpisode(season: 1, number: 7));
      await _openEpisodes(t);
      expect(_focused(), contains('8'), reason: 'it opens on the next episode: ${_focused()}');
      final seen = <String>[_focused()];
      for (var i = 0; i < 10 && !_focused().contains('Episode 1 '); i++) {
        await Bed.up(t);
        seen.add(_focused());
      }
      expect(seen.any((s) => RegExp(r'\b1\b').hasMatch(s) && s.contains('Episode')), isTrue, reason: 'Up reached the first episode: $seen');
      expect(Bed.focusInView(), isTrue, reason: 'and it is on screen');
      await Bed.picture(t, 'episodes_back/tv_first');
      await Bed.back(t);
      await Bed.closePlayer(t);
    }, variant: OnScreens([Screens.tv]));
  });
}
