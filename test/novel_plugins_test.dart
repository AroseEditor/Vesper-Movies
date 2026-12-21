import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/novel/novel_library.dart';
import 'package:vyse_tv/data/novel/novel_plugins.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';
import 'package:vyse_tv/models/novel/novel.dart';
import 'package:vyse_tv/screens/novel/novels_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parseRepoFile recognizes LNReader v3 JSON index and skips Kotlin APK rows', () {
    final jsonText = jsonEncode([
      {
        'id': 'demo-novel',
        'name': 'Demo Novel',
        'site': 'https://example.com',
        'lang': 'English',
        'version': '1.0.5',
        'url': 'plugins/en/demo-novel.js',
        'iconUrl': 'icons/en/demo-novel.png',
      },
      {
        'id': 'legacy-apk-row',
        'name': 'Legacy APK Novel',
        'site': 'https://example.org',
        'lang': 'English',
        'version': '1.0.0',
        'url': 'https://example.org/legacy.apk',
        'isNovel': true,
        'pkg': 'eu.kanade.tachiyomi.novel.example',
      },
    ]);

    expect(isPluginRepo(jsonDecode(jsonText)), isTrue);
    final parsed = parseRepoFile(jsonText, 'https://example.com/plugins/v3.0.0/.dist/plugins.min.json');
    expect(parsed.plugins.length, 1);
    final p = parsed.plugins.first;
    expect(p.id, 'demo-novel');
    expect(p.novel, isTrue);
    expect(p.lang, 'English');
    expect(p.site, 'https://example.com');
    expect(p.url, 'https://example.com/plugins/v3.0.0/.dist/plugins/en/demo-novel.js');
    expect(p.iconUrl, 'https://example.com/plugins/v3.0.0/.dist/icons/en/demo-novel.png');
  });

  test('parseRepoFile parses repo.json with novel type entry', () {
    final repoJson = jsonEncode({
      'name': 'Custom Hub',
      'plugins': [
        {
          'id': 'my-novel',
          'name': 'My Novel Site',
          'url': 'scripts/my_novel.js',
          'version': '2.1.0',
          'types': ['novel'],
          'lang': 'Japanese',
          'site': 'https://syosetu.example',
        },
      ],
    });

    final parsed = parseRepoFile(repoJson, 'https://example.com/repo.json');
    expect(parsed.name, 'Custom Hub');
    expect(parsed.plugins, hasLength(1));
    expect(parsed.plugins.first.novel, isTrue);
    expect(parsed.plugins.first.lang, 'Japanese');
  });

  test('Addon.ofPlugins isolates novel-only repo from video streams and persists novelsOff', () {
    const entry = PluginEntry(
      id: 'syosetu',
      name: 'Syosetu',
      url: 'https://example.com/syosetu.js',
      novel: true,
      types: ['novel'],
      lang: 'Japanese',
      site: 'https://ncode.syosetu.com',
    );
    final addon = Addon.ofPlugins(
      const PluginRepoInfo(url: 'https://example.com/plugins.min.json', name: 'LN Repo', plugins: [entry]),
      novelsOff: const ['syosetu'],
    );
    expect(addon.streams, isFalse);
    expect(addon.catalogs, isEmpty);
    expect(addon.novelsOff, ['syosetu']);

    final roundTrip = Addon.fromJson(addon.toJson());
    expect(roundTrip, isNotNull);
    expect(roundTrip!.novelsOff, ['syosetu']);
  });

  test('NovelPlugins response parsing normalizes items, details, and chapters', () {
    const source = NovelSource(
      repoUrl: 'https://example.com/plugins.min.json',
      pluginId: 'novelfire',
      name: 'Novel Fire',
      lang: 'English',
      site: 'https://novelfire.net',
    );
    final list = NovelPlugins.parseNovelList({
      'items': [
        {'name': 'Shadow Slave', 'path': '/book/shadow-slave', 'cover': 'https://novelfire.net/cover.jpg'},
        {'name': '', 'path': '/book/untitled', 'cover': ''},
        {'name': 'Missing Path', 'path': ''},
      ],
    }, source);
    expect(list, hasLength(2));
    expect(list.first.id, source.novelId('/book/shadow-slave'));

    final details = NovelPlugins.parseNovelDetails({
      'name': 'Shadow Slave',
      'author': 'Guiltythree',
      'status': 'Ongoing',
      'summary': 'Nightmare Spell',
      'genres': ['Action', 'Fantasy'],
      'totalPages': 3,
      'chapters': [
        {'name': 'Chapter 1: Nightmare Begins', 'path': '/ch/1', 'releaseTime': '2022-01-01', 'chapterNumber': 1},
        {'name': 'Chapter 2: First Trial', 'path': '/ch/2'},
      ],
    }, source, list.first);

    expect(details.novel.author, 'Guiltythree');
    expect(details.novel.genres, ['Action', 'Fantasy']);
    expect(details.totalPages, 3);
    expect(details.chapters, hasLength(2));
    expect(details.chapters.first.chapterNumber, 1.0);
  });

  test('NovelFavorites, NovelHistory, NovelReaderSettings persist and sync with profile keys', () async {
    SharedPreferences.setMockInitialValues({});
    await NovelFavorites.reload();
    NovelHistory.reload();
    await NovelReaderSettings.reload();

    const novel = Novel(
      id: 'nl:abc:demo-novel:/book/demo',
      title: 'Demo Novel Book',
      path: '/book/demo',
      sourceRepo: 'https://example.com/plugins.min.json',
      sourcePluginId: 'demo-novel',
      sourceName: 'Demo Novel',
      cover: 'https://example.com/c.jpg',
    );
    const chapters = [
      NovelChapter(name: 'Ch 1', path: '/ch/1'),
      NovelChapter(name: 'Ch 2', path: '/ch/2'),
    ];

    await NovelFavorites.toggle(novel);
    expect(NovelFavorites.contains(novel), isTrue);
    await NovelHistory.save(novel, 1, 0.42, chapters);

    final prog = await NovelHistory.forNovel(novel);
    expect(prog, isNotNull);
    expect(prog!.chapterIndex, 1);
    expect(prog.scrollFraction, closeTo(0.42, 0.001));
    expect(prog.chapterName, 'Ch 2');

    final favSnap = await NovelFavorites.syncSnapshot();
    expect(favSnap.keys, contains(novel.id));
    await NovelFavorites.syncApply(novel.id, null);
    expect(NovelFavorites.contains(novel), isFalse);

    await NovelReaderSettings.save(const NovelReaderSettings(fontSize: 21, theme: NovelReaderTheme.sepia, justifyText: true));
    await NovelReaderSettings.reload();
    expect(NovelReaderSettings.current.value.fontSize, 21);
    expect(NovelReaderSettings.current.value.theme, NovelReaderTheme.sepia);
    expect(NovelReaderSettings.current.value.justifyText, isTrue);

    expect(Profiles.mine('novel.favorites'), isTrue);
    expect(Profiles.mine('novel.history'), isTrue);
    expect(Profiles.mine('novel.reader.settings'), isTrue);
  });

  test('novel_runtime.js executes an LNReader v3 plugin in QuickJS (cheerio, htmlparser2, storage, proseMirror)', () async {
    final vega = File('assets/plugins/vega_runtime.js').readAsStringSync();
    final novelRt = File('assets/plugins/novel_runtime.js').readAsStringSync();
    const samplePlugin = r'''
var cheerio = require('cheerio');
var htmlparser2 = require('htmlparser2');
var { storage } = require('@libs/storage');
var { proseMirrorToHtml } = require('@libs/proseMirrorToHtml');
var { NovelStatus } = require('@libs/novelStatus');
var dayjs = require('dayjs');

function DemoPlugin() {
  this.id = 'demo-ln';
  this.name = 'Demo Novel';
  this.site = 'https://example.com';
  this.version = '1.0.0';
}
DemoPlugin.prototype.popularNovels = async function (page) {
  var $ = cheerio.load('<div class="card"><a href="/n/1">Book One</a><img src="/c.jpg"></div>');
  return [{
    name: $('.card a').text() + ' (' + (storage.get('lang') || 'en') + ')',
    path: $('.card a').attr('href'),
    cover: $('.card img').attr('src'),
  }];
};
DemoPlugin.prototype.parseNovel = async function (path) {
  storage.set('lastPath', path);
  var parsedTags = [];
  var parser = new htmlparser2.Parser({
    onopentag: function (name) { if (name === 'li') parsedTags.push('li'); },
    ontext: function (t) { if (t.trim()) parsedTags.push(t.trim()); }
  });
  parser.write('<ul><li>Ch 1</li><li>Ch 2</li></ul>');
  parser.end();
  return {
    path: path,
    name: 'Book One',
    status: NovelStatus.Ongoing,
    genres: parsedTags.slice(0, 2),
    chapters: [
      { name: 'Chapter 1', path: '/c/1', releaseTime: dayjs('2025-02-01').format('YYYY-MM-DD') }
    ]
  };
};
DemoPlugin.prototype.parseChapter = async function (path) {
  return proseMirrorToHtml({
    type: 'doc',
    content: [
      { type: 'heading', attrs: { level: 2 }, content: [{ type: 'text', text: 'Prologue' }] },
      { type: 'paragraph', content: [{ type: 'text', text: 'Hello ', marks: [{ type: 'bold' }] }, { type: 'text', text: 'world' }] }
    ]
  });
};
exports.default = new DemoPlugin();
''';

    final script = '$vega\n$novelRt\n$samplePlugin';

    final pop = await executeScriptForTest(
      script,
      const {'page': 1},
      '',
      entry: '__novelPopular',
      storage: const {'lang': 'ru'},
    );
    expect(pop['error'], isNull);
    final items = (pop['value'] as Map)['items'] as List;
    expect(items, hasLength(1));
    expect((items.first as Map)['name'], 'Book One (ru)');
    expect((items.first as Map)['cover'], 'https://example.com/c.jpg');

    final det = await executeScriptForTest(
      script,
      const {'path': '/n/1'},
      '',
      entry: '__novelDetails',
    );
    expect(det['error'], isNull);
    final val = det['value'] as Map;
    expect(val['status'], 'Ongoing');
    expect((val['chapters'] as List).first['releaseTime'], '2025-02-01');
    expect((det['storage'] as Map)['lastPath'], '/n/1');

    final ch = await executeScriptForTest(
      script,
      const {'path': '/c/1'},
      '',
      entry: '__novelChapter',
    );
    expect(ch['error'], isNull);
    expect((ch['value'] as Map)['html'], '<h2>Prologue</h2><p><strong>Hello </strong>world</p>');
  });

  test("novel_runtime.js: LNReader's challenge check, DomHandler, parseDocument, Storage and a replaced exports", () async {
    final vega = File('assets/plugins/vega_runtime.js').readAsStringSync();
    final novelRt = File('assets/plugins/novel_runtime.js').readAsStringSync();
    const plugin = r'''
var htmlparser2 = require('htmlparser2');
var domhandler = require('domhandler');
var pe = require('@libs/pluginError');
var lib = require('@libs/storage');

function Demo() { this.id = 'demo'; this.name = 'Demo'; this.site = 'https://site.com/'; this.version = '1'; }
Demo.prototype.popularNovels = async function () {
  var doc = htmlparser2.parseDocument('<ul><li><a href="/n/1">One</a></li><li>Two</li></ul>');
  var names = doc.children[0].children.map(function (li) {
    var c = li.children[0];
    return c.type === 'tag' ? c.children[0].data : c.data;
  });
  var dom = [];
  var parser = new htmlparser2.Parser(new domhandler.DomHandler(function (err, d) { dom = d; }));
  parser.write('<p>Hi</p><!--c--><b>x</b>');
  parser.end();
  var tree = [dom.length, dom[1].type, dom[0].next.type, dom[0].children[0].parent === dom[0], dom[0].children[0].data].join(':');
  // a normal page of a site behind Cloudflare carries its challenge-platform script
  var page = '<html><head><title>Chapter 1</title><script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script></head></html>';
  var checks = [
    pe.isChallengeHtml(page, 'https://site.com/a', 'https://site.com/a'),
    pe.isChallengeHtml('<title>Just a moment...</title>', 'https://site.com/', 'https://site.com/'),
    pe.isChallengeHtml('<title>Novel</title>', 'https://site.com/', 'https://other.net/x'),
    pe.isChallengeHtml('<title>Novel</title>', 'https://site.com/', 'https://www.site.net/')
  ].join(',');
  var fine = 'passed';
  try { pe.assertNoChallenge(page, 'https://site.com/a', 'https://site.com/a'); } catch (e) { fine = e.message; }
  var blocked = '';
  try { pe.assertNoChallenge('<title>Just a moment...</title>', 'https://site.com/', 'https://site.com/'); } catch (e) { blocked = e.code; }
  var store = '';
  try { pe.assertNoChallenge('', 'https://site.com/', 'https://play.google.com/store/apps/details?id=x'); } catch (e) { store = e.code; }
  return [{ name: [names.join(','), tree, checks, fine, blocked, store, lib.Storage === lib.storage].join('|'), path: '/n/1' }];
};
// (the script replaces exports, under two defaults: module.exports stays the empty object)
exports = { default: { default: new Demo() } };
''';
    final res = await executeScriptForTest('$vega\n$novelRt\n$plugin', const {'page': 1}, '', entry: '__novelPopular');
    expect(res['error'], isNull);
    final name = (((res['value'] as Map)['items'] as List).first as Map)['name'] as String;
    expect(name.split('|'), [
      'One,Two',
      '3:comment:comment:true:Hi',
      'false,true,true,false',
      'passed',
      'Captcha error, please open in webview',
      'Invalid response.',
      'true',
    ]);
  });

  test("a novel plugin's request carries LNReader's default headers under its own, whatever their case", () {
    final headers = {'user-agent': 'Theirs/1', 'accept': 'text/html'};
    addPluginHeaderDefaults(headers, {'User-Agent': 'Ours/1', 'Accept': '*/*', 'Accept-Language': '*'});
    expect(headers, {'user-agent': 'Theirs/1', 'accept': 'text/html', 'Accept-Language': '*'});
  });

  testWidgets('NovelsPage renders cleanly at phone (390x844) and TV (960x540) viewports', (t) async {
    SharedPreferences.setMockInitialValues({});
    await NovelFavorites.reload();
    await NovelSourcesPrefs.reload();
    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = errors.add;
    try {
      for (final size in const [Size(390, 844), Size(960, 540)]) {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: NovelsPage())));
        await t.pump(const Duration(milliseconds: 50));
        expect(find.byType(NovelsPage), findsOneWidget);
      }
      expect(errors, isEmpty);
    } finally {
      FlutterError.onError = prevOnError;
    }
  });
}
