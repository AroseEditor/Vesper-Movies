import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/anime/anime_sources.dart';
import 'package:vyse_tv/data/net.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';

const frieren = Anime(
  id: 154587,
  idMal: 52991,
  romaji: 'Sousou no Frieren',
  english: 'Frieren: Beyond Journey’s End',
  native: '葬送のフリーレン',
  format: 'TV',
  year: 2023,
);

void main() {
  group('finding the title on a site', () {
    final zone = {
      'mdkytdqp': (names: ['Sousou no Frieren', 'Frieren', 'Frieren: Beyond Journey`s End', '葬送のフリーレン'], year: 2023),
      'y25twzsk': (names: ['Sousou no Frieren (2026)', 'Frieren: Beyond Journey`s End (2026)'], year: 2026),
      'mini': (names: ['Sousou no Frieren: ●● no Mahou'], year: 2023),
    };

    test('the same name, whatever its punctuation (Journey’s, Journey`s)', () {
      expect(pickAnimeTitle(frieren, zone), 'mdkytdqp');
      const english = Anime(id: 1, english: 'Frieren: Beyond Journey’s End', year: 2023);
      expect(pickAnimeTitle(english, zone), 'mdkytdqp');
    });

    test('a second season: its own entry, by a near name from its year', () {
      const second = Anime(id: 2, romaji: 'Sousou no Frieren 2nd Season', english: 'Frieren: Beyond Journey’s End Season 2', year: 2026);
      expect(pickAnimeTitle(second, zone), 'y25twzsk');
    });

    test('a remake named the same, years apart, is not it', () {
      final sites = {
        'old': (names: ['Hunter x Hunter'], year: 1999),
        'new': (names: ['Hunter x Hunter (2011)'], year: 2011),
      };
      const remake = Anime(id: 3, romaji: 'HUNTER×HUNTER (2011)', english: 'Hunter x Hunter (2011)', synonyms: ['Hunter x Hunter'], year: 2011);
      expect(pickAnimeTitle(remake, sites), 'new');
      const first = Anime(id: 4, romaji: 'HUNTER×HUNTER', english: 'Hunter x Hunter', year: 1999);
      expect(pickAnimeTitle(first, sites), 'old');
    });

    test('nothing alike: none', () {
      final sites = {'x': (names: ['Something Else Entirely'], year: 2023)};
      expect(pickAnimeTitle(frieren, sites), isNull);
    });
  });

  group('live (VYSE_LIVE_ANIME=1)', () {
    final live = Platform.environment['VYSE_LIVE_ANIME'] == '1';

    for (final name in ['AniZone', 'ANV', 'ANV Dub', 'KickAssAnime', 'ZokoAnime', 'ZokoAnime Dub', 'Aniflix', 'Aniflix Dub']) {
      test('$name plays Frieren episode 5, and its subtitles load', () async {
        final server = animeServers.firstWhere((s) => s.name == name);
        final found = await server.fetch(frieren, 5);
        expect(found, isNotNull, reason: '$name found nothing');
        final s = found!.source;
        final r = await netClient.get(Uri.parse(s.url), headers: s.headers);
        final body = utf8.decode(r.bodyBytes, allowMalformed: true);
        // ignore: avoid_print
        print('$name: ${r.statusCode} ${s.url.length > 90 ? '${s.url.substring(0, 90)}…' : s.url}\n'
            '  ${found.subtitles.length} subtitle files: ${found.subtitles.map((t) => '${t.lang}${t.release.isEmpty ? '' : ' (${t.release})'}').toSet().join(', ')}');
        expect(r.statusCode, 200, reason: name);
        expect(body, startsWith('#EXTM3U'), reason: name);
        if (found.subtitles.isNotEmpty) {
          final t = found.subtitles.firstWhere((t) => t.lang == 'en', orElse: () => found.subtitles.first);
          final text = await fetchSubtitleContent(t);
          expect(text, anyOf(contains('-->'), contains('Dialogue:')), reason: '$name subtitle ${t.url}');
        }
      }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
    }

    test('a title found by name: Jujutsu Kaisen season 2, episode 1 (AniZone, KickAssAnime)', () async {
      const jjk2 = Anime(id: 145064, idMal: 51009, romaji: 'Jujutsu Kaisen 2nd Season', english: 'JUJUTSU KAISEN Season 2', format: 'TV', year: 2023);
      for (final name in ['AniZone', 'KickAssAnime']) {
        final found = await animeServers.firstWhere((s) => s.name == name).fetch(jjk2, 1);
        // ignore: avoid_print
        print('$name: ${found?.source.url}');
        expect(found, isNotNull, reason: name);
      }
    }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
  });
}
