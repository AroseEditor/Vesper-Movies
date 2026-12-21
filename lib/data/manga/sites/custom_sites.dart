
import 'dart:async';
import 'dart:convert';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import '../../sources/film_sources/extra_scrapers.dart' show unpackJs;
import 'manga_site.dart';
import 'selector_site.dart';

Future<List<T>> inTurns<T>(List<Future<T> Function()> jobs, {int width = 6}) async {
  final out = List<T?>.filled(jobs.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < jobs.length) {
      final i = next++;
      out[i] = await jobs[i]();
    }
  }

  await Future.wait([for (var w = 0; w < width; w++) worker()]);
  return out.cast<T>();
}

class MangaPark extends MangaSite {
  MangaPark() : super(name: 'MangaPark', base: 'https://mangapark.cc', lang: 'en');

  static final _series = RegExp(r'^https://mangapark\.cc/manga/[^/?#]+$');

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    final url = list == 'Popular' ? '$base/search?sort=views&page=$page' : '$base/search?sort=update&page=$page';
    return cardsByLink(this, await doc(url), _series, scope: '.original', from: url);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final url = '$base/search?q=${Uri.encodeQueryComponent(query)}&page=$page';
    return cardsByLink(this, await doc(url), _series, scope: '.original', from: url);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final full = manga(
      link: m.url,
      title: clean(d.querySelector('.info h1, h1')?.text).isEmpty ? m.title : clean(d.querySelector('.info h1, h1')?.text),
      cover: img(d.querySelector('.poster img, .cover img')).isEmpty ? m.coverNormal : img(d.querySelector('.poster img, .cover img')),
      synopsis: clean(d.querySelector('.summary, .description, .info .content')?.text),
      tags: [for (final a in d.querySelectorAll('.genres a, a[href*="/genre/"]')) clean(a.text)].where((t) => t.isNotEmpty).toSet().toList(),
      status: clean(d.querySelector('.info p')?.text),
    );
    final out = <MangaChapter>[];
    final seen = <String>{};
    for (var offset = 0, i = 0; i < 40; i++) {
      final page = await doc('${m.url}/chapters?lang=EN&offset=$offset', headers: {'Referer': m.url});
      for (final li in page.querySelectorAll('li.item')) {
        final a = li.querySelector('a[href]');
        final link = abs(a?.attributes['href']);
        if (link.isEmpty || !seen.add(link)) continue;
        final label = clean(li.querySelector('a span')?.text);
        final title = label.isEmpty ? clean(a!.attributes['title']) : label;
        final n = double.tryParse(li.attributes['data-number'] ?? '');
        final own = RegExp(r'^Chapter [\d.]+[: ]*(.*)$').firstMatch(title)?.group(1)?.trim();
        out.add(chapter(link: link, title: n == null ? title : 'Chapter ${li.attributes['data-number']}', number: n, name: own == null || own.isEmpty ? null : own));
      }
      final meta = page.querySelector('span.chapter-batch-meta');
      if (meta?.attributes['data-has-more'] != 'true') break;
      offset = int.tryParse(meta!.attributes['data-next-offset'] ?? '') ?? (offset + 200);
    }
    return (manga: full, chapters: out);
  }

  @override
  Future<List<String>> pages(String link) async =>
      [for (final e in (await doc(link)).querySelectorAll('section.chapter-reader img')) img(e, link)].where((u) => u.isNotEmpty).toList();
}

class FlameComics extends MangaSite {
  FlameComics() : super(name: 'Flame Comics', base: 'https://flamecomics.xyz', lang: 'en');

