import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pointycastle/export.dart' as pc;

import 'anilist.dart';
import '../app_settings.dart';
import '../playback/intro_db.dart' show Segment, SegmentKind;
import '../net.dart';
import '../sources/sources.dart' show StreamSource;
import '../playback/stream_proxy.dart';
import '../subtitles/subtitles.dart' show SubtitleTrack, subtitleTrack;

class AnimeServer {
  const AnimeServer(this.name, this._fetch, {required this.note, this.audio, this.adult = false, this.subtitles = false});
  final String name;

  final String note;

  final String? audio;
  final bool adult;

  final bool subtitles;
  final Future<AnimeStream?> Function(Anime a, int episode) _fetch;

  Future<AnimeStream?> fetch(Anime a, int episode) async {
    try {
      final s = await _fetch(a, episode).timeout(const Duration(seconds: 25));
      if (s != null) StreamProxy.instance.useHeaders(s.source.url, s.source.headers);
      return s;
    } catch (_) {
      return null;
    }
  }
}

List<AnimeServer> animeServersFor(Anime a) =>
    AppSettings.userSourcesOnly.value ? const [] : [for (final s in animeServers) if (s.adult == a.isAdult) s];

const animeServers = [
  AnimeServer('MegaPlay', _ryuuSub, note: 'Japanese audio · subtitles', subtitles: true),
  AnimeServer('MegaPlay Dub', _ryuuDub, note: 'English dub · subtitles', audio: 'English', subtitles: true),
  AnimeServer('123Anime', _tanukiSub, note: 'Japanese audio'),
  AnimeServer('123Anime Dub', _tanukiDub, note: 'English dub', audio: 'English'),
  AnimeServer('AnimeHeaven', _sora, note: 'Japanese audio'),
  AnimeServer('DesiDubAnime', _tora, note: 'Hindi dub', audio: 'Hindi'),
  AnimeServer('AniZone', _aniZone, note: 'Japanese audio · more languages · subtitles', subtitles: true),
  AnimeServer('ANV', _anvSub, note: 'Japanese audio · subtitles', subtitles: true),
  AnimeServer('ANV Dub', _anvDub, note: 'English dub · subtitles', audio: 'English', subtitles: true),
  AnimeServer('KickAssAnime', _kickAss, note: 'Japanese audio · more languages · subtitles', subtitles: true),
  AnimeServer('ZokoAnime', _zokoSub, note: 'Japanese audio · English subtitles', subtitles: true),
  AnimeServer('ZokoAnime Dub', _zokoDub, note: 'English dub', audio: 'English'),
  AnimeServer('Aniflix', _aniflixSub, note: 'Japanese audio · subtitles'),
  AnimeServer('Aniflix Dub', _aniflixDub, note: 'English dub', audio: 'English'),
  AnimeServer('AnimeGG', _animeggSub, note: 'Japanese audio · English subtitles burnt in'),
  AnimeServer('AnimeGG Dub', _animeggDub, note: 'English dub', audio: 'English'),
  AnimeServer('AnimeSalt', _animeSalt, note: 'Hindi dub · more languages', audio: 'Hindi'),
  AnimeServer('AnimeWorld', _animeWorld, note: 'Japanese audio · Italian subtitles burnt in'),
  AnimeServer('ReCloud', _kitsuneSub, note: 'Japanese audio · subtitles', subtitles: true),
  AnimeServer('ReCloud Dub', _kitsuneDub, note: 'English dub', audio: 'English', subtitles: true),
  AnimeServer('Hentaini', _hotaru, note: 'Japanese audio', adult: true),
  AnimeServer('WatchHentai', _hoshi, note: 'Japanese audio · English subtitles', adult: true, subtitles: true),
];

class AnimeTarget {
  const AnimeTarget(this.anime, {this.episodes, this.names = const {}});
  final Anime anime;
  final int? episodes;
  final Map<int, String> names;
}

class AnimeStream {
  const AnimeStream(this.source, {this.subtitles = const [], this.segments = const []});
  final StreamSource source;
  final List<SubtitleTrack> subtitles;
  final List<Segment> segments;
}

const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36';

Future<String> _get(String url, {String? referer, Map<String, String> headers = const {}}) async {
  final r = await netClient
      .get(Uri.parse(url), headers: {'User-Agent': _ua, 'Accept-Language': 'en-US,en;q=0.9', 'Referer': ?referer, ...headers})
      .timeout(const Duration(seconds: 12));
  if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode} for $url');
  return utf8.decode(r.bodyBytes, allowMalformed: true);
}

StreamSource _source(String server, String url, String referer, String origin,
        {String? audio, List<({String label, String url})> qualities = const [], Map<String, String> extra = const {}, bool? hls}) =>
    StreamSource(
      url: url,
      server: server,
      quality: '',
      referrer: referer,
      userAgent: _ua,
      headers: {'Referer': referer, 'Origin': origin, 'User-Agent': _ua, ...extra},
      hls: hls ?? !url.contains('.mp4'),
      audio: audio,
      qualities: qualities,
    );

SubtitleTrack _subtitle(String id, String server, String label, String url,
    {String? site, String format = 'vtt', Map<String, String> extra = const {}}) {
  final lang = label.split(RegExp(r'[\s(\[,-]')).first;
  final parts = _kind(label.substring(lang.length)).split(' · ')..removeWhere((p) => p.toLowerCase() == lang.toLowerCase());
  return subtitleTrack(id, server, lang.isEmpty ? 'English' : lang, url,
      release: parts.where((p) => p.isNotEmpty).join(' · '),
      format: format,
      headers: {if (site != null) ...{'Referer': '$site/', 'Origin': site, 'User-Agent': _ua}, ...extra});
}

