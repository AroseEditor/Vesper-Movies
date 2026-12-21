
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'fixed_picture.dart';
import 'manga_site.dart';

class Pb {
  const Pb(this.n, this.v, this.b);
  final int n;
  final int v;
  final Uint8List? b;

  String get s => b == null ? '' : utf8.decode(b!, allowMalformed: true);
  List<Pb> get m => b == null ? const [] : pbRead(b!);
}

List<Pb> pbRead(Uint8List d) {
  final out = <Pb>[];
  var i = 0;
  int varint() {
    var r = 0, shift = 0;
    while (i < d.length) {
      final c = d[i++];
      r |= (c & 0x7f) << shift;
      if (c < 0x80) break;
      shift += 7;
    }
    return r;
  }

  while (i < d.length) {
    final key = varint();
    final n = key >> 3, wire = key & 7;
    switch (wire) {
      case 0:
        out.add(Pb(n, varint(), null));
      case 1:
        i += 8;
      case 2:
        final len = varint();
        if (i + len > d.length) return out;
        out.add(Pb(n, 0, Uint8List.sublistView(d, i, i + len)));
        i += len;
      case 5:
        i += 4;
      default:
        return out;
    }
  }
  return out;
}

extension on List<Pb> {
  Pb? one(int n) => where((f) => f.n == n).firstOrNull;
  Iterable<Pb> all(int n) => where((f) => f.n == n);
  String str(int n) => one(n)?.s ?? '';
  int num(int n) => one(n)?.v ?? 0;
}

class MangaPlus extends MangaSite {
  MangaPlus({this.edition = 0, super.lang = 'en', String? label}) : super(name: label == null ? 'MANGA Plus' : 'MANGA Plus ($label)', base: 'https://mangaplus.shueisha.co.jp');

  final int edition;

  @override
  String get id => edition == 0 ? 'mangaplus.shueisha.co.jp' : 'mangaplus.shueisha.co.jp/$edition';

  @override
  List<String> get lists => const ['Popular', 'All'];

  @override
  Map<String, String> get imageHeaders => const {'User-Agent': _ua};

  static const _web = 'https://jumpg-webapi.tokyo-cdn.com/api';
  static const _app = 'https://jumpg-api.tokyo-cdn.com/api';
  static const _ua = 'okhttp/4.12.0';


  static final _session = () {
    final r = Random.secure();
    String hex(int n) => [for (var i = 0; i < n; i++) r.nextInt(16).toRadixString(16)].join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
  }();

  static List<Pb>? _titles;
  static DateTime? _at;

  Future<List<Pb>> _allTitles() async {
    if (_titles != null && DateTime.now().difference(_at!) < const Duration(minutes: 30)) return _titles!;
    final r = await send('$_web/title_list/allV2', headers: {'Origin': 'https://mangaplus.shueisha.co.jp', 'Referer': 'https://mangaplus.shueisha.co.jp/', 'Accept': '*/*', 'SESSION-TOKEN': _session});
    if (r.statusCode != 200) throw SiteError('MANGA Plus answered ${r.statusCode}');
    final view = pbRead(r.bodyBytes).one(1)?.m.one(25)?.m ?? const [];
    _titles = [for (final group in view.all(1)) for (final t in group.m.all(2)) t];
    _at = DateTime.now();
    return _titles!;
  }

  List<Manga> _cards(Iterable<Pb> titles) => [
        for (final t in titles)
          if (t.m.num(7) == edition)
            manga(link: '$base/titles/${t.m.num(1)}', title: t.m.str(2).trim(), author: t.m.str(3).trim(), cover: t.m.str(4).isEmpty ? null : t.m.str(4)),
      ];

  @override
  Future<List<Manga>> list(String list, int page) async {
    if (page > 1) return const [];
    final all = await _allTitles();
    if (list == 'All') return _cards(all);
    return _cards([...all]..sort((a, b) => b.m.num(6).compareTo(a.m.num(6))));
  }

  @override
  Future<List<Manga>> search(String query, int page) async {
    if (page > 1) return const [];
    final q = query.toLowerCase();
    return _cards((await _allTitles()).where((t) => t.m.str(2).toLowerCase().contains(q) || t.m.str(3).toLowerCase().contains(q)));
  }


  static Future<void> _last = Future.value();
  static DateTime _lastAt = DateTime(2000);
  static String? _secret;

