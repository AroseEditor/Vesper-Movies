import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/playback/playback_report.dart';
import 'package:vyse_tv/data/playback/player_engine.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/data/sources/film_sources/source_settings.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';
import 'package:vyse_tv/mpv/mpv.dart';

import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  late FakeRoute route;
  setUp(() {
    PlayerEngine.debugOffered = true;
    Player.debugExoOnAnyPlatform = true;
    AppSettings.playerEngine.set('');
    PlaybackReport.debugReset();
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host == 'files.test') return const FakeReply(206, [0, 0, 0, 0], type: 'video/mp4');
      if (uri.host == 'subs.test') {
        if (uri.path.endsWith('dead.vtt')) return FakeReply.notFound;
        final sent = Bed.http.sent['$method $uri'] ?? const {};
        if (sent['referer'] != 'https://cinejoy.pk/') return FakeReply.notFound;
        return const FakeReply(200, [87, 69, 66, 86, 84, 84, 10, 10, 48, 48, 58, 48, 49, 46, 48, 48, 48, 32, 45, 45, 62, 32, 48, 48, 58, 48, 50, 46, 48, 48, 48, 10, 72, 105, 10], type: 'text/vtt');
      }
      return route(method, uri);
    };
  });
  tearDown(() {
    PlayerEngine.debugOffered = null;
    Player.debugExoOnAnyPlatform = false;
    AppSettings.playerEngine.set('');
    debugFilmSources = null;
    Bed.http.route = route;
    Bed.exoAnswers.clear();
  });
  final tv = OnScreens([Screens.tv]);

  List<String> opens() => [for (final c in Bed.exoCalls) if (c.startsWith('open ')) c];
  String? file(String open) => RegExp(r'files\.test/([\w-]+)\.mp4').firstMatch(open)?[1];

  Future<void> waitForOpens(WidgetTester t, int n) async {
    for (var i = 0; i < 40 && opens().length < n; i++) {
      await Bed.settle(t, rounds: 1);
    }
  }

  Future<void> ended(WidgetTester t, String message, {String? cause}) async {
    await Bed.exoProperty(t, 'paused-for-cache', false);
    await Bed.exoEvent(t, 'end-file', {'reason': 'error', 'message': message, 'cause': ?cause});
    await Bed.settle(t, rounds: 4);
  }

  FoundStream sized(String name) => FoundStream(
    url: 'http://files.test/$name-4k.mp4',
    type: 'mp4',
    quality: '4K',
    qualities: [(label: '4K', url: 'http://files.test/$name-4k.mp4'), (label: '1080p', url: 'http://files.test/$name-1080.mp4')],
  );

  testWidgets('a 4K picture the decoder refuses, with 1080p there: the player opens 1080p at the same spot and says so', (t) async {
    debugFilmSources = [FilmSource(id: 'one', name: 'One', note: '', scraper: (_) async => [sized('film')])];
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    await waitForOpens(t, 1);
    expect(file(opens().first), 'film-4k', reason: "the link's own size first, as its source picked");
    expect(opens().first, contains('lowerQuality: true'), reason: 'Media3 is told there is a smaller one');
    Bed.exoAnswers['getStats'] = {'videoTrackSupport': '3840×2160 avc1.640033: beyond what the decoder lists (EXCEEDS_CAPABILITIES) (playing)'};
    await ended(t, "This device's decoder can't play this picture at 3840×2160 (avc1.640033)", cause: PlayerError.videoTooBig);
    await waitForOpens(t, 2);
    expect(opens().map(file), ['film-4k', 'film-1080'], reason: 'the same link, a size smaller: no mpv, no other source');
    expect(opens().last, isNot(contains('lowerQuality')), reason: 'nothing smaller than 1080p to go to');
    await Bed.exoProperty(t, 'paused-for-cache', true);
    await Bed.settle(t, rounds: 1);
    expect(find.textContaining("This TV can't decode 4K here · playing 1080p"), findsWidgets);
    final card = PlaybackReport.last.value!.card.expand((s) => s.facts);
    expect(card.firstWhere((f) => f.label == 'Stepped down').value, contains('EXCEEDS_CAPABILITIES'));
    expect(PlaybackReport.last.value!.failed, isFalse, reason: 'it was not a failure: it plays, smaller');
    await Bed.closePlayer(t);
  }, variant: tv);

  testWidgets('a link with one size: Media3 is not told of a smaller one (it hands over as before)', (t) async {
    debugFilmSources = [
      FilmSource(id: 'one', name: 'One', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/only-4k.mp4', type: 'mp4', quality: '4K')]),
    ];
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    await waitForOpens(t, 1);
    expect(opens().single, isNot(contains('lowerQuality')));
    await Bed.closePlayer(t);
  }, variant: tv);

  testWidgets('a busy server: said while Media3 waits; given up, the rest of that source is passed over', (t) async {
    debugFilmSources = [
      FilmSource(
        id: 'busyhost',
        name: 'Busy host',
        note: '',
        scraper: (_) async => const [FoundStream(url: 'http://files.test/busy-a.mp4', type: 'mp4'), FoundStream(url: 'http://files.test/busy-b.mp4', type: 'mp4')],
      ),
      FilmSource(id: 'next', name: 'Next', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/next.mp4', type: 'mp4')]),
    ];
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    await waitForOpens(t, 1);
    expect(file(opens().first), 'busy-a');
    await Bed.exoProperty(t, 'paused-for-cache', true);
    await Bed.exoEvent(t, 'log-message', {'prefix': 'server-busy', 'level': 'warn', 'text': 'HTTP 429: the server is busy, asked again in 60 s (1 of 2)'});
    await Bed.settle(t, rounds: 2);
    expect(find.textContaining('The server is busy · trying again in 60 s'), findsWidgets);
    expect(PlaybackReport.last.value!.card.expand((s) => s.facts).firstWhere((f) => f.label == 'Server busy').value, contains('60 s'));
    await t.pump(const Duration(seconds: 30));
    expect(opens().length, 1);
    await ended(t, 'Source error', cause: PlayerError.serverHttp429);
    await waitForOpens(t, 2);
    expect(opens().map(file), ['busy-a', 'next'], reason: "busy-b is the same server's: it is not asked");
    await Bed.closePlayer(t);
  }, variant: tv);

  testWidgets("a Cinejoy server's own captions first; the automatic pick goes on past one that won't load", (t) async {
    debugFilmSources = [
      FilmSource(
        id: 'cj',
        name: 'CJ',
        note: '',
        scraper: (_) async => [
          FoundStream(url: 'http://files.test/cj.mp4', type: 'mp4', subtitles: [
            streamSubtitle(1, 'Cinejoy Light', 'en', 'http://subs.test/dead.vtt'),
            streamSubtitle(2, 'Cinejoy Light', 'en', 'http://subs.test/sub-en.vtt', headers: const {'Referer': 'https://cinejoy.pk/', 'Origin': 'https://cinejoy.pk'}),
          ]),
        ],
      ),
    ];
    Bed.http.seen.clear();
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    await waitForOpens(t, 1);
    for (var i = 0; i < 160 && !Bed.http.seen.contains('GET http://subs.test/sub-en.vtt'); i++) {
      await Bed.settle(t, rounds: 1);
    }
    final asked = [for (final s in Bed.http.seen) if (s.contains('subs.test')) s];
    expect(asked, ['GET http://subs.test/dead.vtt', 'GET http://subs.test/sub-en.vtt'], reason: "the link's own first, then the next in English");
    expect(Bed.http.sent['GET http://subs.test/sub-en.vtt']?['referer'], 'https://cinejoy.pk/');
    await Bed.settle(t, rounds: 4);
    expect(find.textContaining("Couldn't load"), findsNothing, reason: 'the second one loaded: nothing to say');
    await Bed.closePlayer(t);
  }, variant: tv);
}
