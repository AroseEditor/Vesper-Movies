import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

import '../../subtitles/subtitles.dart' show SubtitleTrack, streamSubtitle;
import 'common.dart';


const _chrome137 = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';


Future<T?> _firstOf<T>(Iterable<Future<T?> Function()> jobs, Duration wait) {
  final done = Completer<T?>();
  var left = 0;
  for (final job in jobs) {
    left++;
    job().then((v) {
      if (v != null && !done.isCompleted) done.complete(v);
    }, onError: (_) {}).whenComplete(() {
      if (--left == 0 && !done.isCompleted) done.complete(null);
    });
  }
  if (left == 0) return Future.value(null);
  final giveUp = Timer(wait, () {
    if (!done.isCompleted) done.complete(null);
  });
  return done.future.whenComplete(giveUp.cancel);
}

Future<List<T>> _settle<T>(List<Future<T?> Function()> jobs, Duration grace) {
  final out = <T>[];
  final done = Completer<List<T>>();
  if (jobs.isEmpty) return Future.value(out);
  var left = jobs.length;
  Timer? timer;
  for (final job in jobs) {
    job().then((v) {
      if (v != null) {
        out.add(v);
        timer ??= Timer(grace, () {
          if (!done.isCompleted) done.complete(List.of(out));
        });
      }
    }, onError: (_) {}).whenComplete(() {
      if (--left == 0 && !done.isCompleted) {
        timer?.cancel();
        done.complete(List.of(out));
      }
    });
  }
  return done.future;
}

String? unpackJs(String html) {
  final m = RegExp(r"\}\('((?:\\'|[^'])*)',\s*(\d+),\s*(\d+),\s*'((?:\\'|[^'])*)'\.split\('\|'\)").firstMatch(html);
  if (m == null) return null;
  final payload = m[1]!;
  final radix = int.parse(m[2]!);
  var count = int.parse(m[3]!);
  final words = m[4]!.split('|');
  String enc(int n) {
    final r = n % radix;
    return (n < radix ? '' : enc(n ~/ radix)) + (r > 35 ? String.fromCharCode(r + 29) : r.toRadixString(36));
  }

  final dict = <String, String>{};
  while (count-- > 0) {
    final k = enc(count);
    dict[k] = count < words.length && words[count].isNotEmpty ? words[count] : k;
  }
  return payload.replaceAll(r"\'", "'").replaceAllMapped(RegExp(r'\b\w+\b'), (w) => dict[w[0]] ?? w[0]!);
}

String? voeStream(String html) {
  final m = RegExp(r'<script type="application/json">\["(.*?)"\]</script>').firstMatch(html);
  if (m == null) return RegExp(r'''https?://[^\s"'`]+\.m3u8[^\s"'`]*''').firstMatch(html)?[0];
  var s = m[1]!.replaceAllMapped(RegExp('[a-zA-Z]'), (c) {
    final ch = c[0]!.codeUnitAt(0);
    final top = ch <= 90 ? 90 : 122;
    final z = ch + 13;
    return String.fromCharCode(top >= z ? z : z - 26);
  });
  for (final junk in const ['@\$', '^^', '~@', '%?', '*~', '!!', '#&']) {
    s = s.split(junk).join();
  }
  try {
    final once = utf8.decode(base64.decode(base64.normalize(s)), allowMalformed: true);
    final shifted = String.fromCharCodes(once.codeUnits.map((c) => c - 3));
    final reversed = shifted.split('').reversed.join();
    final data = json.decode(utf8.decode(base64.decode(base64.normalize(reversed)), allowMalformed: true));
    final file = dig(data, ['file']) ?? dig(data, ['source']);
    return file is String ? file : null;
  } catch (_) {
    return null;
  }
}

Future<String?> _voe(String url, Map<String, String> headers) async {
  final page = await fetchText(url, headers: headers, timeout: const Duration(seconds: 8));
  var html = page;
  final next = RegExp(r'''window\.location\.href\s*=\s*['"](https?://[^'"]+)['"]''').firstMatch(page)?[1];
  if (next != null) {
    try {
      html = await fetchText(next, headers: headers, timeout: const Duration(seconds: 8));
    } catch (_) {}
  }
  return voeStream(html);
}

String? _languageName(String? raw) {
  final s = (raw ?? '').trim().toLowerCase();
  if (s.isEmpty || RegExp(r'multi|dual|und|unknown|original|default').hasMatch(s)) return null;
  const names = {
    'en': 'English', 'eng': 'English', 'english': 'English', 'hi': 'Hindi', 'hin': 'Hindi', 'hindi': 'Hindi',
    'de': 'German', 'ger': 'German', 'deu': 'German', 'german': 'German', 'deutsch': 'German',
    'ru': 'Russian', 'rus': 'Russian', 'рус': 'Russian', 'russian': 'Russian', 'uk': 'Ukrainian', 'ukr': 'Ukrainian', 'укр': 'Ukrainian',
    'it': 'Italian', 'ita': 'Italian', 'italian': 'Italian', 'italiano': 'Italian', 'hu': 'Hungarian', 'hungarian': 'Hungarian',
    'fr': 'French', 'fre': 'French', 'french': 'French', 'es': 'Spanish', 'spa': 'Spanish', 'spanish': 'Spanish',
    'ja': 'Japanese', 'jpn': 'Japanese', 'japanese': 'Japanese', 'ta': 'Tamil', 'tamil': 'Tamil', 'te': 'Telugu', 'telugu': 'Telugu',
    'ko': 'Korean', 'korean': 'Korean', 'pt': 'Portuguese', 'portuguese': 'Portuguese', 'ar': 'Arabic', 'arabic': 'Arabic',
    'tr': 'Turkish', 'turkish': 'Turkish', 'pl': 'Polish', 'polish': 'Polish', 'zh': 'Chinese', 'chinese': 'Chinese',
  };
  for (final e in names.entries) {
    if (s == e.key || s.startsWith('${e.key} ') || s.startsWith('${e.key}-') || s.startsWith('${e.key}(')) return e.value;
  }
  return raw!.trim();
}

