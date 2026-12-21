import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/playback/playback_failure.dart';
import 'package:vyse_tv/data/playback/playback_report.dart';
import 'package:vyse_tv/data/playback/player_engine.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/data/sources/film_sources/scrapers.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';

void main() {
  group('VidLink', () {
    Map<String, Object?> file(String name) => {'url': 'https://cdn.test/$name.mp4', 'type': 'mp4'};

    test('one link, every size in its Quality menu best first (4K first), starting on 1080p', () {
      final f = vidlinkFiles({'360': file('360'), '480': file('480'), '1080': file('1080'), '2160': file('2160')})!;
      expect([for (final q in f.qualities) q.label], ['4K', '1080p', '480p', '360p']);
      expect(f.url, 'https://cdn.test/1080.mp4', reason: 'the start stays 1080p: a 4K H.264 file is not for every TV');
      expect(f.quality, '1080p');
      expect(f.headers['User-Agent'], 'libmpv');
      expect(f.qualities.first.url, 'https://cdn.test/2160.mp4');
    });

    test('without 1080p it starts on the best below it, else the smallest; one size is a plain link', () {
      expect(vidlinkFiles({'360': file('360'), '480': file('480'), '2160': file('2160')})!.url, 'https://cdn.test/480.mp4');
      expect(vidlinkFiles({'2160': file('2160'), '1440': file('1440')})!.url, 'https://cdn.test/1440.mp4');
      final one = vidlinkFiles({'720': file('720')})!;
      expect(one.url, 'https://cdn.test/720.mp4');
      expect(one.qualities, isEmpty);
      expect(vidlinkFiles({'720': 'nothing'}), isNull);
    });
  });

  group('Cinejoy captions', () {
    test("each server's captions, named after it, asked with Cinejoy's Referer and Origin", () {
      final tracks = cinejoyCaptions({
        'playlist': 'https://lightspeed.test/hls/1/master.m3u8',
        'captions': [
          {'type': 'vtt', 'id': 'en', 'url': 'https://lightspeed.test/sub-en.vtt', 'language': 'en'},
          {'type': 'vtt', 'id': 'und', 'url': 'https://erebus.test/subs/albanian.vtt', 'language': 'und'},
          {'type': 'vtt', 'url': 'https://lightspeed.test/sub-en.vtt', 'language': 'en'},
          {'type': 'vtt', 'url': 'not a link'},
        ],
      }, 'Light');
      expect(tracks.length, 2, reason: 'each file once, and only real links');
      expect((tracks[0].lang, tracks[0].language, tracks[0].provider, tracks[0].format), ('en', 'English', 'Cinejoy Light', 'vtt'));
      expect(tracks[0].headers, {'Referer': 'https://cinejoy.pk/', 'Origin': 'https://cinejoy.pk'});
      expect(tracks[1].language, 'Albanian', reason: '"und": the language is read from the file name');
      expect(tracks.every(fromStream), isTrue);
      expect(cinejoyCaptions({'playlist': 'x'}, 'Nebula'), isEmpty);
    });

    test('a caption file is fetched with its headers (Light answers 404 without them)', () async {
      final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      host.listen((req) async {
        final ok = req.headers.value('referer') == 'https://cinejoy.pk/' && req.headers.value('origin') == 'https://cinejoy.pk';
        req.response.statusCode = ok ? 200 : 404;
        req.response.write(ok ? 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHello\n' : 'Removed');
        await req.response.close();
      });
      try {
        final url = 'http://127.0.0.1:${host.port}/sub-en.vtt';
        final track = cinejoyCaptions({
          'captions': [
            {'url': url, 'language': 'en'},
          ],
        }, 'Light').single;
        expect(await fetchSubtitleContent(track), contains('Hello'));
        final bare = subtitleTrack('x', 'Cinejoy', 'en', url, format: 'vtt');
        await expectLater(fetchSubtitleContent(bare), throwsA(anything), reason: 'the same file without them');
      } finally {
        await host.close(force: true);
      }
    });
  });

  group('a busy server (111477)', () {
    late HttpServer host;
    late String base;
    setUp(() async {
      host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${host.port}';
      host.listen((req) async {
        final busy = req.uri.path.startsWith('/busy');
        req.response.statusCode = busy ? 429 : (req.uri.path.startsWith('/gone') ? 404 : 206);
        if (busy) req.response.headers.set('Retry-After', '60');
        req.response.write(busy ? 'id busy - concurrency limit reached. retry after 60 seconds' : 'x' * 1024);
        await req.response.close();
      });
    });
    tearDown(() => host.close(force: true));

    FilmSession session(List<FoundStream> found) => FilmSession(
      tmdbId: 1,
      isTv: false,
      order: [FilmSource(id: '111477', name: '111477', note: '', scraper: (_) async => found)],
    );

    test('a link that answers 429 counts as one that answers; a 404 does not', () async {
      final s = session([FoundStream(url: '$base/busy/a', type: 'mkv'), FoundStream(url: '$base/gone/b', type: 'mkv')]);
      await s.scrape(s.sources.single);
      final [busy, gone] = s.sources.single.links;
      expect(await s.open(busy), isNotNull, reason: 'busy, not dead: the player waits as the server asks');
      expect(await s.open(gone), isNull);
    });

    test('given up as busy, the rest of its links are passed over too', () async {
      final s = session([FoundStream(url: '$base/busy/a', type: 'mkv'), FoundStream(url: '$base/busy/b', type: 'mkv'), FoundStream(url: '$base/ok/c', type: 'mkv')]);
      await s.scrape(s.sources.single);
      final links = s.sources.single.links;
      expect(await s.firstHit(stop: () => false), links[0]);
      s.giveUp(links[0], wholeSource: true);
      expect([for (final l in links) l.state], [FilmState.dead, FilmState.dead, FilmState.dead]);
      expect(await s.firstHit(after: links[0], stop: () => false), isNull, reason: 'nothing else of that source is tried');
    });

    test('said in plain words, and kept on the report card', () {
      expect(PlaybackFailure.words('Source error', cause: 'server-http-429').why, 'the server is busy and kept asking to wait (429)');
      final r = PlaybackReport.begin(title: 'A Film', source: '111477', url: '$base/busy/a', engine: 'media3')
          .withServerBusy('HTTP 429: the server is busy, asked again in 60 s (1 of 2)');
      expect(r.card.expand((s) => s.facts).firstWhere((f) => f.label == 'Server busy').value, 'HTTP 429: the server is busy, asked again in 60 s (1 of 2)');
    });
  });

  group('a picture too big for the decoder', () {
    test('the report card says what it stepped down from and to, and what the decoder said', () {
      final r = PlaybackReport.begin(title: 'A Film', source: 'Movy', url: 'https://cdn.test/master.m3u8', engine: 'media3')
          .withMedia3({
            'videoTrackSupport': '3840×2160 avc1.640033: beyond what the decoder lists (EXCEEDS_CAPABILITIES) (playing)',
            'videoDecoderLimit': 'c2.mtk.avc.decoder: up to 4096×2176, not its profile or level',
            'httpStack': 'Cronet',
          })
          .withStepDown(from: '4K', to: '1080p', why: 'c2.mtk.avc.decoder: up to 4096×2176, not its profile or level');
      String fact(String label) => r.card.expand((s) => s.facts).firstWhere((f) => f.label == label).value;
      expect(fact('Stepped down'), startsWith("4K to 1080p: this TV's decoder would not play 4K"));
      expect(fact('Stepped down'), contains('not its profile or level'));
      expect(fact('Video tracks'), contains('EXCEEDS_CAPABILITIES'));
      expect(fact('Video decoders'), contains('c2.mtk.avc.decoder'));
      expect(fact('Fetched with'), 'Cronet (HTTP/2, QUIC)');
    });

    test('handed to mpv when there is nothing smaller: said as what it was', () {
      expect(PlayerEngine.handOverNote((kind: 'video-too-big', reason: '')), "This TV's decoder refused a picture this big · trying mpv");
      final r = PlaybackReport.begin(title: 'A Film', source: 'VidLink', url: 'https://cdn.test/4k.mp4', engine: 'media3').withHandOver(kind: 'video-too-big');
      expect(r.engineLine, "mpv, after Media3 found the picture too big for this TV's decoder");
    });
  });
}
