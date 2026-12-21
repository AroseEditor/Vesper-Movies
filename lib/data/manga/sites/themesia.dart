
import 'dart:convert';

import 'package:html/dom.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';

class Themesia extends MangaSite {
  Themesia(String name, String base, String lang, {super.nsfw, String? listPath}) : _dir = listPath, super(name: name, base: base, lang: lang);

  String? _dir;

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  Future<String> _listDir() async {
    if (_dir != null) return _dir!;
    try {
      final d = await doc('$base/');
      final counts = <String, int>{};
      for (final a in d.querySelectorAll('.bsx a[href], .bs a[href], .listupd a[href]')) {
        final segs = Uri.tryParse(abs(a.attributes['href']))?.pathSegments.where((s) => s.isNotEmpty).toList() ?? const [];
        if (segs.length >= 2) counts[segs.first] = (counts[segs.first] ?? 0) + 1;
      }
      final top = counts.entries.toList()..sort((a, b) => b.value - a.value);
      return _dir = top.isEmpty ? 'manga' : top.first.key;
    } catch (_) {
      return _dir = 'manga';
    }
  }

  @override
  Future<List<Manga>> list(String list, int page) async {
    final dir = await _listDir();
    final order = list == 'Popular' ? 'popular' : 'update';
    return _cards(await doc('$base/$dir/?page=$page&order=$order'));
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final q = Uri.encodeQueryComponent(query);
    final found = _cards(await doc(page > 1 ? '$base/page/$page/?s=$q' : '$base/?s=$q'));
    if (found.isNotEmpty || page > 1) return found;
    try {
      return _cards(await doc('$base/${await _listDir()}/?title=$q&page=$page'));
    } catch (_) {
      return found;
    }
  }

  List<Manga> _cards(Document d) {
    final out = <Manga>[];
    final seen = <String>{};
    for (final e in d.querySelectorAll('.bsx, .bs .bsx, .listupd .bs, .listupd .utao .uta, .film-list .flw-item')) {
      final a = e.querySelector('a[href]');
      final link = abs(a?.attributes['href']);
      var title = clean(e.querySelector('.tt, .ntitle, h3, h4, .title')?.text);
      if (title.isEmpty) title = clean(a?.attributes['title']);
      if (link.isEmpty || title.isEmpty || !seen.add(link)) continue;
      out.add(manga(link: link, title: title, cover: img(e.querySelector('img'))));
    }
    return out;
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final info = d.querySelector('.bigcontent, .animefull, .main-info, .postbody, article') ?? d.documentElement!;
    String? field(List<String> labels) {
      for (final e in info.querySelectorAll('.imptdt, .fmed, .infotable tr, .tsinfo .imptdt')) {
        final t = clean(e.text).toLowerCase();
        if (labels.any(t.startsWith)) {
          final v = clean((e.querySelector('i, span, td:last-child, a') ?? e).text);
          return v.isEmpty ? null : v;
        }
      }
      return null;
    }

    final cover = img(info.querySelector('.thumb img, .thumbook img, .seriestucon img'));
    final full = manga(
      link: m.url,
      title: clean(d.querySelector('h1.entry-title, .seriestuheader h1, h1')?.text).isEmpty ? m.title : clean(d.querySelector('h1.entry-title, .seriestuheader h1, h1')?.text),
      cover: cover.isEmpty ? m.coverNormal : cover,
      author: field(['author', 'autor', 'yazar', 'penulis', 'auteur']),
      status: field(['status', 'estado', 'durum', 'statut']),
      tags: {for (final a in d.querySelectorAll('.mgen a, .seriestugenre a, .genxed a, .wd-full .mgen a')) clean(a.text)}.toList(),
      synopsis: clean(d.querySelector('.entry-content[itemprop=description], .synp .entry-content, .seriestuhead .entry-content, [itemprop=description]')?.text),
    );
    final chapters = <MangaChapter>[];
    final seen = <String>{};
    for (final li in d.querySelectorAll('#chapterlist li, .eplister li, .cl li')) {
      final a = li.querySelector('a[href]');
      final link = abs(a?.attributes['href']);
      if (link.isEmpty || !seen.add(link)) continue;
      final title = clean(li.querySelector('.chapternum, .epl-num, .lchx')?.text).isNotEmpty ? clean(li.querySelector('.chapternum, .epl-num, .lchx')?.text) : clean(a!.text);
      final n = double.tryParse(li.attributes['data-num'] ?? '') ?? chapterNumberOf(title, link);
      chapters.add(chapter(link: link, title: title, number: n));
    }
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link);
    final ts = RegExp(r'ts_reader\.run\((\{.*?\})\);', dotAll: true).firstMatch(page)?.group(1);
    if (ts != null) {
      try {
        final j = json.decode(ts) as Map;
        for (final s in (j['sources'] as List? ?? const [])) {
          final imgs = [for (final u in (s as Map)['images'] as List? ?? const []) abs('$u', link)];
          if (imgs.isNotEmpty) return imgs;
        }
      } catch (_) {
        final list = RegExp(r'"images"\s*:\s*\[(.*?)\]', dotAll: true).firstMatch(ts)?.group(1);
        if (list != null) {
          final imgs = [for (final m in RegExp(r'"([^"]+)"').allMatches(list)) abs(m.group(1)!.replaceAll(r'\/', '/'), link)];
          if (imgs.isNotEmpty) return imgs;
        }
      }
    }
    final d = parseHtml(page);
    return [
      for (final e in d.querySelectorAll('#readerarea img, .reader-area img, .rdminimal img'))
        if (img(e, link).isNotEmpty && !img(e, link).endsWith('.svg') && !img(e, link).endsWith('.gif')) img(e, link),
    ];
  }
}
