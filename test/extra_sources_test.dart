import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/anime/anime_sources.dart';
import 'package:vyse_tv/data/net.dart';
import 'package:vyse_tv/data/playback/stream_proxy.dart';
import 'package:vyse_tv/data/sources/film_sources/extra_scrapers.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';

const frieren = Anime(id: 154587, idMal: 52991, romaji: 'Sousou no Frieren', english: 'Frieren: Beyond Journey’s End', native: '葬送のフリーレン', format: 'TV', year: 2023);

void main() {
  test('a packed player script comes out unpacked', () {
    const page = r"""eval(function(p,a,c,k,e,d){}('0 1={"2":"/3/x.m3u8"};',36,4,'var|links|hls2|stream'.split('|'),0,{}))""";
    expect(unpackJs(page), 'var links={"hls2":"/stream/x.m3u8"};');
    expect(unpackJs('<html>nothing packed</html>'), isNull);
  });

  test("VOE's page: its sealed JSON opens to the stream", () {
    const want = 'https://cdn.example.test/master.m3u8';
    final inner = base64.encode(utf8.encode(json.encode({'source': want}))).split('').reversed.join();
    final shifted = String.fromCharCodes(inner.codeUnits.map((c) => c + 3));
    final b64 = base64.encode(latin1.encode(shifted));
    final rot = b64.replaceAllMapped(RegExp('[a-zA-Z]'), (m) {
      final c = m[0]!.codeUnitAt(0);
      final base = c <= 90 ? 65 : 97;
      return String.fromCharCode((c - base + 13) % 26 + base);
    });
    final sealed = '${rot.substring(0, 5)}@\$${rot.substring(5)}';
    expect(voeStream('<script type="application/json">["$sealed"]</script>'), want);
    expect(voeStream('<p>var src = "https://x.test/a/index.m3u8?t=1";</p>'), 'https://x.test/a/index.m3u8?t=1');
  });

  group('live (VYSE_LIVE_SOURCES=1)', () {
    final live = Platform.environment['VYSE_LIVE_SOURCES'] == '1';
    const added = ['streamrip', 'rivo', 'vidrock', 'movenerds', 'iqsmart', 'fireflix', 'netmirror', 'shegu', 'moflix', 'filmpalast', 'insertunit'];

    final only = Platform.environment['VYSE_ONLY']?.split(',');
    for (final id in added.where((id) => only == null || only.contains(id))) {
      for (final (what, tmdb, tv) in [id == 'netmirror' ? ('Oppenheimer', 872585, false) : ('Interstellar', 157336, false), ('Breaking Bad S1E1', 1396, true)]) {
        test('$id plays $what', () async {
          final source = filmSources.firstWhere((s) => s.id == id);
          final session = FilmSession(tmdbId: tmdb, isTv: tv, season: tv ? 1 : null, episode: tv ? 1 : null, order: [source]);
          final t = Stopwatch()..start();
          final hit = await session.firstHit(stop: () => false);
          final links = session.sources.single.links;
          // ignore: avoid_print
          print('$id $what: ${links.length} links in ${t.elapsed.inMilliseconds} ms; '
              '${hit == null ? 'none played' : 'plays ${hit.stream!.url.length > 100 ? '${hit.stream!.url.substring(0, 100)}…' : hit.stream!.url}'}'
              '${hit?.audio == null ? '' : ' [${hit!.audio}]'}${hit?.stream?.qualities.isNotEmpty == true ? ' sizes ${hit!.stream!.qualities.map((q) => q.label).join('/')}' : ''}'
              '${hit?.stream?.subtitles.isNotEmpty == true ? ' ${hit!.stream!.subtitles.length} subtitles' : ''}');
          expect(hit, isNotNull, reason: '$id found nothing that plays for $what');
          final check = Platform.environment['VYSE_MPV_CHECK'];
          if (check != null) {
            final s = hit!.stream!;
            final url = s.hls ? await StreamProxy.instance.wrap(s.url) : s.url;
            final headers = s.hls ? const <String, String>{} : {...s.headers, 'User-Agent': s.userAgent, if (s.referrer.isNotEmpty) 'Referer': s.referrer};
            final r = await Process.run('python', [check, url, json.encode(headers)]);
            final err = '${r.stderr}'.trim();
            // ignore: avoid_print
            print('  mpv: ${'${r.stdout}'.trim()}${err.isEmpty ? '' : ' / ${err.split('\n').last}'}');
            expect('${r.stdout}', startsWith('OK'), reason: '$id $what in mpv');
          }
          final out = Platform.environment['VYSE_LINKS_OUT'];
          if (out != null) {
            final s = hit!.stream!;
            File(out).writeAsStringSync('${json.encode({'id': id, 'what': what, 'url': s.url, 'headers': {...s.headers, 'User-Agent': s.userAgent, if (s.referrer.isNotEmpty) 'Referer': s.referrer}})}\n', mode: FileMode.append);
          }
        }, skip: !live, timeout: const Timeout(Duration(minutes: 5)));
      }
    }

    for (final name in ['AnimeGG', 'AnimeGG Dub', 'AnimeSalt', 'AnimeWorld']) {
      test('$name plays Frieren episode 5', () async {
        final found = await animeServers.firstWhere((s) => s.name == name).fetch(frieren, 5);
        expect(found, isNotNull, reason: '$name found nothing');
        final s = found!.source;
        final r = await netClient.get(Uri.parse(s.url), headers: {...s.headers, if (!s.hls) 'Range': 'bytes=0-65535'});
        // ignore: avoid_print
        print('$name: ${r.statusCode} ${r.headers['content-type']} ${s.url.length > 100 ? '${s.url.substring(0, 100)}…' : s.url}'
            '${s.qualities.isEmpty ? '' : ' sizes ${s.qualities.map((q) => q.label).join('/')}'}');
        expect(r.statusCode, anyOf(200, 206), reason: name);
        if (s.hls) expect(utf8.decode(r.bodyBytes, allowMalformed: true), startsWith('#EXTM3U'), reason: name);
        final check = Platform.environment['VYSE_MPV_CHECK'];
        if (check != null) {
          final url = s.hls ? await StreamProxy.instance.wrap(s.url) : s.url;
          final p = await Process.run('python', [check, url, json.encode(s.hls ? const <String, String>{} : s.headers)]);
          // ignore: avoid_print
          print('  mpv: ${'${p.stdout}'.trim()}');
          expect('${p.stdout}', startsWith('OK'), reason: '$name in mpv');
        }
      }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
    }
  });
}
