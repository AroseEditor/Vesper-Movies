import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/models/iptv/iptv_models.dart';
import 'package:vyse_tv/screens/search/search_page.dart';
import 'package:vyse_tv/services/iptv/iptv_network.dart';

import 'dpad/harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.android));

  testWidgets('SearchPage on Android TV keeps EditableTextState & focus after typing first character and debounce', (t) async {
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'search');
    expect(find.byType(SearchPage), findsOneWidget);

    final fieldFinder = find.byType(TextField).first;
    await t.tap(fieldFinder);
    await t.pump();
    final beforeEditable = t.state<EditableTextState>(find.descendant(of: fieldFinder, matching: find.byType(EditableText)));

    await t.enterText(fieldFinder, 'a');
    await t.pump(const Duration(milliseconds: 50));
    final afterFirstChar = t.state<EditableTextState>(find.descendant(of: fieldFinder, matching: find.byType(EditableText)));
    expect(identical(afterFirstChar, beforeEditable), isTrue, reason: 'typing first letter must not rebuild TextField state');

    await t.pump(const Duration(milliseconds: 400));
    await Bed.settle(t, rounds: 2);
    final afterDebounce = t.state<EditableTextState>(find.descendant(of: fieldFinder, matching: find.byType(EditableText)));
    expect(identical(afterDebounce, beforeEditable), isTrue, reason: 'debounced results transition must preserve EditableTextState');
    expect(t.widget<EditableText>(find.descendant(of: fieldFinder, matching: find.byType(EditableText))).focusNode.hasFocus, isTrue);
  }, variant: OnScreens([Screens.tv]));

  test('IptvVerifier.verifyUntil terminates within maxDuration when portals fail or stall', () async {
    final res = await IptvVerifier.verifyUntil(
      portals: const [
        IptvPortal(url: 'http://127.0.0.1:1', username: 'u', password: 'p'),
      ],
      maxDuration: const Duration(milliseconds: 250),
    );
    expect(res, isEmpty);
  });
}
