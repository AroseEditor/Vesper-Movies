import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/trackers/library_import.dart';
import 'package:vyse_tv/data/trackers/media_ref.dart';
import 'package:vyse_tv/data/trackers/outbox.dart';
import 'package:vyse_tv/data/trackers/simkl_tracker.dart';
import 'package:vyse_tv/data/trackers/tracker.dart';
import 'package:vyse_tv/data/trackers/tracker_hub.dart';


const walkingDead = {
  'added_to_watchlist_at': '2026-05-15T00:35:15Z',
  'last_watched_at': '2026-05-15T00:35:15Z',
  'status': 'watching',
  'last_watched': 'S01E01',
  'next_to_watch': null,
  'watched_episodes_count': 176,
  'total_episodes_count': 177,
  'show': {
    'title': 'The Walking Dead',
    'poster': '16/16913426086fc13',
    'year': 2010,
    'runtime': 43,
    'ids': {'simkl': 2090, 'slug': 'the-walking-dead', 'imdb': 'tt1520211', 'tvdb': '153021'},
  },
  'seasons': [
    {
      'number': 1,
      'episodes': [
        {'number': 2, 'watched_at': '2026-05-15T00:32:20Z'},
        {'number': 3, 'watched_at': '2026-05-15T00:32:21Z'},
      ],
    },
  ],
};

const gameOfThrones = {
  'added_to_watchlist_at': '2026-05-16T14:02:10Z',
  'last_watched_at': '2026-05-16T20:00:00Z',
  'status': 'completed',
  'last_watched': null,
  'watched_episodes_count': 3,
  'total_episodes_count': 73,
  'show': {
    'title': 'Game of Thrones',
    'year': 2011,
    'ids': {'simkl': 17465, 'imdb': 'tt0944947', 'tvdb': '121361', 'tmdb': '1399'},
  },
  'seasons': [
    {
      'number': 1,
      'episodes': [
        {'number': 1, 'watched_at': '2026-05-16T20:00:00Z'},
        {'number': 2, 'watched_at': '2026-05-16T20:00:00Z'},
      ],
    },
    {
      'number': 2,
      'episodes': [
        {'number': 1, 'watched_at': '2026-05-16T20:00:00Z'},
      ],
    },
  ],
};

const cowboyBebop = {
  'added_to_watchlist_at': '2026-05-15T00:13:09Z',
  'last_watched_at': '2026-05-15T00:13:09Z',
  'status': 'completed',
  'last_watched': null,
  'watched_episodes_count': 26,
  'total_episodes_count': 26,
  'show': {
    'title': 'Cowboy Bebop',
    'year': 1998,
    'ids': {'simkl': 37089, 'slug': 'cowboy-bebop', 'mal': '1', 'anidb': '23', 'anilist': '1'},
  },
  'anime_type': 'tv',
};

const futurama = {
  'added_to_watchlist_at': '2014-11-12T18:42:53Z',
  'last_watched_at': '2026-05-04T19:40:59Z',
  'status': 'hold',
  'last_watched': 'S08E02',
  'next_to_watch': 'S08E03',
  'watched_episodes_count': 126,
  'show': {
    'title': 'Futurama',
    'year': 1999,
    'ids': {'simkl': 3407, 'imdb': 'tt0149460', 'tvdb': '73871'},
  },
};

const godfather = {
  'added_to_watchlist_at': '2026-04-10T20:13:02Z',
  'last_watched_at': '1994-09-01T16:00:00Z',
  'status': 'completed',
  'movie': {
    'title': 'The Godfather',
    'year': 1972,
    'ids': {'simkl': 53434, 'imdb': 'tt0068646', 'tmdb': '238'},
  },
};

const pulpFiction = {
  'added_to_watchlist_at': '2026-05-14T06:49:56Z',
  'last_watched_at': null,
  'status': 'dropped',
  'movie': {
    'title': 'Pulp Fiction',
    'year': 1994,
    'ids': {'simkl': 54130, 'imdb': 'tt0110912'},
  },
};

