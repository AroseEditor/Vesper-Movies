
import 'dart:convert';

import 'package:html/dom.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';

List<Manga> cardsByLink(MangaSite s, Document d, RegExp series, {String? scope, String? from, bool dropQuery = false}) {
  final roots = scope == null ? [d.documentElement!] : d.querySelectorAll(scope);
  final order = <String>[];
  final titles = <String, (int, String)>{};
  final covers = <String, String>{};
  final badge = RegExp(r'^(manga|manhwa|manhua|webtoon|novel|comic|comics|one-?shot|doujin(shi)?|new|hot|end|completed|ongoing|\d+(\.\d+)?|[\d.]+\s*%.*)$', caseSensitive: false);
  for (final a in [for (final r in roots) ...r.querySelectorAll('a[href]')]) {
    var link = s.abs(a.attributes['href'], from).split('#').first;
    if (dropQuery) link = link.split('?').first;
    if (!series.hasMatch(link)) continue;
    if (!titles.containsKey(link)) {
      order.add(link);
      titles[link] = (-1, '');
    }
    void offer(int rank, String? t) {
      final v = clean(t);
      if (v.isEmpty || v.length > 150 || badge.hasMatch(v) || RegExp(r'^(chapter|chap|ch\.|episode|ep\.|read)', caseSensitive: false).hasMatch(v)) return;
      if (rank > titles[link]!.$1) titles[link] = (rank, v);
    }

    offer(3, a.attributes['title']);
    final head = a.querySelector('h1, h2, h3, h4, h5, h6, .title, .tt');
    if (head != null) offer(2, head.attributes['title']?.isNotEmpty == true ? head.attributes['title'] : head.text);
    final copy = a.clone(true)..querySelectorAll('img, svg, script, style, .badge, .type, .tag, span[class*="badge"]').forEach((e) => e.remove());
    offer(1, clean(copy.text).replaceFirst(RegExp(r'^(manga|manhwa|manhua|webtoon|comic)\s+(ongoing|completed|hiatus|dropped|cancelled|finished)\s+([\d.]+\s+)?', caseSensitive: false), ''));
    offer(0, a.querySelector('img')?.attributes['alt']);
    if ((covers[link] ?? '').isEmpty) {
      var c = s.img(a.querySelector('img'), from);
      if (c.isEmpty) {
        var box = a.parent;
        for (var i = 0; i < 3 && box != null && c.isEmpty; i++, box = box.parent) {
          final others = box.querySelectorAll('a[href]').map((x) => s.abs(x.attributes['href'], from).split('#').first).map((l) => dropQuery ? l.split('?').first : l).where(series.hasMatch).toSet();
          if (others.length > 1) break;
          c = s.img(box.querySelector('img'), from);
        }
      }
      covers[link] = c;
    }
  }
  return [
    for (final l in order)
      if (titles[l]!.$2.isNotEmpty) s.manga(link: l, title: titles[l]!.$2, cover: (covers[l] ?? '').isEmpty ? null : covers[l]),
  ];
}

class SelectorSite extends MangaSite {
  SelectorSite(
    String name,
    String base,
    String lang, {
    super.nsfw,
    required this.listUrls,
    this.searchUrl,
    required this.seriesLink,
    this.cardScope,
    required this.rows,
    this.rowLink,
    this.rowTitle,
    this.rowName,
    required this.images,
    this.titleSel = 'h1',
    this.coverSel,
    this.synopsisSel,
    this.tagSel,
    this.authorSel,
    this.statusSel,
    this.pagedRows = false,
    this.referer,
    this.scriptFirst = false,
    this.dropQuery = false,
  }) : super(name: name, base: base, lang: lang);

  final bool dropQuery;

  final bool scriptFirst;

  final Map<String, String Function(int page)> listUrls;

  final String Function(String query, int page)? searchUrl;

  final RegExp seriesLink;

  final String? cardScope;

  final String rows;
  final String? rowLink, rowTitle, rowName;

  final String images;

  final String titleSel;
  final String? coverSel, synopsisSel, tagSel, authorSel, statusSel;

  final bool pagedRows;

  final String? referer;

  @override
  List<String> get lists => listUrls.keys.toList();

  @override
  bool get searchable => searchUrl != null;

