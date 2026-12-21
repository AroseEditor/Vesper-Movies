import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/nav.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/updates/updater.dart';
import 'package:vyse_tv/dpad/dpad_root.dart';
import 'package:vyse_tv/screens/shell/shell.dart' show AppShell;
import 'package:vyse_tv/widgets/dialogs/update_dialog.dart';

import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);

  for (final size in [75, 85, 115, 150]) {
    testWidgets('at $size% the ring goes round the update box\'s buttons', (t) async {
      AppSettings.uiScale.set(size);
      addTearDown(() => AppSettings.uiScale.set(100));
      await t.pumpWidget(const SizedBox());
      await Bed.pumpShell(t);
      Updater.instance
        ..info = UpdateInfo(version: '9.0.0', notes: 'Fixes for the TV.', date: '2026-11-17', files: const {}, page: null)
        ..stage = UpdateStage.available
        ..error = null
        ..shownThisRun = false;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      Updater.instance.notifyListeners();
      addTearDown(() async {
        if (find.byType(Dialog).evaluate().isEmpty) return;
        rootNavigatorKey.currentState?.pop();
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      });
      unawaited(showUpdateDialog(t.element(find.byType(AppShell))));
      await Bed.settle(t, rounds: 4);
      final s = size / 100;
      for (final label in ['Update', 'Later', 'Skip this version']) {
        if (label != 'Update') await Bed.left(t);
        final box = FocusManager.instance.primaryFocus!.context!.findRenderObject()! as RenderBox;
        final button = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
        expect(find.descendant(of: find.byWidget(FocusManager.instance.primaryFocus!.context!.widget), matching: find.text(label)), findsOneWidget, reason: 'on $label');
        final ring = DpadRoot.debugRingRect;
        expect(ring, isNotNull, reason: 'a ring on $label');
        final onScreen = Rect.fromLTRB(ring!.left * s, ring.top * s, ring.right * s, ring.bottom * s);
        expect((onScreen.center - button.center).distance, lessThan(2), reason: 'the ring is on $label at $size% ($onScreen, $label at $button)');
        expect((onScreen.width - button.width).abs(), lessThan(2), reason: 'and as wide as it');
      }
      await Bed.picture(t, 'tv_scale/update_box_$size');
      await Bed.back(t);
      expect(find.byType(Dialog), findsNothing, reason: 'Back closed it (Later)');
    }, variant: tv);
  }
}
