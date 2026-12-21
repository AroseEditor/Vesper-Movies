import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, Process, ProcessStartMode;
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/logs/app_logger.dart';
import '../anime/anilist.dart' show Anime;
import '../app_settings.dart';
import '../catalog/tmdb.dart' show Media, MyList;
import '../playback/watch_progress.dart';
import 'anilist_tracker.dart';
import 'library_import.dart';
import 'loopback_auth.dart';
import 'media_ref.dart';
import 'outbox.dart';
import 'simkl_tracker.dart';
import 'token_store.dart';
import 'trakt_tracker.dart';
import 'tracker.dart';
import 'tracker_keys.dart';
import 'watched_sync.dart';

class _Session {
  _Session(this.ref, this.startPct, this.length, {required this.already}) : furthest = startPct, pct = startPct;
  final MediaRef ref;
  final double startPct;
  final bool already;
  Duration length;
  double pct;
  double furthest;
  Duration played = Duration.zero;
  bool told = false;
  bool playingThere = false;
  bool finishedQueued = false;
  Timer? timer;
  Duration lastPos = Duration.zero;
  DateTime? lastAt;
  bool lastPlaying = false;

  bool get watch => !already && startPct < TrackerHub.finishedPct;

  double get goal => startPct < TrackerHub.watchedPct ? TrackerHub.watchedPct : TrackerHub.finishedPct;

  bool get counted {
    if (!watch || furthest < goal || length <= Duration.zero) return false;
    final playedPct = played.inMilliseconds / length.inMilliseconds * 100;
    return playedPct >= (goal - startPct) / 2;
  }
}

class TrackerHub {
  static final states = ValueNotifier<Map<TrackerId, TrackerState>>({
    for (final id in TrackerId.values) id: TrackerState(configured: _clientId(id).isNotEmpty),
  });

  static const watchedPct = 80.0;

  static const finishedPct = WatchProgress.finishedAt * 100;

  static final _told = <String, int>{};
  static const _toldKey = 'trackers.counted';
  static const _toldFor = Duration(days: 30);
  static const _writeAheadDelay = Duration(hours: 3);
  static final _finished = <String>{};
  static final _sessions = <Object, _Session>{};
  static Timer? _timer;
  static bool _pumping = false;

  static String _clientId(TrackerId id) => switch (id) {
    TrackerId.anilist => TrackerKeys.anilistClientId.isNotEmpty ? TrackerKeys.anilistClientId : TrackerKeys.anilistPinClientId,
    TrackerId.simkl => TrackerKeys.simklClientId,
    TrackerId.trakt => TrackerKeys.traktClientId,
  };

