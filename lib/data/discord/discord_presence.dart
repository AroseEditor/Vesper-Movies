import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../app_settings.dart';
import '../audiobooks/audiobook_player.dart';
import '../music/music_player.dart';
import '../playback/audio_focus.dart';
import 'discord_activity.dart';
import 'discord_ipc.dart';
import 'discord_status.dart';

typedef DiscordConnect = Future<DiscordRpc?> Function();

class DiscordPresence {
  DiscordPresence({
    required this.snapshot,
    required this.changes,
    required this.on,
    required this.titles,
    DiscordConnect? connect,
    DateTime Function()? now,
    ValueNotifier<bool>? linked,
    this.gap = const Duration(seconds: 4),
    this.retry = const Duration(seconds: 15),
    this.tick = const Duration(seconds: 10),
    this.settle = const Duration(milliseconds: 300),
  })  : _connect = connect ?? (() => DiscordRpc.connect(VesperDiscord.clientId)),
        _now = now ?? (() => clock.now()),
        linked = linked ?? ValueNotifier<bool>(false);

  final PresenceSnapshot Function() snapshot;
  final Listenable changes;
  final ValueListenable<bool> on;
  final ValueListenable<bool> titles;
  final ValueNotifier<bool> linked;
  final Duration gap;
  final Duration retry;
  final Duration tick;
  final Duration settle;

  final DiscordConnect _connect;
  final DateTime Function() _now;

  DiscordRpc? _rpc;
  bool _started = false;
  bool _connecting = false;
  bool _busy = false;

  bool _basic = false;

  Map<String, dynamic>? _want;
  Map<String, dynamic>? _sent;
  DateTime _lastSend = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _settleTimer, _gapTimer, _retryTimer, _tickTimer;

  Map<String, dynamic>? get shown => _sent;

  void start() {
    if (_started) return;
    _started = true;
    changes.addListener(_changed);
    on.addListener(_changed);
    titles.addListener(_changed);
    _tickTimer = Timer.periodic(tick, (_) => _recompute());
    _recompute();
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    changes.removeListener(_changed);
    on.removeListener(_changed);
    titles.removeListener(_changed);
    for (final t in [_settleTimer, _gapTimer, _retryTimer, _tickTimer]) {
      t?.cancel();
    }
    final rpc = _rpc;
    _rpc = null;
    linked.value = false;
    if (rpc == null) return;
    try {
      if (_sent != null && rpc.isOpen) await rpc.setActivity(null);
    } catch (_) {}
    _sent = null;
    await rpc.close();
  }

  void _changed() {
    _settleTimer?.cancel();
    _settleTimer = Timer(settle, _recompute);
  }

  void _recompute() {
    if (!_started) return;
    Map<String, dynamic>? want;
    if (on.value) {
      try {
        want = discordActivity(snapshot(), titles: titles.value, now: _now());
      } catch (_) {
        want = null;
      }
    }
    _want = want;
    _pump();
  }

  void _pump() {
    if (!_started || _busy) return;
    final rpc = _rpc;
    if (rpc == null || !rpc.isOpen) {
      if (rpc != null) _lost();
      if (on.value) _connectSoon();
      return;
    }
    if (!on.value) {
      _busy = true;
      unawaited(() async {
        try {
          if (_sent != null) await rpc.setActivity(null);
        } catch (_) {}
        await rpc.close();
        _rpc = null;
        _sent = null;
        linked.value = false;
        _busy = false;
      }());
      return;
    }
    final want = _want;
    if (sameDiscordActivity(want, _sent)) return;
    final wait = _lastSend.add(gap).difference(_now());
    if (wait > Duration.zero) {
      _gapTimer?.cancel();
      _gapTimer = Timer(wait, _pump);
      return;
    }
    _busy = true;
    unawaited(_send(rpc, want));
  }

  Future<void> _send(DiscordRpc rpc, Map<String, dynamic>? want) async {
    try {
      await rpc.setActivity(want == null ? null : (_basic ? basicDiscordActivity(want) : want));
      _sent = want;
    } on DiscordRefused {
      if (!_basic && want != null) {
        _basic = true;
        try {
          await rpc.setActivity(basicDiscordActivity(want));
        } catch (_) {}
      }
      _sent = want;
    } catch (_) {
      _lost();
    } finally {
      _lastSend = _now();
      _busy = false;
    }
    _pump();
  }

