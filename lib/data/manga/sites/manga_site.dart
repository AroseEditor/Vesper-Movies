
import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import '../../net.dart';

const siteUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

class SiteError implements Exception {
  const SiteError(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class MangaSite {
  MangaSite({required this.name, required String base, required this.lang, this.nsfw = false})
      : base = base.endsWith('/') ? base.substring(0, base.length - 1) : base;

  final String name;

  final String base;

  final String lang;

  final bool nsfw;

  String get host => Uri.parse(base).host;

  String get id => host.startsWith('www.') ? host.substring(4) : host;

  List<String> get lists => const ['Latest'];

  bool get searchable => true;

  Future<List<Manga>> list(String list, int page);

  Future<List<Manga>> search(String query, int page);

  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m);

  Future<List<String>> pages(String link);

  Map<String, String> get imageHeaders => {'Referer': '$base/', 'User-Agent': siteUA};


  Manga manga({required String link, required String title, String? cover, String? author, List<String> tags = const [], String? status, String? synopsis, String? year}) => Manga(
        id: 'ms:$id:$link',
        title: title,
        url: link,
        coverNormal: cover,
        coverSmall: cover,
        author: author,
        tags: tags,
        type: name,
        status: status,
        synopsis: synopsis,
        year: year,
      );

  MangaChapter chapter({required String link, required String title, double? number, String? name}) =>
      MangaChapter(id: 'ms:$id:ch:$link', rawName: title, url: link, number: number, name: name);

  Map<String, String> get headers => {
        'User-Agent': siteUA,
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
        'Accept-Language': 'en-US,en;q=0.9',
        'Referer': '$base/',
      };

  Future<http.Response> send(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body, Duration timeout = const Duration(seconds: 20)}) async {
    final rq = http.Request(method, Uri.parse(url))..headers.addAll({...this.headers, ...headers});
    if (body is String) {
      rq.body = body;
    } else if (body is Map<String, String>) {
      rq.bodyFields = body;
    }
    final r = await netClient.send(rq).timeout(timeout);
    return http.Response.fromStream(r).timeout(timeout);
  }

  Future<String> text(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body}) async {
    final r = await send(url, method: method, headers: headers, body: body);
    final t = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode >= 400) {
      if (t.contains('Just a moment') || t.contains('cf-chl') || t.contains('challenge-platform')) throw const SiteError('The site asks for a browser check');
      throw SiteError('The site answered ${r.statusCode}');
    }
    return t;
  }

  Future<Document> doc(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body}) async =>
      html.parse(await text(url, method: method, headers: headers, body: body));

  Future<dynamic> jsonOf(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body}) async =>
      json.decode(await text(url, method: method, headers: {'Accept': 'application/json, */*', ...headers}, body: body));

  String abs(String? href, [String? from]) {
    final h = (href ?? '').trim();
    if (h.isEmpty) return '';
    if (h.startsWith('//')) return 'https:$h';
    if (h.startsWith('http')) return h;
    try {
      return Uri.parse(from ?? '$base/').resolve(h).toString();
    } catch (_) {
      return '';
    }
  }

  String img(Element? e, [String? from]) {
    if (e == null) return '';
    for (final a in const ['data-src', 'data-lazy-src', 'data-lzl-src', 'data-original', 'data-cfsrc', 'data-wpfc-original-src', 'src']) {
      final v = e.attributes[a]?.trim() ?? '';
      if (v.isEmpty || v.startsWith('data:') || v == '#') continue;
      return abs(v, from);
    }
    final set = (e.attributes['data-srcset'] ?? e.attributes['srcset'] ?? '').trim();
    if (set.isNotEmpty) return abs(set.split(',').first.trim().split(' ').first, from);
    return '';
  }
}

Document parseHtml(String s) => html.parse(s);

String clean(String? s) => (s ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

final _numberWords = RegExp(
    r'(?:chapter|chapitre|cap[ií]tulo|capitolo|cap|ch|chap|episode|ep|bölüm|bolum|глава|розділ|chương|ตอน(?:ที่)?|第|rozdział|kapitel|hoofdstuk)\.?\s*[#:\-]?\s*(\d+(?:[.,]\d+)?)',
    caseSensitive: false);
final _anyNumber = RegExp(r'\d+(?:\.\d+)?');

double? chapterNumberOf(String title, [String? link]) {
  final m = _numberWords.firstMatch(title);
  if (m != null) return double.tryParse(m.group(1)!.replaceAll(',', '.'));
  final only = _anyNumber.allMatches(title).toList();
  if (only.length == 1) return double.tryParse(only.single.group(0)!);
  if (link != null) {
    final u = RegExp(r'(?:chapter|chap|capitulo|ch|bolum|episode)[-_/](\d+(?:[.-]\d+)?)', caseSensitive: false).firstMatch(link);
    if (u != null) return double.tryParse(u.group(1)!.replaceAll('-', '.'));
  }
  return null;
}

List<String> bestPictures(MangaSite s, Document d, String link) {
  var best = <String>[];
  for (final sel in const ['.reading-content img', '#readerarea img', '#chapter-reader img', '.reader img', '#reader img', '.entry-content img', '.chapter-content img', '.page-break img', 'article img', 'main img', 'img']) {
    final l = <String>[];
    for (final e in d.querySelectorAll(sel)) {
      final u = s.img(e, link);
      if (u.isEmpty || u.endsWith('.svg') || u.endsWith('.gif') || RegExp(r'logo|icon|avatar|banner|button|spacer|loading', caseSensitive: false).hasMatch(u)) continue;
      l.add(u);
    }
    if (l.length > best.length + 2) best = l;
  }
  return {...best}.toList();
}
