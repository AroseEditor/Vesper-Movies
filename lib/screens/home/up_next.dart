import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/anime/anilist.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../player/player_episodes.dart';
import '../player/player_page.dart' show PlayerEpisode;

abstract final class UpNext {
  static const window = Duration(days: 90);

  static const recheck = Duration(days: 3);
  static const overRecheck = Duration(days: 30);

  static const retry = Duration(minutes: 10);

  static const _key = 'watch.upNext';

  static final answered = ValueNotifier<int>(0);

  static final _answers = <String, _Answer>{};
  static SharedPreferences? _prefs;
  static Future<void>? _loading;

  static Future<void> initialize() => _loading ??= () async {
    final p = _prefs = await SharedPreferences.getInstance();
    try {
      final raw = p.getString(_key);
      if (raw == null) return;
      (json.decode(raw) as Map).forEach((k, v) {
        final a = _Answer.fromJson(v as Map);
        if (a != null) _answers['$k'] = a;
      });
      answered.value++;
    } catch (_) {}
  }();

  static Future<void> reload() async {
    _answers.clear();
    _loading = null;
    await initialize();
    answered.value++;
  }

  static bool couldHaveNext(WatchEntry e, [DateTime? now]) =>
      e.season != null && e.episode != null && e.media.isTv && e.finished && !e.hidden && (now ?? DateTime.now()).difference(e.updated) < window;

  static PlayerEpisode? of(WatchEntry e) {
    final now = DateTime.now();
    if (!couldHaveNext(e, now)) return null;
    final a = _answers[e.media.key];
    if (a == null || a.after != _item(e) || a.next == null) return null;
    final out = a.out;
    return out == null || !out.isAfter(now) ? a.next : null;
  }

  static bool asking(WatchEntry e) => _queue.contains(e.media.key) || _inFlight?.$1 == e.media.key;

  static void lookUp(List<WatchEntry> entries) {
    final loaded = _prefs != null;
    if (!loaded) {
      initialize().then((_) => lookUp(WatchProgress.entries.value), onError: (Object _) {});
      return;
    }
    final now = DateTime.now();
    _queue
      ..clear()
      ..addAll([
        for (final e in entries)
          if (_needs(e, now)) e.media.key,
      ]);
    _run();
  }

  static String _item(WatchEntry e) => WatchProgress.itemKey(season: e.season, episode: e.episode);

  static bool _needs(WatchEntry e, DateTime now) {
    if (!couldHaveNext(e, now)) return false;
    final key = e.media.key, item = _item(e);
    if (_inFlight == (key, item)) return false;
    final failed = _failed[key];
    if (failed != null && failed.$1 == item && now.difference(failed.$2) < retry) return false;
    final a = _answers[key];
    return a == null || a.after != item || !a.fresh(now);
  }

  static final _queue = <String>[];

  static (String, String)? _inFlight;

  static final _failed = <String, (String, DateTime)>{};

  static final _stores = <String, (EpisodeStore, DateTime)>{};
  static const _storeLife = Duration(hours: 6);

  static int _round = 0;
  static bool _busy = false;

  static Future<void> _run() async {
    if (_busy) return;
    _busy = true;
    final round = _round;
    try {
      while (_queue.isNotEmpty && round == _round) {
        final key = _queue.removeAt(0);
        final e = WatchProgress.entries.value.where((x) => x.media.key == key).firstOrNull;
        final now = DateTime.now();
        if (e == null || !_needs(e, now)) continue;
        final item = _item(e);
        _inFlight = (key, item);
        try {
          final a = await _ask(e, now);
          if (round != _round) return;
          _answers[key] = a;
          _failed.remove(key);
          _save();
        } catch (_) {
          if (round != _round) return;
          _failed[key] = (item, DateTime.now());
        } finally {
          if (round == _round) _inFlight = null;
        }
        answered.value++;
      }
    } finally {
      if (round == _round) _busy = false;
    }
  }

  static Future<_Answer> _ask(WatchEntry e, DateTime now) async {
    final key = e.media.key;
    final kept = _stores[key];
    Anime? anime;
    final EpisodeStore store;
    if (kept != null && now.difference(kept.$2) < _storeLife) {
      store = kept.$1;
      if (store is AnimeEpisodeStore) anime = store.anime;
    } else {
      if (e.media.anime) anime = await AniList.details(e.media.id);
      store = anime != null ? AnimeEpisodeStore(anime) : EpisodeStore(e.media);
      _stores[key] = (store, now);
    }
    final next = await store.after(PlayerEpisode(season: e.season!, number: e.episode!));
    return _Answer(
      after: _item(e),
      asked: now,
      next: next?.toPlayer(),
      out: next != null && next.upcoming ? next.aired : null,
      over: next == null && await _over(e.media, anime),
    );
  }

  static Future<bool> _over(Media m, Anime? anime) async {
    if (anime != null) return anime.status == 'FINISHED' || anime.status == 'CANCELLED';
    try {
      final status = (await HomeFeed.instance.details(m)).status?.toLowerCase() ?? '';
      return status == 'ended' || status == 'canceled' || status == 'cancelled';
    } catch (_) {
      return false;
    }
  }

  static void _save() {
    final keys = {for (final e in WatchProgress.entries.value) e.media.key};
    _answers.removeWhere((k, _) => !keys.contains(k));
    _stores.removeWhere((k, _) => !keys.contains(k));
    _prefs?.setString(_key, json.encode({for (final MapEntry(:key, :value) in _answers.entries) key: value.toJson()}));
  }

  @visibleForTesting
  static void debugReset() {
    _round++;
    _busy = false;
    _queue.clear();
    _inFlight = null;
    _failed.clear();
    _stores.clear();
    _answers.clear();
    _prefs?.remove(_key);
  }
}

class _Answer {
  const _Answer({required this.after, required this.asked, this.next, this.out, this.over = false});

  final String after;
  final DateTime asked;

  final PlayerEpisode? next;

  final DateTime? out;

  final bool over;

  bool fresh(DateTime now) {
    final age = now.difference(asked);
    if (next == null) return age < (over ? UpNext.overRecheck : UpNext.recheck);
    final due = out;
    return due == null || (now.isBefore(due) && age < UpNext.recheck);
  }

  Map<String, dynamic> toJson() => {
    'a': after,
    't': asked.millisecondsSinceEpoch,
    if (next case final n?) 'n': {'s': n.season, 'e': n.number, 'name': ?n.name, 'r': ?n.runtime},
    if (out case final o?) 'o': o.millisecondsSinceEpoch,
    if (over) 'x': true,
  };

  static _Answer? fromJson(Map j) {
    try {
      final n = j['n'] as Map?;
      return _Answer(
        after: j['a'] as String,
        asked: DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
        next: n == null ? null : PlayerEpisode(season: n['s'] as int, number: n['e'] as int, name: n['name'] as String?, runtime: n['r'] as int?),
        out: j['o'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['o'] as int),
        over: j['x'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}
