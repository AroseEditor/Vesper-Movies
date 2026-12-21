import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/screens/home/home_page.dart';
import 'package:vyse_tv/screens/shell/shell.dart';

import 'harness.dart';

double _homeOffset(WidgetTester t) {
  final lists = find.descendant(of: find.byType(HomePage), matching: find.byType(Scrollable));
  if (lists.evaluate().isEmpty) return 0;
  return t.state<ScrollableState>(lists.first).position.pixels;
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android, warm: false, returning: false);
    await TvDetectionService.getInstance(forceTv: true);
    Bed.http.delay = (uri) => uri.host == 'api.themoviedb.org' ? const Duration(seconds: 4) : Duration.zero;
  });

  testWidgets('a TV starting on a slow network stays at the top of Home, and the ring lands on Play when the hero comes', (t) async {
    await t.pumpWidget(Bed.app(const AppShell()));
    var furthest = 0.0;
    final seen = <String>[];
    for (var i = 0; i < 70; i++) {
      await Bed.settle(t, rounds: 1, step: const Duration(milliseconds: 100));
      final at = _homeOffset(t);
      if (at > furthest) furthest = at;
      final now = Bed.focused();
      if (seen.isEmpty || seen.last != now) seen.add('${(i + 1) * 100} ms: $now (Home scrolled to ${at.round()})');
    }
    debugPrint('focus as Home loaded:\n  ${seen.join('\n  ')}');
    expect(furthest, lessThan(1), reason: 'Home never moved off its top while it loaded (it went as far as ${furthest.round()})');
    expect(Bed.focused(), contains("'Play'"), reason: 'the ring is on the hero’s Play once the hero is there');
    expect(Bed.focusInView(), isTrue);
    expect(_homeOffset(t), lessThan(1));
    await Bed.settle(t, rounds: 10, step: const Duration(seconds: 2));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }, variant: OnScreens([Screens.tv]));
}