  static Future<void> initialize() async {
    await _readAll();
    unawaited(Future<void>.delayed(const Duration(seconds: 20), () async {
      await LibraryImport.follow();
      await WatchedSync.pull(on: _watchedOn);
    }));
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(WatchedSync.pull(on: _watchedOn)));
  }

  static Future<void> _readAll() async {
    await Outbox.load();
    await _loadTold();
    final next = <TrackerId, TrackerState>{};
    for (final id in TrackerId.values) {
      final t = await TokenStore.read(id);
      final expired = t != null && t.refresh == null && t.expiresWithin(Duration.zero);
      final held = Outbox.items.any((i) => i.service == id && i.waitingAuth);
      next[id] = TrackerState(
        configured: _clientId(id).isNotEmpty,
        connected: t != null,
        userName: t?.userName ?? '',
        reconnect: t != null && (expired || held),
        pending: Outbox.count(id),
        expiresSoon: id == TrackerId.anilist && t != null && t.expiresWithin(const Duration(days: 14)),
      );
    }
    states.value = next;
    unawaited(_pump());
  }

  static AppLifecycleListener? _lifecycle;

  static Future<void> reload() async {
    await Outbox.reload();
    await _readAll();
  }

  static bool _watchedOn(TrackerId id) => _scrobblers.contains(id) && _live(id) && _enabled(id);

  static void _set(TrackerId id, TrackerState Function(TrackerState s) change) {
    final all = {...states.value};
    all[id] = change(all[id] ?? const TrackerState());
    states.value = all;
  }

  static bool _live(TrackerId id) {
    final s = states.value[id];
    return s != null && s.connected;
  }

  static bool _enabled(TrackerId id) => switch (id) {
    TrackerId.anilist => AppSettings.trackAniList.value,
    TrackerId.simkl => AppSettings.simklScrobble.value,
    TrackerId.trakt => AppSettings.traktScrobble.value,
  };

  static bool _listEnabled(TrackerId id) => switch (id) {
    TrackerId.simkl => AppSettings.simklList.value,
    TrackerId.trakt => AppSettings.traktList.value,
    _ => false,
  };

  static bool _historyEnabled(TrackerId id) => switch (id) {
    TrackerId.simkl => AppSettings.simklHistory.value,
    TrackerId.trakt => AppSettings.traktHistory.value,
    _ => false,
  };

  static const _scrobblers = [TrackerId.simkl, TrackerId.trakt];
  static List<TrackerId> get _scrobbling => [for (final id in _scrobblers) if (_live(id) && _enabled(id)) id];

  static void _queue(TrackerId id, String kind, String key, Map<String, dynamic> data, {DateTime? at}) {
    Outbox.put(OutboxItem(service: id, kind: kind, key: key, data: data, nextAt: at, waitingAuth: states.value[id]?.reconnect ?? false));
  }


  static void animeEpisodeFinished(Anime anime, int episode) {
    if (episode <= 0 || !_finished.add('${anime.id}:$episode')) return;
    if (!_live(TrackerId.anilist) || !_enabled(TrackerId.anilist)) return;
    _queue(TrackerId.anilist, 'anime', '${anime.id}', {'a': anime.id, 'e': episode, 't': anime.title});
    _counts();
    unawaited(_pump());
  }

  static void mangaChapterRead({required String mangaId, required String title, required double? chapter}) {
    final n = chapter == null || !chapter.isFinite ? 0 : chapter.floor();
    if (n <= 0 || mangaId.isEmpty || !_finished.add('manga:$mangaId:$n')) return;
    if (!_live(TrackerId.anilist) || !AppSettings.trackAniListManga.value) return;
    _queue(TrackerId.anilist, 'manga', 'manga:$mangaId', {'m': mangaId, 'c': n, 't': title});
    _counts();
    unawaited(_pump());
  }

  static const _mangaKey = 'trackers.anilist.manga';
  static Map<String, int>? _mangaIds;
  static final _mangaMisses = <String>{};

  static Future<int?> _aniListManga(TrackerToken t, String mangaId, String title) async {
    var known = _mangaIds;
    if (known == null) {
      known = <String, int>{};
      try {
        final p = await SharedPreferences.getInstance();
        final j = json.decode(p.getString(_mangaKey) ?? '{}') as Map<String, dynamic>;
        for (final e in j.entries) {
          if (e.value is num) known[e.key] = (e.value as num).toInt();
        }
      } catch (_) {}
      _mangaIds = known;
    }
    final have = known[mangaId];
    if (have != null) return have;
    if (_mangaMisses.contains(mangaId)) return null;
    final found = await AniListTracker.findManga(t, title);
    if (found == null) {
      _mangaMisses.add(mangaId);
      return null;
    }
    if (known.length >= 3000) known.remove(known.keys.first);
    known[mangaId] = found;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_mangaKey, json.encode(known));
    } catch (_) {}
    return found;
  }

  static void playback(Object owner, MediaRef? ref, {required bool playing, required Duration position, required Duration duration}) {
    final services = _scrobbling;
    if (services.isEmpty) return;
    if (ref == null || duration < const Duration(minutes: 5)) return;
    final pct = (position.inMilliseconds / duration.inMilliseconds * 100).clamp(0.0, 100.0);
    var s = _sessions[owner];
    if (s != null && s.ref.itemKey != ref.itemKey) {
      playerClosed(owner);
      s = null;
    }
    s ??= _sessions[owner] = _Session(ref, pct, duration, already: pct >= 10 && _toldLately(ref.itemKey));
    final now = DateTime.now();
    var seeked = false;
    final at = s.lastAt;
    if (at != null && s.lastPlaying && playing) {
      final expected = s.lastPos + now.difference(at);
      seeked = (position - expected).abs() >= const Duration(seconds: 30);
      final step = position - s.lastPos;
      if (!seeked && step > Duration.zero) s.played += step;
    }
    s
      ..lastPos = position
      ..lastAt = now
      ..lastPlaying = playing
      ..length = duration
      ..pct = pct
      ..furthest = max(s.furthest, pct);
    final session = s;
    if (!session.watch) return;
    if (!session.finishedQueued && session.counted) {
      session.finishedQueued = true;
      _remember(ref.itemKey, now);
      for (final id in services) {
        _queue(
          id,
          'watched',
          ref.itemKey,
          {'ref': ref.toJson(), 'at': _minute(now).toIso8601String()},
          at: now.add(_writeAheadDelay),
        );
      }
      _counts();
    }
    if (playing && !session.playingThere) {
      if (session.timer?.isActive ?? false) return;
      session.timer = Timer(const Duration(seconds: 2), () {
        session.playingThere = true;
        session.told = true;
        _scrobble('start', session);
      });
    } else if (!playing && session.playingThere) {
      if (session.timer?.isActive ?? false) return;
      session.timer = Timer(const Duration(seconds: 5), () {
        session.playingThere = false;
        _scrobble('pause', session);
      });
    } else if (playing && session.playingThere && seeked) {
      session.timer?.cancel();
      session.timer = Timer(const Duration(seconds: 2), () => _scrobble('start', session, only: TrackerId.trakt));
    } else if (!(playing && session.playingThere)) {
      session.timer?.cancel();
    }
  }

  static void playerClosed(Object owner) {
    final s = _sessions.remove(owner);
    if (s == null) return;
    s.timer?.cancel();
    if (!s.watch) return;
    if (s.finishedQueued || s.counted) {
      s.pct = max(max(s.pct, s.furthest), watchedPct + .5);
      _scrobble('stop', s, finished: true);
    } else if (s.told && s.playingThere && s.pct >= 1) {
      _scrobble('stop', s);
    }
  }

  static void _scrobble(String action, _Session s, {bool finished = false, TrackerId? only}) {
    for (final id in _scrobbling) {
      if (only == null || id == only) unawaited(_scrobbleOne(id, action, s, finished));
    }
  }

  static Future<void> _scrobbleOne(TrackerId id, String action, _Session s, bool finished) async {
    var pct = s.pct;
    if (!finished && pct >= watchedPct) pct = watchedPct - .1;
    if (action != 'start' && pct < 1) return;
    try {
      if (id == TrackerId.trakt) {
        final play = await TraktTracker.scrobble(action, s.ref, pct);
        if (play != null) unawaited(TraktTracker.rememberPlay(s.ref.key, play));
      } else {
        await SimklTracker.scrobble(action, s.ref, pct);
      }
      if (finished) {
        final w = Outbox.find(id, 'watched', s.ref.itemKey);
        if (w != null) Outbox.remove(w);
        _counts();
      }
      _set(id, (st) => st.copyWith(lastSync: DateTime.now(), clearNote: true, clearProblem: true));
    } on TrackerAuthException {
      Outbox.holdForAuth(id);
      _set(id, (st) => st.copyWith(reconnect: true));
    } on TrackerSkipException catch (e) {
      if (e.unmatched) {
        if (!finished) return;
        final w = Outbox.find(id, 'watched', s.ref.itemKey);
        if (w != null) Outbox.remove(w);
        _set(id, (st) => st.copyWith(unmatched: st.unmatched + 1));
        _counts();
        return;
      }
      _failed(id, '${s.ref.title}: ${e.message}', what: action);
      if (finished) _viaHistory(id, s);
    } on TrackerRetryException catch (e) {
      _failed(id, e.message, what: action);
      if (finished) _viaHistory(id, s);
    } catch (e) {
      _failed(id, "Couldn't reach ${id.label}", what: action, error: e);
      if (finished) _viaHistory(id, s);
    }
  }

  static void _viaHistory(TrackerId id, _Session s) {
    final w = Outbox.find(id, 'watched', s.ref.itemKey);
    if (w != null) {
      Outbox.now(w);
    } else {
      _queue(id, 'watched', s.ref.itemKey, {'ref': s.ref.toJson(), 'at': _minute(DateTime.now()).toIso8601String()});
    }
    _counts();
    unawaited(_pump());
  }

  static void _failed(TrackerId id, String problem, {required String what, Object? error}) {
    _set(id, (st) => st.copyWith(problem: problem));
    appLogger.w('Trackers: ${id.label} $what failed: $problem${error == null ? '' : ' (${error.runtimeType})'}');
  }

  static DateTime _minute(DateTime t) => DateTime.utc(t.toUtc().year, t.toUtc().month, t.toUtc().day, t.toUtc().hour, t.toUtc().minute);

  static bool _toldLately(String itemKey) {
    final at = _told[itemKey];
    return at != null && DateTime.now().millisecondsSinceEpoch - at < _toldFor.inMilliseconds;
  }

  static void _remember(String itemKey, DateTime at) {
    _told[itemKey] = at.millisecondsSinceEpoch;
    unawaited(_keepTold());
  }

  static void _forget(Iterable<String> itemKeys) {
    var changed = false;
    for (final k in itemKeys) {
      changed = _told.remove(k) != null || changed;
    }
    if (changed) unawaited(_keepTold());
  }

  static Future<void> _loadTold() async {
    try {
      final p = await SharedPreferences.getInstance();
      final j = json.decode(p.getString(_toldKey) ?? '{}') as Map<String, dynamic>;
      for (final e in j.entries) {
        if (e.value is num) _told.putIfAbsent(e.key, () => (e.value as num).toInt());
      }
    } catch (_) {}
  }

  static Future<void> _keepTold() async {
    final cutoff = DateTime.now().subtract(_toldFor).millisecondsSinceEpoch;
    _told.removeWhere((_, at) => at < cutoff);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_toldKey, json.encode(_told));
    } catch (_) {}
  }


  static bool markFilm(Media m, {required bool watched, int? runtime}) {
    if (!WatchProgress.markFilm(m, watched: watched, runtime: runtime)) return false;
    _marked(m, const [null], watched: watched);
    return true;
  }

  static List<EpisodeMark> markEpisodes(Media m, List<EpisodeMark> episodes, {required bool watched}) {
    final changed = WatchProgress.markEpisodes(m, episodes, watched: watched);
    if (changed.isNotEmpty) _marked(m, changed, watched: watched);
    return changed;
  }

  static void _marked(Media m, List<EpisodeMark?> episodes, {required bool watched}) {
    final at = _minute(DateTime.now()).toIso8601String();
    final kind = watched ? 'watched' : 'unwatched';
    final refs = [for (final e in episodes) ?MediaRef.playing(m, season: e?.season, episode: e?.number)];
    if (!watched) _forget([for (final r in refs) r.itemKey]);
    var queued = false;
    for (final id in _scrobbling) {
      if (refs.length == 1) {
        _queue(id, kind, refs.single.itemKey, {'ref': refs.single.toJson(), if (watched) 'at': at});
        queued = true;
        continue;
      }
      for (var i = 0; i < refs.length; i += 50) {
        final chunk = refs.skip(i).take(50).toList();
        _queue(id, kind, '${chunk.first.itemKey}..${chunk.last.itemKey}', {
          'refs': [for (final r in chunk) r.toJson()],
          if (watched) 'at': at,
        });
        queued = true;
      }
    }
    if (watched && m.anime && _live(TrackerId.anilist) && _enabled(TrackerId.anilist)) {
      final last = episodes.fold<int>(0, (n, e) => max(n, e?.number ?? 1));
      _queue(TrackerId.anilist, 'anime', '${m.id}', {'a': m.id, 'e': last, 't': m.title});
      queued = true;
    }
    if (!queued) return;
    _counts();
    unawaited(_pump());
  }

  static void myListToggle(Media m) {
    MyList.toggle(m);
    _listChanged(m, MyList.has(m));
  }

  static void myListRemove(Set<String> keys) {
    final gone = [for (final s in MyList.items.value) if (keys.contains(s.media.key)) s.media];
    MyList.removeAll(keys);
    for (final m in gone) {
      _listChanged(m, false);
    }
  }

  static void _listChanged(Media m, bool added) {
    if (!MediaRef.known(m)) return;
    var queued = false;
    for (final id in _scrobblers) {
      if (!_live(id) || !_listEnabled(id)) continue;
      _queue(id, added ? 'listAdd' : 'listRemove', m.key, {'ref': MediaRef.whole(m).toJson()});
      queued = true;
    }
    if (!queued) return;
    _counts();
    unawaited(_pump());
  }

  static void historyRemoved(Media m) {
    if (!MediaRef.known(m)) return;
    var queued = false;
    for (final id in _scrobblers) {
      if (!_live(id) || !_historyEnabled(id)) continue;
      _queue(id, 'historyRemove', m.key, {'ref': MediaRef.whole(m).toJson()});
      queued = true;
    }
    if (!queued) return;
    _counts();
    unawaited(_pump());
  }


  static Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (true) {
        final now = DateTime.now();
        final due = Outbox.items.where((i) => !i.waitingAuth && !i.nextAt.isAfter(now)).toList()
          ..sort((a, b) => a.nextAt.compareTo(b.nextAt));
        if (due.isEmpty) break;
        await _deliver(due.first);
      }
    } finally {
      _pumping = false;
      _counts();
      _schedule();
    }
  }

  static void _schedule() {
    _timer?.cancel();
    final waiting = Outbox.items.where((i) => !i.waitingAuth).map((i) => i.nextAt).toList()..sort();
    if (waiting.isEmpty) return;
    var d = waiting.first.difference(DateTime.now());
    if (d < Duration.zero) d = Duration.zero;
    _timer = Timer(d, () => unawaited(_pump()));
  }

  static Future<void> _deliver(OutboxItem item) async {
    final id = item.service;
    try {
      final ref = MediaRef.fromJson(item.data['ref']);
      final refs = [for (final r in (item.data['refs'] is List ? item.data['refs'] as List : [item.data['ref']])) ?MediaRef.fromJson(r)];
      final at = DateTime.tryParse('${item.data['at']}') ?? item.created;
      switch ((id, item.kind)) {
        case (TrackerId.anilist, 'anime'):
          final t = await TokenStore.read(id);
          if (t == null || (t.refresh == null && t.expiresWithin(Duration.zero))) throw const TrackerAuthException();
          await AniListTracker.applyEpisode(t, mediaId: _int(item.data['a']), episode: _int(item.data['e']), countRewatches: AppSettings.trackRewatches.value);
        case (TrackerId.anilist, 'manga'):
          final t = await TokenStore.read(id);
          if (t == null || (t.refresh == null && t.expiresWithin(Duration.zero))) throw const TrackerAuthException();
          final manga = await _aniListManga(t, '${item.data['m']}', '${item.data['t'] ?? ''}');
          if (manga == null) throw const TrackerSkipException('Not on AniList', unmatched: true);
          await AniListTracker.applyChapter(t, mediaId: manga, chapter: _int(item.data['c']));
        case (TrackerId.simkl, 'watched') when refs.isNotEmpty:
          await SimklTracker.addHistory(refs, at);
        case (TrackerId.simkl, 'unwatched') when refs.isNotEmpty:
          await SimklTracker.removeHistory(refs);
        case (TrackerId.trakt, 'unwatched') when refs.isNotEmpty:
          await TraktTracker.removeHistory(refs);
        case (TrackerId.simkl, 'listAdd') when ref != null:
          await SimklTracker.listAdd(ref);
        case (TrackerId.simkl, 'listRemove') when ref != null:
          await SimklTracker.listRemove(ref);
        case (TrackerId.simkl, 'historyRemove') when ref != null:
          await SimklTracker.historyRemove(ref);
        case (TrackerId.trakt, 'watched') when refs.isNotEmpty:
          await TraktTracker.addHistory(refs, at);
        case (TrackerId.trakt, 'listAdd') when ref != null:
          await TraktTracker.watchlist(ref, add: true);
        case (TrackerId.trakt, 'listRemove') when ref != null:
          await TraktTracker.watchlist(ref, add: false);
        case (TrackerId.trakt, 'historyRemove'):
          await TraktTracker.removePlays(item.key);
        case _:
          break;
      }
      Outbox.remove(item);
      _set(id, (s) => s.copyWith(lastSync: DateTime.now(), reconnect: false, clearNote: true, clearProblem: true));
    } on TrackerAuthException {
      Outbox.holdForAuth(id);
      _set(id, (s) => s.copyWith(reconnect: true, clearNote: true));
    } on TrackerRetryException catch (e) {
      Outbox.later(item, after: e.after);
      _set(id, (s) => s.copyWith(note: e.message));
    } on TrackerSkipException catch (e) {
      Outbox.remove(item);
      if (e.unmatched) {
        _set(id, (s) => s.copyWith(unmatched: s.unmatched + 1));
      } else {
        final title = MediaRef.fromJson(item.data['ref'])?.title ?? '';
        _failed(id, title.isEmpty ? e.message : '$title: ${e.message}', what: item.kind);
      }
    } catch (e) {
      Outbox.later(item);
      _set(id, (s) => s.copyWith(note: 'Offline'));
      appLogger.w('Trackers: ${id.label} ${item.kind} not sent yet (${e.runtimeType})');
    }
  }

  static int _int(Object? v) => (v as num).toInt();

  static void _counts() {
    final all = {...states.value};
    for (final id in TrackerId.values) {
      all[id] = (all[id] ?? const TrackerState()).copyWith(pending: Outbox.count(id));
    }
    states.value = all;
  }


  static Future<void> _open(Uri url) async {
    if (Platform.isLinux && Platform.environment.containsKey('APPIMAGE')) {
      final env = Map<String, String>.from(Platform.environment)
        ..remove('LD_LIBRARY_PATH')
        ..remove('LD_PRELOAD')
        ..remove('APPDIR')
        ..remove('APPIMAGE');
      try {
        await Process.start('xdg-open', [url.toString()], environment: env, mode: ProcessStartMode.detached);
        return;
      } catch (_) {
      }
    }
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw const LoopbackException("Couldn't open your browser");
    }
  }

  static Future<void> openPage(Uri url) => _open(url);

  static String get _anilistPasteClientId =>
      TrackerKeys.anilistPinClientId.isNotEmpty ? TrackerKeys.anilistPinClientId : TrackerKeys.anilistClientId;

  static String extractAniListToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final hashIdx = trimmed.indexOf('#');
    if (hashIdx >= 0) {
      final frag = Uri.splitQueryString(trimmed.substring(hashIdx + 1));
      final t = frag['access_token']?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    final qIdx = trimmed.indexOf('?');
    if (qIdx >= 0) {
      final query = Uri.splitQueryString(trimmed.substring(qIdx + 1));
      final t = query['access_token']?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    final match = RegExp(r'access_token=([^&\s]+)').firstMatch(trimmed);
    if (match != null) return Uri.decodeComponent(match.group(1)!).trim();
    return trimmed;
  }

  static Future<String> connectAniList() async {
    final cid = TrackerKeys.anilistClientId;
    final q = await LoopbackAuth.start('anilist', fragment: true, openBrowser: () => _open(AniListTracker.authorizeUrl(cid)));
    final token = q['access_token'];
    if (token == null || token.isEmpty) throw const LoopbackException("AniList didn't send a sign-in back");
    return _connected(TrackerId.anilist, await AniListTracker.finishSignIn(token, cid));
  }

  static Future<void> openAniListTokenPage() => _open(AniListTracker.authorizeUrl(_anilistPasteClientId));

  static Future<String> connectAniListToken(String raw) async {
    final cid = _anilistPasteClientId;
    final token = extractAniListToken(raw);
    if (token.isEmpty) throw const LoopbackException('Paste a valid AniList token first');
    return _connected(TrackerId.anilist, await AniListTracker.finishSignIn(token, cid));
  }


  static Future<String> connectSimkl({required void Function(DeviceCode code) onCode, required bool Function() cancelled}) async {
    final code = await SimklTracker.deviceCode();
    onCode(code);
    final t = await SimklTracker.waitForApproval(code, cancelled: cancelled);
    return _connected(TrackerId.simkl, t);
  }

  static Future<String> connectTrakt({required void Function(DeviceCode code) onCode, required bool Function() cancelled}) async {
    final code = await TraktTracker.deviceCode();
    onCode(code);
    final t = await TraktTracker.waitForApproval(code, cancelled: cancelled);
    return _connected(TrackerId.trakt, t);
  }

  static Future<String> _connected(TrackerId id, TrackerToken t) async {
    await TokenStore.write(id, t);
    Outbox.releaseAuth(id);
    _set(
      id,
      (s) => s.copyWith(
        connected: true,
        userName: t.userName,
        reconnect: false,
        clearNote: true,
        expiresSoon: id == TrackerId.anilist && t.expiresWithin(const Duration(days: 14)),
      ),
    );
    unawaited(_pump());
    unawaited(WatchedSync.pull(on: _watchedOn, only: id, force: true));
    return t.userName;
  }

  static void cancelSignIn() => LoopbackAuth.cancel();

  static Future<void> disconnect(TrackerId id) async {
    final t = await TokenStore.read(id);
    if (id == TrackerId.simkl && t != null) unawaited(SimklTracker.revoke(t));
    if (id == TrackerId.trakt && t != null) unawaited(TraktTracker.revoke(t));
    await TokenStore.delete(id);
    await LibraryImport.forget(id);
    await WatchedSync.forget(id);
    Outbox.removeService(id);
    if (_scrobblers.contains(id) && _scrobbling.where((x) => x != id).isEmpty) {
      for (final s in _sessions.values) {
        s.timer?.cancel();
      }
      _sessions.clear();
    }
    _set(id, (s) => TrackerState(configured: s.configured));
  }
}
