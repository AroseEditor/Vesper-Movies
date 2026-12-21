import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/radio/radio_station.dart';

enum RadioCategory {
  featured('Featured'),
  somafm('SomaFM'),
  anime('Anime & J-Pop'),
  lofi('Lo-Fi & Chill'),
  synthwave('Synthwave'),
  jazz('Jazz'),
  electronic('Electronic'),
  rock('Rock & Metal'),
  classical('Classical'),
  news('News & Talk'),
  top('World Top'),
  favorites('Favorites'),
  recents('Recent'),
  custom('My Streams');

  const RadioCategory(this.label);
  final String label;
}

class RadioService {
  RadioService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _userAgent = 'Vesper Movies/1.0 (https://vysetv.cc)';
  static const _rbHosts = [
    'de1.api.radio-browser.info',
    'fr1.api.radio-browser.info',
    'at1.api.radio-browser.info',
    'all.api.radio-browser.info',
  ];

  static const _cacheTtl = Duration(minutes: 10);
  final Map<String, ({DateTime at, List<RadioStation> items})> _cache = {};
  final Map<String, String> _resolvedCache = {};

  static final instance = RadioService();

  Map<String, String> get _headers => const {'User-Agent': _userAgent, 'Accept': 'application/json'};

  Future<List<RadioStation>> browse(RadioCategory category, {bool forceRefresh = false}) async {
    switch (category) {
      case RadioCategory.featured:
        return _cached('featured', forceRefresh, () async {
          final results = await Future.wait([
            fetchSomafmChannels().catchError((_) => const <RadioStation>[]),
            _fetchRbPath('/json/stations/topvote?limit=45&hidebroken=true').catchError((_) => const <RadioStation>[]),
          ]);
          final soma = results[0];
          final rb = results[1];
          final out = <RadioStation>[];
          final somaHead = soma.take(12).toList();
          final rbHead = rb.take(36).toList();
          out.addAll(somaHead);
          out.addAll(rbHead);
          if (soma.length > 12) out.addAll(soma.skip(12));
          return dedupeStations(out);
        });
      case RadioCategory.somafm:
        return fetchSomafmChannels(forceRefresh: forceRefresh);
      case RadioCategory.anime:
        return _cached('anime', forceRefresh, () async {
          final results = await Future.wait([
            _fetchRbPath('/json/stations/bytagexact/anime?order=votes&reverse=true&hidebroken=true&limit=45')
                .catchError((_) => const <RadioStation>[]),
            _fetchRbPath('/json/stations/bytagexact/jpop?order=votes&reverse=true&hidebroken=true&limit=25')
                .catchError((_) => const <RadioStation>[]),
          ]);
          return dedupeStations([...results[0], ...results[1]]);
        });
      case RadioCategory.lofi:
        return _cached('lofi', forceRefresh, () async {
          final results = await Future.wait([
            _fetchRbPath('/json/stations/bytag/lofi?order=votes&reverse=true&hidebroken=true&limit=40')
                .catchError((_) => const <RadioStation>[]),
            _fetchRbPath('/json/stations/bytagexact/chillout?order=votes&reverse=true&hidebroken=true&limit=30')
                .catchError((_) => const <RadioStation>[]),
          ]);
          final soma = await _somafmMatching(['groovesalad', 'gsclassic', 'dronezone', 'lush', 'spacestation', 'vaporwaves', 'chillits']);
          return dedupeStations([...soma, ...results[0], ...results[1]]);
        });
      case RadioCategory.synthwave:
        return _cached('synthwave', forceRefresh, () async {
          final rb = await _fetchRbPath('/json/stations/bytag/synthwave?order=votes&reverse=true&hidebroken=true&limit=50');
          final soma = await _somafmMatching(['defcon', 'vaporwaves', 'thetrip', 'synphaera']);
          return dedupeStations([...soma, ...rb]);
        });
      case RadioCategory.jazz:
        return _cached('jazz', forceRefresh, () async {
          final rb = await _fetchRbPath('/json/stations/bytagexact/jazz?order=votes&reverse=true&hidebroken=true&limit=50');
          final soma = await _somafmMatching(['sonicuniverse', 'secretagent', 'illstreet']);
          return dedupeStations([...soma, ...rb]);
        });
      case RadioCategory.electronic:
        return _cached('electronic', forceRefresh, () async {
          final rb = await _fetchRbPath('/json/stations/bytagexact/electronic?order=votes&reverse=true&hidebroken=true&limit=50');
          final soma = await _somafmMatching(['cliqhop', 'beatblender', 'dubstep', 'thetrip', 'fluid']);
          return dedupeStations([...soma, ...rb]);
        });
      case RadioCategory.rock:
        return _cached('rock', forceRefresh, () async {
          final rb = await _fetchRbPath('/json/stations/bytagexact/rock?order=votes&reverse=true&hidebroken=true&limit=50');
          final soma = await _somafmMatching(['metal', 'bagel', 'indiepop', 'u80s']);
          return dedupeStations([...soma, ...rb]);
        });
      case RadioCategory.classical:
        return _cached('classical', forceRefresh, () => _fetchRbPath('/json/stations/bytagexact/classical?order=votes&reverse=true&hidebroken=true&limit=50'));
      case RadioCategory.news:
        return _cached('news', forceRefresh, () => _fetchRbPath('/json/stations/bytagexact/news?order=votes&reverse=true&hidebroken=true&limit=50'));
      case RadioCategory.top:
        return _cached('top', forceRefresh, () => _fetchRbPath('/json/stations/topvote?limit=75&hidebroken=true'));
      case RadioCategory.favorites:
      case RadioCategory.recents:
      case RadioCategory.custom:
        return const [];
    }
  }