const charmed = {
  'added_to_watchlist_at': '2018-02-24T23:55:13Z',
  'last_watched_at': null,
  'status': 'plantowatch',
  'last_watched': null,
  'next_to_watch': 'S01E01',
  'watched_episodes_count': 0,
  'show': {
    'title': 'Charmed',
    'year': 1998,
    'ids': {'simkl': 297, 'imdb': 'tt0158552', 'tvdb': '70626', 'tmdb': '1981'},
  },
};

DateTime t(String iso) => DateTime.parse(iso);


const length = Duration(minutes: 40);

MediaRef filmRef(int id) => MediaRef(kind: MediaKind.movie, key: 'movie/$id', title: 'Film $id', tmdb: id);

void play(Object owner, MediaRef ref, double from, double to, {Duration step = const Duration(seconds: 20)}) {
  var p = length * from;
  final end = length * to;
  while (true) {
    TrackerHub.playback(owner, ref, playing: true, position: p, duration: length);
    if (p >= end) break;
    p += step;
    if (p > end) p = end;
  }
}

bool queuedAsWatched(MediaRef ref) => Outbox.find(TrackerId.trakt, 'watched', ref.itemKey) != null;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Simkl library rows', () {
    test('a show being watched: each episode recorded, when, and the ids as numbers', () {
      final r = SimklTracker.entry('shows', walkingDead)!;
      expect(r.kind, MediaKind.show);
      expect(r.status, 'watching');
      expect((r.tmdb, r.imdb, r.tvdb), (null, 'tt1520211', 153021));
      expect(r.watched, {'S1E2': t('2026-05-15T00:32:20Z'), 'S1E3': t('2026-05-15T00:32:21Z')});
      expect((r.season, r.episode), (1, 3));
      expect(r.at, t('2026-05-15T00:32:21Z'));
      expect(r.episodes, {'S1E2', 'S1E3'});
    });

    test('listed: dated when it was put on the list', () {
      expect(SimklTracker.entry('shows', walkingDead, listed: true)!.at, t('2026-05-15T00:35:15Z'));
      expect(SimklTracker.entry('shows', charmed, listed: true)!.at, t('2018-02-24T23:55:13Z'));
    });

    test('a show completed in one go: every episode filled in, the furthest of a tie is where it is', () {
      final r = SimklTracker.entry('shows', gameOfThrones)!;
      expect(r.watched.keys.toSet(), {'S1E1', 'S1E2', 'S2E1'});
      expect((r.season, r.episode), (2, 1));
      expect(r.tmdb, 1399);
    });

    test('a show with only a count: its last episode watched', () {
      final r = SimklTracker.entry('shows', futurama)!;
      expect(r.status, 'hold');
      expect(r.watched, {'S8E2': t('2026-05-04T19:40:59Z')});
      expect((r.season, r.episode), (8, 2));
    });

    test('an anime with only a count: episodes 1 to it, straight through', () {
      final r = SimklTracker.entry('anime', cowboyBebop)!;
      expect(r.kind, MediaKind.anime);
      expect((r.anilist, r.mal), (1, 1));
      expect(r.watched.length, 26);
      expect(r.watched.keys.first, 'S0E1');
      expect(r.watched['S0E26'], t('2026-05-15T00:13:09Z'));
    });

    test("an anime's specials don't land on its episodes", () {
      final r = SimklTracker.entry('anime', {
        ...cowboyBebop,
        'seasons': [
          {
            'number': 0,
            'episodes': [
              {'number': 1, 'watched_at': '2026-05-01T00:00:00Z'},
            ],
          },
          {
            'number': 1,
            'episodes': [
              {'number': 2, 'watched_at': '2026-05-02T00:00:00Z'},
            ],
          },
        ],
      })!;
      expect(r.watched, {'S0E2': t('2026-05-02T00:00:00Z')});
    });

    test('films: completed is watched; dropped and planned are not', () {
      final done = SimklTracker.entry('movies', godfather)!;
      expect(done.watched, {WatchProgress.film: t('1994-09-01T16:00:00Z')});
      expect(done.tmdb, 238);
      final dropped = SimklTracker.entry('movies', pulpFiction)!;
      expect(dropped.watched, isEmpty);
      expect(dropped.at, t('2026-05-14T06:49:56Z'));
      final film = SimklTracker.entry('anime', {...cowboyBebop, 'anime_type': 'movie'})!;
      expect(film.watched.keys, [WatchProgress.film]);
    });

    test('planned with nothing watched: nothing to tick, kept for My List', () {
      final r = SimklTracker.entry('shows', charmed)!;
      expect(r.watched, isEmpty);
      expect(SimklTracker.listed, containsAll(['plantowatch', 'watching', 'hold']));
      expect(SimklTracker.listed, isNot(contains('completed')));
    });

    test('one per film or episode, for what changed since the last look', () {
      final items = SimklTracker.perItem(SimklTracker.entry('shows', gameOfThrones)!);
      expect([for (final i in items) (i.season, i.episode)], unorderedEquals([(1, 1), (1, 2), (2, 1)]));
      expect(items.every((i) => i.key == 'tv/1399'), isTrue);
      final film = SimklTracker.perItem(SimklTracker.entry('movies', godfather)!).single;
      expect((film.season, film.episode, film.key), (null, null, 'movie/238'));
    });
  });

  group('watched indicators from Simkl', () {
    setUp(() => WatchProgress.entries.value = const []);

    final got = Media.fromJson({'id': 1399, 'name': 'Game of Thrones', 'first_air_date': '2011-04-17'}, tv: true);
    final godfatherHere = Media.fromJson({'id': 238, 'title': 'The Godfather', 'release_date': '1972-03-14'}, tv: false);

    test("every episode and film from the library is ticked, and then there's nothing more to bring", () {
      final show = SimklTracker.entry('shows', gameOfThrones)!, film = SimklTracker.entry('movies', godfather)!;
      expect(LibraryImport.adds(null, show.watched), isTrue);
      WatchProgress.applyWatched([
        (media: got, items: show.watched, runtime: 55),
        (media: godfatherHere, items: film.watched, runtime: 175),
      ]);
      for (final (s, e) in [(1, 1), (1, 2), (2, 1)]) {
        expect(WatchProgress.isSeen(got, season: s, episode: e), isTrue, reason: 'S${s}E$e');
      }
      expect(WatchProgress.isSeen(got, season: 2, episode: 2), isFalse);
      expect(WatchProgress.isSeen(godfatherHere), isTrue);
      expect(LibraryImport.adds(WatchProgress.find(got), show.watched), isFalse);
      expect(LibraryImport.adds(WatchProgress.find(godfatherHere), film.watched), isFalse);
    });

    test('an episode marked unwatched here after the watch there stays unwatched', () {
      final show = SimklTracker.entry('shows', gameOfThrones)!;
      WatchProgress.applyWatched([(media: got, items: show.watched, runtime: 55)]);
      WatchProgress.markEpisodes(got, [(season: 1, number: 2, name: null, runtime: 55)], watched: false, at: DateTime.utc(2026, 6));
      expect(LibraryImport.adds(WatchProgress.find(got), show.watched), isFalse);
      WatchProgress.applyWatched([(media: got, items: show.watched, runtime: 55)]);
      expect(WatchProgress.isSeen(got, season: 1, episode: 2), isFalse);
    });
  });

  group('when a watch here counts on the services', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AppSettings.traktScrobble.value = true;
      TrackerHub.states.value = {
        TrackerId.anilist: const TrackerState(),
        TrackerId.simkl: const TrackerState(),
        TrackerId.trakt: const TrackerState(configured: true, connected: true),
      };
    });

    test('played through to the credits (85%): counted, though short of VyseTV\'s own 95%', () {
      final owner = Object(), ref = filmRef(9001);
      play(owner, ref, 0, .79);
      expect(queuedAsWatched(ref), isFalse);
      play(owner, ref, .79, .85);
      expect(queuedAsWatched(ref), isTrue);
      TrackerHub.playerClosed(owner);
    });

    test('stopped before 80%: not counted', () {
      final owner = Object(), ref = filmRef(9002);
      play(owner, ref, 0, .78);
      TrackerHub.playerClosed(owner);
      expect(queuedAsWatched(ref), isFalse);
    });

    test('a jump to the end to see how it finishes: not counted', () {
      final owner = Object(), ref = filmRef(9003);
      play(owner, ref, 0, .1);
      play(owner, ref, .9, .93);
      expect(queuedAsWatched(ref), isFalse);
      TrackerHub.playerClosed(owner);
    });

    test('carrying on with a watch counted before: not counted a second time', () {
      final ref = filmRef(9004), first = Object();
      play(first, ref, 0, .85);
      TrackerHub.playerClosed(first);
      Outbox.remove(Outbox.find(TrackerId.trakt, 'watched', ref.itemKey)!);
      final second = Object();
      play(second, ref, .85, 1);
      expect(queuedAsWatched(ref), isFalse);
      TrackerHub.playerClosed(second);
    });

    test('watched from the start again: counted again', () {
      final ref = filmRef(9006), first = Object();
      play(first, ref, 0, .9);
      TrackerHub.playerClosed(first);
      Outbox.remove(Outbox.find(TrackerId.trakt, 'watched', ref.itemKey)!);
      final again = Object();
      play(again, ref, 0, .9);
      expect(queuedAsWatched(ref), isTrue);
      TrackerHub.playerClosed(again);
    });

    test('opened past 80% with nothing counted here (watched that far on another device): counted at the end', () {
      final owner = Object(), ref = filmRef(9007);
      play(owner, ref, .85, .93);
      expect(queuedAsWatched(ref), isFalse);
      play(owner, ref, .93, .96);
      expect(queuedAsWatched(ref), isTrue);
      TrackerHub.playerClosed(owner);
    });

    test('a look at the end of something finished: nothing', () {
      final owner = Object(), ref = filmRef(9008);
      play(owner, ref, .96, 1);
      expect(queuedAsWatched(ref), isFalse);
      TrackerHub.playerClosed(owner);
    });

    test('resumed part-way and played on past 80%: counted', () {
      final owner = Object(), ref = filmRef(9005);
      play(owner, ref, .6, .82);
      expect(queuedAsWatched(ref), isTrue);
      TrackerHub.playerClosed(owner);
    });
  });

  group('an addon title known by its IMDb id', () {
    final addon = Media(id: Media.addonNumber('tt0110912'), title: 'Pulp Fiction', isTv: false, year: '1994', addonId: 'tt0110912', addonType: 'movie');
    final kitsu = Media(id: Media.addonNumber('kitsu:1'), title: 'Something', isTv: true, addonId: 'kitsu:1', addonType: 'series');

    test('reaches the services by that id, before it is matched to TMDB', () {
      expect(MediaRef.known(addon), isTrue);
      final ref = MediaRef.playing(addon)!;
      expect((ref.tmdb, ref.imdb, ref.key), (null, 'tt0110912', 'meta/tt0110912'));
      final back = MediaRef.fromJson(ref.toJson())!;
      expect((back.imdb, back.tmdb), ('tt0110912', null));
      expect(MediaRef.whole(addon).imdb, 'tt0110912');
    });

    test('matched to TMDB: both ids', () {
      final ref = MediaRef.playing(addon.withTmdb(680))!;
      expect((ref.tmdb, ref.imdb), (680, 'tt0110912'));
    });

    test('an addon title with neither id stays unknown', () {
      expect(MediaRef.known(kitsu), isFalse);
      expect(MediaRef.playing(kitsu, season: 1, episode: 1), isNull);
    });
  });
}
