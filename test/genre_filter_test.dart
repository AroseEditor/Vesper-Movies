import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';

Map<String, dynamic> _anime(int id, List<String> genres, {int popularity = 0}) => {
      'id': id,
      'title': {'romaji': 'Title $id'},
      'genres': genres,
      'popularity': popularity,
    };

Map<String, dynamic> _page(List<Map<String, dynamic>> media, {int total = 0, bool more = false}) => {
      'pageInfo': {'total': total, 'hasNextPage': more},
      'media': media,
    };

List<List<String>> _g(Set<String> or, Set<String> and, Set<String> not) => [[...or], [...and], [...not]];
List<Object> _asks(({List<String?> asks, bool check}) a) => [a.asks, a.check];
List<Object> _plan(({List<Set<String>> pages, bool check}) p) => [for (final s in p.pages) [...s]..sort(), p.check];

void main() {
  test('a chip goes off, any of, must have, not, off', () {
    var m = GenreMode.off;
    final seen = [m];
    for (var i = 0; i < 4; i++) {
      seen.add(m = m.next);
    }
    expect(seen, [GenreMode.off, GenreMode.or, GenreMode.and, GenreMode.not, GenreMode.off]);

    var q = const DiscoverQuery();
    q = q.cycleGenre('Action');
    expect(_g(q.genres, q.genresAnd, q.genresNot), [['Action'], [], []]);
    q = q.cycleGenre('Action');
    expect(_g(q.genres, q.genresAnd, q.genresNot), [[], ['Action'], []]);
    q = q.cycleGenre('Action');
    expect(_g(q.genres, q.genresAnd, q.genresNot), [[], [], ['Action']]);
    q = q.cycleGenre('Action');
    expect(q, const DiscoverQuery());

    var a = const AnimeQuery().cycleGenre('Sports').cycleGenre('Sports');
    expect(_g(a.genres, a.genresAnd, a.genresNot), [[], ['Sports'], []]);
    a = a.withGenre('Sports', GenreMode.off);
    expect(a.genresAnd, isEmpty);
  });

  group('TMDB', () {
    String? withGenres(DiscoverQuery q, {bool tv = false, int ask = 0}) => q.params(tv: tv, page: 1, ask: ask)['with_genres'];
    String? without(DiscoverQuery q, {bool tv = false}) => q.params(tv: tv, page: 1)['without_genres'];

    test('one genre picked is that genre, as before', () {
      const q = DiscoverQuery(genres: {'Action'});
      expect(withGenres(q), '28');
      expect(withGenres(q, tv: true), '10759');
      expect(without(q), isNull);
      expect(_asks(q.genreAsks(tv: false)), [['28'], false]);
    });

    test('any of is "|", must have is ",", not is without_genres', () {
      expect(withGenres(const DiscoverQuery(genres: {'Action', 'Comedy'})), '28|35');
      expect(withGenres(const DiscoverQuery(genresAnd: {'Action', 'Drama'})), '28,18');
      const not = DiscoverQuery(genresNot: {'Horror', 'Thriller'});
      expect(withGenres(not), isNull);
      expect(without(not), '27,53');
      expect(withGenres(const DiscoverQuery(genres: {'Comedy'}, genresAnd: {'Drama'})), '18,35');
    });

    test('several any-ofs beside must-haves: a request each, with the must-haves', () {
      const q = DiscoverQuery(genres: {'Action', 'Comedy'}, genresAnd: {'Drama'}, genresNot: {'Horror'});
      expect(_asks(q.genreAsks(tv: false)), [['18,28', '18,35'], false]);
      expect(withGenres(q, ask: 1), '18,35');
      expect(without(q), '27');
      expect(q.params(tv: false, page: 3, ask: 1)['page'], '3');
    });

    test('past six any-ofs beside a must-have, the must-have is asked and the any-ofs checked here', () {
      const or = {'Action', 'Comedy', 'Crime', 'Family', 'Fantasy', 'Mystery', 'Western'};
      const q = DiscoverQuery(genres: or, genresAnd: {'Drama'}, genresNot: {'Horror'});
      expect(_asks(q.genreAsks(tv: false)), [['18'], true]);
      expect(q.genresMatchOn([18, 35], tv: false), isTrue);
      expect(q.genresMatchOn([18], tv: false), isFalse, reason: 'none of the any-ofs');
      expect(q.genresMatchOn([28, 35], tv: false), isFalse, reason: 'not the must-have');
      expect(q.genresMatchOn([18, 28, 27], tv: false), isFalse, reason: 'an excluded genre');
    });

    test('TV shares ids: a must-have that is also an any-of answers it, and a wanted genre is never excluded', () {
      const q = DiscoverQuery(genres: {'Action', 'Comedy'}, genresAnd: {'Adventure'});
      expect(_asks(q.genreAsks(tv: true)), [['10759'], false]);
      expect(_asks(q.genreAsks(tv: false)), [['12,28', '12,35'], false]);
      const n = DiscoverQuery(genres: {'Action'}, genresNot: {'Adventure'});
      expect(without(n, tv: true), isNull);
      expect(without(n), '12');
    });

    test('which catalogues are asked', () {
      expect(const DiscoverQuery(genresAnd: {'Horror'}).sides, [false], reason: 'TV has no Horror');
      expect(const DiscoverQuery(genres: {'Horror'}).sides, [false]);
      expect(const DiscoverQuery(genres: {'Horror', 'Comedy'}).sides, [false, true], reason: 'TV has Comedy');
      expect(const DiscoverQuery(genresNot: {'Horror'}).sides, [false, true]);
      expect(const DiscoverQuery(genresAnd: {'Kids'}).sides, [true]);
    });

    test('switching to TV drops what TV has no genre for; words, counts and equality', () {
      const q = DiscoverQuery(genres: {'Comedy'}, genresAnd: {'Horror'}, genresNot: {'Romance', 'Crime'});
      final tv = q.copyWith(type: MediaType.tv).availableGenresOnly();
      expect(_g(tv.genres, tv.genresAnd, tv.genresNot), [['Comedy'], [], ['Crime']]);
      expect(q.activeFilters, 4);
      expect(q.genreSummary, 'Comedy, with Horror, without Romance or Crime');
      expect(const DiscoverQuery(genresAnd: {'Drama', 'War'}).genreSummary, 'Drama and War');
      expect(const DiscoverQuery(genresNot: {'Horror'}).genreSummary, 'Without Horror');
      expect(q, isNot(q.withGenre('Crime', GenreMode.and)));
      expect(q.withGenre('Crime', GenreMode.and).withGenre('Crime', GenreMode.not), q);
      expect(q.withGenre('Crime', GenreMode.and).withGenre('Crime', GenreMode.not).hashCode, q.hashCode);
      expect(q.hasGenres, isTrue);
      expect(q.cleared().hasGenres, isFalse);
    });
  });

  group('AniList', () {
    List<Object?> genreIn(AnimeQuery q, {Set<String> genreIn = const {}}) =>
        [for (final a in q.arguments(genreIn: genreIn)) if (a.$1 == 'genre_in') a.$3];

    test('one any-of and the must-haves are one genre_in (all of them); nots are genre_not_in', () {
      expect(_plan(const AnimeQuery().genrePlan), [[], false]);
      const q = AnimeQuery(genres: {'Sports'}, genresAnd: {'Comedy'}, genresNot: {'Ecchi'});
      expect(_plan(q.genrePlan), [['Comedy', 'Sports'], false]);
      final r = AniList.browseRequest(q, 2);
      expect(r.pages, 1);
      expect(r.query, contains(' Page(page: \$page, perPage: 30)'));
      expect(r.variables['page'], 2);
      final args = q.arguments(genreIn: q.genrePlan.pages.single);
      final i = args.indexWhere((a) => a.$1 == 'genre_in'), n = args.indexWhere((a) => a.$1 == 'genre_not_in');
      expect(r.query, contains('genre_in: \$a$i'));
      expect(r.variables['a$i'], ['Comedy', 'Sports']);
      expect(r.variables['a$n'], ['Ecchi']);
      expect(genreIn(const AnimeQuery()), isEmpty);
    });

    test('two to five any-ofs: a page each in one request, each with the must-haves', () {
      const q = AnimeQuery(genres: {'Sports', 'Horror'}, genresAnd: {'Comedy'}, genresNot: {'Ecchi'});
      expect(_plan(q.genrePlan), [['Comedy', 'Sports'], ['Comedy', 'Horror'], false]);
      final r = AniList.browseRequest(q, 1);
      expect(r.pages, 2, reason: 'AniList counts each page against its limit');
      expect(r.query, contains('p0: Page(page: \$page, perPage: 30)'));
      expect(r.query, contains('p1: Page(page: \$page, perPage: 30)'));
      expect(r.query, contains('genre_in: \$g0'));
      expect(r.query, contains('genre_in: \$g1'));
      expect(r.query, contains('\$g1: [String]'));
      expect(r.variables['g0'], ['Comedy', 'Sports']);
      expect(r.variables['g1'], ['Comedy', 'Horror']);
      expect(genreIn(q), isEmpty, reason: 'the shared arguments carry no genre_in of their own');
      expect(r.variables.values, anyElement(equals(['Ecchi'])));
    });

    test('the pages come back as one list: each title once, in the sort, the biggest total', () {
      const q = AnimeQuery(sort: AnimeSort.popular, genres: {'Sports', 'Horror'});
      final r = AniList.browseResults(q, {
        'p0': _page([_anime(1, ['Sports'], popularity: 50), _anime(3, ['Sports', 'Horror'], popularity: 10)], total: 40, more: false),
        'p1': _page([_anime(2, ['Horror'], popularity: 70), _anime(3, ['Sports', 'Horror'], popularity: 10)], total: 90, more: true),
      });
      expect([for (final a in r.items) a.id], [2, 1, 3]);
      expect(r.total, 90);
      expect(r.hasMore, isTrue);
      const t = AnimeQuery(genres: {'Sports', 'Horror'});
      expect([for (final a in t.merge([[Anime.fromJson(_anime(1, [])), Anime.fromJson(_anime(4, []))], [Anime.fromJson(_anime(2, []))]])) a.id], [1, 2, 4]);
    });

    test('past five any-ofs: the must-haves are asked, a bigger page, and the any-ofs checked here', () {
      const q = AnimeQuery(genres: {'Sports', 'Horror', 'Mecha', 'Music', 'Mystery', 'Romance'}, genresAnd: {'Comedy'});
      expect(_plan(q.genrePlan), [['Comedy'], true]);
      final req = AniList.browseRequest(q, 1);
      expect(req.query, contains('perPage: 50'));
      final r = AniList.browseResults(q, {
        'Page': _page([_anime(1, ['Comedy', 'Sports']), _anime(2, ['Comedy', 'Drama']), _anime(3, ['Comedy', 'Music'])], total: 300, more: true),
      });
      expect([for (final a in r.items) a.id], [1, 3]);
      expect(r.total, 200, reason: 'about as many of the rest pass as of the page');
    });

    test('matching, adult genres and counts', () {
      const q = AnimeQuery(genres: {'Sports', 'Horror'}, genresAnd: {'Comedy', 'Hentai'}, genresNot: {'Ecchi'});
      expect(q.matchesGenres(['Comedy', 'Hentai', 'Horror']), isTrue);
      expect(q.matchesGenres(['Comedy', 'Hentai']), isFalse);
      expect(q.matchesGenres(['Comedy', 'Hentai', 'Sports', 'Ecchi']), isFalse);
      expect(q.withoutAdult(const {}).genresAnd, {'Comedy'});
      expect(q.activeFilters, 5);
      expect(q.cleared().genresAnd, isEmpty);
    });
  });

  group('live', () {
    final live = Platform.environment['VYSE_LIVE_GENRES'] == '1';

    test('AniList: any of two genres, must have two, and not one', () async {
      final or = await AniList.browse(const AnimeQuery(sort: AnimeSort.popular, genres: {'Sports', 'Horror'}));
      expect(or.items, isNotEmpty);
      for (final a in or.items) {
        expect(a.genres.contains('Sports') || a.genres.contains('Horror'), isTrue, reason: '${a.title}: ${a.genres}');
      }
      expect(or.items.any((a) => a.genres.contains('Sports')) && or.items.any((a) => a.genres.contains('Horror')), isTrue);
      final and = await AniList.browse(const AnimeQuery(genresAnd: {'Sports', 'Comedy'}, genresNot: {'Drama'}));
      expect(and.items, isNotEmpty);
      for (final a in and.items) {
        expect(a.genres.toSet().containsAll({'Sports', 'Comedy'}) && !a.genres.contains('Drama'), isTrue, reason: '${a.title}: ${a.genres}');
      }
    }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));

    test('TMDB: any of beside a must-have, and nots', () async {
      const q = DiscoverQuery(type: MediaType.movie, genres: {'Horror', 'Thriller'}, genresAnd: {'Animation'}, genresNot: {'Comedy'});
      for (var ask = 0; ask < 2; ask++) {
        final json = await Tmdb.get('/discover/movie', q.params(tv: false, page: 1, ask: ask));
        final results = (json['results'] as List).cast<Map<String, dynamic>>();
        expect(results, isNotEmpty);
        for (final m in results) {
          final ids = (m['genre_ids'] as List).cast<int>();
          expect(q.genresMatchOn(ids, tv: false), isTrue, reason: '${m['title']}: $ids');
        }
      }
      final r = await fetchDiscover(q, 1);
      expect(r.items, isNotEmpty);
      expect(r.items.map((m) => m.key).toSet().length, r.items.length, reason: 'each title once');
    }, skip: !live, timeout: const Timeout(Duration(minutes: 2)));
  });
}
