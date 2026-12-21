import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/franchise.dart';
import 'package:vyse_tv/data/catalog/random_episode.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/catalog/unreleased.dart';

Map<String, dynamic> _film(int id, String title, String date, {List<int> genres = const [27, 53], int votes = 900}) => {
  'id': id,
  'title': title,
  'release_date': date,
  'poster_path': '/p$id.jpg',
  'genre_ids': genres,
  'vote_count': votes,
  'vote_average': 6.5,
};

Media _media(Map<String, dynamic> j) => Media.fromJson(j, tv: false);

final _friday = {
  'id': 9735,
  'name': 'Friday the 13th Collection',
  'parts': [
    _film(4488, 'Friday the 13th', '1980-05-09'),
    _film(13207, 'Friday the 13th', '2009-02-13'),
    _film(9725, 'Friday the 13th Part 2', '1981-04-30'),
    _film(10283, 'Jason Goes to Hell: The Final Friday', '1993-08-13'),
    _film(9728, 'Friday the 13th Part III', '1982-08-13'),
    _film(10225, 'Friday the 13th: The Final Chapter', '1984-04-13'),
    _film(10281, 'Friday the 13th: A New Beginning', '1985-03-22'),
    _film(10282, 'Friday the 13th Part VI: Jason Lives', '1986-08-01'),
    _film(10285, 'Friday the 13th Part VII: The New Blood', '1988-05-13'),
    _film(10283 + 100, 'Friday the 13th Part VIII: Jason Takes Manhattan', '1989-07-28'),
    _film(11470, 'Jason X', '2001-07-24'),
    _film(99999, 'Untitled Friday the 13th Film', ''),
  ],
};

final _jasonSearch = [
  _media(_film(6466, 'Freddy vs. Jason', '2003-08-15', genres: [27, 53, 14], votes: 3400)),
  _media(_film(70001, 'Jason Bourne', '2016-07-27', genres: [28, 53], votes: 9000)),
  _media(_film(70002, 'Jason vs. Leatherface', '2019-10-31', genres: [27], votes: 12)),
  _media(_film(70003, 'Jason vs. the Robots', '2015-01-01', genres: [16, 27], votes: 800)),
  _media(_film(70004, 'Jason vs. Jason', '2010-01-01', genres: [35], votes: 800)),
];

FranchiseSource _source({
  Map<int, Map<String, dynamic>> collections = const {},
  Map<String, List<Map<String, dynamic>>> collectionSearch = const {},
  Map<String, List<Media>> movieSearch = const {},
  List<String>? asked,
}) => FranchiseSource(
  collection: (id) async {
    asked?.add('collection/$id');
    final c = collections[id];
    if (c == null) throw TmdbException('no collection $id');
    return c;
  },
  searchCollections: (q) async {
    asked?.add('search/collection $q');
    return collectionSearch[q] ?? const [];
  },
  searchMovies: (q) async {
    asked?.add('search/movie $q');
    return movieSearch[q] ?? const [];
  },
);

