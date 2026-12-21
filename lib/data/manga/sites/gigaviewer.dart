
import 'dart:convert';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'fixed_picture.dart';
import 'manga_site.dart';

class GigaViewer extends MangaSite {
  GigaViewer(String name, String base) : super(name: name, base: base, lang: 'ja');

  late final _series = RegExp('^${RegExp.escape(base)}/episode/\\d+\$');

  @override
  List<String> get lists => const ['Series', 'Finished', 'Oneshots'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    if (page > 1) return const [];
    final path = switch (list) { 'Finished' => '/series/finished', 'Oneshots' => '/series/oneshot', _ => '/series' };
    try {
      final l = await _cards('$base$path');
      if (l.isNotEmpty) return l;
    } on SiteError {
    }
    return list == lists.first ? _cards('$base/') : const [];
  }

  Future<List<Manga>> _cards(String url) async {
    final d = await doc(url);
    final out = <Manga>[];
    final seen = <String>{};
    for (final e in d.querySelectorAll('.series-list-item, .search-result-item, li[class*="series"], .test-readable-product-item')) {
      final a = e.querySelector('a[href*="/episode/"]');
      final link = abs(a?.attributes['href']).split('?').first;
      if (!_series.hasMatch(link) || !seen.add(link)) continue;
      var title = '';
      for (final sel in const ['.series-list-title', '.series-title', 'h2', 'h3', 'h4', '.title']) {
        title = clean(e.querySelector(sel)?.text);
        if (title.isNotEmpty) break;
      }
      if (title.isEmpty) title = clean(e.querySelector('img')?.attributes['alt']);
      if (title.isEmpty) continue;
      out.add(manga(link: link, title: title, cover: img(e.querySelector('img')).contains('spacer') ? null : img(e.querySelector('img')), author: clean(e.querySelector('.series-list-author, .author')?.text)));
    }
    if (out.isNotEmpty) return out;
    for (final a in d.querySelectorAll('a[href*="/episode/"]')) {
      final link = abs(a.attributes['href']).split('?').first;
      if (!_series.hasMatch(link) || !seen.add(link)) continue;
      final pic = a.querySelector('img');
      var title = clean(pic?.attributes['alt']);
      if (title.isEmpty) title = clean(a.querySelector('h2, h3, h4, p')?.text);
      if (title.isEmpty || title.contains('読む')) {
        seen.remove(link);
        continue;
      }
      final cover = img(pic);
      out.add(manga(link: link, title: title, cover: cover.isEmpty || cover.contains('spacer') ? null : cover));
    }
    return out;
  }

  @override
  Future<List<Manga>> search(String query, int page) async => page > 1 ? const [] : _cards('$base/search?q=${Uri.encodeQueryComponent(query)}');

  Future<Map> _episode(String link) async {
    final d = await doc(link);
    final raw = d.querySelector('#episode-json')?.attributes['data-value'];
    if (raw == null) throw const SiteError('This episode has no pages to read');
    return (json.decode(raw) as Map)['readableProduct'] as Map;
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    String meta(String p) => d.querySelector('meta[property="$p"]')?.attributes['content'] ?? '';
    final raw = d.querySelector('#episode-json')?.attributes['data-value'];
    final seriesId = raw == null ? null : (((json.decode(raw) as Map)['readableProduct'] as Map)['series'] as Map?)?['id'];
    if (seriesId == null) throw const SiteError("This series' episodes can't be found");
    final feed = await text('$base/rss/series/$seriesId?free_only=1');
    final items = RegExp(r'<item>(.*?)</item>', dotAll: true).allMatches(feed).map((x) => x.group(1)!).toList();
    var seriesTitle = clean(RegExp(r'<channel>\s*<title>(.*?)</title>', dotAll: true).firstMatch(feed)?.group(1)?.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), ''));
    seriesTitle = RegExp(r'^[^（(]+[（(](.+)[）)]$').firstMatch(seriesTitle)?.group(1)?.trim() ?? seriesTitle;
    final chapters = <MangaChapter>[];
    for (final it in items.reversed) {
      final title = clean(RegExp(r'<title>(.*?)</title>', dotAll: true).firstMatch(it)?.group(1)?.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), ''));
      final link = clean(RegExp(r'<link>(.*?)</link>', dotAll: true).firstMatch(it)?.group(1));
      if (!_series.hasMatch(link)) continue;
      chapters.add(chapter(link: link, title: title, number: _number(title)));
    }
    return (
      manga: manga(
        link: m.url,
        title: seriesTitle.isEmpty ? m.title : seriesTitle,
        cover: meta('og:image').isEmpty ? m.coverNormal : meta('og:image'),
        synopsis: clean(meta('og:description')),
        author: m.author,
      ),
      chapters: chapters,
    );
  }

  double? _number(String title) {
    final m = RegExp(r'(?:第|#|＃|その)\s*([0-9０-９]+(?:\.[0-9]+)?)|([0-9０-９]+(?:\.[0-9]+)?)\s*話').firstMatch(title);
    final s = m?.group(1) ?? m?.group(2);
    if (s == null) return chapterNumberOf(title);
    return double.tryParse(s.replaceAllMapped(RegExp('[０-９]'), (c) => String.fromCharCode(c[0]!.codeUnitAt(0) - 0xFEE0)));
  }

  @override
  Future<List<String>> pages(String link) async {
    final e = await _episode(link);
    final ps = e['pageStructure'] as Map?;
    if (ps == null || e['isPublic'] == false) throw const SiteError('This episode is paid');
    final baku = ps['choJuGiga'] == 'baku';
    final out = <String>[];
    for (final p in (ps['pages'] as List? ?? const []).cast<Map>()) {
      if (p['type'] != 'main' || p['src'] is! String) continue;
      final src = p['src'] as String;
      out.add(src);
      if (baku) SitePictures.note(src, fix: const GigaTiles());
    }
    return out;
  }
}
