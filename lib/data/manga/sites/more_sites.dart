
import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';
import 'selector_site.dart';

class Webtoons extends MangaSite {
  Webtoons(this.path, String lang, {String? label}) : super(name: label == null ? 'Webtoons' : 'Webtoons ($label)', base: 'https://www.webtoons.com', lang: lang);

  final String path;

  @override
  String get id => path == 'en' ? 'webtoons.com' : 'webtoons.com/$path';

  late final _series = RegExp('^https://www\\.webtoons\\.com/$path/[^/]+/[^/]+/list\\?title_no=\\d+\$');

  @override
  List<String> get lists => const ['Trending', 'Originals'];

  @override
  Map<String, String> get imageHeaders => {...super.imageHeaders, 'Referer': 'https://www.webtoons.com/'};

  @override
  Map<String, String> get headers => {...super.headers, 'Cookie': 'needGDPR=false; needCCPA=false; needCOPPA=false; pagGDPR=true; atGDPR=AD_CONSENT'};

  @override
  Future<List<Manga>> list(String list, int page) async {
    if (page > 1) return const [];
    final url = list == 'Originals' ? '$base/$path/originals' : '$base/$path/ranking/trending';
    return cardsByLink(this, await doc(url), _series, from: url);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final url = '$base/$path/search?keyword=${Uri.encodeQueryComponent(query)}&searchType=WEBTOON&page=$page';
    return cardsByLink(this, await doc(url), _series, from: url);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    String meta(String p) => d.querySelector('meta[property="$p"]')?.attributes['content'] ?? '';
    final full = manga(
      link: m.url,
      title: clean(meta('og:title')).isEmpty ? m.title : clean(meta('og:title')),
      cover: meta('og:image').isEmpty ? m.coverNormal : meta('og:image'),
      synopsis: clean(d.querySelector('p.summary')?.text).isEmpty ? clean(meta('og:description')) : clean(d.querySelector('p.summary')?.text),
      author: clean(d.querySelector('.author_area, .author')?.text).replaceAll(RegExp(r'\s*author info\s*', caseSensitive: false), ''),
      tags: [for (final e in d.querySelectorAll('.info .genre, h2.genre')) clean(e.text)],
    );
    final titleNo = Uri.parse(m.url).queryParameters['title_no']!;
    final kind = m.url.contains('/canvas/') ? 'canvas' : 'webtoon';
    final chapters = <MangaChapter>[];
    var cursor = 0;
    for (var i = 0; i < 50; i++) {
      final j = await jsonOf('https://m.webtoons.com/api/v1/$kind/$titleNo/episodes?pageSize=1000&cursor=$cursor', headers: {'Referer': 'https://www.webtoons.com/'});
      final r = j['result'] as Map?;
      for (final e in (r?['episodeList'] as List? ?? const []).cast<Map>()) {
        final n = (e['episodeNo'] as num?)?.toDouble();
        final link = abs('${e['viewerLink']}', 'https://www.webtoons.com/');
        chapters.add(chapter(link: link, title: n == null ? clean('${e['episodeTitle']}') : 'Episode ${n.toInt()}', number: n, name: clean('${e['episodeTitle']}')));
      }
      final next = (r?['nextCursor'] as num?)?.toInt() ?? 0;
      if (next == 0 || next == cursor) break;
      cursor = next;
    }
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async =>
      [for (final e in (await doc(link)).querySelectorAll('#_imageList img._images')) abs(e.attributes['data-url'] ?? e.attributes['src'])].where((u) => u.isNotEmpty).toList();
}

class Guya extends MangaSite {
  Guya(String name, String base, {super.nsfw}) : super(name: name, base: base, lang: 'en');

  @override
  List<String> get lists => const ['Series'];

  Future<List<Manga>> _all() async {
    final j = await jsonOf('$base/api/get_all_series/') as Map;
    return [
      for (final e in j.entries)
        if (e.value is Map && (e.value as Map)['slug'] != null)
          manga(
            link: '$base/read/manga/${(e.value as Map)['slug']}/',
            title: '${e.key}',
            cover: (e.value as Map)['cover'] == null ? null : abs('${(e.value as Map)['cover']}'),
            author: (e.value as Map)['author'] as String?,
            synopsis: (e.value as Map)['description'] as String?,
          ),
    ];
  }

  @override
  Future<List<Manga>> list(String list, int page) async => page > 1 ? const [] : _all();