String _kind(String rest) {
  final parts = rest
      .replaceAll(RegExp(r'track\s*\d+', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\(\s*[A-Za-z]{3}\s*\)'), ' ')
      .split(RegExp(r'[\[\]()]+|\s+-\s+'))
      .map((p) => p.replaceAll(RegExp(r'^[\s,\-]+|[\s,\-]+$'), '').replaceAll(RegExp(r'\s+'), ' '))
      .where((p) => p.isNotEmpty)
      .map((p) => p.split(' ').map((w) => w.length <= 2 && RegExp(r'^[a-z]+$', caseSensitive: false).hasMatch(w) ? w.toUpperCase() : w).join(' '))
      .toList();
  if (parts.isEmpty) return '';
  final first = parts.first;
  parts[0] = first[0].toUpperCase() + first.substring(1);
  return parts.join(' · ');
}

Segment? _segment(Object? m, SegmentKind kind) {
  if (m is! Map) return null;
  final s = m['start'], e = m['end'];
  if (s is! num || e is! num || e <= s) return null;
  return Segment(kind, Duration(milliseconds: (s * 1000).round()), Duration(milliseconds: (e * 1000).round()));
}


const _recloud = 'https://cdn.4animo.xyz';

Future<AnimeStream?> _kitsuneSub(Anime a, int episode) => _recloudFetch('ReCloud', a, episode, dub: false);
Future<AnimeStream?> _kitsuneDub(Anime a, int episode) => _recloudFetch('ReCloud Dub', a, episode, dub: true);

Future<AnimeStream?> _recloudFetch(String server, Anime a, int episode, {required bool dub}) async {
  final embed = '$_recloud/embed/ani/${a.id}/$episode/${dub ? 'dub' : 'sub'}?k=1';
  final page = await _get(embed, referer: 'https://google.com/');
  final path = RegExp(r'''var\s+sourcesUrl\s*=\s*['"]([^'"]+)['"]''').firstMatch(page)?.group(1);
  if (path == null) return null;
  String abs(String p) => p.startsWith('http') ? p : '$_recloud$p';
  final data = json.decode(await _get(abs(path), referer: embed, headers: const {'Accept': 'application/json, text/plain, */*'}));
  if (data is! Map) return null;
  final file = ((data['sources'] as List?)?.firstOrNull as Map?)?['file'] as String?;
  if (file == null || file.isEmpty) return null;
  return AnimeStream(
    _source(server, abs(file), '$_recloud/', _recloud, audio: dub ? 'English' : null),
    subtitles: [
      for (final (i, t) in ((data['tracks'] as List?) ?? const []).whereType<Map>().indexed)
        if (t['kind'] != 'thumbnails' && '${t['file'] ?? ''}'.isNotEmpty)
          _subtitle('${server.toLowerCase()}-$i', server, '${t['label'] ?? 'English'}', abs('${t['file']}'), site: _recloud),
    ],
    segments: [?_segment(data['intro'], SegmentKind.intro), ?_segment(data['outro'], SegmentKind.credits)],
  );
}


const _hub = 'https://123animehub.cc';

String _slugOf(String title) => title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');

Future<AnimeStream?> _tanukiSub(Anime a, int episode) => _tanuki(a, episode, dub: false);
Future<AnimeStream?> _tanukiDub(Anime a, int episode) => _tanuki(a, episode, dub: true);

Future<AnimeStream?> _tanuki(Anime a, int episode, {required bool dub}) async {
  final titles = {a.english, a.romaji, ...a.synonyms}.where((t) => t.trim().isNotEmpty).take(4);
  final slugs = <String>[];
  for (final title in titles) {
    final keyword = title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (keyword.isEmpty) continue;
    try {
      final uri = Uri.parse('$_hub/ajax/film/search').replace(queryParameters: {'keyword': keyword, '_': '${DateTime.now().millisecondsSinceEpoch}'});
      final data = json.decode(await _get(uri.toString(), referer: _hub, headers: const {'X-Requested-With': 'XMLHttpRequest', 'Accept': 'application/json'}));
      final html = data is Map ? '${data['html'] ?? ''}' : '';
      for (final m in RegExp(r'href="/anime/([^"]+)"').allMatches(html)) {
        final s = m.group(1)!;
        if (!slugs.contains(s)) slugs.add(s);
      }
    } catch (_) {}
    if (slugs.isNotEmpty) break;
  }
  slugs.retainWhere((s) => s.endsWith('-dub') == dub);
  final wanted = {for (final t in titles) dub ? '${_slugOf(t)}-dub' : _slugOf(t)};
  slugs.sort((x, y) => (wanted.contains(x) ? 0 : 1).compareTo(wanted.contains(y) ? 0 : 1));

  String? target;
  for (final slug in slugs.take(4)) {
    try {
      final uri = Uri.parse('$_hub/ajax/episode/info').replace(queryParameters: {'epr': '$slug/$episode', 'ts': '1', '_': '${DateTime.now().millisecondsSinceEpoch}'});
      final data = json.decode(await _get(uri.toString(), referer: '$_hub/anime/$slug', headers: const {'X-Requested-With': 'XMLHttpRequest'}));
      if (data is Map && data['target'] is String) {
        target = data['target'] as String;
        break;
      }
    } catch (_) {}
  }
  if (target == null) return null;
  final id = RegExp(r'/embed-[^/]+/([A-Za-z0-9+/=]+)$').firstMatch(target)?.group(1);
  if (id == null) return null;

  final embed = await netClient.get(Uri.parse(target), headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 10));
  if (embed.statusCode != 200) return null;
  final cookie = embed.headers['set-cookie']?.split(';').first.trim();
  final data = json.decode(await _get('${Uri.parse(target).origin}/hs/getSources?id=$id', referer: target, headers: {'Accept': '*/*', 'Cookie': ?cookie}));
  if (data is! Map) return null;
  final sources = data['sources'];
  final file = switch (sources) {
    final String s when s.isNotEmpty => s,
    final List l when l.isNotEmpty && l.first is Map => ((l.first as Map)['file'] ?? (l.first as Map)['src'] ?? (l.first as Map)['url']) as String?,
    _ => null,
  };
  if (file == null || file.isEmpty) return null;
  return AnimeStream(_source(dub ? '123Anime Dub' : '123Anime', file, 'https://play2.echovideo.ru/', 'https://play2.echovideo.ru', audio: dub ? 'English' : null));
}


const _hentaini = 'https://hentaini.com', _hentainiApi = 'https://admin.hentaini.com/api';

const _stopwords = {
  'a', 'an', 'the', 'of', 'and', 'or', 'to', 'in', 'on', 'at', 'for', 'with', 'by', 'from', 'is', 'it',
  'no', 'wa', 'ga', 'ni', 'o', 'wo', 'de', 'mo', 'ka', 'ya', 'na', 'e', 'he', 'te', 'ne',
  'animation', 'anime', 'motion', 'ova', 'ona', 'tv', 'special', 'version', 'edition', 'dubbed', 'subbed', 'sub', 'dub',
  'uncensored', 'censored', 'episode', 'ep', 'season', 'side', 'part', 'arc', 'chapter', 'vol', 'volume',
};

Set<String> _words(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').split(' ').where((t) => (t.length > 1 || RegExp(r'\d').hasMatch(t)) && !_stopwords.contains(t)).toSet();

Iterable<String> _searches(String t) => {
      t.trim(),
      for (final cut in [RegExp(r'\s*[:\-~–—].+$'), RegExp(r'\s*\(.+?\)\s*'), RegExp(r'\s*\[.+?\]\s*')]) t.replaceAll(cut, '').trim(),
      t.split(RegExp(r'\s+')).take(3).join(' '),
    }.where((v) => v.length >= 3);

K? _closest<K>(Map<K, String> found, List<String> titles, double min) {
  K? best;
  var score = min, length = 1 << 30;
  for (final MapEntry(:key, :value) in found.entries) {
    final words = _words(value);
    for (final t in titles) {
      final q = _words(t);
      final union = words.union(q).length;
      final j = union == 0 ? 0.0 : words.intersection(q).length / union;
      if (j > score || (j == score && value.length < length)) {
        score = j;
        best = key;
        length = value.length;
      }
    }
  }
  return best;
}

List<String> _adultTitles(Anime a) => {a.romaji, a.english, ...a.synonyms}.where((t) => t.trim().isNotEmpty).toList();

Future<AnimeStream?> _hotaru(Anime a, int episode) async {
  final titles = _adultTitles(a);
  final hits = <int, String>{};
  for (final t in titles) {
    for (final q in _searches(t)) {
      try {
        final data = json.decode(await _get(
          '$_hentainiApi/series?filters[title][\$containsi]=${Uri.encodeQueryComponent(q)}&pagination[pageSize]=25',
          referer: '$_hentaini/',
          headers: const {'Accept': 'application/json'},
        ));
        for (final item in ((data as Map)['data'] as List? ?? const []).whereType<Map>()) {
          final id = (item['id'] as num?)?.toInt();
          final attr = (item['attributes'] as Map?) ?? item;
          if (id != null) hits.putIfAbsent(id, () => '${attr['title'] ?? ''} ${attr['title_english'] ?? ''}');
        }
      } catch (_) {}
      if (hits.isNotEmpty) break;
    }
    if (hits.isNotEmpty) break;
  }
  final best = _closest(hits, titles, .45);
  if (best == null) return null;

  final data = json.decode(await _get('$_hentainiApi/series/$best?populate=episodes', referer: '$_hentaini/', headers: const {'Accept': 'application/json'}));
  final series = ((data as Map)['data'] as Map?) ?? const {};
  final attr = (series['attributes'] as Map?) ?? series;
  final eps = attr['episodes'] is Map ? (attr['episodes'] as Map)['data'] : attr['episodes'];
  final list = [for (final e in (eps as List? ?? const []).whereType<Map>()) (e['attributes'] as Map?) ?? e];
  final ep = list.where((e) => int.tryParse('${e['episode_number']}') == episode).firstOrNull ?? (episode <= list.length ? list[episode - 1] : null);
  if (ep == null) return null;
  var players = ep['players'];
  if (players is String) players = json.decode(players);
  String? hls, mp4;
  for (final p in (players as List? ?? const []).whereType<Map>()) {
    final file = '${p['file'] ?? p['url'] ?? p['link'] ?? ''}';
    if (file.contains('.m3u8')) hls ??= file;
    if (file.contains('.mp4')) mp4 ??= file;
  }
  final file = hls ?? mp4;
  return file == null ? null : AnimeStream(_source('Hentaini', file, '$_hentaini/', _hentaini));
}


const _wh = 'https://watchhentai.net';

String _whDecode(String s) {
  var b = s.replaceAll('-', '+').replaceAll('_', '/');
  while (b.length % 4 != 0) {
    b += '=';
  }
  final x = base64.decode(b);
  final r = String.fromCharCodes([for (var i = 0; i < x.length; i++) x[i] ^ ((13 + i % 17) & 255)]);
  return latin1.decode(base64.decode(r.split('').reversed.join()));
}

Future<AnimeStream?> _hoshi(Anime a, int episode) async {
  final titles = _adultTitles(a);
  final hits = <String, String>{};
  for (final t in titles) {
    for (final q in _searches(t)) {
      try {
        final html = await _get('$_wh/?s=${Uri.encodeQueryComponent(q)}', referer: '$_wh/');
        final at = html.indexOf('archive-content');
        if (at >= 0) {
          for (final m in RegExp(r'<h3><a href="(https://watchhentai\.net/series/[^"]+)"[^>]*>([^<]+)</a>').allMatches(html.substring(at))) {
            hits.putIfAbsent(m[1]!, () => m[2]!);
          }
        }
      } catch (_) {}
      if (hits.isNotEmpty) break;
    }
    if (hits.isNotEmpty) break;
  }
  final series = _closest(hits, titles, .5);
  if (series == null) return null;

  final page = await _get(series, referer: '$_wh/');
  String? video;
  for (final m in RegExp(r'/videos/([a-z0-9-]+-episode-(\d+)[a-z0-9-]*)/?').allMatches(page)) {
    if (int.parse(m[2]!) == episode) {
      video = '$_wh/videos/${m[1]}/';
      break;
    }
  }
  if (video == null) return null;

  final player = RegExp(r'data-primary-player-url="([^"]+)"').firstMatch(await _get(video, referer: series))?.group(1)?.replaceAll('&amp;', '&');
  if (player == null) return null;
  final list = RegExp(r'whJwSources\s*=\s*(\[.*?\]);', dotAll: true).firstMatch(await _get(player, referer: video))?.group(1);
  if (list == null) return null;
  final qualities = [
    for (final q in (json.decode(list) as List).whereType<Map>())
      if (q['file'] is String) (label: '${q['label'] ?? ''}', url: _whDecode(q['file'] as String)),
  ]..sort((x, y) => (int.tryParse(y.label.replaceAll(RegExp(r'\D'), '')) ?? 0).compareTo(int.tryParse(x.label.replaceAll(RegExp(r'\D'), '')) ?? 0));
  if (qualities.isEmpty) return null;
  final start = qualities.where((q) => q.label == '1080p').firstOrNull ?? qualities.first;
  return AnimeStream(_source('WatchHentai', start.url, '$_wh/', _wh, qualities: qualities));
}


const _mega = 'https://megaplay.buzz';
const _megaCookie = 'SITE_TOTAL_ID=ce655f0eea754f2888ea98ded373e3b5';

String? _megaKey, _megaIV;

Future<void> _megaLoadKeys() async {
  if (_megaKey != null && _megaIV != null) return;
  final js = await _get('$_mega/lib/app.main.js?v=2.01792598400', referer: '$_mega/');
  _megaKey = RegExp(r'DOMAINS_ENC_KEY="([^"]+)"').firstMatch(js)?.group(1);
  _megaIV = RegExp(r'DOMAINS_ENC_IV="([^"]+)"').firstMatch(js)?.group(1);
}

Uint8List _padBytes(String s, int len) {
  final b = utf8.encode(s);
  final out = Uint8List(len);
  out.setRange(0, b.length < len ? b.length : len, b);
  return out;
}

Map<String, dynamic>? _megaDecrypt(String enc) {
  if (_megaKey == null || _megaIV == null) return null;
  final ct = base64Url.decode(base64Url.normalize(enc));
  final cipher = pc.PaddedBlockCipher('AES/CBC/PKCS7')
    ..init(false, pc.PaddedBlockCipherParameters<pc.CipherParameters, Null>(
      pc.ParametersWithIV(pc.KeyParameter(_padBytes(_megaKey!, 32)), _padBytes(_megaIV!, 16)),
      null,
    ));
  final plain = utf8.decode(cipher.process(Uint8List.fromList(ct)));
  final j = json.decode(plain);
  return j is Map<String, dynamic> ? j : null;
}

Future<AnimeStream?> _ryuuSub(Anime a, int episode) => _megaFetch('MegaPlay', a, episode, 'sub');
Future<AnimeStream?> _ryuuDub(Anime a, int episode) => _megaFetch('MegaPlay Dub', a, episode, 'dub');

Future<AnimeStream?> _megaFetch(String server, Anime a, int episode, String cat) async {
  await _megaLoadKeys();
  final playerUrl = '$_mega/stream/ani/${a.id}/$episode/$cat';
  final html = await _get(playerUrl, referer: '$_mega/api', headers: const {'Cookie': _megaCookie});
  var dataId = RegExp(r'data-id="([^"]+)"').firstMatch(html)?.group(1);
  var domain = _mega;
  var referer = playerUrl;

  if (dataId == null || dataId.isEmpty) {
    final iframeSrc = RegExp(r'<iframe[^>]+src="([^"]+)"').firstMatch(html)?.group(1);
    if (iframeSrc == null) return null;
    final fullSrc = iframeSrc.startsWith('//') ? 'https:$iframeSrc' : (iframeSrc.startsWith('http') ? iframeSrc : '$_mega$iframeSrc');
    domain = Uri.parse(fullSrc).origin;
    referer = fullSrc;
    final iframeHtml = await _get(fullSrc, referer: playerUrl, headers: const {'Cookie': _megaCookie});
    dataId = RegExp(r'data-id="([^"]+)"').firstMatch(iframeHtml)?.group(1);
    if (dataId == null || dataId.isEmpty) return null;
  }

  final sourcesUrl = '$domain/stream/getSources?id=$dataId';
  final data = json.decode(await _get(sourcesUrl, referer: referer, headers: const {
    'Accept': 'application/json, text/javascript, */*; q=0.01',
    'X-Requested-With': 'XMLHttpRequest',
    'Cookie': _megaCookie,
  }));
  if (data is! Map) return null;

  String? file;
  if (data['enc'] is String) {
    file = _megaDecrypt(data['enc'] as String)?['file'] as String?;
  } else if (data['sources'] is Map) {
    file = (data['sources'] as Map)['file'] as String?;
  }
  if (file == null || file.isEmpty) return null;

  return AnimeStream(
    _source(server, file, '$domain/', domain, audio: cat == 'dub' ? 'English' : null),
    subtitles: [
      for (final (i, t) in ((data['tracks'] as List?) ?? const []).whereType<Map>().indexed)
        if (t['kind'] != 'thumbnails' && '${t['file'] ?? ''}'.isNotEmpty)
          _subtitle('${server.toLowerCase().replaceAll(' ', '-')}-$i', server, '${t['label'] ?? 'English'}', '${t['file']}', site: domain),
    ],
    segments: [?_segment(data['intro'], SegmentKind.intro), ?_segment(data['outro'], SegmentKind.credits)],
  );
}


const _heaven = 'https://animeheaven.me';

Future<AnimeStream?> _sora(Anime a, int episode) async {
  final titles = _adultTitles(a);
  final hits = <String, String>{};
  for (final t in titles.take(3)) {
    for (final q in _searches(t)) {
      try {
        final html = await _get('$_heaven/fastsearch.php?xhr=1&s=${Uri.encodeQueryComponent(q)}', referer: '$_heaven/');
        for (final m in RegExp(r'''href=['"][^'"]*anime\.php\?([^'"]+)['"].*?class=['"]fastname['"][^>]*>([^<]+)''', dotAll: true).allMatches(html)) {
          hits.putIfAbsent(m[1]!, () => m[2]!.replaceAll('&#039;', "'").replaceAll('&amp;', '&'));
        }
      } catch (_) {}
      if (hits.isNotEmpty) break;
    }
    if (hits.isNotEmpty) break;
  }
  final id = _closest(hits, titles, .5);
  if (id == null) return null;
  final page = await _get('$_heaven/anime.php?$id', referer: '$_heaven/');
  String? key;
  for (final m in RegExp(r'''gatea\(\s*["']([^"']+)["']\).{0,400}?watch2[^>]*>\s*([0-9.]+)''', dotAll: true).allMatches(page)) {
    if (double.tryParse(m[2]!) == episode) {
      key = m[1];
      break;
    }
  }
  if (key == null) return null;
  final gate = await _get('$_heaven/gate.php', referer: '$_heaven/anime.php?$id', headers: {'Cookie': 'key=$key'});
  final files = [
    for (final m in RegExp(r'''<source[^>]+src=['"](https?://[^'"]+)['"]''').allMatches(gate))
      if (m[1]!.contains('?$key') && !m[1]!.contains('&error')) m[1]!,
  ];
  return files.isEmpty ? null : AnimeStream(_source('AnimeHeaven', files.first, '$_heaven/', _heaven));
}


const _desi = 'https://www.desidubanime.me';
String? _desiNonce;

Future<AnimeStream?> _tora(Anime a, int episode) async {
  _desiNonce ??= RegExp(r'"search_actions":\s*"([a-f0-9]+)"').firstMatch(await _get('$_desi/'))?.group(1);
  if (_desiNonce == null) return null;
  final titles = _adultTitles(a);
  final hits = <String, String>{};
  for (final q in titles.expand(_searches).take(2)) {
    try {
      final data = json.decode(await _get(
        '$_desi/wp-admin/admin-ajax.php?action=instant_search&query=${Uri.encodeQueryComponent(q)}&nonce=$_desiNonce',
        referer: '$_desi/',
        headers: const {'X-Requested-With': 'XMLHttpRequest'},
      ));
      final html = '${(data is Map ? ((data['data'] as Map?)?['html'] ?? data['html']) : null) ?? ''}';
      for (final m in RegExp(r'href="https://www\.desidubanime\.me/anime/([^"/]+)/"[^>]*title="([^"]*)"').allMatches(html)) {
        hits.putIfAbsent(m[1]!, () => m[2]!);
      }
    } catch (_) {}
    if (hits.isNotEmpty) break;
  }
  final slug = _closest(hits, titles, .5);
  if (slug == null) return null;
  String page;
  try {
    page = await _get('$_desi/watch/$slug-episode-$episode/', referer: '$_desi/anime/$slug/');
  } catch (_) {
    final show = await _get('$_desi/anime/$slug/', referer: '$_desi/');
    final link = RegExp('href="($_desi/watch/[^"]+-episode-$episode/)"').firstMatch(show)?.group(1);
    if (link == null) return null;
    page = await _get(link, referer: '$_desi/anime/$slug/');
  }
  String b64(String v) => utf8.decode(base64.decode(base64.normalize(v)), allowMalformed: true);
  for (final m in RegExp(r'''data-embed-id=["']([^"':]+):([^"']+)["']''').allMatches(page)) {
    final embed = b64(m[2]!);
    final src = RegExp(r'''src=["']([^"']+)''').firstMatch(embed)?.group(1) ?? embed.trim();
    if (!src.contains('vidmoly.')) continue;
    final html = await _get(src, referer: '$_desi/');
    final m3u8 = RegExp(r'''(https?://[^\s"']+\.m3u8[^\s"']*)''').firstMatch(html)?.group(1);
    final origin = Uri.parse(src).origin;
    if (m3u8 != null) return AnimeStream(_source('DesiDubAnime', m3u8, '$origin/', origin, audio: 'Hindi'));
  }
  return null;
}


List<String> _allTitles(Anime a) => {a.romaji, a.english, a.native, ...a.synonyms}.where((t) => t.trim().isNotEmpty).toList();

List<String> _latinTitles(Anime a) =>
    {a.romaji, a.english, ...a.synonyms}.where((t) => RegExp(r'[a-z]', caseSensitive: false).hasMatch(t)).take(3).toList();

String _plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

double _likeness(String name, List<String> titles) {
  final w = _words(name);
  var best = 0.0;
  for (final t in titles) {
    final q = _words(t), union = w.union(q).length;
    final j = union == 0 ? 0.0 : w.intersection(q).length / union;
    if (j > best) best = j;
  }
  return best;
}

@visibleForTesting
K? pickAnimeTitle<K>(Anime a, Map<K, ({List<String> names, int? year})> found, {double min = .6}) {
  final titles = _allTitles(a);
  final want = {for (final t in titles) _plain(t)}..remove('');
  final year = a.year ?? a.started?.year;
  bool near(int? y) => year == null || y == null || (y - year).abs() <= 1;
  final same = [
    for (final e in found.entries)
      if (near(e.value.year) && e.value.names.any((n) => want.contains(_plain(n)))) e,
  ];
  if (same.isNotEmpty) return (same.where((e) => e.value.year == year).firstOrNull ?? same.first).key;
  K? best;
  var score = min;
  for (final e in found.entries) {
    if (year != null && e.value.year != null && e.value.year != year) continue;
    for (final n in e.value.names) {
      final j = _likeness(n, titles);
      if (j > score) {
        score = j;
        best = e.key;
      }
    }
  }
  return best;
}

String _jsString(String s) => s.replaceAllMapped(RegExp(r'\\(u[0-9a-fA-F]{4}|.)', dotAll: true), (m) {
      final g = m[1]!;
      if (g.length == 5 && g[0] == 'u') return String.fromCharCode(int.parse(g.substring(1), radix: 16));
      return switch (g) { 'n' => '\n', 't' => '\t', 'r' => '\r', _ => g };
    });

String _unescapeHtml(String s) => s
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');


const _anizone = 'https://anizone.to';

Future<AnimeStream?> _aniZone(Anime a, int episode) async {
  final found = <String, ({List<String> names, int? year})>{};
  for (final t in _latinTitles(a)) {
    try {
      final html = await _get('$_anizone/anime?search=${Uri.encodeQueryComponent(t)}', referer: '$_anizone/');
      final raw = RegExp(r"items\s*:\s*JSON\.parse\('((?:[^'\\]|\\.)*)'\)").firstMatch(html)?.group(1);
      if (raw == null) continue;
      for (final item in (json.decode(_jsString(raw)) as List).whereType<Map>()) {
        final slug = item['slug'];
        if (slug is! String || item['is_unsafe'] == true) continue;
        final names = ['${item['main_title'] ?? ''}', ...((item['title_list'] as Map?)?.values ?? const []).map((v) => '$v')];
        found.putIfAbsent(slug, () => (names: names, year: int.tryParse('${item['start_year']}')));
      }
    } catch (_) {}
    final want = {for (final x in _allTitles(a)) _plain(x)};
    if (found.values.any((f) => f.names.any((n) => want.contains(_plain(n))))) break;
  }
  final slug = pickAnimeTitle(a, found);
  if (slug == null) return null;
  final page = '$_anizone/anime/$slug/$episode';
  final html = await _get(page, referer: '$_anizone/anime/$slug');
  final raw = RegExp(r"vidstackPlayer\s*\(\s*JSON\.parse\('((?:[^'\\]|\\.)*)'\)\s*\)").firstMatch(html)?.group(1);
  if (raw == null) return null;
  final player = json.decode(_jsString(raw));
  if (player is! Map) return null;
  final src = '${player['src'] ?? ''}';
  if (!src.startsWith('http')) return null;
  return AnimeStream(
    _source('AniZone', src, '$_anizone/', _anizone),
    subtitles: [
      for (final (i, t) in ((player['subtitles'] as List?) ?? const []).whereType<Map>().indexed)
        if ('${t['file'] ?? ''}'.startsWith('http'))
          _subtitle('anizone-$i', 'AniZone', '${t['title'] ?? t['language'] ?? 'English'}', '${t['file']}',
              site: _anizone, format: '${t['format'] ?? 'ass'}'.toLowerCase()),
    ],
  );
}


const _anv = 'https://anv.to';
String? _anvCookie;
DateTime _anvCookieUntil = DateTime(0);
final _anvAnswers = <String, ({DateTime at, Future<({Map data, String? cookie})?> answer})>{};

Future<String?> _anvCookieNow({bool fresh = false}) async {
  if (!fresh && _anvCookie != null && DateTime.now().isBefore(_anvCookieUntil)) return _anvCookie;
  var page = '$_anv/anime/aoki-denshou-welsh-shedar-626fd-episode-5';
  try {
    page = RegExp(r'<link>(https://anv\.to/anime/[^<]+)</link>').firstMatch(await _get('$_anv/recents.xml'))?.group(1) ?? page;
  } catch (_) {}
  final r = await netClient.get(Uri.parse(page), headers: {
    'User-Agent': _ua,
    'Referer': '$_anv/',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  }).timeout(const Duration(seconds: 12));
  final v = RegExp(r'shiro_watch=([^;,\s]+)').firstMatch(r.headers['set-cookie'] ?? '')?.group(1);
  if (v == null) return null;
  _anvCookieUntil = DateTime.now().add(const Duration(hours: 20));
  return _anvCookie = 'shiro_watch=$v';
}

Future<({Map data, String? cookie})?> _anvEpisode(Anime a, int episode) {
  final key = '${a.id}:$episode';
  final had = _anvAnswers[key];
  if (had != null && DateTime.now().difference(had.at) < const Duration(minutes: 10)) return had.answer;
  Future<({Map data, String? cookie})?> ask() async {
    Future<(int, Object?)> post(String? cookie) async {
      final r = await netClient
          .post(Uri.parse('$_anv/api/episode'),
              headers: {
                'User-Agent': _ua,
                'Content-Type': 'application/json',
                'Accept': '*/*',
                'Origin': _anv,
                'Referer': '$_anv/',
                'Cookie': ?cookie,
              },
              body: json.encode({'anilistId': a.id, 'malId': a.idMal, 'episode': episode}))
          .timeout(const Duration(seconds: 12));
      return (r.statusCode, r.statusCode == 200 ? json.decode(utf8.decode(r.bodyBytes)) : null);
    }

    var cookie = await _anvCookieNow();
    var (status, data) = await post(cookie);
    if (status == 403) {
      cookie = await _anvCookieNow(fresh: true);
      (status, data) = await post(cookie);
    }
    if (data is! Map || data['status'] != 'ready' || data['variants'] is! List) return null;
    return (data: data, cookie: cookie);
  }

  final answer = ask().catchError((Object _) => null);
  _anvAnswers[key] = (at: DateTime.now(), answer: answer);
  answer.then((v) {
    if (v == null) _anvAnswers.remove(key);
  });
  return answer;
}

Future<AnimeStream?> _anvSub(Anime a, int episode) => _anvFetch('ANV', a, episode, dub: false);
Future<AnimeStream?> _anvDub(Anime a, int episode) => _anvFetch('ANV Dub', a, episode, dub: true);

Future<AnimeStream?> _anvFetch(String server, Anime a, int episode, {required bool dub}) async {
  final got = await _anvEpisode(a, episode);
  if (got == null) return null;
  final variant = (got.data['variants'] as List).whereType<Map>().where((v) => '${v['id'] ?? 'sub'}'.toLowerCase() == (dub ? 'dub' : 'sub')).firstOrNull;
  final s = ((variant?['sources'] as List?) ?? const []).whereType<Map>().where((s) => '${s['url'] ?? ''}'.isNotEmpty).firstOrNull;
  if (s == null) return null;
  String abs(String u) => u.startsWith('http') ? u : '$_anv$u';
  final cookie = {'Cookie': ?got.cookie};
  return AnimeStream(
    _source(server, abs('${s['url']}'), '$_anv/', _anv, audio: dub ? 'English' : null, extra: cookie),
    subtitles: [
      for (final (i, t) in ((s['tracks'] as List?) ?? const []).whereType<Map>().indexed)
        if ('${t['src'] ?? ''}'.isNotEmpty && t['kind'] != 'thumbnails')
          _subtitle('anv-${dub ? 'dub' : 'sub'}-$i', server, '${t['label'] ?? t['language'] ?? 'English'}', abs('${t['src']}'),
              site: _anv, format: '${t['type'] ?? 'vtt'}'.toLowerCase(), extra: cookie),
    ],
  );
}


const _kaa = 'https://kaa.lt', _kruss = 'https://krussdomi.com';

Object? _astro(Object? v) {
  if (v is List && v.length == 2 && v[0] is int) {
    final x = v[1];
    if (v[0] == 1 && x is List) return [for (final e in x) _astro(e)];
    return _astro(x);
  }
  if (v is Map) return {for (final e in v.entries) e.key: _astro(e.value)};
  return v;
}

Future<AnimeStream?> _kickAss(Anime a, int episode) async {
  const api = {'Accept': 'application/json'};
  final found = <String, ({List<String> names, int? year})>{};
  for (final t in _latinTitles(a)) {
    try {
      final r = await netClient
          .post(Uri.parse('$_kaa/api/fsearch'),
              headers: {'User-Agent': _ua, ...api, 'Content-Type': 'application/json'}, body: json.encode({'page': 1, 'query': t}))
          .timeout(const Duration(seconds: 12));
      final data = r.statusCode == 200 ? json.decode(utf8.decode(r.bodyBytes)) : null;
      for (final i in ((data is Map ? data['result'] : null) as List? ?? const []).whereType<Map>()) {
        final slug = i['slug'], type = '${i['type'] ?? ''}'.toLowerCase(), title = '${i['title'] ?? ''}';
        if (slug is! String || const {'pv', 'music'}.contains(type)) continue;
        if (RegExp(r'\b(pv|recaps?|trailer|cm)\b', caseSensitive: false).hasMatch(title)) continue;
        if ((type == 'movie') != a.isMovie) continue;
        found.putIfAbsent(slug, () => (names: [title, '${i['title_en'] ?? ''}'], year: int.tryParse('${i['year']}')));
      }
    } catch (_) {}
    final want = {for (final x in _allTitles(a)) _plain(x)};
    if (found.values.any((f) => f.names.any((n) => want.contains(_plain(n))))) break;
  }
  final slug = pickAnimeTitle(a, found);
  if (slug == null) return null;

  String? ep;
  if (a.isMovie) {
    final show = json.decode(await _get('$_kaa/api/show/$slug', referer: '$_kaa/', headers: api));
    ep = RegExp(r'/(ep-\d+-[a-f0-9]+)$').firstMatch('${show is Map ? show['watch_uri'] ?? '' : ''}')?.group(1);
  } else {
    Future<List<Map>> list(int from) async {
      final d = json.decode(await _get('$_kaa/api/show/$slug/episodes?ep=$from&lang=ja-JP', referer: '$_kaa/', headers: api));
      return d is Map ? ((d['result'] as List?) ?? const []).whereType<Map>().toList() : const [];
    }

    final first = json.decode(await _get('$_kaa/api/show/$slug/episodes?ep=1&lang=ja-JP', referer: '$_kaa/', headers: api));
    var eps = first is Map ? ((first['result'] as List?) ?? const []).whereType<Map>().toList() : <Map>[];
    bool has(Map e) => (e['episode_number'] as num?) == episode;
    if (!eps.any(has) && first is Map) {
      final page = ((first['pages'] as List?) ?? const []).whereType<Map>().where((p) => ((p['eps'] as List?) ?? const []).contains(episode)).firstOrNull;
      final from = ((page?['eps'] as List?)?.firstOrNull as num?)?.toInt();
      if (from != null) eps = await list(from);
    }
    final e = eps.where(has).firstOrNull;
    if (e != null && e['slug'] is String) ep = 'ep-$episode-${e['slug']}';
  }
  if (ep == null) return null;

  final d = json.decode(await _get('$_kaa/api/show/$slug/episode/$ep', referer: '$_kaa/', headers: api));
  final servers = (d is Map ? (d['servers'] as List?) ?? const [] : const []).whereType<Map>().toList();
  final player = [
    ...servers.where((s) => '${s['src']}'.contains('source=vidstream')),
    ...servers.where((s) => !'${s['src']}'.contains('type=dash')),
  ].map((s) => '${s['src']}').where((s) => RegExp(r'[?&]id=[^&]+').hasMatch(s)).firstOrNull;
  if (player == null) return null;
  final id = RegExp(r'[?&]id=([^&]+)').firstMatch(player)![1]!;

  var subs = const <SubtitleTrack>[];
  try {
    final html = await _get(player, referer: '$_kaa/');
    final props = RegExp(r'props="([^"]+)"').allMatches(html).map((m) => _unescapeHtml(m[1]!)).where((p) => p.contains('"subtitles"')).firstOrNull;
    final data = props == null ? null : _astro(json.decode(props));
    subs = [
      for (final (i, t) in ((data is Map ? data['subtitles'] : null) as List? ?? const []).whereType<Map>().indexed)
        if ('${t['src'] ?? ''}'.startsWith('http'))
          _subtitle('kaa-$i', 'KickAssAnime', '${t['name'] ?? t['language'] ?? 'English'}', '${t['src']}', site: _kruss),
    ];
  } catch (_) {}
  return AnimeStream(_source('KickAssAnime', 'https://hls.krussdomi.com/manifest/$id/master.m3u8', '$_kruss/', _kruss), subtitles: subs);
}


const _zoko = 'https://zokoanime.video';

Future<int?> _malId(Anime a) async => a.idMal ?? (await AniList.details(a.id)).idMal;

Future<AnimeStream?> _zokoSub(Anime a, int episode) => _zokoFetch('ZokoAnime', a, episode, dub: false);
Future<AnimeStream?> _zokoDub(Anime a, int episode) => _zokoFetch('ZokoAnime Dub', a, episode, dub: true);

Future<AnimeStream?> _zokoFetch(String server, Anime a, int episode, {required bool dub}) async {
  final mal = await _malId(a);
  if (mal == null) return null;
  final html = await _get('$_zoko/stream/mal/$mal/$episode/${dub ? 'dub' : 'sub'}', referer: '$_zoko/');
  final p = RegExp(r'window\.__P\s*=\s*"([^"]+)"').firstMatch(html)?.group(1);
  if (p == null) return null;
  const key = 'otaku-embed-v1';
  final b = base64.decode(base64.normalize(p));
  final data = json.decode(utf8.decode([for (var i = 0; i < b.length; i++) b[i] ^ key.codeUnitAt(i % key.length)]));
  final src = data is Map ? '${data['src'] ?? ''}' : '';
  if (!src.startsWith('http')) return null;
  return AnimeStream(
    _source(server, src, '$_zoko/', _zoko, audio: dub ? 'English' : null),
    subtitles: [
      for (final (i, t) in (((data as Map)['subtitles'] as List?) ?? const []).whereType<Map>().indexed)
        if ('${t['src'] ?? ''}'.startsWith('http'))
          _subtitle('zoko-${dub ? 'dub' : 'sub'}-$i', server, '${t['label'] ?? t['lang'] ?? 'English'}', '${t['src']}', site: _zoko),
    ],
  );
}


const _aniflixApi = 'https://api.aniflix.uno', _aniflix = 'https://aniflix.uno';

Future<AnimeStream?> _aniflixSub(Anime a, int episode) => _aniflixFetch('Aniflix', a, episode, dub: false);
Future<AnimeStream?> _aniflixDub(Anime a, int episode) => _aniflixFetch('Aniflix Dub', a, episode, dub: true);

Future<Map?> _aniflixAsk(int id, int episode, String site, String cat) async {
  final uri = Uri.parse('$_aniflixApi/api/anime/sources').replace(queryParameters: {
    'provider': 'anivexa',
    'episodeId': 'watch/$site/$id/$cat/$site-$episode',
    'anilistId': '$id',
    'category': cat,
    'sourceVersion': '4',
  });
  final d = json.decode(await _get(uri.toString(), referer: '$_aniflix/', headers: const {'Accept': 'application/json', 'Origin': _aniflix}));
  return d is Map && d['available'] == true ? d : null;
}

Future<AnimeStream?> _aniflixFetch(String server, Anime a, int episode, {required bool dub}) async {
  final cat = dub ? 'dub' : 'sub';
  final sites = dub ? const ['anipm', 'anikoto'] : const ['anikoto'];
  final answers = await Future.wait([for (final s in sites) _aniflixAsk(a.id, episode, s, cat).catchError((Object _) => null)]);
  for (final d in answers.nonNulls) {
    final list = ((d['sources'] as Map?)?[dub ? 'eng' : 'jap'] as List?) ?? const [];
    for (final s in list.whereType<Map>()) {
      final url = '${s['rawUrl'] ?? s['fallbackUrl'] ?? ''}';
      if (!url.startsWith('http') || s['playbackMode'] != 'hls') continue;
      final referer = '${s['referer'] ?? ''}'.startsWith('http') ? '${s['referer']}' : '$_aniflix/';
      final seen = <String>{};
      return AnimeStream(
        _source(server, url, referer, Uri.parse(referer).origin, audio: dub ? 'English' : null),
        subtitles: [
          for (final (i, t) in ((d['subtitles'] as List?) ?? const []).whereType<Map>().indexed)
            if ('${t['url'] ?? ''}'.isNotEmpty && seen.add('${t['label']}'))
              _subtitle('aniflix-$cat-$i', server, '${t['label'] ?? 'English'}',
                  '${t['url']}'.startsWith('http') ? '${t['url']}' : '$_aniflixApi${t['url']}'),
        ],
      );
    }
  }
  return null;
}

List<String> _siteSearches(Anime a) => {
      for (final t in _latinTitles(a)) ...[
        t.replaceAll(RegExp('[’‘`]'), "'"),
        t.replaceAll(RegExp('[’‘`]'), "'").replaceAll(RegExp(r'\s*[:\-~–—].+$'), '').trim(),
      ],
    }.where((t) => t.isNotEmpty).take(5).toList();


const _gg = 'https://www.animegg.org';
final _ggAnswers = <String, ({DateTime at, Future<Map<bool, List<({String label, String url})>>> answer})>{};

Future<AnimeStream?> _animeggSub(Anime a, int episode) => _animegg('AnimeGG', a, episode, dub: false);
Future<AnimeStream?> _animeggDub(Anime a, int episode) => _animegg('AnimeGG Dub', a, episode, dub: true);

Future<AnimeStream?> _animegg(String server, Anime a, int episode, {required bool dub}) async {
  final key = '${a.id}/$episode';
  final kept = _ggAnswers[key];
  final answer = kept != null && DateTime.now().difference(kept.at) < const Duration(minutes: 5)
      ? kept.answer
      : (_ggAnswers[key] = (at: DateTime.now(), answer: _ggLookup(a, episode))).answer;
  final sizes = (await answer)[dub] ?? const [];
  if (sizes.isEmpty) return null;
  final start = sizes.where((s) => s.label == '1080p').firstOrNull ?? sizes.first;
  return AnimeStream(_source(server, start.url, '$_gg/', _gg, audio: dub ? 'English' : null, qualities: sizes.length > 1 ? sizes : const [], hls: false));
}

Future<Map<bool, List<({String label, String url})>>> _ggLookup(Anime a, int episode) async {
  String text(String s) => _unescapeHtml(s.replaceAll(RegExp('<[^>]+>'), '').replaceAll('&#039;', "'")).trim();
  final found = <String, ({List<String> names, int? year})>{};
  for (final t in _siteSearches(a)) {
    try {
      final html = await _get('$_gg/search/?q=${Uri.encodeQueryComponent(t)}', referer: '$_gg/');
      for (final card in RegExp(r'<a\b[^>]*?class="mse"[\s\S]*?</a>').allMatches(html)) {
        final slug = RegExp(r'href="/series/([^"/?#]+)"').firstMatch(card[0]!)?.group(1);
        if (slug == null) continue;
        final h2 = RegExp(r'<h2>([\s\S]*?)</h2>').firstMatch(card[0]!)?.group(1);
        found.putIfAbsent(slug, () => (names: [h2 != null ? text(h2) : slug.replaceAll('-', ' ')], year: null));
      }
    } catch (_) {}
    final want = {for (final x in _allTitles(a)) _plain(x)};
    if (found.values.any((f) => f.names.any((n) => want.contains(_plain(n))))) break;
  }
  final slug = pickAnimeTitle(a, found);
  if (slug == null) return const {};
  List<({String id, bool dub})> tabs(String html) => [
        for (final m in RegExp('<a\\b[^>]*data-toggle="tab"[^>]*data-id=\'(\\d+)\'[^>]*data-version="(subbed|dubbed)"[^>]*>').allMatches(html))
          (id: m[1]!, dub: m[2] == 'dubbed'),
      ];
  var servers = <({String id, bool dub})>[];
  try {
    servers = tabs(await _get('$_gg/$slug-episode-$episode', referer: '$_gg/series/$slug'));
  } catch (_) {}
  if (servers.isEmpty) {
    final list = await _get('$_gg/series/$slug', referer: '$_gg/');
    String? page;
    for (final m in RegExp(r'<a\b[^>]*?class="anm_det_pop"[^>]*?>').allMatches(list)) {
      final s = RegExp(r'href="/([^"/?#]+)"').firstMatch(m[0]!)?.group(1) ?? '';
      if (RegExp(r'-episode-(\d+)$').firstMatch(s)?.group(1) == '$episode') {
        page = s;
        break;
      }
    }
    if (page == null) return const {};
    servers = tabs(await _get('$_gg/$page', referer: '$_gg/series/$slug'));
  }
  Future<List<({String label, String url})>> files(String id) async {
    final html = await _get('$_gg/embed/$id', referer: '$_gg/');
    final raw = RegExp(r'var\s+videoSources\s*=\s*(\[[\s\S]*?\]);').firstMatch(html)?.group(1);
    if (raw == null) return const [];
    final list = json.decode(raw
        .replaceAllMapped(RegExp(r'([{,]\s*)([a-zA-Z_][a-zA-Z0-9_]*)\s*:'), (x) => '${x[1]}"${x[2]}":')
        .replaceAllMapped(RegExp(r":\s*'([^']*)'"), (x) => ': "${x[1]}"'));
    final bySize = <String, String>{};
    for (final f in (list as List).whereType<Map>()) {
      final file = '${f['file'] ?? ''}';
      if (file.isEmpty) continue;
      final h = int.tryParse(RegExp(r'\d+').stringMatch('${f['label'] ?? ''}') ?? '') ?? 0;
      final label = h >= 2160 ? '2160p' : h >= 1080 ? '1080p' : h >= 720 ? '720p' : h >= 480 ? '480p' : h >= 360 ? '360p' : 'Auto';
      bySize[label] = file.startsWith('http') ? file : '$_gg$file';
    }
    return [for (final q in const ['2160p', '1080p', '720p', '480p', '360p', 'Auto']) if (bySize[q] != null) (label: q, url: bySize[q]!)];
  }

  const none = <({String label, String url})>[];
  final sub = servers.where((s) => !s.dub).firstOrNull, dub = servers.where((s) => s.dub).firstOrNull;
  final got = await Future.wait([
    sub == null ? Future.value(none) : files(sub.id).catchError((Object _) => none),
    dub == null ? Future.value(none) : files(dub.id).catchError((Object _) => none),
  ]);
  return {false: got[0], true: got[1]};
}


const _salt = 'https://animesalt.cx';

Future<AnimeStream?> _animeSalt(Anime a, int episode) async {
  final movie = a.format == 'MOVIE';
  final named = RegExp(r'season\s*(\d+)|(\d+)(?:st|nd|rd|th)\s+season', caseSensitive: false).firstMatch(_allTitles(a).join(' | '));
  final season = int.tryParse(named?.group(1) ?? named?.group(2) ?? '') ?? 1;
  final found = <String, ({List<String> names, int? year})>{};
  final kinds = <String, String>{};
  for (final t in _siteSearches(a)) {
    try {
      final html = await _get('$_salt/?s=${Uri.encodeQueryComponent(t)}', referer: '$_salt/');
      for (final art in RegExp(r'<article[^>]*>([\s\S]*?)</article>').allMatches(html)) {
        final body = art[1]!;
        final link = RegExp(r'href="(https://animesalt\.[a-z]+/(series|movies)/([^/"]+)/?)"').firstMatch(body);
        if (link == null || link[3] == 'page') continue;
        final name = RegExp(r'class="entry-title"[^>]*>([^<]+)<').firstMatch(body)?.group(1)?.trim() ?? link[3]!.replaceAll('-', ' ');
        final year = int.tryParse(RegExp(r'class="year"[^>]*>(\d{4})<').firstMatch(body)?.group(1) ?? '');
        found.putIfAbsent(link[1]!, () => (names: [_unescapeHtml(name)], year: year));
        kinds[link[1]!] = link[2]!;
      }
    } catch (_) {}
    final want = {for (final x in _allTitles(a)) _plain(x)};
    if (found.values.any((f) => f.names.any((n) => want.contains(_plain(n))))) break;
  }
  final wanted = {for (final e in found.entries) if (kinds[e.key] == (movie ? 'movies' : 'series')) e.key: e.value};
  final url = pickAnimeTitle(season > 1 ? Anime(id: a.id, romaji: a.romaji, english: a.english, native: a.native, synonyms: a.synonyms) : a, wanted.isNotEmpty ? wanted : found);
  if (url == null) return null;
  var page = url;
  if (!movie) {
    final html = await _get(url, referer: '$_salt/');
    final link = RegExp('href="(https://animesalt\\.[a-z]+/episode/[^"]*\\b${season}x$episode\\b[^"]*)"');
    final seasons = [for (final m in RegExp(r'data-post="(\d+)"\s+data-season="(\d+)"').allMatches(html)) (post: m[1]!, season: int.parse(m[2]!))];
    String? ep;
    if (seasons.isEmpty) {
      ep = link.firstMatch(html)?.group(1);
    } else {
      final s = seasons.where((s) => s.season == season).firstOrNull;
      if (s != null) {
        final list = await _get('${Uri.parse(url).origin}/wp-admin/admin-ajax.php?action=action_select_season&season=$season&post=${s.post}', referer: url);
        ep = link.firstMatch(list)?.group(1);
      }
    }
    if (ep == null) return null;
    page = ep;
  }
  final html = await _get(page, referer: '$_salt/');
  final frame = RegExp(r'src="(https://(?:as-cdn\d+\.top|ravok\.buzz)/video/([a-f0-9]+))"').firstMatch(html);
  if (frame == null) return null;
  final player = frame[1]!.split('/video/').first;
  final r = await netClient
      .post(Uri.parse('$player/player/index.php?data=${frame[2]}&do=getVideo'),
          headers: {'User-Agent': _ua, 'Referer': '$_salt/', 'Origin': player, 'X-Requested-With': 'XMLHttpRequest', 'Content-Type': 'application/x-www-form-urlencoded'},
          body: 'hash=${frame[2]}&r=${Uri.encodeQueryComponent('${Uri.parse(page).origin}/')}')
      .timeout(const Duration(seconds: 12));
  final d = json.decode(utf8.decode(r.bodyBytes, allowMalformed: true));
  final stream = d is Map ? (d['videoSource'] ?? d['securedLink']) : null;
  if (stream is! String || !stream.startsWith('http')) return null;
  final origin = Uri.parse(stream).origin;
  return AnimeStream(_source('AnimeSalt', stream, '$origin/', origin, audio: 'Hindi', hls: true));
}


const _aw = 'https://www.animeworld.ac';

Future<AnimeStream?> _animeWorld(Anime a, int episode) async {
  final found = <String, ({List<String> names, int? year})>{};
  for (final t in _siteSearches(a)) {
    try {
      final html = await _get('$_aw/filter?keyword=${Uri.encodeQueryComponent(t)}', referer: '$_aw/');
      for (final m in RegExp(r'<a\b([^>]*)>([\s\S]*?)</a>').allMatches(html)) {
        final attrs = m[1]!;
        if (!RegExp(r'''class=["'][^"']*\bname\b''').hasMatch(attrs)) continue;
        final href = RegExp(r'''href=["']([^"']+)["']''').firstMatch(attrs)?.group(1);
        if (href == null) continue;
        final names = [
          _unescapeHtml(m[2]!.replaceAll(RegExp('<[^>]+>'), '').replaceAll('&#039;', "'")).trim(),
          _unescapeHtml(RegExp(r'''data-jtitle=["']([^"']*)["']''').firstMatch(attrs)?.group(1) ?? ''),
        ];
        if (names.first.contains('(ITA)')) continue;
        found.putIfAbsent(href, () => (names: names.where((n) => n.isNotEmpty).toList(), year: null));
      }
    } catch (_) {}
    final want = {for (final x in _allTitles(a)) _plain(x)};
    if (found.values.any((f) => f.names.any((n) => want.contains(_plain(n))))) break;
  }
  final href = pickAnimeTitle(a, found);
  if (href == null) return null;
  final watch = href.startsWith('http') ? href : '$_aw$href';
  final page = await _get(watch, referer: '$_aw/');
  final csrf = RegExp(r'''csrfToken\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(page)?.group(1);
  var id = (RegExp('data-episode-num=["\']$episode["\'][^>]*data-id=["\']([^"\']+)["\']', caseSensitive: false).firstMatch(page) ??
          RegExp('data-id=["\']([^"\']+)["\'][^>]*data-episode-num=["\']$episode["\']', caseSensitive: false).firstMatch(page) ??
          RegExp('data-number=["\']$episode["\'][^>]*data-id=["\']([^"\']+)["\']', caseSensitive: false).firstMatch(page))
      ?.group(1);
  if (id == null) {
    for (final m in RegExp(r'''<a[^>]*data-id=["']([^"']+)["'][^>]*>([\s\S]*?)</a>''', caseSensitive: false).allMatches(page)) {
      final t = m[2]!.replaceAll(RegExp('<[^>]+>'), '').trim();
      if (t == '$episode' || t.contains('Ep $episode') || t.contains('Episode $episode')) {
        id = m[1];
        break;
      }
    }
  }
  if (id == null) return null;
  final ask = {'X-Requested-With': 'XMLHttpRequest', 'Origin': _aw, 'CSRF-Token': ?csrf};
  String? file;
  for (final api in const ['info', 'server']) {
    try {
      final d = json.decode(await _get('$_aw/api/episode/$api?id=$id', referer: watch, headers: ask));
      for (final k in const ['grabber', 'link']) {
        final v = d is Map ? d[k] : null;
        if (v is String && RegExp(r'^https?://', caseSensitive: false).hasMatch(v)) {
          file = v;
          break;
        }
      }
    } catch (_) {}
    if (file != null) break;
  }
  if (file == null) return null;
  final dub = !RegExp(r'SUB[_-]?ITA', caseSensitive: false).hasMatch(file) && RegExp(r'[_-]ITA(?:[_.-]|$)', caseSensitive: false).hasMatch(file);
  return AnimeStream(_source('AnimeWorld', file, '$_aw/', _aw, audio: dub ? 'Italian' : null, hls: RegExp(r'\.m3u8(\?|$)', caseSensitive: false).hasMatch(file)));
}