  static const _cdn = 'https://cdn.flamecomics.xyz/uploads/images/series';

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  Future<Map> _next(String url) async {
    final page = await text(url);
    final m = RegExp(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', dotAll: true).firstMatch(page);
    if (m == null) throw const SiteError('The site changed its pages');
    return (json.decode(m.group(1)!) as Map)['props']['pageProps'] as Map;
  }

  List<Map>? _all;
  DateTime? _at;

  Future<List<Map>> _everything() async {
    if (_all != null && DateTime.now().difference(_at!) < const Duration(minutes: 10)) return _all!;
    _all = [for (final s in (await _next('$base/browse'))['series'] as List) s as Map];
    _at = DateTime.now();
    return _all!;
  }

  Manga _card(Map s) => manga(
        link: '$base/series/${s['series_id']}',
        title: '${s['title']}',
        cover: s['cover'] == null ? null : '$_cdn/${s['series_id']}/${s['cover']}?${s['last_edit'] ?? ''}',
        tags: [for (final c in s['categories'] as List? ?? const []) '$c'],
        status: s['status'] as String?,
        synopsis: s['description'] as String?,
        author: (s['author'] as List?)?.join(', '),
        year: s['year'] == null ? null : '${s['year']}',
      );

  @override
  Future<List<Manga>> list(String list, int page) async {
    if (page > 1) return const [];
    final all = [...await _everything()];
    if (list == 'Popular') {
      all.sort((a, b) => ((a['popularityRank'] as num?) ?? 1e9).compareTo((b['popularityRank'] as num?) ?? 1e9));
    } else {
      all.sort((a, b) => ((b['last_edit'] as num?) ?? 0).compareTo((a['last_edit'] as num?) ?? 0));
    }
    return [for (final s in all) _card(s)];
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    if (page > 1) return const [];
    final q = query.toLowerCase();
    return [
      for (final s in await _everything())
        if ('${s['title']}'.toLowerCase().contains(q) || (s['altTitles'] is List && (s['altTitles'] as List).any((t) => '$t'.toLowerCase().contains(q)))) _card(s),
    ];
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final p = await _next(m.url);
    final s = p['series'] as Map? ?? const {};
    final full = s.isEmpty ? m : _card(s);
    final chapters = [
      for (final c in (p['chapters'] as List? ?? const []).cast<Map>())
        chapter(
          link: '$base/series/${c['series_id']}/${c['token']}',
          title: 'Chapter ${_num(c['chapter'])}',
          number: double.tryParse('${c['chapter']}'),
          name: (c['title'] as String?)?.trim().isEmpty ?? true ? null : (c['title'] as String).trim(),
        ),
    ];
    return (manga: manga(link: m.url, title: full.title, cover: full.coverNormal, tags: full.tags, status: full.status, synopsis: full.synopsis, author: full.author, year: full.year), chapters: chapters);
  }

  String _num(Object? n) {
    final v = double.tryParse('$n');
    if (v == null) return '$n';
    return v == v.roundToDouble() ? '${v.toInt()}' : '$v';
  }

  @override
  Future<List<String>> pages(String link) async {
    final c = (await _next(link))['chapter'] as Map;
    final imgs = c['images'] as Map? ?? const {};
    final keys = imgs.keys.map((k) => int.tryParse('$k')).whereType<int>().toList()..sort();
    return [for (final k in keys) '$_cdn/${c['series_id']}/${c['token']}/${(imgs['$k'] as Map)['name']}?${c['release_date'] ?? ''}'];
  }
}

class MangaBats extends MangaSite {
  MangaBats({super.name = 'MangaBats', super.base = 'https://www.mangabats.com'}) : super(lang: 'en');

  late final _series = RegExp('^${RegExp.escape(base)}/manga/[^/?#]+\$');

  @override
  List<String> get lists => const ['Latest', 'Popular', 'New'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    final kind = switch (list) { 'Popular' => 'hot-manga', 'New' => 'new-manga', _ => 'latest-manga' };
    return _wrapped('$base/manga-list/$kind?page=$page');
  }

  Future<List<Manga>> _wrapped(String url) async {
    final d = await doc(url);
    final out = <Manga>[];
    for (final e in d.querySelectorAll('.list-comic-item-wrap, .story_item, .search-story-item')) {
      final a = e.querySelector('h3 a[href]') ?? e.querySelector('a.list-story-item[href], a[href*="/manga/"]');
      final link = abs(a?.attributes['href']);
      if (!_series.hasMatch(link)) continue;
      var title = clean(a!.attributes['title']).isNotEmpty ? clean(a.attributes['title']) : clean(a.text);
      if (title.isEmpty) title = clean(e.querySelector('h3')?.text);
      if (title.isEmpty) title = clean(e.querySelector('img')?.attributes['alt']);
      if (title.isEmpty) continue;
      out.add(manga(link: link, title: title, cover: img(e.querySelector('img'))));
    }
    return out;
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final q = query.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    return _wrapped('$base/search/story/$q?page=$page');
  }

