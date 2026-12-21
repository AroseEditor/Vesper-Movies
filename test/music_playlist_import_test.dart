
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/music/music_library.dart';
import 'package:vyse_tv/data/music/yt_music.dart';

import 'dpad/bed/fake_yt_music.dart';

const _pl = fakePlaylistId;
const _album = 'OLAK5uy_kmPRjHDECIcuVwnKsx2Ng7fyNgFKWNJFs';

void main() {
  group('the link', () {
    YtListLink? parse(String s) => YtListLink.parse(s);

    test('every form of a YouTube or YouTube Music playlist link gives its list id', () {
      for (final s in [
        'https://music.youtube.com/playlist?list=$_pl',
        'music.youtube.com/playlist?list=$_pl&si=Xy12_ab',
        'https://www.youtube.com/playlist?list=$_pl',
        'https://m.youtube.com/playlist?list=$_pl',
        'youtube.com/playlist?list=$_pl',
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=$_pl&index=3',
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=$_pl',
        'https://youtu.be/dQw4w9WgXcQ?list=$_pl',
        'https://music.youtube.com/browse/VL$_pl',
        'https://www.youtube-nocookie.com/embed/videoseries?list=$_pl',
        'HTTPS://MUSIC.YOUTUBE.COM/playlist?list=$_pl',
        'Listen to this: https://music.youtube.com/playlist?list=$_pl  ',
      ]) {
        expect(parse(s), const YtListLink(_pl), reason: s);
      }
      expect(parse('https://music.youtube.com/playlist?list=$_album')?.id, _album);
      expect(parse('https://music.youtube.com/playlist?list=VL$_pl')?.id, _pl, reason: 'VL is the browse page, not the list');
    });

    test('a playlist id on its own is one too, marked as typed (a search if nothing answers)', () {
      expect(parse(_pl), const YtListLink(_pl, bare: true));
      expect(parse('  VL$_pl '), const YtListLink(_pl, bare: true));
      expect(parse(_album), const YtListLink(_album, bare: true));
      expect(parse('RDCLAK5uy_kmPRjHDECIcuVwnKsx2Ng7fyNgFKWNJFs')?.bare, isTrue);
    });

    test("searches, song links and other sites aren't playlists", () {
      for (final s in [
        '',
        'daft punk',
        'PLAYLIST',
        'playlists of 2024',
        'PL short',
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        'https://youtu.be/dQw4w9WgXcQ',
        'https://example.com/playlist?list=$_pl',
        'https://notyoutube.com/playlist?list=$_pl',
        'https://music.youtube.com/channel/UCabc',
      ]) {
        expect(parse(s), isNull, reason: s);
      }
    });

    test('a mix YouTube makes as you listen is told apart from a list of its own', () {
      expect(parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=RDdQw4w9WgXcQ')!.mix, isTrue);
      expect(parse('https://music.youtube.com/playlist?list=RDCLAK5uy_kmPRjHDECIcuVwnKsx2Ng7fyNgFKWNJFs')!.mix, isFalse);
      expect(parse('https://music.youtube.com/playlist?list=$_pl')!.mix, isFalse);
    });
  });

  group('fetching', () {
    setUp(() {
      YtMusic.instance.debugForget();
      YtMusic.retryAfter = Duration.zero;
    });
    tearDown(() => YtMusic.debugHttp = null);

    test('every page of a long playlist, both shapes of continuation, with its name, owner, cover and count', () async {
      final yt = FakeYtMusic(songs: 250);
      YtMusic.debugHttp = yt.call;
      final pages = <int>[];
      final p = await YtMusic.instance.wholePlaylist(_pl, onPage: (s) => pages.add(s.tracks.length));
      expect(p.tracks.length, 250);
      expect(p.tracks.map((t) => t.videoId).toSet().length, 250);
      expect(p.tracks.first.title, 'Song 0');
      expect(p.tracks.last.title, 'Song 249');
      expect(p.tracks[3].artistNames, 'Artist 3');
      expect(p.tracks[3].duration, '3:03');
      expect(p.title, 'Road Songs');
      expect(p.author, 'Night Driver');
      expect(p.description, 'For the long drive');
      expect(p.thumb, 'https://yt3.googleusercontent.com/list=s1200', reason: 'the largest picture');
      expect(p.count, 250);
      expect(pages, [100, 200, 250], reason: 'the songs so far after each page');
      expect(yt.asked, ['VL$_pl', 'page2', 'page3']);
    });

    test('past the first hundred and past 600 too (what browsing a playlist stops at)', () async {
      final yt = FakeYtMusic(songs: 1000);
      YtMusic.debugHttp = yt.call;
      final p = await YtMusic.instance.wholePlaylist(_pl);
      expect(p.tracks.length, 1000);
      expect(p.count, 1000, reason: '"1,000 tracks"');
      expect(yt.asked.length, 10);
    });

    test('a page that fails is asked again; one that fails twice fails the whole, never a part', () async {
      YtMusic.debugHttp = FakeYtMusic(songs: 250, fail: {'page2': 1}).call;
      expect((await YtMusic.instance.wholePlaylist(_pl)).tracks.length, 250);

      YtMusic.debugHttp = FakeYtMusic(songs: 250, fail: {'page3': 2}).call;
      await expectLater(
        YtMusic.instance.wholePlaylist(_pl),
        throwsA(isA<YtMusicError>().having((e) => e.message, 'message', "Couldn't load every song (200 of 250)")),
      );
    });

    test("a private or missing playlist: YouTube's empty page becomes a clear message", () async {
      YtMusic.debugHttp = FakeYtMusic().call;
      await expectLater(
        YtMusic.instance.wholePlaylist('PLthisoneisprivateorgone000000000'),
        throwsA(isA<YtPlaylistUnavailable>().having((e) => e.message, 'message', "This playlist is private or doesn't exist")),
      );
    });

    test("YouTube not answering isn't taken for a private playlist", () async {
      YtMusic.debugHttp = FakeYtMusic(fail: {'VL$_pl': 1}).call;
      await expectLater(YtMusic.instance.wholePlaylist(_pl), throwsA(isA<YtMusicError>().having((e) => e, 'kind', isNot(isA<YtPlaylistUnavailable>()))));
    });
  });

  group('saving', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await MusicLibrary.initialize();
      for (final p in MusicLibrary.playlists) {
        MusicLibrary.deletePlaylist(p.id);
      }
      YtMusic.instance.debugForget();
    });
    tearDown(() => YtMusic.debugHttp = null);

    Future<YtPlaylist> fetch(int songs, {String title = 'Road Songs'}) {
      YtMusic.debugHttp = FakeYtMusic(songs: songs, title: title).call;
      return YtMusic.instance.wholePlaylist(_pl);
    }

    test('saving makes one playlist of yours with its name, cover, description and every song', () async {
      final p = await fetch(250);
      final ids = MusicLibrary.saveFromYouTube(source: _pl, name: 'Drive', tracks: ytTracks(p.tracks), description: p.description, cover: sizedArt(p.thumb, 600));
      expect(ids, hasLength(1));
      final mine = MusicLibrary.playlist(ids.single)!;
      expect(mine.name, 'Drive', reason: 'renamed before saving');
      expect(mine.tracks.length, 250);
      expect(mine.tracks.first.id, 'vid00000000');
      expect(mine.tracks.last.title, 'Song 249');
      expect(mine.description, 'For the long drive');
      expect(mine.cover, 'https://yt3.googleusercontent.com/list=s600');
      expect(mine.source, _pl);
      expect(mine.public, isTrue);
      expect(MusicLibrary.playlists.map((x) => x.id), [ids.single], reason: 'in the library like any other playlist');
      expect(MusicLibrary.importedFrom(_pl).single.id, ids.single);
      final row = MusicLibrary.playlistsListenable.value[ids.single]!;
      expect(row['yt'], _pl);
      expect(MyPlaylist.fromJson(json.decode(json.encode(row)) as Map<String, dynamic>)!.source, _pl);
      expect(mine.copyWith(name: 'Other').source, _pl, reason: 'renaming keeps the link to YouTube');
    });

    test('saving the same playlist again updates that copy: no duplicate, your name and settings kept', () async {
      final first = await fetch(120);
      final id = MusicLibrary.saveFromYouTube(source: _pl, name: 'Road Songs', tracks: ytTracks(first.tracks), cover: 'https://example.com/a.jpg', public: false).single;
      MusicLibrary.savePlaylist(MusicLibrary.playlist(id)!.copyWith(name: 'My drive', description: 'Mine now'));

      YtMusic.instance.debugForget();
      final again = await fetch(180, title: 'Road Songs (2027)');
      final ids = MusicLibrary.saveFromYouTube(source: _pl, name: 'My drive', tracks: ytTracks(again.tracks), description: again.description, cover: 'https://example.com/b.jpg');
      expect(ids, [id], reason: 'the same playlist, brought up to date');
      expect(MusicLibrary.playlists, hasLength(1));
      final mine = MusicLibrary.playlist(id)!;
      expect(mine.tracks.length, 180);
      expect(mine.name, 'My drive');
      expect(mine.description, 'Mine now');
      expect(mine.cover, 'https://example.com/a.jpg');
      expect(mine.public, isFalse);
    });

    test('a list longer than one synced playlist holds is kept as parts, each within the row limit, and shrinks back', () async {
      final p = await fetch(1000);
      final tracks = ytTracks(p.tracks);
      final runs = MusicLibrary.fitRows(tracks, budget: MusicLibrary.rowBytes ~/ 3);
      expect(runs.length, greaterThan(1));
      expect(runs.expand((r) => r).map((t) => t.id), tracks.map((t) => t.id), reason: 'every song, in order, once');

      final big = [
        for (var copy = 0; copy < 4; copy++)
          for (final t in tracks) trackFromJson({...t.toJson(), 'id': '${t.id}-$copy'})!,
      ];
      final ids = MusicLibrary.saveFromYouTube(source: _pl, name: 'Everything', tracks: big);
      expect(ids.length, greaterThan(1));
      final parts = MusicLibrary.importedFrom(_pl);
      expect(parts.map((x) => x.name).take(2), ['Everything', 'Everything (part 2)']);
      expect(parts.fold<int>(0, (n, x) => n + x.tracks.length), 4000);
      for (final x in parts) {
        expect(utf8.encode(json.encode(x.toJson())).length, lessThanOrEqualTo(200000), reason: "the account's limit for one row");
      }
      expect(MusicLibrary.playlists.first.id, ids.first, reason: 'the first part lists first');

      final fewer = MusicLibrary.saveFromYouTube(source: _pl, name: 'Everything', tracks: tracks.take(300).toList());
      expect(fewer, [ids.first]);
      expect(MusicLibrary.playlists.map((x) => x.id), [ids.first], reason: 'the parts no longer needed are gone');
    });
  });
}
