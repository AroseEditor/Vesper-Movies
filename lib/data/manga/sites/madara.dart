
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:html/dom.dart';
import 'package:pointycastle/export.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';

class Madara extends MangaSite {
  Madara(String name, String base, String lang, {super.nsfw, this.listPath}) : super(name: name, base: base, lang: lang);

  final String? listPath;

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  String _page(int p) => p > 1 ? 'page/$p/' : '';

  @override
  Future<List<Manga>> list(String list, int page) async {
    final order = list == 'Popular' ? 'views' : 'latest';
    final d = await doc('$base/${_page(page)}?s=&post_type=wp-manga&m_orderby=$order');
    final found = _cards(d);
    if (found.isNotEmpty || listPath == null) return found;
    return _cards(await doc('$base/$listPath/${_page(page)}?m_orderby=$order'));
  }

  @override
  Future<List<Manga>> search(String query, int page) async =>
      _cards(await doc('$base/${_page(page)}?s=${Uri.encodeQueryComponent(query)}&post_type=wp-manga'));

  List<Manga> _cards(Document d) {
    final out = <Manga>[];
    final seen = <String>{};
    for (final e in d.querySelectorAll('.c-tabs-item__content, .page-item-detail, .manga-item, .page-listing-item .col-6, .row.c-tabs-item')) {
      final a = e.querySelector('.post-title a, h3 a, h4 a, h5 a, .manga-title a, .item-summary a') ?? e.querySelector('a[href]');
      final link = abs(a?.attributes['href']);
      final title = clean(a?.text).isNotEmpty ? clean(a?.text) : clean(a?.attributes['title']);
      if (link.isEmpty || title.isEmpty || !seen.add(link)) continue;
      out.add(manga(link: link, title: title, cover: img(e.querySelector('img'))));
    }
    return out;
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final page = await text(m.url);
    final d = _parse(page);
    final h1 = d.querySelector('.post-title h1, .post-title h3, h1');
    h1?.querySelectorAll('.manga-title-badges, span.hot, span.new').forEach((e) => e.remove());
    String? summary(String label) {
      for (final e in d.querySelectorAll('.post-content_item, .summary-content, .manga-info-row')) {
        final h = clean(e.querySelector('.summary-heading, h5')?.text).toLowerCase();
        if (h.contains(label)) return clean(e.querySelector('.summary-content')?.text);
      }
      return null;
    }

    final full = manga(
      link: m.url,
      title: clean(h1?.text).isEmpty ? m.title : clean(h1?.text),
      cover: img(d.querySelector('.summary_image img, .tab-summary img')).isEmpty ? m.coverNormal : img(d.querySelector('.summary_image img, .tab-summary img')),
      author: clean(d.querySelector('.author-content')?.text).isEmpty ? null : clean(d.querySelector('.author-content')?.text),
      tags: [for (final a in d.querySelectorAll('.genres-content a')) clean(a.text)],
      status: summary('status'),
      synopsis: clean(d.querySelector('.description-summary .summary__content, .summary__content, .manga-excerpt, .manga-summary')?.text),
    );

    var rows = d.querySelectorAll('li.wp-manga-chapter');
    if (rows.isEmpty) {
      final series = m.url.endsWith('/') ? m.url : '${m.url}/';
      try {
        final first = _parse(await text('${series}ajax/chapters/', method: 'POST', headers: {'Referer': series, 'X-Requested-With': 'XMLHttpRequest'}));
        rows = first.querySelectorAll('li.wp-manga-chapter');
        var last = 0;
        for (final a in first.querySelectorAll('div.pagination a[href]')) {
          final n = int.tryParse(RegExp(r'[?&]t=(\d+)').firstMatch(a.attributes['href'] ?? '')?.group(1) ?? '');
          if (n != null && n > last) last = n;
        }
        final seen = {for (final r in rows) r.querySelector('a')?.attributes['href']};
        for (var p = 2; p <= last && p <= 60; p++) {
          final more = _parse(await text('${series}ajax/chapters/?t=$p', method: 'POST', headers: {'Referer': series, 'X-Requested-With': 'XMLHttpRequest'}))
              .querySelectorAll('li.wp-manga-chapter')
              .where((r) => seen.add(r.querySelector('a')?.attributes['href']))
              .toList();
          if (more.isEmpty) break;
          rows = [...rows, ...more];
        }
      } catch (_) {}
      if (rows.isEmpty) {
        final id = d.querySelector('#manga-chapters-holder')?.attributes['data-id'] ??
            RegExp(r'"manga_id":"(\d+)"').firstMatch(page)?.group(1) ??
            d.querySelector('input.rating-post-id')?.attributes['value'];
        if (id != null) {
          rows = _parse(await text('$base/wp-admin/admin-ajax.php', method: 'POST', headers: {'Referer': m.url, 'X-Requested-With': 'XMLHttpRequest'}, body: {'action': 'manga_get_chapters', 'manga': id}))
              .querySelectorAll('li.wp-manga-chapter');
        }
      }
    }
    final chapters = <MangaChapter>[];
    final seen = <String>{};
    for (final r in rows) {
      final a = r.querySelector('a');
      final link = abs(a?.attributes['href']);
      if (link.isEmpty || link == '#' || !seen.add(link)) continue;
      if (r.classes.contains('premium-block') || r.querySelector('.premium, .coin, i.fa-lock') != null && !link.contains('/chapter')) continue;
      final t = a!.clone(true)..querySelectorAll('span, i, img').forEach((e) => e.remove());
      final title = clean(t.text).isEmpty ? clean(a.text) : clean(t.text);
      chapters.add(chapter(link: link, title: title, number: chapterNumberOf(title, link)));
    }
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link.contains('?') ? link : '$link?style=list');
    final d = _parse(page);
    final prot = d.querySelector('script#chapter-protector-data')?.text;
    if (prot != null) {
      final urls = protectedPages(prot);
      if (urls != null) return urls;
    }
    var imgs = [
      for (final e in d.querySelectorAll('.reading-content img, .page-break img, img.wp-manga-chapter-img, .read-container img'))
        if (img(e, link).isNotEmpty) img(e, link),
    ];
    if (imgs.isEmpty) {
      final ci = RegExp(r"var chapImages = '([^']+)'").firstMatch(page)?.group(1);
      if (ci != null) imgs = [for (final s in ci.split(',')) if (s.trim().isNotEmpty) abs(s.trim(), link)];
    }
    return [for (final u in imgs) if (!u.contains('/themes/') && !u.endsWith('.svg') && !u.endsWith('.gif')) u];
  }

  Document _parse(String s) => parseHtml(s);
}