  String _slug(String link) => RegExp(r'/manga/([^/?#]+)').firstMatch(link)!.group(1)!;

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    String? info(String label) {
      for (final li in d.querySelectorAll('.manga-info-text li')) {
        final t = clean(li.text);
        if (t.toLowerCase().startsWith(label)) return t.substring(t.indexOf(':') + 1).trim();
      }
      return null;
    }

    final full = manga(
      link: m.url,
      title: clean(d.querySelector('.manga-info-text h1, h1')?.text).isEmpty ? m.title : clean(d.querySelector('.manga-info-text h1, h1')?.text),
      cover: img(d.querySelector('.manga-info-pic img')).isEmpty ? m.coverNormal : img(d.querySelector('.manga-info-pic img')),
      author: info('author'),
      status: info('status'),
      tags: [for (final a in d.querySelectorAll('.manga-info-text li.genres a')) clean(a.text)],
      synopsis: clean(d.querySelector('#contentBox')?.text).replaceFirst(RegExp(r'^.*?summary:\s*', caseSensitive: false), ''),
    );
    final slug = _slug(m.url);
    final j = await jsonOf('$base/api/manga/$slug/chapters?limit=9999&offset=0', headers: {'Referer': m.url});
    final chapters = [
      for (final c in ((j['data'] as Map?)?['chapters'] as List? ?? const []).cast<Map>())
        chapter(link: '$base/manga/$slug/${c['chapter_slug']}', title: clean('${c['chapter_name']}'), number: (c['chapter_num'] as num?)?.toDouble()),
    ];
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link);
    List<String> arr(String name) {
      final m = RegExp('var $name = (\\[[^\\]]*\\]);').firstMatch(page);
      return m == null ? const [] : [for (final s in json.decode(m.group(1)!) as List) '$s'];
    }

    final cdns = arr('cdns'), imgs = arr('chapterImages');
    if (cdns.isEmpty) return const [];
    final cdn = cdns.first.endsWith('/') ? cdns.first.substring(0, cdns.first.length - 1) : cdns.first;
    return [for (final i in imgs) '$cdn/${i.startsWith('/') ? i.substring(1) : i}'];
  }
}

class FoxHere extends MangaSite {
  FoxHere(String name, String base) : super(name: name, base: base, lang: 'en');

  late final _series = RegExp('^${RegExp.escape(base)}/manga/[^/?#]+/\$');

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  @override
  Map<String, String> get headers => {...super.headers, 'Cookie': 'isAdult=1'};

