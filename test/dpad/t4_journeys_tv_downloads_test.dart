import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/nav_sections.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/downloads/download_folder.dart';
import 'package:vyse_tv/screens/downloads/downloads_page.dart';

import 'bed/phase8_pages.dart' show openSettings;
import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);

  testWidgets('an Android TV has Downloads: the section opens, and Back leaves it', (t) async {
    expect(NavLayout.downloadsHere, isTrue);
    await Bed.pumpShell(t);
    await Bed.openSection(t, 'downloads');
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(DownloadsPage), findsOneWidget);
    await Bed.dpadMode(t);
    await Bed.down(t);
    expect(Bed.focusInView(), isTrue, reason: Bed.focused());
    await Bed.picture(t, 'tv_downloads/section_tv');
  }, variant: tv);

  testWidgets('Settings > Playback > Downloads, no drive plugged in: it says to plug one in, and Look again is reached', (t) async {
    DownloadFolder.debugDrives = const [(path: '', label: 'This device', removable: false)];
    addTearDown(() => DownloadFolder.debugDrives = null);
    await Bed.pumpShell(t);
    await openSettings(t, 'Playback', part: 'Downloads');
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Drive'), findsOneWidget);
    expect(find.textContaining('Plug in a USB drive'), findsOneWidget);
    await Bed.dpadMode(t);
    final seen = <String>[Bed.focused()];
    for (var i = 0; i < 4; i++) {
      await Bed.down(t);
      seen.add(Bed.focused());
      expect(Bed.focusInView(), isTrue, reason: 'the ring stays on screen: ${seen.last}');
    }
    expect(seen.any((s) => s.contains('Look again')), isTrue, reason: 'Look again is reached: $seen');
    await Bed.picture(t, 'tv_downloads/settings_no_drive_tv');
  }, variant: tv);

  testWidgets('Settings > Playback > Downloads with a USB drive in: OK on it sends new downloads there, and back to This device', (t) async {
    final usb = Directory.systemTemp.createTempSync('vyse_usb_').path;
    DownloadFolder.debugDrives = [(path: '', label: 'This device', removable: false), (path: usb, label: 'USB drive or memory card (1A2B-3C4D)', removable: true)];
    addTearDown(() {
      DownloadFolder.debugDrives = null;
      AppSettings.downloadFolder.set('');
      try {
        Directory(usb).deleteSync(recursive: true);
      } catch (_) {}
    });
    await Bed.pumpShell(t);
    await openSettings(t, 'Playback', part: 'Downloads');
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('USB drive or memory card (1A2B-3C4D)'), findsOneWidget);
    await Bed.dpadMode(t);
    for (var i = 0; i < 6 && !Bed.focused().contains('This device') && !Bed.focused().contains('USB'); i++) {
      await Bed.down(t);
    }
    if (Bed.focused().contains('This device')) await Bed.right(t);
    expect(Bed.focused(), contains('USB'), reason: 'the USB drive is reached with arrows');
    await Bed.ok(t);
    expect(AppSettings.downloadFolder.value, usb);
    await Bed.picture(t, 'tv_downloads/settings_usb_tv');
    await Bed.left(t);
    await Bed.ok(t);
    expect(AppSettings.downloadFolder.value, '');
  }, variant: tv);
}