List<String>? protectedPages(String script) {
  final data = RegExp(r"chapter_data\s*=\s*'(.*?)'\s*;").firstMatch(script)?.group(1);
  final nonce = RegExp(r"wpmangaprotectornonce\s*=\s*'(\w+)'").firstMatch(script)?.group(1);
  if (data == null || nonce == null) return null;
  try {
    final blob = json.decode(data.replaceAll(r'\/', '/')) as Map;
    final ct = base64.decode(blob['ct'] as String);
    final salt = _hex(blob['s'] as String);
    final plain = utf8.decode(decryptSalted(ct, utf8.encode(nonce), salt));
    var v = json.decode(plain);
    if (v is String) v = json.decode(v);
    return [for (final u in v as List) if (!RegExp('notice|announcement', caseSensitive: false).hasMatch('$u'.split('/').last)) '$u'];
  } catch (_) {
    return null;
  }
}

Uint8List _hex(String s) => Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

Uint8List decryptSalted(List<int> ct, List<int> pass, List<int> salt) {
  final derived = <int>[];
  var prev = <int>[];
  while (derived.length < 48) {
    prev = md5.convert([...prev, ...pass, ...salt]).bytes;
    derived.addAll(prev);
  }
  final c = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
    ..init(false, PaddedBlockCipherParameters(ParametersWithIV(KeyParameter(Uint8List.fromList(derived.sublist(0, 32))), Uint8List.fromList(derived.sublist(32, 48))), null));
  return c.process(Uint8List.fromList(ct));
}