  Future<List<RadioStation>> _somafmMatching(List<String> ids) async {
    try {
      final all = await fetchSomafmChannels();
      final set = {for (final id in ids) 'somafm:$id'};
      return [for (final s in all) if (set.contains(s.id)) s];
    } catch (_) {
      return const [];
    }
  }

  Future<List<RadioStation>> fetchSomafmChannels({bool forceRefresh = false}) => _cached(
        'somafm',
        forceRefresh,
        () async {
          final resp = await _client.get(Uri.parse('https://api.somafm.com/channels.json'), headers: _headers).timeout(const Duration(seconds: 12));
          if (resp.statusCode != 200) {
            throw Exception('SomaFM HTTP ${resp.statusCode}');
          }
          return parseSomafmJson(resp.body);
        },
      );

  Future<List<RadioStation>> search(String query, {String? tag, String? countryCode}) async {
    final q = query.trim();
    if (q.isEmpty && (tag == null || tag.isEmpty) && (countryCode == null || countryCode.isEmpty)) {
      return browse(RadioCategory.featured);
    }
    final params = <String, String>{
      'order': 'votes',
      'reverse': 'true',
      'hidebroken': 'true',
      'limit': '60',
      if (q.isNotEmpty) 'name': q,
      if (tag != null && tag.isNotEmpty) 'tag': tag,
      if (countryCode != null && countryCode.isNotEmpty) 'countrycode': countryCode.toUpperCase(),
    };
    final encodedQuery = Uri(queryParameters: params).query;
    final rbFuture = _fetchRbPath('/json/stations/search?$encodedQuery');
    final rbTagFuture = q.isNotEmpty && !q.contains(' ') && tag == null
        ? _fetchRbPath('/json/stations/bytag/${Uri.encodeComponent(q.toLowerCase())}?order=votes&reverse=true&hidebroken=true&limit=25')
            .catchError((_) => const <RadioStation>[])
        : Future.value(const <RadioStation>[]);
    final somaFuture = fetchSomafmChannels().catchError((_) => const <RadioStation>[]);

    final results = await Future.wait([somaFuture, rbFuture, rbTagFuture]);
    final ql = q.toLowerCase();
    final somaMatches = [
      for (final s in results[0])
        if (q.isEmpty ||
            s.name.toLowerCase().contains(ql) ||
            s.genre.toLowerCase().contains(ql) ||
            (s.description?.toLowerCase().contains(ql) ?? false))
          s,
    ];
    return dedupeStations([...somaMatches, ...results[1], ...results[2]]);
  }

  Future<String> resolvePlayableUrl(RadioStation station) async {
    final cached = _resolvedCache[station.id];
    if (cached != null && cached.isNotEmpty) return cached;

    final plsUrl = station.playlistUrl?.trim();
    if (plsUrl != null && plsUrl.isNotEmpty && _isPlaylistUrl(plsUrl)) {
      try {
        final resp = await _client.get(Uri.parse(plsUrl), headers: {'User-Agent': _userAgent}).timeout(const Duration(seconds: 8));
        if (resp.statusCode == 200) {
          final urls = parsePlaylistUrls(resp.body);
          final picked = _pickBestStream(urls);
          if (picked != null) {
            _resolvedCache[station.id] = picked;
            return picked;
          }
        }
      } catch (e) {
        debugPrint('RadioService: playlist resolve failed for ${station.id}: $e');
      }
    }

    final raw = station.streamUrl.trim();
    if (_isPlaylistUrl(raw)) {
      try {
        final resp = await _client.get(Uri.parse(raw), headers: {'User-Agent': _userAgent}).timeout(const Duration(seconds: 8));
        if (resp.statusCode == 200) {
          final urls = parsePlaylistUrls(resp.body);
          final picked = _pickBestStream(urls);
          if (picked != null) {
            _resolvedCache[station.id] = picked;
            return picked;
          }
        }
      } catch (_) {}
    }

    if (raw.isNotEmpty) return raw;
    if (plsUrl != null && plsUrl.isNotEmpty) return plsUrl;
    throw StateError('Station "${station.name}" has no playable stream URL');
  }

