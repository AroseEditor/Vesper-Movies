import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'bed/phase8_pages.dart' show openSettings;
import 'harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));

  group('Settings > Addons', () {
    testWidgets('says addons give sources only with Streaming mode off; its button turns it off with a remote, and stays put', (t) async {
      AppSettings.streamingMode.set(true);
      addTearDown(() => AppSettings.streamingMode.set(true));
      await openSettings(t, 'Addons');
      await Bed.settle(t, rounds: 2);
      expect(find.text('Streaming mode is on'), findsOneWidget);
      expect(find.textContaining('To use them, turn Streaming mode off'), findsOneWidget);
      await Bed.right(t);
      final button = find.widgetWithText(Pressable, 'Turn off Streaming mode');
      for (var i = 0; i < 12 && !Bed.nodeOf(t, button).hasPrimaryFocus; i++) {
        await Bed.up(t);
      }
      expect(Bed.nodeOf(t, button).hasPrimaryFocus, isTrue, reason: 'focus is on ${Bed.focused()}');
      expect(Bed.focusInView(), isTrue);
      await Bed.picture(t, 'party_plugins_addons_note_on');
      await Bed.ok(t);
      await Bed.settle(t, rounds: 3);
      expect(AppSettings.streamingMode.value, isFalse, reason: 'OK turned Streaming mode off');
      expect(find.text('Streaming mode is off'), findsOneWidget);
      final back = find.widgetWithText(Pressable, 'Turn Streaming mode back on');
      expect(Bed.nodeOf(t, back).hasPrimaryFocus, isTrue, reason: 'the button stays where it was, and focus with it (on ${Bed.focused()})');
      await Bed.picture(t, 'party_plugins_addons_note_off');
      await Bed.ok(t);
      await Bed.settle(t, rounds: 3);
      expect(AppSettings.streamingMode.value, isTrue, reason: 'and back on');
    }, variant: OnScreens([Screens.desktop, Screens.tv]));

    testWidgets('on a phone the note fits: its button goes under the text', (t) async {
      AppSettings.streamingMode.set(true);
      await openSettings(t, 'Addons');
      await Bed.settle(t, rounds: 2);
      expect(find.text('Streaming mode is on'), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'nothing overflows');
      final text = t.getRect(find.text('Streaming mode is on'));
      final button = t.getRect(find.widgetWithText(Pressable, 'Turn off Streaming mode'));
      expect(button.top, greaterThan(text.bottom), reason: 'the button sits below the text');
      await Bed.picture(t, 'party_plugins_addons_note_phone');
    }, variant: OnScreens([Screens.phone]));
  });
}
