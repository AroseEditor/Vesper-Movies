import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_js/flutter_js.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart' as pc;

import '../../net.dart';
import '../../playback/stream_proxy.dart' show qualityLabel;
import '../../subtitles/subtitles.dart' show SubtitleTrack, streamSubtitle;
import 'cloud_links.dart';
import 'common.dart';
import 'extra_scrapers.dart';
import 'febbox.dart';
import 'film_sources.dart' show FilmSource;

typedef Scraper = Future<List<FoundStream>> Function(FilmQuery q);

const portedSources = [
  FilmSource(id: 'cinejoy', name: 'Cinejoy', note: 'Films and shows, up to 4K', scraper: cinejoy),
  FilmSource(id: 'cno', name: 'CNO', note: 'Films and shows, up to 4K', scraper: cno),
  FilmSource(id: 'vidup', name: 'VidUp', note: 'Films and shows, up to 4K', scraper: vidup),
  FilmSource(id: '111477', name: '111477', note: 'Films and shows, as very large files (often 4K remuxes)', scraper: s111477),
  FilmSource(id: '111477p', name: '111477 (P)', note: 'The same files from 111477, through its other mirror', scraper: s111477p),
  FilmSource(id: 'vidlink', name: 'VidLink', note: 'Films and shows, as video files up to 4K', scraper: vidlink),
  FilmSource(id: 'vidbolt', name: 'VidBolt', note: 'Films and shows', scraper: vidbolt),
  FilmSource(id: 'rivestream', name: 'RiveStream', note: 'Films and shows, with many mirrors', scraper: rivestream),
  FilmSource(id: '3eyedraven', name: '3EyedRaven', note: 'Films and shows, 1080p', scraper: threeEyedRaven),
  FilmSource(id: 'vidlux', name: 'VidLux', note: 'Films and shows', scraper: vidlux),
  FilmSource(id: 'vidly', name: 'Vidly', note: 'Films and shows', scraper: vidly),
  FilmSource(id: 'purstream', name: 'PurStream', note: 'Films and shows', scraper: purstream),
  FilmSource(id: 'fsonline', name: 'FSOnline', note: 'Films and shows', scraper: fsonline),
  FilmSource(id: 'castle', name: 'Castle', note: 'Films and shows, 1080p', scraper: castle),
  FilmSource(id: 'netplayz', name: 'NetPlayz', note: 'Films and shows, 720p', scraper: netplayz),
  FilmSource(id: 'meowtv', name: 'MeowTV', note: 'Films and shows', scraper: meowtv),
  FilmSource(id: 'cinemaarmy', name: 'CinemaArmy', note: 'Films and shows, 1080p', scraper: cinemaarmy),
  FilmSource(id: 'vidzee', name: 'VidZee', note: 'Films and shows', scraper: vidzee),
  FilmSource(id: 'yastream', name: 'YaStream', note: 'Films and shows', scraper: yastream),
  FilmSource(id: 'lookmovie', name: 'LookMovie', note: 'Films and shows, 480p', scraper: lookmovie),
  FilmSource(id: 'vidcore', name: 'VidCore', note: 'Films and shows, up to 4K', scraper: vidcore),
  FilmSource(id: 'cinebros', name: 'CineBros', note: 'Films and shows, up to 4K', scraper: cinebros),
  FilmSource(id: 'thugtv', name: 'ThugTV', note: 'Films and shows, 720p', scraper: thugtv),
  FilmSource(id: 'framextv', name: 'FrameXTV', note: 'Films and shows, English audio', scraper: framextv),
  FilmSource(id: 'lmscript', name: 'LMScript', note: 'Films, up to 1080p', scraper: lmscript, filmsOnly: true),
  FilmSource(id: 'vidqueen', name: 'VidQueen', note: 'Films, as video files', scraper: vidqueen, filmsOnly: true),
  FilmSource(id: 'watchout', name: 'WatchOut', note: 'Shows, 720p', scraper: watchout, showsOnly: true),
  FilmSource(id: 'vidspark', name: 'VidSpark', note: 'Shows, 1080p', scraper: vidspark, showsOnly: true),
  FilmSource(id: 'willow', name: 'Willow', note: 'Films and shows, as video files', scraper: willow),
  FilmSource(id: 'trendimovies', name: 'TrendiMovies', note: 'Films and shows, as 1080p video files', scraper: trendimovies),
  FilmSource(id: 'vidvault', name: 'VidVault', note: 'Films and shows, as 1080p video files', scraper: vidvault),
  FilmSource(id: 'torrentio', name: 'Torrentio', note: 'Films and shows, as video files (streamed, not peer-to-peer)', scraper: torrentio),
  FilmSource(id: 'braflix', name: 'BraFlix', note: 'Films and shows, as video files', scraper: braflix),
  FilmSource(id: 'moviebox', name: 'MovieBox', note: 'Films and shows, as video files (often 360p first)', scraper: moviebox),
  FilmSource(id: 'vixsrc', name: 'VixSrc', note: 'Films and shows, Italian audio first', scraper: vixsrc),
  FilmSource(id: 'anizone', name: 'AniZone', note: 'Anime only: titles TMDB lists as Japanese animation', scraper: anizone),
  FilmSource(id: 'anv', name: 'ANV', note: 'Anime only: titles TMDB lists as Japanese animation', scraper: anv),
  FilmSource(id: '123anime', name: '123Anime', note: 'Anime only: titles TMDB lists as Japanese animation', scraper: anime123),
  FilmSource(id: 'hexa', name: 'Hexa', note: 'Films and shows', scraper: hexa),
  FilmSource(id: 'cinesrc', name: 'CineSrc', note: 'Films and shows', scraper: cinesrc),
  FilmSource(id: 'mapple', name: 'Mapple', note: 'Films and shows, from 6 servers', scraper: mapple),
  FilmSource(id: 'streamrip', name: 'StreamRip', note: 'Films and shows, as very large files (often 4K remuxes, several languages)', scraper: streamrip),
  FilmSource(id: 'rivo', name: 'Rivo', note: 'Films and shows, from 4 servers, with subtitles', scraper: rivo),
  FilmSource(id: 'vidrock', name: 'VidRock', note: 'Films and shows', scraper: vidrock),
  FilmSource(id: 'movenerds', name: 'MoveNerds', note: 'Films and shows', scraper: movenerds),
  FilmSource(id: 'iqsmart', name: 'IQSmart', note: 'Films and shows, with subtitles', scraper: iqsmart),
  FilmSource(id: 'fireflix', name: 'Fireflix', note: 'Films and shows', scraper: fireflix),
  FilmSource(id: 'netmirror', name: 'NetMirror', note: 'Films and shows, as video files up to 1080p', scraper: netmirror),
  FilmSource(id: 'shegu', name: 'Shegu', note: 'Films and shows, as video files up to 1080p', scraper: shegu),
  FilmSource(id: 'moflix', name: 'MoFlix', note: 'Films and shows, German audio', scraper: moflix),
  FilmSource(id: 'filmpalast', name: 'FilmPalast', note: 'Films and shows, German audio', scraper: filmpalast),
  FilmSource(id: 'insertunit', name: 'InsertUnit', note: 'Films and shows, Russian audio', scraper: insertunit),
  FilmSource(id: 'bikiniflix', name: 'BikiniFlix', note: 'Films and shows', scraper: bikiniflix),
  FilmSource(id: '4movies', name: '4Movies', note: 'Films and shows', scraper: fourMovies),
  FilmSource(id: 'hdhub', name: 'HDHub', note: 'Films and shows, as video files', scraper: hdhub),
  FilmSource(id: 'cinezo', name: 'Cinezo', note: 'Films and shows', scraper: cinezo),
  FilmSource(id: 'cyneva', name: 'Cyneva', note: 'Films and shows', scraper: cyneva),
  FilmSource(id: 'streamlyfun', name: 'StreamlyFun', note: 'Films and shows', scraper: streamlyFun),
  FilmSource(id: 'reeflix', name: 'ReeFlix', note: 'Films and shows', scraper: reeflix),
  FilmSource(id: 'play4u', name: 'Play4u', note: 'Films and shows', scraper: play4u),
  FilmSource(id: 'cinemaos', name: 'CinemaOS', note: 'Films and shows, with many servers', scraper: cinemaOS),
  FilmSource(id: 'vidy', name: 'Vidy', note: 'Films and shows', scraper: vidy),
  FilmSource(id: 'xpass', name: 'XPass', note: 'Films and shows', scraper: xpass),
  FilmSource(id: 'fusionmovies', name: 'FusionMovies', note: 'Films and shows', scraper: fusionMovies),
  FilmSource(id: 'hicine', name: 'Hicine', note: 'Films and shows, as video files', scraper: hicine),
  FilmSource(id: '4khdhub', name: '4KHDHub', note: 'Films and shows, as video files up to 4K', scraper: fourKHDHub),
  FilmSource(id: 'vegamovies', name: 'Vegamovies', note: 'Films and shows, as video files up to 4K', scraper: vegamovies),
  FilmSource(id: 'subsl', name: 'SubSL', note: 'Films and shows, as video files', scraper: subSL),
  FilmSource(id: 'tattooin', name: 'Tattooin', note: 'Films and shows, Russian audio, as video files', scraper: tattooin),
  FilmSource(id: 'febbox', name: 'FebBox', note: 'Films and shows from your own FebBox account, up to 4K', scraper: febbox, ready: febboxReady),
  FilmSource(id: 'hdhub4u', name: 'HDHub4u', note: 'Films and shows, Bollywood and Hollywood, as video files', scraper: hdhub4u),
  FilmSource(id: 'rogmovies', name: 'RogMovies', note: 'Films and shows, as video files', scraper: rogmovies),
  FilmSource(id: 'moviesdrive', name: 'MoviesDrive', note: 'Films and shows, as video files up to 4K', scraper: moviesdrive),
  FilmSource(id: 'bollyflix', name: 'BollyFlix', note: 'Films and shows, Bollywood, as video files', scraper: bollyflix),
  FilmSource(id: 'movies4u', name: 'Movies4u', note: 'Films and shows, as video files', scraper: movies4u),
  FilmSource(id: 'hdmovie2', name: 'HDMovie2', note: 'Films and shows, as video files', scraper: hdmovie2),
  FilmSource(id: 'skymovies', name: 'SkyMovies', note: 'Films and shows, as video files', scraper: skymovies),
  FilmSource(id: 'filmycab', name: 'FilmyCab', note: 'Films and shows, Bollywood, as video files', scraper: filmycab),
  FilmSource(id: 'uhdmovies', name: 'UHDMovies', note: 'Films and shows, as video files up to 4K', scraper: uhdmovies),
  FilmSource(id: 'topmovies', name: 'TopMovies', note: 'Films and shows, as video files', scraper: topmovies),
  FilmSource(id: 'moviesmod', name: 'MoviesMod', note: 'Films and shows, as video files', scraper: moviesmod),
  FilmSource(id: 'downloadhub', name: 'DownloadHub', note: 'Films and shows, Bollywood and South Indian, as video files', scraper: downloadhub),
  FilmSource(id: 'streamingcommunity', name: 'StreamingCommunity', note: 'Films and shows, Italian audio first', scraper: streamingcommunity),
];

