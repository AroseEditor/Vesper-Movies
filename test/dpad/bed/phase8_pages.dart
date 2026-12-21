import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/screens/profile/profile_page.dart';
import 'package:vyse_tv/screens/shell/shell.dart';
import 'package:vyse_tv/widgets/common.dart';

import '../harness.dart';
import 'phase6_pages.dart' show pressOn;

typedef Opener = Future<void> Function(WidgetTester t);

Future<void> openProfile(WidgetTester t) async {
  await Bed.pumpShell(t);
  if (OnScreens.current.size.width < 640) {
    final item = find.descendant(of: find.byType(BottomBar), matching: find.text('Profile'));
    final bar = find.descendant(of: find.byType(BottomBar), matching: find.byType(Scrollable));
    if (bar.evaluate().isNotEmpty) {
      await t.scrollUntilVisible(item, 200, scrollable: bar);
      final p = t.state<ScrollableState>(bar).position;
      p.jumpTo(p.maxScrollExtent);
      await t.pump();
    }
    await t.tap(item);
  } else {
    await t.tap(find.descendant(of: find.byType(SideRail), matching: find.byType(Avatar)));
  }
  await Bed.settle(t, rounds: 5);
  expect(find.byType(ProfilePage), findsOneWidget);
}

const settingsTabs = ['Account', 'Appearance', 'Playback', 'Sources', 'Reading', 'Devices & backup', 'About'];

const movedTabs = {
  'Account': ('Account', 'Profile and sign-in'),
  'Party profile': ('Account', 'Party profile'),
  'Addons': ('Sources', 'Addons'),
  'Sources': ('Sources', 'Built-in sources'),
  'Debrid': ('Sources', 'Debrid'),
  'Usenet': ('Sources', 'Usenet'),
  'Telegram': ('Sources', 'Telegram'),
  'Subtitles': ('Playback', 'Subtitles'),
  'AI Translation': ('Reading', 'AI translation'),
  'LAN Sync': ('Devices & backup', 'LAN Sync'),
  'Backup & Restore': ('Devices & backup', 'Backup & Restore'),
  'About': ('About', 'About Vesper Movies'),
  'Danger Zone': ('About', 'Danger zone'),
};

Future<void> openSettings(WidgetTester t, String tab, {String? part}) async {
  final moved = part == null ? movedTabs[tab] : null;
  if (moved != null) (tab, part) = moved;
  await openProfile(t);
  final control = find.descendant(of: find.byType(ProfilePage), matching: find.widgetWithText(Pressable, tab));
  if (OnScreens.current.size.width < 640) {
    final row = find.descendant(of: find.byType(ProfilePage), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right));
    await t.scrollUntilVisible(find.descendant(of: row.first, matching: find.text(tab)), 120, scrollable: row.first);
    await t.pump(const Duration(milliseconds: 300));
  }
  await pressOn(t, control.first);
  if (part != null) await pressOn(t, find.descendant(of: find.byType(ProfilePage), matching: find.widgetWithText(Pressable, part)).last);
}

final Map<String, Opener> phase8Pages = {
  for (final tab in settingsTabs) 'Settings, $tab': (t) => openSettings(t, tab),
};
