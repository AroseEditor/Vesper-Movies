import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/net.dart' show defaultImageUserAgent, learnHotlinkReferer;
import 'package:vyse_tv/data/playback/decode_check.dart';
import 'package:vyse_tv/data/playback/seek_thumbs.dart';
import 'package:vyse_tv/data/playback/stream_proxy.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/screens/home/addon_home.dart';
import 'package:vyse_tv/widgets/common.dart' show netImageHeaders;
import 'package:vyse_tv/widgets/section_chrome.dart' show VesperImageFileService;

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;

  @override
  Future<String?> getTemporaryPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late PathProviderPlatform prevPath;

  setUpAll(() async {
    tmpDir = await Directory.systemTemp.createTemp('vysetv_stream_test_');
    prevPath = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider(tmpDir);
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = prevPath;
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  group('Playback proxy, seek thumbs, AV1 fallback & addon hardening', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('translates SegmentTemplate MPD into playable fMP4 HLS playlists via StreamProxy', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      HttpServer? upstream;
      try {
        final seenReferers = <String>[];
        upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        const mpd = '''<?xml version="1.0" encoding="utf-8"?>
<MPD type="static" mediaPresentationDuration="PT34.0S" maxSegmentDuration="PT10.0S">
  <Period id="0" start="PT0.0S">
    <AdaptationSet id="0" contentType="video" frameRate="24000/1001" maxWidth="1920" maxHeight="1080">
      <Representation id="0" mimeType="video/mp4" codecs="av01.0.08M.08" bandwidth="1713502" width="1920" height="1080">
        <SegmentTemplate timescale="24000" initialization="chunks/init-stream\$RepresentationID\$.webp" media="chunks/chunk-stream\$RepresentationID\$-\$Number%05d\$.webp" startNumber="1">
          <SegmentTimeline>
            <S t="0" d="240240" r="2" />
            <S d="97097" />
          </SegmentTimeline>
        </SegmentTemplate>
      </Representation>
    </AdaptationSet>
    <AdaptationSet id="1" contentType="audio">
      <Representation id="1" mimeType="audio/mp4" codecs="mp4a.40.2" bandwidth="128000" audioSamplingRate="48000">
        <AudioChannelConfiguration schemeIdUri="urn:mpeg:dash:23003:3:audio_channel_configuration:2011" value="2" />
        <SegmentTemplate timescale="48000" initialization="chunks/init-stream\$RepresentationID\$.webp" media="chunks/chunk-stream\$RepresentationID\$-\$Number%05d\$.webp" startNumber="1">
          <SegmentTimeline>
            <S t="0" d="480240" r="2" />
            <S d="192000" />
          </SegmentTimeline>
        </SegmentTemplate>
      </Representation>
    </AdaptationSet>
  </Period>
</MPD>''';
        upstream.listen((req) async {
          seenReferers.add(req.headers.value(HttpHeaders.refererHeader) ?? '');
          if (req.uri.path == '/1080/manifest.mpd') {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType('application', 'octet-stream')
              ..write(mpd);
          } else if (req.uri.path == '/1080/chunks/init-stream0.webp') {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType('image', 'webp')
              ..add([0x00, 0x00, 0x00, 0x10, 0x66, 0x74, 0x79, 0x70]);
          } else if (req.uri.path.startsWith('/1080/chunks/chunk-stream')) {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType('image', 'webp')
              ..add(utf8.encode(req.uri.path));
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
        });

        final mpdUrl = 'http://127.0.0.1:${upstream.port}/1080/manifest.mpd';
        final proxy = StreamProxy.instance;
        proxy.useHeaders(mpdUrl, {'Referer': 'https://cdn.example/', 'Origin': 'https://cdn.example'});

        final variants = await proxy.variants(mpdUrl);
        expect(variants, hasLength(1));
        expect(variants.first.label, '1080p');
        expect(variants.first.codecs, 'av01.0.08M.08,mp4a.40.2');

        final fragStart = await proxy.fragmentedStart(variants.first.url, 0);
        expect(fragStart, 0.0);

        final wrappedUrl = await proxy.wrap(variants.first.url);
        final client = HttpClient();
        Future<String> getText(String u) async {
          final rq = await client.getUrl(Uri.parse(u));
          final rs = await rq.close();
          expect(rs.statusCode, 200);
          return utf8.decodeStream(rs);
        }

        final masterText = await getText(wrappedUrl);
        expect(masterText, contains('#EXTM3U'));
        expect(masterText, contains('#EXT-X-MEDIA:TYPE=AUDIO'));
        expect(masterText, contains('#EXT-X-STREAM-INF:'));

        final audioM3u8 = RegExp(r'URI="([^"]+\.m3u8)"').firstMatch(masterText)!.group(1)!;
        final videoM3u8 = masterText.split('\n').lastWhere((l) => l.trim().isNotEmpty && !l.startsWith('#')).trim();

        final videoText = await getText(videoM3u8);
        expect(videoText, contains('#EXT-X-MAP:URI="'));
        expect(videoText, contains('#EXT-X-ENDLIST'));
        final segLines = videoText.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith('#')).toList();
        expect(segLines, hasLength(4));

        final audioText = await getText(audioM3u8);
        final audioSegs = audioText.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith('#')).toList();
        expect(audioSegs, hasLength(4));

        final initUrl = RegExp(r'#EXT-X-MAP:URI="([^"]+)"').firstMatch(videoText)!.group(1)!;
        final initRq = await client.getUrl(Uri.parse(initUrl));
        final initRs = await initRq.close();
        expect(initRs.statusCode, 200);
        final initBytes = await initRs.fold<List<int>>([], (a, b) => a..addAll(b));
        expect(initBytes, [0x00, 0x00, 0x00, 0x10, 0x66, 0x74, 0x79, 0x70]);

        final seg4Text = await getText(segLines[3]);
        expect(seg4Text, '/1080/chunks/chunk-stream0-00004.webp');
        expect(seenReferers.where((r) => r == 'https://cdn.example/').length, greaterThanOrEqualTo(3));
        client.close();
      } finally {
        await StreamProxy.instance.close();
        await upstream?.close(force: true);
        HttpOverrides.global = prevOverrides;
      }
    });

    test('SeekThumbTrack parses WebVTT sprite #xywh cues and resolves timestamps', () {
      const vtt = '''WEBVTT

Img 1
00:00:00.000 --> 00:00:05.000
sprite.jpg#xywh=0,0,320,180

Img 2
00:00:05.000 --> 00:00:10.500
sprite.jpg#xywh=320,0,320,180
''';
      final cues = SeekThumbTrack.parseVtt(vtt, Uri.parse('https://cdn.example/2025/Show/E01/thumbs.vtt'));
      expect(cues, hasLength(2));
      expect(cues.first.imageUrl, 'https://cdn.example/2025/Show/E01/sprite.jpg');
      expect(cues.first.crop, const Rect.fromLTWH(0, 0, 320, 180));
      expect(cues.last.crop, const Rect.fromLTWH(320, 0, 320, 180));
      expect(cues.last.end, const Duration(seconds: 10, milliseconds: 500));
    });

    test('AutoplayOrder deprioritizes AV1 on devices without hardware AV1 when enabled', () {
      const addon = Addon(manifestUrl: 'https://example.com/extensions/demo/manifest.json', id: 'demo', name: 'Demo Streamer');
      final av1Uhd = AddonStream(addon: addon, url: 'https://cdn/2160/manifest.mpd', text: 'Demo\n2160p · Demo 4K UHD (2160p AV1)', name: 'Demo', description: '2160p · Demo 4K UHD (2160p AV1)');
      final av1Hd = AddonStream(addon: addon, url: 'https://cdn/1080/manifest.mpd', text: 'Demo\n1080p · Demo 1080p (AV1)', name: 'Demo', description: '1080p · Demo 1080p (AV1)');
      final h264 = AddonStream(addon: addon, url: 'https://cdn/x264.720p.mp4', text: 'Demo\n720p · Demo 720p MP4 (H.264 Direct)', name: 'Demo', description: '720p · Demo 720p MP4 (H.264 Direct)');

      final prevHw = DecodeCheck.debugHardwareAv1;
      final prevSetting = AppSettings.avoidSoftwareAv1.value;
      try {
        AppSettings.avoidSoftwareAv1.value = true;
        DecodeCheck.debugHardwareAv1 = false;
        final softFallback = AutoplayOrder.arrange([av1Uhd, av1Hd, h264]);
        expect(softFallback.first.url, h264.url);

        DecodeCheck.debugHardwareAv1 = true;
        final hwOrder = AutoplayOrder.arrange([av1Uhd, av1Hd, h264]);
        expect(hwOrder.first.url, av1Uhd.url);
      } finally {
        DecodeCheck.debugHardwareAv1 = prevHw;
        AppSettings.avoidSoftwareAv1.value = prevSetting;
      }
    });

    test('AddonHome.split hides adult addon rows when showAdultHomeCatalogs is false', () {
      const addon = Addon(
        manifestUrl: 'https://example.com/extensions/adult-demo/manifest.json',
        id: 'adult-demo',
        name: 'Demo 18+',
        catalogs: [AddonCatalog(type: 'series', id: 'demo_popular', name: 'Popular')],
      );
      final prevAdult = AppSettings.showAdultHomeCatalogs.value;
      try {
        AppSettings.showAdultHomeCatalogs.value = true;
        expect(AddonHome.split(addon).$1, isNotEmpty);

        AppSettings.showAdultHomeCatalogs.value = false;
        final hidden = AddonHome.split(addon);
        expect(hidden.$1, isEmpty);
        expect(hidden.$2, isEmpty);

        final hintedAddon = Addon.fromManifest('https://example.com/community/manifest.json', {
          'id': 'community.feed',
          'name': 'Community Feed',
          'resources': ['catalog'],
          'types': ['movie'],
          'behaviorHints': {'adult': true},
          'catalogs': [
            {'type': 'movie', 'id': 'latest', 'name': 'Latest Releases'},
          ],
        });
        expect(hintedAddon.isAdult, isTrue);
        expect(AddonHome.split(hintedAddon).$1, isEmpty);

        const mixedAddon = Addon(
          manifestUrl: 'https://example.com/mixed/manifest.json',
          id: 'mixed.addon',
          name: 'Mixed Hub',
          catalogs: [
            AddonCatalog(type: 'movie', id: 'trending', name: 'Trending Movies'),
            AddonCatalog(type: 'movie', id: 'xxx_hot', name: 'XXX Hot'),
            AddonCatalog(type: 'series', id: 'jav_new', name: 'JAV Latest'),
          ],
        );
        final mixedFiltered = AddonHome.split(mixedAddon);
        expect(mixedFiltered.$1.map((r) => r.catalog.id), ['trending']);

        final repoAddon = Addon.ofPlugins(
          PluginRepoInfo(
            url: 'https://example.com/repo.json',
            name: 'Mega Repo',
            plugins: [
              PluginEntry(
                id: 'p1',
                name: 'Cinema One',
                url: 'https://example.com/p1.js',
                catalogs: const [PluginCatalog(id: 'hot', name: 'Hot', type: 'movie')],
              ),
              const PluginEntry(id: 'p2', name: 'Series Two', url: 'https://example.com/p2.js'),
              const PluginEntry(id: 'p3', name: 'Anime Three', url: 'https://example.com/p3.js'),
              PluginEntry(
                id: 'missav',
                name: 'MissAV',
                url: 'https://example.com/missav.js',
                adult: true,
                catalogs: const [PluginCatalog(id: 'latest', name: 'Latest', type: 'movie')],
              ),
            ],
          ),
        );
        final repoFiltered = AddonHome.split(repoAddon);
        expect(repoFiltered.$1.map((r) => r.catalog.id), ['p1/hot']);

        final prevAddons = Addons.list.value;
        Addons.list.value = const [
          Addon(
            manifestUrl: 'https://example.com/hanime/manifest.json',
            id: 'hanime',
            name: 'Hanime TV',
            catalogs: [
              AddonCatalog(type: 'anime', id: 'popular', name: 'Popular', genres: ['Uncensored']),
            ],
          ),
          Addon(
            manifestUrl: 'https://example.com/cinemeta/manifest.json',
            id: 'cinemeta',
            name: 'Cinemeta',
            catalogs: [
              AddonCatalog(type: 'movie', id: 'top', name: 'Popular', genres: ['Action', 'Drama']),
            ],
          ),
        ];
        try {
          expect(AddonHome.genreSource?.addon.id, 'cinemeta');
        } finally {
          Addons.list.value = prevAddons;
        }
      } finally {
        AppSettings.showAdultHomeCatalogs.value = prevAdult;
      }
    });

    test('MetaAddons rejects generic placeholder avatars from poster and background', () {
      const addon = Addon(manifestUrl: 'https://example.com/extensions/demo/manifest.json', id: 'demo', name: 'Demo');
      final m = MetaAddons.media({
        'id': 'pl:demo:test-show',
        'type': 'series',
        'name': 'Test Show',
        'poster': 'https://cdn.example/images/default-avatar.webp',
        'background': 'https://cdn.example/images/cropped-hs-1-192x192.webp',
      }, type: 'series', from: addon);
      expect(m, isNotNull);
      expect(m!.posterPath, isNull);
      expect(m.backdropPath, isNull);
    });

    test('WatchProgress clears saved placeholder avatars and refreshes addon art in place', () async {
      const badAvatar = 'https://cdn.example/images/default-avatar.webp';
      const realCover = 'https://cdn.example/images/demo/cover-ep-1.webp';
      const realBg = 'https://cdn.example/images/demo/gallery-ep-1-0.webp';
      final stale = WatchEntry(
        media: Media(
          id: Media.addonNumber('pl:fboxdu:demo-show'),
          title: 'Demo Show',
          isTv: true,
          posterPath: badAvatar,
          backdropPath: badAvatar,
          addonId: 'pl:fboxdu:demo-show',
          addonType: 'series',
        ),
        season: 1,
        episode: 1,
        position: const Duration(minutes: 4),
        duration: const Duration(minutes: 24),
        updated: DateTime(2026, 12, 6),
      );
      SharedPreferences.setMockInitialValues({'watch.progress': json.encode([stale.toJson()])});
      await WatchProgress.reload();

      final loaded = WatchProgress.continueWatching.single;
      expect(loaded.media.posterPath, isNull);
      expect(loaded.media.backdropPath, isNull);

      WatchProgress.refreshMedia(
        Media(
          id: loaded.media.id,
          title: 'Demo Show',
          isTv: true,
          posterPath: realCover,
          backdropPath: realBg,
          addonId: 'pl:fboxdu:demo-show',
          addonType: 'series',
        ),
      );
      final healed = WatchProgress.continueWatching.single;
      expect(healed.media.posterPath, realCover);
      expect(healed.media.backdropPath, realBg);
      expect(healed.position, const Duration(minutes: 4));
      expect(healed.episode, 1);
    });

    test('VesperImageFileService retries 403 with same-origin Referer + User-Agent and learns host headers', () async {
      final seenHeaders = <Map<String, String>>[];
      final service = VesperImageFileService(
        httpClient: MockClient((req) async {
          seenHeaders.add(req.headers);
          if (req.headers['Referer'] == 'https://hotlink-test.invalid/') {
            return http.Response('ok-image', 200);
          }
          return http.Response('forbidden', 403);
        }),
      );

      final first = await service.get('https://hotlink-test.invalid/wp-content/uploads/thumb.jpg');
      expect(first.statusCode, 200);
      expect(seenHeaders.length, 2);
      expect(seenHeaders[1]['Referer'], 'https://hotlink-test.invalid/');
      expect(seenHeaders[1]['User-Agent'], defaultImageUserAgent);

      final learned = netImageHeaders('https://hotlink-test.invalid/wp-content/uploads/other.jpg');
      expect(learned?['Referer'], 'https://hotlink-test.invalid/');
      final second = await service.get('https://hotlink-test.invalid/wp-content/uploads/other.jpg');
      expect(second.statusCode, 200);
      expect(seenHeaders.length, 3);

      learnHotlinkReferer('direct-plugin.invalid', 'https://direct-plugin.invalid/');
      expect(netImageHeaders('https://direct-plugin.invalid/poster.jpg')?['Referer'], 'https://direct-plugin.invalid/');
    });
  });
}
