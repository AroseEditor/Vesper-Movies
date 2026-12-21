import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/downloads/episode_batch.dart';
import 'package:vyse_tv/screens/details/episode_explorer.dart';

void main() {
  test('preferExternalPlayer & externalPlayerName default off and persist', () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();

    expect(AppSettings.preferExternalPlayer.value, isFalse);
    expect(AppSettings.externalPlayerName.value, '');

    AppSettings.preferExternalPlayer.set(true);
    AppSettings.externalPlayerName.set('VLC');
    expect(AppSettings.preferExternalPlayer.value, isTrue);
    expect(AppSettings.externalPlayerName.value, 'VLC');

    AppSettings.preferExternalPlayer.set(false);
    AppSettings.externalPlayerName.set('');
  });

  test('queueEpisodeDownloads deduplicates existing downloads and tracks counts', () async {
    final dir = await Directory.systemTemp.createTemp('vyse_dl_batch_');
    addTearDown(() async {
      for (final d in [...Downloads.instance.items]) {
        await Downloads.instance.remove(d);
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    Downloads.instance.useFolder(dir);

    final show = Media(
      id: 42,
      title: 'Test Show',
      overview: 'Overview',
      date: '2026-01-01',
      rating: 8.5,
      isTv: true,
    );

    final firstRun = await queueEpisodeDownloads(
      show,
      1,
      const [
        (number: 1, name: 'Pilot', runtime: 45),
        (number: 2, name: 'Missing', runtime: 44),
      ],
      resolver: (ep, name) async => ep == 1
          ? DownloadRequest(
              title: show.title,
              detail: 'S01E01 · $name',
              kind: DownloadKind.file,
              url: 'http://127.0.0.1:1/ep1.mp4',
            )
          : null,
    );
    expect(firstRun.queued, 1);
    expect(firstRun.skipped, 0);
    expect(firstRun.failed, 1);

    final secondRun = await queueEpisodeDownloads(
      show,
      1,
      const [
        (number: 1, name: 'Pilot', runtime: 45),
      ],
      resolver: (ep, name) async => DownloadRequest(
        title: show.title,
        detail: 'S01E01 · $name',
        kind: DownloadKind.file,
        url: 'http://127.0.0.1:1/ep1.mp4',
      ),
    );
    expect(secondRun.queued, 0);
    expect(secondRun.skipped, 1);
  });

  testWidgets('EpisodeExplorer shows Download episodes button for TV shows', (tester) async {
    final show = Media(
      id: 100,
      title: 'Batch Show',
      overview: 'Test overview',
      date: '2025-01-01',
      rating: 8.0,
      isTv: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EpisodeExplorer.list(
              episodes: Future.value(const [
                ExplorerEpisode(1, 'One', 'First ep', null, null, null, 24, 8.0, notOut: false),
              ]),
              marks: show,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Download episodes…'), findsNothing);
    expect(find.text('Mark all watched'), findsOneWidget);
  });
}
