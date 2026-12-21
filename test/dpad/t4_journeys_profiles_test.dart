import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/screens/profiles/profiles_page.dart';
import 'package:vyse_tv/screens/shell/shell.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'harness.dart';

String _tip() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Pressable>()?.tooltip ?? '';

Future<void> _until(WidgetTester t, bool Function() done, {int turns = 40}) async {
  for (var i = 0; i < turns && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await Bed.settle(t, rounds: 1);
  }
}

Future<void> _open(WidgetTester t) async {
  unawaited(openProfiles(t.element(find.byType(Navigator).first)));
  await Bed.settle(t, rounds: 4);
  expect(find.byType(WhoIsWatchingPage), findsOneWidget);
}

Future<void> _holdOk(WidgetTester t) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
  await t.pump(const Duration(milliseconds: 650));
  await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
  await Bed.settle(t, rounds: 2);
}

Future<void> _addProfile(WidgetTester t, String name) async {
  for (var i = 0; i < 6 && _tip() != 'Add profile'; i++) {
    await Bed.right(t);
  }
  expect(_tip(), 'Add profile');
  await Bed.ok(t);
  await Bed.settle(t, rounds: 2);
  expect(find.text('Add a profile'), findsOneWidget, reason: 'OK opens the box');
  final before = Profiles.list.value.length;
  await t.enterText(find.byType(TextField), name);
  await Bed.settle(t, rounds: 1);
  await Bed.focus(t, find.widgetWithText(Pressable, 'Add').last);
  await Bed.ok(t);
  await _until(t, () => Profiles.list.value.length > before);
  expect(Profiles.list.value.last.name, name, reason: 'the profile is made');
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vyse_profiles');
    Profiles.debugDir = dir;
    Profiles.list.value = const [];
    Profiles.active.value = null;
    AppSettings.displayName.set('Ayman');
  });
  tearDown(() async {
    Profiles.debugDir = null;
    Profiles.list.value = const [];
    Profiles.active.value = null;
    AppSettings.displayName.set('Guest');
    await dir.delete(recursive: true);
  });

  testWidgets('a profile is made; OK on it puts it in place while the app runs, and Home opens for it', (t) async {
    final film = Bed.freshTitle();
    WatchProgress.record(film, position: const Duration(minutes: 20), duration: const Duration(minutes: 100));
    expect(WatchProgress.find(film), isNotNull);
    await Bed.pumpShell(t);
    await Bed.dpadMode(t);
    await _open(t);
    expect(find.text("Who's watching?"), findsOneWidget);
    expect(DefaultTextStyle.of(t.element(find.text("Who's watching?"))).style.decoration, isNot(TextDecoration.underline),
        reason: "the app's text style, not Flutter's red and yellow-underlined one for text with no Material behind it");
    expect(_tip(), 'Ayman', reason: 'the ring starts on the profile in use');
    await Bed.picture(t, 'profiles/1_one_tv');
    await _addProfile(t, 'Kid');
    expect(find.text('Kid'), findsOneWidget);
    await Bed.picture(t, 'profiles/2_two_tv');

    for (var i = 0; i < 4 && _tip() != 'Kid'; i++) {
      await Bed.left(t);
    }
    expect(_tip(), 'Kid', reason: 'Left and Right go along the profiles');
    await Bed.picture(t, 'profiles/3_on_kid_tv');
    final kid = Profiles.list.value.last.id;
    await Bed.ok(t);
    await t.pump(const Duration(milliseconds: 120));
    expect(find.text('Switching to Kid'), findsOneWidget, reason: 'a moment with its name');
    await Bed.picture(t, 'profiles/4_switching_tv');
    await _until(t, () => find.byType(WhoIsWatchingPage).evaluate().isEmpty, turns: 80);
    expect(Profiles.active.value, kid, reason: 'Kid is in place');
    expect(find.byType(WhoIsWatchingPage), findsNothing, reason: 'and the app goes on, on Home');
    expect(find.byType(AppShell), findsOneWidget);
    expect(AppSettings.displayName.value, 'Guest', reason: "the app read Kid's own data: not Ayman's name");
    expect(WatchProgress.find(film), isNull, reason: "nor Ayman's Continue watching");
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vyse.profiles.next'), isNull, reason: 'nothing waits for a restart');
    await Bed.picture(t, 'profiles/5_home_as_kid_tv');

    await _open(t);
    expect(_tip(), 'Kid', reason: 'the ring starts on the profile in use');
    for (var i = 0; i < 4 && _tip() != 'Ayman'; i++) {
      await Bed.left(t);
    }
    await Bed.ok(t);
    await _until(t, () => find.byType(WhoIsWatchingPage).evaluate().isEmpty, turns: 80);
    expect(Profiles.active.value, Profiles.list.value.first.id);
    expect(WatchProgress.find(film), isNotNull, reason: "Ayman's Continue watching is back");
    expect(AppSettings.displayName.value, 'Ayman');
  }, variant: tv);

  testWidgets('Manage profiles: OK on a profile opens it, Remove asks, and it is gone', (t) async {
    await Bed.pumpShell(t);
    await Bed.dpadMode(t);
    await _open(t);
    await _addProfile(t, 'Kid');
    await _addProfile(t, 'Sam');
    expect(Profiles.list.value.length, 3);
    for (var i = 0; i < 4 && _tip() != 'Manage profiles' && !Bed.focused().contains('Manage profiles'); i++) {
      await Bed.down(t);
    }
    expect(Bed.focused(), contains('Manage profiles'));
    await Bed.ok(t);
    await Bed.settle(t, rounds: 2);
    expect(find.text('Manage profiles'), findsWidgets);
    await Bed.picture(t, 'profiles/6_manage_tv');
    for (var i = 0; i < 6 && _tip() != 'Edit Sam'; i++) {
      await Bed.up(t);
      if (_tip().startsWith('Edit')) break;
    }
    for (var i = 0; i < 6 && _tip() != 'Edit Sam'; i++) {
      await Bed.right(t);
    }
    expect(_tip(), 'Edit Sam');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 2);
    expect(find.text('Edit Sam'), findsWidgets, reason: 'its box');
    await Bed.picture(t, 'profiles/7_edit_tv');
    await Bed.focus(t, find.widgetWithText(Pressable, 'Remove').last);
    await Bed.ok(t);
    await Bed.settle(t, rounds: 2);
    expect(find.text('Remove Sam?'), findsOneWidget, reason: 'it asks first');
    await Bed.focus(t, find.widgetWithText(Pressable, 'Remove').last);
    await Bed.ok(t);
    await _until(t, () => Profiles.list.value.length == 2);
    expect([for (final p in Profiles.list.value) p.name], ['Ayman', 'Kid'], reason: 'Sam is gone');
    expect(find.text('Sam'), findsNothing);
    await Bed.back(t);
    await Bed.back(t);
    await Bed.settle(t, rounds: 2);
    expect(find.byType(WhoIsWatchingPage), findsNothing);
  }, variant: tv);

  testWidgets('holding OK on the profile in use, Remove: another is put in place first, then it is gone', (t) async {
    await Bed.pumpShell(t);
    await Bed.dpadMode(t);
    await _open(t);
    await _addProfile(t, 'Kid');
    final ayman = Profiles.list.value.first.id;
    for (var i = 0; i < 4 && _tip() != 'Ayman'; i++) {
      await Bed.left(t);
    }
    await _holdOk(t);
    expect(find.text('Edit Ayman'), findsWidgets, reason: 'holding OK opens its box');
    await Bed.focus(t, find.widgetWithText(Pressable, 'Remove').last);
    await Bed.ok(t);
    await Bed.settle(t, rounds: 2);
    expect(find.textContaining('switches to Kid first'), findsOneWidget, reason: 'it says who takes over');
    await Bed.focus(t, find.widgetWithText(Pressable, 'Remove').last);
    await Bed.ok(t);
    await _until(t, () => find.byType(WhoIsWatchingPage).evaluate().isEmpty, turns: 80);
    expect(Profiles.list.value.any((p) => p.id == ayman), isFalse, reason: 'Ayman is gone');
    expect(find.byType(AppShell), findsOneWidget, reason: 'Home, as Kid');
  }, variant: tv);
}