String? _fileQuality(String raw) {
  final s = raw.trim().toLowerCase().replaceAll(RegExp(r'p$'), '');
  if (s == '4k' || s == 'uhd' || s.contains('2160')) return '2160p';
  if (s == '1440' || s.contains('1080')) return '1080p';
  for (final q in const ['720', '480', '360']) {
    if (s.contains(q)) return '${q}p';
  }
  if (s == 'cam') return null;
  return 'Auto';
}

int? _bytes(String? size) {
  final m = RegExp(r'([\d.]+)\s*([kmgt])i?b', caseSensitive: false).firstMatch(size ?? '');
  if (m == null) return null;
  const unit = {'k': 1e3, 'm': 1e6, 'g': 1e9, 't': 1e12};
  return ((double.tryParse(m[1]!) ?? 0) * unit[m[2]!.toLowerCase()]!).round();
}

class _DlFile {
  const _DlFile({required this.url, required this.quality, this.size, this.group = '', this.languages = const [], this.name = ''});
  final String url, quality, group, name;
  final String? size;
  final List<String> languages;
}

const _fileOrder = ['2160p', '1080p', '720p', '480p', '360p', 'Auto'];

List<FoundStream> _fileLinks(List<_DlFile> files, {required String source, required int minutes, Map<String, String> headers = const {}}) {
  final seconds = minutes * 60;
  final groups = <String, Map<String, _DlFile>>{};
  final langsOf = <String, List<String>>{};
  bool hevc(_DlFile f) => RegExp(r'\b(?:hevc|[hx]\.?265)\b', caseSensitive: false).hasMatch(f.name);
  for (final f in files) {
    if (!f.url.startsWith('http')) continue;
    final q = _fileQuality(f.quality);
    if (q == null) continue;
    final b = _bytes(f.size);
    if (b != null && seconds > 0 && b * 8 / seconds > 40e6) continue;
    final key = '${f.group}|${f.languages.join('+')}';
    langsOf[key] = f.languages;
    final g = groups.putIfAbsent(key, () => {});
    final had = g[q];
    if (had == null) {
      g[q] = f;
    } else {
      final better = (hevc(f) ? 1 : 0) - (hevc(had) ? 1 : 0);
      if (better < 0 || (better == 0 && (_bytes(f.size) ?? 1 << 62) < (_bytes(had.size) ?? 1 << 62))) g[q] = f;
    }
  }
  final out = <FoundStream>[];
  for (final e in groups.entries) {
    final sizes = [for (final q in _fileOrder) if (e.value[q] != null) (label: q, file: e.value[q]!)];
    if (sizes.isEmpty) continue;
    final start = sizes.where((s) => s.label == '1080p').firstOrNull ?? sizes.first;
    final group = e.key.split('|').first;
    final langs = langsOf[e.key]!;
    final name = group.isEmpty ? source : '$source $group';
    out.add(FoundStream(
      url: start.file.url,
      server: name,
      label: [name, if (start.file.size != null) start.file.size!].join(' · '),
      quality: start.label,
      type: 'mp4',
      headers: headers,
      audio: langs.length == 1 ? _languageName(langs.first) : null,
      qualities: sizes.length > 1 ? [for (final s in sizes) (label: s.label, url: s.file.url)] : const [],
    ));
  }
  return out;
}

Future<int> _minutes(FilmQuery q) async => (await getTmdbMetadata(q.id, q.isTv)).runtime;


Future<List<FoundStream>> streamrip(FilmQuery q) async {
  const base = 'https://streamrip.fun';
  final html = await fetchText('$base${q.hasEpisode ? '/tv/${q.id}/${q.season}/${q.episode}' : '/movie/${q.id}'}',
      headers: const {'User-Agent': sdkUA}, timeout: const Duration(seconds: 12));
  final files = <_DlFile>[];
  for (final m in RegExp(r'<a[^>]+href="(/get\?t=[\w-]+)"[^>]*>([\s\S]*?)</a>').allMatches(html)) {
    final inner = m[2]!;
    final spans = [for (final s in RegExp(r'<span[^>]*>([^<]+)</span>').allMatches(inner)) s[1]!.trim()];
    String cls(String c) => RegExp('$c[^"]*">([^<]+)<').firstMatch(inner)?[1]?.trim() ?? '';
    final langs = cls('line-clamp-2').split('+').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    final size = RegExp(r'\d+(?:\.\d+)?\s*[GM]B', caseSensitive: false).firstMatch(inner.replaceAll(RegExp('<[^>]+>'), ' '))?[0];
    final quality = cls('font-extrabold');
    final group = spans.length > 1 ? spans[1] : '';
    files.add(_DlFile(url: '$base${m[1]}', quality: quality, size: size, group: group, languages: langs));
  }
  final links = _fileLinks(files, source: 'StreamRip', minutes: await _minutes(q));
  final urls = {for (final f in links) ...[f.url, for (final s in f.qualities) s.url]};
  final hosts = {
    for (final (u, h) in await Future.wait([
      for (final u in urls)
        fetchRaw(u, headers: const {'User-Agent': sdkUA}, followRedirects: false, timeout: const Duration(seconds: 8))
            .then((r) => (u, Uri.tryParse(r.headers['location'] ?? '')?.host ?? ''), onError: (_) => (u, '')),
    ]))
      u: h,
  };
  bool seeks(String u) => hosts[u] != null && hosts[u]!.isNotEmpty && !hosts[u]!.endsWith('googleusercontent.com');
  final out = <FoundStream>[];
  for (final f in links) {
    final sizes = [for (final s in (f.qualities.isEmpty ? [(label: f.quality, url: f.url)] : f.qualities)) if (seeks(s.url)) s];
    if (sizes.isEmpty) continue;
    final start = sizes.where((s) => s.label == '1080p').firstOrNull ?? sizes.first;
    out.add(FoundStream(
        url: start.url, server: f.server, label: f.server, quality: start.label, type: 'mp4', headers: f.headers, audio: f.audio, qualities: sizes.length > 1 ? sizes : const []));
  }
  return out;
}

