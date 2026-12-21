import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/screens/profiles/profiles_page.dart';

import 'harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vyse_profiles');
    Profiles.debugDir = dir;
    AppSettings.displayName.set('Ayman');
  });
  tearDown(() async {
    Profiles.debugDir = null;
    Profiles.list.value = const [];
    Profiles.active.value = null;
    AppSettings.displayName.set('Guest');
    await dir.delete(recursive: true);
  });

  testWidgets("Who's watching? on a computer and a phone: everything in view, nothing overflows", (t) async {
    await t.runAsync(() async {
      await Profiles.add('Kid', color: 1, copySettings: false, youName: 'Ayman');
      await Profiles.add('Sam', color: 2, copySettings: false);
    });
    await Bed.pumpShell(t);
    unawaited(openProfiles(t.element(find.byType(Navigator).first)));
    await Bed.settle(t, rounds: 4);
    expect(find.text("Who's watching?"), findsOneWidget);
    for (final name in ['Ayman', 'Kid', 'Sam', 'Add profile', 'Manage profiles']) {
      final r = t.getRect(find.text(name));
      expect(r.bottom <= OnScreens.current.size.height && r.right <= OnScreens.current.size.width, isTrue, reason: '$name is on screen: $r');
    }
    expect(DefaultTextStyle.of(t.element(find.text('Kid'))).style.decoration, isNot(TextDecoration.underline));
    await Bed.picture(t, 'profiles/look');
  }, variant: OnScreens([Screens.desktop, Screens.phone]));
}