Future<List<FoundStream>> vidlink(FilmQuery q) async {
  const base = 'https://vidlink.pro';
  const headers = {'User-Agent': sdkUA, 'Origin': base, 'Referer': '$base/'};
  try {
    final encData = await fetchJson('https://enc-dec.app/api/enc-vidlink?text=${q.id}', timeout: const Duration(seconds: 6));
    if (encData is! Map || encData['status'] != 200 || encData['result'] is! String) return const [];
    final token = encData['result'] as String;
    final basePath = q.hasEpisode ? '$base/api/b/tv/$token/${q.season}/${q.episode}' : '$base/api/b/movie/$token';

    final out = <FoundStream>[];
    final seen = <String>{};

    for (final url in [basePath, '$basePath?multiLang=0']) {
      if (out.isNotEmpty) break;
      final http.Response res;
      try {
        res = await fetchRaw(url, headers: headers, timeout: const Duration(seconds: 10));
      } catch (_) {
        continue;
      }
      if (res.statusCode == 429) break;
      if (res.statusCode < 200 || res.statusCode >= 300) continue;
      final data = (() { try { return json.decode(utf8.decode(res.bodyBytes, allowMalformed: true)); } catch (_) { return null; } })();
      final stream = dig(data, ['stream']);
      if (stream is! Map) continue;

      final playlist = stream['playlist'];
      if (playlist is String && playlist.isNotEmpty && seen.add(playlist)) {
        final isDash = stream['type'] == 'dash' || stream['deliveryType'] == 'dash' || playlist.contains('.mpd');
        final res0 = dig(stream, ['playbackMetadata', 'resolutions', 0]);
        final quality = res0 is int ? '${res0}p' : 'Auto';
        final hdrs = <String, String>{...headers};
        if (stream['playlistHeaders'] is Map) {
          for (final e in (stream['playlistHeaders'] as Map).entries) { hdrs['${e.key}'] = '${e.value}'; }
        }
        out.add(FoundStream(url: playlist, server: 'VidLink ${isDash ? 'DASH' : 'HLS'}', quality: quality, type: isDash ? 'dash' : 'hls', headers: hdrs));
      }

      final qualities = stream['qualities'];
      if (qualities is Map) {
        final file = vidlinkFiles(qualities);
        if (file != null && seen.add(file.url)) out.add(file);
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

FoundStream? vidlinkFiles(Map<dynamic, dynamic> qualities) {
  int size(String key) => key.toLowerCase() == '4k' ? 2160 : (int.tryParse(RegExp(r'\d+').firstMatch(key)?[0] ?? '') ?? 0);
  final files = <({int size, String url, Map<String, String> headers, String type})>[];
  final seenUrls = <String>{}, seenSizes = <int>{};
  for (final e in qualities.entries) {
    final key = '${e.key}';
    final qData = e.value;
    if (qData is! Map) continue;
    final url = qData['url'];
    final n = size(key);
    if (url is! String || url.isEmpty || n <= 0 || !seenUrls.add(url) || !seenSizes.add(n)) continue;
    final hdrs = <String, String>{'User-Agent': 'libmpv'};
    if (qData['headers'] is Map) {
      for (final h in (qData['headers'] as Map).entries) {
        hdrs['${h.key}'] = '${h.value}';
      }
    }
    files.add((size: n, url: url, headers: hdrs, type: (qData['type'] as String?) ?? 'mp4'));
  }
  if (files.isEmpty) return null;
  files.sort((a, b) => b.size - a.size);
  String label(int n) => n >= 2160 ? '4K' : '${n}p';
  final start = files.where((f) => f.size == 1080).firstOrNull ?? files.where((f) => f.size < 1080).firstOrNull ?? files.last;
  return FoundStream(
    url: start.url,
    server: 'VidLink ${label(files.first.size)}',
    quality: label(start.size),
    type: start.type,
    headers: start.headers,
    qualities: files.length > 1 ? [for (final f in files) (label: label(f.size), url: f.url)] : const [],
  );
}

Future<List<FoundStream>> vidbolt(FilmQuery q) async {
  const base = 'https://vidbolt.xyz';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Referer': '$base/', 'Origin': base, 'Accept': 'application/json, text/plain, */*', 'Accept-Language': 'en-US,en;q=0.9'};
  const playback = {'User-Agent': ua, 'Referer': '$base/', 'Origin': base};
  final target = q.hasEpisode ? '$base/api/resolve?type=tv&id=${q.id}&season=${q.season}&episode=${q.episode}' : '$base/api/resolve?type=movie&id=${q.id}';
  String kind(dynamic k, String u) => (firstTruthy([k]) as String?) ?? (u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'));
  try {
    final res = await fetchRaw(target, headers: headers, timeout: const Duration(seconds: 25));
    if (res.statusCode >= 300) return const [];
    final data = (() {
      try {
        return json.decode(res.body);
      } catch (_) {
        return null;
      }
    })();
    final stream = dig(data, ['stream']);
    if (!truthy(stream)) return const [];
    final sv = stream['server'];
    final name = sv is String && sv.isNotEmpty ? sv[0].toUpperCase() + sv.substring(1) : 'Direct';
    final out = <FoundStream>[];
    final seen = <String>{};
    if (stream['sources'] is List) {
      for (final item in stream['sources'] as List) {
        final u = dig(item, ['url']);
        if (u is! String || u.isEmpty || !seen.add(u)) continue;
        var quality = truthy(item['quality']) ? '${item['quality']}'.trim() : 'Auto';
        if (RegExp(r'^\d+$').hasMatch(quality)) quality = '${quality}p';
        out.add(FoundStream(url: u, server: 'VidBolt - $name', quality: quality, type: kind(item['kind'], u), headers: playback, audio: audioOf(item['language'])));
      }
    }
    final u = stream['url'];
    if (u is String && u.isNotEmpty && seen.add(u)) {
      out.add(FoundStream(
        url: u,
        server: 'VidBolt - $name',
        quality: '${firstTruthy([stream['quality']]) ?? 'Auto'}',
        type: kind(stream['kind'], u),
        headers: playback,
        audio: audioOf(stream['language']),
      ));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

const _cArray = [
  '4Z7lUo', 'gwIVSMD', 'PLmz2elE2v', 'Z4OFV0', 'SZ6RZq6Zc', 'zhJEFYxrz8', 'FOm7b0', 'axHS3q4KDq', 'o9zuXQ', '4Aebt',
  'wgjjWwKKx', 'rY4VIxqSN', 'kfjbnSo', '2DyrFA1M', 'YUixDM9B', 'JQvgEj0', 'mcuFx6JIek', 'eoTKe26gL', 'qaI9EVO1rB', '0xl33btZL',
  '1fszuAU', 'a7jnHzst6P', 'wQuJkX', 'cBNhTJlEOf', 'KNcFWhDvgT', 'XipDGjST', 'PCZJlbHoyt', '2AYnMZkqd', 'HIpJh', 'KH0C3iztrG',
  'W81hjts92', 'rJhAT', 'NON7LKoMQ', 'NMdY3nsKzI', 't4En5v', 'Qq5cOQ9H', 'Y9nwrp', 'VX5FYVfsf', 'cE5SJG', 'x1vj1',
  'HegbLe', 'zJ3nmt4OA', 'gt7rxW57dq', 'clIE9b', 'jyJ9g', 'B5jXjMCSx', 'cOzZBZTV', 'FTXGy', 'Dfh1q1', 'ny9jqZ2POI',
  'X2NnMn', 'MBtoyD', 'qz4Ilys7wB', '68lbOMye', '3YUJnmxp', '1fv5Imona', 'PlfvvXD7mA', 'ZarKfHCaPR', 'owORnX', 'dQP1YU',
  'dVdkx', 'qgiK0E', 'cx9wQ', '5F9bGa', '7UjkKrp', 'Yvhrj', 'wYXez5Dg3', 'pG4GMU', 'MwMAu', 'rFRD5wlM',
];

int _i32(int x) => ((x & 0xFFFFFFFF) ^ 0x80000000) - 0x80000000;

int _u32(int x) => x & 0xFFFFFFFF;

int _shl(int a, int b) => _i32(_i32(a) << (b & 31));

int _ushr(int a, int b) => _u32(a) >> (b & 31);

String _hex8(int v) => (v < 0 ? '-${(-v).toRadixString(16)}' : v.toRadixString(16)).padLeft(8, '0');

String _riveInner(String s) {
  var t = 0;
  for (var n = 0; n < s.length; n++) {
    final r = s.codeUnitAt(n);
    t = _u32(r + _shl(t, 6) + _shl(t, 16) - t);
    final i = _u32(_shl(t, n % 5) | _ushr(t, 32 - (n % 5)));
    t = _i32(t ^ _u32(i ^ (_shl(r, n % 7) | _ushr(r, 8 - (n % 7)))));
    t = _u32(t + _i32(_ushr(t, 11) ^ _shl(t, 3)));
  }
  t = _i32(t ^ _ushr(t, 15));
  t = _u32((65535 & t) * 49842 + _shl((_ushr(t, 16) * 49842) & 65535, 16));
  t = _i32(t ^ _ushr(t, 13));
  t = _u32((65535 & t) * 40503 + _shl((_ushr(t, 16) * 40503) & 65535, 16));
  t = _i32(t ^ _ushr(t, 16));
  return _hex8(t);
}

String _riveOuter(String s) {
  var n = _i32(3735928559 ^ s.length);
  for (var e = 0; e < s.length; e++) {
    final r = s.codeUnitAt(e);
    final rXor = (_i32(131 * e + 89) ^ _shl(r, e % 5)) & 255;
    final r2 = r ^ rXor;
    n = _i32(_u32(_shl(n, 7) | _ushr(n, 25)) ^ r2);
    final idx = (65535 & n) * 60205;
    final o2 = _shl(_ushr(n, 16) * 60205, 16);
    n = _u32(idx + o2);
    n = _i32(n ^ _ushr(n, 11));
  }
  n = _i32(n ^ _ushr(n, 15));
  n = _u32((65535 & n) * 49842 + _shl(_ushr(n, 16) * 49842, 16));
  n = _i32(n ^ _ushr(n, 13));
  n = _u32((65535 & n) * 40503 + _shl(_ushr(n, 16) * 40503, 16));
  n = _i32(n ^ _ushr(n, 16));
  n = _u32((65535 & n) * 10196 + _shl(_ushr(n, 16) * 10196, 16));
  return _hex8(_i32(n ^ _ushr(n, 15)));
}

String riveSecretKey(String? e) {
  if (e == null) return 'rive';
  try {
    final r = e;
    final String t;
    final int n;
    final num_ = num.tryParse(r);
    if (num_ == null) {
      final sum = r.codeUnits.fold<int>(0, (a, c) => a + c);
      t = _cArray[sum % _cArray.length];
      n = (sum % r.length) ~/ 2;
    } else {
      final i = num_.toInt();
      t = _cArray[i % _cArray.length];
      n = (i % r.length) ~/ 2;
    }
    return base64.encode(utf8.encode(_riveOuter(_riveInner(r.substring(0, n) + t + r.substring(n)))));
  } catch (_) {
    return 'topSecret';
  }
}

Future<List<FoundStream>> rivestream(FilmQuery q) async {
  const defaults = ['apex', 'pulse', 'solstice', 'quasar', 'horizon', 'primevids', 'flowcast', 'asiacloud', 'citadel', 'hindicast', 'guru'];
  final movie = !q.hasEpisode;
  final key = riveSecretKey(q.id);
  final referer = movie
      ? 'https://www.rivestream.app/watch?type=movie&id=${q.id}'
      : 'https://www.rivestream.app/watch?type=tv&id=${q.id}&season=${q.season}&episode=${q.episode}';
  List<dynamic> services;
  try {
    final res = await fetchJson('https://www.rivestream.app/api/backendfetch?requestID=VideoProviderServices&secretKey=${Uri.encodeComponent(riveSecretKey(null))}',
        headers: const {'User-Agent': sdkUA, 'Referer': 'https://www.rivestream.app/', 'Accept': 'application/json, text/plain, */*'}, timeout: const Duration(seconds: 6));
    final d = dig(res, ['data']);
    services = d is List && d.isNotEmpty ? d : defaults;
  } catch (_) {
    services = defaults;
  }
  Future<List<FoundStream>> one(String service) async {
    try {
      final cb = service == 'primevids' || service == 'citadel' ? '&cb=${DateTime.now().millisecondsSinceEpoch ~/ 3000000}' : '';
      final params = movie
          ? 'requestID=movieVideoProvider&id=${q.id}&service=$service$cb&secretKey=${Uri.encodeComponent(key)}'
          : 'requestID=tvVideoProvider&id=${q.id}&season=${q.season}&episode=${q.episode}&service=$service$cb&secretKey=${Uri.encodeComponent(key)}';
      final res = await fetchJson('https://www.rivestream.app/api/backendfetch?$params',
          headers: {'User-Agent': sdkUA, 'Referer': referer, 'Accept': 'application/json, text/plain, */*'}, timeout: const Duration(seconds: 10));
      final sources = dig(res, ['data', 'sources']);
      if (sources is! List) return const [];
      return [
        for (final item in sources)
          if (truthy(dig(item, ['url'])))
            FoundStream(
              url: '${item['url']}',
              server: 'Rive (${firstTruthy([item['source']]) ?? service})',
              quality: '${firstTruthy([item['quality']]) ?? 'Auto'}',
              type: () {
                final f = '${item['format'] ?? ''}'.toLowerCase(), u = '${item['url']}'.toLowerCase();
                return f == 'hls' || f == 'm3u8' || u.contains('.m3u8') || u.contains('.txt') ? 'hls' : 'mp4';
              }(),
              headers: {'User-Agent': sdkUA, 'Referer': referer},
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  final all = await Future.wait(services.map((s) => one('$s')));
  return [for (final l in all) ...l];
}

Future<List<FoundStream>> threeEyedRaven(FilmQuery q) async {
  const base = 'https://3eyedraven.watch';
  const apiBase = 'https://3eyedraven.watch/api';
  String absolute(String url) {
    if (url.isEmpty) return '';
    if (RegExp(r'^https?://').hasMatch(url)) return url;
    return '$base${url.startsWith('/') ? '' : '/'}$url';
  }

  final meta = await getTmdbMetadata(q.id, q.hasEpisode);
  if (meta.title.isEmpty) return const [];
  final identifier = '${slugify(meta.title)}-${q.id}';
  final url = q.hasEpisode ? '$apiBase/stream/$identifier?season=${q.season}&episode=${q.episode}' : '$apiBase/stream/$identifier';
  final headers = {'User-Agent': getUA(), 'Accept': 'application/json', 'Referer': '$base/', 'Origin': base};
  try {
    final res = await fetchRaw(url, headers: headers, timeout: const Duration(seconds: 15));
    if (res.statusCode >= 300) return const [];
    final stream = dig(json.decode(res.body), ['stream']);
    final u = dig(stream, ['url']);
    if (u is! String || u.isEmpty) return const [];
    final streamUrl = absolute(u);
    if (!RegExp(r'^https?://').hasMatch(streamUrl)) return const [];
    return [FoundStream(url: streamUrl, headers: headers, server: '3eyedraven', quality: '1080p', type: stream['format'] == 'hls' ? 'hls' : 'mp4')];
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> vidlux(FilmQuery q) async {
  const base = 'https://vidlux.xyz';
  const key = 'vidlux-stream-encryption-2026-secure-key';
  const playback = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  const servers = [
    ('robot', 'Robot'), ('titan', 'Titan'), ('spider', 'Spider'), ('dragon', 'Dragon'), ('quasar', 'Quasar'), ('vidfast', 'Flux'),
    ('rocket', 'Aether'), ('star', 'Star'), ('bolt', 'Bolt'), ('quilox', 'Quilox'), ('vidrock', 'Nova'), ('dubai', 'Dubai'),
    ('magic', 'Magic'), ('vixsrc', 'Aura'), ('astra', 'Astra'),
  ];
  dynamic decrypt(String b64) {
    try {
      final k = Uint8List.fromList(crypto.sha256.convert(utf8.encode(key)).bytes);
      final raw = base64.decode(b64);
      final iv = Uint8List.fromList(raw.sublist(0, 12));
      final data = Uint8List.fromList(raw.sublist(12));
      final gcm = pc.GCMBlockCipher(pc.AESEngine())..init(false, pc.AEADParameters(pc.KeyParameter(k), 128, iv, Uint8List(0)));
      return json.decode(utf8.decode(gcm.process(data)));
    } catch (_) {
      return null;
    }
  }

  final tv = q.hasEpisode;
  final embedUrl = tv ? '$base/embed/tv/${q.id}/${q.season}/${q.episode}' : '$base/embed/movie/${q.id}';
  String? token;
  try {
    final html = await fetchText(embedUrl, headers: const {'User-Agent': sdkUA, 'Referer': '$base/'}, timeout: const Duration(seconds: 8));
    token = (RegExp(r'(\d{13}\.[a-f0-9]{8}\.[a-f0-9]{64})', caseSensitive: false).firstMatch(html) ??
        RegExp(r'''requestToken["\\'\s:]+([a-zA-Z0-9._-]+)''', caseSensitive: false).firstMatch(html))?[1];
  } catch (_) {}
  if (token == null) return const [];
  final query = Uri(queryParameters: {'id': q.id, 'type': tv ? 'tv' : 'movie', '_t': token, if (tv) ...{'season': '${q.season}', 'episode': '${q.episode}'}}).query;
  final out = <FoundStream>[];
  final seen = <String>{};
  for (final (id, name) in servers) {
    try {
      final res = await fetchRaw('$base/api/extract/$id?$query',
          headers: {'Accept': '*/*', 'Accept-Language': 'en-US,en;q=0.9', 'User-Agent': sdkUA, 'Referer': embedUrl, 'Origin': base}, timeout: const Duration(seconds: 10));
      if (res.statusCode >= 300) continue;
      dynamic data;
      try {
        data = json.decode(res.body);
      } catch (_) {
        continue;
      }
      if (truthy(dig(data, ['encrypted'])) && truthy(dig(data, ['data']))) data = decrypt('${data['data']}');
      if (data == null) continue;
      final streams = dig(data, ['streams']) is List ? data['streams'] as List : (dig(data, ['sources']) is List ? data['sources'] as List : const []);
      for (final item in streams) {
        var u = firstTruthy([dig(item, ['file']), dig(item, ['url'])]);
        if (u is! String) continue;
        if (u.startsWith('/')) u = '$base$u';
        if (!u.startsWith('http') || !seen.add(u)) continue;
        var quality = '${firstTruthy([item['quality']]) ?? 'Auto'}';
        if (RegExp(r'^\d+$').hasMatch(quality.trim())) quality = '${quality}p';
        final type = (firstTruthy([item['type']]) as String?) ?? (u.contains('.mpd') ? 'dash' : (u.contains('.m3u8') ? 'hls' : 'mp4'));
        out.add(FoundStream(url: u, server: 'VidLux - $name', quality: quality, type: type, headers: playback));
      }
      if (out.isNotEmpty) break;
    } catch (_) {}
  }
  return out;
}

int _qn(String q) => int.tryParse(RegExp(r'\d+').stringMatch(q) ?? '') ?? 0;

Future<List<({String url, String quality})>?> _variants(String master, Map<String, String> headers, Duration timeout, {bool bandwidth = false, bool Function(String)? skip}) async {
  try {
    return hlsVariantsOf(await fetchText(master, headers: headers, timeout: timeout), master, bandwidth: bandwidth, skip: skip);
  } catch (_) {
    return null;
  }
}

dynamic vidlyDecrypt(String sealed) {
  if (!sealed.startsWith('v1.')) return null;
  try {
    const secret = r'vY7#qL2!mZ9@wK4$';
    final bytes = base64.decode(base64.normalize(sealed.substring(3).replaceAll('-', '+').replaceAll('_', '/')));
    final salt = bytes.sublist(0, 12);
    final c = Uint8List.fromList(bytes.sublist(12));
    final keys = <int>[];
    for (var s = 0; s < 4; s++) {
      var n = _u32(0x811c9dc5 ^ (0x9e3779b9 * s));
      for (final ch in secret.codeUnits) {
        n = _u32((n ^ ch) * 0x1000193);
      }
      for (final b in salt) {
        n = _u32((n ^ b) * 0x1000193);
      }
      keys.add(n);
    }
    var sKey = keys[0], nKey = keys[1], lKey = keys[2], aKey = keys[3];
    var r = 0;
    for (var i = 0; i < c.length; i++) {
      if ((3 & i) == 0) {
        lKey = _u32(lKey);
        aKey = _u32(aKey);
        sKey = _u32(sKey);
        nKey = _u32(nKey);
        var e = _i32(sKey + nKey);
        sKey = _i32(nKey ^ (nKey >> 9));
        nKey = _i32(lKey + _i32(lKey << 3));
        aKey = _i32(aKey + 1);
        e = _i32(e + aKey);
        lKey = _i32(_i32(_i32(lKey << 21) | (lKey >> 11)) + e);
        r = _u32(e);
      }
      c[i] ^= (r >> ((3 & i) * 8)) & 255;
    }
    return json.decode(utf8.decode(c, allowMalformed: true));
  } catch (_) {
    return null;
  }
}

Future<List<FoundStream>> vidly(FilmQuery q) async {
  const base = 'https://vidly.pro';
  const headers = {
    'User-Agent': sdkUA,
    'Referer': '$base/',
    'Origin': base,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };
  const playback = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  bool invalid(String? u) => u == null || u.isEmpty || RegExp(r'tiles|thumbs?|sprite', caseSensitive: false).hasMatch(u);
  final target = q.hasEpisode ? '$base/tv/${q.id}/${q.season}/${q.episode}?preview=1' : '$base/movie/${q.id}?preview=1';
  try {
    final html = await fetchText(target, headers: headers, timeout: const Duration(seconds: 10));
    final out = <FoundStream>[];
    final seen = <String>{};
    final sealed = RegExp(r'v1\.[a-zA-Z0-9_-]{100,}').firstMatch(html)?[0];
    if (sealed != null) {
      final data = vidlyDecrypt(sealed);
      if (dig(data, ['streams']) is List) {
        final label = '${firstTruthy([dig(data, ['provider', 'label'])]) ?? 'Vidly'}';
        for (final stream in data['streams'] as List) {
          final u = dig(stream, ['url']);
          if (u is! String || !u.startsWith('http') || invalid(u)) continue;
          if (u.contains('.m3u8')) {
            final vs = await _variants(u, playback, const Duration(seconds: 6), bandwidth: true, skip: invalid);
            if (vs != null && vs.isNotEmpty) {
              for (final v in vs) {
                if (invalid(v.url) || !seen.add(v.url)) continue;
                out.add(FoundStream(url: v.url, server: 'Vidly - $label (${v.quality})', quality: v.quality, type: 'hls', headers: playback, audio: audioOf(stream['language'])));
              }
              continue;
            }
          }
          if (!seen.add(u)) continue;
          var quality = truthy(stream['quality']) ? '${stream['quality']}'.trim() : 'Auto';
          if (RegExp(r'^\d+$').hasMatch(quality)) quality = '${quality}p';
          final type = (firstTruthy([stream['type']]) as String?) ?? (u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'));
          out.add(FoundStream(
            url: u,
            server: 'Vidly - $label${truthy(stream['language']) ? ' (${stream['language']})' : ''}',
            quality: quality,
            type: type,
            headers: playback,
            audio: audioOf(stream['language']),
          ));
        }
      }
    }
    if (out.isEmpty) {
      final m = RegExp(r'''https?://[^"'\\<>\s]+/media/([a-zA-Z0-9_-]+)/thumbs''', caseSensitive: false).firstMatch(html);
      if (m != null) {
        final master = '${m[0]!.split('/media/').first}/media/${m[1]}/index.m3u8';
        final vs = await _variants(master, playback, const Duration(seconds: 6), bandwidth: true, skip: invalid);
        if (vs != null && vs.isNotEmpty) {
          for (final v in vs) {
            if (invalid(v.url) || !seen.add(v.url)) continue;
            out.add(FoundStream(url: v.url, server: 'Vidly - Direct (${v.quality})', quality: v.quality, type: 'hls', headers: playback));
          }
        } else if (!invalid(master) && seen.add(master)) {
          out.add(FoundStream(url: master, server: 'Vidly - Direct', type: 'hls', headers: playback));
        }
      }
    }
    out.sort((a, b) => _qn(b.quality) - _qn(a.quality));
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> purstream(FilmQuery q) async {
  const domain = 'https://purstream.ad';
  const apiBase = 'https://api.purstream.ad/api/v1';
  const headers = {
    'User-Agent': sdkUA,
    'Accept': 'application/json, text/plain, */*',
    'Referer': '$domain/',
    'Origin': domain,
    'X-Requested-With': 'XMLHttpRequest',
    'Sec-Fetch-Dest': 'empty',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Site': 'same-site',
  };
  final tv = q.hasEpisode;
  final type = tv ? 'tv' : 'movie';
  try {
    final meta = await getTmdbMetadata(q.id, tv);
    if (meta.titles.isEmpty) return const [];
    final title = meta.titles.first;
    final search = await fetchJson('$apiBase/search-bar/search/${Uri.encodeComponent(title)}', headers: headers, timeout: const Duration(seconds: 10));
    final items = (dig(search, ['data', 'items', 'movies', 'items']) as List?) ?? const [];
    final lower = title.toLowerCase();
    var match = items.cast<dynamic>().firstWhere(
          (i) =>
              dig(i, ['type']) == type &&
              (dig(i, ['title']) as String?)?.toLowerCase() == lower &&
              (meta.year == null || ((dig(i, ['release_date']) as String?)?.startsWith('${meta.year}') ?? false)),
          orElse: () => null,
        );
    match ??= items.cast<dynamic>().firstWhere((i) => dig(i, ['type']) == type, orElse: () => null);
    if (!truthy(dig(match, ['id']))) return const [];
    final url = tv ? '$apiBase/stream/${match['id']}/episode?season=${q.season}&episode=${q.episode}' : '$apiBase/stream/${match['id']}';
    final js = await fetchJson(url, headers: headers, timeout: const Duration(seconds: 10));
    final sources = dig(js, ['data', 'items', 'sources']);
    if (dig(js, ['type']) != 'success' || sources is! List || sources.isEmpty) return const [];
    final chosen = sources.firstWhere((s) => truthy(dig(s, ['stream_url'])), orElse: () => null);
    if (chosen == null) return const [];
    return [
      FoundStream(
        url: chosen['stream_url'] as String,
        headers: const {'User-Agent': sdkUA, 'Referer': '$domain/'},
        server: 'purstream',
        quality: '${firstTruthy([chosen['source_name']]) ?? 'Auto'}',
        type: (firstTruthy([chosen['format']]) as String?) ?? 'hls',
      ),
    ];
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> fsonline(FilmQuery q) async {
  const origin = 'https://www3.fsonline.app';
  const ajax = '$origin/wp-admin/admin-ajax.php';
  const headers = {'User-Agent': sdkUA, 'Origin': origin, 'Referer': '$origin/'};
  final tv = q.hasEpisode;
  try {
    final meta = await getTmdbMetadata(q.id, tv);
    if (meta.titles.isEmpty) return const [];
    final query = meta.titles.first + (meta.year != null ? ' ${meta.year}' : '');
    final searchHtml = await fetchText('$origin/?s=${Uri.encodeComponent(query)}', headers: headers);
    final folder = tv ? 'seriale' : 'film';
    final link = RegExp('href=["\'](https?://www3\\.fsonline\\.app/$folder/([^"\'/]+)/)["\']', caseSensitive: false).firstMatch(searchHtml);
    if (link == null) return const [];
    final target = tv ? '$origin/episoade/${link[2]!.replaceAll(RegExp(r'-\d{4}$'), '')}-sezonul-${q.season}-episodul-${q.episode}/' : link[1]!;
    final pageHtml = await fetchText(target, headers: headers);
    final movieId = (RegExp(r'''movie-id=['"]([^'"]+)['"]''').firstMatch(pageHtml) ?? RegExp(r'movie-id=([^ >]+)').firstMatch(pageHtml))?[1];
    if (movieId == null) return const [];
    final ajaxHtml = await fetchText(ajax,
        method: 'POST',
        headers: {
          ...headers,
          'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': target,
        },
        body: 'action=lazy_player&movieID=$movieId');
    final out = <FoundStream>[];
    var idx = 0;
    while ((idx = ajaxHtml.indexOf('data-vs="', idx)) != -1) {
      final embedStart = idx + 9;
      final embedEnd = ajaxHtml.indexOf('"', embedStart);
      final embedUrl = ajaxHtml.substring(embedStart, embedEnd);
      final spanStart = ajaxHtml.indexOf('<span>', embedEnd);
      final spanEnd = ajaxHtml.indexOf('</span>', spanStart);
      if (spanStart < 0 || spanEnd < 0) break;
      final label = ajaxHtml.substring(spanStart + 6, spanEnd).trim().toLowerCase();
      if (label.contains('filesun')) {
        try {
          final rHtml = await fetchText(embedUrl, headers: const {'Referer': origin, 'User-Agent': sdkUA});
          final m = RegExp(r'''file:\s*["'](https?://[^"']+\.m3u8[^"']*)["']''').firstMatch(rHtml) ??
              RegExp(r'''["']?file["']?:\s*["'](https?://[^"']+)["']''').firstMatch(rHtml);
          if (m != null) {
            out.add(FoundStream(
              url: m[1]!.replaceAll(r'\/', '/'),
              server: 'FSOnline - FileSuN',
              type: 'hls',
              headers: {'Referer': embedUrl, 'Origin': 'https://player.fsonline.app', 'User-Agent': sdkUA},
            ));
          }
        } catch (_) {}
      }
      idx = spanEnd;
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> castle(FilmQuery q) async {
  const castleBase = 'https://api.hlowb.com';
  const pkg = 'com.external.castle';
  const channel = 'IndiaA';
  const client = '1';
  const lang = 'en-US';
  const suffix = 'T!BgJB';
  const apkSignKey = 'ED0955EB04E67A1D9F3305B95454FED485261475';
  const working = {'User-Agent': 'okhttp/4.9.3', 'Accept': 'application/json', 'Accept-Language': 'en-US,en;q=0.9', 'Connection': 'Keep-Alive', 'Referer': castleBase};
  const playback = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36',
    'Accept': 'video/webm,video/ogg,video/*;q=0.9,application/ogg;q=0.7,audio/*;q=0.6,*/*;q=0.5',
    'Accept-Language': 'en-US,en;q=0.9',
    'Accept-Encoding': 'identity',
    'Connection': 'keep-alive',
    'Sec-Fetch-Dest': 'video',
    'Sec-Fetch-Mode': 'no-cors',
    'Sec-Fetch-Site': 'cross-site',
    'DNT': '1',
  };
  const qualityMap = {1: '480p', 2: '720p', 3: '1080p'};

  Future<String> request(String url, {String method = 'GET', Map<String, String> headers = const {}, String? body}) async {
    final r = await fetchRaw(url, method: method, headers: {...working, ...headers}, body: body);
    if (r.statusCode < 200 || r.statusCode >= 300) throw HttpError(r.statusCode, url);
    return r.body;
  }

  Uint8List deriveKey(String b64) {
    final material = [...base64.decode(b64), ...ascii.encode(suffix)];
    if (material.length < 16) material.addAll(List.filled(16 - material.length, 0));
    return Uint8List.fromList(material.take(16).toList());
  }

  dynamic decrypted(String text, String securityKey) {
    var cipher = text.trim();
    if (cipher.isEmpty) throw const FormatException('Empty response');
    try {
      final j = json.decode(cipher);
      if (j is Map && j['data'] is String) cipher = (j['data'] as String).trim();
    } catch (_) {}
    final key = deriveKey(securityKey);
    final plain = utf8.decode(aesCbcDecrypt(key, key, base64.decode(cipher)));
    return json.decode(plain.replaceAllMapped(RegExp(r':(\s*)(-?\d{16,})(\s*[,}\]])'), (m) => ':${m[1]}"${m[2]}"${m[3]}'));
  }

  Map dataBlock(dynamic o) => o is Map && o['data'] is Map ? o['data'] as Map : (o is Map ? o : const {});

  int qualityValue(String? quality) {
    if (quality == null || quality.isEmpty) return 0;
    var s = quality.toLowerCase().replaceFirst(RegExp(r'^(sd|hd|fhd|uhd|4k)\s*'), '').replaceFirst(RegExp(r'p$'), '').trim();
    if (s == '4k' || s == '2160') return 2160;
    final n = int.tryParse(RegExp(r'^-?\d+').stringMatch(s) ?? '') ?? 0;
    return n > 0 ? n : 0;
  }

  final tv = q.season != null && q.season != 0 && q.episode != null && q.episode != 0;
  final season = q.season ?? 0, episode = q.episode ?? 0;
  try {
    final tmdb = await tmdbJson('/${tv ? 'tv' : 'movie'}/${q.tmdbId}', query: {'append_to_response': 'external_ids'});
    final title = '${(tv ? tmdb['name'] : tmdb['title']) ?? ''}';
    final date = '${(tv ? tmdb['first_air_date'] : tmdb['release_date']) ?? ''}';
    final year = date.isNotEmpty ? int.tryParse(date.split('-').first) : null;

    final keyRes = json.decode(await request('$castleBase/v0.1/system/getSecurityKey/1?channel=$channel&clientType=$client&lang=$lang'));
    if (keyRes['code'] != 200 || !truthy(keyRes['data'])) return const [];
    final securityKey = '${keyRes['data']}';

    final term = year != null ? '$title $year' : title;
    final sp = {'channel': channel, 'clientType': client, 'keyword': term, 'lang': lang, 'mode': '1', 'packageName': pkg, 'page': '1', 'size': '30'};
    final search = decrypted(await request('$castleBase/film-api/v1.1.0/movie/searchByKeyword?${Uri(queryParameters: sp).query}'), securityKey);
    final rows = (dataBlock(search)['rows'] as List?) ?? const [];
    if (rows.isEmpty) return const [];
    final want = title.toLowerCase();
    String? movieId;
    for (final item in rows) {
      final it = '${firstTruthy([item['title'], item['name']]) ?? ''}'.toLowerCase();
      if (it.isNotEmpty && (it.contains(want) || want.contains(it))) {
        final id = firstTruthy([item['id'], item['redirectId'], item['redirectIdStr']]);
        if (id != null) {
          movieId = '$id';
          break;
        }
      }
    }
    movieId ??= '${firstTruthy([rows.first['id'], rows.first['redirectId'], rows.first['redirectIdStr']]) ?? ''}';
    if (movieId.isEmpty) return const [];

    Future<dynamic> details(String id) async =>
        decrypted(await request('$castleBase/film-api/v1.1/movie?channel=$channel&clientType=$client&lang=$lang&movieId=$id&packageName=$pkg'), securityKey);
    var det = await details(movieId);
    if (tv) {
      final seasons = (dataBlock(det)['seasons'] as List?) ?? const [];
      final s = seasons.firstWhere((x) => dig(x, ['number']) == season, orElse: () => null);
      if (s != null && truthy(s['movieId']) && '${s['movieId']}' != movieId) {
        movieId = '${s['movieId']}';
        det = await details(movieId);
      }
    }
    final episodes = (dataBlock(det)['episodes'] as List?) ?? const [];
    String? episodeId;
    if (tv) {
      final ep = episodes.firstWhere((x) => dig(x, ['number']) == episode, orElse: () => null);
      if (ep != null && truthy(ep['id'])) episodeId = '${ep['id']}';
    } else if (episodes.isNotEmpty) {
      episodeId = '${episodes.first['id']}';
    }
    if (episodeId == null) return const [];
    final epObj = episodes.firstWhere((x) => '${dig(x, ['id'])}' == episodeId, orElse: () => null);
    final tracks = (dig(epObj, ['tracks']) as List?) ?? const [];
    const resolution = 2;

    List<({String name, String url, String quality, String? audio})> process(dynamic videoData, String langInfo, [String? audio]) {
      final data = dataBlock(videoData);
      final videoUrl = data['videoUrl'];
      if (!truthy(videoUrl)) return const [];
      final quality = qualityMap[resolution] ?? '${resolution}p';
      if (data['videos'] is List) {
        return [
          for (final v in data['videos'] as List)
            () {
              final qq = '${firstTruthy([v['resolutionDescription'], v['resolution']]) ?? quality}'.replaceFirst(RegExp(r'^(SD|HD|FHD)\s+', caseSensitive: false), '');
              return (name: 'Castle $langInfo - $qq', url: '${firstTruthy([v['url']]) ?? videoUrl}', quality: qq, audio: audio);
            }(),
        ];
      }
      return [(name: 'Castle $langInfo - $quality', url: '$videoUrl', quality: quality, audio: audio)];
    }

    var all = <({String name, String url, String quality, String? audio})>[];
    for (var i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      final langName = '${firstTruthy([t['languageName'], t['abbreviate']]) ?? 'Lang${i + 1}'}';
      if (truthy(t['existIndividualVideo']) && truthy(t['languageId'])) {
        try {
          final p = {
            'apkSignKey': apkSignKey, 'channel': channel, 'clientType': client, 'episodeId': episodeId, 'lang': lang,
            'languageId': '${t['languageId']}', 'mode': '1', 'movieId': movieId, 'packageName': pkg, 'resolution': '$resolution',
          };
          all.addAll(process(decrypted(await request('$castleBase/film-api/v1.9.1/movie/getVideo?${Uri(queryParameters: p).query}'), securityKey), '[$langName]', truthy(t['languageName']) ? audioOf('${t['languageName']}') : null));
        } catch (_) {}
      }
    }
    if (all.isEmpty) {
      final body = json.encode({
        'mode': '1', 'appMarket': 'GuanWang', 'clientType': '1', 'woolUser': 'false', 'apkSignKey': apkSignKey, 'androidVersion': '13',
        'movieId': movieId, 'episodeId': episodeId, 'isNewUser': 'true', 'resolution': '$resolution', 'packageName': pkg,
      });
      final r = await request('$castleBase/film-api/v2.0.1/movie/getVideo2?clientType=$client&packageName=$pkg&channel=$channel&lang=$lang',
          method: 'POST', headers: const {'Content-Type': 'application/json'}, body: body);
      all = process(decrypted(r, securityKey), '[Shared]');
    }
    all.sort((a, b) => qualityValue(b.quality) - qualityValue(a.quality));
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final s in all) {
      if (s.url.isEmpty || !seen.add(s.url)) continue;
      out.add(FoundStream(
        url: s.url,
        server: s.name,
        quality: s.quality,
        type: s.url.contains('.m3u8') ? 'hls' : (s.url.contains('.mpd') ? 'dash' : 'mp4'),
        headers: playback,
        audio: s.audio,
      ));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Uint8List aesCbcDecrypt(Uint8List key, Uint8List iv, Uint8List data) {
  final c = pc.PaddedBlockCipherImpl(pc.PKCS7Padding(), pc.CBCBlockCipher(pc.AESEngine()))
    ..init(false, pc.PaddedBlockCipherParameters<pc.ParametersWithIV<pc.KeyParameter>, Null>(pc.ParametersWithIV(pc.KeyParameter(key), iv), null));
  return c.process(data);
}

Future<List<FoundStream>> netplayz(FilmQuery q) async {
  const apiBase = 'https://api.hwnou.com';
  final key = Uint8List.fromList(utf8.encode('fJATm*kgfJT!BgJB'));
  const okhttp = 'okhttp/3.2.0';
  const apkSignKey = 'ED0955EB04E67A1D9F3305B95454FED485261475';
  const streamHeaders = {'User-Agent': sdkUA, 'Referer': 'https://thugtv.online/', 'Origin': 'https://thugtv.online'};

  Future<dynamic> hwnou(String url, {String method = 'GET', String? body}) async {
    try {
      final res = await fetchRaw(url,
          method: method,
          body: body,
          headers: {'Accept': '*/*', 'Accept-Language': 'en-US,en;q=0.9', 'User-Agent': okhttp, if (body != null) 'Content-Type': 'application/json;charset=utf-8'});
      if (res.statusCode >= 300 || res.body.isEmpty) return null;
      final text = utf8.decode(aesCbcDecrypt(key, key, base64.decode(res.body.trim()))).trim();
      final quoted = text.replaceAllMapped(RegExp(r'(?<=[:\[,]\s*)(\d{16,})(?=\s*[,\]}])'), (m) => '"${m[1]}"');
      return json.decode(quoted);
    } catch (_) {
      return null;
    }
  }

  final tv = q.hasEpisode;
  final epNum = tv ? (q.episode ?? 1) : 1;
  final meta = await getTmdbMetadata(q.id, tv);
  final title = meta.title;
  if (title.isEmpty) return const [];
  try {
    final kw = Uri.encodeComponent(title.toLowerCase().replaceAll(' ', '+'));
    final search = await hwnou(
        '$apiBase/film-api/v2.1.2/movie/searchByKeyword?keyword=$kw&page=1&size=20&mode=1&secure=0&channel=IndiaA&appMarket=GuanWang&packageName=com.external.castle&clientType=1');
    final rows = (dig(search, ['data', 'rows']) as List?) ?? const [];
    final candidates = rows.where((r) => (dig(r, ['movieType']) == 2) == !tv).toList();
    if (candidates.isEmpty) return const [];
    final match = candidates.firstWhere((r) => '${dig(r, ['title']) ?? ''}'.toLowerCase() == title.toLowerCase(), orElse: () => candidates.first);
    final movieId = match['id'];
    if (movieId == null) return const [];
    final details = await hwnou('$apiBase/film-api/v2.1.2/movie?movieId=$movieId&packageName=com.external.castle&clientType=1');
    final episodes = (dig(details, ['data', 'episodes']) as List?) ?? const [];
    if (episodes.isEmpty) return const [];
    final ep = tv ? episodes.firstWhere((x) => num.tryParse('${dig(x, ['number'])}') == epNum, orElse: () => episodes.first) : episodes.first;
    final all = (dig(ep, ['videos']) as List?) ?? const [];
    final free = all.where((v) => v != null && v['premiumProPermission'] == false).toList()
      ..sort((a, b) => ((b['resolution'] as num?) ?? 0).compareTo((a['resolution'] as num?) ?? 0));
    final video = free.isNotEmpty ? free.first : (all.isNotEmpty ? all.first : null);
    if (video == null) return const [];
    final tracks = (dig(ep, ['tracks']) as List?) ?? const [];
    final pref = tracks.firstWhere((t) => dig(t, ['languageId']) == 1003, orElse: () => tracks.isNotEmpty ? tracks.first : null);
    final languageId = dig(pref, ['languageId']);
    final body = json.encode({
      'appMarket': 'GuanWang',
      'woolUser': 'false',
      'isp': 'Android',
      'useVipCdn': 'false',
      'movieId': movieId,
      'episodeId': ep['id'],
      'isNewUser': 'true',
      'resolution': video['resolution'],
      'mode': '1',
      'clientType': '1',
      'apkSignKey': apkSignKey,
      'androidVersion': '11',
      'networkType': 'NETWORK_WIFI',
      'packageName': 'com.external.castle',
      'languageId': languageId,
    });
    final stream = await hwnou('$apiBase/film-api/v2.0.7/movie/getVideo2?clientType=1&packageName=PKG&channel=CHANNEL&lang=en-US', method: 'POST', body: body);
    final videoUrl = dig(stream, ['data', 'videoUrl']);
    if (videoUrl is! String || videoUrl.isEmpty) return const [];
    final quality = '${firstTruthy([video['resolutionDescription']]) ?? (truthy(video['resolution']) ? '${video['resolution']}p' : 'Auto')}';
    final type = videoUrl.contains('.m3u8') ? 'hls' : (videoUrl.contains('.mpd') ? 'dash' : 'mp4');
    return [FoundStream(url: videoUrl, server: 'NetPlayz - $quality', quality: quality, type: type, headers: streamHeaders)];
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> meowtv(FilmQuery q) async {
  const base = 'https://api.meowtv.ru';
  const decApi = 'https://enc-dec.app/api';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Origin': 'https://meowtv.ru', 'Referer': 'https://meowtv.ru/', 'Accept': 'application/json, text/plain, */*', 'Accept-Language': 'en-US,en;q=0.9'};
  const servers = [('acme', 'Acme', false), ('dcloud', 'Dcloud', false), ('tik', 'TCloud', false), ('ipcloud', 'IPcloud', false), ('turkce', 'Türkçe', true), ('hindi', 'Hindi', false), ('english', 'English', false)];
  final tv = q.hasEpisode;
  final ticketRes = await fetchRaw('$base/streams/ticket', method: 'POST', headers: headers).then<dynamic>((r) => r.statusCode < 300 ? json.decode(r.body) : null, onError: (Object _) => null);
  final ticket = dig(ticketRes, ['ticket']);
  if (!truthy(ticket)) return const [];
  final rh = {...headers, 'X-Stream-Ticket': '$ticket'};

  List<({String url, String quality, String type})> extract(dynamic r) {
    final out = <({String url, String quality, String type})>[];
    String t(dynamic given, String u) => (firstTruthy([given]) as String?) ?? (u.contains('.m3u8') ? 'hls' : 'mp4');
    if (r is String && RegExp(r'^https?://').hasMatch(r)) {
      out.add((url: r, quality: 'Auto', type: t(null, r)));
    } else if (dig(r, ['url']) is String) {
      out.add((url: r['url'] as String, quality: '${firstTruthy([r['quality']]) ?? 'Auto'}', type: t(r['type'], r['url'] as String)));
    } else if (dig(r, ['sources']) is List) {
      for (final s in r['sources'] as List) {
        final u = dig(s, ['url']);
        if (u is String && u.isNotEmpty) out.add((url: u, quality: '${firstTruthy([s['quality']]) ?? 'Auto'}', type: t(s['type'], u)));
      }
    } else if (truthy(dig(r, ['stream']))) {
      final st = r['stream'];
      final u = st is String ? st : dig(st, ['url']);
      if (u is String && u.isNotEmpty) out.add((url: u, quality: '${firstTruthy([dig(st, ['quality'])]) ?? 'Auto'}', type: t(null, u)));
    }
    return out;
  }

  final responses = await Future.wait([
    for (final (id, label, movieOnly) in servers)
      if (!tv || !movieOnly)
        () async {
          try {
            final url = tv ? '$base/streams/tv/${q.id}/${q.season}/${q.episode}?s=$id' : '$base/streams/movie/${q.id}?s=$id';
            final res = await fetchRaw(url, headers: rh);
            if (res.statusCode >= 300) return null;
            final data = json.decode(res.body);
            final dec = await fetchRaw('$decApi/dec-meowtv', method: 'POST', headers: const {'Content-Type': 'application/json', 'User-Agent': ua}, body: json.encode({'data': data}));
            if (dec.statusCode >= 300) return null;
            final dj = json.decode(dec.body);
            return dig(dj, ['status']) == 200 ? (label, dj['result']) : null;
          } catch (_) {
            return null;
          }
        }(),
  ]);
  final out = <FoundStream>[];
  final seen = <String>{};
  for (final r in responses) {
    if (r == null || !truthy(r.$2)) continue;
    for (final item in extract(r.$2)) {
      if (!seen.add(item.url)) continue;
      out.add(FoundStream(
        url: item.url,
        server: 'MeowTV - ${r.$1}',
        quality: item.quality,
        type: item.type,
        headers: const {'Referer': 'https://meowtv.ru/', 'Origin': 'https://meowtv.ru', 'User-Agent': ua},
      ));
    }
  }
  return out;
}

Future<List<FoundStream>> cinemaarmy(FilmQuery q) async {
  const base = 'https://cinema.army';
  const apiBase = '$base/api';
  const hmacKey = 'a2cfc9eaa2a3690b5d4f6b5f958dbdeae52a097283d375bd253ee7c7062524f5';
  const xorKey = 'f16a6b92fcd6eed3e9476297f893f2505c32f79bc6efef9b6c95496aa5914548';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  const servers = [('cookiebakers', 'CookieBakers'), ('tcloud', 'TCloud'), ('ipcloud', 'IPCloud'), ('dcloud', 'DCloud'), ('tidb', 'TIDB')];
  final tv = q.hasEpisode;
  final minute = DateTime.now().millisecondsSinceEpoch ~/ 1000 ~/ 60;
  final token = crypto.Hmac(crypto.sha256, utf8.encode(hmacKey)).convert(utf8.encode('${q.id}:$minute')).toString();
  final headers = {
    'User-Agent': ua,
    'Accept': 'application/json',
    'Accept-Language': 'en-US,en;q=0.9',
    'Cache-Control': 'no-cache',
    'Pragma': 'no-cache',
    'Referer': tv ? '$base/watch?id=${q.id}&type=tv&season=${q.season}&episode=${q.episode}' : '$base/watch?id=${q.id}&type=movie',
    'Origin': base,
    'Sec-Ch-Ua': '"Chromium";v="131", "Not_A Brand";v="24"',
    'Sec-Ch-Ua-Mobile': '?0',
    'Sec-Ch-Ua-Platform': '"Windows"',
    'Sec-Fetch-Dest': 'empty',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Site': 'same-origin',
    'Priority': 'u=1, i',
    'X-Stream-Token': token,
  };
  String decryptUrl(String enc) {
    if (enc.startsWith('http://') || enc.startsWith('https://')) return enc;
    try {
      final d = base64.decode(enc);
      return String.fromCharCodes([for (var i = 0; i < d.length; i++) d[i] ^ xorKey.codeUnitAt(i % xorKey.length)]);
    } catch (_) {
      return enc;
    }
  }

  final results = await Future.wait([
    for (final (key, label) in servers)
      () async {
        try {
          final path = tv ? '/$key/tv/${q.id}/${q.season}/${q.episode}' : '/$key/movie/${q.id}';
          final res = await fetchRaw('$apiBase$path', method: 'POST', headers: headers, body: '');
          if (res.statusCode != 200) return null;
          final enc = dig(json.decode(res.body), ['stream', 'url']);
          if (!truthy(enc)) return null;
          final u = decryptUrl('$enc');
          if (!RegExp(r'^https?://').hasMatch(u)) return null;
          return FoundStream(
            url: u,
            headers: const {'User-Agent': ua, 'Referer': '$base/', 'Origin': base},
            server: 'CinemaArmy ($label)',
            quality: '1080p',
            type: u.contains('.m3u8') ? 'hls' : 'mp4',
          );
        } catch (_) {
          return null;
        }
      }(),
  ]);
  return results.nonNulls.toList();
}

Future<List<FoundStream>> vidzee(FilmQuery q) async {
  const base = 'https://core.vidzee.wtf';
  const player = 'https://player.vidzee.wtf';
  const services = ['dcloud', 'ipcloud', 'tik', 'v6:Hindi', '3AHindi'];
  const headers = {'User-Agent': sdkUA, 'Accept': 'application/json, text/plain, */*', 'Referer': '$player/', 'Origin': player};
  final movie = !q.hasEpisode;
  final results = await Future.wait(services.map((service) async {
    final url = movie ? '$base/streams/movie/${q.id}?s=$service' : '$base/streams/tv/${q.id}/${q.season}/${q.episode}?s=$service';
    final res = await fetchJson(url, headers: headers, timeout: const Duration(seconds: 6)).catchError((Object _) => null);
    final u = dig(res, ['url']);
    if (u is! String || u.isEmpty) return null;
    final h = res['headers'];
    return FoundStream(
      url: u,
      server: 'VidZee ($service)',
      quality: '${firstTruthy([res['language']]) ?? 'Auto'}',
      type: u.contains('.m3u8') ? 'hls' : 'mp4',
      headers: {'User-Agent': sdkUA, 'Referer': '$player/', 'Origin': player, if (h is Map) for (final e in h.entries) '${e.key}': '${e.value}'},
      audio: audioOf(res['language']) ?? (service.contains('Hindi') ? 'Hindi' : null),
    );
  }));
  return results.nonNulls.toList();
}

Map<String, String> _proxyHeaders(dynamic item) {
  final h = dig(item, ['behaviorHints', 'proxyHeaders', 'request']);
  return h is Map ? {for (final e in h.entries) '${e.key}': '${e.value}'} : const {};
}

String _type(String url) => url.contains('.m3u8') ? 'hls' : 'mp4';

Future<List<FoundStream>> yastream(FilmQuery q) async {
  const base = 'https://yastream.tamthai.de';
  final path = q.hasEpisode ? '/stream/series/tmdb:${q.id}:${q.season}:${q.episode}.json' : '/stream/movie/tmdb:${q.id}.json';
  final res = await fetchJson('$base$path').catchError((Object _) => null);
  final streams = dig(res, ['streams']);
  if (streams is! List || streams.isEmpty) return const [];
  return [
    for (final item in streams)
      if (truthy(dig(item, ['url'])))
        FoundStream(
          url: item['url'] as String,
          server: 'YaStream - ${truthy(item['name']) ? '${item['name']}'.replaceAll('\n', ' ') : 'Server'}',
          type: _type(item['url'] as String),
          headers: _proxyHeaders(item),
        ),
  ];
}

Future<List<FoundStream>> lookmovie(FilmQuery q) async {
  const domains = ['https://www.lookmovie2.to', 'https://lookmovie2.to', 'https://lookmovie.foundation'];
  const headersBase = {'User-Agent': sdkUA, 'Accept-Language': 'en-US,en;q=0.9'};
  final storageRe = RegExp(r'''window\[['"](?:movie|show)_storage['"]\]\s*=\s*\{([^}]+)\}''', dotAll: true);
  final idMovieRe = RegExp(r'''['"]?(?:id_movie|movieId)['"]?\s*[:=]\s*['"]?(\d+)['"]?''', caseSensitive: false);
  final seasonsRe = RegExp(r'seasons\s*:\s*(\[[\s\S]+?\])\s*[,}]');
  final tv = q.hasEpisode;
  final typeStr = tv ? 'shows' : 'movies';
  final s = '${q.season}', e = '${q.episode}';

  String? episodeIdFast(String html) {
    final sm = storageRe.firstMatch(html);
    if (sm != null) {
      final ss = seasonsRe.firstMatch(sm[1]!);
      if (ss != null) {
        try {
          final seasons = json.decode(ss[1]!) as List;
          final season = seasons.firstWhere((x) => '${dig(x, ['season']) ?? dig(x, ['meta', 'season'])}' == s, orElse: () => null);
          if (season != null) {
            final eps = season['episodes'];
            dynamic ep;
            if (eps is List) {
              ep = eps.firstWhere((x) => '${dig(x, ['episode'])}' == e, orElse: () => null);
            } else if (eps is Map) {
              ep = eps[e] ?? eps.values.firstWhere((x) => '${dig(x, ['episode'])}' == e, orElse: () => null);
            }
            if (ep != null) return '${ep['id_episode'] ?? ep['id']}';
          }
        } catch (_) {}
      }
    }
    final splitRe = RegExp(r'''id_episode['"]?\s*[:=]\s*['"]?(\d+)['"]?''', caseSensitive: false);
    final ms = splitRe.allMatches(html).toList();
    for (var i = 0; i < ms.length; i++) {
      final before = html.substring(i == 0 ? 0 : ms[i - 1].end, ms[i].start);
      final after = html.substring(ms[i].end, i + 1 < ms.length ? ms[i + 1].start : html.length);
      final context = (before.length > 300 ? before.substring(before.length - 300) : before) + (after.length > 300 ? after.substring(0, 300) : after);
      if (RegExp('[\'"]?episode[\'"]?\\s*[:=]\\s*[\'"]?$e[\'"]?', caseSensitive: false).hasMatch(context) &&
          RegExp('[\'"]?season[\'"]?\\s*[:=]\\s*[\'"]?$s[\'"]?', caseSensitive: false).hasMatch(context)) {
        return ms[i][1];
      }
    }
    final am = RegExp('data-season=["\']$s["\'][^>]*?data-episode=["\']$e["\'][^>]*?data-id=["\'](\\d+)["\']', caseSensitive: false).firstMatch(html) ??
        RegExp('data-episode=["\']$e["\'][^>]*?data-season=["\']$s["\'][^>]*?data-id=["\'](\\d+)["\']', caseSensitive: false).firstMatch(html);
    return am?[1];
  }

  try {
    final tmdb = await tmdbJson('/${tv ? 'tv' : 'movie'}/${q.id}', timeout: const Duration(seconds: 3));
    final title = (firstTruthy([dig(tmdb, ['title']), dig(tmdb, ['name'])]) as String?) ?? '';
    final date = '${firstTruthy([dig(tmdb, ['first_air_date']), dig(tmdb, ['release_date'])]) ?? ''}';
    final year = date.length >= 4 ? date.substring(0, 4) : date;
    if (title.isEmpty) return const [];

    Map? match;
    String? base;
    for (final b in domains) {
      try {
        final h = {...headersBase, 'Accept': 'application/json', 'Referer': '$b/', 'X-Requested-With': 'XMLHttpRequest'};
        final data = await fetchJson('$b/api/v1/$typeStr/do-search/?q=${Uri.encodeComponent(title)}', headers: h, timeout: const Duration(seconds: 4));
        final results = dig(data, ['result']);
        if (results is List && results.isNotEmpty) {
          match = (results.firstWhere((r) => '${dig(r, ['year'])}' == year, orElse: () => null) ??
              results.firstWhere((r) => (dig(r, ['title']) as String?)?.toLowerCase() == title.toLowerCase(), orElse: () => null) ??
              results.first) as Map?;
          if (match != null) {
            base = b;
            break;
          }
        }
      } catch (_) {}
    }
    if (match == null || base == null || !truthy(match['slug'])) return const [];

    final headers = {...headersBase, 'Accept': 'text/html', 'Referer': '$base/'};
    final html = await fetchText('$base/$typeStr/play/${match['slug']}', headers: headers, timeout: const Duration(seconds: 8));
    final storage = storageRe.firstMatch(html);
    if (storage == null) return const [];
    final hash = RegExp(r'''hash\s*:\s*['"]([^'"]+)['"]''').firstMatch(storage[1]!);
    final expires = RegExp(r'expires\s*:\s*(\d+)').firstMatch(storage[1]!);
    if (hash == null || expires == null) return const [];
    final streamId = tv ? episodeIdFast(html) : (firstTruthy([match['id_movie'], match['id']]) ?? idMovieRe.firstMatch(html)?[1]);
    if (streamId == null) return const [];

    final access = {...headersBase, 'Accept': 'application/json', 'Referer': '$base/', 'X-Requested-With': 'XMLHttpRequest'};
    final kind = tv ? 'episode' : 'movie';
    final data = await fetchJson('$base/api/v1/security/$kind-access?id_$kind=$streamId&hash=${hash[1]}&expires=${expires[1]}', headers: access, timeout: const Duration(seconds: 8));
    final streams = dig(data, ['streams']) ?? dig(data, ['result', 'streams']) ?? dig(data, ['data', 'streams']) ?? data;
    if (streams is! Map) return const [];
    return [
      for (final en in streams.entries)
        if (en.value is String && (en.value as String).contains('.m3u8')) FoundStream(url: en.value as String, server: 'LookMovie - ${en.key}', quality: '${en.key}', type: 'hls', headers: access),
    ];
  } catch (_) {
    return const [];
  }
}

({String? url, String quality, List<({String label, String url})> qualities}) cnoStream(String raw, String base) {
  final lines = raw.split('\n');
  String abs(String u) => u.startsWith('/') ? '$base$u' : u;
  String? streamUrl;
  var quality = 'Auto';
  final sizes = <({String label, String url})>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
    final m = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
    if (m != null && streamUrl == null) quality = '${m[1]}x${m[2]}';
    final next = i + 1 < lines.length ? lines[i + 1].trim() : '';
    if (next.isEmpty || next.startsWith('#')) continue;
    streamUrl ??= abs(next);
    if (m == null) continue;
    final label = qualityLabel(int.parse(m[1]!), int.parse(m[2]!));
    if (sizes.every((s) => s.label != label)) sizes.add((label: label, url: abs(next)));
  }
  streamUrl ??= lines.map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('#')).map(abs).firstOrNull;
  final listed = sizes.length > 1 && sizes.any((s) => s.url == streamUrl);
  return (url: streamUrl, quality: quality, qualities: listed ? sizes : const []);
}

final _cnoGateRe = RegExp(r'^[0-9a-z]{6,8}\.[\w-]{12}\.[\w-]{16}$');
final _cnoGateInline = RegExp(r'[0-9a-z]{6,8}\.[\w-]{12}\.[\w-]{16}');
String _cnoGateToken = '';
int _cnoGateExpires = 0;
Completer<String>? _cnoGateInFlight;

int _parseCnoGateExpiry(String token) {
  final first = token.split('.').first;
  return first.isEmpty ? 0 : (int.tryParse(first, radix: 36) ?? 0);
}

String _extractCnoGateToken(String script, String cb) {
  JavascriptRuntime? rt;
  try {
    rt = (Platform.isAndroid || Platform.isLinux || Platform.isWindows)
        ? QuickJsRuntime2(timeout: 2000)
        : getJavascriptRuntime(xhr: false);
    rt.evaluate('''
var __token = "";
var navigator = {
  userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36",
  language: "en-US",
  languages: ["en-US", "en"],
  platform: "Win32"
};
var location = {
  protocol: "https:",
  host: "cno.to",
  hostname: "cno.to",
  origin: "https://cno.to",
  href: "https://cno.to/"
};
var document = {
  nodeType: 9,
  nodeName: "#document",
  documentElement: { nodeType: 1, nodeName: "HTML", tagName: "HTML" },
  head: { nodeType: 1, nodeName: "HEAD", tagName: "HEAD" },
  body: { nodeType: 1, nodeName: "BODY", tagName: "BODY" },
  createElement: function(tag) {
    var upper = String(tag || "").toUpperCase();
    return {
      nodeType: 1, tagName: upper, nodeName: upper,
      childNodes: [], children: [], style: {},
      canPlayType: function() { return ""; },
      setAttribute: function() {},
      getAttribute: function() { return null; }
    };
  },
  createTextNode: function() { return { nodeType: 3, nodeName: "#text" }; }
};
globalThis["$cb"] = function(val) { if (typeof val === "string") __token = val; };
var window = globalThis;
var self = globalThis;
var top = globalThis;
var parent = globalThis;
var setTimeout = function() { return 0; };
var clearTimeout = function() {};
''');
    rt.evaluate(script);
    final result = rt.evaluate('__token');
    final token = result.isError ? '' : result.stringResult;
    if (_cnoGateRe.hasMatch(token)) return token;
  } catch (_) {}
  finally { rt?.dispose(); }
  final m = _cnoGateInline.firstMatch(script);
  return (m != null && _cnoGateRe.hasMatch(m[0]!)) ? m[0]! : '';
}

Future<String> _getCnoGateToken() async {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  if (_cnoGateToken.isNotEmpty && _cnoGateExpires - now > 3600) return _cnoGateToken;
  if (_cnoGateInFlight != null) return _cnoGateInFlight!.future;
  _cnoGateInFlight = Completer<String>();
  try {
    const base = 'https://cno.to';
    final headers = <String, String>{
      'Accept': 'application/json, text/plain, */*',
      'Referer': '$base/',
      'Origin': base,
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36',
    };
    for (final path in ['/api/s/21/pass.js', '/api/s/21/pass.txt']) {
      final cb = '__p${Random().nextInt(0x7fffffff).toRadixString(36)}';
      final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
      final url = '$base$path?c=$cb&_=$ts';
      try {
        final res = await fetchRaw(url, headers: headers, timeout: const Duration(seconds: 8));
        if (res.statusCode >= 300 || res.body.isEmpty) continue;
        final token = _extractCnoGateToken(res.body, cb);
        if (_cnoGateRe.hasMatch(token)) {
          _cnoGateToken = token;
          _cnoGateExpires = _parseCnoGateExpiry(token);
          _cnoGateInFlight!.complete(token);
          return token;
        }
      } catch (_) {}
    }
    _cnoGateInFlight!.complete('');
    return '';
  } catch (_) {
    _cnoGateInFlight!.complete('');
    return '';
  } finally {
    _cnoGateInFlight = null;
  }
}

Future<List<FoundStream>> cno(FilmQuery q) async {
  const base = 'https://cno.to';
  Map<String, String> headersFor(String origin) => {
    'Accept': 'application/json, text/plain, */*',
    'Referer': '$origin/',
    'Origin': origin,
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36',
  };
  final metaUrl = q.hasEpisode ? '$base/api/tv/${q.id}/episode/${q.season}/${q.episode}' : '$base/api/movie/${q.id}';
  final dynamic meta;
  try {
    meta = await fetchJson(metaUrl, headers: headersFor(base), timeout: const Duration(seconds: 10));
  } catch (_) {
    return const [];
  }
  final listed = dig(meta, ['sources']);
  if (listed is! List) return const [];
  final candidates = [
    for (final s in listed)
      if (s is Map && truthy(s['url']) && s['kind'] != 'embed' && s['sealed'] != true) s,
  ];

  final needsGate = candidates.any((s) => '${s['url']}'.contains('/api/s/21/'));
  final gateToken = needsGate ? await _getCnoGateToken() : '';

  Future<FoundStream?> one(Map item, int i) async {
    try {
      var target = Uri.parse(base).resolve('${item['url']}');
      if (target.path.contains('/api/s/21/') && gateToken.isNotEmpty) {
        target = target.replace(queryParameters: {...target.queryParameters, 'g': gateToken});
      }
      final origin = target.origin;
      final label = '${firstTruthy([item['label']]) ?? 'Server ${i + 1}'}';
      final play = {'Referer': '$origin/', 'Origin': origin};
      final res = await fetchRaw('$target', headers: headersFor(origin), timeout: const Duration(seconds: 8));
      final raw = res.body;
      if (res.statusCode >= 300 || raw.isEmpty || raw.contains('"error":')) return null;
      if (raw.contains('#EXTM3U')) {
        final (:url, :quality, :qualities) = cnoStream(raw, origin);
        if (hlsAudioIsSeparate(raw)) {
          return FoundStream(url: '$target', server: 'Cno - $label ($quality)', quality: quality, type: 'hls', headers: play);
        }
        if (url != null) {
          String abs(String u) => '${target.resolve(u)}';
          return FoundStream(
            url: abs(url),
            server: 'Cno - $label ($quality)',
            quality: quality,
            type: 'hls',
            headers: play,
            qualities: [for (final s in qualities) (label: s.label, url: abs(s.url))],
          );
        }
      }
      final js = json.decode(raw);
      final u = js is Map ? firstTruthy([js['url'], js['file'], js['stream']]) : null;
      if (u is String && u.startsWith('http')) {
        final qy = '${firstTruthy([js['quality']]) ?? 'Auto'}';
        return FoundStream(url: u, server: 'Cno - $label ($qy)', quality: qy, type: u.contains('.m3u8') ? 'hls' : 'mp4', headers: play);
      }
    } catch (_) {}
    return null;
  }

  final found = (await Future.wait([for (var i = 0; i < candidates.length; i++) one(candidates[i], i)])).nonNulls.toList();
  found.sort((a, b) => _cnoWeight(b.quality).compareTo(_cnoWeight(a.quality)));
  return found;
}

int _cnoWeight(String quality) {
  final s = quality.toLowerCase();
  if (s.contains('2160') || s.contains('4k')) return 2160;
  if (s.contains('1440') || s.contains('2k')) return 1440;
  if (s.contains('1080')) return 1080;
  if (s.contains('720')) return 720;
  if (s.contains('480')) return 480;
  if (s.contains('360')) return 360;
  final m = RegExp(r'(\d+)x(\d+)').firstMatch(s);
  if (m != null) return max(int.parse(m[2]!), (int.parse(m[1]!) * 9 / 16).round());
  final p = RegExp(r'(\d+)p').firstMatch(s);
  return p != null ? int.parse(p[1]!) : 1;
}

Future<List<FoundStream>> vidcore(FilmQuery q) => scrapeVidcoreFamily(q, baseUrl: 'https://vidcore.io', apiName: 'vidcore', serverLabel: 'VidCore');

Future<List<FoundStream>> vidup(FilmQuery q) => scrapeVidcoreFamily(q, baseUrl: 'https://vidup.to', apiName: 'vidup', serverLabel: 'VidUp');

Future<List<FoundStream>> cinebros(FilmQuery q) async {
  const base = 'https://cinebros.net';
  const headers = {'User-Agent': sdkUA, 'Accept': '*/*', 'Accept-Language': 'en-US,en;q=0.9', 'Origin': base, 'Referer': '$base/'};
  const playback = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  List<dynamic> parse(String text) {
    final items = <dynamic>[];
    var depth = 0, start = -1;
    var inString = false, escape = false;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (escape) {
        escape = false;
        continue;
      }
      if (c == r'\') {
        escape = true;
        continue;
      }
      if (c == '"') {
        inString = !inString;
        continue;
      }
      if (inString) continue;
      if (c == '{') {
        if (depth == 0) start = i;
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0 && start != -1) {
          try {
            items.add(json.decode(text.substring(start, i + 1)));
          } catch (_) {}
          start = -1;
        }
      }
    }
    return items;
  }

  int score(FoundStream s) {
    var n = 0;
    final m = RegExp(r'\d+').firstMatch(s.quality);
    if (m != null) n += int.parse(m[0]!);
    if (s.url.contains('/stream/')) n += 10000;
    if (s.url.contains('blob=')) n -= 5000;
    return n;
  }

  final tv = q.hasEpisode;
  final meta = await getTmdbMetadata(q.id, tv);
  final runtime = meta.runtime != 0 ? '${meta.runtime}' : (tv ? '24' : '90');
  final params = {
    'tmdbId': q.id,
    'type': tv ? 'tv' : 'movie',
    'title': meta.title.isNotEmpty ? meta.title : q.id,
    if (tv) ...{'seasonId': '${q.season}', 'episodeId': '${q.episode}'},
    if (meta.year != null) 'year': '${meta.year}',
    'runtime': runtime,
  };
  final referer = tv ? '$base/watch/tv/${q.id}/${q.season}/${q.episode}' : '$base/watch/movie/${q.id}';
  try {
    final res = await fetchRaw('$base/api/streams?${Uri(queryParameters: params).query}', headers: {...headers, 'Referer': referer}, timeout: const Duration(seconds: 25));
    if (res.statusCode >= 300) return const [];
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final item in parse(utf8.decode(res.bodyBytes, allowMalformed: true))) {
      final u = dig(item, ['url']);
      if (u is! String || !u.startsWith('http') || !seen.add(u)) continue;
      var quality = 'Auto';
      if (truthy(item['quality'])) {
        final q2 = '${item['quality']}'.trim();
        quality = RegExp(r'^\d+$').hasMatch(q2) ? '${q2}p' : q2;
      }
      final label = truthy(item['name']) ? 'CineBros - ${item['name']}' : 'CineBros ($quality)';
      final type = (firstTruthy([item['type']]) as String?) ?? (u.contains('.m3u8') || u.contains('/stream/') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'));
      out.add(FoundStream(url: u, server: label, quality: quality, type: type, headers: playback));
    }
    out.sort((a, b) => score(b) - score(a));
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> thugtv(FilmQuery q) async {
  const base = 'https://thugtv.online';
  const apiBase = 'https://api.thugtv.online/api';
  final path = q.hasEpisode ? '/stream/tv/${q.id}/${q.season}/${q.episode}' : '/stream/movie/${q.id}';
  const headers = {
    'Accept': 'application/json',
    'Referer': '$base/',
    'Origin': base,
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36',
  };
  const play = {'Referer': '$base/', 'Origin': base};
  final res = await fetchJson('$apiBase$path', headers: headers).catchError((Object _) => null);
  final sources = dig(res, ['sources']);
  if (sources is! List || sources.isEmpty) return const [];
  final out = <FoundStream>[];
  for (final src in sources) {
    if (src is! Map || src['type'] == 'embed') continue;
    final u = src['url'];
    if (u is String && u.startsWith('http')) {
      out.add(FoundStream(
        url: u,
        server: 'ThugTV - ${firstTruthy([src['name'], src['label']]) ?? 'Direct'} (${firstTruthy([src['quality']]) ?? 'Auto'})',
        quality: '${firstTruthy([src['quality']]) ?? 'Auto'}',
        type: u.contains('.m3u8') ? 'hls' : 'mp4',
        headers: play,
      ));
      continue;
    }
    final rp = src['resolvePath'];
    if (rp is String && rp.isNotEmpty) {
      final clean = rp.startsWith('/') ? rp : '/$rp';
      try {
        final resolved = await fetchJson('$base/api$clean', headers: headers);
        final direct = dig(resolved, ['source', 'url']);
        if (direct is String && direct.startsWith('http')) {
          final s = resolved['source'];
          out.add(FoundStream(
            url: direct,
            server: 'ThugTV - ${firstTruthy([s['name'], s['label'], src['name']]) ?? 'Direct'}',
            quality: '${firstTruthy([s['quality'], src['quality']]) ?? 'Auto'}',
            type: direct.contains('.m3u8') ? 'hls' : 'mp4',
            headers: play,
          ));
        }
      } catch (_) {}
    }
  }
  return out;
}

Future<List<FoundStream>> framextv(FilmQuery q) async {
  const framexBase = 'https://api.framextv.cc';
  const streamOsBase = 'https://api.streamos.top';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  const framexHeaders = {'User-Agent': ua, 'Referer': 'https://framextv.cc/', 'Origin': 'https://framextv.cc', 'Accept': 'application/json, text/plain, */*', 'Accept-Language': 'en-US,en;q=0.9'};
  const streamOsHeaders = {'User-Agent': ua, 'Referer': 'https://streamos.top/', 'Origin': 'https://streamos.top'};
  const servers = ['auto', 'miami', 'boise', 'vegas', 'reno', 'oakland', 'seattle', 'phoenix'];
  final tv = q.hasEpisode;
  final fq = tv ? 'type=tv&id=${q.id}&season=${q.season}&episode=${q.episode}&codecs=hevc' : 'type=movie&id=${q.id}&codecs=hevc';
  final sq = tv ? 'id=${q.id}&season=${q.season}&episode=${q.episode}&kind=tv' : 'id=${q.id}&kind=movie';
  final framex = Future.wait([
    for (final u in ['$framexBase/api/stream?$fq', '$framexBase/api/stream?$fq&provider=sparky', '$framexBase/api/stream?$fq&provider=titan'])
      fetchRaw(u, headers: framexHeaders, timeout: const Duration(seconds: 25)).then<dynamic>((r) => r.statusCode < 300 ? json.decode(r.body) : null, onError: (Object _) => null),
  ]);
  final streamOs = Future.wait([
    for (final server in servers)
      () async {
        final url = '$streamOsBase/api/relay/hls?$sq${server == 'auto' ? '' : '&server=$server'}';
        try {
          final r = await fetchRaw(url, method: 'HEAD', headers: streamOsHeaders, timeout: const Duration(seconds: 25));
          if (r.statusCode < 300) return FoundStream(url: url, server: 'StreamOS - ${server.toUpperCase()}', quality: '1080p', type: 'hls', headers: streamOsHeaders);
        } catch (_) {}
        return null;
      }(),
  ]);
  final (fr, sr) = await (framex, streamOs).wait;
  final out = <FoundStream>[];
  final seen = <String>{};
  for (final data in fr) {
    if (!truthy(dig(data, ['success'])) || data['sources'] is! List) continue;
    for (final src in data['sources'] as List) {
      final u = dig(src, ['url']);
      if (u is! String || u.isEmpty || !seen.add(u)) continue;
      out.add(FoundStream(
        url: u,
        server: 'FrameX - ${firstTruthy([src['server'], data['provider']]) ?? 'Direct'}',
        quality: '${firstTruthy([src['quality']]) ?? 'Auto'}',
        type: (firstTruthy([src['type']]) as String?) ?? (u.contains('.m3u8') ? 'hls' : 'mp4'),
        headers: const {'User-Agent': ua, 'Referer': 'https://framextv.cc/', 'Origin': 'https://framextv.cc'},
      ));
    }
  }
  for (final s in sr) {
    if (s != null && seen.add(s.url)) out.add(s);
  }
  return out;
}

Future<List<FoundStream>> lmscript(FilmQuery q) async {
  const base = 'https://lmscript.xyz';
  const referer = 'https://lookmovie2.to/';
  if (q.hasEpisode) return const [];
  try {
    final meta = await getTmdbMetadata(q.id, false);
    if (meta.titles.isEmpty) return const [];
    Map? movie;
    for (final title in meta.titles) {
      final data = await fetchJson('$base/v1/movies?filters[q]=${Uri.encodeComponent(title)}&expand=streams').catchError((Object _) => null);
      if (data == null) continue;
      final items = dig(data, ['items']);
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map) continue;
        if ('${item['tmdb_prefix']}' == q.id || '${item['tmdb_id']}' == q.id || (item['title'] is String && (item['title'] as String).toLowerCase() == title.toLowerCase())) {
          movie = item;
          break;
        }
      }
      if (movie != null) break;
    }
    if (movie == null) return const [];
    final streams = movie['streams'] is Map ? movie['streams'] as Map : const {};
    const order = ['1080p', '720p', '480p', '360p'];
    final keys = streams.keys.map((k) => '$k').toList()
      ..sort((a, b) {
        final ia = order.indexOf(a), ib = order.indexOf(b);
        if (ia != -1 && ib != -1) return ia - ib;
        if (ia != -1) return -1;
        if (ib != -1) return 1;
        return 0;
      });
    return [
      for (final r in keys)
        FoundStream(
          url: '${streams[r]}',
          quality: r,
          server: 'LookMovie - $r',
          type: '${streams[r]}'.contains('.m3u8') ? 'hls' : 'mp4',
          headers: const {'Referer': referer, 'User-Agent': sdkUA},
        ),
    ];
  } catch (_) {
    return const [];
  }
}

String _normQ(dynamic v) {
  if (!truthy(v)) return '1080p';
  final s = '$v'.trim();
  return RegExp(r'^\d+$').hasMatch(s) ? '${s}p' : s;
}

Future<List<FoundStream>> vidqueen(FilmQuery q) async {
  const base = 'https://api.vidqueen.st';
  const origin = 'https://vidqueen.st';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  const headers = {
    'User-Agent': ua,
    'Accept': 'application/json',
    'Accept-Language': 'en-US,en;q=0.9',
    'Origin': origin,
    'Referer': '$origin/',
    'Sec-Fetch-Site': 'same-site',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Dest': 'empty',
    'sec-ch-ua': '"Not-A.Brand";v="99", "Google Chrome";v="157", "Chromium";v="157"',
    'sec-ch-ua-mobile': '?0',
    'sec-ch-ua-platform': '"Windows"',
  };
  const playback = {'User-Agent': ua, 'Origin': origin, 'Referer': '$origin/'};
  const servers = [
    ('Bloodstone', 'sources=s1&hevc=1'),
    ('Garnet', 'sources=s2&hevc=1&vh=1'),
    ('Ruby', 'sources=s3&hevc=1&vh=1'),
    ('Obsidian', 'sources=s4&sw=1'),
    ('Jet', 'sources=s5&hevc=1&vh=1'),
  ];
  final prefix = q.hasEpisode ? 'tv?id=${q.id}&season=${q.season}&episode=${q.episode}&mode=json' : 'movie?id=${q.id}&mode=json';
  final responses = await Future.wait([
    for (final s in servers)
      fetchRaw('$base/$prefix&${s.$2}', headers: headers, timeout: const Duration(seconds: 10)).then<(String, dynamic)?>((r) {
        if (r.statusCode >= 300) return null;
        final d = json.decode(r.body);
        return truthy(dig(d, ['source'])) ? (s.$1, d) : null;
      }, onError: (Object _) => null),
  ]);
  final out = <FoundStream>[];
  final seen = <String>{};
  for (final r in responses) {
    if (r == null) continue;
    final src = r.$2['source'];
    final label = '${firstTruthy([src['label']]) ?? r.$1}';
    final manifest = src['manifest'];
    if (manifest is String && manifest.isNotEmpty) {
      final lines = manifest.split('\n').map((l) => l.trim()).toList();
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
        final u = i + 1 < lines.length ? lines[i + 1] : '';
        if (u.startsWith('http') && seen.add(u)) {
          final m = RegExp(r'RESOLUTION=\d+x(\d+)', caseSensitive: false).firstMatch(lines[i]);
          out.add(FoundStream(url: u, server: 'Vidqueen - $label', quality: m == null ? '1080p' : '${m[1]}p', type: 'hls', headers: playback));
        }
      }
    }
    final qs = src['qualities'];
    final hasMp4 = qs is List && qs.any((x) => dig(x, ['type']) == 'mp4');
    if (hasMp4) {
      for (final x in qs) {
        final u = dig(x, ['url']);
        if (u is! String || u.isEmpty || !seen.add(u)) continue;
        out.add(FoundStream(url: u, server: 'Vidqueen - $label', quality: _normQ(x['quality']), type: 'mp4', headers: playback));
      }
    }
    final u = src['url'];
    if (truthy(u) && !hasMp4 && !truthy(manifest) && seen.add('$u')) {
      var raw = '1080p';
      if (truthy(src['h'])) {
        raw = '${src['h']}p';
      } else if (truthy(dig(qs, [0, 'quality'])) && dig(qs, [0, 'quality']) != 'Auto') {
        raw = '${dig(qs, [0, 'quality'])}';
      }
      out.add(FoundStream(url: '$u', server: 'Vidqueen - $label', quality: _normQ(raw), type: '$u'.contains('.m3u8') ? 'hls' : 'mp4', headers: playback));
    }
  }
  return out;
}

Future<List<FoundStream>> watchout(FilmQuery q) async {
  const api = 'https://raw.githubusercontent.com/Watchout2025/api/refs/heads/main/hls/';
  const headers = {'Origin': 'https://vidout.pages.dev', 'Referer': 'https://vidout.pages.dev'};
  bool isHls(String u) => u.contains('.m3u8') || u.contains('.txt') || u.contains('master') || !u.contains('.mp4');
  String? streamUrl;
  if (!q.hasEpisode) {
    final data = await fetchText('${api}movie/${q.id}').catchError((Object _) => '');
    if (!data.contains('://')) return const [];
    streamUrl = data.trim();
  } else {
    var data = await fetchJson('${api}tv/${q.id}/S${q.season}.json').catchError((Object _) => null);
    data ??= await fetchJson('${api}tv/${q.id}/s${q.season}.json').catchError((Object _) => null);
    final v = dig(data, ['${q.episode}']);
    streamUrl = truthy(v) ? '$v' : null;
  }
  if (streamUrl == null) return const [];
  return [FoundStream(url: streamUrl, server: 'Watchout - Direct', type: isHls(streamUrl) ? 'hls' : 'mp4', headers: headers)];
}

int _qWeight(String q) {
  final s = q.toLowerCase();
  if (s.contains('4k') || s.contains('2160')) return 2160;
  final m = RegExp(r'\d+').firstMatch(s);
  return m == null ? 0 : int.parse(m[0]!);
}

Future<List<FoundStream>> vidspark(FilmQuery q) async {
  const base = 'https://vidspark.to';
  const playerKey = '3a67e8866ae1d2bb9e81fe7f73315a56eb3bdf5e3e755c7554c8be6910aa6b13';
  const playback = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  final tv = q.hasEpisode;
  final target = tv ? '$base/api/vidora/v1/tv/${q.id}/${q.season}/${q.episode}' : '$base/api/vidora/v1/movie/${q.id}';
  final referer = tv ? '$base/tv/${q.id}/${q.season}/${q.episode}' : '$base/movie/${q.id}';
  final headers = {'User-Agent': sdkUA, 'Accept': 'application/json, text/plain, */*', 'Accept-Language': 'en-US,en;q=0.9', 'Referer': referer, 'Origin': base, 'x-player-key': playerKey};

  Future<List<({String url, String quality})>?> variants(String master) async {
    try {
      final text = await fetchText(master, headers: playback, timeout: const Duration(seconds: 5));
      if (!text.contains('#EXTM3U') || !text.contains('#EXT-X-STREAM-INF')) return null;
      final baseUrl = master.substring(0, master.lastIndexOf('/') + 1);
      final lines = text.split('\n').map((l) => l.trim()).toList();
      final out = <({String url, String quality})>[];
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].startsWith('#EXT-X-STREAM-INF:')) continue;
        final m = RegExp(r'RESOLUTION=\d+x(\d+)', caseSensitive: false).firstMatch(lines[i]);
        final next = i + 1 < lines.length ? lines[i + 1] : '';
        if (next.isNotEmpty && !next.startsWith('#')) out.add((url: next.startsWith('http') ? next : '$baseUrl$next', quality: m == null ? 'Auto' : '${m[1]}p'));
      }
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }

  try {
    final data = await fetchJson(target, headers: headers, timeout: const Duration(seconds: 25));
    final sources = dig(data, ['sources']);
    if (!truthy(dig(data, ['result'])) || sources is! List || sources.isEmpty) return const [];
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final item in sources) {
      final u = dig(item, ['url']);
      if (u is! String || !u.startsWith('http')) continue;
      final src = item['source'];
      final label = src is String && src.isNotEmpty ? src[0].toUpperCase() + src.substring(1) : 'Direct';
      if (u.contains('.m3u8')) {
        for (final v in await variants(u) ?? const <({String url, String quality})>[]) {
          if (seen.add(v.url)) out.add(FoundStream(url: v.url, server: 'VidSpark - $label (${v.quality})', quality: v.quality, type: 'hls', headers: playback));
        }
      }
      if (seen.add(u)) {
        out.add(FoundStream(url: u, server: 'VidSpark - $label', type: u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'), headers: playback));
      }
    }
    out.sort((a, b) => _qWeight(b.quality) - _qWeight(a.quality));
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> willow(FilmQuery q) async {
  const base = 'https://willowmovies.com';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Referer': '$base/', 'Origin': base, 'Accept': 'application/json, text/plain, */*', 'Accept-Language': 'en-US,en;q=0.9'};
  const playback = {'User-Agent': ua, 'Referer': '$base/', 'Origin': base};
  String kind(dynamic t, String u) =>
      (firstTruthy([t]) as String?) ?? (u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : (u.contains('.mkv') ? 'mkv' : 'mp4')));
  List<FoundStream> extract(dynamic data, [String? fallback]) {
    final list = <FoundStream>[];
    if (data is! Map) return list;
    final name = '${firstTruthy([dig(data, ['source', 'name']), dig(data, ['source', 'id']), fallback]) ?? 'Default'}';
    if (data['qualities'] is List) {
      for (final item in data['qualities'] as List) {
        final u = dig(item, ['url']);
        if (u is! String || u.isEmpty) continue;
        var quality = truthy(item['quality']) ? '${item['quality']}'.trim() : 'Auto';
        if (quality == '0p') {
          quality = 'Auto';
        } else if (RegExp(r'^\d+$').hasMatch(quality)) {
          quality = '${quality}p';
        }
        list.add(FoundStream(url: u, server: 'Willow - $name', quality: quality, type: kind(item['type'], u), headers: playback));
      }
    }
    final src = data['src'];
    if (src is String && src.isNotEmpty) list.add(FoundStream(url: src, server: 'Willow - $name', type: kind(data['type'], src), headers: playback));
    return list;
  }

  final query = q.hasEpisode ? 'id=${q.id}&type=tv&s=${q.season}&e=${q.episode}' : 'id=${q.id}&type=movie';
  try {
    final res = await fetchRaw('$base/api/stream?$query', headers: headers, timeout: const Duration(seconds: 10));
    if (res.statusCode >= 300) return const [];
    final initial = (() {
      try {
        return json.decode(res.body);
      } catch (_) {
        return null;
      }
    })();
    if (initial == null) return const [];
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final s in extract(initial)) {
      if (seen.add(s.url)) out.add(s);
    }
    final current = dig(initial, ['source', 'id']);
    final extra = (dig(initial, ['sources']) is List ? initial['sources'] as List : const []).where((s) => truthy(dig(s, ['id'])) && s['id'] != current).toList();
    if (extra.isNotEmpty) {
      final results = await Future.wait(extra.map((src) async {
        try {
          final r = await fetchRaw('$base/api/stream?$query&source=${Uri.encodeComponent('${src['id']}')}', headers: headers, timeout: const Duration(seconds: 8));
          if (r.statusCode >= 300) return const <FoundStream>[];
          return extract(json.decode(r.body), '${firstTruthy([src['name'], src['id']])}');
        } catch (_) {
          return const <FoundStream>[];
        }
      }));
      for (final list in results) {
        for (final s in list) {
          if (seen.add(s.url)) out.add(s);
        }
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> trendimovies(FilmQuery q) async {
  const base = 'https://trendimovies.com';
  const headers = {'User-Agent': sdkUA, 'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8', 'Accept-Language': 'en-US,en;q=0.9', 'Referer': '$base/'};
  const playback = {'User-Agent': sdkUA, 'Referer': '$base/'};
  const timeout = Duration(seconds: 25);

  dynamic unwrap(dynamic v) {
    if (v is List) {
      if (v.length == 2 && (v[0] == 0 || v[0] == 1)) return unwrap(v[1]);
      return v.map(unwrap).toList();
    }
    if (v is Map) return {for (final e in v.entries) e.key: unwrap(e.value)};
    return v;
  }

  String fileType(String url, dynamic item) {
    final ext = firstTruthy([dig(item, ['format']), dig(item, ['extension']), dig(item, ['ext']), dig(item, ['type'])]);
    if (ext != null) return '$ext'.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    final l = url.toLowerCase();
    if (l.contains('.m3u8')) return 'hls';
    if (l.contains('.mpd')) return 'dash';
    if (l.contains('.mp4')) return 'mp4';
    if (l.contains('.avi')) return 'avi';
    return 'mkv';
  }

  List<FoundStream> links(dynamic raw) {
    if (raw is! List) return const [];
    final seen = <String>{};
    final out = <FoundStream>[];
    for (final item in raw) {
      final url = dig(item, ['url']) ?? dig(item, ['file_url']) ?? dig(item, ['link']);
      if (url is! String || !url.startsWith('http') || !seen.add(url)) continue;
      var quality = '${item['quality'] ?? item['resolution'] ?? 'Auto'}';
      if (RegExp(r'^\d+$').hasMatch(quality.trim())) quality = '${quality}p';
      final size = item['file_size'] ?? item['size'];
      final lang = item['language'];
      var label = 'TrendiMovies - $quality';
      if (truthy(lang)) label += ' ($lang)';
      if (truthy(size)) label += ' [$size]';
      out.add(FoundStream(url: url, server: label, quality: quality, type: fileType(url, item), headers: playback, audio: audioOf(lang)));
    }
    return out;
  }

  List<dynamic> islands(String html) {
    final out = <dynamic>[];
    for (final m in RegExp(r'<astro-island[^>]*props="([^"]+)"').allMatches(html)) {
      try {
        final decoded = m[1]!.replaceAll('&quot;', '"').replaceAll('&amp;', '&').replaceAll('&#39;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>');
        final u = unwrap(json.decode(decoded));
        if (u != null) out.add(u);
      } catch (_) {}
    }
    return out;
  }

  List<FoundStream> all = const [];
  if (!q.hasEpisode) {
    try {
      final html = await fetchText('$base/movie/${q.id}', headers: headers, timeout: timeout);
      for (final island in islands(html)) {
        final raw = dig(island, ['links']) ?? dig(island, ['movie', 'downloads']) ?? dig(island, ['downloads']) ?? dig(island, ['movie', 'links']);
        final s = links(raw);
        if (s.isNotEmpty) {
          all = s;
          break;
        }
      }
    } catch (_) {}
  } else {
    String? html;
    try {
      html = await fetchText('$base/tv/${q.id}', headers: headers, timeout: timeout);
    } catch (_) {}
    if (html == null) {
      try {
        html = await fetchText('$base/show/${q.id}', headers: headers, timeout: timeout);
      } catch (_) {}
    }
    if (html != null) {
      dynamic bySeason, byEpisode;
      for (final island in islands(html)) {
        bySeason = dig(island, ['episodesBySeason']) ?? dig(island, ['show', 'episodes']) ?? dig(island, ['episodes']) ?? bySeason;
        byEpisode = dig(island, ['downloadsByEpisode']) ?? dig(island, ['downloads']) ?? byEpisode;
        if (bySeason != null && byEpisode != null) break;
      }
      final eps = dig(bySeason, ['${q.season}']);
      if (eps is List && byEpisode != null) {
        final ep = eps.firstWhere((x) => '${dig(x, ['episode_number'])}' == '${q.episode}', orElse: () => null);
        if (ep != null && ep['id'] != null) all = links(dig(byEpisode, ['${ep['id']}']));
      }
    }
  }
  return [...all]..sort((a, b) => _qWeight(b.quality) - _qWeight(a.quality));
}

Future<List<FoundStream>> vidvault(FilmQuery q) async {
  const base = 'https://vidvault.to';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  const headers = {
    'User-Agent': ua,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
    'Referer': '$base/',
  };
  const playback = {'User-Agent': ua, 'Referer': '$base/'};
  final tv = q.hasEpisode;
  final type = tv ? 'tv' : 'movie';
  String path(String kind, String quality) => tv ? '$base/$kind/$type/${q.id}/${q.season}/${q.episode}/$quality' : '$base/$kind/$type/${q.id}/$quality';
  int qn(String s) => int.tryParse(RegExp(r'^\d+').stringMatch(s) ?? '') ?? 0;

  Future<String?> download(String quality) async {
    try {
      final r = await fetchRaw(path('download-link', quality), headers: {...headers, 'Accept': 'application/json'}, timeout: const Duration(seconds: 4));
      if (r.statusCode >= 300) return null;
      final u = dig(json.decode(r.body), ['url']);
      if (!truthy(u)) return null;
      var clean = '$u'.split('?').first.split('#').first;
      if (!clean.endsWith('.mkv') && !clean.endsWith('.mp4')) clean += '.mkv';
      return clean;
    } catch (_) {
      return null;
    }
  }

  Future<bool> poll(String jobId) async {
    final sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < 12000) {
      try {
        final r = await fetchRaw('$base/job/$jobId?t=${DateTime.now().millisecondsSinceEpoch}', headers: headers, timeout: const Duration(seconds: 3));
        if (r.statusCode < 300) {
          final st = dig(json.decode(r.body), ['status']);
          if (st == 'done') return true;
          if (st == 'error') return false;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    return false;
  }

  try {
    final res = await fetchRaw(tv ? '$base/tv/${q.id}/${q.season}/${q.episode}' : '$base/movie/${q.id}', headers: headers, timeout: const Duration(seconds: 25));
    if (res.statusCode >= 300) return const [];
    final html = res.body;
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final m in RegExp(r'''<div[^>]*class=["'][^"']*quality-item[^"']*["'][^>]*>([\s\S]*?)</div>''', caseSensitive: false).allMatches(html)) {
      final block = m[1]!;
      final um = RegExp(r'''window\.location\.href\s*=\s*['"]([^'"]+)['"]''', caseSensitive: false).firstMatch(block);
      if (um == null) continue;
      final u = um[1]!.trim();
      if (!seen.add(u)) continue;
      final quality = RegExp(r'Download\s*([0-9a-zA-Z]+)', caseSensitive: false).firstMatch(block)?[1]!.trim() ?? 'Auto';
      final size = RegExp(r'<small>\(([^)]+)\)</small>', caseSensitive: false).firstMatch(block)?[1]!.trim() ?? '';
      out.add(FoundStream(url: u, server: 'VidVault - ${quality.toUpperCase()}${size.isEmpty ? '' : ' ($size)'}', quality: quality, type: 'mkv', headers: playback));
    }
    if (out.isNotEmpty) return out..sort((a, b) => qn(b.quality) - qn(a.quality));

    final found = RegExp(r'''id=["']item-([0-9a-zA-Z]+)["']''', caseSensitive: false).allMatches(html).map((m) => m[1]!).toList();
    final qualities = found.isNotEmpty ? found : const ['1080p', '720p', '360p'];
    await Future.wait(qualities.map((quality) async {
      var u = await download(quality);
      if (u == null) {
        try {
          final r = await fetchRaw(path('start-conversion', quality), method: 'POST', headers: headers, timeout: const Duration(seconds: 6));
          if (r.statusCode < 300) {
            final job = dig(json.decode(r.body), ['jobId']);
            if (job == 'existing') {
              u = await download(quality);
            } else if (truthy(job) && await poll('$job')) {
              u = await download(quality);
            }
          }
        } catch (_) {}
      }
      if (u != null && seen.add(u)) out.add(FoundStream(url: u, server: 'VidVault - ${quality.toUpperCase()}', quality: quality, type: 'mkv', headers: playback));
    }));
    return out..sort((a, b) => qn(b.quality) - qn(a.quality));
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> torrentio(FilmQuery q) async {
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36 Edg/157.0.0.0';
  const playback = {'User-Agent': ua, 'Referer': 'https://stream.vidplay.to/', 'Origin': 'https://stream.vidplay.to'};
  final path = q.hasEpisode ? '/v1/sources/stream?type=tv&id=${q.id}&s=${q.season}&e=${q.episode}' : '/v1/sources/stream?type=movie&id=${q.id}';
  final rq = http.Request('GET', Uri.parse('https://s.torrentio.to$path'))
    ..headers.addAll(const {
      'Accept': 'text/event-stream',
      'Accept-Language': 'en-US,en;q=0.9',
      'Origin': 'https://stream.vidplay.to',
      'Referer': 'https://stream.vidplay.to/',
      'Sec-CH-UA': '"Not-A.Brand";v="99", "Microsoft Edge";v="157", "Chromium";v="157"',
      'Sec-CH-UA-Mobile': '?0',
      'Sec-CH-UA-Platform': '"Windows"',
      'Sec-Fetch-Dest': 'empty',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Site': 'cross-site',
      'User-Agent': ua,
      'Connection': 'keep-alive',
    });
  final out = <FoundStream>[];
  final seen = <String>{};
  try {
    final res = await netClient.send(rq).timeout(const Duration(seconds: 25));
    if (res.statusCode != 200) return const [];
    await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter()).timeout(const Duration(seconds: 25))) {
      final t = line.trim();
      if (!t.startsWith('data: ')) continue;
      try {
        final data = json.decode(t.substring(6));
        for (final src in (dig(data, ['sources']) as List?) ?? const []) {
          final u = dig(src, ['url']);
          if (u is! String || u.isEmpty || !seen.add(u)) continue;
          final prov = firstTruthy([dig(src, ['provider', 'name']), dig(data, ['provider', 'name'])]) ?? 'Server';
          final raw = truthy(src['quality']) ? '${src['quality']}'.trim() : 'Auto';
          out.add(FoundStream(
            url: u,
            server: 'Torrentio - $prov',
            quality: RegExp(r'^\d+$').hasMatch(raw) ? '${raw}p' : raw,
            type: (firstTruthy([src['type']]) as String?) ?? (u.contains('.m3u8') ? 'hls' : 'mp4'),
            headers: playback,
          ));
        }
      } catch (_) {}
      if (out.isNotEmpty) break;
    }
  } catch (_) {}
  return out;
}

dynamic _json(String body) {
  try {
    return json.decode(body);
  } catch (_) {
    return null;
  }
}

Future<List<FoundStream>> braflix(FilmQuery q) async {
  const base = 'https://braflix.dev';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  const headers = {'Origin': base, 'Referer': '$base/', 'User-Agent': ua, 'Accept': 'application/json, text/plain, */*'};
  const playback = {'Origin': base, 'Referer': '$base/'};
  final path = q.hasEpisode ? '/api/play/tv/${q.tmdbId}/${q.season}/${q.episode}' : '/api/play/movie/${q.tmdbId}';
  try {
    final res = await fetchRaw('$base$path', headers: headers, timeout: const Duration(seconds: 10));
    if (res.statusCode >= 300) return const [];
    final data = _json(res.body);
    final raw = dig(data, ['result', 'file', 'stream']);
    if (dig(data, ['status']) != 'ready' || raw is! String || raw.isEmpty) return const [];
    final full = raw.startsWith('http') ? raw : '$base$raw';
    final qualityRaw = '${firstTruthy([dig(data, ['result', 'source', 'quality'])]) ?? '1080,720,480'}';
    final parts = qualityRaw.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    final maxQ = parts.fold<int>(0, (acc, c) => (int.tryParse(RegExp(r'^\d+').stringMatch(c) ?? '') ?? 0) > acc ? int.parse(RegExp(r'^\d+').stringMatch(c)!) : acc);
    final summary = parts.isNotEmpty ? parts.map((x) => '${x}p').join('/') : 'DASH';
    final type = full.contains('.mpd') ? 'dash' : (full.contains('.m3u8') ? 'hls' : 'dash');
    return [FoundStream(url: full, server: 'Braflix - DASH ($summary)', quality: maxQ > 0 ? '${maxQ}p' : 'Auto', type: type, headers: playback)];
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> moviebox(FilmQuery q) async {
  const base = 'https://net79.cc';
  const headers = {'Accept': 'application/json', 'Referer': '$base/', 'Origin': base, 'User-Agent': sdkUA};
  const playback = {'Referer': 'https://mzfi.me/'};
  final url = q.hasEpisode ? '$base/api/embed-tmdb/${q.id}?type=tv&se=${q.season}&ep=${q.episode}' : '$base/api/embed-tmdb/${q.id}?type=movie';
  String size(dynamic b) {
    final n = b is num ? b : int.tryParse('$b');
    if (n == null || n == 0) return '';
    final gb = n / (1024 * 1024 * 1024);
    return gb >= 1 ? '${gb.toStringAsFixed(2)} GB' : '${(n / (1024 * 1024)).round()} MB';
  }

  try {
    final payload = await fetchJson(url, headers: headers, timeout: const Duration(seconds: 8));
    if (!truthy(dig(payload, ['ok'])) || truthy(payload['noSource'])) return const [];
    final list = payload['streams'] is List && (payload['streams'] as List).isNotEmpty
        ? payload['streams'] as List
        : (truthy(payload['mp4']) ? [{'url': payload['mp4'], 'resolution': firstTruthy([payload['resolution']]) ?? 720}] : const []);
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final item in list) {
      final u = dig(item, ['url']);
      if (u is! String || !u.startsWith('http') || !seen.add(u)) continue;
      final res = truthy(item['resolution']) ? '${item['resolution']}p' : '720p';
      final s = truthy(item['size']) ? size(item['size']) : '';
      out.add(FoundStream(url: u, server: 'MovieBox $res${s.isEmpty ? '' : ' [$s]'}', quality: res, type: u.contains('.m3u8') ? 'hls' : 'mp4', headers: playback));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> vixsrc(FilmQuery q) async {
  const base = 'https://vixsrc.to';
  const headers = {
    'User-Agent': sdkUA,
    'Accept': 'application/json, text/javascript, */*; q=0.01',
    'Accept-Language': 'en-US,en;q=0.9',
    'Referer': '$base/',
    'Origin': base,
  };
  String? extract(RegExp re, String text) {
    final m = re.firstMatch(text);
    if (m == null) return null;
    return m[1]!.replaceAll(RegExp(r'\\u0026', caseSensitive: false), '&').replaceAll(r'\/', '/').replaceAll(r'\', '');
  }

  try {
    final apiUrl = q.hasEpisode ? '$base/api/tv/${q.id}/${q.season}/${q.episode}' : '$base/api/movie/${q.id}';
    final apiText = await fetchText(apiUrl, headers: headers).catchError((Object _) => '');
    final apiData = json.decode(apiText.isEmpty ? '{}' : apiText);
    final src = dig(apiData, ['src']);
    if (src is! String || src.isEmpty) return const [];
    final embedUrl = src.startsWith('http') ? src : '$base$src';
    final html = await fetchText(embedUrl, headers: headers).catchError((Object _) => '');
    if (html.isEmpty) return const [];
    final token = extract(RegExp(r'''token["']\s*:\s*["']([^"']+)'''), html);
    final expires = extract(RegExp(r'''expires["']\s*:\s*["']([^"']+)'''), html);
    var playlist = extract(RegExp(r'''url["']\s*:\s*["']([^"']+)'''), html);
    if (token == null || expires == null || playlist == null) return const [];
    if (playlist.startsWith('/')) playlist = '$base$playlist';
    final lang = extract(RegExp(r'''lang(?:uage)?["']\s*:\s*["']([a-z]{2,5})''', caseSensitive: false), html) ?? 'en';
    final sep = playlist.contains('?') ? '&' : '?';
    final master = '$playlist${sep}token=$token&expires=$expires&h=1&lang=$lang';
    final text = await fetchText(master, headers: {...headers, 'Referer': embedUrl}).catchError((Object _) => '');
    if (!text.contains('#EXTM3U')) return const [];
    final tracks = <({String name, String lang})>[];
    final seen = <String>{};
    for (final line in text.split('\n')) {
      if (line.startsWith('#EXT-X-MEDIA') && line.contains('TYPE=AUDIO')) {
        final name = RegExp(r'''NAME=["']([^"']+)["']''').firstMatch(line)?[1] ?? 'Default';
        final rendition = RegExp(r'rendition=([a-zA-Z0-9_-]+)').firstMatch(line)?[1] ?? RegExp(r'''LANGUAGE=["']([^"']+)["']''').firstMatch(line)?[1] ?? name;
        if (seen.add(rendition.toLowerCase())) tracks.add((name: name, lang: rendition));
      }
    }
    final play = {...headers, 'Referer': '$base/'};
    if (tracks.isEmpty) return [FoundStream(url: master, server: 'VixSrc', type: 'hls', headers: play)];
    return [
      for (final t in tracks)
        FoundStream(url: '$playlist${sep}token=$token&expires=$expires&h=1&lang=${t.lang}', server: 'VixSrc (${t.name})', type: 'hls', headers: play, audio: audioOf(t.name)),
    ];
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> _s111477(FilmQuery q, String fileOrigin, String fallbackName) async {
  const addonOrigin = 'https://st.111477.xyz';
  final tv = q.hasEpisode;
  final ua = getUA();
  final imdb = await resolveImdbId(q.id, tv);
  final targets = [if (imdb.startsWith('tt')) imdb, 'tmdb:${q.id}'];
  final config = '$fileOrigin::sort=file-desc::limit=3';
  final b64 = base64.encode(utf8.encode(config)).replaceAll('+', '-').replaceAll('/', '_').replaceAll(RegExp(r'=+$'), '');
  final addonBase = '$addonOrigin/config/$b64';
  final headers = {'User-Agent': ua, 'Accept': 'application/json, text/plain, */*'};
  final out = <FoundStream>[];
  final seen = <String>{};
  for (final t in targets) {
    final endpoint = tv ? '$addonBase/stream/series/$t:${q.season}:${q.episode}.json' : '$addonBase/stream/movie/$t.json';
    try {
      final res = await fetchRaw(endpoint, headers: headers, timeout: const Duration(seconds: 12));
      if (res.statusCode >= 300) continue;
      final streams = dig(_json(res.body), ['streams']);
      if (streams is List && streams.isNotEmpty) {
        for (final item in streams) {
          if (item is! Map) continue;
          final u = '${item['url'] ?? ''}'.trim();
          if (u.isEmpty || !u.startsWith('http') || !seen.add(u)) continue;
          final title = item['title'] != null ? '${item['title']}'.trim() : '';
          final name = item['name'] != null ? '${item['name']}'.trim() : fallbackName;
          final label = title.isNotEmpty ? title : name;
          out.add(FoundStream(url: u, label: label, server: label, type: u.contains('.m3u8') ? 'hls' : 'mp4', headers: headers));
        }
        if (out.isNotEmpty) break;
      }
    } catch (_) {}
  }
  return out;
}

Future<List<FoundStream>> s111477(FilmQuery q) => _s111477(q, 'https://a.111477.xyz/', '111477');

Future<List<FoundStream>> s111477p(FilmQuery q) => _s111477(q, 'https://p.111477.xyz/', '111477 (P)');

Future<List<FoundStream>> anizone(FilmQuery q) async {
  const base = 'https://anizone.to';
  const headers = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  const playback = {'Referer': '$base/', 'Origin': base};
  dynamic decodeArg(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    const marker = '\x01U\x01';
    var v = raw.replaceAllMapped(RegExp(r'\\\\u([0-9a-fA-F]{4})'), (m) => '$marker${m[1]}');
    v = v.replaceAllMapped(RegExp(r'\\u([0-9a-fA-F]{4})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)));
    v = v.replaceAllMapped(RegExp('\x01U\x01([0-9a-fA-F]{4})'), (m) => '\\u${m[1]}');
    try {
      return json.decode(v);
    } catch (_) {
      return null;
    }
  }

  String clean(String? t) => (t ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'\s*[-–—:]\s*\d+(?:st|nd|rd|th)?\s*(?:&|\+)?\s*\d*(?:st|nd|rd|th)?\s*(?:stage|cour|part|season).*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*[-–—:]\s*part\s+[ivx\d]+.*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*[-–—:]\s*season\s+\d+.*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*\(\d{4}\)$'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  final tv = q.hasEpisode;
  final meta = await getTmdbMetadata(q.id, tv);
  if (!meta.isAnime) return const [];
  final target = tv ? (q.episode ?? 1) : 1;
  final titles = meta.titles.isNotEmpty ? meta.titles : [meta.title.isNotEmpty ? meta.title : q.id];
  try {
    final found = <dynamic>[];
    final slugs = <String>{};
    for (final title in titles.take(4)) {
      final html = await fetchText('$base/anime?search=${Uri.encodeComponent(title)}', headers: headers, timeout: const Duration(seconds: 8));
      final items = decodeArg(RegExp(r"items\s*:\s*JSON\.parse\('((?:[^'\\]|\\.)*)'\)", caseSensitive: false).firstMatch(html)?[1]);
      if (items is List) {
        for (final item in items) {
          final slug = dig(item, ['slug']);
          if (slug != null && slugs.add('$slug')) found.add(item);
        }
      }
      if (found.length >= 3) break;
    }
    if (found.isEmpty) return const [];
    final targets = titles.map(clean).where((t) => t.isNotEmpty).toList();
    dynamic matched;
    for (final item in found) {
      final list = item['title_list'];
      final itemTitles = [item['main_title'], if (list is Map) ...list.values].map((t) => clean(t == null ? null : '$t')).where((t) => t.isNotEmpty).toList();
      if (targets.any((ct) => itemTitles.contains(ct))) {
        matched = item;
        break;
      }
    }
    matched ??= found.first;
    final watchHtml = await fetchText('$base/anime/${matched['slug']}/$target', headers: headers, timeout: const Duration(seconds: 8));
    final player = decodeArg(RegExp(r"vidstackPlayer\s*\(\s*JSON\.parse\('((?:[^'\\]|\\.)*)'\)\s*\)", caseSensitive: false).firstMatch(watchHtml)?[1]);
    final src = dig(player, ['src']);
    final master = src == null ? null : '$src'.replaceAll(RegExp(r'\\+/'), '/');
    if (master == null || !master.startsWith('http')) return const [];
    final out = <FoundStream>[];
    final seen = <String>{};
    if (master.contains('.m3u8')) {
      for (final v in await _variants(master, playback, const Duration(seconds: 4)) ?? const <({String url, String quality})>[]) {
        if (seen.add(v.url)) out.add(FoundStream(url: v.url, server: 'AniZone (${v.quality})', quality: v.quality, type: 'hls', headers: playback));
      }
    }
    if (seen.add(master)) out.add(FoundStream(url: master, server: 'AniZone', type: master.contains('.m3u8') ? 'hls' : 'mp4', headers: playback));
    out.sort((a, b) => _qn(b.quality) - _qn(a.quality));
    return out;
  } catch (_) {
    return const [];
  }
}

String? _shiroCookie;

DateTime _shiroUntil = DateTime.fromMillisecondsSinceEpoch(0);

Future<String> _anvCookie() async {
  const base = 'https://anv.to';
  if (_shiroCookie != null && DateTime.now().isBefore(_shiroUntil)) return _shiroCookie!;
  try {
    var target = '$base/anime/aoki-denshou-welsh-shedar-626fd-episode-5';
    try {
      final xml = await fetchText('$base/recents.xml', timeout: const Duration(milliseconds: 3500));
      final m = RegExp(r'<link>(https://anv\.to/anime/[^<]+)</link>').firstMatch(xml);
      if (m != null) target = m[1]!;
    } catch (_) {}
    final res = await fetchRaw(target,
        headers: const {'User-Agent': sdkUA, 'Referer': '$base/', 'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8'},
        timeout: const Duration(seconds: 4));
    final m = RegExp(r'shiro_watch=([^;,]+)').firstMatch(res.headers['set-cookie'] ?? '');
    if (m != null) {
      _shiroCookie = 'shiro_watch=${m[1]!.trim()}';
      _shiroUntil = DateTime.now().add(const Duration(hours: 20));
    }
    return _shiroCookie ?? '';
  } catch (_) {
    return '';
  }
}

Future<List<FoundStream>> anv(FilmQuery q) async {
  const base = 'https://anv.to';
  final tv = q.hasEpisode;
  final meta = await getTmdbMetadata(q.id, tv);
  if (!meta.isAnime) return const [];
  final title = meta.title.isNotEmpty ? meta.title : (meta.titles.isNotEmpty ? meta.titles.first : null);
  if (title == null) return const [];
  dynamic anilistId, malId;
  try {
    final r = await fetchRaw('https://graphql.anilist.co',
        method: 'POST',
        headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: json.encode({'query': r'query($search: String) { Media(search: $search, type: ANIME) { id idMal } }', 'variables': {'search': title}}),
        timeout: const Duration(seconds: 5));
    if (r.statusCode < 300) {
      final d = json.decode(r.body);
      anilistId = dig(d, ['data', 'Media', 'id']);
      malId = dig(d, ['data', 'Media', 'idMal']);
    }
  } catch (_) {}
  if (anilistId == null) return const [];
  final episode = tv ? (q.episode ?? 1) : 1;
  final cookie = await _anvCookie();
  try {
    final res = await fetchRaw('$base/api/episode',
        method: 'POST',
        headers: {'Content-Type': 'application/json', 'Origin': base, 'Referer': '$base/', 'User-Agent': sdkUA, if (cookie.isNotEmpty) 'Cookie': cookie, 'Accept': '*/*'},
        body: json.encode({'anilistId': anilistId, 'malId': malId, 'episode': episode}),
        timeout: const Duration(seconds: 5));
    if (res.statusCode >= 300) return const [];
    final data = json.decode(res.body);
    final variants = dig(data, ['variants']);
    if (dig(data, ['status']) != 'ready' || variants is! List || variants.isEmpty) return const [];
    final playback = {'Origin': base, 'Referer': '$base/', if (cookie.isNotEmpty) 'Cookie': cookie, 'User-Agent': sdkUA};
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final v in variants) {
      final vType = '${firstTruthy([dig(v, ['id'])]) ?? 'sub'}'.toLowerCase();
      final vLabel = '${firstTruthy([dig(v, ['label'])]) ?? (vType == 'dub' ? 'Dub' : 'Sub')}';
      for (final src in (dig(v, ['sources']) as List?) ?? const []) {
        final u = dig(src, ['url']);
        if (u is! String || u.isEmpty) continue;
        final full = u.startsWith('http') ? u : '$base$u';
        if (!seen.add(full)) continue;
        out.add(FoundStream(
          url: full,
          server: 'ANV - ${'${firstTruthy([src['label']]) ?? 'Default'}'.trim()} ($vLabel)',
          type: full.contains('.m3u8') ? 'hls' : 'mp4',
          headers: playback,
        ));
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> anime123(FilmQuery q) async {
  const base = 'https://123animehub.cc';
  const cdnOrigin = 'https://play2.echovideo.ru';
  if (q.season == null) return const [];
  final meta = await getTmdbMetadata(q.id, q.hasEpisode);
  if (!meta.isAnime) return const [];

  final keywords = <String>[];
  for (final title in meta.titles) {
    final t = title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (!keywords.contains(t)) keywords.add(t);
    final words = title.split(RegExp(r'[\s:]+')).where((w) => w.length > 2).toList();
    if (words.length >= 2) {
      final short = words.take(3).join(' ').toLowerCase();
      if (!keywords.contains(short)) keywords.add(short);
    }
  }
  final slugs = <String>[];
  for (final k in keywords) {
    try {
      final data = await fetchJson('$base/ajax/film/search?keyword=${Uri.encodeComponent(k)}&_=${DateTime.now().millisecondsSinceEpoch}',
          headers: const {'X-Requested-With': 'XMLHttpRequest', 'Referer': '$base/', 'Accept': 'application/json', 'User-Agent': sdkUA},
          timeout: const Duration(seconds: 8));
      final html = '${dig(data, ['html']) ?? ''}';
      var idx = 0;
      while ((idx = html.indexOf('href="/anime/', idx)) != -1) {
        final start = idx + 13;
        final end = html.indexOf('"', start);
        final slug = html.substring(start, end);
        if (!slugs.contains(slug)) slugs.add(slug);
        idx = end;
      }
    } catch (_) {}
    if (slugs.isNotEmpty) break;
  }
  String? target;
  for (final slug in slugs) {
    try {
      final epr = q.season != null ? '$slug/${q.season}/${q.episode}' : '$slug/1';
      final data = await fetchJson('$base/ajax/episode/info?epr=${Uri.encodeComponent(epr)}&ts=1&_=${DateTime.now().millisecondsSinceEpoch}',
          headers: {'Referer': '$base/anime/$slug', 'X-Requested-With': 'XMLHttpRequest', 'Accept': 'application/json, text/javascript, */*; q=0.01', 'User-Agent': sdkUA},
          timeout: const Duration(seconds: 10));
      if (truthy(dig(data, ['target']))) {
        target = '${data['target']}';
        break;
      }
    } catch (_) {}
  }
  if (target == null) return const [];
  final embed = RegExp(r'/embed-[^/]+/([A-Za-z0-9+/=]+)$').firstMatch(target);
  if (embed == null) return const [];
  final origin = Uri.parse(target).origin;
  try {
    final embedRes = await fetchRaw(target, headers: const {'User-Agent': sdkUA}, timeout: const Duration(seconds: 10));
    if (embedRes.statusCode >= 300) return const [];
    final setCookie = embedRes.headers['set-cookie'];
    final data = await fetchJson('$origin/hs/getSources?id=${embed[1]}',
        headers: {'Referer': target, 'Accept': '*/*', 'User-Agent': sdkUA, if (setCookie != null) 'Cookie': setCookie.split(';').first.trim()},
        timeout: const Duration(seconds: 10));
    final srcs = dig(data, ['sources']);
    final url = srcs is String && srcs.isNotEmpty ? srcs : (srcs is List && srcs.isNotEmpty ? firstTruthy([dig(srcs, [0, 'file']), dig(srcs, [0, 'src']), dig(srcs, [0, 'url'])]) : null);
    if (url is! String) return const [];
    return [FoundStream(url: url, server: '123Anime', type: url.contains('.m3u8') ? 'hls' : 'mp4', headers: const {'Referer': '$cdnOrigin/', 'Origin': cdnOrigin})];
  } catch (_) {
    return const [];
  }
}

const _hexaBase = 'https://theemoviedb.hexa.su';
const _hexaCapUrl = 'https://cap.hexa.su/15d2cf0395';
const _hexaDecApi = 'https://enc-dec.app/api';
const _hexaUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';

const _hexaChallengeHeaders = {
  'Content-Type': 'application/json',
  'Accept': 'application/json',
  'Accept-Language': 'en-US,en;q=0.9,ru;q=0.8,fr;q=0.7,bg;q=0.6,pl;q=0.5,id;q=0.4,zh-CN;q=0.3,zh;q=0.2,ja;q=0.1,es;q=0.1',
  'Origin': 'https://hexa.su',
  'Referer': 'https://hexa.su/',
  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/145.0.0.0 Safari/537.36 OPR/129.0.0.0 (Edition std-2)',
};

const _hexaPlaybackHeaders = {
  'User-Agent': _hexaUA,
  'Referer': 'https://hexa.su/',
  'Origin': 'https://hexa.su',
};

String? _cachedCapToken;
int _tokenUseCount = 0;

Future<String?> _fetchCapToken() async {
  if (_cachedCapToken != null && _tokenUseCount < 18) {
    _tokenUseCount++;
    return _cachedCapToken;
  }
  try {
    final chalRes = await fetchJson('$_hexaCapUrl/challenge',
        method: 'POST', headers: _hexaChallengeHeaders, body: '{}', timeout: const Duration(seconds: 8));

    final encRes = await fetchJson('$_hexaDecApi/enc-hexa',
        method: 'POST',
        headers: {'Content-Type': 'application/json', 'User-Agent': _hexaUA},
        body: json.encode({'challenge_data': chalRes}),
        timeout: const Duration(seconds: 8));
    if (dig(encRes, ['status']) != 200 || !truthy(dig(encRes, ['result']))) return null;

    final redeemRes = await fetchJson('$_hexaCapUrl/redeem',
        method: 'POST',
        headers: _hexaChallengeHeaders,
        body: json.encode(encRes['result']),
        timeout: const Duration(seconds: 8));

    final token = dig(redeemRes, ['token']);
    if (token is String && token.isNotEmpty) {
      _cachedCapToken = token;
      _tokenUseCount = 1;
      return token;
    }
  } catch (_) {
    _cachedCapToken = null;
  }
  return null;
}

List<FoundStream> _extractHexaStreams(dynamic result) {
  if (result == null) return const [];
  dynamic data = result;
  if (data is String) {
    if (data.startsWith('{') || data.startsWith('[')) {
      try { data = json.decode(data); } catch (_) {}
    }
  }
  if (data is String && RegExp(r'^https?://').hasMatch(data)) {
    return [FoundStream(
      url: data,
      server: 'Hexa - Direct',
      quality: 'Auto',
      type: data.contains('.m3u8') ? 'hls' : (data.contains('.mpd') ? 'dash' : 'mp4'),
      headers: _hexaPlaybackHeaders,
    )];
  }
  final rawSources = data is List
      ? data
      : data is Map
          ? (data['sources'] is List ? data['sources'] : (data['streams'] is List ? data['streams'] : const []))
          : const [];

  final list = <FoundStream>[];
  for (final item in rawSources) {
    final streamUrl = (item is Map ? (item['url'] ?? item['file'] ?? item['src']) : (item is String ? item : null))?.toString();
    if (streamUrl == null || !streamUrl.startsWith('http')) continue;
    var quality = (item is Map ? (item['quality'] ?? item['label']) : null)?.toString() ?? 'Auto';
    if (RegExp(r'^\d+$').hasMatch(quality)) quality = '${quality}p';
    final t = (item is Map ? item['type'] : null)?.toString();
    list.add(FoundStream(
      url: streamUrl,
      server: 'Hexa - ${item is Map ? (item['server'] ?? item['name'] ?? 'Direct') : 'Direct'}',
      quality: quality,
      type: t ?? (streamUrl.contains('.m3u8') ? 'hls' : (streamUrl.contains('.mpd') ? 'dash' : 'mp4')),
      headers: _hexaPlaybackHeaders,
    ));
  }
  if (data is Map && data['url'] is String && (data['url'] as String).startsWith('http')) {
    final u = data['url'] as String;
    list.add(FoundStream(
      url: u,
      server: 'Hexa - ${data['server'] ?? 'Direct'}',
      quality: (data['quality'] ?? 'Auto').toString(),
      type: (data['type'] ?? (u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'))).toString(),
      headers: _hexaPlaybackHeaders,
    ));
  }
  return list;
}

Future<List<FoundStream>> hexa(FilmQuery q) async {
  final path = q.hasEpisode
      ? '/api/tmdb/tv/${q.id}/season/${q.season}/episode/${q.episode}/images'
      : '/api/tmdb/movie/${q.id}/images';
  final capToken = await _fetchCapToken();
  if (capToken == null) return const [];
  final rng = Random.secure();
  final keyBytes = List.generate(32, (_) => rng.nextInt(256));
  final key = keyBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  final headers = {
    'User-Agent': _hexaUA,
    'Referer': 'https://hexa.su/',
    'Origin': 'https://hexa.su',
    'Accept': 'text/plain',
    'X-Fingerprint-Lite': 'e9136c41504646444',
    'X-Cap-Token': capToken,
    'X-Api-Key': key,
  };
  try {
    final res = await fetchRaw('$_hexaBase$path', headers: headers, timeout: const Duration(seconds: 12));
    if (res.statusCode >= 300) {
      _cachedCapToken = null;
      return const [];
    }
    final encryptedText = res.body.trim();
    if (encryptedText.isEmpty) return const [];
    final decRes = await fetchJson('$_hexaDecApi/dec-hexa',
        method: 'POST',
        headers: {'Content-Type': 'application/json', 'User-Agent': _hexaUA},
        body: json.encode({'text': encryptedText, 'key': key}),
        timeout: const Duration(seconds: 10));
    if (dig(decRes, ['status']) != 200 || !truthy(dig(decRes, ['result']))) return const [];
    final streams = _extractHexaStreams(decRes['result']);
    final seen = <String>{};
    return [for (final s in streams) if (seen.add(s.url)) s];
  } catch (_) {
    return const [];
  }
}

const _cinesrcApi = 'https://enc-dec.app/api';
const _cinesrcUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.37 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.37';

int _csU32(int x) => x & 0xFFFFFFFF;
int _csRotl(int x, int n) {
  final s = n & 31;
  return _csU32((x << s) | ((x & 0xFFFFFFFF) >>> (32 - s)));
}
int _csImul(int a, int b) {
  final ah = (a >>> 16) & 0xffff;
  final al = a & 0xffff;
  final bh = (b >>> 16) & 0xffff;
  final bl = b & 0xffff;
  return _csU32(((ah * bl + al * bh) << 16) + al * bl);
}

const _csK = [
  0x46C6C721, 0x4230C311, 0x18223A1D, 0x56389BA7,
  0xD4A87103, 0x07CB9E2F, 0x73085F9D, 0xD2396A1F,
  0x23AE5ADD, 0x4646C48F, 0x0F4E0903, 0x808F5F31,
  0x953D4E07, 0x7E238FFF, 0x634595DF, 0xCB5E4301,
];

const _csSchedules = [
  [0, 7, 6, 3, 2, 1, 5, 4, 0, 2, 4, 6, 5, 1, 7, 3],
  [5, 2, 1, 3, 0, 4, 6, 7, 4, 1, 0, 7, 3, 6, 5, 2],
  [4, 0, 2, 1, 5, 7, 6, 3, 2, 6, 0, 7, 4, 3, 5, 1],
  [5, 4, 7, 0, 2, 3, 1, 6, 5, 1, 4, 0, 7, 2, 3, 6],
  [4, 7, 0, 2, 1, 6, 5, 3, 6, 1, 3, 2, 0, 7, 4, 5],
  [0, 7, 2, 6, 3, 4, 5, 1, 6, 5, 0, 2, 7, 1, 4, 3],
  [0, 4, 5, 3, 1, 7, 2, 6, 3, 7, 5, 6, 1, 0, 2, 4],
  [7, 6, 0, 4, 2, 5, 1, 3, 7, 5, 3, 4, 2, 6, 0, 1],
];

const _csPerms = [
  [3, 5, 1, 0, 2, 4],
  [2, 0, 4, 5, 3, 1],
  [1, 4, 5, 3, 0, 2],
  [2, 0, 1, 5, 4, 3],
  [4, 2, 1, 0, 3, 5],
  [5, 0, 2, 1, 3, 4],
  [4, 5, 1, 0, 3, 2],
  [4, 0, 3, 5, 1, 2],
];

Uint8List _csB64dec(String s) {
  var fixed = s.replaceAll('-', '+').replaceAll('_', '/');
  while (fixed.length % 4 != 0) { fixed += '='; }
  return base64.decode(fixed);
}

String _solveStage1(Map<String, dynamic> challenge1, String seed) {
  final c = _csB64dec(challenge1['w'] as String);
  final view = ByteData.sublistView(c);
  final mode = c[21];
  final diffVal = c[22];
  final varIdx = c[23];
  final rnd = c[24];
  final mB = c[25];
  final sI = c[26];
  final pI = c[27];

  final w0 = view.getUint32(0, Endian.little);
  final w1 = view.getUint32(4, Endian.little);
  final w2 = view.getUint32(8, Endian.little);
  final w3 = view.getUint32(12, Endian.little);
  final w = [w0, w1, w2, w3];

  final size = 1 << mB;
  final s = Uint32List(size);
  var x = _csU32(w[varIdx & 3] ^ _csK[sI] ^ _csImul(_csK[8 + sI], varIdx + 1));
  var y = _csU32(w[(varIdx + 1) & 3] ^ _csK[15 - sI]);

  for (var i = 0; i < size; i++) {
    x = _csU32(w[(i + sI) & 3] + x + _csImul(_csK[(i + varIdx) & 15], i + 1));
    x = _csU32(x ^ (x << 13));
    x = _csU32(x ^ (x >>> 17));
    x = _csU32(x ^ (x << 5));
    y = _csRotl(_csU32(_csImul(_csK[(i + 9) & 15], i + 3) ^ y ^ x), i + varIdx + sI);
    s[i] = _csU32(_csImul(_csK[(i + 5) & 15], i ^ varIdx) ^ _csRotl(w[(i + varIdx) & 3], i + sI) ^ x ^ y);
  }

  final seedBytes = Uint8List(seed.length ~/ 2);
  for (var i = 0; i < seedBytes.length; i++) {
    seedBytes[i] = int.parse(seed.substring(i * 2, i * 2 + 2), radix: 16);
  }

  final msg = Uint8List(88);
  msg.setRange(24, 24 + 16, c.sublist(0, 16));
  final cfg = mB ^ 0x6B29;
  msg[48] = 4;
  msg[49] = mode;
  msg[50] = varIdx;
  msg[51] = sI;
  msg[52] = pI;
  msg[53] = rnd;
  msg[54] = cfg & 0xff;
  msg[55] = cfg >> 8;
  msg.setRange(56, 56 + seedBytes.length, seedBytes);

  final mask = size - 1;
  final sch = _csSchedules[sI];
  final perm = _csPerms[pI];

  for (var n = 0; ; n++) {
    final lo = n & 0xFFFFFFFF;
    final hi = n >> 32;

    var ma = _csU32(w[0] ^ _csK[varIdx] ^ lo);
    var mb = _csU32(_csRotl(lo, varIdx + 7) ^ w[2]);
    var mc = _csU32(w[1] ^ _csK[8 + sI] ^ hi);
    var md = _csU32(_csRotl(lo ^ hi, sI + 11) ^ w[3]);
    var me = _csU32(_csK[sI + varIdx] ^ lo ^ hi);
    var mf = _csU32(_csK[15 - varIdx] ^ w[sI & 3]);

    for (var r = 0; r < rnd; r++) {
      final i1 = _csU32(_csRotl(mb, r + 1) ^ _csImul(_csK[r & 15], mf) ^ me ^ ma) & mask;
      final v1 = s[i1];
      final i2 = _csU32(_csRotl(me, varIdx + r + 3) ^ _csImul(_csK[(r + 7) & 15], md) ^ mc ^ v1) & mask;
      final op = sch[r];

      if (op == 0) {
        ma = _csRotl(_csU32(ma + md + v1), 5);
        mc = _csU32(_csImul(mc ^ mf ^ ma, 1187432225) + mb);
      } else if (op == 1) {
        mb = _csRotl(mc ^ me ^ mb ^ v1, 11);
        md = _csU32(_csImul(mb ^ ma, 1110491921) + md);
      } else if (op == 2) {
        mc = _csRotl(_csU32(mc + mb + v1), 17);
        ma = _csU32(_csImul(md ^ mf ^ mc, 404896285) ^ ma);
      } else if (op == 3) {
        md = _csRotl(ma ^ md ^ v1, 23);
        mb = _csU32(_csImul(mc ^ me ^ md, 1446550439) + mb);
      } else if (op == 4) {
        ma = _csU32(_csImul(ma ^ me ^ v1, 0xD4A87103) + _csRotl(mb, 7));
        md = _csU32(_csRotl(_csU32(mc + mf + ma), 13) ^ md);
      } else if (op == 5) {
        mc = _csU32(_csImul(_csU32(mc + mf + v1), 130784815) ^ _csRotl(md, 9));
        mb = _csU32(_csRotl(ma ^ me ^ mc, 19) + mb);
      } else if (op == 6) {
        mb = _csU32(_csImul(mb ^ mf ^ v1, 1929928605) + _csRotl(ma, 3));
        mc = _csU32(_csRotl(_csU32(md + me + mb), 15) ^ mc);
      } else {
        md = _csU32(_csImul(_csU32(md + me + v1), 0xD2396A1F) ^ _csRotl(mc, 21));
        ma = _csU32(_csRotl(mb ^ mf ^ md, 27) + ma);
      }

      final v2 = s[i2];
      if (((mf ^ r ^ v1) & 1) == 0) {
        mf = _csRotl(_csU32(v2 + mf + ma), r + 5);
        me = _csU32(_csImul(_csK[8 + op], v2 ^ me ^ mf) + md);
      } else {
        me = _csRotl(v2 ^ me ^ mb, r + 9);
        mf = _csU32(_csImul(_csK[(op + 11) & 15], _csU32(v2 + mf + me)) ^ mc);
      }
    }

    final mArr = [ma, mc, mb, md, mf, me];
    final v = [for (final idx in perm) mArr[idx]];

    final msgView = ByteData.sublistView(msg);
    msgView.setUint32(0, v[0], Endian.little);
    msgView.setUint32(4, v[1], Endian.little);
    msgView.setUint32(8, v[2], Endian.little);
    msgView.setUint32(12, v[3], Endian.little);
    msgView.setUint32(16, v[4], Endian.little);
    msgView.setUint32(20, v[5], Endian.little);
    msgView.setUint32(40, lo, Endian.little);
    msgView.setUint32(44, hi, Endian.little);

    final hashBytes = crypto.sha256.convert(msg).bytes;
    final b = diffVal ~/ 8;
    final rBits = diffVal % 8;
    var ok = true;
    for (var i = 0; i < b; i++) {
      if (hashBytes[i] != 0) { ok = false; break; }
    }
    if (ok && (rBits == 0 || (hashBytes[b] >> (8 - rBits)) == 0)) {
      return 'm4.${n.toRadixString(16)}';
    }
  }
}

Future<String> _offStage1(Map<String, dynamic> c, String seed) => Isolate.run(() => _solveStage1(c, seed));
Future<String> _offStage2(Map<String, dynamic> d) => Isolate.run(() => _solveStage2(d));

String _solveStage2(Map<String, dynamic> data) {
  final pack = (data['pack'] as List).cast<String>();
  final target = pack[0].split('').reversed.join();
  final salt = pack[3].split('').reversed.join();
  final r = pack[4].split('').reversed.join();

  String b64decStr(String s) {
    var fixed = s.replaceAll('-', '+').replaceAll('_', '/');
    while (fixed.length % 4 != 0) { fixed += '='; }
    return utf8.decode(base64.decode(fixed));
  }

  final body = b64decStr(r.split('.')[1]);
  final payload = b64decStr(body.split('.')[1]);
  final difficulty = ((json.decode(payload) as Map<String, dynamic>)['d'] as num).toInt();
  final width = (difficulty + 3) ~/ 4;
  final limit = 1 << difficulty;

  for (var counter = 0; counter < limit; counter++) {
    final key = counter.toRadixString(16).padLeft(width, '0');
    final digest = crypto.sha256.convert(utf8.encode('$salt$key')).toString();
    if (digest == target) return key;
  }
  throw Exception('no solution found');
}

Future<List<FoundStream>> cinesrc(FilmQuery q) async {
  const api = _cinesrcApi;
  final isTv = q.hasEpisode;
  final type = isTv ? 'tv' : 'movie';
  final url = isTv
      ? 'https://cinesrc.st/embed/tv/${q.id}?s=${q.season}&e=${q.episode}'
      : 'https://cinesrc.st/embed/movie/${q.id}';

  final headers = {
    'Origin': 'https://cinesrc.st',
    'Referer': 'https://cinesrc.st/',
    'Content-Type': 'text/plain;charset=UTF-8',
    'User-Agent': _cinesrcUA,
  };

  final fields = [type, q.id, if (isTv) '${q.season}' else null, if (isTv) '${q.episode}' else null];
  final encoded = base64Url.encode(utf8.encode(json.encode(fields))).replaceAll('=', '');

  try {
    final bootstrap = await fetchJson('https://cinesrc.st/api/c/bootstrap',
        method: 'POST', headers: {...headers, 'x-cs-q': encoded}, body: '{}');

    final cookies = {
      'x-cs-b': '20261014-a',
      'x-cs-q': encoded,
      'x-cs-r': '${bootstrap['r']}',
      'x-cs-p': '${bootstrap['p']}',
    };

    final challenge1 = await fetchJson('https://cinesrc.st/api/c/issue',
        headers: {...headers, ...cookies}) as Map<String, dynamic>;

    final seedRes = await fetchJson('$api/enc-cinesrc',
        method: 'POST',
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'data': {'url': url, 'user_agent': headers['User-Agent'], 'challenge_data': challenge1},
          'type': 'seed',
        }));
    final seedData = seedRes['result'] as Map<String, dynamic>;
    final solution1 = await _offStage1(challenge1, seedData['seed'] as String);

    final challenge2 = await fetchJson('https://cinesrc.st/api/c/stage2/issue',
        headers: {...headers, ...cookies}) as Map<String, dynamic>;
    final solution2 = await _offStage2(challenge2);

    final encryptRes = await fetchJson('$api/enc-cinesrc',
        method: 'POST',
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'data': {
            'url': url,
            'user_agent': headers['User-Agent'],
            'challenge_data': {
              'stage1': {'challenge': challenge1, 'solution': solution1},
              'stage2': {'challenge': challenge2, 'solution': solution2},
            },
            'state': seedData['state'],
          },
          'type': 'encrypt',
        }));

    final encData = encryptRes['result'] as Map<String, dynamic>;
    final token = '${encData['token']}::c3::${cookies['x-cs-r']}';
    final nextActions = encData['headers'] as Map<String, dynamic>;

    final providersText = await fetchText(url,
        method: 'POST',
        headers: {...headers, ...cookies, 'Next-Action': '${nextActions['getProviderList']}'},
        body: json.encode([]));

    List<dynamic>? providers;
    for (final rawLine in providersText.split('\n')) {
      final ci = rawLine.indexOf(':');
      if (ci != -1) {
        final candidate = rawLine.substring(ci + 1).trim();
        if (candidate.startsWith('[') && candidate.endsWith(']')) {
          try { providers = json.decode(candidate) as List; break; } catch (_) {}
        }
      }
    }
    if (providers == null || providers.isEmpty) return const [];

    for (final providerObj in providers) {
      final provider = providerObj['id'];
      final streamPayload = [
        q.id,
        isTv ? 'show' : type,
        isTv ? '${q.season}' : r'$undefined',
        isTv ? '${q.episode}' : r'$undefined',
        token,
        provider,
      ];

      String streamRes;
      try {
        streamRes = await fetchText(url,
            method: 'POST',
            headers: {...headers, ...cookies, 'Next-Action': '${nextActions['getStream']}'},
            body: json.encode(streamPayload));
      } catch (_) { continue; }

      if (streamRes.contains('"status":500') || streamRes.contains('invalid_challenge') || streamRes.length < 10) continue;

      dynamic decryptRes;
      try {
        decryptRes = await fetchJson('$api/dec-cinesrc',
            method: 'POST',
            headers: {'Content-Type': 'application/json'},
            body: json.encode({'text': streamRes, 'state': encData['state']}));
      } catch (_) { continue; }

      if (dig(decryptRes, ['status']) != 200 || !truthy(dig(decryptRes, ['result']))) continue;

      var resultData = decryptRes['result'];
      if (resultData is String) {
        try { resultData = json.decode(resultData); } catch (_) {}
      }

      String? streamUrl;
      if (resultData is Map) {
        if (resultData['url'] is List) {
          streamUrl = dig(resultData, ['url', 0, 'url']) as String?;
        } else if (resultData['url'] is String) {
          streamUrl = resultData['url'] as String;
        } else if (resultData['file'] is String) {
          streamUrl = resultData['file'] as String;
        } else if (resultData['sources'] is List) {
          streamUrl = dig(resultData, ['sources', 0, 'url']) as String?;
        }
      }

      if (streamUrl != null) {
        if (streamUrl.startsWith('/')) streamUrl = 'https://cinesrc.st$streamUrl';
        final rHeaders = (resultData is Map && resultData['headers'] is Map)
            ? (resultData['headers'] as Map).map((k, v) => MapEntry('$k', '$v'))
            : const {'Referer': 'https://cinesrc.st/', 'Origin': 'https://cinesrc.st'};
        return [FoundStream(
          url: streamUrl,
          server: 'CineSrc - ${providerObj['name'] ?? provider}',
          quality: 'Auto',
          type: streamUrl.contains('.m3u8') ? 'hls' : 'mp4',
          headers: rHeaders,
        )];
      }
    }
    return const [];
  } catch (_) {
    return const [];
  }
}

const _mappleBase = 'https://mapple.fun';
const _mappleMobileUA = 'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
const _mappleDsktpUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';

const _mappleServers = [
  {'name': 'Zeus', 'source': 'mapple'},
  {'name': 'Poseidon', 'source': 's25'},
  {'name': 'Aphrodite', 'source': 's6'},
  {'name': 'Hephaestus', 'source': 's15'},
  {'name': 'Prometheus', 'source': 's10'},
  {'name': 'Atlas', 'source': 's1'},
];

const _mapplePlayback = {
  'User-Agent': _mappleDsktpUA,
  'Origin': _mappleBase,
  'Referer': '$_mappleBase/',
};

String? _mpSolvePoW(String challenge, int difficulty) {
  for (var nonce = 0; nonce < 20000000; nonce++) {
    final h = crypto.sha256.convert(utf8.encode('$challenge$nonce')).bytes;
    var bits = difficulty, i = 0;
    while (bits >= 8 && h[i] == 0) {
      bits -= 8;
      i++;
    }
    if (bits <= 0 || (bits < 8 && h[i] >> (8 - bits) == 0)) return '$nonce';
  }
  return null;
}

Future<String?> _mpOffPoW(String challenge, int difficulty) => Isolate.run(() => _mpSolvePoW(challenge, difficulty));

class _MpCookieJar {
  final _cookies = <String, String>{};
  void update(http.Response r) {
    final raw = r.headers['set-cookie'];
    if (raw == null) return;
    for (final cookie in raw.split(RegExp(r',(?=[^ ])'))) {
      final pair = cookie.split(';')[0].split('=');
      if (pair.length >= 2) _cookies[pair[0].trim()] = pair.sublist(1).join('=').trim();
    }
  }
  String serialize() => _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

Future<http.Response> _mpFetch(String url, {String method = 'GET', Map<String, String> headers = const {}, String? body}) async {
  final rq = http.Request(method, Uri.parse(url))
    ..followRedirects = true
    ..headers.addAll(headers);
  if (body != null) rq.body = body;
  final res = await netClient.send(rq).timeout(const Duration(seconds: 25));
  return http.Response.fromStream(res).timeout(const Duration(seconds: 25));
}

Future<Map<String, dynamic>?> _mpCreateSession(int tmdbId, String mediaType, String tvSlug, String referer) async {
  try {
    final jar = _MpCookieJar();
    final homeRes = await _mpFetch('$_mappleBase/', headers: {'User-Agent': _mappleMobileUA, 'Accept': 'text/html'});
    jar.update(homeRes);

    final tokenRes = await _mpFetch('$_mappleBase/api/ui/session',
        method: 'POST',
        headers: {
          'User-Agent': _mappleMobileUA, 'Accept': '*/*',
          'Origin': _mappleBase, 'Referer': referer,
          'Content-Type': 'application/json',
          'Cookie': jar.serialize(),
        },
        body: '');
    jar.update(tokenRes);

    final tokenData = (() { try { return json.decode(tokenRes.body) as Map<String, dynamic>; } catch (_) { return null; } })();
    final requestToken = tokenData?['token'] as String?;
    if (requestToken == null) return null;

    final payload = {'mediaId': tmdbId, 'mediaType': mediaType, 'tv_slug': tvSlug, 'requestToken': requestToken};

    Future<Map<String, dynamic>?> initPlayback(Map<String, dynamic> body) async {
      final res = await _mpFetch('$_mappleBase/api/playback-init',
          method: 'POST',
          headers: {
            'User-Agent': _mappleMobileUA, 'Accept': '*/*',
            'Origin': _mappleBase, 'Referer': referer,
            'Content-Type': 'application/json',
            'Cookie': jar.serialize(),
          },
          body: json.encode(body));
      jar.update(res);
      try { return json.decode(res.body) as Map<String, dynamic>; } catch (_) { return null; }
    }

    var result = await initPlayback(payload);
    if (result?['success'] == true && result?['token'] != null) {
      return {'requestToken': requestToken, 'playbackToken': result!['token'], 'jar': jar, 'referer': referer};
    }

    if (result?['requiresPow'] == true && result?['pow'] != null) {
      final powData = result!['pow'] as Map<String, dynamic>;
      final challenge = '${powData['challenge']}';
      final difficulty = (powData['difficulty'] as num?)?.toInt() ?? 18;
      final nonce = await _mpOffPoW(challenge, difficulty);
      if (nonce == null) return null;

      result = await initPlayback({
        ...payload,
        'pow': {'challengeId': powData['challengeId'], 'nonce': nonce},
      });

      if (result?['token'] != null) {
        return {'requestToken': requestToken, 'playbackToken': result!['token'], 'jar': jar, 'referer': referer};
      }
    }
    return null;
  } catch (_) {
    return null;
  }
}

String _mpResolvePlaylistUrl(String entry, String playlistUrl) {
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(entry)) return entry;
  final cleanUrl = playlistUrl.split('#')[0].split('?')[0];
  if (entry.startsWith('/')) {
    final origin = RegExp(r'^(https?://[^/]+)', caseSensitive: false).firstMatch(cleanUrl);
    return '${origin?[1] ?? ''}$entry';
  }
  return '${cleanUrl.substring(0, cleanUrl.lastIndexOf('/') + 1)}$entry';
}

Future<List<Map<String, String>>?> _mpParseMasterPlaylist(String playlistUrl, Map<String, String> headers) async {
  try {
    final res = await fetchRaw(playlistUrl, headers: headers, timeout: const Duration(seconds: 5));
    if (res.statusCode >= 300) return null;
    final text = res.body;
    if (!text.contains('#EXT-X-STREAM-INF')) return null;
    final lines = text.split('\n');
    final variants = <Map<String, String>>[];
    var currentQuality = '1080p';
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        final resMatch = RegExp(r'RESOLUTION=\d+x(\d+)', caseSensitive: false).firstMatch(line);
        if (resMatch != null) currentQuality = '${resMatch[1]}p';
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        variants.add({'url': _mpResolvePlaylistUrl(line, playlistUrl), 'quality': currentQuality});
        currentQuality = '1080p';
      }
    }
    return variants.isNotEmpty ? variants : null;
  } catch (_) {
    return null;
  }
}

Future<List<FoundStream>> _mpFetchServer(
    Map<String, String> server, int tmdbId, String mediaType, String tvSlug, Map<String, dynamic> session) async {
  final sourceKey = server['source']!;
  final jar = session['jar'] as _MpCookieJar;
  final referer = session['referer'] as String;
  final requestToken = session['requestToken'] as String;
  final playbackToken = session['playbackToken'] as String;
  try {
    final encryptRes = await _mpFetch('$_mappleBase/api/encrypt',
        method: 'POST',
        headers: {
          'User-Agent': _mappleMobileUA, 'Accept': '*/*',
          'Origin': _mappleBase, 'Referer': referer,
          'Content-Type': 'application/json',
          'Cookie': jar.serialize(),
        },
        body: json.encode({
          'data': {'mediaId': tmdbId, 'mediaType': mediaType, 'tv_slug': tvSlug, 'source': sourceKey},
          'endpoint': 'stream-encrypted',
          'requestToken': requestToken,
        }));
    jar.update(encryptRes);
    final encrypted = (() { try { return json.decode(encryptRes.body) as Map<String, dynamic>; } catch (_) { return null; } })();
    if (encrypted?['url'] == null) return const [];

    final streamEndpoint = '$_mappleBase${encrypted!['url']}&requestToken=${Uri.encodeComponent(requestToken)}&token=${Uri.encodeComponent(playbackToken)}';
    final streamRes = await _mpFetch(streamEndpoint,
        headers: {
          'User-Agent': _mappleMobileUA, 'Accept': '*/*',
          'Origin': _mappleBase, 'Referer': referer,
          'Cookie': jar.serialize(),
        });
    jar.update(streamRes);
    final streamData = (() { try { return json.decode(streamRes.body) as Map<String, dynamic>; } catch (_) { return null; } })();
    final streamUrl = dig(streamData, ['data', 'stream_url']) as String?;
    if (streamUrl == null || streamUrl.contains('playback-unavailable')) return const [];

    final variants = await _mpParseMasterPlaylist(streamUrl, _mapplePlayback);
    if (variants != null && variants.isNotEmpty) {
      return [for (final v in variants) FoundStream(
        url: v['url']!,
        quality: v['quality']!,
        server: 'Mapple - ${server['name']}',
        type: 'hls',
        headers: _mapplePlayback,
      )];
    }
    return [FoundStream(url: streamUrl, quality: 'Auto', server: 'Mapple - ${server['name']}', type: streamUrl.contains('.m3u8') ? 'hls' : 'mp4', headers: _mapplePlayback)];
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> mapple(FilmQuery q) async {
  final isTv = q.hasEpisode;
  final type = isTv ? 'tv' : 'movie';
  final tvSlug = isTv ? '${q.season}-${q.episode}' : '';
  final referer = isTv
      ? '$_mappleBase/tv/${q.id}/${q.season}/${q.episode}'
      : '$_mappleBase/movie/${q.id}';

  final session = await _mpCreateSession(q.tmdbId, type, tvSlug, referer);
  if (session == null) return const [];

  final results = await Future.wait([
    for (final server in _mappleServers)
      _mpFetchServer(server, q.tmdbId, type, tvSlug, session).catchError((_) => const <FoundStream>[]),
  ]);

  final seen = <String>{};
  return [for (final list in results) for (final s in list) if (seen.add(s.url)) s];
}


const _cjWing = 'https://api.wing.st';
const _cjEncDec = 'https://enc-dec.app/api';
const _cjHeaders = {'User-Agent': sdkUA, 'Referer': 'https://cinejoy.pk/', 'Origin': 'https://cinejoy.pk'};
const _cjServers = ['light', 'lisbon', 'nebula', 'sirius', 'polaris'];

Future<List<FoundStream>> cinejoy(FilmQuery q) async {
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    var servers = [(name: 'Light', uhd: true), (name: 'Lisbon', uhd: true), (name: 'Nebula', uhd: false)];
    try {
      final listed = await fetchJson('$_cjWing/servers', headers: {..._cjHeaders, 'Accept': '*/*'}, timeout: const Duration(seconds: 3));
      final known = [
        for (final s in (dig(listed, ['servers']) as List?) ?? const [])
          if (_cjServers.contains('${dig(s, ['name']) ?? ''}'.toLowerCase())) (name: '${s['name']}', uhd: dig(s, ['4k']) == true),
      ];
      if (known.isNotEmpty) servers = known;
    } catch (_) {}
    final found = await Future.wait([
      for (final s in servers)
        _cjServer(q, meta, s.name, s.uhd)
            .timeout(const Duration(seconds: 10), onTimeout: () => const <FoundStream>[])
            .catchError((Object _) => const <FoundStream>[]),
    ]);
    final seen = <String>{};
    return [for (final list in found) for (final f in list) if (seen.add(f.url)) f];
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> _cjServer(FilmQuery q, TmdbMeta meta, String server, bool uhd) async {
  final params = {
    'title': meta.title.isEmpty ? 'Media' : meta.title,
    'type': q.hasEpisode ? 'series' : 'movie',
    'year': '${meta.year ?? ''}',
    'imdb': meta.imdbId ?? '',
    'tmdb': q.id,
    'server': server,
    if (q.hasEpisode) ...{'season': '${q.season}', 'episode': '${q.episode}'},
  };
  final query = [for (final e in params.entries) '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}'].join('&');
  final enc = await fetchJson('$_cjEncDec/enc-cinejoy?url=${Uri.encodeComponent('$_cjWing/?$query')}',
      headers: const {'User-Agent': sdkUA, 'Accept': 'application/json'}, timeout: const Duration(seconds: 4));
  final data = dig(enc, ['result', 'data']), state = dig(enc, ['result', 'state']);
  if (data is! String || data.isEmpty || !truthy(state)) return const [];

  final sealed = await fetchRaw('$_cjWing/g',
      method: 'POST', headers: {..._cjHeaders, 'Accept': '*/*'}, body: base64Url.decode(base64Url.normalize(data)), timeout: const Duration(seconds: 5));
  if (sealed.statusCode < 200 || sealed.statusCode >= 300 || sealed.bodyBytes.isEmpty) return const [];

  final dec = await fetchJson('$_cjEncDec/dec-cinejoy',
      method: 'POST',
      headers: const {'User-Agent': sdkUA, 'Content-Type': 'application/json'},
      body: json.encode({'text': base64Url.encode(sealed.bodyBytes).replaceAll('=', ''), 'state': state}),
      timeout: const Duration(seconds: 4));
  final items = dig(dec, ['result', 'data', 'stream']);
  if (items is! List) return const [];

  final out = <FoundStream>[];
  for (final item in items) {
    final playlist = dig(item, ['playlist']);
    if (playlist is! String || !playlist.startsWith('http')) continue;
    final String text;
    try {
      text = await fetchText(playlist, headers: _cjHeaders, timeout: const Duration(milliseconds: 2500));
    } catch (_) {
      continue;
    }
    if (!text.contains('#EXTM3U')) continue;
    var best = 0, bestW = 0;
    for (final m in RegExp(r'RESOLUTION=(\d+)x(\d+)', caseSensitive: false).allMatches(text)) {
      final h = int.parse(m[2]!);
      if (h > best) (best, bestW) = (h, int.parse(m[1]!));
    }
    if (best == 0) best = int.tryParse(RegExp(r'(\d{3,4})p\.m3u8').firstMatch(Uri.parse(playlist).path)?[1] ?? '') ?? 0;
    final quality = best == 0
        ? 'Auto'
        : (bestW >= 3800 || best >= 2160 ? '4K' : (best >= 1440 ? '1440p' : (best >= 1080 ? '1080p' : (best >= 720 ? '720p' : '${best}p'))));
    out.add(FoundStream(url: playlist, server: 'Cinejoy $server', quality: quality, type: 'hls', headers: _cjHeaders, subtitles: cinejoyCaptions(item, server)));
  }
  return out;
}

List<SubtitleTrack> cinejoyCaptions(dynamic item, String server) {
  final captions = dig(item, ['captions']);
  if (captions is! List) return const [];
  const asked = {'Referer': 'https://cinejoy.pk/', 'Origin': 'https://cinejoy.pk'};
  final out = <SubtitleTrack>[];
  final seen = <String>{};
  for (final c in captions) {
    final url = dig(c, ['url']) ?? dig(c, ['file']);
    if (url is! String || !url.startsWith('http') || !seen.add(url)) continue;
    final lang = '${dig(c, ['language']) ?? dig(c, ['lang']) ?? dig(c, ['label']) ?? ''}';
    final type = '${dig(c, ['type']) ?? ''}'.toLowerCase();
    final format = type.contains('srt') || url.toLowerCase().split('?').first.endsWith('.srt') ? 'srt' : 'vtt';
    out.add(streamSubtitle(out.length + 1, 'Cinejoy $server', lang, url, format: format, headers: asked));
  }
  return out;
}



String _stripTags(String html) => html.replaceAll(RegExp(r'<[^>]*>'), '').trim();

String _decodeHtml(String text) => text
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#039;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&nbsp;', ' ');

List<({String href, String text})> _extractAnchors(String html, [String? baseUrl]) {
  final out = <({String href, String text})>[];
  for (final m in RegExp(r'<a\b([^>]*)>([\s\S]*?)</a>', caseSensitive: false).allMatches(html)) {
    final attrs = m[1]!;
    final inner = m[2]!;
    final hrefM = RegExp(r'''href\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false).firstMatch(attrs);
    var href = hrefM != null ? _decodeHtml(hrefM[1] ?? hrefM[2] ?? '') : '';
    if (href.isEmpty) continue;
    if (!href.startsWith('http') && baseUrl != null) {
      if (href.startsWith('/')) {
        final origin = RegExp(r'^(https?://[^/]+)').firstMatch(baseUrl);
        href = '${origin?[1] ?? ''}$href';
      } else {
        final base = baseUrl.endsWith('/') ? baseUrl : '${baseUrl.substring(0, baseUrl.lastIndexOf('/') + 1)}';
        href = '$base$href';
      }
    }
    out.add((href: href, text: _stripTags(inner).trim()));
  }
  return out;
}


Future<List<FoundStream>> bikiniflix(FilmQuery q) async {
  const base = 'https://media.bikiniflix.xyz';
  const headers = {'Referer': 'https://bikiniflix.gg/', 'Origin': 'https://bikiniflix.gg'};
  final path = q.hasEpisode
      ? 'source4/tv/${q.id}/${q.season}/${q.episode}'
      : 'source4/movie/${q.id}';
  try {
    final data = await fetchJson('$base/$path', headers: headers);
    final url = dig(data, ['url']) as String?;
    if (url == null || url.isEmpty) return const [];
    return [FoundStream(url: url, server: 'BikiniFlix', quality: 'Auto', type: url.contains('.m3u8') ? 'hls' : 'mp4', headers: headers)];
  } catch (_) {
    return const [];
  }
}


Future<List<FoundStream>> fourMovies(FilmQuery q) async {
  const base = 'https://4movie.in';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  const headers = {'User-Agent': ua, 'Referer': '$base/', 'Origin': base, 'Accept': 'application/json, text/plain, */*'};
  const playback = {'User-Agent': ua, 'Referer': '$base/', 'Origin': base};
  final query = q.hasEpisode
      ? 'tmdb=${q.id}&type=tv&season=${q.season}&episode=${q.episode}'
      : 'tmdb=${q.id}&type=movie';
  try {
    final data = await fetchJson('$base/api/hubcloud?$query', headers: headers);
    if (data?['ok'] != true || data?['streams'] is! List) return const [];
    final seen = <String>{};
    final out = <FoundStream>[];
    for (final s in data['streams'] as List) {
      final raw = s['rawUrl'] as String?;
      if (raw != null && raw.isNotEmpty && seen.add(raw)) {
        out.add(FoundStream(
          url: raw, server: '4Movies - ${s['name'] ?? 'Direct'}',
          quality: '${s['quality'] ?? 'Auto'}',
          type: '${s['type'] ?? (raw.contains('.m3u8') ? 'hls' : 'mp4')}', headers: playback));
      }
      final proxy = s['url'] as String?;
      if (proxy != null) {
        final full = proxy.startsWith('http') ? proxy : '$base${proxy.startsWith('/') ? '' : '/'}$proxy';
        if (seen.add(full)) {
          out.add(FoundStream(
            url: full, server: '4Movies - ${s['name'] != null ? '${s['name']} (Proxy)' : 'Proxy'}',
            quality: '${s['quality'] ?? 'Auto'}', type: '${s['type'] ?? 'hls'}', headers: playback));
        }
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}


Future<List<FoundStream>> hdhub(FilmQuery q) async {
  const base = 'https://hdhub.thevolecitor.qzz.io';
  final imdb = await resolveImdbId(q.id, q.isTv);
  if (imdb.isEmpty) return const [];
  final config = base64.encode(utf8.encode(json.encode({'torbox': 'unset', 'qualities': '2160p,1080p,720p', 'sort': 'desc', 'catalogs': 'featured,popular'})));
  final type = q.isTv ? 'series' : 'movie';
  final url = '$base/$config/stream/$type/$imdb${q.hasEpisode ? ':${q.season}:${q.episode}' : ''}.json';
  try {
    final data = await fetchJson(url);
    if (data?['streams'] is! List) return const [];
    final out = <FoundStream>[];
    for (final st in data['streams'] as List) {
      final u = '${st['url'] ?? ''}'.trim();
      if (u.isEmpty) continue;
      final lower = u.toLowerCase();
      if (lower.contains('hubcloud') || lower.contains('pixeldrain.dev') || lower.endsWith('.zip')) continue;
      final bh = st['behaviorHints'];
      final rh = bh is Map ? (bh['proxyHeaders'] is Map ? (bh['proxyHeaders']['request'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) : null) : null;
      out.add(FoundStream(url: u, server: 'HDHub - ${st['name'] ?? 'Server'}', quality: 'Auto', type: u.contains('.m3u8') ? 'hls' : 'mp4', headers: rh ?? const {}));
    }
    return out;
  } catch (_) {
    return const [];
  }
}


Future<List<FoundStream>> cinezo(FilmQuery q) async {
  const playerHeaders = {'Referer': 'https://player.cinezo.live/', 'Origin': 'https://player.cinezo.live'};
  final out = <FoundStream>[];
  final seen = <String>{};

  try {
    final pfUrl = q.hasEpisode
        ? 'https://punkflix.net/tv/${q.id}/${q.season}/${q.episode}.json'
        : 'https://punkflix.net/movie/${q.id}.json';
    final pfData = await fetchJson(pfUrl, headers: playerHeaders, timeout: const Duration(seconds: 8));
    final src = dig(pfData, ['source']) as String?;
    if (src != null && src.isNotEmpty && seen.add(src)) {
      out.add(FoundStream(url: src, server: 'Cinezo - PunkFlix', quality: 'Auto', type: src.contains('.m3u8') ? 'hls' : 'mp4', headers: playerHeaders));
    }
  } catch (_) {}

  const flikServers = ['sadie', 'berlin', 'jennifer', 'anne', 'zendaya', 'scarlet'];
  final flikResults = await Future.wait([
    for (final srv in flikServers)
      (() async {
        try {
          final url = q.hasEpisode
              ? 'https://proxy1.flikhub.net/tv?id=${q.id}&season=${q.season}&episode=${q.episode}&s=${q.season}&e=${q.episode}&mode=json&sources=$srv&hevc=1'
              : 'https://proxy1.flikhub.net/movie?id=${q.id}&mode=json&sources=$srv&hevc=1';
          final data = await fetchJson(url, headers: playerHeaders, timeout: const Duration(seconds: 8));
          if (data == null) return const <FoundStream>[];
          final sources = data['source'] is List ? data['source'] as List : (data['source'] is Map ? [data['source']] : [data]);
          final list = <FoundStream>[];
          for (final src in sources) {
            final u = src is Map ? (src['url'] ?? src['file'] ?? src['src'])?.toString() : src?.toString();
            if (u == null || !u.startsWith('http') || !seen.add(u)) continue;
            final qRaw = src is Map ? (src['quality'] ?? src['label'])?.toString() : null;
            var quality = qRaw ?? 'Auto';
            if (RegExp(r'^\d+$').hasMatch(quality)) quality = '${quality}p';
            list.add(FoundStream(url: u, server: 'Cinezo - ${srv[0].toUpperCase()}${srv.substring(1)}', quality: quality, type: u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'), headers: playerHeaders));
          }
          return list;
        } catch (_) { return const <FoundStream>[]; }
      })(),
  ]);
  for (final list in flikResults) out.addAll(list);
  return out;
}


Future<List<FoundStream>> cyneva(FilmQuery q) async {
  const apiBase = 'https://api.cyneva.space';
  const origin = 'https://cyneva.space';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  final sseUrl = q.hasEpisode
      ? '$apiBase/api/v1/streams/tv/${q.id}/sse?season=${q.season}&episode=${q.episode}&lang=en&mode=balanced&hevc=1'
      : '$apiBase/api/v1/streams/movie/${q.id}/sse?lang=en&mode=balanced&hevc=1';
  try {
    final res = await fetchRaw(sseUrl, headers: {'User-Agent': ua, 'Accept': 'text/event-stream', 'Origin': origin, 'Referer': '$origin/'}, timeout: const Duration(seconds: 20));
    if (res.statusCode >= 300) return const [];
    final body = res.body;
    List<dynamic> latestSources = [];
    var currentEvent = '';
    for (final line in body.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) { currentEvent = ''; continue; }
      if (trimmed.startsWith('event:')) { currentEvent = trimmed.substring(6).trim(); continue; }
      if (trimmed.startsWith('data:')) {
        final jsonStr = trimmed.substring(5).trim();
        if (jsonStr.isEmpty) continue;
        try {
          final data = json.decode(jsonStr);
          if (data is Map && data['sources'] is List && (data['sources'] as List).isNotEmpty) {
            latestSources = data['sources'] as List;
          }
        } catch (_) {}
        if (currentEvent == 'complete') break;
      }
    }
    if (latestSources.isEmpty) return const [];
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final src in latestSources) {
      var rawUrl = src?['url'] as String?;
      if (rawUrl == null) continue;
      Map<String, String> headers = {'User-Agent': ua, 'Referer': '$origin/', 'Origin': origin};
      if (!rawUrl.startsWith('http')) {
        try {
          final full = Uri.parse(apiBase).resolve(rawUrl);
          final token = full.queryParameters['token'];
          if (token != null && token.contains('.')) {
            final parts = token.split('.');
            if (parts.length > 1) {
              final payload = json.decode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
              if (payload is Map && payload['u'] is String && (payload['u'] as String).startsWith('http')) {
                rawUrl = payload['u'] as String;
                if (payload['h'] is Map) {
                  headers = {'User-Agent': ua, ...Map.from(payload['h']).map((k, v) => MapEntry('$k', '$v'))};
                }
              }
            }
          }
          if (!rawUrl.startsWith('http')) rawUrl = full.toString();
        } catch (_) { continue; }
      }
      if (!seen.add(rawUrl)) continue;
      final quality = src['quality']?.toString() ?? (src['resolution'] != null ? '${src['resolution']}p' : 'Auto');
      final kind = src['kind']?.toString();
      final t = kind == 'mp4' ? 'mp4' : (kind == 'dash' || rawUrl.contains('.mpd') ? 'dash' : (rawUrl.contains('.mp4') ? 'mp4' : 'hls'));
      out.add(FoundStream(url: rawUrl, server: 'Cyneva - ${src['serverName'] ?? src['providerLabel'] ?? src['providerId'] ?? 'Direct'}', quality: quality, type: t, headers: headers));
    }
    return out;
  } catch (_) {
    return const [];
  }
}


Future<List<FoundStream>> streamlyFun(FilmQuery q) async {
  const base = 'https://www.streamlyfun.in';
  const ua = sdkUA;
  const headers = {'User-Agent': ua, 'Accept': '*/*', 'Referer': '$base/', 'Origin': base};
  const playback = {'User-Agent': ua, 'Referer': '$base/', 'Origin': base};
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    final title = meta.title.isNotEmpty ? meta.title : q.id;
    final year = meta.year?.toString() ?? '';
    final serversData = await fetchJson('$base/api/stream/servers', headers: headers, timeout: const Duration(seconds: 8));
    if (serversData?['success'] != true) return const [];
    final disabled = <String>{for (final id in (serversData['disabledIds'] as List?) ?? []) '$id'};
    final active = <String, Map<String, dynamic>>{
      for (final srv in (serversData['activeServers'] as List?) ?? []) '${srv['id']}': srv is Map<String, dynamic> ? srv : {},
    };
    var chain = serversData['generalChain'] as List?;
    final serverIds = (chain != null && chain.isNotEmpty ? chain.map((e) => '$e') : active.keys)
        .where((id) => !disabled.contains(id) && (active[id]?['isNativeHLS'] != false))
        .toList();
    if (serverIds.isEmpty) return const [];
    final baseParams = {'tmdbId': q.id, 'title': title, 'type': q.isTv ? 'tv' : 'movie', 'season': q.hasEpisode ? '${q.season}' : '1', 'episode': q.hasEpisode ? '${q.episode}' : '1', 'audio': 'sub', if (year.isNotEmpty) 'year': year};
    final results = await Future.wait([
      for (final serverId in serverIds)
        (() async {
          try {
            final params = {'server': serverId, ...baseParams};
            final qs = params.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}').join('&');
            return await fetchJson('$base/api/stream/resolve?$qs', headers: headers, timeout: const Duration(seconds: 12));
          } catch (_) { return null; }
        })(),
    ]);
    final out = <FoundStream>[];
    final seen = <String>{};
    for (var i = 0; i < results.length; i++) {
      final data = results[i];
      if (data == null || data['success'] != true || data['mode'] != 'hls') continue;
      final serverId = serverIds[i];
      final serverLabel = data['serverName']?.toString() ?? active[serverId]?['name']?.toString() ?? serverId;
      for (final qSrc in (data['qualitySources'] as List?) ?? []) {
        var u = qSrc?['streamUrl']?.toString();
        if (u == null || u.isEmpty) continue;
        if (!u.startsWith('http')) u = Uri.parse(base).resolve(u).toString();
        if (!seen.add(u)) continue;
        out.add(FoundStream(url: u, server: 'StreamlyFun - $serverLabel', quality: qSrc['label']?.toString() ?? (qSrc['height'] != null ? '${qSrc['height']}p' : 'Auto'), type: u.contains('.mpd') ? 'dash' : (u.contains('.mp4') ? 'mp4' : 'hls'), headers: playback));
      }
      var mainUrl = data['streamUrl']?.toString();
      if (mainUrl != null && mainUrl.isNotEmpty) {
        if (!mainUrl.startsWith('http')) mainUrl = Uri.parse(base).resolve(mainUrl).toString();
        if (seen.add(mainUrl)) {
          out.add(FoundStream(url: mainUrl, server: 'StreamlyFun - $serverLabel', quality: data['quality']?.toString() ?? 'Auto', type: mainUrl.contains('.mpd') ? 'dash' : (mainUrl.contains('.mp4') ? 'mp4' : 'hls'), headers: playback));
        }
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}


String? _reelixToken;
int _reelixTokenExpiry = 0;

Future<List<FoundStream>> reeflix(FilmQuery q) async {
  const base = 'https://reeflix.st';
  const headers = {'Origin': base, 'Referer': '$base/', 'User-Agent': sdkUA};
  try {
    if (_reelixToken == null || DateTime.now().millisecondsSinceEpoch > _reelixTokenExpiry) {
      final tokenData = await fetchJson('$base/svc/stream/token', headers: headers, timeout: const Duration(seconds: 5));
      final key = tokenData?['key'] as String?;
      if (key != null && key.isNotEmpty) {
        _reelixToken = key;
        final ttl = tokenData['expiresInMs'] is num && (tokenData['expiresInMs'] as num) > 60000 ? (tokenData['expiresInMs'] as num).toInt() - 60000 : 18000000;
        _reelixTokenExpiry = DateTime.now().millisecondsSinceEpoch + ttl;
      }
    }
    if (_reelixToken == null) return const [];
    final meta = await getTmdbMetadata(q.id, q.isTv);
    final title = meta.title;
    final year = '${meta.year ?? ''}';
    String endpoint;
    if (q.hasEpisode) {
      final seriesTitle = title.isNotEmpty ? '$title - S${q.season}E${q.episode}' : 'S${q.season}E${q.episode}';
      endpoint = '$base/stream/tv/${q.id}?key=$_reelixToken&title=${Uri.encodeComponent(seriesTitle)}&year=${Uri.encodeComponent(year)}&season=${q.season}&episode=${q.episode}';
    } else {
      endpoint = '$base/stream/movie/${q.id}?key=$_reelixToken&title=${Uri.encodeComponent(title)}&year=${Uri.encodeComponent(year)}';
    }
    final text = await fetchText(endpoint, headers: headers, timeout: const Duration(seconds: 10));
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final block in text.split(RegExp(r'\n\s*\n'))) {
      if (block.trim().isEmpty) continue;
      var eventName = 'message';
      var dataStr = '';
      for (final line in block.split('\n')) {
        if (line.startsWith('event:')) eventName = line.substring(6).trim();
        else if (line.startsWith('data:')) dataStr += (dataStr.isEmpty ? '' : '\n') + line.substring(5).trim();
      }
      if (eventName != 'sources' || dataStr.isEmpty) continue;
      try {
        final blk = json.decode(dataStr) as Map<String, dynamic>;
        for (final item in (blk['sources'] as List?) ?? []) {
          var u = item?['url']?.toString().trim();
          if (u == null || u.isEmpty) continue;
          if (u.startsWith('/')) u = '$base$u';
          if (!seen.add(u)) continue;
          var quality = item['quality']?.toString() ?? 'Auto';
          if (quality.toLowerCase() == 'original') quality = '1080p';
          out.add(FoundStream(url: u, server: 'ReeFlix - ${item['name'] ?? blk['provider'] ?? 'Direct'}', quality: quality, type: item['type'] == 'hls' || u.contains('.m3u8') ? 'hls' : 'mp4', headers: headers));
        }
      } catch (_) {}
    }
    return out;
  } catch (_) {
    return const [];
  }
}


Uint8List _play4uXorDecode(String sealed, String key) {
  final raw = base64Url.decode(base64Url.normalize(sealed));
  final keyBytes = utf8.encode(key);
  return Uint8List.fromList([for (var i = 0; i < raw.length; i++) raw[i] ^ keyBytes[i % keyBytes.length]]);
}

Future<List<FoundStream>> play4u(FilmQuery q) async {
  const base = 'https://play4u.org';
  const fallbackKey = 'pa4u-stream-seal-v1';
  final imdb = await resolveImdbId(q.id, q.isTv);
  if (imdb.isEmpty) return const [];
  String pad(int n) => '$n'.padLeft(2, '0');
  final pageUrl = q.hasEpisode ? '$base/series/$imdb/s-${pad(q.season!)}/ep-${pad(q.episode!)}' : '$base/watch/$imdb';
  try {
    final html = await fetchText(pageUrl, headers: {'User-Agent': sdkUA, 'Referer': '$base/'}, timeout: const Duration(seconds: 10));
    if (html.isEmpty) return const [];
    final marker = html.indexOf('window.__PA_PLAY__');
    if (marker < 0) return const [];
    final start = html.indexOf('{', marker);
    if (start < 0) return const [];
    Map<String, dynamic>? state;
    for (var end = html.indexOf('}', start); end >= 0; end = html.indexOf('}', end + 1)) {
      try { state = json.decode(html.substring(start, end + 1)) as Map<String, dynamic>; break; } catch (_) {}
    }
    if (state == null || state['ok'] != true || state['streams'] is! List) return const [];
    final keyMatch = RegExp(r'window\.__PA_SEAL_KEY__\s*=\s*"([^"]+)"').firstMatch(html);
    final siteKey = keyMatch?[1];
    const playbackHeaders = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
    final seen = <String>{};
    final candidates = <({String url, int height, List<String> langs})>[];
    for (final item in state['streams'] as List) {
      if (item is! Map || item['m3u8_url'] == null) continue;
      final sealedUrl = item['m3u8_url'] as String;
      String? decoded;
      if (sealedUrl.startsWith('pa!~')) {
        try { decoded = utf8.decode(_play4uXorDecode(sealedUrl.substring(4), siteKey ?? fallbackKey)); } catch (_) {}
        if (decoded == null || !decoded.startsWith('http')) {
          try { decoded = utf8.decode(_play4uXorDecode(sealedUrl.substring(4), fallbackKey)); } catch (_) {}
        }
      } else {
        decoded = sealedUrl;
      }
      if (decoded == null || !decoded.startsWith('http') || !seen.add(decoded)) continue;
      final heights = <int>[for (final qItem in (item['qualities'] as List?) ?? []) int.tryParse('${qItem?['height'] ?? ''}') ?? (int.tryParse(RegExp(r'\d{3,4}').firstMatch('${qItem?['label'] ?? qItem?['slug'] ?? ''}')?.group(0) ?? '') ?? 0)];
      final height = heights.fold<int>(0, (a, b) => b > a ? b : a);
      final langs = <String>[for (final l in (item['languages'] as List?) ?? []) if (l?['name'] is String) l['name'] as String];
      candidates.add((url: decoded, height: height, langs: langs));
    }
    candidates.sort((a, b) => b.height.compareTo(a.height));
    return [for (var i = 0; i < candidates.length; i++)
      FoundStream(
        url: candidates[i].url,
        server: 'Play4u - ${candidates[i].langs.length > 2 ? 'Multi-Dub' : (candidates[i].langs.isNotEmpty ? candidates[i].langs.join(' / ') : 'Server ${i + 1}')}',
        quality: candidates[i].height >= 2160 ? '2160p' : (candidates[i].height > 0 ? '${candidates[i].height}p' : 'Auto'),
        type: 'hls', headers: playbackHeaders)];
  } catch (_) {
    return const [];
  }
}


const _cinemaOSPrimaryKey = 'a7f3b9c2e8d4f1a6b5c9e2d7f4a8b3c6e1d9f7a4b2c8e5d3f9a6b4c1e7d2f8a5';
const _cinemaOSSecondaryKey = 'd3f8a5b2c9e6d1f7a4b8c5e2d9f3a6b1c7e4d8f2a9b5c3e7d4f1a8b6c2e9d5f3';
const _cinemaOSEncryptKey = 'a1b2c3d4e4f6477658455678901477567890abcdef1234567890abcdef123456';

String _cinemaOSHashContent(String dataStr) {
  final step1 = crypto.Hmac(crypto.sha256, utf8.encode(_cinemaOSPrimaryKey)).convert(utf8.encode(dataStr)).toString();
  return crypto.Hmac(crypto.sha256, utf8.encode(_cinemaOSSecondaryKey)).convert(utf8.encode(step1)).toString();
}

Map<String, dynamic>? _cinemaOSDecrypt(String encrypted) {
  try {
    final raw = base64.decode(encrypted);
    if (raw.length < 29) return null;
    final salt = Uint8List.fromList(raw.sublist(1, 17));
    final iv = Uint8List.fromList(raw.sublist(17, 29));
    final ciphertext = Uint8List.fromList(raw.sublist(29));
    final keyDerivator = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))
      ..init(pc.Pbkdf2Parameters(salt, 100000, 32));
    final keyBytes = keyDerivator.process(Uint8List.fromList(utf8.encode(_cinemaOSEncryptKey)));
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(false, pc.AEADParameters(pc.KeyParameter(keyBytes), 128, iv, Uint8List(0)));
    final plaintext = cipher.process(ciphertext);
    return json.decode(utf8.decode(plaintext)) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

Future<List<FoundStream>> cinemaOS(FilmQuery q) async {
  const base = 'https://cinemaos.live';
  const headers = {'User-Agent': sdkUA, 'Referer': '$base/', 'Origin': base};
  final tmdbPath = q.hasEpisode ? 'tv/${q.id}-${q.season}-${q.episode}' : 'movie/${q.id}';
  try {
    final pageHtml = await fetchText('$base/$tmdbPath', headers: headers, timeout: const Duration(seconds: 8));
    final tokenMatch = RegExp(r'"scrapeToken"\s*:\s*"([^"]+)"').firstMatch(pageHtml);
    if (tokenMatch == null) return const [];
    final scrapeToken = tokenMatch[1]!;
    const scraperIds = ['s3', 'mb2', 'z2', 'ntm', 'q4', 'va', 'vn'];
    final contentHashHex = _cinemaOSHashContent(tmdbPath);
    final out = <FoundStream>[];
    final seen = <String>{};
    final results = await Future.wait([
      for (final scraperId in scraperIds)
        (() async {
          try {
            final body = json.encode({'scraper': scraperId, 'token': scrapeToken, 'contentHash': contentHashHex});
            final data = await fetchJson('$base/api/relay/scrape', method: 'POST', headers: {...headers, 'Content-Type': 'application/json'}, body: body, timeout: const Duration(seconds: 10));
            if (data?['encrypted'] is! String) return const <FoundStream>[];
            final decrypted = _cinemaOSDecrypt(data['encrypted'] as String);
            if (decrypted == null) return const <FoundStream>[];
            final list = <FoundStream>[];
            for (final src in (decrypted['sources'] as List?) ?? []) {
              final u = src?['url']?.toString();
              if (u == null || !u.startsWith('http') || !seen.add(u)) continue;
              list.add(FoundStream(url: u, server: 'CinemaOS - $scraperId', quality: src['quality']?.toString() ?? 'Auto', type: u.contains('.m3u8') ? 'hls' : (u.contains('.mpd') ? 'dash' : 'mp4'), headers: headers));
            }
            return list;
          } catch (_) { return const <FoundStream>[]; }
        })(),
    ]);
    for (final list in results) out.addAll(list);
    return out;
  } catch (_) {
    return const [];
  }
}


int _vidyU32(int x) => x & 0xFFFFFFFF;
int _vidyImul(int a, int b) {
  final ah = (a >>> 16) & 0xffff, al = a & 0xffff;
  final bh = (b >>> 16) & 0xffff, bl = b & 0xffff;
  return _vidyU32(((ah * bl + al * bh) << 16) + al * bl);
}
int _vidyPFn(int e) {
  e = _vidyU32(e ^ (e >>> 16));
  e = _vidyImul(e, 2246822507);
  e = _vidyU32(e ^ (e >>> 13));
  e = _vidyImul(e, 3266489909);
  return _vidyU32(e ^ (e >>> 16));
}
int _vidyGFn(int e, int t) {
  e = _vidyU32(e); t = t & 31;
  if (t == 0) return e;
  return _vidyU32((e << t) | ((e & 0xFFFFFFFF) >>> (32 - t)));
}

String _decryptVidy(String ciphertext, String seedStr, int mediaId) {
  var padded = ciphertext.replaceAll('-', '+').replaceAll('_', '/');
  while (padded.length % 4 != 0) padded += '=';
  final raw = base64.decode(padded);
  final length = raw.length;
  var tFnv = 2166136261;
  for (var i = 0; i < seedStr.length; i++) {
    tFnv = _vidyImul(_vidyU32(tFnv ^ seedStr.codeUnitAt(i)), 16777619);
  }
  final fnvRes = _vidyPFn(tFnv);
  final inner = _vidyPFn(_vidyU32(mediaId ^ 2654435769));
  var n = _vidyPFn(_vidyU32(fnvRes ^ inner));
  final sMap = <int, int>{};
  for (var e = 0; e < 8; e++) {
    final t = n % 61;
    n = _vidyGFn(_vidyU32(n + 2654435769), 7 + (7 & e));
    sMap[t] = _vidyU32(n ^ _vidyPFn(n));
    n = _vidyPFn(_vidyU32(n + t));
  }
  var acc = _vidyPFn(_vidyU32(2779096485 ^ n));
  final keystream = Uint8List(length);
  var sCnt = 0, idx = 0;
  while (idx < length) {
    final sVal = acc;
    final o = sVal % 61;
    final hasO = sMap.containsKey(o);
    final iVal = hasO ? -1 : 0;
    final d = hasO ? sMap[o]! : 0;
    final nTerm = _vidyU32(d ^ _vidyImul(2654435769, sCnt + 1));
    sCnt += 1;
    var lVal = _vidyU32((sVal ^ nTerm) | (sVal & nTerm & iVal));
    lVal = _vidyU32(_vidyGFn(_vidyU32(lVal + sVal), 31 & o) ^ _vidyGFn(sVal, _vidyU32(31 & _vidyImul(o, 7))));
    final newS = _vidyPFn(_vidyU32(lVal + 2654435769));
    sMap[o] = newS;
    acc = newS;
    keystream[idx++] = newS & 0xFF;
    if (idx < length) keystream[idx++] = (newS >>> 8) & 0xFF;
    if (idx < length) keystream[idx++] = (newS >>> 16) & 0xFF;
    if (idx < length) keystream[idx++] = (newS >>> 24) & 0xFF;
  }
  for (var i = 0; i < length; i++) raw[i] ^= keystream[i];
  const magic = [109, 118, 109, 49];
  for (var i = 0; i < magic.length; i++) {
    if (raw[i] != magic[i]) throw Exception('Vidy decrypt: magic mismatch');
  }
  return utf8.decode(raw.sublist(magic.length));
}

Future<List<FoundStream>> vidy(FilmQuery q) async {
  const apiUrl = 'https://api.wecollege.net';
  const servers = ['miami', 'atlanta', 'seattle', 'denver', 'dallas', 'tampa'];
  final headers = {'User-Agent': sdkUA, 'Referer': 'https://www.vidy.st/', 'Origin': 'https://www.vidy.st'};
  final mediaId = q.tmdbId;
  try {
    final seedData = await fetchJson('$apiUrl/seed?mediaId=${q.id}', headers: headers, timeout: const Duration(seconds: 6));
    final seed = seedData?['seed'] as String?;
    if (seed == null || seed.isEmpty) return const [];
    for (final server in servers) {
      try {
        final params = {'mediaType': q.isTv ? 'tv' : 'movie', 'tmdbId': q.id, 'enc': '2', 'seed': seed, if (q.hasEpisode) ...{'seasonId': '${q.season}', 'episodeId': '${q.episode}'}};
        final qs = params.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value)}').join('&');
        final text = await fetchText('$apiUrl/$server/sources?$qs', headers: headers, timeout: const Duration(seconds: 6));
        if (text.isEmpty) continue;
        Map<String, dynamic> data;
        try { data = json.decode(_decryptVidy(text, seed, mediaId)) as Map<String, dynamic>; } catch (_) { continue; }
        final sources = data['sources'] as List? ?? [];
        final playlist = data['playlist'] as String? ?? '';
        if (sources.isEmpty && playlist.isEmpty) continue;
        var streamUrl = playlist;
        var quality = '1080p';
        for (final src in sources) {
          if (src is Map && src['quality'] == '1080p' && src['url'] is String) { streamUrl = src['url'] as String; break; }
        }
        if (streamUrl.isEmpty && sources.isNotEmpty) {
          streamUrl = (sources[0] as Map?)?['url']?.toString() ?? '';
          quality = (sources[0] as Map?)?['quality']?.toString() ?? 'Auto';
        }
        if (streamUrl.isEmpty) continue;
        return [FoundStream(url: streamUrl, server: 'Vidy - ${server.toUpperCase()}', quality: quality, type: streamUrl.contains('.m3u8') ? 'hls' : 'mp4', headers: headers)];
      } catch (_) { continue; }
    }
    return const [];
  } catch (_) {
    return const [];
  }
}


const _xpassBuildId = 'spv3-build-1787821613-50e5fc97c9dce367';

Uint8List _xpassDeriveKey(String pathname, String token) {
  final input = 'spv3-data-response|$_xpassBuildId|$pathname|$token';
  return Uint8List.fromList(crypto.sha256.convert(utf8.encode(input)).bytes);
}

dynamic _xpassDecrypt(String dataUrl, String responseText) {
  try {
    final uri = Uri.parse(dataUrl.startsWith('http') ? dataUrl : 'https://data.invalid$dataUrl');
    final token = uri.queryParameters['token'];
    if (token == null || responseText.isEmpty) return null;
    var b64 = responseText.replaceAll('-', '+').replaceAll('_', '/');
    while (b64.length % 4 != 0) b64 += '=';
    final bytes = base64.decode(b64);
    if (bytes.length < 28) return null;
    final keyBytes = _xpassDeriveKey(uri.path, token);
    final iv = Uint8List.fromList(bytes.sublist(0, 12));
    final data = Uint8List.fromList(bytes.sublist(12));
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(false, pc.AEADParameters(pc.KeyParameter(keyBytes), 128, iv, Uint8List(0)));
    final plain = cipher.process(data);
    return json.decode(utf8.decode(plain));
  } catch (_) {
    return null;
  }
}

Future<List<FoundStream>> xpass(FilmQuery q) async {
  const base = 'https://play.xpass.top';
  const cookie = 'auth_token=de21073d24bca9b50f189b402ac870734cf945f2085cb7e1a4fc453fcfe4f57e';
  final refHeaders = {
    'accept': '*/*',
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.7378.102 Safari/537.36',
    'Origin': base, 'Referer': '$base/',
    'Cookie': cookie,
  };
  try {
    final embedUrl = q.hasEpisode
        ? '$base/e/tv/${q.id}/${q.season}/${q.episode}?autostart=true'
        : '$base/e/movie/${q.id}?autostart=true';
    final embedHtml = await fetchText(embedUrl, headers: refHeaders, timeout: const Duration(seconds: 10));
    final dataUrlMatch = RegExp(r'''var\s+dataUrl\s*=\s*["']([^"']+)["']''').firstMatch(embedHtml);
    if (dataUrlMatch == null) return const [];
    final dataUrl = dataUrlMatch[1]!;
    final encryptedText = await fetchText('$base$dataUrl', headers: refHeaders, timeout: const Duration(seconds: 10));
    final decrypted = _xpassDecrypt(dataUrl, encryptedText);
    final sources = decrypted is List ? decrypted : (decrypted is Map ? (decrypted['sources'] as List? ?? [decrypted]) : null);
    if (sources == null || sources.isEmpty) return const [];
    final out = <FoundStream>[];
    final seen = <String>{};
    for (final source in sources) {
      final mdataUrl = source?['url']?.toString();
      if (mdataUrl == null || mdataUrl.isEmpty) continue;
      try {
        final mdataText = await fetchText('$base$mdataUrl', headers: refHeaders, timeout: const Duration(seconds: 10));
        Map<String, dynamic>? mdata;
        try { mdata = json.decode(mdataText) as Map<String, dynamic>; } catch (_) { continue; }
        for (final s in (dig(mdata, ['playlist', 0, 'sources']) as List?) ?? []) {
          final file = s?['file']?.toString();
          if (file == null || file == '/video/error' || !seen.add(file)) continue;
          out.add(FoundStream(url: file, server: 'XPass - ${source['name'] ?? 'Server'}', quality: s['label']?.toString() ?? 'Auto', type: s['type']?.toString() ?? (file.contains('.m3u8') ? 'hls' : 'mp4'), headers: const {'Referer': '$base/', 'Origin': base}));
        }
      } catch (_) {}
    }
    return out;
  } catch (_) {
    return const [];
  }
}


Future<List<FoundStream>> fusionMovies(FilmQuery q) async {
  const base = 'https://www4.fusionmovies.to';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    final titles = meta.title.isNotEmpty ? [meta.title] : <String>[];
    if (titles.isEmpty) return const [];
    final searchQuery = q.hasEpisode && (q.season ?? 1) > 1 ? '${titles[0]} Season ${q.season}' : titles[0];
    final searchUrl = '$base/get_search/${Uri.encodeComponent(searchQuery)}';
    final searchHtml = await fetchText(searchUrl, headers: {'User-Agent': ua, 'Referer': '$base/'}, timeout: const Duration(seconds: 8));
    final cards = <({String href, String name, int? year, bool isSeries})>[];
    for (final m in RegExp(r'<div\b[^>]*\bdata-href\s*=\s*"([^"]*)"[^>]*\bdata-name\s*=\s*"([^"]*)"[^>]*(?:\bdata-year\s*=\s*"([^"]*)")?[^>]*(?:\bclass\s*=\s*"([^"]*)")?[^>]*>', caseSensitive: false).allMatches(searchHtml)) {
      final href = _decodeHtml(m[1] ?? '');
      final cardName = _decodeHtml(m[2] ?? '');
      if (href.isEmpty || cardName.isEmpty) continue;
      final fullHref = href.startsWith('http') ? href : '$base${href.startsWith('/') ? '' : '/'}$href';
      cards.add((href: fullHref, name: cardName, year: int.tryParse(m[3] ?? ''), isSeries: (m[4] ?? '').contains('series') || href.contains('/tv-series/')));
    }
    if (cards.isEmpty) return const [];
    final norm = (String s) => cleanTitle(s.replaceAll(RegExp(r'\(\d{4}\)'), '').replaceAll(RegExp(r'\s*-\s*Season\s*\d+', caseSensitive: false), '').replaceAll(RegExp(r'\[[^\]]*\]'), ''));
    var bestCard = cards[0];
    var bestScore = -1;
    for (final card in cards) {
      if (card.isSeries != q.isTv) continue;
      final cardNorm = norm(card.name);
      var score = 0;
      for (final t in titles) {
        final tn = cleanTitle(t);
        if (cardNorm == tn) score = 100;
        else if (cardNorm.startsWith(tn) || tn.startsWith(cardNorm)) score = score < 60 ? 60 : score;
      }
      if (score <= 0) continue;
      if (!q.isTv && meta.year != null && card.year != null) {
        final diff = (card.year! - meta.year!).abs();
        if (diff == 0) score += 40; else if (diff == 1) score += 15; else score -= 40;
      }
      if (score > bestScore) { bestScore = score; bestCard = card; }
    }
    if (bestScore <= 0) return const [];
    final detailHtml = await fetchText(bestCard.href, headers: {'User-Agent': ua, 'Referer': '$base/'}, timeout: const Duration(seconds: 8));
    var watchUrl = bestCard.href;
    if (!watchUrl.endsWith('-watch.html')) {
      final watchMatch = RegExp(r'''href\s*=\s*["']([^"']*-watch\.html)["']''', caseSensitive: false).firstMatch(detailHtml);
      if (watchMatch != null) watchUrl = watchMatch[1]!.startsWith('http') ? watchMatch[1]! : '$base${watchMatch[1]!}';
    }
    final clean = watchUrl.split('#')[0].split('?')[0];
    final ajaxUrl = clean.endsWith('-watch.html') ? clean : '${clean.replaceAll(RegExp(r'/+$'), '')}-watch.html';
    final serverMatches = RegExp(r'\bserver_\d+\b', caseSensitive: false).allMatches(detailHtml).map((m) => m[0]!.toLowerCase()).toSet();
    final servers = serverMatches.isNotEmpty ? serverMatches.toList() : ['server_2', 'server_1', 'server_3'];
    final out = <FoundStream>[];
    final seenUrls = <String>{};
    final serverResults = await Future.wait([
      for (final serverName in servers)
        (() async {
          try {
            final data = await fetchJson('$ajaxUrl?server=${Uri.encodeComponent(serverName)}&_=${DateTime.now().millisecondsSinceEpoch}',
                headers: {'User-Agent': ua, 'Accept': 'application/json', 'Referer': ajaxUrl, 'X-Requested-With': 'XMLHttpRequest'}, timeout: const Duration(seconds: 8));
            if (data is! List) return const <FoundStream>[];
            final list = <FoundStream>[];
            for (final item in data) {
              final u = (item?['src'] ?? item?['file'])?.toString();
              if (u == null || !u.startsWith('http') || !seenUrls.add(u)) continue;
              final qNum = int.tryParse('${item['label'] ?? ''}');
              final quality = qNum != null && qNum > 0 ? '${qNum}p' : (item['label']?.toString() ?? 'Auto');
              list.add(FoundStream(url: u, server: 'FusionMovies - ${serverName.replaceAll('_', ' ').toUpperCase()}', quality: quality, type: item['type']?.toString() ?? (u.contains('.m3u8') ? 'hls' : 'mp4'), headers: {'User-Agent': ua, 'Referer': '$base/', 'Origin': base}));
            }
            return list;
          } catch (_) { return const <FoundStream>[]; }
        })(),
    ]);
    for (final list in serverResults) out.addAll(list);
    return out;
  } catch (_) {
    return const [];
  }
}


const _hicineApi = 'https://api.hicine.sbs';
const _hicineFallbackWorker = 'https://quiet-lab-41f9.yolku.workers.dev';

Future<List<FoundStream>> hicine(FilmQuery q) async {
  const playbackHeaders = {'User-Agent': sdkUA};
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    final searchTitle = meta.title;
    if (searchTitle.isEmpty) return const [];
    List<dynamic> items = [];
    for (final query in [searchTitle, cleanTitle(searchTitle)]) {
      try {
        final data = await fetchJson('$_hicineApi/api/search/${Uri.encodeComponent(query)}', headers: {'User-Agent': sdkUA, 'Accept': 'application/json'}, timeout: const Duration(seconds: 4));
        final arr = data is Map && data['data'] is List ? data['data'] as List : (data is List ? data : []);
        items.addAll(arr);
      } catch (_) {}
      if (items.length >= 3) break;
    }
    final seen = <String>{};
    items = items.where((it) => it is Map && it['record_id'] != null && seen.add('${it['record_id']}')).toList();
    if (items.isEmpty) return const [];
    final normTarget = cleanTitle(searchTitle);
    final ranked = <Map<String, dynamic>>[];
    for (final rec in items) {
      if (rec is! Map<String, dynamic>) continue;
      final recType = '${rec['contentType'] ?? ''}'.toLowerCase();
      final recCats = '${rec['categories'] ?? ''}'.toLowerCase();
      final recIsTv = recType == 'series' || recCats.contains('series');
      if (q.isTv != recIsTv) continue;
      final rawTitle = '${rec['title'] ?? rec['name'] ?? ''}';
      final cleanRec = cleanTitle(rawTitle.replaceAll(RegExp(r'\((19|20)\d{2}\).*'), ''));
      var score = 0;
      if (cleanRec == normTarget) score = 100;
      else if (cleanRec.startsWith(normTarget) || normTarget.startsWith(cleanRec)) score = 65;
      else if (cleanRec.contains(normTarget) || normTarget.contains(cleanRec)) score = 45;
      else continue;
      final titleYear = RegExp(r'\b(19\d{2}|20\d{2})\b').firstMatch(rawTitle);
      if (titleYear != null && meta.year != null) {
        final y = int.parse(titleYear[1]!);
        if ((y - meta.year!).abs() <= 1) score += 50; else score -= 100;
      }
      if (score > 0) ranked.add({'score': score, 'rec': rec});
    }
    ranked.sort((a, b) => (b['score'] as int).compareTo(a['score'] as int));
    final seasonNum = q.season ?? 1;
    final epNum = q.episode ?? 1;
    List<Map<String, dynamic>> targets = [];
    for (final entry in ranked) {
      var record = entry['rec'] as Map<String, dynamic>;
      final needFetch = q.isTv ? record['season_$seasonNum'] == null : record['links'] == null;
      if (needFetch) {
        final cats = '${record['categories'] ?? ''}'.toLowerCase();
        final collection = cats.contains('bollywood') ? (q.isTv ? 'bollywood_series' : 'bollywood_movies') : (q.isTv ? 'hollywood_series' : 'hollywood_movies');
        try {
          final detail = await fetchJson('$_hicineApi/api/$collection/${record['record_id']}', headers: {'User-Agent': sdkUA, 'Accept': 'application/json'}, timeout: const Duration(seconds: 4));
          if (detail is Map<String, dynamic> && detail['error'] == null) record = {...record, ...detail};
        } catch (_) {}
      }
      if (q.isTv) {
        final seasonText = record['season_$seasonNum']?.toString();
        if (seasonText == null) continue;
        for (final line in seasonText.split('\n')) {
          final epMatch = RegExp(r'episode\s*(\d+)\s*[:.\-]?\s*(.*)', caseSensitive: false).firstMatch(line);
          if (epMatch == null || int.parse(epMatch[1]!) != epNum) continue;
          for (final m in RegExp(r'https?://[^\s,]+').allMatches(epMatch[2]!)) {
            targets.add({'workerUrl': m[0]!, 'quality': RegExp(r'\b(2160p|1080p|720p|480p)\b', caseSensitive: false).firstMatch(line)?[1] ?? '1080p'});
          }
        }
      } else {
        for (final line in (record['links']?.toString() ?? '').split('\n')) {
          final urlMatch = RegExp(r'https?://[^\s,]+').firstMatch(line);
          if (urlMatch == null) continue;
          targets.add({'workerUrl': urlMatch[0]!, 'quality': RegExp(r'\b(2160p|1080p|720p|480p)\b', caseSensitive: false).firstMatch(line)?[1] ?? '1080p'});
        }
      }
      if (targets.isNotEmpty) break;
    }
    if (targets.isEmpty) return const [];
    final qRank = {'2160p': 4, '1440p': 3, '1080p': 2, '720p': 1, '480p': 0};
    targets.sort((a, b) => (qRank[b['quality']] ?? 0).compareTo(qRank[a['quality']] ?? 0));
    final topTargets = targets.take(3).toList();
    final out = <FoundStream>[];
    final seenUrls = <String>{};
    for (final target in topTargets) {
      final workerUrl = target['workerUrl'] as String;
      final quality = target['quality'] as String;
      final qi = workerUrl.indexOf('?');
      if (qi < 0) continue;
      var workerBase = workerUrl.substring(0, qi).replaceAll(RegExp(r'/+$'), '');
      final vcloud = Uri.parse(workerUrl).queryParameters['vcloud'];
      if (vcloud == null) continue;
      try {
        final hostname = Uri.parse(workerBase).host.toLowerCase();
        if (hostname.endsWith('.rukoy.workers.dev')) workerBase = _hicineFallbackWorker;
      } catch (_) {}
      Map<String, dynamic>? data;
      try {
        data = await fetchJson('$workerBase/api/links?vcloud=${Uri.encodeComponent(vcloud)}', headers: {'User-Agent': sdkUA, 'Accept': 'application/json'}, timeout: const Duration(seconds: 15));
      } catch (_) {}
      if (data?['tokens'] == null && workerBase != _hicineFallbackWorker) {
        try { data = await fetchJson('$_hicineFallbackWorker/api/links?vcloud=${Uri.encodeComponent(vcloud)}', headers: {'User-Agent': sdkUA}, timeout: const Duration(seconds: 15)); } catch (_) {}
      }
      final tokens = data?['tokens'] as Map?;
      if (tokens == null || tokens.isEmpty) {
        if (seenUrls.add(workerUrl)) out.add(FoundStream(url: workerUrl, server: 'Hicine - Worker', quality: quality, type: 'mp4', headers: playbackHeaders));
        continue;
      }
      for (final k in ['fsl2', 'fsl', 'server1']) {
        final tk = tokens[k];
        if (tk is! Map || tk['ts'] == null || tk['sig'] == null) continue;
        final goUrl = '$workerBase/go?type=${Uri.encodeComponent(k)}&vcloud=${Uri.encodeComponent(vcloud)}&ts=${Uri.encodeComponent('${tk['ts']}')}&sig=${Uri.encodeComponent('${tk['sig']}')}';
        if (seenUrls.add(goUrl)) out.add(FoundStream(url: goUrl, server: 'Hicine - vCloud', quality: quality, type: 'mp4', headers: playbackHeaders));
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}


String _rot13(String str) => str.replaceAllMapped(RegExp(r'[a-zA-Z]'), (m) {
  final c = m[0]!.codeUnitAt(0);
  return String.fromCharCode((c <= 90 ? 90 : 122) >= (c + 13) ? c + 13 : c + 13 - 26);
});

List<String> _extractByClass(String html, String className) {
  final results = <String>[];
  final openRe = RegExp('<([a-zA-Z0-9]+)\\b[^>]*\\bclass\\s*=\\s*(?:"[^"]*\\b$className\\b[^"]*"|\'[^\']*\\b$className\\b[^\']*\')[^>]*>', caseSensitive: false);
  for (final m in openRe.allMatches(html)) {
    final tag = m[1]!;
    final tagRe = RegExp('<(/?)(${RegExp.escape(tag)})\\b[^>]*>', caseSensitive: false);
    var depth = 0, endIdx = -1;
    for (final tm in tagRe.allMatches(html, m.start)) {
      if (tm[1] == '/') { depth--; if (depth == 0) { endIdx = tm.start + tm[0]!.length; break; } } else { depth++; }
    }
    if (endIdx != -1) results.add(html.substring(m.start, endIdx));
  }
  return results;
}

Future<List<FoundStream>> fourKHDHub(FilmQuery q) async {
  const baseUrl = 'https://4khdhub.one';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36';
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    if (meta.title.isEmpty) return const [];
    final searchHtml = await fetchText('$baseUrl/?s=${Uri.encodeComponent('${meta.title} ${meta.year ?? ''}'.trim())}', headers: {'User-Agent': ua}, timeout: const Duration(seconds: 10));
    String? pageUrl;
    final targetType = q.isTv ? 'Series' : 'Movies';
    for (final cardHtml in _extractByClass(searchHtml, 'movie-card')) {
      if (!_extractByClass(cardHtml, 'movie-card-format').any((f) => _stripTags(f).contains(targetType))) continue;
      final metaText = _extractByClass(cardHtml, 'movie-card-meta').map(_stripTags).join(' ');
      final cardYear = int.tryParse(metaText);
      if (meta.year != null && (cardYear == null || (cardYear - meta.year!).abs() > 1)) continue;
      final titleText = _stripTags(_extractByClass(cardHtml, 'movie-card-title').firstOrNull ?? '').replaceAll(RegExp(r'\[.*?\]'), '').trim();
      if (titleText.toLowerCase() != meta.title.toLowerCase() && !titleText.toLowerCase().contains(meta.title.toLowerCase())) continue;
      final hrefM = RegExp(r'''\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false).firstMatch(cardHtml);
      var href = hrefM?[1] ?? hrefM?[2] ?? '';
      if (href.isEmpty) continue;
      if (!href.startsWith('http')) href = '$baseUrl${href.startsWith('/') ? '' : '/'}$href';
      pageUrl = href;
      break;
    }
    if (pageUrl == null) return const [];
    final html = await fetchText(pageUrl, headers: {'User-Agent': ua}, timeout: const Duration(seconds: 10));
    final itemsToProcess = <String>[];
    if (q.hasEpisode) {
      final seasonStr = 'S${q.season.toString().padLeft(2, '0')}';
      final episodeStr = 'Episode-${q.episode.toString().padLeft(2, '0')}';
      for (final epItem in _extractByClass(html, 'episode-item')) {
        if (!_extractByClass(epItem, 'episode-title').any((t) => _stripTags(t).contains(seasonStr))) continue;
        for (final dlItem in _extractByClass(epItem, 'episode-download-item')) {
          if (_stripTags(dlItem).contains(episodeStr)) itemsToProcess.add(dlItem);
        }
      }
    } else {
      itemsToProcess.addAll(_extractByClass(html, 'download-item'));
    }
    if (itemsToProcess.isEmpty) return const [];
    final out = <FoundStream>[];
    final seenF = <String>{};
    for (final itemHtml in itemsToProcess) {
      final anchors = _extractAnchors(itemHtml);
      final hubLink = anchors.where((a) => a.text.contains('HubCloud') || a.href.contains('hubcloud')).firstOrNull;
      var hubUrl = hubLink?.href;
      if (hubUrl == null) continue;
      try {
        final redirectHtml = await fetchText(hubUrl, headers: {'User-Agent': ua}, timeout: const Duration(seconds: 8));
        final dataMatch = RegExp(r"'o','(.*?)'").firstMatch(redirectHtml);
        if (dataMatch != null) {
          try {
            final step1 = utf8.decode(base64.decode(dataMatch[1]!));
            final step2 = utf8.decode(base64.decode(step1));
            final step3 = _rot13(step2);
            final step4 = utf8.decode(base64.decode(step3));
            final redirectData = json.decode(step4);
            if (redirectData is Map && redirectData['o'] is String) {
              hubUrl = utf8.decode(base64.decode(redirectData['o'] as String));
            }
          } catch (_) {}
        }
      } catch (_) {}
      if (hubUrl == null) continue;
      try {
        final hcHtml = await fetchText(hubUrl, headers: {'User-Agent': ua, 'Referer': hubUrl}, timeout: const Duration(seconds: 8));
        final urlMatch = RegExp(r"var url ?= ?'(.*?)'").firstMatch(hcHtml);
        if (urlMatch == null) continue;
        final linksHtml = await fetchText(urlMatch[1]!, headers: {'User-Agent': ua, 'Referer': hubUrl}, timeout: const Duration(seconds: 8));
        final heightMatch = RegExp(r'\d{3,}p').firstMatch(itemHtml);
        final height = heightMatch != null ? int.tryParse(heightMatch[0]!.replaceAll('p', '')) ?? 0 : 0;
        for (final a in _extractAnchors(linksHtml)) {
          if (!a.href.startsWith('http')) continue;
          if (a.text.contains('10Gbps') || a.text.contains('Download File') || a.href.contains('r2.dev') || a.text.contains('ZipDisk') || a.href.contains('workers.dev')) {
            if (seenF.add(a.href)) {
              out.add(FoundStream(url: a.href, server: '4KHDHub${height > 0 ? ' ${height}p' : ''}', quality: height > 0 ? '${height}p' : 'Auto', type: 'mp4', headers: {'User-Agent': ua}));
            }
          }
        }
      } catch (_) {}
    }
    return out;
  } catch (_) {
    return const [];
  }
}


Future<List<FoundStream>> vegamovies(FilmQuery q) async {
  const seeds = ['https://vegamovies.latino', 'https://new1.vegamovies.lease', 'https://new2.vegamovies.futbol', 'https://vegamovies.im'];
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36';
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    if (meta.title.isEmpty) return const [];
    var siteBase = seeds[0];
    for (final seed in seeds) {
      try {
        final data = await fetchJson('$seed/ts-search.php?q=avengers&page=1', headers: {'User-Agent': ua, 'Referer': '$seed/', 'Accept': 'application/json'}, timeout: const Duration(seconds: 4));
        if (data?['hits'] != null || data?['found'] != null) { siteBase = seed; break; }
      } catch (_) {}
    }
    final searchData = await fetchJson('$siteBase/ts-search.php?q=${Uri.encodeComponent(meta.title)}&page=1', headers: {'User-Agent': ua, 'Referer': '$siteBase/', 'Accept': 'application/json'}, timeout: const Duration(seconds: 5));
    final hits = searchData?['hits'] as List?;
    if (hits == null || hits.isEmpty) return const [];
    String? postUrl;
    for (final h in hits) {
      final doc = h?['document'] as Map?;
      if (doc == null) continue;
      final postTitle = '${doc['post_title'] ?? ''}'.trim();
      final permalink = '${doc['permalink'] ?? ''}'.trim();
      if (postTitle.isEmpty || permalink.isEmpty) continue;
      final tokens = meta.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
      final target = postTitle.toLowerCase();
      final ratio = tokens.where((t) => target.contains(t)).length / (tokens.length.clamp(1, 999));
      if (ratio < 0.5) continue;
      postUrl = permalink.startsWith('http') ? permalink : '$siteBase/${permalink.replaceAll(RegExp(r'^/+'), '')}';
      break;
    }
    if (postUrl == null) return const [];
    final postHtml = await fetchText(postUrl, headers: {'User-Agent': ua, 'Referer': '$siteBase/'}, timeout: const Duration(seconds: 5));
    final fastdlRe = RegExp(r'https?://fastdl\.[a-z]{2,10}/embed(?:\.php)?\?download=[A-Za-z0-9_\-]+', caseSensitive: false);
    final r2Re = RegExp(r'https?://[^"' r"'" r'\s<>]*r2\.cloudflarestorage\.com/[^"' r"'" r'\s<>]+', caseSensitive: false);
    final gdRe = RegExp(r'https?://video-downloads\.googleusercontent\.com/[^"' r"'" r'\s<>]+', caseSensitive: false);
    final out = <FoundStream>[];
    final seenV = <String>{};
    for (final target in fastdlRe.allMatches(postHtml).map((m) => m[0]!).take(4)) {
      try {
        final fHtml = await fetchText(target, headers: {'User-Agent': ua, 'Referer': postUrl}, timeout: const Duration(seconds: 5));
        for (final m in gdRe.allMatches(fHtml)) {
          final u = m[0]!;
          if (seenV.add(u)) out.add(FoundStream(url: u, server: 'Vegamovies - Google Drive', quality: '1080p', type: 'mp4', headers: {'User-Agent': ua}));
        }
      } catch (_) {}
    }
    for (final m in r2Re.allMatches(postHtml)) {
      final u = m[0]!;
      if (seenV.add(u)) out.add(FoundStream(url: u, server: 'Vegamovies - Cloudflare R2', quality: '1080p', type: 'mp4', headers: {'User-Agent': ua}));
    }
    return out;
  } catch (_) {
    return const [];
  }
}


String? _subSLApiBase;

Future<List<FoundStream>> subSL(FilmQuery q) async {
  const site = 'https://subsl.top';
  try {
    if (_subSLApiBase == null) {
      final siteHtml = await fetchText(site, timeout: const Duration(seconds: 8));
      final chunks = RegExp(r'/_next/static/chunks/[^"' r"'" r']+\.js').allMatches(siteHtml).map((m) => m[0]!).toSet();
      for (final ch in chunks) {
        try {
          final js = await fetchText('$site$ch', timeout: const Duration(seconds: 5));
          final m1 = RegExp(r'let r="(https://[^"]+)",a=\{getTrendingMovies').firstMatch(js);
          if (m1 != null) { _subSLApiBase = m1[1]!.replaceAll(RegExp(r'/$'), ''); break; }
          final m2 = RegExp(r'https://[a-z0-9-]+\.trycloudflare\.com').firstMatch(js);
          if (m2 != null) { _subSLApiBase = m2[0]!.replaceAll(RegExp(r'/$'), ''); break; }
        } catch (_) {}
      }
    }
    final api = _subSLApiBase;
    if (api == null) return const [];
    final meta = await getTmdbMetadata(q.id, q.isTv);
    final imdb = await resolveImdbId(q.id, q.isTv);
    final wt = cleanTitle(meta.title);
    if (!q.isTv) {
      final data = await fetchJson('$api/movies/search/?title=${Uri.encodeComponent(meta.title)}', timeout: const Duration(seconds: 8));
      final movies = (data?['movies'] as List?) ?? [];
      Map<String, dynamic>? movie;
      for (final m in movies) {
        if (imdb.isNotEmpty && '${m['imdb_code'] ?? ''}'.toLowerCase() == imdb.toLowerCase()) { movie = m as Map<String, dynamic>; break; }
        if (cleanTitle('${m['title'] ?? ''}') == wt && (meta.year == null || '${m['year']}' == '${meta.year}')) { movie = m as Map<String, dynamic>; break; }
      }
      if (movie == null) return const [];
      final out = <FoundStream>[];
      for (final link in (movie['movie_links'] as List?) ?? []) {
        final u = link?['url']?.toString();
        if (u == null || u.isEmpty) continue;
        out.add(FoundStream(url: u, server: 'SubSL - ${link['quality'] ?? 'Direct'}', quality: '${link['quality'] ?? 'Auto'}', type: u.contains('.m3u8') ? 'hls' : 'mp4', headers: const {}));
      }
      return out;
    }
    final data = await fetchJson('$api/tvshows/search/?title=${Uri.encodeComponent(meta.title)}', timeout: const Duration(seconds: 8));
    final shows = (data?['tv_shows'] as List?) ?? [];
    Map<String, dynamic>? show;
    for (final sh in shows) {
      final code = '${sh['imdb_code'] ?? ''}'.toLowerCase();
      if (imdb.isNotEmpty && code == imdb.toLowerCase()) { show = sh as Map<String, dynamic>; break; }
      if (cleanTitle('${sh['title'] ?? ''}') == wt) { show = sh as Map<String, dynamic>; break; }
    }
    if (show == null) return const [];
    var seasons = show['seasons'] as List? ?? [];
    if (seasons.isEmpty && show['id'] != null) {
      try {
        final d2 = await fetchJson('$api/tvshows/${show['id']}', timeout: const Duration(seconds: 8));
        seasons = d2?['seasons'] as List? ?? [];
      } catch (_) {}
    }
    for (final sea in seasons) {
      if ((sea['season_number'] as num?)?.toInt() != q.season) continue;
      for (final ep in (sea['episodes'] as List?) ?? []) {
        if ((ep['episode_number'] as num?)?.toInt() != q.episode) continue;
        final u = ep['video_link']?.toString();
        if (u == null || u.isEmpty) continue;
        return [FoundStream(url: u, server: 'SubSL', quality: 'Auto', type: u.contains('.m3u8') ? 'hls' : 'mp4', headers: const {})];
      }
    }
    return const [];
  } catch (_) {
    return const [];
  }
}


Future<List<FoundStream>> tattooin(FilmQuery q) async {
  const base = 'https://tattooin.ru';
  const root = '$base/ftp/upload/';
  final videoExtRe = RegExp(r'\.(mkv|mp4|avi|m4v|ts|iso|m2ts)$', caseSensitive: false);
  final sampleRe = RegExp(r'(^|[._-])sample([._-]|$)', caseSensitive: false);
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    final title = meta.title;
    if (title.isEmpty) return const [];
    List<String> tok(String s) => Uri.decodeComponent(s).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final titleTokens = tok(title);
    final rootHtml = await fetchText(root, timeout: const Duration(seconds: 8));
    final rootEntries = _extractAnchors(rootHtml, root).where((a) => a.text != '..' && a.text != 'Parent Directory' && !a.href.contains('?') && a.href.length > root.length).toList();
    bool titleHit(String name) {
      final have = tok(name);
      if (have.length < titleTokens.length) return false;
      for (var i = 0; i <= have.length - titleTokens.length; i++) {
        if (titleTokens.indexed.every((e) => have[i + e.$1] == e.$2)) return true;
      }
      return false;
    }
    final hits = rootEntries.where((it) {
      if (!titleHit(it.text)) return false;
      final isDir = it.href.endsWith('/');
      if (!q.isTv) return true;
      return isDir || RegExp('s0*${q.season}', caseSensitive: false).hasMatch(it.text);
    }).toList();
    final out = <FoundStream>[];
    for (final h in hits) {
      List<({String url, String name})> files;
      if (h.href.endsWith('/')) {
        final dirHtml = await fetchText(h.href, timeout: const Duration(seconds: 8));
        files = _extractAnchors(dirHtml, h.href).where((a) => !a.href.endsWith('/') && videoExtRe.hasMatch(a.text) && !sampleRe.hasMatch(a.text)).map((a) => (url: a.href, name: a.text)).toList();
      } else {
        files = videoExtRe.hasMatch(h.text) && !sampleRe.hasMatch(h.text) ? [(url: h.href, name: h.text)] : [];
      }
      for (final f in files) {
        if (q.hasEpisode && !RegExp('(?:s0*${q.season}[\\s._-]*e0*${q.episode}|0*${q.season}x0*${q.episode})', caseSensitive: false).hasMatch(f.name)) continue;
        final qm = RegExp(r'\b(\d{3,4})p\b', caseSensitive: false).firstMatch(f.name);
        out.add(FoundStream(url: f.url, server: 'Tattooin', quality: qm != null ? '${qm[1]}p' : 'Auto', type: 'mp4', headers: const {}));
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}


const _movieBlogUa = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

int _movieBlogTitleScore(String have, String want, int? year, String context) {
  final wantTokens = want.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim().split(' ').where((t) => t.length > 1).toSet();
  if (wantTokens.isEmpty) return 0;
  final haveTokens = have.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim().split(' ').where((t) => t.isNotEmpty).toSet();
  final overlap = wantTokens.where(haveTokens.contains).length;
  if (overlap == 0) return 0;
  var score = (overlap * 100) ~/ wantTokens.length;
  if (overlap < wantTokens.length) score -= 25;
  if (year != null && context.contains('$year')) score += 30;
  return score;
}

String _movieBlogEpisodeWindow(String html, FilmQuery q) {
  if (!q.hasEpisode) return html;
  final season = q.season!, episode = q.episode!;
  final seasonRe = RegExp('season[^0-9]{0,4}0*$season\\b', caseSensitive: false);
  final seasonMatches = seasonRe.allMatches(html).toList();
  var window = html;
  if (seasonMatches.isNotEmpty) {
    final start = seasonMatches.first.start;
    final nextSeasonRe = RegExp(r'season[^0-9]{0,4}\d+', caseSensitive: false);
    final after = nextSeasonRe.allMatches(html, start + 10).where((m) => !seasonRe.hasMatch(html.substring(m.start, m.end))).toList();
    final end = after.isEmpty ? html.length : after.first.start;
    if (end > start) window = html.substring(start, end);
  }
  final episodeRe = RegExp('episode[^0-9]{0,4}0*$episode\\b', caseSensitive: false);
  final episodeMatches = episodeRe.allMatches(window).toList();
  if (episodeMatches.isEmpty) return window;
  final start = episodeMatches.first.start;
  final nextEpisodeRe = RegExp(r'episode[^0-9]{0,4}\d+', caseSensitive: false);
  final after = nextEpisodeRe.allMatches(window, start + 10).where((m) => !episodeRe.hasMatch(window.substring(m.start, m.end))).toList();
  final end = after.isEmpty ? window.length : after.first.start;
  return end > start ? window.substring(start, end) : window;
}

bool _looksLikeCloudButton(({String href, String text}) a) {
  final host = Uri.tryParse(a.href)?.host.toLowerCase() ?? '';
  if (host.contains('hubcloud') || host.contains('vcloud') || host.contains('gdflix')) return true;
  final t = a.text.toLowerCase();
  return t.contains('hubcloud') || t.contains('v-cloud') || t.contains('vcloud') || t.contains('gdflix');
}

bool _looksLikeDirectFile(String url) {
  final u = url.toLowerCase();
  return u.contains('r2.dev') || u.contains('r2.cloudflarestorage.com') || u.contains('workers.dev') || u.contains('pixeldra') || RegExp(r'\.(mkv|mp4)(\?|$)').hasMatch(u);
}

Future<List<FoundStream>> _scrapeMovieBlog(FilmQuery q, {required String baseUrl, required String label}) async {
  final headers = {'User-Agent': _movieBlogUa, 'Referer': '$baseUrl/'};
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    if (meta.title.isEmpty) return const [];
    final searchHtml = await fetchText('$baseUrl/?s=${Uri.encodeComponent(meta.title)}', headers: headers, timeout: const Duration(seconds: 12));
    final siteHost = Uri.parse(baseUrl).host;
    String? postUrl;
    var bestScore = 0;
    for (final a in _extractAnchors(searchHtml, baseUrl)) {
      final text = a.text.trim();
      if (text.length < 3 || text.length > 160) continue;
      final host = Uri.tryParse(a.href)?.host ?? '';
      if (host != siteHost) continue;
      final score = _movieBlogTitleScore(text, meta.title, meta.year, text);
      if (score > bestScore) {
        bestScore = score;
        postUrl = a.href;
      }
    }
    if (postUrl == null || bestScore < 50) return const [];
    final postHtml = await fetchText(postUrl, headers: headers, timeout: const Duration(seconds: 12));
    final window = _movieBlogEpisodeWindow(postHtml, q);
    final candidates = _extractAnchors(window, postUrl).where((a) => a.href.startsWith('http') && (_looksLikeCloudButton(a) || _looksLikeDirectFile(a.href))).toList();
    if (candidates.isEmpty) return const [];
    final out = <FoundStream>[];
    final seen = <String>{};
    var tried = 0;
    for (final a in candidates) {
      if (tried >= 8) break;
      final qm = RegExp(r'\b(2160p|4k|1080p|720p|480p|360p)\b', caseSensitive: false).firstMatch(a.text) ?? RegExp(r'\b(2160p|4k|1080p|720p|480p|360p)\b', caseSensitive: false).firstMatch(window.substring((window.indexOf(a.href) - 200).clamp(0, window.length), (window.indexOf(a.href) + 1).clamp(0, window.length).clamp(0, window.length)));
      final quality = qm == null ? 'Auto' : (qm[1]!.toLowerCase() == '4k' ? '4K' : '${qm[1]}'.toLowerCase());
      tried++;
      String? finalUrl;
      try {
        finalUrl = _looksLikeCloudButton(a) ? await resolveCloudLink(a.href, ua: _movieBlogUa) : a.href;
      } catch (_) {
        finalUrl = null;
      }
      if (finalUrl == null || !finalUrl.startsWith('http') || !seen.add(finalUrl)) continue;
      out.add(FoundStream(
        url: finalUrl,
        server: '$label${quality == 'Auto' ? '' : ' - $quality'}',
        quality: quality,
        type: RegExp(r'\.mkv($|\?)', caseSensitive: false).hasMatch(finalUrl) ? 'mp4' : (finalUrl.contains('.m3u8') ? 'hls' : 'mp4'),
        headers: {'User-Agent': _movieBlogUa},
      ));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<List<FoundStream>> hdhub4u(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://new17.hdhub4u.cl', label: 'HDHub4u');
Future<List<FoundStream>> rogmovies(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://rogmovies.beauty', label: 'RogMovies');
Future<List<FoundStream>> moviesdrive(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://new4.moviesdrive.christmas', label: 'MoviesDrive');
Future<List<FoundStream>> bollyflix(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://bollyflix.af', label: 'BollyFlix');
Future<List<FoundStream>> movies4u(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://new6.movies4u.clinic', label: 'Movies4u');
Future<List<FoundStream>> hdmovie2(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://hdmovie2a.live', label: 'HDMovie2');
Future<List<FoundStream>> skymovies(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://skymovieshd.tube', label: 'SkyMovies');
Future<List<FoundStream>> filmycab(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://filmycab.us', label: 'FilmyCab');
Future<List<FoundStream>> uhdmovies(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://uhdmovies.my', label: 'UHDMovies');
Future<List<FoundStream>> topmovies(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://moviesleech.help', label: 'TopMovies');
Future<List<FoundStream>> moviesmod(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://moviesmod.free', label: 'MoviesMod');
Future<List<FoundStream>> downloadhub(FilmQuery q) => _scrapeMovieBlog(q, baseUrl: 'https://d6.downloadhub.tw', label: 'DownloadHub');

Future<List<FoundStream>> streamingcommunity(FilmQuery q) async {
  const base = 'https://streamingunity.day';
  final headers = {'User-Agent': _movieBlogUa, 'Accept': 'text/html, application/xhtml+xml', 'X-Inertia': 'true', 'X-Inertia-Version': '1', 'Referer': '$base/'};
  try {
    final meta = await getTmdbMetadata(q.id, q.isTv);
    if (meta.title.isEmpty) return const [];
    final data = await fetchJson('$base/search?q=${Uri.encodeComponent(meta.title)}', headers: headers, timeout: const Duration(seconds: 10));
    final titles = (dig(data, ['props', 'titles', 'data']) ?? dig(data, ['props', 'titles']) ?? dig(data, ['props', 'records'])) as List?;
    if (titles == null || titles.isEmpty) return const [];
    final found = titles.any((t) {
      final name = '${dig(t, ['name']) ?? dig(t, ['title']) ?? ''}';
      return name.isNotEmpty && _movieBlogTitleScore(name, meta.title, meta.year, name) >= 50;
    });
    if (!found) return const [];
  } catch (_) {
  }
  return vixsrc(q).then((list) => [for (final s in list) FoundStream(url: s.url, server: 'StreamingCommunity', quality: s.quality, type: s.type, headers: s.headers, audio: s.audio)]);
}
