
import 'dart:convert';

import 'package:html/dom.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';

class OneSeries extends MangaSite {
  OneSeries(String host, {String? lang}) : super(name: host, base: 'https://$host', lang: lang ?? 'en');

  @override
  List<String> get lists => const ['Series'];

  String _domain(String host) {
    final p = host.split('.');
    return p.length <= 2 ? host : p.sublist(p.length - (p[p.length - 2].length <= 3 && p.length > 2 ? 3 : 2)).join('.');
  }

  bool _ours(String link) {
    final h = Uri.tryParse(link)?.host ?? '';
    return h.isNotEmpty && _domain(h) == _domain(host);
  }

  static final _noise = RegExp(
      r'^\s*(read|online)\s+|\s*[-–—|:]\s*(read|latest|all|full|new|\[).*$|\s+(manga|manhwa|manhua)\s+(online|series).*$|\s+online\b.*$|\s*\[.*?\]\s*',
      caseSensitive: false);

  Future<Manga> _card() async {
    final r = await send('$base/');
    if (r.statusCode >= 400) throw SiteError('The site answered ${r.statusCode}');
    return _cardOf(parseHtml(utf8.decode(r.bodyBytes, allowMalformed: true)), r.request?.url.toString() ?? '$base/');
  }

  Manga _cardOf(Document page, String home) {
    String meta(String p) => page.querySelector('meta[property="$p"]')?.attributes['content'] ?? '';
    var title = clean(page.querySelector('h1')?.text);
    if (title.isEmpty || title.length > 80) title = clean(meta('og:title'));
    if (title.isEmpty) title = clean(page.querySelector('title')?.text);
    title = title.replaceAll(_noise, '').trim();
    var cover = meta('og:image');
    if (cover.isEmpty) cover = img(page.querySelector('.entry-content img, article img, main img, .summary_image img'), home);
    return manga(link: home, title: title.isEmpty ? host : title, cover: cover.isEmpty ? null : abs(cover, home), synopsis: clean(meta('og:description')));
  }

  @override
  Future<List<Manga>> list(String list, int page) async => page > 1 ? const [] : [await _card()];

  @override
  Future<List<Manga>> search(String query, int page) async {
    if (page > 1) return const [];
    final m = await _card();
    final q = query.toLowerCase();
    return m.title.toLowerCase().contains(q) || name.toLowerCase().contains(q) ? [m] : const [];
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final full = _cardOf(d, m.url);
    final chapters = <MangaChapter>[];
    final seen = <String>{};
    for (final a in d.querySelectorAll('a[href]')) {
      final link = abs(a.attributes['href'], m.url).split('#').first;
      if (!_ours(link) || !RegExp(r'(chapter|/ch|episode)[-_/]?\d', caseSensitive: false).hasMatch(Uri.parse(link).path)) continue;
      if (!seen.add(link.endsWith('/') ? link : '$link/')) continue;
      final copy = a.clone(true)..querySelectorAll('img, svg, .date, time').forEach((e) => e.remove());
      var title = clean(copy.text);
      final n = chapterNumberOf(title, link) ?? chapterNumberOf(Uri.parse(link).path.replaceAll('-', ' '), link);
      if (n != null) {
        title = 'Chapter ${_num(n)}';
      } else if (title.isEmpty || title.length > 80) {
        title = Uri.parse(link).pathSegments.where((s) => s.isNotEmpty).last;
      }
      chapters.add(chapter(link: link, title: title, number: n));
    }
    return (manga: manga(link: m.url, title: full.title, cover: full.coverNormal ?? m.coverNormal, synopsis: full.synopsis), chapters: chapters);
  }

  String _num(double n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';

  @override
  Future<List<String>> pages(String link) async {
    final d = await doc(link);
    var best = <String>[];
    for (final sel in const ['.reading-content img', '#readerarea img', '.entry-content img', '.chapter-content img', '.separator img', '.page-break img', '.container-chapter-reader img', 'article img', 'main img', 'img']) {
      final l = [
        for (final e in d.querySelectorAll(sel))
          if (img(e, link) case final u when u.isNotEmpty && !u.endsWith('.svg') && !u.endsWith('.gif') && !RegExp(r'logo|icon|avatar|banner|button', caseSensitive: false).hasMatch(u)) u,
      ];
      if (l.length > best.length + 2) best = l;
    }
    return {...best}.toList();
  }
}
