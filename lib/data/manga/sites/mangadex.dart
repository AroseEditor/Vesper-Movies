
import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';

class MangaDex extends MangaSite {
  MangaDex(this.language, String lang, {String? label}) : super(name: label == null ? 'MangaDex' : 'MangaDex ($label)', base: 'https://mangadex.org', lang: lang);

  final String language;

  static const _api = 'https://api.mangadex.org';

  @override
  String get id => language == 'en' ? 'mangadex.org' : 'mangadex.org/$language';

  @override
  Map<String, String> get headers => const {'User-Agent': 'Vesper Movies'};

  @override
  Map<String, String> get imageHeaders => const {'User-Agent': 'Vesper Movies'};

  @override
  List<String> get lists => const ['Latest', 'Popular', 'New'];

  String get _filters => 'availableTranslatedLanguage[]=$language&contentRating[]=safe&contentRating[]=suggestive&hasAvailableChapters=true&includes[]=cover_art&includes[]=author&limit=30';

  @override
  Future<List<Manga>> list(String list, int page) async {
    final order = switch (list) { 'Popular' => 'order[followedCount]=desc', 'New' => 'order[createdAt]=desc', _ => 'order[latestUploadedChapter]=desc' };
    return _cards(await jsonOf('$_api/manga?$_filters&$order&offset=${(page - 1) * 30}'));
  }

  @override
  Future<List<Manga>> search(String query, int page) async =>
      _cards(await jsonOf('$_api/manga?$_filters&order[relevance]=desc&title=${Uri.encodeQueryComponent(query)}&offset=${(page - 1) * 30}'));

  List<Manga> _cards(dynamic j) => [for (final m in (j['data'] as List? ?? const [])) _manga(m as Map)];

  String _title(Map a) {
    final t = a['title'] as Map? ?? const {};
    String? pick(Map m) => (m['en'] ?? m[language] ?? m['ja-ro'] ?? m['ko-ro'] ?? m['zh-ro'] ?? (m.values.isEmpty ? null : m.values.first)) as String?;
    final own = t[language] as String?;
    if (own != null && language != 'en') return own;
    if (t['en'] != null) return t['en'] as String;
    for (final alt in (a['altTitles'] as List? ?? const [])) {
      if (alt is Map && alt[language] != null) return alt[language] as String;
    }
    return pick(t) ?? '';
  }

  Manga _manga(Map m) {
    final a = m['attributes'] as Map;
    String? cover, author;
    for (final r in (m['relationships'] as List? ?? const [])) {
      final ra = (r as Map)['attributes'] as Map?;
      if (r['type'] == 'cover_art' && ra?['fileName'] != null) cover = 'https://uploads.mangadex.org/covers/${m['id']}/${ra!['fileName']}.512.jpg';
      if (r['type'] == 'author' && ra?['name'] != null) author ??= ra!['name'] as String;
    }
    final desc = a['description'] as Map? ?? const {};
    return manga(
      link: 'https://mangadex.org/title/${m['id']}',
      title: _title(a),
      cover: cover,
      author: author,
      tags: [
        for (final t in (a['tags'] as List? ?? const []))
          if ((t as Map)['attributes']?['name']?['en'] != null) t['attributes']['name']['en'] as String,
      ],
      status: a['status'] is String ? '${(a['status'] as String)[0].toUpperCase()}${(a['status'] as String).substring(1)}' : null,
      synopsis: (desc[language] ?? desc['en']) as String?,
      year: a['year'] == null ? null : '${a['year']}',
    );
  }

  String _uuid(String link) => link.split('/').where((s) => s.isNotEmpty).last;

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final id = _uuid(m.url);
    final full = _manga((await jsonOf('$_api/manga/$id?includes[]=cover_art&includes[]=author'))['data'] as Map);
    final chapters = <MangaChapter>[];
    for (var offset = 0; offset < 10000; offset += 500) {
      final j = await jsonOf('$_api/manga/$id/feed?limit=500&offset=$offset&translatedLanguage[]=$language&order[volume]=asc&order[chapter]=asc'
          '&contentRating[]=safe&contentRating[]=suggestive&contentRating[]=erotica&contentRating[]=pornographic&includeExternalUrl=0');
      final data = j['data'] as List? ?? const [];
      for (final c in data) {
        final a = (c as Map)['attributes'] as Map;
        if ((a['pages'] as num? ?? 0) == 0) continue;
        final n = double.tryParse('${a['chapter']}');
        final own = (a['title'] as String?)?.trim();
        final label = n == null ? (own?.isNotEmpty == true ? own! : 'Oneshot') : 'Chapter ${a['chapter']}';
        chapters.add(chapter(link: 'https://mangadex.org/chapter/${c['id']}', title: label, number: n, name: own?.isNotEmpty == true ? own : null));
      }
      if (offset + data.length >= (j['total'] as num? ?? 0)) break;
    }
    return (manga: full, chapters: chapters);
  }

  @override
  Future<List<String>> pages(String link) async {
    final j = await jsonOf('$_api/at-home/server/${_uuid(link)}');
    final c = j['chapter'] as Map;
    return [for (final f in c['data'] as List) '${j['baseUrl']}/data/${c['hash']}/$f'];
  }
}