  Future<({List<Pb> success, String token})> _call(String method, String path, Map<String, String> params) {
    final job = _last.then((_) async {
      final wait = const Duration(milliseconds: 700) - DateTime.now().difference(_lastAt);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      _lastAt = DateTime.now();
      final q = {'os': 'android', 'os_ver': '36', 'app_ver': '250', 'secret': ?_secret, ...params};
      final r = await send('$_app/$path?${Uri(queryParameters: q).query}', method: method, headers: const {'User-Agent': _ua, 'Accept': '*/*'});
      final top = pbRead(r.bodyBytes);
      final err = top.one(2);
      if (err != null || r.statusCode != 200) {
        final text = err == null ? '' : _errorText(err.m);
        if (text.contains('10522')) throw const SiteError('MANGA Plus asks to wait a few minutes');
        if (text.contains('11301') || text.contains('11302')) throw const SiteError('This chapter needs a MANGA Plus subscription');
        if (text.contains('11012') || text.contains('10521')) throw const _BadSecret();
        throw SiteError(text.isEmpty ? 'MANGA Plus answered ${r.statusCode}' : text);
      }
      final cookie = r.headers['set-cookie'] ?? '';
      return (success: top.one(1)?.m ?? const <Pb>[], token: RegExp(r'plus_vw_token=([^;,\s]+)').firstMatch(cookie)?.group(1) ?? '');
    });
    _last = job.then((_) {}, onError: (Object _) {});
    return job;
  }

  String _errorText(List<Pb> e) => [for (final p in [...e.all(2), ...e.all(5)]) '${p.m.str(1)} ${p.m.str(2)}'].join(' ').trim();

  Future<void> _ensureSecret() async {
    if (_secret != null) return;
    final prefs = await SharedPreferences.getInstance();
    _secret = prefs.getString('manga.mangaplus.secret');
    if (_secret != null) return;
    final rnd = Random.secure();
    final device = md5.convert(utf8.encode([for (var i = 0; i < 8; i++) rnd.nextInt(256).toRadixString(16).padLeft(2, '0')].join())).toString();
    final r = await _call('PUT', 'register', {'device_token': device, 'security_key': md5.convert(utf8.encode('${device}4Kin9vGg')).toString()});
    final secret = r.success.one(2)?.m.str(1) ?? '';
    if (secret.isEmpty) throw const SiteError("MANGA Plus didn't register this device");
    _secret = secret;
    await prefs.setString('manga.mangaplus.secret', secret);
  }

  Future<({List<Pb> success, String token})> _app2(String path, Map<String, String> params) async {
    await _ensureSecret();
    try {
      return await _call('GET', path, params);
    } on _BadSecret {
      _secret = null;
      (await SharedPreferences.getInstance()).remove('manga.mangaplus.secret');
      await _ensureSecret();
      return _call('GET', path, params);
    }
  }

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final titleId = m.url.split('/').last;
    final view = (await _app2('title_detailV3', {'title_id': titleId})).success.one(8)?.m ?? const <Pb>[];
    final t = view.one(1)?.m ?? const <Pb>[];
    var list = [for (final c in view.all(38)) c.m];
    if (list.isEmpty) {
      final seen = <int>{};
      for (final g in view.all(28)) {
        for (final f in const [2, 3, 4]) {
          for (final c in g.m.all(f)) {
            if (seen.add(c.m.num(2))) list.add(c.m);
          }
        }
      }
    }
    final chapters = <MangaChapter>[];
    double? last;
    for (final c in list) {
      if (c.num(16) >= 2) continue;
      final name = c.str(3).trim(), sub = c.str(4).trim();
      final mm = RegExp(r'#?(\d+)(?:-(\d+))?').firstMatch(name);
      double? n = mm == null ? null : int.parse(mm.group(1)!) + (mm.group(2) == null ? 0 : int.parse(mm.group(2)!) / 100);
      if (n == null || (last != null && n <= last)) n = (last ?? 0) + .1;
      last = n;
      chapters.add(chapter(
        link: '$base/viewer/${c.num(2)}',
        title: mm == null ? name : 'Chapter ${n == n.roundToDouble() ? n.toInt() : (n * 100).round() / 100}',
        number: double.parse(n.toStringAsFixed(2)),
        name: sub.isEmpty ? null : sub,
      ));
    }
    return (
      manga: manga(
        link: m.url,
        title: t.str(2).isEmpty ? m.title : t.str(2),
        author: t.str(3).isEmpty ? m.author : t.str(3),
        cover: t.str(4).isEmpty ? m.coverNormal : t.str(4),
        synopsis: view.str(3).isEmpty ? m.synopsis : view.str(3),
      ),
      chapters: chapters,
    );
  }

  @override
  Future<List<String>> pages(String link) async {
    final r = await _app2('manga_viewer_v3', {
      'chapter_id': link.split('/').last,
      'split': 'no',
      'img_quality': 'super_high',
      'ticket_reading': 'no',
      'free_reading': 'no',
      'subscription_reading': 'yes',
      'viewer_mode': 'vertical',
    });
    final viewer = r.success.one(10)?.m ?? const <Pb>[];
    final out = <String>[];
    for (final p in viewer.all(1)) {
      final url = p.m.one(1)?.m.str(1) ?? '';
      if (url.isEmpty) continue;
      out.add(url);
      if (r.token.isNotEmpty) SitePictures.note(url, headers: {'User-Agent': _ua, 'Plus-Vw-Token': r.token, 'Cookie': 'plus_vw_token=${r.token}'});
    }
    return out;
  }
}

class _BadSecret implements Exception {
  const _BadSecret();
}