MediaDetails _details(int id, {Map<String, dynamic>? collection, bool tv = false}) => MediaDetails.fromJson(
  Media(id: id, title: 'Film $id', isTv: tv),
  {'id': id, 'title': 'Film $id', 'belongs_to_collection': ?collection},
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
  });

  group('Complete franchise', () {
    test('TMDB details give the collection a film belongs to (films only)', () {
      final d = _details(4488, collection: {'id': 9735, 'name': 'Friday the 13th Collection', 'poster_path': '/c.jpg'});
      expect(d.collection?.id, 9735);
      expect(d.collection?.name, 'Friday the 13th Collection');
      expect(_details(1).collection, isNull);
      expect(_details(2, tv: true, collection: {'id': 5, 'name': 'X'}).collection, isNull);
    });

    test('release order: earliest first, undated last, ties as listed', () {
      final order = Franchises.releaseOrder([
        _media(_film(3, 'C', '2001-01-01')),
        _media(_film(1, 'Undated A', '')),
        _media(_film(2, 'A', '1980-05-09')),
        _media(_film(4, 'Undated B', '')),
        _media(_film(5, 'B', '1981-04-30')),
        _media(_film(6, 'Coming', '2031-06-01')),
      ]);
      expect([for (final m in order) m.id], [2, 5, 3, 6, 1, 4]);
    });

    test('series names: the collection word and the cut in brackets go', () {
      expect(Franchises.baseName('Friday the 13th Collection'), 'Friday the 13th');
      expect(Franchises.baseName('Halloween (Rob Zombie) Collection'), 'Halloween');
      expect(Franchises.baseName('Planet of the Apes (Reboot) Collection'), 'Planet of the Apes');
      expect(Franchises.normalize('A Nightmare on Elm Street'), 'nightmare on elm street');
      expect(Franchises.normalize("Freddy's Dead: The Final Nightmare"), 'freddy dead the final nightmare');
    });

    test('the names a series keeps coming back to', () {
      final parts = [for (final p in _friday['parts'] as List) _media(p as Map<String, dynamic>)];
      expect(Franchises.recurringWords(parts, skip: {'friday', 'the', '13th'}), ['jason']);
      final elm = [
        for (final t in const [
          'A Nightmare on Elm Street', "A Nightmare on Elm Street Part 2: Freddy's Revenge", 'A Nightmare on Elm Street 3: Dream Warriors',
          'A Nightmare on Elm Street 4: The Dream Master', 'A Nightmare on Elm Street: The Dream Child', "Freddy's Dead: The Final Nightmare",
          "Wes Craven's New Nightmare",
        ])
          Media(id: t.length, title: t, isTv: false),
      ];
      expect(Franchises.recurringWords(elm, skip: {'nightmare', 'on', 'elm', 'street'}), ['dream', 'freddy']);
    });

    test('Friday the 13th: every film in release order, Freddy vs. Jason among them, nothing that only looks like a crossover', () async {
      final asked = <String>[];
      final f = await Franchises.resolve(9735, source: _source(
        collections: {9735: _friday},
        movieSearch: {'jason': _jasonSearch},
        asked: asked,
      ));
      expect(f, isNotNull);
      expect(f!.name, 'Friday the 13th');
      final titles = [for (final m in f.films) '${m.year ?? '-'} ${m.title}'];
      expect(titles, [
        '1980 Friday the 13th',
        '1981 Friday the 13th Part 2',
        '1982 Friday the 13th Part III',
        '1984 Friday the 13th: The Final Chapter',
        '1985 Friday the 13th: A New Beginning',
        '1986 Friday the 13th Part VI: Jason Lives',
        '1988 Friday the 13th Part VII: The New Blood',
        '1989 Friday the 13th Part VIII: Jason Takes Manhattan',
        '1993 Jason Goes to Hell: The Final Friday',
        '2001 Jason X',
        '2003 Freddy vs. Jason',
        '2009 Friday the 13th',
        '- Untitled Friday the 13th Film',
      ]);
      expect(f.crossovers, {'movie/6466'});
      expect(f.indexOf(Media(id: 4488, title: '', isTv: false)), 0);
      expect(asked, ['collection/9735', 'search/collection Friday the 13th', 'search/movie Friday the 13th', 'search/movie jason']);
    });

    test('Halloween: the other cut of the series comes in, a same-named but different series does not', () async {
      final f = await Franchises.resolve(91361, source: _source(
        collections: {
          91361: {
            'id': 91361,
            'name': 'Halloween Collection',
            'parts': [_film(948, 'Halloween', '1978-10-25'), _film(10676, 'Halloween II', '1981-10-30')],
          },
          126209: {
            'id': 126209,
            'name': 'Halloween (Rob Zombie) Collection',
            'parts': [_film(2082, 'Halloween', '2007-08-31'), _film(24150, 'Halloween II', '2009-08-28')],
          },
        },
        collectionSearch: {
          'Halloween': [
            {'id': 91361, 'name': 'Halloween Collection'},
            {'id': 126209, 'name': 'Halloween (Rob Zombie) Collection'},
            {'id': 5555, 'name': 'Halloweentown Collection'},
          ],
        },
      ));
      expect([for (final m in f!.films) '${m.year} ${m.title}'], ['1978 Halloween', '1981 Halloween II', '2007 Halloween', '2009 Halloween II']);
      expect(f.crossovers, isEmpty);
    });

    test('a film in no collection, a show, or a series of one: no franchise; a failed lookup is asked again', () async {
      expect(await Franchises.of(_details(1)), isNull);
      expect(await Franchises.of(_details(2, tv: true, collection: {'id': 1, 'name': 'X'})), isNull);
      final lone = _source(collections: {
        77: {'id': 77, 'name': 'Lone Collection', 'parts': [_film(1, 'Lone', '2001-01-01')]},
      });
      expect(await Franchises.of(_details(1, collection: {'id': 77, 'name': 'Lone Collection'}), source: lone), isNull);

      var calls = 0;
      final flaky = FranchiseSource(
        collection: (id) async {
          if (calls++ == 0) throw TmdbException('offline');
          return {'id': 78, 'name': 'Pair Collection', 'parts': [_film(1, 'One', '2001-01-01'), _film(2, 'Two', '2003-01-01')]};
        },
        searchCollections: (_) async => const [],
        searchMovies: (_) async => const [],
      );
      final film = _details(1, collection: {'id': 78, 'name': 'Pair Collection'});
      await expectLater(Franchises.of(film, source: flaky), throwsA(isA<TmdbException>()));
      final again = await Franchises.of(film, source: flaky);
      expect(again?.films.length, 2, reason: 'the failure was not kept');
    });
  });

  group('Unreleased titles', () {
    final now = DateTime(2026, 12, 4);
    Media m(String date, {bool tv = false, bool addon = false, bool anime = false}) =>
        Media(id: 1, title: 't', isTv: tv, date: date, addonId: addon ? 'tt1' : null, anime: anime);

    test('what counts as not out yet', () {
      expect(Unreleased.notOut(m('2026-12-04'), now: now), isFalse, reason: 'out today');
      expect(Unreleased.notOut(m('2026-12-05'), now: now), isTrue);
      expect(Unreleased.notOut(m('1999-01-01'), now: now), isFalse);
      expect(Unreleased.notOut(m(''), now: now), isTrue, reason: 'a TMDB film with no date');
      expect(Unreleased.notOut(m('', tv: true), now: now), isTrue, reason: 'a TMDB show with no first air date');
      expect(Unreleased.notOut(m('2027-03-01', tv: true), now: now), isTrue);
      expect(Unreleased.notOut(m('', addon: true), now: now), isFalse, reason: "an addon's title often has no date");
      expect(Unreleased.notOut(m('2027', addon: true), now: now), isTrue, reason: 'a year to come');
      expect(Unreleased.notOut(m('2026', addon: true), now: now), isFalse);
      expect(Unreleased.notOut(m('', anime: true), now: now), isFalse);
    });

    test('each setting: browsing, search', () {
      final list = [m('2020-01-01'), m('2030-01-01'), m('')];
      int browsing(UnreleasedMode mode) => Unreleased.browsing(list, mode: mode, now: now).length;
      int searching(UnreleasedMode mode) => Unreleased.searching(list, mode: mode, now: now).length;
      expect((browsing(UnreleasedMode.browse), searching(UnreleasedMode.browse)), (1, 3), reason: 'the default: Search still finds them');
      expect((browsing(UnreleasedMode.everywhere), searching(UnreleasedMode.everywhere)), (1, 1));
      expect((browsing(UnreleasedMode.show), searching(UnreleasedMode.show)), (3, 3));
    });

    test('the setting: browse out of the box, read through Unreleased.mode', () {
      expect(AppSettings.unreleased.value, 'browse');
      expect(Unreleased.mode, UnreleasedMode.browse);
      AppSettings.unreleased.value = 'everywhere';
      addTearDown(() => AppSettings.unreleased.value = 'browse');
      expect(Unreleased.mode, UnreleasedMode.everywhere);
      AppSettings.unreleased.value = 'nonsense';
      expect(Unreleased.mode, UnreleasedMode.browse);
      expect(AppSettings.franchise.value, isTrue);
    });
  });

  group('Random episode', () {
    final seasons = [const Season(1, 'Season 1', 10, '2020', null), const Season(2, 'Season 2', 10, '2021', null), const Season(3, 'Season 3', 10, '2022', null)];
    Future<List<(int, bool)>> episodes(int s) async => [for (var e = 1; e <= 10; e++) (e, s < 3 || e <= 2)];

    test('only episodes that are out, every one about as likely', () async {
      final rng = math.Random(7);
      final hits = <String, int>{};
      for (var i = 0; i < 4000; i++) {
        final pick = await randomEpisode<(int, bool)>(seasons, episodes, (e) => e.$2, random: rng);
        expect(pick, isNotNull);
        final (season, (number, out)) = pick!;
        expect(out, isTrue);
        hits['${season.number}x$number'] = (hits['${season.number}x$number'] ?? 0) + 1;
      }
      expect(hits.keys.where((k) => k.startsWith('3x')).toSet(), {'3x1', '3x2'});
      expect(hits.length, 22, reason: 'every episode out came up');
      final s1 = [for (final e in hits.entries) if (e.key.startsWith('1x')) e.value].fold<int>(0, (a, b) => a + b);
      expect(s1, inInclusiveRange(1650, 1990), reason: 'ten of the 22 episodes out are in season 1: about 45 %, not a third');
      final s3 = (hits['3x1'] ?? 0) + (hits['3x2'] ?? 0);
      expect(s3, inInclusiveRange(250, 480), reason: 'the airing season gets its two episodes\' share (about 9 %), not a third');
    });

    test('a season with nothing out is passed over; none at all gives nothing', () async {
      final pick = await randomEpisode<(int, bool)>(
        [const Season(1, 'Season 1', 8, null, null), const Season(2, 'Season 2', 30, null, null)],
        (s) async => [for (var e = 1; e <= (s == 1 ? 8 : 30); e++) (e, s == 1)],
        (e) => e.$2,
        random: math.Random(1),
      );
      expect(pick?.$1.number, 1);
      expect(await randomEpisode<(int, bool)>(seasons, (s) async => [(1, false)], (e) => e.$2), isNull);
      expect(await randomEpisode<(int, bool)>(const [], episodes, (e) => e.$2), isNull);
    });
  });
}
