import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/manga/plugin_comics.dart';
import 'package:vyse_tv/data/novel/novel_plugins.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart' show sdkUA;
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/data/sources/plugins/plugin_catalogs.dart';

const _host = 'examples.vyse.test';
final _published = Platform.environment['VYSE_EXAMPLES_BASE'];
String _url(String path) => _published != null ? '$_published$path' : 'http://$_host/$path';

Directory? _examplesDir() {
  final d = Directory(Platform.environment['VYSE_EXAMPLES_DIR'] ?? '../vyse-extensions/examples');
  return d.existsSync() ? d : null;
}

bool _engineHere() {
  try {
    if (Platform.isWindows) {
      DynamicLibrary.open('quickjs_c_bridge.dll');
    } else if (Platform.isLinux) {
      DynamicLibrary.open(Platform.environment['LIBQUICKJSC_TEST_PATH'] ?? 'libquickjs_c_bridge_plugin.so');
    } else {
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

class _ToExamples extends HttpOverrides {
  _ToExamples(this.port);
  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = (uri) => uri.host == _host ? 'PROXY 127.0.0.1:$port' : 'DIRECT';
}

final _served = <String>[];

Future<void> _serve(Directory root, HttpRequest rq) async {
  final segments = rq.uri.pathSegments;
  _served.add(rq.uri.path);
  final f = File([root.path, ...segments].join(Platform.pathSeparator));
  if (segments.contains('..') || !f.existsSync()) {
    rq.response.statusCode = HttpStatus.notFound;
  } else {
    rq.response.headers.contentType = f.path.endsWith('.json') ? ContentType.json : ContentType('application', 'javascript', charset: 'utf-8');
    await rq.response.addStream(f.openRead());
  }
  await rq.response.close();
}

Future<(int, String)> _probe(String url) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final rq = await c.getUrl(Uri.parse(url));
    rq.headers
      ..set(HttpHeaders.rangeHeader, 'bytes=0-2047')
      ..set(HttpHeaders.userAgentHeader, sdkUA);
    final rs = await rq.close().timeout(const Duration(seconds: 40));
    final type = rs.headers.contentType?.mimeType ?? '';
    await rs.listen((_) {}).cancel();
    return (rs.statusCode, type);
  } finally {
    c.close(force: true);
  }
}

Future<void> _expectPlayable(String url, {String kind = 'video/'}) async {
  final (status, type) = await _probe(url);
  expect(status, anyOf(200, 206), reason: url);
  expect(type, anyOf(startsWith(kind), 'application/octet-stream', 'binary/octet-stream'), reason: '$url is $type');
}

Map<String, Object?> _filmQuery({required int tmdb, required String imdb, required String title, required int year}) => {
  'tmdbId': tmdb,
  'imdbId': imdb,
  'type': 'movie',
  'isTv': false,
  'isShorts': false,
  'title': title,
  'originalTitle': title,
  'titles': [title],
  'isAnime': false,
  'year': year,
  'season': null,
  'episode': null,
};

String _log() => PluginLog.lines.value.join('\n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = _examplesDir();
  final engine = _engineHere();
  final live = Platform.environment['VYSE_EXAMPLES_LIVE'] != null;
  final noExamples = dir == null ? 'the guide\'s examples are not at ../vyse-extensions/examples (or VYSE_EXAMPLES_DIR)' : null;
  final Object noEngine = noExamples ?? (engine ? false : 'needs the engine library from a build of the app (see the top of this file)');
  final Object notLive = noEngine != false ? noEngine : (live ? false : 'set VYSE_EXAMPLES_LIVE (asks the real sites)');
  HttpServer? server;

  setUpAll(() async {
    if (dir == null) return;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server!.listen((rq) => _serve(dir, rq));
    HttpOverrides.global = _ToExamples(server!.port);
    PluginRepos.debugDir = Directory.systemTemp.createTempSync('vyse_examples_');
  });

  tearDownAll(() async {
    await server?.close(force: true);
  });

  setUp(() {
    MetaAddons.debugReset();
    PluginCatalogs.debugReset();
    PluginComics.debugReset();
  });

  String read(String path) => File('${dir!.path}/$path').readAsStringSync();


  group('lists', () {
    test('every JSON file of the examples is valid JSON', () {
      final files = dir!.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.json')).toList();
      expect(files.length, greaterThan(30));
      for (final f in files) {
        expect(() => jsonDecode(f.readAsStringSync()), returnsNormally, reason: f.path);
      }
    });

    test('repo.json: one stream plugin in VyseTV\'s own format', () {
      final text = read('repo-json/repo.json');
      expect(isPluginRepo(jsonDecode(text)), isTrue);
      final r = parseRepoFile(text, _url('repo-json/repo.json'));
      expect(r.name, 'Wikimedia Commons Films (example)');
      final p = r.plugins.single;
      expect((p.id, p.scraper, p.vega, p.comic, p.novel, p.isAdult), ('commons-films', false, false, false, false, false));
      expect(p.types, ['movie']);
      expect(p.url, _url('repo-json/plugins/commons-films.js'));
    });

    test('scraper list: a stream scraper with three catalogs and details', () {
      final text = read('scraper-list/manifest.json');
      expect(isPluginRepo(jsonDecode(text)), isTrue);
      final r = parseRepoFile(text, _url('scraper-list/manifest.json'));
      final p = r.plugins.single;
      expect((p.id, p.scraper, p.comic, p.novel, p.details, p.note), ('archive-films', true, false, false, true, 'EN'));
      expect(p.types, ['movie']);
      expect(p.url, _url('scraper-list/providers/archive-films.js'));
      expect([for (final c in p.catalogs) (c.id, c.kind, c.search, c.searchOnly)], [
        ('noir', 'movie', false, false),
        ('silent', 'movie', false, false),
        ('search', 'movie', true, true),
      ]);
      final a = Addon.ofPlugins(PluginRepoInfo(url: _url('scraper-list/manifest.json'), name: r.name, plugins: r.plugins));
      expect((a.plugins, a.streams, a.meta, a.isAdult), (true, true, true, false));
      expect(a.streamTypes, ['movie']);
      expect([for (final c in a.catalogs) c.id], ['archive-films/noir', 'archive-films/silent', 'archive-films/search']);
    });

    test('comic plugin: a scraper that says "comic", for the Manga section only', () {
      final text = read('comic-plugin/manifest.json');
      final r = parseRepoFile(text, _url('comic-plugin/manifest.json'));
      final p = r.plugins.single;
      expect((p.id, p.scraper, p.comic, p.details), ('xkcd', true, true, true));
      expect([for (final c in p.catalogs) (c.id, c.search, c.searchOnly)], [('latest', false, false), ('number', true, true)]);
      final a = Addon.ofPlugins(PluginRepoInfo(url: _url('comic-plugin/manifest.json'), name: r.name, plugins: r.plugins));
      expect(a.streams, isFalse, reason: 'never asked for a video');
      expect(a.catalogs, isEmpty, reason: 'its catalogs go to Manga, not Home');
    });

    test('novel plugin: a plugin list in the LNReader index shape', () {
      final text = read('novel-plugin/plugins.json');
      expect(isPluginRepo(jsonDecode(text)), isTrue);
      final r = parseRepoFile(text, _url('novel-plugin/plugins.json'));
      final p = r.plugins.single;
      expect((p.id, p.novel, p.comic, p.scraper, p.lang, p.site), ('gutenberg', true, false, false, 'English', 'https://www.gutenberg.org'));
      expect(p.url, _url('novel-plugin/plugins/gutenberg.js'));
      final a = Addon.ofPlugins(PluginRepoInfo(url: _url('novel-plugin/plugins.json'), name: r.name, plugins: r.plugins));
      expect((a.streams, a.catalogs.isEmpty), (false, true));
    });

    test('Vega provider list: one provider, its modules in dist/<value>', () {
      final text = read('vega-provider/manifest.json');
      expect(isPluginRepo(jsonDecode(text)), isTrue);
      final r = parseRepoFile(text, _url('vega-provider/manifest.json'));
      final p = r.plugins.single;
      expect((p.id, p.name, p.vega, p.comic), ('vega-nasa', 'NASA Videos', true, false));
      expect(p.url, _url('vega-provider/dist/nasa'));
    });

    test('scripts are well under the 512 KB a plugin may be', () {
      for (final f in dir!.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.js'))) {
        expect(f.lengthSync(), lessThan(64 * 1024), reason: f.path);
      }
    });
  }, skip: noExamples ?? false);


  group('static Stremio addon', () {
    late Addon addon;
    setUp(() {
      final url = _url('stremio-static/manifest.json');
      expect(isPluginRepo(jsonDecode(read('stremio-static/manifest.json'))), isFalse);
      addon = Addon.fromManifest(url, jsonDecode(read('stremio-static/manifest.json')) as Map<String, dynamic>);
      Addons.list.value = [addon];
    });

    test('its manifest: catalogs, details and streams for its own ids', () {
      expect((addon.streams, addon.meta, addon.subtitles, addon.configurable, addon.needsSetup, addon.isAdult), (true, true, false, false, false, false));
      expect(addon.streamPrefixes, ['pdfilm-']);
      expect(addon.metaPrefixes, ['pdfilm-']);
      expect(addon.streamTypes, ['movie', 'series']);
      expect([for (final c in addon.catalogs) (c.type, c.id, c.genres.length, c.genreRequired, c.search, c.skip)], [
        ('movie', 'pdfilms', 4, false, false, false),
        ('series', 'pdshorts', 0, false, false, false),
      ]);
      expect(addon.catalogs.every((c) => c.board), isTrue, reason: 'both can be rows on Home');
    });

    test('its films: catalog, a genre, details and streams', () async {
      final films = addon.catalogs.first;
      final all = await MetaAddons.page(addon, films);
      expect(all.map((m) => m.title), contains('His Girl Friday'));
      expect(all, hasLength(7));
      final noir = await MetaAddons.page(addon, films, genre: 'Noir');
      expect(noir.map((m) => m.title).toSet(), {'Detour', 'Scarlet Street', 'The Stranger'});
      for (final m in all) {
        final x = await MetaAddons.meta(m);
        expect(x.details.media.title, m.title);
        expect(x.imdb, startsWith('tt'), reason: m.title);
        expect(x.from.manifestUrl, addon.manifestUrl);
        final got = await Addons.streams(addon, await MetaAddons.target(m));
        expect(got!.streams, isNotEmpty, reason: m.title);
        for (final s in got.streams) {
          expect((s.playable, s.url.startsWith('https://archive.org/download/')), (true, true), reason: s.url);
        }
      }
    });

    test('its series: six episodes, each with its stream', () async {
      final shows = await MetaAddons.page(addon, addon.catalogs.last);
      final show = shows.single;
      expect(show.isTv, isTrue);
      final x = await MetaAddons.meta(show);
      expect(x.videos, hasLength(6));
      expect(x.details.seasons.single.number, 1);
      for (final v in x.videos) {
        final got = await Addons.streams(addon, await MetaAddons.target(show, season: v.season, episode: v.episode));
        expect(got!.streams.single.bingeGroup, 'pdfilm-chaplin-1916-240p', reason: v.name);
      }
    });

    test('every link in it plays', () async {
      final links = [
        for (final f in Directory('${dir!.path}/stremio-static/stream').listSync(recursive: true).whereType<File>())
          for (final s in (jsonDecode(f.readAsStringSync())['streams'] as List)) (s as Map)['url'] as String,
      ];
      expect(links, hasLength(18));
      for (final l in links) {
        await _expectPlayable(l);
      }
    }, timeout: const Timeout(Duration(minutes: 5)), skip: noExamples ?? (live ? false : 'set VYSE_EXAMPLES_LIVE (asks the real sites)'));
  }, skip: noExamples ?? false);


  group('installed', () {
    test('every repository installs from its link, scripts downloaded and put together', () async {
      for (final (list, ids) in const [
        ('repo-json/repo.json', ['commons-films']),
        ('scraper-list/manifest.json', ['archive-films']),
        ('comic-plugin/manifest.json', ['xkcd']),
        ('novel-plugin/plugins.json', ['gutenberg']),
        ('vega-provider/manifest.json', ['vega-nasa']),
      ]) {
        final info = await PluginRepos.install(_url(list));
        expect([for (final p in info.plugins) p.id], ids, reason: list);
      }
      if (_published == null) expect(_served, isNot(contains('/novel-plugin/plugins/gutenberg.js')));
      if (_published == null) expect(_served, containsAll(['/vega-provider/dist/nasa/posts.js', '/vega-provider/dist/nasa/meta.js', '/vega-provider/dist/nasa/stream.js', '/vega-provider/dist/nasa/catalog.js']));
    });

    test('the Vega provider\'s catalogs are read at install', () async {
      final p = (await PluginRepos.install(_url('vega-provider/manifest.json'))).plugins.single;
      expect(p.details, isTrue);
      expect([for (final c in p.catalogs) c.name], ['Apollo program', 'Mars exploration', 'Hubble Space Telescope', 'International Space Station', 'Genres', 'Search']);
      expect(p.catalogs.firstWhere((c) => c.id == 'genre').genres, ['Earth', 'Moon', 'Sun']);
      final info = await PluginRepos.install(_url('vega-provider/manifest.json'));
      expect(Addon.ofPlugins(info).catalogs, isEmpty);
      expect(Addon.ofPlugins(info, browse: ['vega-nasa']).catalogs, hasLength(6));
    });

    test('the novel plugin answers __novelInfo with its filter (no network needed)', () async {
      final url = _url('novel-plugin/plugins.json');
      final info = await PluginRepos.install(url);
      Addons.list.value = [Addon.ofPlugins(info)];
      final sources = await NovelPlugins.sources();
      expect([for (final s in sources) (s.pluginId, s.name, s.lang)], [('gutenberg', 'Project Gutenberg', 'English')]);
      final r = await PluginRepos.ask(url, 'gutenberg', '__novelInfo', const {});
      expect(r, isA<Map>(), reason: _log());
      expect(((r as Map)['id'], r['name'], r['site'], r['hasFilters']), ('gutenberg', 'Project Gutenberg', 'https://www.gutenberg.org', true));
      final fields = await NovelPlugins.filters(sources.single);
      expect([for (final f in fields) (f.key, f.type, f.defaultValue, f.options.length)], [('language', 'Picker', 'en', 6)]);
      if (_published == null) expect(_served, contains('/novel-plugin/plugins/gutenberg.js'));
    });
  }, skip: noEngine);


  group('live', () {
    test('repo.json plugin: Wikimedia Commons has Night of the Living Dead', () async {
      final url = _url('repo-json/repo.json');
      await PluginRepos.install(url);
      final hits = await PluginRepos.find(url, _filmQuery(tmdb: 10331, imdb: 'tt0063350', title: 'Night of the Living Dead', year: 1968));
      expect(hits, isNotEmpty, reason: _log());
      // ignore: avoid_print
      print('Commons: ${[for (final h in hits) '${h.stream.quality} ${h.stream.url.split('/').last}'].join(', ')}');
      expect(hits.first.stream.url, startsWith('https://upload.wikimedia.org/'));
      await _expectPlayable(hits.first.stream.url);
      final none = await PluginRepos.find(url, _filmQuery(tmdb: 872585, imdb: 'tt15398776', title: 'Oppenheimer', year: 2023));
      expect(none, isEmpty, reason: _log());
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('scraper list: streams for a TMDB film, catalogs, paging, search, details, its own titles', () async {
      final url = _url('scraper-list/manifest.json');
      final info = await PluginRepos.install(url);
      final hits = await PluginRepos.find(url, _filmQuery(tmdb: 3085, imdb: 'tt0032599', title: 'His Girl Friday', year: 1940));
      expect(hits, isNotEmpty, reason: _log());
      expect(hits.first.stream.url, startsWith('https://archive.org/download/'));
      await _expectPlayable(hits.first.stream.url);

      final a = Addon.ofPlugins(info);
      Addons.list.value = [a];
      final noir = a.catalogs.firstWhere((c) => c.id.endsWith('/noir'));
      final page1 = await MetaAddons.page(a, noir);
      expect(page1, hasLength(24), reason: _log());
      final page2 = await MetaAddons.page(a, noir, skip: page1.length);
      expect(page2, isNotEmpty, reason: _log());
      expect(page2.map((m) => m.key).toSet().intersection(page1.map((m) => m.key).toSet()), isEmpty, reason: 'the next page, not the first again');
      final found = await MetaAddons.page(a, a.catalogs.firstWhere((c) => c.searchOnly), search: 'Detour');
      expect(found.map((m) => m.title), contains('Detour'), reason: _log());

      final m = page1.first;
      final x = await MetaAddons.meta(m);
      expect(x.details.media.overview, isNotEmpty, reason: _log());
      final got = await Addons.streams(a, await MetaAddons.target(m));
      expect(got!.streams, isNotEmpty, reason: _log());
      // ignore: avoid_print
      print('Archive: ${m.title}: ${[for (final s in got.streams) s.url.split('/').last].join(', ')}');
      await _expectPlayable(got.streams.first.url);
    }, timeout: const Timeout(Duration(minutes: 4)));

    test('comic plugin: shelves, a series\' chapters, a chapter\'s page, search by number', () async {
      final url = _url('comic-plugin/manifest.json');
      Addons.list.value = [Addon.ofPlugins(await PluginRepos.install(url))];
      final s = (await PluginComics.sources()).single;
      expect((s.shelves.length, s.search?.id), (1, 'number'));
      final shelf = await PluginComics.page(s, s.shelves.first);
      expect(shelf, hasLength(12), reason: _log());
      final more = await PluginComics.page(s, s.shelves.first, page: 2);
      expect(more, hasLength(12), reason: _log());
      expect(more.first.title, isNot(shelf.first.title));
      final series = await PluginComics.series(shelf[1]);
      expect(series.chapters, hasLength(10), reason: _log());
      final pages = await PluginComics.pages(series.chapters.first);
      expect(pages, hasLength(1), reason: _log());
      expect(pages.single, startsWith('https://imgs.xkcd.com/'));
      await _expectPlayable(pages.single, kind: 'image/');
      final byNumber = await PluginComics.page(s, s.search!, search: '327');
      expect(byNumber.single.title, 'xkcd 321-330', reason: _log());
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('novel plugin: popular, latest, another language, search, a book\'s chapters, a chapter', () async {
      final url = _url('novel-plugin/plugins.json');
      Addons.list.value = [Addon.ofPlugins(await PluginRepos.install(url))];
      final s = (await NovelPlugins.sources()).single;
      final popular = await NovelPlugins.popular(s);
      expect(popular, hasLength(25), reason: _log());
      final second = await NovelPlugins.popular(s, page: 2);
      expect(second.first.title, isNot(popular.first.title));
      expect(await NovelPlugins.popular(s, latest: true), isNotEmpty, reason: _log());
      final french = await NovelPlugins.popular(s, filters: {'language': {'type': 'Picker', 'value': 'fr'}});
      expect(french.where((n) => n.title.contains('(French)')), isNotEmpty, reason: _log());
      final found = await NovelPlugins.search(s, 'frankenstein');
      expect(found, isNotEmpty, reason: _log());
      final book = found.firstWhere((n) => n.path == 'ebooks/84');
      final d = await NovelPlugins.details(s, book);
      expect(d.chapters, hasLength(28), reason: _log());
      final html = await NovelPlugins.chapterHtml(s, d.chapters[4]);
      expect(html, startsWith('<h2>Chapter 1</h2>'), reason: _log());
      expect(html, contains('<p>'));
    }, timeout: const Timeout(Duration(minutes: 4)));

    test('Vega provider: a catalog, a genre, search, details and streams of its own titles', () async {
      final url = _url('vega-provider/manifest.json');
      final a = Addon.ofPlugins(await PluginRepos.install(url), browse: ['vega-nasa']);
      Addons.list.value = [a];
      final apollo = await MetaAddons.page(a, a.catalogs.first);
      expect(apollo, isNotEmpty, reason: _log());
      final genre = a.catalogs.firstWhere((c) => c.genreRequired);
      expect(await MetaAddons.page(a, genre, genre: 'Moon'), isNotEmpty, reason: _log());
      expect(await MetaAddons.page(a, a.catalogs.firstWhere((c) => c.searchOnly), search: 'hubble'), isNotEmpty, reason: _log());
      final m = apollo.first;
      final x = await MetaAddons.meta(m);
      expect(x.details.media.title, isNotEmpty, reason: _log());
      final got = await Addons.streams(a, await MetaAddons.target(m));
      expect(got!.streams, isNotEmpty, reason: _log());
      // ignore: avoid_print
      print('NASA: ${m.title}: ${[for (final s in got.streams) s.description.replaceAll('\n', ' ')].join(' | ')}');
      expect(got.streams.first.url, startsWith('https://images-assets.nasa.gov/'));
      await _expectPlayable(got.streams.first.url);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }, skip: notLive);
}
