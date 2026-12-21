import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/playback/stream_proxy.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/last_source.dart';
import 'package:vyse_tv/screens/player/player_episodes.dart';
import 'package:vyse_tv/screens/player/player_page.dart';

const _addon = Addon(
  manifestUrl: 'https://addon.test/manifest.json',
  id: 'addon.test',
  name: 'TestAddon',
  streams: true,
);

class _FakeEpisodeStore extends EpisodeStore {
  _FakeEpisodeStore(super.show);

  @override
  Future<List<Season>> get seasons => Future.value(const [Season(1, 'Season 1', 2, '2026-01-01', null)]);

  @override
  Future<List<EpisodeInfo>> season(int n) => Future.value(const [
        EpisodeInfo(1, 1, 'Ep 1', 'First', null, 45, null),
        EpisodeInfo(1, 2, 'Ep 2', 'Second', null, 45, null),
      ]);
}

void main() {
  test('AddonTarget.matchesStream rejects wrong episode, title, and movie year', () {
    const epTarget = AddonTarget(
      type: 'series',
      title: 'Dune Prophecy',
      season: 1,
      episode: 5,
    );

    final rightEp = AddonStream(
      addon: _addon,
      url: '',
      infoHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      text: 'TestAddon\nDune.Prophecy.S01E05.1080p.WEB-DL',
      filename: 'Dune.Prophecy.S01E05.1080p.WEB-DL.mkv',
    );
    final wrongEp = AddonStream(
      addon: _addon,
      url: '',
      infoHash: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      text: 'TestAddon\nDune.Prophecy.S02E01.1080p.WEB-DL',
      filename: 'Dune.Prophecy.S02E01.1080p.WEB-DL.mkv',
    );
    final wrongShow = AddonStream(
      addon: _addon,
      url: '',
      infoHash: 'cccccccccccccccccccccccccccccccccccccccc',
      text: 'TestAddon\nCompletely.Different.S01E05.1080p.WEB-DL',
      filename: 'Completely.Different.S01E05.1080p.WEB-DL.mkv',
    );
    final genericDirect = AddonStream(
      addon: _addon,
      url: 'https://cdn.example/stream.m3u8',
      text: 'TestAddon\n1080p · Fast server',
      description: '1080p · Fast server',
    );

    expect(epTarget.matchesStream(rightEp), isTrue);
    expect(epTarget.matchesStream(wrongEp), isFalse);
    expect(epTarget.matchesStream(wrongShow), isFalse);
    expect(epTarget.matchesStream(genericDirect), isTrue);

    const movieTarget = AddonTarget(
      type: 'movie',
      title: 'Dune',
      year: 2021,
    );
    final oldDune = AddonStream(
      addon: _addon,
      url: '',
      infoHash: 'dddddddddddddddddddddddddddddddddddddddd',
      text: 'TestAddon\nDune.1984.1080p.BluRay',
      filename: 'Dune.1984.1080p.BluRay.mkv',
    );
    final newDune = AddonStream(
      addon: _addon,
      url: '',
      infoHash: 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',
      text: 'TestAddon\nDune.2021.1080p.BluRay',
      filename: 'Dune.2021.1080p.BluRay.mkv',
    );
    expect(movieTarget.matchesStream(oldDune), isFalse);
    expect(movieTarget.matchesStream(newDune), isTrue);
  });

  test('LastSource.find skips wrong-episode releases even on same addon and quality', () {
    const saved = LastSource(
      addonId: 'addon.test',
      addonName: 'TestAddon',
      season: 1,
      episode: 1,
      bingeGroup: 'grp-1',
      quality: '1080p',
    );
    final wrongEp = AddonStream(
      addon: _addon,
      url: '',
      infoHash: '1111111111111111111111111111111111111111',
      bingeGroup: 'grp-1',
      text: 'TestAddon\nShow.S01E03.1080p',
      description: 'Show.S01E03.1080p',
    );
    final rightEp = AddonStream(
      addon: _addon,
      url: '',
      infoHash: '2222222222222222222222222222222222222222',
      bingeGroup: 'grp-1',
      text: 'TestAddon\nShow.S01E02.1080p',
      description: 'Show.S01E02.1080p',
    );

    final picked = saved.find([wrongEp, rightEp], season: 1, episode: 2);
    expect(picked?.infoHash, rightEp.infoHash);
  });

  test('StreamProxy.fetchText retries once on transient HTTP 500 and serves playlist', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    StreamProxy.instance.resetIdleConnections();
    addTearDown(() async {
      await StreamProxy.instance.close();
      HttpOverrides.global = prevOverrides;
      StreamProxy.instance.resetIdleConnections();
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var calls = 0;
    unawaited(() async {
      await for (final req in server) {
        calls++;
        if (calls == 1) {
          req.response.statusCode = HttpStatus.internalServerError;
          await req.response.close();
          continue;
        }
        final body = utf8.encode('#EXTM3U\n#EXT-X-ENDLIST\n');
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentLength = body.length
          ..add(body);
        await req.response.close();
      }
    }());

    final url = 'http://127.0.0.1:${server.port}/list_${DateTime.now().microsecondsSinceEpoch}.m3u8';
    final text = await StreamProxy.instance.fetchText(url);
    expect(calls, 2);
    expect(text, contains('#EXTM3U'));
  });

  testWidgets('EpisodesPanel exposes Previous episode action when onPrevious is provided', (tester) async {
    var tapped = false;
    final store = _FakeEpisodeStore(const Media(id: 99, title: 'Sample Show', isTv: true));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodesPanel(
            store: store,
            current: const PlayerEpisode(season: 1, number: 2, name: 'Ep 2'),
            onPick: (_) {},
            onPrevious: () => tapped = true,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final prevFinder = find.byTooltip('Previous episode');
    expect(prevFinder, findsOneWidget);
    await tester.tap(prevFinder);
    expect(tapped, isTrue);
  });
}
