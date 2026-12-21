import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../net.dart';
import '../playback/watch_progress.dart' show WatchProgress;
import 'media_ref.dart';
import 'rate_gate.dart';
import 'remote_library.dart';
import 'token_store.dart';
import 'tracker.dart';
import 'tracker_keys.dart';

class SimklRefusedException extends TrackerSkipException {
  const SimklRefusedException(super.message, this.error);
  final String error;
}

class SimklTracker {
  static const _api = 'https://api.simkl.com';
  static String get _ua => 'Vesper Movies/${TrackerKeys.appVersion} (${Platform.operatingSystem})';

  static int? remaining;

  static Uri _u(String path, [Map<String, String> query = const {}]) => Uri.parse('$_api$path').replace(
    queryParameters: {
      ...query,
      'client_id': TrackerKeys.simklClientId,
      'app-name': TrackerKeys.appName,
      'app-version': TrackerKeys.appVersion,
    },
  );


  static Future<DeviceCode> deviceCode() async {
    final r = await _form('/oauth2/device', {'client_id': TrackerKeys.simklClientId, 'scope': 'media:read media:write'});
    final j = _json(r);
    if (r.statusCode != 200 || j is! Map || j['device_code'] is! String) throw TrackerRetryException(_error(j, "Simkl didn't give a code"));
    final code = '${j['user_code']}';
    final complete = '${j['verification_uri_complete'] ?? ''}';
    return DeviceCode(
      deviceCode: j['device_code'] as String,
      userCode: code,
      url: Uri.parse(complete.isNotEmpty ? complete : 'https://simkl.com/pin?user_code=${Uri.encodeQueryComponent(code)}'),
      expiresAt: DateTime.now().add(Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 900)),
      interval: Duration(seconds: (j['interval'] as num?)?.toInt() ?? 5),
    );
  }

  static Future<TrackerToken> waitForApproval(DeviceCode c, {required bool Function() cancelled}) async {
    var interval = c.interval;
    while (true) {
      await Future<void>.delayed(interval);
      if (cancelled()) throw const TrackerSkipException('cancelled');
      if (DateTime.now().isAfter(c.expiresAt)) throw const TrackerRetryException('The code expired. Try again.');
      final http.Response r;
      try {
        r = await _form('/oauth2/token', {
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          'client_id': TrackerKeys.simklClientId,
          'device_code': c.deviceCode,
        });
      } catch (_) {
        continue;
      }
      final j = _json(r);
      final error = j is Map ? '${j['error'] ?? ''}' : '';
      if (r.statusCode == 200 && j is Map && j['access_token'] is String) {
        if (!'${j['scope'] ?? ''}'.split(' ').contains('media:write')) {
          throw const TrackerAuthException("Simkl only allowed reading. Connect again and allow Vesper Movies to update your lists.");
        }
        final t = _token(j);
        final name = await _userName(t).catchError((Object _) => '');
        final signedIn = TrackerToken(
          access: t.access,
          refresh: t.refresh,
          expiresAt: t.expiresAt,
          userId: '',
          userName: name,
          clientId: TrackerKeys.simklClientId,
          createdAt: DateTime.now(),
        );
        await TokenStore.write(TrackerId.simkl, signedIn);
        return signedIn;
      }
      switch (error) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += const Duration(seconds: 5);
          continue;
        case 'expired_token':
          throw const TrackerRetryException('The code expired. Try again.');
        default:
          if (r.statusCode >= 500) continue;
          throw TrackerAuthException(_error(j, "Simkl didn't accept the sign-in"));
      }
    }
  }

  static Future<String> _userName(TrackerToken t) async {
    final r = await _send('GET', '/users/settings', token: t);
    final j = _json(r);
    if (j is! Map) return '';
    final user = j['user'];
    return user is Map ? '${user['name'] ?? ''}' : '';
  }

  static Future<void> revoke(TrackerToken t) async {
    try {
      await _form('/oauth2/revoke', {'client_id': t.clientId, 'token': t.refresh ?? t.access});
    } catch (_) {}
  }


  static Future<void> scrobble(String action, MediaRef ref, double progress) async {
    final body = {..._scrobbleBody(ref), 'progress': double.parse(progress.clamp(0, 100).toStringAsFixed(2))};
    await _send('POST', '/scrobble/$action', body: body, query: const {'min_progress': '80'});
  }

  static Future<void> addHistory(List<MediaRef> refs, DateTime at) async {
    final when = '${at.toUtc().toIso8601String().split('.').first}Z';
    final r = await _send('POST', '/sync/history', body: _historyBody(refs, when));
    if (_notFound(_json(r))) throw const TrackerSkipException('Not on Simkl', unmatched: true);
  }

  static Future<void> removeHistory(List<MediaRef> refs) async {
    await _send('POST', '/sync/history/remove', body: _historyBody(refs, null));
  }

  static Map<String, dynamic> _historyBody(List<MediaRef> refs, String? when) {
    final at = {'watched_at': ?when};
    final ref = refs.first;
    final seasons = <int?, List<Map<String, dynamic>>>{};
    for (final r in refs) {
      (seasons[r.season] ??= []).add({'number': r.episode, ...at});
    }
    return switch (ref.kind) {
      MediaKind.movie => {
        'movies': [{..._item(ref), ...at}],
      },
      MediaKind.show => {
        'shows': [
          {
            ..._item(ref),
            'seasons': [
              for (final MapEntry(key: n, value: eps) in seasons.entries) {'number': n, 'episodes': eps},
            ],
          },
        ],
      },
      MediaKind.anime => {
        'anime': [
          {
            ..._item(ref),
            'episodes': [for (final r in refs) {'number': r.episode ?? 1, ...at}],
          },
        ],
      },
    };
  }

  static Future<void> listAdd(MediaRef ref) async {
    final status = await _libraryStatus(ref);
    if (status == null || status.isNotEmpty) return;
    final r = await _send('POST', '/sync/add-to-list', body: {
      _plural(ref.kind): [{..._item(ref), 'to': 'plantowatch'}],
    });
    if (_notFound(_json(r))) throw const TrackerSkipException('Not on Simkl', unmatched: true);
  }

  static Future<void> listRemove(MediaRef ref) async {
    if (await _libraryStatus(ref) != 'plantowatch') return;
    await _send('POST', '/sync/history/remove', body: {
      _plural(ref.kind): [_item(ref)],
    });
  }

  static Future<void> historyRemove(MediaRef ref) async {
    final status = await _libraryStatus(ref);
    if (status == null || status.isEmpty) return;
    await _send('POST', '/sync/history/remove', body: {
      _plural(ref.kind): [_item(ref)],
    });
  }

  static Future<String?> _libraryStatus(MediaRef ref) async {
    final left = remaining;
    if (left != null && left < 50) throw const TrackerRetryException('Simkl daily limit nearly used', after: Duration(hours: 3));
    final r = await _send('POST', '/sync/watched', body: [
      {..._ids(ref), 'type': ref.kind == MediaKind.show ? 'show' : ref.kind.name},
    ]);
    final j = _json(r);
    final first = j is List && j.isNotEmpty && j.first is Map ? j.first as Map : null;
    if (first == null || first['result'] == 'not_found') return null;
    final list = first['list'];
    return list is String ? list : '';
  }


  static Map<String, dynamic> _ids(MediaRef ref) => {
    'ids': {
      if (ref.kind == MediaKind.anime) ...{'anilist': ?ref.anilist, 'mal': ?ref.mal} else ...{'tmdb': ?ref.tmdb, 'imdb': ?ref.imdb},
    },
  };

  static Map<String, dynamic> _item(MediaRef ref) => {
    if (ref.title.isNotEmpty) 'title': ref.title,
    'year': ?ref.year,
    ..._ids(ref),
  };

  static String _plural(MediaKind k) => switch (k) {
    MediaKind.movie => 'movies',
    MediaKind.show => 'shows',
    MediaKind.anime => 'anime',
  };

  static Map<String, dynamic> _scrobbleBody(MediaRef ref) => switch (ref.kind) {
    MediaKind.movie => {'movie': _item(ref)},
    MediaKind.show => {
      'show': _item(ref),
      'episode': {'season': ref.season, 'number': ref.episode},
    },
    MediaKind.anime => {
      'anime': _item(ref),
      'episode': {'number': ref.episode ?? 1},
    },
  };

  static bool _notFound(Object? j) {
    if (j is! Map) return false;
    final nf = j['not_found'];
    if (nf is! Map) return false;
    final added = j['added'];
    final anyAdded = added is Map && added.values.any((v) => (v is num && v > 0) || (v is List && v.isNotEmpty));
    return !anyAdded && nf.values.any((v) => v is List && v.isNotEmpty);
  }


  static const listed = {'plantowatch', 'watching', 'hold'};

  static Future<RemoteLibrary> library() async {
    final cursor = await _activity();
    final watchlist = <RemoteTitle>[], history = <RemoteTitle>[], resume = <RemoteTitle>[];
    for (final type in const ['movies', 'shows', 'anime']) {
      final j = await _allItems('/sync/all-items/$type', const {});
      for (final i in _items(j, type)) {
        final t = entry(type, i);
        if (t == null) continue;
        if (t.watched.isNotEmpty) history.add(t);
        if (listed.contains(t.status)) watchlist.add(entry(type, i, listed: true) ?? t);
      }
    }
    final p = _json(await _send('GET', '/sync/playback'));
    for (final i in (p is List ? p : const []).whereType<Map>()) {
      final at = asTime(i['paused_at']);
      final progress = (i['progress'] as num?)?.toDouble();
      final m = i['movie'] ?? i['show'];
      if (at == null || progress == null || m is! Map) continue;
      final ids = m['ids'] is Map ? m['ids'] as Map : const {};
      final e = i['episode'] is Map ? i['episode'] as Map : null;
      if (i['type'] == 'episode' && e == null) continue;
      resume.add(RemoteTitle(
        kind: i['type'] == 'movie' ? MediaKind.movie : MediaKind.show,
        at: at,
        tmdb: asInt(ids['tmdb']),
        imdb: ids['imdb']?.toString(),
        tvdb: asInt(ids['tvdb']),
        title: '${m['title'] ?? ''}',
        season: asInt(e?['season']),
        episode: asInt(e?['number']),
        progress: progress,
      ));
    }
    return RemoteLibrary(watchlist: watchlist, history: history, resume: resume, cursor: cursor);
  }

  static Future<({String? cursor, List<RemoteTitle> planned, List<RemoteTitle> moved})> changes(String since) async {
    final now = await _activity();
    if (now == null || now == since) return (cursor: now ?? since, planned: <RemoteTitle>[], moved: <RemoteTitle>[]);
    final j = await _read(await _send('GET', '/sync/all-items', query: {'date_from': since}));
    final planned = <RemoteTitle>[], moved = <RemoteTitle>[];
    for (final type in const ['movies', 'shows', 'anime']) {
      for (final i in _items(j, type)) {
        final t = entry(type, i, listed: true);
        if (t != null) (t.status == 'plantowatch' ? planned : moved).add(t);
      }
    }
    return (cursor: now, planned: planned, moved: moved);
  }

  static Future<({String? cursor, List<RemoteTitle> watched})> watchedSince(String? cursor) async {
    final now = await _activity();
    final watched = <RemoteTitle>[];
    if (now == null || now == cursor) return (cursor: now ?? cursor, watched: watched);
    final from = cursor ?? DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String();
    final j = await _allItems('/sync/all-items', {'date_from': from});
    for (final type in const ['movies', 'shows', 'anime']) {
      for (final i in _items(j, type)) {
        final t = entry(type, i);
        if (t != null) watched.addAll(perItem(t));
      }
    }
    return (cursor: now, watched: watched);
  }

  static List<RemoteTitle> perItem(RemoteTitle t) {
    final out = <RemoteTitle>[];
    for (final MapEntry(key: k, value: at) in t.watched.entries) {
      final se = k == WatchProgress.film ? null : parseEpisode(k);
      if (se == null && k != WatchProgress.film) continue;
      out.add(RemoteTitle(
        kind: t.kind,
        at: at,
        tmdb: t.tmdb,
        imdb: t.imdb,
        tvdb: t.tvdb,
        anilist: t.anilist,
        mal: t.mal,
        title: t.title,
        year: t.year,
        season: se?.$1,
        episode: se?.$2,
        status: t.status,
      ));
    }
    return out;
  }

  static Future<Object?> _allItems(String path, Map<String, String> query) async {
    const tries = <String?>['yes', 'original', null];
    for (var n = 0; ; n++) {
      final all = tries[n];
      try {
        return await _read(
          await _send('GET', path, query: {...query, 'extended': 'full', 'episode_watched_at': 'yes', 'include_all_episodes': ?all}),
        );
      } on SimklRefusedException catch (e) {
        if (e.error != 'max_items' || n == tries.length - 1) rethrow;
      }
    }
  }

  static Future<Object?> _read(http.Response r) async {
    try {
      return await decodeJsonBytes(r.bodyBytes);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _activity() async {
    final j = _json(await _send('GET', '/sync/activities'));
    return j is Map && j['all'] != null ? '${j['all']}' : null;
  }

  static Iterable<Map> _items(Object? j, String type) => j is Map && j[type] is List ? (j[type] as List).whereType<Map>() : const [];

  @visibleForTesting
  static RemoteTitle? entry(String type, Map i, {bool listed = false}) {
    final m = i['movie'] ?? i['show'] ?? i['anime'];
    if (m is! Map) return null;
    final ids = m['ids'] is Map ? m['ids'] as Map : const {};
    final status = i['status'] is String ? i['status'] as String : null;
    final kind = switch (type) {
      'movies' => MediaKind.movie,
      'shows' => MediaKind.show,
      _ => MediaKind.anime,
    };
    final anime = kind == MediaKind.anime;
    final film = kind == MediaKind.movie || (anime && '${i['anime_type'] ?? ''}' == 'movie');
    final lastAt = asTime(i['last_watched_at']), addedAt = asTime(i['added_to_watchlist_at']);
    final fallback = lastAt ?? addedAt;
    final watched = <String, DateTime>{};
    if (film) {
      if (status == 'completed' && fallback != null) watched[WatchProgress.film] = fallback;
    } else {
      void add(int? season, Object? episodes) {
        for (final e in (episodes is List ? episodes : const []).whereType<Map>()) {
          final n = asInt(e['number']), at = asTime(e['watched_at']) ?? fallback;
          if (n == null || n < 1 || at == null) continue;
          if (anime) {
            watched['S0E$n'] = at;
          } else if (season != null) {
            watched[WatchProgress.itemKey(season: season, episode: n)] = at;
          }
        }
      }

      for (final s in (i['seasons'] is List ? i['seasons'] as List : const []).whereType<Map>()) {
        final n = asInt(s['number']);
        if (n != null && (!anime || n > 0)) add(n, s['episodes']);
      }
      if (anime) add(null, i['episodes']);
      final count = asInt(i['watched_episodes_count']) ?? 0;
      if (watched.isEmpty && count > 0 && fallback != null) {
        if (anime) {
          for (final k in animeEpisodes(count)) {
            watched[k] = fallback;
          }
        } else if (parseEpisode(i['last_watched']) case (final s, final e)) {
          watched[WatchProgress.itemKey(season: s, episode: e)] = fallback;
        }
      }
    }
    (int, int)? last;
    DateTime? lastTime;
    for (final MapEntry(key: k, value: at) in watched.entries) {
      final se = parseEpisode(k);
      if (se == null) continue;
      final later = lastTime == null || at.isAfter(lastTime);
      final further = at == lastTime && last != null && (se.$1 > last.$1 || (se.$1 == last.$1 && se.$2 > last.$2));
      if (later || further) (last, lastTime) = (se, at);
    }
    last ??= film ? null : parseEpisode(i['last_watched']);
    final at = listed
        ? addedAt ?? fallback
        : watched.isEmpty
        ? fallback
        : watched.values.reduce((a, b) => a.isAfter(b) ? a : b);
    if (at == null) return null;
    return RemoteTitle(
      kind: kind,
      at: at,
      tmdb: asInt(ids['tmdb']),
      imdb: ids['imdb'] == null ? null : '${ids['imdb']}',
      tvdb: asInt(ids['tvdb']),
      anilist: asInt(ids['anilist']),
      mal: asInt(ids['mal']),
      title: '${m['title'] ?? ''}',
      year: asInt(m['year']),
      season: last?.$1,
      episode: last?.$2,
      episodes: {for (final k in watched.keys) if (k != WatchProgress.film) k},
      watched: watched,
      status: status,
    );
  }


  static Object? _json(http.Response r) {
    try {
      return json.decode(r.body);
    } catch (_) {
      return null;
    }
  }

  static String _error(Object? j, String fallback) =>
      j is Map ? '${j['error_description'] ?? j['message'] ?? j['error'] ?? fallback}' : fallback;

  static TrackerToken _token(Map j) {
    final secs = (j['expires_in'] as num?)?.toInt();
    return TrackerToken(
      access: j['access_token'] as String,
      refresh: j['refresh_token'] as String?,
      expiresAt: secs == null ? null : DateTime.now().add(Duration(seconds: secs)),
      userId: '',
      userName: '',
      clientId: TrackerKeys.simklClientId,
      createdAt: DateTime.now(),
    );
  }

  static Future<http.Response> _form(String path, Map<String, String> form) async {
    _notBlocked();
    return simklGate.run(
      () => netClient
          .post(_u(path), headers: {'User-Agent': _ua, 'Accept': 'application/json'}, body: form)
          .timeout(const Duration(seconds: 20), onTimeout: () => throw const TrackerRetryException('Simkl timed out')),
    );
  }

  static String _waitWhy = 'Simkl asked Vesper Movies to wait';

  static void _block(Duration d, String why) {
    simklGate.blockFor(d);
    _waitWhy = why;
  }

  static void _notBlocked() {
    if (simklGate.blocked) throw TrackerRetryException(_waitWhy, after: simklGate.blockedFor);
  }

  static Future<TrackerToken>? _refreshing;

  static Future<TrackerToken> _refresh(TrackerToken old) => _refreshing ??= () async {
    try {
      final rt = old.refresh;
      if (rt == null) throw const TrackerAuthException('Simkl sign-in expired');
      final r = await _form('/oauth2/token', {'grant_type': 'refresh_token', 'client_id': old.clientId, 'refresh_token': rt});
      final j = _json(r);
      if (r.statusCode == 200 && j is Map && j['access_token'] is String) {
        final t = _token(j);
        final next = TrackerToken(
          access: t.access,
          refresh: t.refresh ?? rt,
          expiresAt: t.expiresAt,
          userId: old.userId,
          userName: old.userName,
          clientId: old.clientId,
          createdAt: old.createdAt,
        );
        await TokenStore.write(TrackerId.simkl, next);
        return next;
      }
      if (r.statusCode >= 500 || j is! Map) throw const TrackerRetryException('Simkl is unavailable');
      throw const TrackerAuthException('Simkl sign-in expired');
    } finally {
      _refreshing = null;
    }
  }();

  static DateTime _refreshAgainAt = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<TrackerToken> _current() async {
    final t = await TokenStore.read(TrackerId.simkl);
    if (t == null) throw const TrackerAuthException('Not signed in to Simkl');
    if (t.refresh == null || !t.expiresWithin(const Duration(days: 1))) return t;
    if (t.expiresWithin(Duration.zero)) return _refresh(t);
    if (DateTime.now().isBefore(_refreshAgainAt)) return t;
    try {
      return await _refresh(t);
    } catch (_) {
      _refreshAgainAt = DateTime.now().add(const Duration(minutes: 10));
      return t;
    }
  }

  static Future<http.Response> _send(String method, String path, {Object? body, Map<String, String> query = const {}, TrackerToken? token, bool refreshed = false}) async {
    _notBlocked();
    final t = token ?? await _current();
    final r = await simklGate.run(() {
      final req = http.Request(method, _u(path, query))
        ..headers.addAll({
          'User-Agent': _ua,
          'Accept': 'application/json',
          'Authorization': 'Bearer ${t.access}',
          if (body != null) 'Content-Type': 'application/json',
        });
      if (body != null) req.body = json.encode(body);
      return netClient
          .send(req)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20), onTimeout: () => throw const TrackerRetryException('Simkl timed out'));
    });
    final left = int.tryParse(r.headers['x-ratelimit-remaining'] ?? '');
    if (left != null) remaining = left;
    final code = r.statusCode;
    if ((code >= 200 && code < 300) || code == 409) return r;
    final j = _json(r);
    final error = j is Map ? '${j['error'] ?? ''}'.toLowerCase() : '';
    if (code == 401) {
      if (refreshed || t.refresh == null) throw const TrackerAuthException('Simkl sign-in expired');
      final fresh = await _refresh(t);
      return _send(method, path, body: body, query: query, token: fresh, refreshed: true);
    }
    if (code == 403 && error.contains('scope')) throw const TrackerAuthException('Simkl only allows reading. Connect again.');
    if (code == 400 && error.contains('rate_limit')) {
      throw const TrackerRetryException('Simkl is busy', after: Duration(seconds: 5));
    }
    if (code == 429) {
      if (error.contains('user_limit')) {
        final wait = retryAfter(r.headers, fallback: const Duration(hours: 1));
        const why = 'Daily limit reached, resumes after midnight New York time';
        _block(wait, why);
        throw TrackerRetryException(why, after: wait);
      }
      throw TrackerRetryException('Simkl asked to slow down', after: retryAfter(r.headers, fallback: const Duration(seconds: 2)));
    }
    if (code == 412) {
      const why = 'Simkl is refusing Vesper Movies for now';
      _block(const Duration(hours: 1), why);
      throw const TrackerRetryException(why, after: Duration(hours: 1));
    }
    if (code >= 500) throw const TrackerRetryException('Simkl is having trouble');
    if (code == 404) throw const TrackerSkipException('Not on Simkl', unmatched: true);
    throw SimklRefusedException(_error(j, 'Simkl refused it (HTTP $code)'), error);
  }
}
