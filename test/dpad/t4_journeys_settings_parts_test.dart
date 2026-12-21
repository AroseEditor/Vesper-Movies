
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/screens/profile/profile_page.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'bed/phase6_pages.dart' show pressOn;
import 'bed/phase8_pages.dart' show openProfile, openSettings, settingsTabs;
import 'harness.dart';


void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);

  testWidgets('Playback: Right into its parts, OK opens one onto its first setting, Up is its Back link, Back closes it onto its row', (t) async {
    await openSettings(t, 'Playback');
    await Bed.dpadMode(t);
    expect(find.text('Quality and sound'), findsOneWidget, reason: 'the tab is a list of parts');
    expect(find.text('Preferred quality'), findsNothing, reason: 'their settings wait inside them');
    await Bed.right(t);
    for (var i = 0; i < 8 && !Bed.focused().contains("'Player'"); i++) {
      await Bed.up(t);
    }
    expect(Bed.focused(), contains("'Player'"), reason: 'Up goes to the first part: ${Bed.focused()}');
    await Bed.down(t);
    expect(Bed.focused(), contains('Quality and sound'), reason: 'Down goes along the parts');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 3);
    expect(find.text('Preferred quality'), findsOneWidget, reason: 'OK opens the part');
    expect(Bed.focused(), contains('_Dropdown'), reason: 'onto its first setting');
    expect(Bed.focusInView(), isTrue);
    await Bed.picture(t, 'settings_parts/quality_tv');
    await Bed.up(t);
    expect(Bed.focused(), contains('Back to Playback'), reason: 'Up from it is the Back link');
    await Bed.down(t);
    expect(Bed.focused(), contains('_Dropdown'), reason: 'and Down goes back into its settings');
    await Bed.back(t);
    await Bed.settle(t, rounds: 2);
    expect(find.text('Preferred quality'), findsNothing, reason: 'Back closes the part');
    expect(Bed.focused(), contains('Quality and sound'), reason: 'and the ring is back on its row');
    expect(find.byType(ProfilePage), findsOneWidget, reason: 'still in Settings');
  }, variant: tv);

  testWidgets('Appearance: the content warning switch is in Player, and OK flips it', (t) async {
    await openSettings(t, 'Appearance', part: 'Player');
    await Bed.dpadMode(t);
    final was = AppSettings.contentWarning.value;
    await Bed.focus(t, find.descendant(of: find.ancestor(of: find.text('Content warning'), matching: find.byType(Row)).first, matching: find.byType(Pressable)).first);
    await Bed.ok(t);
    expect(AppSettings.contentWarning.value, !was);
    await Bed.ok(t);
    expect(AppSettings.contentWarning.value, was);
  }, variant: tv);

  testWidgets('seven tabs, each a list of parts; every old tab is a part of one', (t) async {
    await openProfile(t);
    for (final tab in settingsTabs) {
      expect(find.descendant(of: find.byType(ProfilePage), matching: find.widgetWithText(Pressable, tab)), findsWidgets, reason: tab);
    }
    for (final old in ['Danger Zone', 'LAN Sync', 'Subtitles', 'Debrid', 'Usenet', 'Telegram', 'AI Translation']) {
      expect(find.descendant(of: find.byType(ProfilePage), matching: find.widgetWithText(Pressable, old)), findsNothing, reason: '$old is no tab now');
    }
    const parts = {
      'Account': ['Profile'],
      'Playback': ['Subtitles'],
      'Sources': ['Built-in sources', 'Addons', 'Debrid', 'Usenet', 'Telegram'],
      'Reading': ['WebNovel reader', 'AI translation'],
      'Devices & backup': ['LAN Sync', 'Backup & Restore'],
      'About': ['About Vesper Movies', 'Danger zone'],
    };
    for (final MapEntry(key: tab, value: names) in parts.entries) {
      await pressOn(t, find.descendant(of: find.byType(ProfilePage), matching: find.widgetWithText(Pressable, tab)).first);
      for (final name in names) {
        expect(find.descendant(of: find.byType(ProfilePage), matching: find.widgetWithText(Pressable, name)), findsOneWidget, reason: '$tab > $name');
      }
    }
  }, variant: tv);

  testWidgets('inside a part, its tab picked again goes back to the list, the ring staying on the tab', (t) async {
    await openSettings(t, 'Sources', part: 'Debrid');
    expect(find.text('Back to Sources'), findsOneWidget, reason: 'in the part');
    final tab = find.descendant(of: find.byType(ProfilePage), matching: find.widgetWithText(Pressable, 'Sources')).first;
    await pressOn(t, tab);
    expect(find.text('Back to Sources'), findsNothing, reason: 'the list again');
    expect(find.widgetWithText(Pressable, 'Debrid'), findsOneWidget);
    expect(Bed.focused(), contains("'Sources'"), reason: 'the ring stays on the tab');
  }, variant: tv);

  testWidgets('a link from elsewhere opens Settings on its part', (t) async {
    for (final (page, title) in [
      (const ProfilePage(addons: true), 'Back to Sources'),
      (const ProfilePage(backup: true), 'Back to Devices & backup'),
      (const ProfilePage(translation: true), 'Back to Reading'),
    ]) {
      await Bed.pumpShell(t);
      await Bed.push(t, page);
      await Bed.settle(t, rounds: 3);
      expect(find.text(title), findsOneWidget, reason: '$title for $page');
      await Bed.back(t);
      await Bed.settle(t, rounds: 2);
    }
  }, variant: tv);
}