  @override
  Future<List<Manga>> search(String query, int page) async =>
      page > 1 ? const [] : [for (final m in await _all()) if (m.title.toLowerCase().contains(query.toLowerCase())) m];

  String _slug(String link) => RegExp(r'/read/manga/([^/]+)').firstMatch(link)!.group(1)!;

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final slug = _slug(m.url);
    final j = await jsonOf('$base/api/series/$slug/') as Map;
    final groups = (j['groups'] as Map?) ?? const {};
    final chapters = <MangaChapter>[];
    final byNumber = ((j['chapters'] as Map?) ?? const {}).entries.toList()..sort((a, b) => (double.tryParse('${a.key}') ?? 0).compareTo(double.tryParse('${b.key}') ?? 0));
    for (final e in byNumber) {
      final c = e.value as Map;
      for (final g in ((c['groups'] as Map?) ?? const {}).keys) {
        final group = groups['$g'];
        chapters.add(chapter(
          link: '$base/read/manga/$slug/${e.key}/1/#$g',
          title: 'Chapter ${e.key}',
          number: double.tryParse('${e.key}'),
          name: [if ('${c['title'] ?? ''}'.isNotEmpty) '${c['title']}', if (groups.length > 1 && group != null) '$group'].join(' · '),
        ));
      }
    }
    return (
      manga: manga(link: m.url, title: '${j['title'] ?? m.title}', cover: j['cover'] == null ? m.coverNormal : abs('${j['cover']}'), author: j['author'] as String?, synopsis: j['description'] as String?),
      chapters: chapters,
    );
  }

  @override
  Future<List<String>> pages(String link) async {
    final m = RegExp(r'/read/manga/([^/]+)/([^/]+)/\d+/#(.+)$').firstMatch(link)!;
    final slug = m.group(1)!, number = m.group(2)!, group = m.group(3)!;
    final j = await jsonOf('$base/api/series/$slug/') as Map;
    final c = (j['chapters'] as Map)[number] as Map;
    return [for (final f in ((c['groups'] as Map)[group] as List)) '$base/media/manga/$slug/chapters/${c['folder']}/$group/$f'];
  }
}

class FoOlSlide extends SelectorSite {
  FoOlSlide(super.name, super.base, super.lang, {super.nsfw})
      : super(
          listUrls: {'Latest': (p) => '$base/latest/$p/', 'Directory': (p) => '$base/directory/$p/'},
          searchUrl: (q, p) => '$base/search/',
          seriesLink: RegExp('^${RegExp.escape(base)}/series/[^/?#]+/\$'),
          cardScope: '.list, #content, .panel',
          rows: '.list .element',
          rowLink: '.title a',
          rowTitle: '.title a',
          images: 'img.open, .web_pictures img.web_img',
          titleSel: 'h1.title',
          coverSel: '.thumbnail img',
          synopsisSel: '.info',
          scriptFirst: true,
        );

  @override
  Map<String, String> get headers => {...super.headers, 'Cookie': 'adult=true'};

  @override
  Future<List<Manga>> search(String query, int page) async {
    if (page > 1) return const [];
    try {
      final d = parseHtml(await text('$base/search/', method: 'POST', body: {'search': query}));
      return cardsByLink(this, d, seriesLink, scope: cardScope, from: '$base/search/');
    } on SiteError {
      final q = query.toLowerCase();
      final out = <Manga>[];
      try {
        for (var p = 1; p <= 5; p++) {
          final l = await list('Directory', p);
          if (l.isEmpty) break;
          out.addAll(l.where((m) => m.title.toLowerCase().contains(q)));
        }
      } on SiteError {
        out.addAll((await list('Latest', 1)).where((m) => m.title.toLowerCase().contains(q)));
      }
      return out;
    }
  }

  @override
  Future<List<String>> pages(String link) async {
    final l = await super.pages(link);
    if (l.isNotEmpty) return l;
    final page = await text(link, method: 'POST', body: {'adult': 'true'});
    return scriptPages(page, link);
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    var d = await doc(m.url);
    if (d.querySelector('input[name="adult"]') != null) {
      d = parseHtml(await text(m.url, method: 'POST', body: {'adult': 'true'}));
    }
    return (manga: details(d, m), chapters: chaptersFrom(d.querySelectorAll(rows), m.url));
  }
}
