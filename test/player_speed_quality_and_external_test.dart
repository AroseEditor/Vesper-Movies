import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/mpv/extras/external_player.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';

void main() {
  test('AddonStream detects CAM/TS variants and ReportedBadStreams orders them last', () {
    ReportedBadStreams.clearAll();
    const addon = Addon(manifestUrl: 'https://addon.test/manifest.json', id: 'addon.test', name: 'TestAddon');
    final cam = AddonStream(addon: addon, name: 'Test 1080p', text: 'Movie.2026.HDTS.x264', description: 'Movie.2026.HDTS.x264', url: 'https://cdn.test/cam.mp4');
    final web = AddonStream(addon: addon, name: 'Test 1080p', text: 'Movie.2026.1080p.WEB-DL.DDP5.1', description: 'Movie.2026.1080p.WEB-DL.DDP5.1', url: 'https://cdn.test/web.mp4');
    final remux = AddonStream(addon: addon, name: 'Test 4K', text: 'Movie.2026.2160p.Remux.TrueHD', description: 'Movie.2026.2160p.Remux.TrueHD', url: 'https://cdn.test/remux.mp4');

    expect(cam.isCam, isTrue);
    expect(web.isCam, isFalse);

    final list = [cam, web, remux]..sort(Addons.byBest);
    expect(list.first.url, remux.url);

    expect(ReportedBadStreams.toggle(remux), isTrue);
    expect(ReportedBadStreams.isBad(remux), isTrue);

    list.sort(Addons.byBest);
    expect(list.first.url, web.url);
    expect(list.last.url, remux.url);

    ReportedBadStreams.clearAll();
    AppSettings.hideCamStreams.set(false);
  });

  testWidgets('SpeedPane supports fine 1.05x-1.2x presets and 0.05x stepping', (tester) async {
    double picked = 1.0;
    final pos = ValueNotifier(Duration.zero);
    final dur = ValueNotifier(const Duration(minutes: 20));
    addTearDown(() {
      pos.dispose();
      dur.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SpeedPane(
              speeds: const [(0.5, '0.5×'), (1.0, 'Normal'), (1.5, '1.5×')],
              value: picked,
              position: pos,
              duration: dur,
              onChanged: (v) => setState(() => picked = v),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1.05×'), findsOneWidget);
    expect(find.text('1.15×'), findsOneWidget);
    await tester.tap(find.text('1.15×'));
    await tester.pump();
    expect(picked, closeTo(1.15, 0.001));

    await tester.tap(find.text('+0.05×'));
    await tester.pump();
    expect(picked, closeTo(1.2, 0.001));

    await tester.tap(find.text('−0.05×'));
    await tester.pump();
    expect(picked, closeTo(1.15, 0.001));
  });

  testWidgets('SourcesPane shows Wrong title / bad file action when callback provided', (tester) async {
    var reported = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourcesPane(
            sources: const [],
            onReportBad: () => reported = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Wrong title / bad file'), findsOneWidget);
    await tester.tap(find.text('Wrong title / bad file'));
    await tester.pump();
    expect(reported, isTrue);
  });

  test('ExternalPlayer.available completes safely on host platform', () async {
    final players = await ExternalPlayer.available();
    expect(players, isA<List<ExternalPlayer>>());
  });
}
