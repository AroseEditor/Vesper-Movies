
import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';
import 'selector_site.dart';

class MangaHubSite extends MangaSite {
  MangaHubSite(String name, String base) : super(name: name, base: base, lang: 'en');

  late final _series = RegExp('^${RegExp.escape(base)}/manga/[^/?#]+\$');

  @override
  List<String> get lists => const ['Latest', 'Popular'];

  @override
  Future<List<Manga>> list(String list, int page) async {
    final url = '$base/${list == 'Popular' ? 'popular' : 'updates'}${page > 1 ? '?page=$page' : ''}';
    return cardsByLink(this, await doc(url), _series, from: url);
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    final url = '$base/search?q=${Uri.encodeQueryComponent(query)}${page > 1 ? '&page=$page' : ''}';
    return cardsByLink(this, await doc(url), _series, from: url);
  }


  String? _access, _code;
  final _keys = <String, Uint8List>{};

  Future<void> _ready(String page) async {
    if (_access != null && _code != null) return;
    final r = await send(page);
    final cookie = r.headers['set-cookie'] ?? '';
    _access = RegExp(r'mhub_access=([^;,\s]+)').firstMatch(cookie)?.group(1) ?? _access;
    if (_access == null) throw const SiteError("The site gave no access to its library");
    final bundle = RegExp(r'src="(/assets/client[^"]*)"').firstMatch(utf8.decode(r.bodyBytes, allowMalformed: true))?.group(1);
    if (bundle == null) throw const SiteError('The site changed its pages');
    final js = await text(abs(bundle));
    final h = host.startsWith('www.') ? host.substring(4) : host;
    _code = RegExp('domain:"${RegExp.escape(h)}",[^}]*dataSourceKey:"([a-z0-9]+)"').firstMatch(js)?.group(1);
    if (_code == null) throw const SiteError("The site's library couldn't be found");
  }

  Future<Map> _query(String q) async {
    final j = await jsonOf('$base/graphql?query=${Uri.encodeQueryComponent(q)}', headers: {'x-mhub-access': _access!});
    final errors = j['errors'] as List?;
    if (errors != null && errors.isNotEmpty) throw SiteError('${(errors.first as Map)['message']}');
    return j['data'] as Map? ?? const {};
  }

  String _slug(String link) => RegExp(r'/manga/([^/?#]+)').firstMatch(link)!.group(1)!;

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    await _ready(m.url);
    final slug = _slug(m.url);
    final data = await _query('{ manga(x: $_code, slug: ${json.encode(slug)}) { title, image, author, status, genres, description, chapters { number, title } } }');
    final mm = data['manga'] as Map?;
    if (mm == null) throw const SiteError("The site doesn't have this series any more");
    final chapters = [
      for (final c in (mm['chapters'] as List? ?? const []).cast<Map>())
        chapter(
          link: '$base/chapter/$slug/chapter-${_num(c['number'])}',
          title: 'Chapter ${_num(c['number'])}',
          number: (c['number'] as num?)?.toDouble(),
          name: RegExp(r'^chapter\s*[\d.]+$', caseSensitive: false).hasMatch('${c['title'] ?? ''}'.trim()) || '${c['title'] ?? ''}'.trim().isEmpty ? null : '${c['title']}'.trim(),
        ),
    ];
    final image = '${mm['image'] ?? ''}';
    return (
      manga: manga(
        link: m.url,
        title: '${mm['title'] ?? m.title}',
        cover: image.isEmpty ? m.coverNormal : (image.startsWith('http') ? image : 'https://thumb.mghcdn.com/$image'),
        author: mm['author'] as String?,
        status: mm['status'] as String?,
        tags: '${mm['genres'] ?? ''}'.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList(),
        synopsis: mm['description'] as String?,
      ),
      chapters: chapters,
    );
  }

  String _num(Object? n) {
    final v = (n as num?)?.toDouble() ?? double.tryParse('$n') ?? 0;
    return v == v.roundToDouble() ? '${v.toInt()}' : '$v';
  }

  @override
  Future<List<String>> pages(String link) async {
    final m = RegExp(r'/chapter/([^/?#]+)/chapter-([^/?#]+)').firstMatch(link)!;
    final slug = m.group(1)!, number = m.group(2)!;
    await _ready('$base/manga/$slug');
    final warm = '{ manga(x: $_code, slug: ${json.encode(slug)}) { title } }';
    final data = await _query('{ chapter(x: $_code, slug: ${json.encode(slug)}, number: $number) { pages } }');
    var raw = '${(data['chapter'] as Map?)?['pages'] ?? ''}';
    if (raw.startsWith('enc:v1:')) raw = await _open(raw.split(':'), warm);
    final list = json.decode(raw) as Map;
    final prefix = '${list['p'] ?? ''}'.replaceFirst(RegExp('^/'), '');
    return [for (final i in (list['i'] as List? ?? const [])) 'https://imgx.mghcdn.com/$prefix$i'];
  }

  Uint8List _b64(String s) => base64Url.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));

  Future<String> _open(List<String> parts, String warm) async {
    if (parts.length != 6) throw const SiteError("The chapter's page list couldn't be read");
    var key = _keys[parts[2]];
    if (key == null) {
      Future<void> fetchKey() async {
        final r = await send('$base/api/chapter-crypto', headers: {'x-mhub-access': _access!, 'Accept': 'application/json'});
        if (r.statusCode == 409) throw const _Again();
        final j = json.decode(utf8.decode(r.bodyBytes)) as Map;
        _keys['${j['keyId']}'] = _b64('${j['key']}');
      }

      try {
        await fetchKey();
      } on _Again {
        await _query(warm);
        await fetchKey();
      }
      key = _keys[parts[2]];
      if (key == null) throw const SiteError("The site gave no key for this chapter's pages");
    }
    final iv = _b64(parts[3]), tag = _b64(parts[4]), data = _b64(parts[5]);
    final gcm = GCMBlockCipher(AESEngine())..init(false, AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)));
    return utf8.decode(gcm.process(Uint8List.fromList([...data, ...tag])));
  }
}

class _Again implements Exception {
  const _Again();
}
