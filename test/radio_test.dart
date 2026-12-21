import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/data/radio/radio_library.dart';
import 'package:vyse_tv/data/radio/radio_service.dart';
import 'package:vyse_tv/models/radio/radio_station.dart';
import 'package:vyse_tv/screens/radio/radio_page.dart';
import 'package:vyse_tv/widgets/common.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RadioStation model & serialization', () {
    test('roundtrips JSON and builds readable subtitles', () {
      const station = RadioStation(
        id: 'somafm:groovesalad',
        name: 'SomaFM: Groove Salad',
        streamUrl: 'https://ice1.somafm.com/groovesalad-128-mp3',
        playlistUrl: 'https://somafm.com/groovesalad256.pls',
        logoUrl: 'https://api.somafm.com/logos/512/groovesalad512.png',
        genre: 'ambient · downtempo',
        tags: ['ambient', 'downtempo'],
        country: 'United States',
        countryCode: 'US',
        codec: 'mp3',
        bitrate: 256,
        listeners: 1200,
        nowPlaying: 'Boards of Canada - Roygbiv',
        source: 'somafm',
      );

      final copy = RadioStation.fromJson(station.toJson());
      expect(copy.id, station.id);
      expect(copy.name, station.name);
      expect(copy.streamUrl, station.streamUrl);
      expect(copy.playlistUrl, station.playlistUrl);
      expect(copy.logoUrl, station.logoUrl);
      expect(copy.nowPlaying, 'Boards of Canada - Roygbiv');
      expect(copy.subtitle, contains('MP3 256k'));
      expect(copy.subtitle, contains('US'));
      expect(copy.artistLine, 'Boards of Canada - Roygbiv');
    });

    test('custom station builder derives stable IDs and trims fields', () {
      final c = RadioStation.custom(
        name: '  Nightride FM ',
        streamUrl: ' https://stream.nightride.fm/nightride.m4a ',
        genre: 'Synthwave',
      );
      expect(c.isCustom, isTrue);
      expect(c.id, startsWith('custom:'));
      expect(c.name, 'Nightride FM');
      expect(c.streamUrl, 'https://stream.nightride.fm/nightride.m4a');
      expect(c.genre, 'Synthwave');
    });
  });

  group('RadioService parsers', () {
    test('parseSomafmJson prefers SSL playlists and sorts by listeners', () {
      final payload = jsonEncode({
        'channels': [
          {
            'id': 'lowlist',
            'title': 'Low Listeners',
            'genre': 'rock|indie',
            'listeners': '50',
            'xlimage': 'https://api.somafm.com/logos/512/low512.png',
            'playlists': [
              {'url': 'https://somafm.com/nossl/low.pls', 'format': 'mp3', 'quality': 'highest'},
              {'url': 'https://somafm.com/low130.pls', 'format': 'aac', 'quality': 'highest'},
            ],
          },
          {
            'id': 'groovesalad',
            'title': 'Groove Salad',
            'genre': 'ambient|chill',
            'listeners': '980',
            'lastPlaying': 'Tycho - Awake',
            'xlimage': 'https://api.somafm.com/logos/512/groovesalad512.png',
            'playlists': [
              {'url': 'https://somafm.com/groovesalad256.pls', 'format': 'mp3', 'quality': 'highest'},
              {'url': 'https://somafm.com/nossl/groovesalad128.pls', 'format': 'mp3', 'quality': 'high'},
            ],
          },
        ],
      });

      final parsed = RadioService.parseSomafmJson(payload);
      expect(parsed, hasLength(2));
      expect(parsed.first.id, 'somafm:groovesalad');
      expect(parsed.first.playlistUrl, 'https://somafm.com/groovesalad256.pls');
      expect(parsed.first.bitrate, 256);
      expect(parsed.first.nowPlaying, 'Tycho - Awake');
      expect(parsed[1].playlistUrl, 'https://somafm.com/low130.pls');
    });

    test('parseRadioBrowserJson filters dead stations and deduplicates URLs', () {
      final payload = jsonEncode([
        {
          'stationuuid': 'uuid-1',
          'name': 'Gensokyo Radio',
          'url': 'https://stream.gensokyoradio.net/1/',
          'url_resolved': 'https://stream.gensokyoradio.net/1/',
          'favicon': 'https://gensokyoradio.net/favicon.png',
          'tags': 'anime,touhou,game',
          'country': 'United States',
          'countrycode': 'US',
          'codec': 'MP3',
          'bitrate': 128,
          'votes': 500,
          'lastcheckok': 1,
        },
        {
          'stationuuid': 'uuid-dup',
          'name': 'Gensokyo Mirror',
          'url': 'https://stream.gensokyoradio.net/1',
          'url_resolved': 'https://stream.gensokyoradio.net/1/',
          'lastcheckok': 1,
        },
        {
          'stationuuid': 'uuid-dead',
          'name': 'Dead Station',
          'url_resolved': 'https://dead.example/stream',
          'lastcheckok': 0,
        },
      ]);

      final parsed = RadioService.parseRadioBrowserJson(payload);
      expect(parsed, hasLength(1));
      expect(parsed.first.id, 'rb:uuid-1');
      expect(parsed.first.stationUuid, 'uuid-1');
      expect(parsed.first.tags, ['anime', 'touhou', 'game']);
    });

    test('parsePlaylistUrls extracts ordered URLs from .pls and .m3u', () {
      const pls = '''
[playlist]
numberofentries=2
File2=https://ice2.somafm.com/groovesalad-256-mp3
Title2=SomaFM #2
File1=https://ice6.somafm.com/groovesalad-256-mp3
Version=2
''';
      expect(RadioService.parsePlaylistUrls(pls), [
        'https://ice6.somafm.com/groovesalad-256-mp3',
        'https://ice2.somafm.com/groovesalad-256-mp3',
      ]);

      const m3u = '''
#EXTM3U
#EXTINF:-1,Chill Radio
https://cdn.example.org/chill.mp3
http://backup.example.org/chill.mp3
''';
      expect(RadioService.parsePlaylistUrls(m3u), [
        'https://cdn.example.org/chill.mp3',
        'http://backup.example.org/chill.mp3',
      ]);
    });
  });

  group('RadioLibrary & Profiles scoping', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await RadioLibrary.reload();
    });

    test('persists favorites, recents, custom stations, and syncSnapshot', () async {
      final st = RadioStation.custom(name: 'Test FM', streamUrl: 'https://test.fm/live.mp3', genre: 'Lo-Fi');
      await RadioLibrary.addCustom(st);
      await RadioLibrary.toggleFavorite(st);
      await RadioLibrary.recordRecent(st);

      expect(RadioLibrary.isFavorite(st.id), isTrue);
      expect(RadioLibrary.custom.value, [st]);
      expect(RadioLibrary.recents.value, [st]);

      final snap = await RadioLibrary.syncSnapshot();
      expect(snap.keys, contains(st.id));

      await RadioLibrary.toggleFavorite(st);
      expect(RadioLibrary.isFavorite(st.id), isFalse);

      await RadioLibrary.syncApply(st.id, snap[st.id]);
      expect(RadioLibrary.isFavorite(st.id), isTrue);

      await RadioLibrary.removeCustom(st.id);
      expect(RadioLibrary.custom.value, isEmpty);
    });

    test('Profiles.mine covers radio keys', () {
      expect(Profiles.mine('radio.favorites'), isTrue);
      expect(Profiles.mine('radio.recents'), isTrue);
      expect(Profiles.mine('radio.custom'), isTrue);
    });
  });

  group('RadioPage viewport & D-pad smoke tests', () {
    testWidgets('renders cleanly at phone (390x844) and TV (960x540) sizes with Pressable controls', (t) async {
      SharedPreferences.setMockInitialValues({});
      await RadioLibrary.reload();
      final errors = <FlutterErrorDetails>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        for (final size in const [Size(390, 844), Size(960, 540)]) {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1.0;
          addTearDown(t.view.reset);
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: RadioPage())));
          await t.pump(const Duration(milliseconds: 50));
          expect(find.byType(RadioPage), findsOneWidget);
          expect(find.byType(Pressable), findsWidgets);
        }
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = prevOnError;
      }
    });
  });

  group('Live radio API integration', () {
    final runLive = Platform.environment['VYSETV_LIVE_RADIO'] == '1';

    test('fetches SomaFM channels, resolves .pls to direct stream, and queries Radio Browser', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        final svc = RadioService();
        final soma = await svc.fetchSomafmChannels(forceRefresh: true);
        expect(soma.length, greaterThanOrEqualTo(30));

        final resolvedUrl = await svc.resolvePlayableUrl(soma.first);
        expect(resolvedUrl, startsWith('https://'));
        expect(resolvedUrl.endsWith('.pls'), isFalse);

        final anime = await svc.browse(RadioCategory.anime, forceRefresh: true);
        expect(anime, isNotEmpty);

        final searched = await svc.search('groove');
        expect(searched.any((s) => s.name.toLowerCase().contains('groove')), isTrue);
      } finally {
        HttpOverrides.global = prevOverrides;
      }
    }, skip: !runLive);
  });
}