Future<List<FoundStream>> shegu(FilmQuery q) async {
  final url = q.hasEpisode ? 'https://downloads.shegu.st/tv/${q.id}/${q.season}/${q.episode}' : 'https://downloads.shegu.st/movie/${q.id}';
  try {
    final data = await fetchJson(url, headers: const {'User-Agent': _chrome137, 'Accept': 'application/json'}, timeout: const Duration(seconds: 6));
    final links = dig(data, ['links']);
    if (links is List && links.isNotEmpty) {
      final files = [
        for (final l in links)
          if (dig(l, ['url']) is String && (l['url'] as String).startsWith('http'))
            _DlFile(url: l['url'] as String, quality: '${dig(l, ['quality']) ?? '1080'}', size: str(dig(l, ['size'])), name: '${dig(l, ['filename']) ?? ''}'),
      ];
      final found = _fileLinks(files, source: 'Shegu', minutes: await _minutes(q));
      if (found.isNotEmpty) return found;
    }
  } catch (_) {}
  return _sheguMovieBox(q);
}

String? _sheguToken, _sheguDomain;
DateTime _sheguUntil = DateTime(0);

Future<List<FoundStream>> _sheguMovieBox(FilmQuery q) async {
  const api = 'https://h5-api.aoneroom.com/wefeed-h5api-bff';
  const site = 'https://moviebox.ph';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36';
  if (_sheguToken == null || DateTime.now().isAfter(_sheguUntil)) {
    final r = await fetchRaw('$api/media-player/get-domain', headers: const {'User-Agent': ua, 'Referer': '$site/', 'Origin': site}, timeout: const Duration(seconds: 4));
    if (r.statusCode != 200) return const [];
    final data = dig(json.decode(utf8.decode(r.bodyBytes)), ['data']);
    final user = r.headers['x-user'];
    final token = user == null ? null : dig(json.decode(user), ['token']);
    if (token is! String) return const [];
    _sheguToken = token;
    _sheguDomain = data is String && data.startsWith('http') ? data.replaceAll(RegExp(r'/+$'), '') : 'https://netfilm.world';
    _sheguUntil = DateTime.now().add(const Duration(hours: 1));
  }
  final token = _sheguToken!, domain = _sheguDomain!;
  final meta = await getTmdbMetadata(q.id, q.isTv);
  final title = meta.title;
  if (title.isEmpty) return const [];
  final tv = q.hasEpisode;
  final hdrs = {
    'User-Agent': ua,
    'Authorization': 'Bearer $token',
    'X-Client-Info': json.encode({'timezone': 'Asia/Dhaka'}),
    'X-Request-Lang': 'en',
  };
  final found = await fetchJson('$api/subject/search',
      method: 'POST',
      headers: {...hdrs, 'Content-Type': 'application/json', 'Referer': '$site/', 'Origin': site},
      body: json.encode({'keyword': title, 'page': 1, 'perPage': 6, 'subjectType': tv ? 2 : 1}),
      timeout: const Duration(seconds: 5));
  final items = (firstTruthy([dig(found, ['data', 'items']), dig(found, ['data', 'list'])]) as List?) ?? const [];
  if (items.isEmpty) return const [];
  String norm(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  final want = norm(title);
  String? dub(dynamic it) => RegExp(r'[[(]\s*([a-z]{3,})(?:\s+dub(?:bed)?)?\s*[\])]', caseSensitive: false).firstMatch('${dig(it, ['title']) ?? ''}')?[1];
  String bare(dynamic it) => norm('${dig(it, ['title']) ?? ''}'.replaceAll(RegExp(r'\s*[[(][^\])]*[\])]'), '').replaceAll(RegExp(r'\s+S\d+(-\d+)?\s*$', caseSensitive: false), ''));
  int? yearOf(dynamic it) => int.tryParse('${dig(it, ['year']) ?? ''}') ?? int.tryParse(RegExp(r'^\d{4}').stringMatch('${dig(it, ['releaseDate']) ?? ''}') ?? '');
  bool fits(dynamic it) {
    final have = bare(it);
    if (have.isEmpty || (!have.contains(want) && !want.contains(have))) return false;
    final y = yearOf(it);
    return tv || meta.year == null || y == null || (y - meta.year!).abs() <= 1;
  }

  final pick = items.where((it) => fits(it) && bare(it) == want && dub(it) == null).firstOrNull ??
      items.where((it) => fits(it) && dub(it) == null).firstOrNull ??
      items.where(fits).firstOrNull;
  if (pick == null) return const [];
  final id = dig(pick, ['subjectId']), path = dig(pick, ['detailPath']);
  if (id == null || path is! String) return const [];
  final se = tv ? q.season! : 0, ep = tv ? q.episode! : 0;
  final play = await fetchJson('$domain/wefeed-h5api-bff/subject/play?subjectId=$id&se=$se&ep=$ep&detailPath=${Uri.encodeComponent(path)}',
      headers: {...hdrs, 'Referer': '$domain/spa/videoPlayPage/movies/$path?id=$id&type=/movie/detail&detailSe=$se&detailEp=$ep&lang=en'},
      timeout: const Duration(seconds: 6));
  final streams = (dig(play, ['data', 'streams']) as List?) ?? const [];
  final files = [
    for (final s in streams)
      if (dig(s, ['url']) is String && (s['url'] as String).startsWith('http')) _DlFile(url: s['url'] as String, quality: '${dig(s, ['resolutions']) ?? '1080'}'),
  ];
  final language = dub(pick);
  return [
    for (final f in _fileLinks(files, source: 'Shegu', minutes: meta.runtime, headers: {'Referer': '$domain/'}))
      language == null ? f : FoundStream(url: f.url, server: f.server, label: f.label, quality: f.quality, type: f.type, headers: f.headers, audio: _languageName(language), qualities: f.qualities),
  ];
}

Future<List<FoundStream>> rivo(FilmQuery q) async {
  const api = 'https://f.rivo.st/api/source';
  const headers = {'Referer': 'https://f.rivo.st/', 'Origin': 'https://f.rivo.st'};
  final base = q.hasEpisode ? '$api/tv/${q.id}?s=${q.season}&e=${q.episode}&' : '$api/movie/${q.id}?';
  final answers = await _settle<dynamic>([
    for (final server in const [1, 2, 3, 4])
      () async {
        final j = await fetchJson('${base}server=$server', headers: {...headers, 'User-Agent': sdkUA}, timeout: const Duration(seconds: 10));
        final s = dig(j, ['sources']);
        return s is List && s.isNotEmpty ? j : null;
      },
  ], const Duration(milliseconds: 1500));
  final subs = <SubtitleTrack>[];
  final seenSubs = <String>{};
  for (final a in answers) {
    for (final s in (dig(a, ['subtitles']) as List?) ?? const []) {
      final url = dig(s, ['url']);
      if (url is! String || !seenSubs.add(url)) continue;
      final lang = '${dig(s, ['label']) ?? dig(s, ['lang']) ?? ''}';
      subs.add(streamSubtitle(subs.length + 1, 'Rivo', lang, url, format: RegExp(r'\.vtt(\?|$)|format=vtt', caseSensitive: false).hasMatch(url) ? 'vtt' : 'srt'));
    }
  }
  final out = <FoundStream>[];
  final seen = <String>{};
  for (final a in answers) {
    for (final s in (dig(a, ['sources']) as List?) ?? const []) {
      final url = dig(s, ['url']);
      if (url is! String || dig(s, ['kind']) != 'hls' || !seen.add(url)) continue;
      final label = '${dig(s, ['quality']) ?? ''}';
      final tag = RegExp(r'\(([^)]+)\)\s*$').firstMatch(label)?[1]?.trim();
      final audio = tag == null || RegExp(r'\ssub$', caseSensitive: false).hasMatch(tag) ? null : _languageName(tag);
      out.add(FoundStream(url: url, server: 'Rivo', label: label.isEmpty ? null : label, type: 'hls', headers: headers, audio: audio, subtitles: subs));
    }
  }
  return out;
}

Future<List<FoundStream>> vidrock(FilmQuery q) async {
  const base = 'https://vidrock.net';
  const key = '7f3e9c2a8b5d1f4e6a9c3b7d2e5f8a1c4b6d9e2f5a8c1b4d7e9f2a5c8b1d4e7f';
  final path = q.hasEpisode ? 'tv/${q.id}/${q.season}/${q.episode}' : 'movie/${q.id}';
  final data = await fetchJson('$base/api/$path',
      headers: const {'User-Agent': _chrome137, 'Accept': 'application/json,*/*', 'Referer': '$base/', 'Origin': base}, timeout: const Duration(seconds: 8));
  if (data is! Map || data.isEmpty) return const [];
  String? open(String sealed) {
    if (sealed.startsWith('http')) return sealed;
    try {
      final raw = base64.decode(base64.normalize(sealed.replaceAll('-', '+').replaceAll('_', '/')));
      if (raw.length < 28) return null;
      final k = Uint8List.fromList([for (var i = 0; i < key.length; i += 2) int.parse(key.substring(i, i + 2), radix: 16)]);
      final gcm = pc.GCMBlockCipher(pc.AESEngine())..init(false, pc.AEADParameters(pc.KeyParameter(k), 128, Uint8List.fromList(raw.sublist(0, 12)), Uint8List(0)));
      return utf8.decode(gcm.process(Uint8List.fromList(raw.sublist(12))));
    } catch (_) {
      return null;
    }
  }

  const headers = {'Referer': '$base/', 'Origin': base};
  final hls = <FoundStream>[], files = <FoundStream>[];
  for (final e in data.entries) {
    final v = e.value;
    final sealed = dig(v, ['url']);
    if (sealed is! String || sealed.trim().isEmpty) continue;
    final url = open(sealed.trim());
    if (url == null || !url.startsWith('http')) continue;
    final isHls = '${dig(v, ['type']) ?? ''}'.toLowerCase() == 'hls' || url.contains('.m3u8') || RegExp(r'/(master|index|playlist)\b', caseSensitive: false).hasMatch(url);
    final f = FoundStream(url: url, server: 'VidRock ${e.key}', label: '${e.key}', type: isHls ? 'hls' : 'mp4', headers: headers, audio: _languageName(str(dig(v, ['language']))));
    (isHls ? hls : files).add(f);
  }
  return [...hls, ...files];
}

Future<List<FoundStream>> movenerds(FilmQuery q) async {
  const api = 'https://api.movenerds.space/api';
  const site = 'https://movenerds.space';
  final meta = await getTmdbMetadata(q.id, q.isTv);
  if (meta.title.isEmpty) return const [];
  final params = {
    'tmdbId': q.id,
    'type': q.isTv ? 'tv' : 'movie',
    'title': meta.title,
    'language': 'en',
    if (meta.year != null) 'year': '${meta.year}',
    if (q.hasEpisode) 'season': '${q.season}',
    if (q.hasEpisode) 'episode': '${q.episode}',
  };
  final data = await fetchJson('$api/stream?${Uri(queryParameters: params).query}',
      headers: const {'User-Agent': _chrome137, 'Accept': 'application/json', 'Referer': '$site/', 'Origin': site}, timeout: const Duration(seconds: 12));
  final sources = (dig(data, ['primarySources']) as List?) ?? const [];
  final english = <FoundStream>[], others = <FoundStream>[];
  for (final s in sources) {
    var url = dig(s, ['url']);
    if (url is! String || !RegExp(r'^https?://').hasMatch(url)) continue;
    if (RegExp('kkphim', caseSensitive: false).hasMatch('${dig(s, ['id'])} ${dig(s, ['providerName'])}')) continue;
    var headers = <String, String>{
      'User-Agent': '${dig(s, ['headers', 'User-Agent']) ?? _chrome137}',
      'Referer': '${dig(s, ['headers', 'Referer']) ?? '$site/'}',
      'Origin': '${dig(s, ['headers', 'Origin']) ?? site}',
    };
    final u = Uri.tryParse(url);
    final inner = u?.queryParameters['url'];
    if (inner != null && RegExp(r'^https?://').hasMatch(inner)) {
      url = inner;
      try {
        final extra = json.decode(u!.queryParameters['headers'] ?? '');
        if (extra is Map) headers = {...headers, for (final e in extra.entries) '${e.key}': '${e.value}'};
      } catch (_) {}
    }
    final lang = _languageName(str(dig(s, ['language'])));
    final f = FoundStream(url: url, server: 'MoveNerds', label: str(dig(s, ['providerName'])), type: 'hls', headers: headers, audio: lang == 'English' ? null : lang);
    (lang == null || lang == 'English' ? english : others).add(f);
  }
  return [...english, ...others];
}

Future<List<FoundStream>> iqsmart(FilmQuery q) async {
  const streams = 'https://streams.iqsmartgames.com';
  const pro = 'https://pro.iqsmartgames.com';
  const key = 'e11a7debaaa4f5d25b671706ffe4d2acb56efbd4';
  final path = q.hasEpisode ? 'myseriesapi?tmdbid=${q.id}&season=${q.season}&epname=${q.episode}' : 'mymovieapi?tmdbid=${q.id}';
  final cat = await fetchJson('$streams/$path&key=$key', headers: const {'User-Agent': sdkUA, 'Referer': '$streams/'}, timeout: const Duration(seconds: 8));
  if (dig(cat, ['success']) is! bool) return const [];
  final slugs = [for (final d in (dig(cat, ['data']) as List?) ?? const []) if (truthy(dig(d, ['fileslug']))) '${d['fileslug']}'].take(3).toList();
  if (slugs.isEmpty) return const [];
  final hit = await _firstOf<FoundStream>([
    for (final slug in slugs)
      () async {
        final r = await fetchJson('$pro/embedhelper2.php',
            method: 'POST',
            headers: const {'User-Agent': sdkUA, 'Referer': '$pro/', 'Content-Type': 'application/x-www-form-urlencoded'},
            body: Uri(queryParameters: {'sid': slug, 'UserFavSite': '', 'currentDomain': json.encode(['streams.iqsmartgames.com'])}).query,
            timeout: const Duration(seconds: 8));
        final sealed = dig(r, ['mresult']);
        if (sealed is! String) return null;
        final id = dig(json.decode(utf8.decode(base64.decode(base64.normalize(sealed)))), ['flls']);
        if (id == null) return null;
        return _minochinos('https://minochinos.com/embed/$id', '$pro/', 'IQSmart');
      },
  ], const Duration(milliseconds: 6500));
  return [?hit];
}

Future<FoundStream?> _minochinos(String url, String referer, String server) async {
  final origin = Uri.parse(url).origin;
  final page = await fetchText(url, headers: {'User-Agent': sdkUA, 'Referer': referer}, timeout: const Duration(seconds: 8));
  final js = unpackJs(page);
  if (js == null) return null;
  final links = RegExp(r'var links=(\{.*?\});').firstMatch(js)?[1];
  if (links == null) return null;
  final map = json.decode(links);
  final pick = firstTruthy([dig(map, ['hls3']), dig(map, ['hls4']), dig(map, ['hls2'])]);
  if (pick is! String) return null;
  final playlist = pick.startsWith('/') ? '$origin$pick' : pick;
  final headers = {'Origin': origin, 'Referer': '$origin/'};
  final subs = <SubtitleTrack>[];
  for (final m in RegExp(r'\{file:"([^"]+\.(?:vtt|srt))"[^}]*label:"([^"]+)"[^}]*kind:"captions"').allMatches(js)) {
    subs.add(streamSubtitle(subs.length + 1, server, m[2]!, m[1]!, format: m[1]!.endsWith('.srt') ? 'srt' : 'vtt'));
  }
  return FoundStream(url: playlist, server: server, type: 'hls', headers: headers, subtitles: subs);
}

Future<List<FoundStream>> fireflix(FilmQuery q) async {
  const base = 'https://fireflixplayer.pages.dev';
  for (final id in const ['sf-castle', 'sf-playbox', 'sf-meowtv', 'sf-stycanine', 'sf-hexa', 'sf-yamie', 'sf-vegamovies']) {
    final params = {'sourceId': id, 'tmdbId': q.id, 'type': q.isTv ? 'tv' : 'movie', if (q.hasEpisode) 'season': '${q.season}', if (q.hasEpisode) 'episode': '${q.episode}'};
    try {
      final r = await fetchJson('$base/api/stream?${Uri(queryParameters: params).query}', headers: const {'User-Agent': _chrome137, 'Referer': '$base/'}, timeout: const Duration(seconds: 8));
      final url = dig(r, ['url']);
      if (dig(r, ['success']) != true || url is! String || url.isEmpty) continue;
      final full = url.startsWith('/') ? '$base$url' : url;
      var real = full;
      for (var i = 0; i < 3; i++) {
        final u = Uri.tryParse(real);
        final inner = u?.queryParameters['url'] ?? u?.queryParameters['u'];
        final proxy = u != null && ((u.origin == base && u.path == '/api/proxy') || (u.host.endsWith('.hf.space') && u.path.startsWith('/proxy')));
        if (!proxy || inner == null || !RegExp(r'^https?://').hasMatch(inner)) break;
        real = inner;
      }
      final subs = <SubtitleTrack>[];
      for (final s in (dig(r, ['subtitles']) as List?) ?? const []) {
        final su = dig(s, ['url']);
        if (su is! String || su.isEmpty) continue;
        subs.add(streamSubtitle(subs.length + 1, 'Fireflix', '${dig(s, ['lang']) ?? ''}', su, format: su.endsWith('.vtt') ? 'vtt' : 'srt'));
      }
      return [FoundStream(url: real, server: 'Fireflix', label: id.substring(3), type: 'hls', headers: real == full ? const {} : const {'User-Agent': _chrome137}, subtitles: subs)];
    } catch (_) {}
  }
  return const [];
}

Future<List<FoundStream>> netmirror(FilmQuery q) async {
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36';
  final ask = q.hasEpisode ? 'type=tv&se=${q.season}&ep=${q.episode}' : 'type=movie';
  final got = await _firstOf<(dynamic, String)>([
    for (final host in const ['https://net79.cc', 'https://net27.cc'])
      () async {
        final j = await fetchJson('$host/api/embed-tmdb/${q.id}?$ask', headers: {'User-Agent': ua, 'Referer': '$host/', 'Accept': 'application/json'}, timeout: const Duration(seconds: 10));
        return dig(j, ['ok']) == true ? (j, host) : null;
      },
  ], const Duration(seconds: 12));
  if (got == null) return const [];
  final (data, host) = got;
  if (q.hasEpisode) {
    final s = dig(data, ['currentSeason']), e = dig(data, ['currentEpisode']);
    if (s != null && int.tryParse('$s') != q.season) return const [];
    if (e != null && int.tryParse('$e') != q.episode) return const [];
  }
  final bySize = <String, String>{};
  for (final s in (dig(data, ['streams']) as List?) ?? const []) {
    final url = dig(s, ['url']);
    if (url is! String || !url.contains('.mp4')) continue;
    final h = int.tryParse('${dig(s, ['resolution']) ?? ''}') ?? 0;
    final label = h >= 2160 ? '2160p' : h >= 1080 ? '1080p' : h >= 720 ? '720p' : h >= 480 ? '480p' : h >= 360 ? '360p' : 'Auto';
    bySize.putIfAbsent(label, () => url);
  }
  final mp4 = dig(data, ['mp4']);
  if (bySize.isEmpty && mp4 is String && mp4.contains('.mp4')) bySize['Auto'] = mp4;
  if (bySize.isEmpty) return const [];
  const headers = {'Referer': 'https://videodownloader.site/', 'User-Agent': ua};
  final subs = <SubtitleTrack>[];
  final seen = <String>{};
  for (final c in (dig(data, ['captions']) as List?) ?? const []) {
    final u = dig(c, ['url']);
    if (u is! String || u.isEmpty) continue;
    final url = u.startsWith('/') ? '$host$u' : u;
    if (!seen.add(url)) continue;
    subs.add(streamSubtitle(subs.length + 1, 'NetMirror', '${dig(c, ['name']) ?? dig(c, ['lang']) ?? ''}', url,
        format: url.toLowerCase().contains('.vtt') ? 'vtt' : 'srt', headers: const {'Referer': 'https://videodownloader.site/'}));
  }
  final sizes = [for (final q in _fileOrder) if (bySize[q] != null) (label: q, url: bySize[q]!)];
  final start = sizes.where((s) => s.label == '1080p').firstOrNull ?? sizes.first;
  return [
    FoundStream(url: start.url, server: 'NetMirror', quality: start.label, type: 'mp4', headers: headers, subtitles: subs, qualities: sizes.length > 1 ? sizes : const []),
  ];
}

Future<List<FoundStream>> moflix(FilmQuery q) async {
  const base = 'https://moflix-stream.xyz';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Referer': '$base/'};
  dynamic boot(String html) {
    final at = html.indexOf('window.bootstrapData');
    if (at < 0) return null;
    final brace = html.indexOf('{', at);
    if (brace < 0) return null;
    final end = html.indexOf('</script>', at);
    final body = (end >= 0 ? html.substring(brace, end) : html.substring(brace)).trim().replaceAll(RegExp(r';\s*$'), '');
    try {
      return json.decode(body);
    } catch (_) {
      return null;
    }
  }

  final meta = await getTmdbMetadata(q.id, q.isTv);
  final title = meta.title;
  if (title.isEmpty) return const [];
  final search = boot(await fetchText('$base/search/${Uri.encodeComponent(title)}', headers: headers, timeout: const Duration(seconds: 10)));
  final results = [for (final r in (dig(search, ['loaders', 'searchPage', 'results']) as List?) ?? const []) if (dig(r, ['model_type']) != 'person') r];
  if (results.isEmpty) return const [];
  final tv = q.isTv;
  String norm(dynamic s) => '${s ?? ''}'.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  final want = norm(title);
  bool series(dynamic r) => truthy(dig(r, ['is_series'])) == tv;
  final pick = results.where((r) => '${dig(r, ['tmdb_id']) ?? ''}' == q.id && series(r)).firstOrNull ??
      results.where((r) => series(r) && norm(dig(r, ['name'])) == want && (dig(r, ['year']) == null || dig(r, ['year']) == meta.year)).firstOrNull ??
      results.where((r) => series(r) && norm(dig(r, ['name'])).contains(want)).firstOrNull;
  if (pick == null) return const [];
  var page = '$base/titles/${pick['id']}/${Uri.encodeComponent('${pick['name']}')}';
  if (q.hasEpisode) page += '/season/${q.season}/episode/${q.episode}';
  final data = boot(await fetchText(page, headers: headers, timeout: const Duration(seconds: 10)));
  final videos = ((q.hasEpisode ? (dig(data, ['loaders', 'episodePage', 'episode', 'videos']) ?? dig(data, ['loaders', 'titlePage', 'title', 'videos'])) : dig(data, ['loaders', 'titlePage', 'title', 'videos'])) as List?) ??
      const [];
  final free = [for (final v in videos) if (dig(v, ['src']) is String && !'${dig(v, ['name']) ?? ''}'.toLowerCase().contains('premium')) v].take(8).toList();
  if (free.isEmpty) return const [];

  Future<String?> vidara(String src) async {
    final m = RegExp(r'^https?://(?:www\.)?vidara\.[a-z]+/e/([A-Za-z0-9]+)').firstMatch(src);
    if (m == null) return null;
    final origin = Uri.parse(src).origin;
    final r = await fetchJson('$origin/api/stream',
        method: 'POST',
        headers: {...headers, 'Referer': src, 'Origin': origin, 'Content-Type': 'application/json'},
        body: json.encode({'filecode': m[1], 'device': 'web', 'codecs': <String>[]}),
        timeout: const Duration(seconds: 8));
    final u = dig(r, ['streaming_url']);
    return u is String && RegExp(r'^https?://').hasMatch(u) ? u : null;
  }

  Future<String?> own(String src) async {
    if (!RegExp(r'moflix-stream\.click/embed/').hasMatch(src)) return null;
    final js = unpackJs(await fetchText(src, headers: headers, timeout: const Duration(seconds: 8)));
    return js == null ? null : RegExp(r'''https?://[^"'\s]+\.m3u8[^"'\s]*''').firstMatch(js)?[0];
  }

  Future<String?> voe(String src) async => RegExp(r'voe\.(sx|pw)|teresapoliticallearn', caseSensitive: false).hasMatch(src) ? _voe(src, headers) : null;

  Future<(dynamic, String)?> firstWith(Future<String?> Function(String) open) async {
    for (final v in free) {
      try {
        final p = await open(v['src'] as String);
        if (p != null) return (v, p);
      } catch (_) {}
    }
    return null;
  }

  var hits = [...await Future.wait([firstWith(vidara), firstWith(own)])].whereType<(dynamic, String)>().toList();
  if (hits.isEmpty) hits = [?await firstWith(voe)];
  return [
    for (final (video, playlist) in hits)
      () {
        final origin = Uri.parse(video['src'] as String).origin;
        return FoundStream(
            url: playlist, server: 'MoFlix', label: str(dig(video, ['name'])), type: 'hls', headers: {'Referer': '$origin/', 'Origin': origin, 'User-Agent': ua}, audio: _languageName(str(dig(video, ['language']))) ?? 'German');
      }(),
  ];
}

Future<List<FoundStream>> filmpalast(FilmQuery q) async {
  const base = 'https://filmpalast.to';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Referer': '$base/'};
  final meta = await getTmdbMetadata(q.id, q.isTv);
  final title = meta.title;
  if (title.isEmpty) return const [];
  String norm(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  final want = norm(title);
  final epTail = RegExp(r'-s(\d+)e(\d+)$', caseSensitive: false);
  String two(int? n) => '${n ?? 1}'.padLeft(2, '0');
  final suffix = '-s${two(q.season)}e${two(q.episode)}';
  String? slug;
  try {
    final r = await fetchJson('$base/autocomplete.php',
        method: 'POST',
        headers: {...headers, 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', 'X-Requested-With': 'XMLHttpRequest'},
        body: 'term=${Uri.encodeComponent(title)}',
        timeout: const Duration(seconds: 8));
    final list = (dig(r, [q.isTv ? 'series' : 'movies']) as List?) ?? const [];
    final hit = list.where((i) => norm('${dig(i, ['title']) ?? ''}') == want).firstOrNull ?? list.where((i) => norm('${dig(i, ['title']) ?? ''}').contains(want)).firstOrNull;
    final url = dig(hit, ['url']);
    if (url is String && url.isNotEmpty) {
      final s = url.replaceFirst(RegExp(r'^/stream/'), '');
      slug = q.isTv ? '${s.replaceFirst(epTail, '')}$suffix' : s;
    }
  } catch (_) {}
  if (slug == null) {
    try {
      final html = await fetchText('$base/search/title/${Uri.encodeComponent(title)}', headers: headers, timeout: const Duration(seconds: 8));
      final slugs = {for (final m in RegExp(r'href="(?:https?:)?//filmpalast\.to/stream/([^"/?#]+)"', caseSensitive: false).allMatches(html)) m[1]!};
      if (q.isTv) {
        final shows = {for (final s in slugs.where(epTail.hasMatch)) s.replaceFirst(epTail, '')};
        final show = shows.where((s) => norm(s) == want).firstOrNull;
        if (show != null) slug = '$show$suffix';
      } else {
        slug = slugs.where((s) => !epTail.hasMatch(s) && norm(s) == want).firstOrNull;
      }
    } catch (_) {}
  }
  if (slug == null) return const [];
  final page = await fetchText('$base/stream/$slug', headers: headers, timeout: const Duration(seconds: 10));
  Iterable<String> both(RegExp plain, RegExp attr) => {...plain.allMatches(page).map((m) => m[0]!), ...attr.allMatches(page).map((m) => m[1]!)};
  final fire = both(RegExp(r'https?://firestream\.(?:to|site)/e/[a-zA-Z0-9_-]+'), RegExp(r'data-player-url="([^"]*firestream[^"]*)"', caseSensitive: false)).take(2);
  final voes = both(RegExp(r'https?://(?:voe\.sx|v0e\.pw|teresapoliticallearn\.com)/[a-zA-Z0-9_/-]+'), RegExp(r'data-player-url="([^"]*voe[^"]*)"', caseSensitive: false)).take(3);
  final sonic = {for (final m in RegExp(r'https?://vidsonic\.net/e/[a-z0-9]+', caseSensitive: false).allMatches(page)) m[0]!}.take(2);

  FoundStream found(String url, Map<String, String> h) => FoundStream(url: url, server: 'FilmPalast', type: 'hls', headers: h, audio: 'German');
  for (final s in sonic) {
    try {
      final html = await fetchText(s, headers: headers, timeout: const Duration(seconds: 8));
      final hex = RegExp(r"const _0x1 = '([0-9a-f|]+)'").firstMatch(html)?[1]?.split('|').join();
      if (hex == null) continue;
      final text = String.fromCharCodes([for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]).split('').reversed.join();
      if (text.startsWith('http')) return [found(text, const {})];
    } catch (_) {}
  }
  for (final v in voes) {
    try {
      final url = await _voe(v, headers);
      if (url != null) return [found(url, const {'Referer': 'https://voe.sx/', 'User-Agent': ua})];
    } catch (_) {}
  }
  for (final f in fire) {
    try {
      final id = f.split('/e/')[1].split(RegExp('[?#]')).first;
      final html = await fetchText('https://firestream.to/e/$id?parent_ref=', headers: {'User-Agent': ua, 'Referer': '$base/'}, timeout: const Duration(seconds: 8));
      final blob = RegExp(r'id="token-blob"[^>]*>(.*?)</', dotAll: true).firstMatch(html)?[1]?.trim() ?? '';
      if (blob.isEmpty) continue;
      final r = await fetchJson('https://firestream.to/api/videos/${Uri.encodeComponent(id)}/resolve',
          method: 'POST', headers: {'User-Agent': ua, 'Content-Type': 'application/json', 'Referer': 'https://firestream.to/e/$id?parent_ref='}, body: json.encode({'blob': blob}), timeout: const Duration(seconds: 8));
      final url = dig(r, ['signedVideoUrl']);
      if (url is String && url.startsWith('http')) return [found(url, const {})];
    } catch (_) {}
  }
  return const [];
}

Future<List<FoundStream>> insertunit(FilmQuery q) async {
  const base = 'https://api.insertunit.ws';
  const headers = {'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:134.0) Gecko/20100101 Firefox/134.0', 'Referer': '$base/', 'Origin': base};
  final imdb = (await getTmdbMetadata(q.id, q.isTv)).imdbId;
  if (imdb == null || imdb.isEmpty) return const [];
  final r = await fetchRaw('$base/embed/imdb/$imdb', headers: {'User-Agent': headers['User-Agent']!, 'Referer': '$base/'}, timeout: const Duration(seconds: 10));
  if (r.statusCode >= 400) return const [];
  final page = utf8.decode(r.bodyBytes, allowMalformed: true);

  dynamic jsonAfter(RegExp key, int from) {
    final m = key.firstMatch(page.substring(from));
    if (m == null) return null;
    var i = from + m.end;
    while (i < page.length && page[i].trim().isEmpty) {
      i++;
    }
    if (i >= page.length || (page[i] != '[' && page[i] != '{')) return null;
    final start = i;
    var depth = 0;
    var inString = false;
    for (; i < page.length; i++) {
      final c = page[i];
      if (inString) {
        if (c == r'\') {
          i++;
        } else if (c == '"') {
          inString = false;
        }
      } else if (c == '"') {
        inString = true;
      } else if (c == '[' || c == '{') {
        depth++;
      } else if (c == ']' || c == '}') {
        if (--depth == 0) {
          try {
            return json.decode(page.substring(start, i + 1));
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  String? field(String name, int from) => RegExp('\\b$name:\\s*"([^"]+)"').firstMatch(page.substring(from))?[1];

  List<SubtitleTrack> subsOf(dynamic cc) {
    final out = <SubtitleTrack>[];
    for (final c in cc is List ? cc : const []) {
      final url = dig(c, ['url']);
      final lang = _languageName(str(dig(c, ['name'])));
      if (url is! String || lang == null) continue;
      out.add(streamSubtitle(out.length + 1, 'InsertUnit', lang, url, format: url.toLowerCase().contains('.srt') ? 'srt' : 'vtt'));
    }
    return out;
  }

  List<FoundStream> streams(String? hls, String? dash, dynamic cc) => [
        if (hls != null) FoundStream(url: hls, server: 'InsertUnit', type: 'hls', headers: headers, audio: 'Russian', subtitles: subsOf(cc))
        else if (dash != null) FoundStream(url: dash, server: 'InsertUnit', type: 'dash', headers: headers, audio: 'Russian', subtitles: subsOf(cc)),
      ];

  final player = page.indexOf(RegExp(r'makePlayer\(\{'));
  if (!q.hasEpisode) {
    if (player < 0) return const [];
    final at = page.indexOf('source:', player);
    if (at < 0) return const [];
    return streams(field('hls', at), field('dash', at), jsonAfter(RegExp(r'\bcc:'), at));
  }
  final seasons = jsonAfter(RegExp(r'\bseasons:'), player < 0 ? 0 : player);
  if (seasons is! List) return const [];
  final season = seasons.where((s) => dig(s, ['blocked']) != true && dig(s, ['season']) == q.season).firstOrNull;
  final episodes = (dig(season, ['episodes']) as List?) ?? const [];
  bool covers(dynamic e) {
    final parts = '${dig(e, ['episode']) ?? ''}'.split('-').map((p) => int.tryParse(p.trim())).toList();
    if (parts.length == 1) return parts.first == q.episode;
    return parts.length == 2 && parts[0] != null && parts[1] != null && parts[0]! <= q.episode! && q.episode! <= parts[1]!;
  }

  final ep = episodes.where((e) => '${dig(e, ['episode']) ?? ''}'.trim() == '${q.episode}').firstOrNull ?? episodes.where(covers).firstOrNull;
  if (ep == null) return const [];
  return streams(str(dig(ep, ['hls'])), str(dig(ep, ['dash'])), dig(ep, ['cc']));
}