  void registerClick(RadioStation station) {
    final uuid = station.stationUuid;
    if (uuid == null || uuid.isEmpty || station.source != 'radiobrowser') return;
    unawaited(() async {
      for (final host in _rbHosts) {
        try {
          final uri = Uri.https(host, '/json/url/$uuid');
          final resp = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 5));
          if (resp.statusCode == 200) break;
        } catch (_) {}
      }
    }());
  }

  Future<List<RadioStation>> _cached(
    String key,
    bool forceRefresh,
    Future<List<RadioStation>> Function() loader,
  ) async {
    final hit = _cache[key];
    if (!forceRefresh && hit != null && DateTime.now().difference(hit.at) < _cacheTtl) {
      return hit.items;
    }
    final items = await loader();
    if (items.isNotEmpty) {
      _cache[key] = (at: DateTime.now(), items: items);
    }
    return items;
  }

  Future<List<RadioStation>> _fetchRbPath(String pathWithQuery) async {
    Object? lastError;
    for (final host in _rbHosts) {
      try {
        final uri = Uri.parse('https://$host$pathWithQuery');
        final resp = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 10));
        if (resp.statusCode == 200) {
          return parseRadioBrowserJson(resp.body);
        }
        lastError = Exception('HTTP ${resp.statusCode} from $host');
      } catch (e) {
        lastError = e;
      }
    }
    throw Exception('All Radio Browser mirrors failed: $lastError');
  }

  static bool _isPlaylistUrl(String url) {
    final l = url.toLowerCase().split('?').first;
    return l.endsWith('.pls') || l.endsWith('.m3u');
  }

  static String? _pickBestStream(List<String> urls) {
    if (urls.isEmpty) return null;
    for (final u in urls) {
      if (u.startsWith('https://')) return u;
    }
    return urls.first;
  }

  static List<RadioStation> parseSomafmJson(String body) {
    final decoded = json.decode(body);
    if (decoded is! Map<String, dynamic>) return const [];
    final channels = decoded['channels'];
    if (channels is! List) return const [];

    final out = <RadioStation>[];
    for (final item in channels) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final id = '${m['id'] ?? ''}'.trim();
      final title = '${m['title'] ?? ''}'.trim();
      if (id.isEmpty || title.isEmpty) continue;

      final playlists = (m['playlists'] as List?) ?? const [];
      String? bestPlaylist;
      var bestScore = -1;
      String codec = 'mp3';
      int bitrate = 128;

      for (final p in playlists) {
        if (p is! Map) continue;
        final url = '${p['url'] ?? ''}'.trim();
        if (url.isEmpty) continue;
        final format = '${p['format'] ?? ''}'.toLowerCase();
        final quality = '${p['quality'] ?? ''}'.toLowerCase();
        final isSsl = !url.contains('/nossl/') && url.startsWith('https://');
        var score = isSsl ? 100 : 0;
        if (quality == 'highest') {
          score += 30;
        } else if (quality == 'high') {
          score += 20;
        } else if (quality == 'low') {
          score += 5;
        }
        if (format == 'mp3') {
          score += 15;
        } else if (format == 'aac') {
          score += 12;
        } else if (format == 'aacp') {
          score += 6;
        }
        if (score > bestScore) {
          bestScore = score;
          bestPlaylist = url;
          codec = format.isEmpty ? 'mp3' : format;
          bitrate = quality == 'highest' && format == 'mp3'
              ? 256
              : (format == 'aac' && quality == 'highest' ? 130 : 128);
        }
      }

      final directFallback = 'https://ice1.somafm.com/$id-128-mp3';
      final art = '${m['xlimage'] ?? m['largeimage'] ?? m['image'] ?? ''}'.trim();
      final listeners = int.tryParse('${m['listeners'] ?? '0'}') ?? 0;
      final genre = '${m['genre'] ?? ''}'.trim().replaceAll('|', ' · ');
      final lastPlaying = '${m['lastPlaying'] ?? ''}'.trim();

      out.add(
        RadioStation(
          id: 'somafm:$id',
          name: 'SomaFM: $title',
          streamUrl: directFallback,
          playlistUrl: bestPlaylist ?? 'https://somafm.com/$id.pls',
          logoUrl: art.isEmpty ? null : art,
          genre: genre.isEmpty ? 'Ambient · Electronic' : genre,
          tags: [
            for (final t in '${m['genre'] ?? ''}'.split('|'))
              if (t.trim().isNotEmpty) t.trim(),
          ],
          country: 'United States',
          countryCode: 'US',
          codec: codec,
          bitrate: bitrate,
          listeners: listeners,
          homepage: 'https://somafm.com/$id/',
          nowPlaying: lastPlaying.isEmpty ? null : lastPlaying,
          description: '${m['description'] ?? ''}'.trim(),
          source: 'somafm',
        ),
      );
    }
    out.sort((a, b) => b.listeners.compareTo(a.listeners));
    return out;
  }

  static List<RadioStation> parseRadioBrowserJson(String body) {
    final decoded = json.decode(body);
    if (decoded is! List) return const [];

    final out = <RadioStation>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final uuid = '${m['stationuuid'] ?? ''}'.trim();
      final name = '${m['name'] ?? ''}'.trim();
      final resolved = '${m['url_resolved'] ?? ''}'.trim();
      final rawUrl = '${m['url'] ?? ''}'.trim();
      final chosen = resolved.isNotEmpty ? resolved : rawUrl;
      if (name.isEmpty || chosen.isEmpty) continue;
      if ((m['lastcheckok'] as num?)?.toInt() == 0) continue;

      final tagsRaw = '${m['tags'] ?? ''}';
      final tags = [
        for (final t in tagsRaw.split(','))
          if (t.trim().isNotEmpty) t.trim(),
      ];
      final favicon = '${m['favicon'] ?? ''}'.trim();
      final countryCode = '${m['countrycode'] ?? ''}'.trim();
      final country = '${m['country'] ?? ''}'.trim();

      out.add(
        RadioStation(
          id: uuid.isNotEmpty ? 'rb:$uuid' : 'rb:${name.hashCode}',
          name: name,
          streamUrl: chosen,
          playlistUrl: _isPlaylistUrl(chosen) ? chosen : (_isPlaylistUrl(rawUrl) ? rawUrl : null),
          logoUrl: favicon.startsWith('http') ? favicon : null,
          genre: tags.isNotEmpty ? tags.take(2).join(' · ') : 'Internet Radio',
          tags: tags,
          country: country,
          countryCode: countryCode,
          codec: '${m['codec'] ?? ''}'.trim(),
          bitrate: (m['bitrate'] as num?)?.toInt() ?? 0,
          votes: (m['votes'] as num?)?.toInt() ?? 0,
          homepage: '${m['homepage'] ?? ''}'.trim().isEmpty ? null : '${m['homepage']}'.trim(),
          source: 'radiobrowser',
          stationUuid: uuid.isEmpty ? null : uuid,
        ),
      );
    }
    return dedupeStations(out);
  }

  static List<String> parsePlaylistUrls(String body) {
    final lines = const LineSplitter().convert(body);
    final plsEntries = <(int, String)>[];
    final m3uEntries = <String>[];

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final plsMatch = RegExp(r'^file(\d+)\s*=\s*(https?://\S+)', caseSensitive: false).firstMatch(line);
      if (plsMatch != null) {
        final idx = int.tryParse(plsMatch.group(1)!) ?? 999;
        plsEntries.add((idx, plsMatch.group(2)!.trim()));
        continue;
      }
      if (!line.startsWith('#') && (line.startsWith('http://') || line.startsWith('https://'))) {
        m3uEntries.add(line);
      }
    }

    if (plsEntries.isNotEmpty) {
      plsEntries.sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final e in plsEntries) e.$2];
    }
    return m3uEntries;
  }

  static List<RadioStation> dedupeStations(List<RadioStation> stations) {
    final seenUrls = <String>{};
    final seenIds = <String>{};
    final out = <RadioStation>[];
    for (final s in stations) {
      if (!seenIds.add(s.id)) continue;
      final normUrl = s.streamUrl.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
      if (normUrl.isNotEmpty && !seenUrls.add(normUrl)) continue;
      out.add(s);
    }
    return out;
  }
}
