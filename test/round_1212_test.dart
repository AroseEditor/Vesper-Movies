import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/data/trackers/anime_rules.dart';
import 'package:vyse_tv/data/usage/usage_count.dart';
import 'package:vyse_tv/models/music/music_track.dart';
import 'package:vyse_tv/widgets/follow_hold.dart';
import 'package:vyse_tv/widgets/track_selection.dart';

MusicTrack _song(int i) => MusicTrack.fromJson({'id': 's$i', 'title': 'Song $i', 'artist': 'Someone', 'album': 'An album', 'durationSeconds': 200});

void main() {
  group('the usage count', () {
    final asked = <http.Request>[];
    var answer = 200;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      asked.clear();
      answer = 200;
      UsageCount.debugReset();
      UsageCount.debugServer = 'https://server.test';
      UsageCount.debugVersion = '1.1.3';
      UsageCount.debugClient = MockClient((r) async {
        asked.add(r);
        return http.Response('{"ok":true}', answer);
      });
      AppSettings.usageCount.set(true);
    });

    tearDown(() {
      UsageCount.debugReset();
      UsageCount.debugServer = null;
      UsageCount.debugClient = null;
      UsageCount.debugVersion = null;
    });

    test('says three things and nothing else: a random number, the kind of device, the version', () async {
      await UsageCount.tell();
      expect(asked, hasLength(1));
      expect(asked.single.method, 'POST');
      expect(asked.single.url.toString(), 'https://server.test/api/vyse/hello');
      final body = json.decode(asked.single.body) as Map<String, dynamic>;
      expect(body.keys.toSet(), {'id', 'platform', 'version'});
      expect(body['id'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(body['version'], '1.1.3');
      expect(body['platform'], isIn(['windows', 'macos', 'linux', 'android', 'android-tv', 'ios', 'apple-tv', 'lg', 'samsung']));
      expect(asked.single.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')), reason: 'no account goes with it');
    });

    test('the number is made once and kept: the same device is the same device tomorrow', () async {
      await UsageCount.tell();
      final first = (json.decode(asked.single.body) as Map)['id'];
      UsageCount.debugReset();
      await UsageCount.tell();
      expect((json.decode(asked.last.body) as Map)['id'], first);
      expect((await SharedPreferences.getInstance()).getString('device.usage.id'), first, reason: "kept under a key that is this device's own, never synced");
    });

    test('not said again within the quarter of an hour, and said again after a failure', () async {
      await UsageCount.tell();
      await UsageCount.tell();
      await UsageCount.tell();
      expect(asked, hasLength(1));

      UsageCount.debugReset();
      answer = 503;
      await UsageCount.tell();
      answer = 200;
      await UsageCount.tell();
      expect(asked, hasLength(3), reason: 'a word the server did not take is said again');
    });

    test('switched off: nothing is said; with no server: nothing either', () async {
      AppSettings.usageCount.set(false);
      await UsageCount.tell();
      expect(asked, isEmpty);
      AppSettings.usageCount.set(true);
      UsageCount.debugServer = '';
      await UsageCount.tell();
      expect(asked, isEmpty);
      expect(UsageCount.available, isFalse);
    });

    test('a server that is away never breaks anything', () async {
      UsageCount.debugClient = MockClient((r) async => throw http.ClientException('offline'));
      await UsageCount.tell();
    });
  });

  group('AniList for manga', () {
    test('a name as sites write it is the series AniList has', () {
      expect(mangaSearchName('Kaguya-sama: Love Is War (Official) [Colored]'), 'Kaguya-sama: Love Is War');
      expect(mangaNameKey('Kaguya-sama: Love Is War'), mangaNameKey('Kaguya sama - Love is War (Official)'));
      expect(mangaNameKey('ONE PIECE'), 'onepiece');
      expect(mangaNameKey('呪術廻戦'), '呪術廻戦');
    });

    test('only the same name is a match: a longer one, or a part of it, is not', () {
      const results = [
        (id: 30013, names: ['ONE PIECE', 'One Piece', 'ワンピース']),
        (id: 86635, names: ['ONE PIECE Party', 'One Piece Party']),
        (id: 105778, names: ['Chainsaw Man', 'チェンソーマン', 'Chainsawman']),
      ];
      expect(pickManga('One Piece', results), 30013);
      expect(pickManga('one-piece (Official Colored)', results), 30013);
      expect(pickManga('One Piece Party', results), 86635);
      expect(pickManga('Chainsawman', results), 105778, reason: 'an "also known as" counts');
      expect(pickManga('チェンソーマン', results), 105778);
      expect(pickManga('One Piece: Ace’s Story', results), isNull, reason: 'a near miss is no match: nothing is counted on the wrong series');
      expect(pickManga('Piece', results), isNull);
      expect(pickManga('', results), isNull);
      expect(pickManga('(Official)', results), isNull);
    });

    test('a chapter read moves the list as an episode watched does', () {
      var w = planUpdate(null, 12, null);
      expect((w.single.status, w.single.progress, w.single.setStarted), (ListStatus.current, 12, true));
      w = planUpdate(const RemoteEntry(status: ListStatus.current, progress: 40, started: true), 41, null);
      expect((w.single.status, w.single.progress), (null, 41));
      expect(planUpdate(const RemoteEntry(status: ListStatus.current, progress: 40, started: true), 12, null), isEmpty);
      w = planUpdate(const RemoteEntry(status: ListStatus.current, progress: 96, started: true), 97, 97);
      expect((w.single.status, w.single.setCompleted), (ListStatus.completed, true));
      w = planUpdate(const RemoteEntry(status: ListStatus.current, progress: 96, started: true), 97, null);
      expect(w.single.status, isNull);
      expect(planUpdate(const RemoteEntry(status: ListStatus.planning, progress: 0), 1, null).single.status, ListStatus.current);
      expect(planUpdate(const RemoteEntry(status: ListStatus.dropped, progress: 3), 9, null), isEmpty);
      expect(planUpdate(const RemoteEntry(status: ListStatus.completed, progress: 97), 1, 97), isEmpty);
    });
  });

  group('songs ticked in a list', () {
    final list = [for (var i = 0; i < 8; i++) _song(i)];

    test('a tick starts selecting; the same row again unticks; Done ends it', () {
      final s = TrackSelection();
      var heard = 0;
      s.addListener(() => heard++);
      expect(s.on, isFalse);
      s.toggle(list, 2);
      expect((s.on, s.count, s.has(list[2])), (true, 1, true));
      s.toggle(list, 5);
      s.toggle(list, 2);
      expect((s.count, s.has(list[2]), s.has(list[5])), (1, false, true));
      expect(s.on, isTrue, reason: 'unticking the last one does not end selecting: the bar stays to pick again');
      s.done();
      expect((s.on, s.count), (false, 0));
      expect(heard, 4);
    });

    test('what is ticked comes out in the order of the list, whatever order it was ticked in', () {
      final s = TrackSelection();
      for (final i in [6, 1, 4]) {
        s.toggle(list, i);
      }
      expect([for (final t in s.tracks) t.id], ['s1', 's4', 's6']);
    });

    test('Shift ticks everything from the last one touched; Select all and none', () {
      final s = TrackSelection();
      s.toggle(list, 5);
      s.through(list, 2);
      expect([for (final t in s.tracks) t.id], ['s2', 's3', 's4', 's5']);
      s.through(list, 7);
      expect(s.count, 8 - 2);
      expect(s.all, isFalse);
      s.tickAll();
      expect((s.all, s.count), (true, 8));
      s.untickAll();
      expect((s.count, s.on), (0, true));
    });

    test('a page\'s Select button starts with nothing ticked, and Select all means its list', () {
      final s = TrackSelection();
      s.begin(list);
      expect((s.on, s.count), (true, 0));
      s.tickAll();
      expect(s.count, 8);
    });

    test('a song that is twice in a playlist is one song', () {
      final twice = [_song(1), _song(2), _song(1)];
      final s = TrackSelection()..begin(twice);
      s.tickAll();
      expect([for (final t in s.tracks) t.id], ['s1', 's2']);
    });
  });

  group('Updated', () {
    test('sits between Top rated and Newest, as asked', () {
      final names = [for (final s in SortBy.values) s.label];
      expect(names.indexOf('Updated'), names.indexOf('Top rated') + 1);
      expect(names.indexOf('Newest'), names.indexOf('Updated') + 1);
    });

    test('shows: an episode in the last week, the most watched first, without what is on all year', () {
      final p = const DiscoverQuery(type: MediaType.tv, sort: SortBy.updated).params(tv: true, page: 1);
      expect(p['sort_by'], 'popularity.desc');
      final from = DateTime.parse(p['air_date.gte']!), to = DateTime.parse(p['air_date.lte']!);
      expect(to.difference(from).inDays, 7);
      expect(p['without_genres']!.split(',').toSet(), {'10762', '10763', '10764', '10766', '10767'});
      expect(p.containsKey('with_release_type'), isFalse);
    });

    test('a genre that is on all year comes back when it is asked for', () {
      final p = const DiscoverQuery(type: MediaType.tv, sort: SortBy.updated, genres: {'Reality'}).params(tv: true, page: 1);
      expect(p['without_genres']!.split(','), isNot(contains('10764')));
      expect(p['without_genres']!.split(','), contains('10767'));
    });

    test('films: out at home in the last six weeks, first shown within two years', () {
      final p = const DiscoverQuery(type: MediaType.movie, sort: SortBy.updated).params(tv: false, page: 1);
      expect(p['sort_by'], 'popularity.desc');
      expect(p['with_release_type'], '4|5');
      final from = DateTime.parse(p['release_date.gte']!), to = DateTime.parse(p['release_date.lte']!);
      expect(to.difference(from).inDays, 45);
      expect(to.difference(DateTime.parse(p['primary_release_date.gte']!)).inDays, 730);
      expect(p.containsKey('air_date.gte'), isFalse);
      expect(p.containsKey('without_genres'), isFalse);
    });

    test('the other sorts ask what they always asked', () {
      final p = const DiscoverQuery(type: MediaType.tv, sort: SortBy.popular).params(tv: true, page: 1);
      expect(p.containsKey('air_date.gte'), isFalse);
      expect(p.containsKey('without_genres'), isFalse);
      final f = const DiscoverQuery(type: MediaType.movie, sort: SortBy.newest).params(tv: false, page: 1);
      expect(f.containsKey('with_release_type'), isFalse);
      expect(f['sort_by'], 'primary_release_date.desc');
    });
  });

  test('lyrics scrolled by hand are left alone for a while, and follow again at once when a line is picked', () async {
    final hold = FollowHold(hold: const Duration(milliseconds: 120));
    expect(hold.held, isFalse);
    hold.touched();
    expect(hold.held, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(hold.held, isFalse, reason: 'left alone long enough, they follow the song again');
    hold.touched();
    hold.release();
    expect(hold.held, isFalse);
  });
}