  @override
  Future<List<Manga>> list(String list, int page) async {
    final url = list == 'Popular' ? '$base/ranking/' : (base.contains('fanfox') ? '$base/releases/${page > 1 ? '$page.html' : ''}' : '$base/latest/${page > 1 ? '$page/' : ''}');
    if (list == 'Popular' && page > 1) return const [];
    return cardsByLink(this, await doc(url), _series, scope: '.manga-list-4, .manga-list-1, .manga-list-2, .ranking-list, .container', from: url);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final url = '$base/search?title=${Uri.encodeQueryComponent(query)}&page=$page';
    return cardsByLink(this, await doc(url), _series, scope: '.manga-list-4, .line-list', from: url);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final full = manga(
      link: m.url,
      title: clean(d.querySelector('.detail-info-right-title-font')?.text).isEmpty ? m.title : clean(d.querySelector('.detail-info-right-title-font')?.text),
      cover: img(d.querySelector('.detail-info-cover-img')).isEmpty ? m.coverNormal : img(d.querySelector('.detail-info-cover-img')),
      author: clean(d.querySelector('.detail-info-right-say a')?.text),
      status: clean(d.querySelector('.detail-info-right-title-tip')?.text),
      tags: [for (final a in d.querySelectorAll('.detail-info-right-tag-list a')) clean(a.text)],
      synopsis: clean(d.querySelector('.fullcontent')?.text),
    );
    final chapters = <MangaChapter>[];
    final seen = <String>{};
    for (final a in d.querySelectorAll('.detail-main-list li a, #chapterlist li a')) {
      final link = abs(a.attributes['href']);
      if (link.isEmpty || !seen.add(link)) continue;
      final title = clean(a.querySelector('.title3, .detail-main-list-main p')?.text).isEmpty ? clean(a.attributes['title']) : clean(a.querySelector('.title3, .detail-main-list-main p')?.text);
      final n = double.tryParse(RegExp(r'/c(\d+(?:\.\d+)?)/').firstMatch(link)?.group(1) ?? '');
      chapters.add(chapter(link: link, title: title.isEmpty ? 'Chapter ${n ?? ''}' : title, number: n));
    }
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link);
    final cid = RegExp(r'var\s+chapterid\s*=\s*(\d+)').firstMatch(page)?.group(1);
    final count = int.tryParse(RegExp(r'var\s+imagecount\s*=\s*(\d+)').firstMatch(page)?.group(1) ?? '');
    if (cid == null || count == null) return const [];
    final key = RegExp(r'id="dm5_key"[^>]*value="([^"]*)"').firstMatch(page)?.group(1) ?? '';
    final ashx = '${link.substring(0, link.lastIndexOf('/') + 1)}chapterfun.ashx';
    return inTurns([
      for (var p = 1; p <= count; p++)
        () async {
          final js = unpackJs(await text('$ashx?cid=$cid&page=$p&key=$key', headers: {'Referer': link, 'X-Requested-With': 'XMLHttpRequest'})) ?? '';
          final pix = RegExp(r'var\s+pix\s*=\s*"([^"]*)"').firstMatch(js)?.group(1) ?? '';
          final first = RegExp(r'pvalue\[i\]\s*=\s*"([^"]*)"\s*\+\s*pvalue\[i\]').firstMatch(js)?.group(1);
          final list = RegExp(r'var\s+pvalue\s*=\s*\[([^\]]*)\]').firstMatch(js)?.group(1) ?? '';
          final names = [for (final m in RegExp(r'"((?:[^"\\]|\\.)*)"').allMatches(list)) m.group(1)!];
          if (names.isEmpty) return '';
          return abs('${first ?? pix}${names.first}');
        },
    ]).then((l) => l.where((u) => u.isNotEmpty).toList());
  }
}

class MangaTown extends MangaSite {
  MangaTown() : super(name: 'MangaTown', base: 'https://www.mangatown.com', lang: 'en');

  static final _series = RegExp(r'^https://www\.mangatown\.com/manga/[^/?#]+/$');

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    final url = list == 'Popular' ? '$base/hot/${page > 1 ? '$page.htm' : ''}' : '$base/latest/${page > 1 ? '$page.htm' : ''}';
    return cardsByLink(this, await doc(url), _series, scope: '.manga_pic_list', from: url);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final url = '$base/search?name=${Uri.encodeQueryComponent(query)}&page=$page';
    return cardsByLink(this, await doc(url), _series, scope: '.manga_pic_list', from: url);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final full = manga(
      link: m.url,
      title: clean(d.querySelector('h1.title-top')?.text).isEmpty ? m.title : clean(d.querySelector('h1.title-top')?.text),
      cover: img(d.querySelector('.detail_info img')).isEmpty ? m.coverNormal : img(d.querySelector('.detail_info img')),
      synopsis: clean(d.querySelector('#show')?.text).replaceAll(RegExp(r'\s*HIDE$'), ''),
      tags: [for (final li in d.querySelectorAll('.detail_info li')) if (clean(li.querySelector('b')?.text).toLowerCase().startsWith('genre')) for (final a in li.querySelectorAll('a')) clean(a.text)],
    );
    final chapters = <MangaChapter>[];
    for (final a in d.querySelectorAll('ul.chapter_list li a')) {
      final link = abs(a.attributes['href']);
      final n = double.tryParse(RegExp(r'/c(\d+(?:\.\d+)?)/').firstMatch(link)?.group(1) ?? '');
      if (link.isEmpty || n == null) continue;
      chapters.add(chapter(link: link, title: 'Chapter ${link.split('/c').last.split('/').first.replaceFirst(RegExp(r'^0+(?=\d)'), '')}', number: n));
    }
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final d = await doc(link);
    final strip = [for (final e in d.querySelectorAll('#viewer img.image')) img(e, link)].where((u) => u.isNotEmpty).toList();
    if (strip.length > 1) return strip;
    final count = d.querySelectorAll('.page_select select option').where((o) => !clean(o.text).toLowerCase().contains('featured')).length;
    if (count == 0) return strip;
    final dir = link.substring(0, link.lastIndexOf('/') + 1);
    return inTurns([
      for (var p = 1; p <= count; p++)
        () async => img((await doc(p == 1 ? link : '$dir$p.html')).querySelector('#image'), link),
    ]).then((l) => l.where((u) => u.isNotEmpty).toList());
  }
}