  void _lost() {
    final rpc = _rpc;
    _rpc = null;
    _sent = null;
    linked.value = false;
    if (rpc != null) unawaited(rpc.close());
  }

  void _connectSoon() {
    if (!_started || _connecting || (_retryTimer?.isActive ?? false)) return;
    _connecting = true;
    unawaited(_tryConnect());
  }

  Future<void> _tryConnect() async {
    DiscordRpc? rpc;
    try {
      rpc = await _connect();
    } catch (_) {}
    _connecting = false;
    if (!_started || !on.value) {
      await rpc?.close();
      return;
    }
    if (rpc == null) {
      _retryTimer = Timer(retry, _pump);
      return;
    }
    _rpc = rpc;
    _sent = null;
    linked.value = true;
    _pump();
  }

  static DiscordPresence? _app;

  static final connected = ValueNotifier<bool>(false);

  static void startForApp() {
    if (!DiscordStatus.here || _app != null) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    final inputs = _AppInputs();
    _app = DiscordPresence(
      snapshot: inputs.read,
      changes: inputs.changes,
      on: AppSettings.discord,
      titles: AppSettings.discordTitles,
      linked: connected,
    )..start();
  }
}

bool sameDiscordActivity(Map<String, dynamic>? a, Map<String, dynamic>? b, {int slackMs = 3000}) {
  if (a == null || b == null) return a == null && b == null;
  final ta = a['timestamps'], tb = b['timestamps'];
  final ra = Map<String, dynamic>.of(a)..remove('timestamps');
  final rb = Map<String, dynamic>.of(b)..remove('timestamps');
  if (jsonEncode(ra) != jsonEncode(rb)) return false;
  if (ta is! Map || tb is! Map) return ta == null && tb == null;
  for (final k in const ['start', 'end']) {
    final x = ta[k], y = tb[k];
    if ((x == null) != (y == null)) return false;
    if (x is num && y is num && (x - y).abs() > slackMs) return false;
  }
  return true;
}

class _AppInputs {
  final _started = clock.now();
  final _music = MusicPlayer.instance;
  final _books = AudiobookPlayer.instance;

  late final Listenable changes = Listenable.merge([
    DiscordStatus.changes,
    _music,
    _books,
    AudioFocus.owner,
  ]);

  Object? _songKey, _bookKey;
  DateTime? _songPaused, _bookPaused;

  PresenceSnapshot read() {
    final now = clock.now();
    final owner = AudioFocus.owner.value;
    final song = identical(owner, _books) ? null : _song(now);
    final book = identical(owner, _music) ? null : _book(now);
    return PresenceSnapshot(
      started: _started,
      section: DiscordStatus.section.value,
      inSettings: DiscordStatus.inSettings.value,
      video: DiscordStatus.video.value,
      channel: DiscordStatus.channel.value,
      reading: DiscordStatus.reading.value,
      song: song,
      book: book,
    );
  }

  NowSong? _song(DateTime now) {
    final t = _music.current;
    if (t == null) {
      _songKey = null;
      return null;
    }
    final paused = !_music.playing && !_music.buffering && !_music.resolving;
    final key = '${t.id}#${_music.index}';
    if (key != _songKey) {
      _songKey = key;
      _songPaused = null;
    }
    if (!paused) {
      _songPaused = null;
    } else {
      _songPaused ??= now;
    }
    return NowSong(
      title: t.title,
      artist: t.artist,
      album: t.album,
      image: discordImage(t.coverUrl),
      position: _music.position.value,
      duration: _music.duration.value,
      paused: paused,
      pausedAt: _songPaused,
      at: now,
    );
  }

  NowBook? _book(DateTime now) {
    final b = _books.book;
    if (b == null) {
      _bookKey = null;
      return null;
    }
    final paused = !_books.playing && !_books.buffering && !_books.loading;
    final key = '${b.uuid}#${_books.chapter}';
    if (key != _bookKey) {
      _bookKey = key;
      _bookPaused = null;
    }
    if (!paused) {
      _bookPaused = null;
    } else {
      _bookPaused ??= now;
    }
    return NowBook(
      title: b.title,
      author: b.author,
      image: discordImage(b.coverImage),
      chapter: _books.chapter,
      chapters: _books.chapters.length,
      chapterTitle: _books.currentChapter?.title,
      position: _books.position.value,
      duration: _books.duration.value,
      paused: paused,
      pausedAt: _bookPaused,
      at: now,
    );
  }
}
