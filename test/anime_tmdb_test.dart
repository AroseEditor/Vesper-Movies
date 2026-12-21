import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/anime/anime_sources.dart';
import 'package:vyse_tv/data/anime/anime_tmdb.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';

DateTime d(String s) => DateTime.parse(s);

void main() {
  group('the rules', () {
    final seasons = [
      TmdbSeason(0, 8, d('2013-07-07')),
      TmdbSeason(1, 25, d('2013-04-07')),
      TmdbSeason(2, 12, d('2017-04-01')),
      TmdbSeason(3, 22, d('2018-07-23')),
    ];

    test("an episode's season by its date: the last to start by then, then those beside it", () {
      expect(AnimeTmdb.seasonsToSearch(seasons, d('2019-04-29')).map((s) => s.number), [3, 2, 1, 0]);
      expect(AnimeTmdb.seasonsToSearch(seasons, d('2017-04-30')).map((s) => s.number), [2, 1, 3, 0]);
      expect(AnimeTmdb.seasonsToSearch(seasons, d('2018-07-22')).first.number, 3);
    });

    test('the episode that aired that day; a double bill told apart by its order; a day off for time zones', () {
      final eps = [
        TmdbEpisode(1, d('2021-01-10')),
        TmdbEpisode(2, d('2021-01-17')),
        TmdbEpisode(3, d('2021-01-17')),
        TmdbEpisode(4, d('2021-01-24')),
      ];
      expect(AnimeTmdb.byAirDate(eps, d('2021-01-10')), 1);
      expect(AnimeTmdb.byAirDate(eps, d('2021-01-17')), 2);
      expect(AnimeTmdb.byAirDate(eps, d('2021-01-17'), index: 1), 3);
      expect(AnimeTmdb.byAirDate(eps, d('2021-01-25')), 4, reason: 'a day after: a time zone');
      expect(AnimeTmdb.byAirDate(eps, d('2021-02-01')), isNull);
    });

    test("a number from the show's start, walked through its seasons (specials left out)", () {
      expect(AnimeTmdb.walk(seasons, 1), (1, 1));
      expect(AnimeTmdb.walk(seasons, 25), (1, 25));
      expect(AnimeTmdb.walk(seasons, 26), (2, 1));
      expect(AnimeTmdb.walk(seasons, 50), (3, 13), reason: 'Attack on Titan Season 3 Part 2, its first');
      expect(AnimeTmdb.walk(seasons, 59), (3, 22));
      expect(AnimeTmdb.walk(seasons, 60), isNull);
      expect(AnimeTmdb.walk(seasons, 0), isNull);
    });

    test("the k-th episode of a season, whatever its numbers (One Piece's season 21 starts at 892)", () {
      final eps = [TmdbEpisode(893, null), TmdbEpisode(892, null), TmdbEpisode(894, null)];
      expect(AnimeTmdb.nth(eps, 1)?.number, 892);
      expect(AnimeTmdb.nth(eps, 3)?.number, 894);
      expect(AnimeTmdb.nth(eps, 4), isNull);
    });

    test("a search's answer: the closest name, not one much newer, from the title's country", () {
      final results = [
        {'id': 1, 'name': 'Frieren: Beyond Journey’s End', 'original_name': '葬送のフリーレン', 'first_air_date': '2023-09-29', 'origin_country': ['JP']},
        {'id': 2, 'name': 'Frieren', 'original_name': 'Frieren', 'first_air_date': '2031-01-01', 'origin_country': ['US']},
      ];
      expect(AnimeTmdb.pickByName(results, 'Frieren: Beyond Journey’s End', tv: true, year: 2023, country: 'JP'), 1);
      expect(AnimeTmdb.pickByName(results, 'Something else entirely', tv: true, year: 2023), isNull);
    });
  });

  group("the sites' advertising", () {
    String srt(List<String> lines) => [
      for (var i = 0; i < lines.length; i++) '${i + 1}\n00:00:${(i * 2).toString().padLeft(2, '0')},000 --> 00:00:${(i * 2 + 1).toString().padLeft(2, '0')},000\n${lines[i]}',
    ].join('\n\n');

    test('credits and ads at the start and the end go; a web address anywhere goes', () {
      final text = srt([
        'Subtitles by SomeGroup',
        'Where are you going?',
        'Home.',
        'Watch free movies at freemovies.example.com',
        'I missed you.',
        'Me too.',
        'Good night.',
        'Become a VIP member and remove all ads',
      ]);
      final out = withoutAds(text);
      expect(out, isNot(contains('Subtitles by')));
      expect(out, isNot(contains('freemovies')));
      expect(out, isNot(contains('VIP')));
      for (final line in ['Where are you going?', 'Home.', 'I missed you.', 'Me too.', 'Good night.']) {
        expect(out, contains(line));
      }
    });

    test("a film's own line that says one of the words, mid-film and with no address, stays", () {
      final text = srt(['One.', 'Two.', 'Three.', "We'll livestream the whole thing.", 'Five.', 'Six.', 'Seven.', 'Eight.']);
      expect(withoutAds(text), text);
    });

    test('a file with nothing of the kind comes back as it was', () {
      final text = 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHello.';
      expect(withoutAds(text), text);
    });
  });

  group('live (VYSE_LIVE_ANIME=1)', () {
    final live = Platform.environment['VYSE_LIVE_ANIME'] == '1';

    Future<TmdbSpot?> spot(int anilist, int n, {String format = 'TV'}) async {
      final a = Anime(id: anilist, format: format);
      final s = await AnimeTmdb.find(a, n);
      // ignore: avoid_print
      print('anilist $anilist episode $n -> $s');
      return s;
    }

    test('cours and parts AniList counts from 1, found where TMDB keeps them', () async {
      final aot = await spot(104578, 1);
      expect((aot?.tmdbId, aot?.season, aot?.episode), (1429, 3, 13));
      final aotLast = await spot(104578, 10);
      expect((aotLast?.season, aotLast?.episode), (3, 22));
      final jjk = await spot(145064, 1);
      expect((jjk?.tmdbId, jjk?.season, jjk?.episode), (95479, 1, 25));
      final bleach = await spot(116674, 1);
      expect((bleach?.tmdbId, bleach?.season, bleach?.episode), (30984, 2, 1));
      final ds = await spot(142329, 1);
      expect((ds?.tmdbId, ds?.season, ds?.episode), (85937, 3, 1));
      final frieren = await spot(154587, 28);
      expect((frieren?.tmdbId, frieren?.season, frieren?.episode), (209867, 1, 28));
      await spot(20, 100);
      await spot(21, 1000);
      await spot(21, 1150);
      final film = await spot(21519, 1, format: 'MOVIE');
      expect(film?.movie, isTrue);
    }, skip: !live, timeout: const Timeout(Duration(minutes: 3)));

    test("the anime servers' own subtitle files load (MegaPlay's host refuses them without its Referer)", () async {
      final a = Anime(id: 154587, format: 'TV');
      for (final name in ['MegaPlay', 'ReCloud']) {
        final server = animeServersFor(a).where((s) => s.name == name).firstOrNull;
        if (server == null) continue;
        final found = await server.fetch(a, 1);
        final subs = found?.subtitles ?? const [];
        // ignore: avoid_print
        print('$name: ${subs.length} subtitle files');
        if (subs.isEmpty) continue;
        final text = await fetchSubtitleContent(subs.firstWhere((t) => t.lang == 'en', orElse: () => subs.first));
        expect(text, anyOf(startsWith('WEBVTT'), contains('[Script Info]')), reason: name);
      }
    }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));

    test("CineSrc's subtitle search answers for a TMDB episode", () async {
      final l = await fetchSubtitlesFor(1429, tv: true, season: 3, episode: 13);
      final cinesrc = l.where((t) => t.provider == 'CineSrc').toList();
      // ignore: avoid_print
      print('${l.length} subtitles, ${cinesrc.length} from CineSrc; ${l.map((t) => t.provider).toSet()}');
      expect(cinesrc, isNotEmpty);
      expect(cinesrc.every((t) => const {'srt', 'vtt', 'ass'}.contains(t.format)), isTrue);
      final text = await fetchSubtitleContent(cinesrc.firstWhere((t) => t.lang == 'en', orElse: () => cinesrc.first));
      expect(text, anyOf(contains('-->'), contains('Dialogue:')));
    }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
  });
}