class MangaKatana extends MangaSite {
  MangaKatana() : super(name: 'MangaKatana', base: 'https://mangakatana.com', lang: 'en');

  static final _series = RegExp(r'^https://mangakatana\.com/manga/[^/?#]+\.\d+$');

  @override
  List<String> get lists => const ['Latest', 'New'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    final url = list == 'New' ? '$base/new-manga${page > 1 ? '/page/$page' : ''}' : '$base/latest${page > 1 ? '/page/$page' : ''}';
    return cardsByLink(this, await doc(url), _series, scope: '#book_list', from: url);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final url = '$base${page > 1 ? '/page/$page' : ''}?search=${Uri.encodeQueryComponent(query)}&search_by=book_name';
    final r = await send(url);
    final d = parseHtml(utf8.decode(r.bodyBytes, allowMalformed: true));
    if (d.querySelector('#book_list') == null && d.querySelector('.chapters') != null) {
      final link = r.request?.url.toString() ?? '';
      if (_series.hasMatch(link)) return [manga(link: link, title: clean(d.querySelector('h1.heading')?.text), cover: img(d.querySelector('.cover img')))];
    }
    return cardsByLink(this, d, _series, scope: '#book_list', from: url);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final full = manga(
      link: m.url,
      title: clean(d.querySelector('h1.heading')?.text).isEmpty ? m.title : clean(d.querySelector('h1.heading')?.text),
      cover: img(d.querySelector('.cover img')).isEmpty ? m.coverNormal : img(d.querySelector('.cover img')),
      synopsis: clean(d.querySelector('.summary > p')?.text),
      author: clean(d.querySelector('.authors')?.text),
      status: clean(d.querySelector('.value.status')?.text),
      tags: [for (final a in d.querySelectorAll('.genres a')) clean(a.text)],
    );
    final chapters = <MangaChapter>[];
    for (final a in d.querySelectorAll('.chapters tr .chapter a')) {
      final link = abs(a.attributes['href']);
      final title = clean(a.text);
      if (link.isEmpty) continue;
      final head = RegExp(r'^(Chapter\s*[\d.]+)\s*[:\-]?\s*(.*)$', caseSensitive: false).firstMatch(title);
      chapters.add(chapter(link: link, title: head?.group(1) ?? title, number: chapterNumberOf(title, link), name: head == null || head.group(2)!.isEmpty ? null : head.group(2)));
    }
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link);
    final name = RegExp(r"data-src',\s*(\w+)\[i\]").firstMatch(page)?.group(1);
    if (name == null) return const [];
    final arr = RegExp('var\\s+$name\\s*=\\s*\\[(.*?)\\];', dotAll: true).firstMatch(page)?.group(1) ?? '';
    return [for (final m in RegExp(r"'([^']+)'").allMatches(arr)) m.group(1)!];
  }
}