  @override
  Map<String, String> get imageHeaders => {...super.imageHeaders, 'Referer': ?referer};

  @override
  Future<List<Manga>> list(String list, int page) async {
    final url = (listUrls[list] ?? listUrls.values.first)(page);
    return cardsByLink(this, await doc(url), seriesLink, scope: cardScope, from: Uri.parse(url).host == host ? url : null, dropQuery: dropQuery);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    if (searchUrl == null) return const [];
    final url = searchUrl!(query, page);
    return cardsByLink(this, await doc(url), seriesLink, scope: cardScope, from: Uri.parse(url).host == host ? url : null, dropQuery: dropQuery);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    var rowsFound = d.querySelectorAll(rows);
    if (pagedRows) {
      final seen = {for (final r in rowsFound) _link(r, m.url)};
      for (var p = 2; p <= 40; p++) {
        final more = (await doc('${m.url}${m.url.contains('?') ? '&' : '?'}page=$p')).querySelectorAll(rows).where((r) => seen.add(_link(r, m.url))).toList();
        if (more.isEmpty) break;
        rowsFound = [...rowsFound, ...more];
      }
    }
    return (manga: details(d, m), chapters: chaptersFrom(rowsFound, m.url));
  }

  String _link(Element r, String from) => abs((rowLink == null ? r : r.querySelector(rowLink!))?.attributes['href'], from);

  List<MangaChapter> chaptersFrom(List<Element> rowsFound, String from) {
    final out = <MangaChapter>[];
    final seen = <String>{};
    for (final r in rowsFound) {
      final link = _link(r, from);
      if (link.isEmpty || !seen.add(link)) continue;
      final te = rowTitle == null ? (rowLink == null ? r : r.querySelector(rowLink!)) : r.querySelector(rowTitle!);
      var title = clean(te?.text);
      if (title.isEmpty) title = clean(r.text);
      final own = rowName == null ? null : clean(r.querySelector(rowName!)?.text);
      out.add(chapter(link: link, title: title, number: chapterNumberOf(title, link), name: own == null || own.isEmpty ? null : own));
    }
    return out;
  }

  Manga details(Document d, Manga m) {
    final cover = coverSel == null ? '' : img(d.querySelector(coverSel!), m.url);
    String? textOf(String? sel) {
      if (sel == null) return null;
      final t = clean(d.querySelector(sel)?.text);
      return t.isEmpty ? null : t;
    }

    final title = clean(d.querySelector(titleSel)?.text);
    return manga(
      link: m.url,
      title: title.isEmpty || title.length > 200 ? m.title : title,
      cover: cover.isEmpty ? m.coverNormal : cover,
      synopsis: textOf(synopsisSel) ?? m.synopsis,
      author: textOf(authorSel),
      status: textOf(statusSel),
      tags: tagSel == null ? m.tags : {for (final a in d.querySelectorAll(tagSel!)) clean(a.text)}.where((t) => t.isNotEmpty).toList(),
    );
  }

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link);
    if (scriptFirst) {
      final s = scriptPages(page, link);
      if (s.isNotEmpty) return s;
    }
    final d = parseHtml(page);
    final out = [for (final e in d.querySelectorAll(images)) img(e, link)].where((u) => u.isNotEmpty).toList();
    if (out.length > 1) return out;
    final script = scriptPages(page, link);
    if (script.isNotEmpty) return script;
    final best = bestPictures(this, d, link);
    return best.length > out.length ? best : out;
  }

  List<String> scriptPages(String page, String link) {
    final ci = RegExp(r"var chapImages = '([^']+)'").firstMatch(page)?.group(1);
    if (ci != null) return [for (final s in ci.split(',')) if (s.trim().isNotEmpty) abs(s.trim(), link)];
    final pagesVar = RegExp(r'var pages\s*=\s*(\[.*?\]);', dotAll: true).firstMatch(page)?.group(1);
    if (pagesVar != null) {
      try {
        final l = json.decode(pagesVar) as List;
        final out = [
          for (final p in l)
            if (p is Map && (p['image'] ?? p['url']) is String) abs('${p['image'] ?? p['url']}', link) else if (p is String) abs(p, link),
        ];
        if (out.isNotEmpty) return out;
      } catch (_) {}
    }
    return const [];
  }
}
