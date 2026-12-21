
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/platform/platform_detector.dart';
import '../../core/platform/tizen_tv.dart';
import '../../models/music/music_track.dart';
import '../audiobooks/audiobook_player.dart';
import '../music/music_library.dart';
import '../music/music_player.dart';
import '../music/yt_music.dart' show sizedArt;
import '../radio/radio_library.dart';
import '../radio/radio_player.dart';
import 'audio_focus.dart';

abstract final class NowPlaying {
  static const _channel = MethodChannel('vyse/now_playing');

  static bool get supported =>
      !kIsWeb &&
      !LinuxTv.isTv &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.windows) &&
      !PlatformDetector.isTV();

  static bool _started = false;

  static void start() {
    if (_started || !supported) return;
    _started = true;
    _channel.setMethodCallHandler(_command);
    AudioFocus.owner.addListener(_ownerChanged);
    MusicLibrary.likesListenable.addListener(_schedule);
    RadioLibrary.favorites.addListener(_schedule);
    _ownerChanged();
  }

  static MusicPlayer? _music;
  static AudiobookPlayer? _book;
  static RadioPlayer? _radio;

  static void _ownerChanged() {
    final o = AudioFocus.owner.value;
    if (o is MusicPlayer && !identical(o, _music)) {
      _music = o
        ..addListener(_schedule)
        ..duration.addListener(_schedule)
        ..position.addListener(_moved);
    }
    if (o is AudiobookPlayer && !identical(o, _book)) {
      _book = o
        ..addListener(_schedule)
        ..duration.addListener(_schedule)
        ..position.addListener(_moved);
    }
    if (o is RadioPlayer && !identical(o, _radio)) {
      _radio = o..addListener(_schedule);
    }
    _schedule();
  }

  static Object? get _shown {
    final o = AudioFocus.owner.value;
    if (o is MusicPlayer && o.current != null) return o;
    if (o is AudiobookPlayer && o.book != null) return o;
    if (o is RadioPlayer && o.current != null) return o;
    return null;
  }


  static bool _queued = false;
  static bool _cleared = true;
  static int? _itemsSent;
  static final _sinceSent = Stopwatch();
  static int _sentAt = 0;
  static bool _sentPlaying = false;
  static double _sentSpeed = 1;

  static void _schedule() {
    if (_queued) return;
    _queued = true;
    scheduleMicrotask(() {
      _queued = false;
      unawaited(_send());
    });
  }

  static void _moved() {
    final s = _shown;
    if (s == null || _cleared) return;
    final at = s is MusicPlayer ? s.position.value : (s as AudiobookPlayer).position.value;
    final expected = _sentAt + (_sentPlaying ? (_sinceSent.elapsedMilliseconds * _sentSpeed).round() : 0);
    if ((at.inMilliseconds - expected).abs() > (_sentPlaying ? 2000 : 900)) _schedule();
  }

  static Future<void> _send() async {
    final s = _shown;
    if (s == null) {
      if (_cleared) return;
      _cleared = true;
      _itemsSent = null;
      await _quiet(() => _channel.invokeMethod<void>('clear'));
      return;
    }
    final Map<String, Object?> state;
    final int key;
    if (s is MusicPlayer) {
      key = _itemsKey(['m', for (final t in s.queue) t.id]);
      state = _musicState(s, withItems: key != _itemsSent);
    } else if (s is AudiobookPlayer) {
      key = _itemsKey(['b', s.book?.uuid, s.chapters.length]);
      state = _bookState(s, withItems: key != _itemsSent);
    } else {
      final r = s as RadioPlayer;
      key = _itemsKey(['r', r.current?.id, r.liveTrack]);
      state = _radioState(r, withItems: key != _itemsSent);
    }
    _itemsSent = key;
    _cleared = false;
    _sentAt = state['positionMs'] as int;
    _sentPlaying = state['playing'] == true && state['buffering'] != true;
    _sentSpeed = (state['speed'] as num).toDouble();
    _sinceSent
      ..reset()
      ..start();
    await _quiet(() => _channel.invokeMethod<void>('update', state));
  }

  static int _itemsKey(List<Object?> parts) => Object.hashAll(parts);

  static int _clampMs(int posMs, int durMs) => durMs > 0 ? posMs.clamp(0, durMs) : (posMs < 0 ? 0 : posMs);

  static Map<String, Object?> _musicState(MusicPlayer m, {required bool withItems}) {
    final t = m.current!;
    final durMs = m.duration.value.inMilliseconds;
    return {
      'kind': 'music',
      if (withItems) 'items': [for (final q in m.queue) _song(q)],
      'index': m.index,
      'playing': m.playing || m.resolving,
      'buffering': m.buffering || m.resolving,
      'positionMs': _clampMs(m.position.value.inMilliseconds, durMs),
      'durationMs': durMs,
      'speed': 1.0,
      'canNext': m.hasNext,
      'canPrevious': true,
      'liked': MusicLibrary.isLiked(t.id),
      'repeat': switch (m.repeat) {
        LoopMode.off => 0,
        LoopMode.one => 1,
        LoopMode.all => 2,
      },
      'shuffle': m.shuffle,
      if (m.error != null) 'error': m.error,
    };
  }

  static Map<String, Object?> _song(MusicTrack t) => {
    'id': t.id,
    'title': t.title,
    'artist': t.artist,
    'album': t.album,
    'art': sizedArt(t.coverUrl, 512),
    'durationMs': t.durationSeconds * 1000,
  };

  static Map<String, Object?> _bookState(AudiobookPlayer p, {required bool withItems}) {
    final b = p.book!;
    final durMs = p.duration.value.inMilliseconds;
    return {
      'kind': 'book',
      if (withItems)
        'items': [
          for (var i = 0; i < p.chapters.length; i++)
            {
              'id': '${b.uuid}/$i',
              'title': b.title,
              'artist': p.chapters[i].title,
              'album': b.author ?? '',
              'art': b.coverImage,
              'durationMs': 0,
            },
        ],
      'index': p.chapter,
      'playing': p.playing || p.loading,
      'buffering': p.buffering || p.loading,
      'positionMs': _clampMs(p.position.value.inMilliseconds, durMs),
      'durationMs': durMs,
      'speed': p.speed,
      'canNext': p.hasNext,
      'canPrevious': true,
      'repeat': 0,
      'shuffle': false,
      if (p.error != null) 'error': p.error,
    };
  }

  static Map<String, Object?> _radioState(RadioPlayer r, {required bool withItems}) {
    final st = r.current!;
    final artist = r.liveTrack?.trim().isNotEmpty == true ? r.liveTrack!.trim() : st.subtitle;
    return {
      'kind': 'music',
      if (withItems)
        'items': [
          {
            'id': st.id,
            'title': st.name,
            'artist': artist,
            'album': 'Live Radio',
            'art': st.displayArt,
            'durationMs': 0,
          },
        ],
      'index': 0,
      'playing': r.playing || r.loading,
      'buffering': r.buffering || r.loading,
      'positionMs': 0,
      'durationMs': 0,
      'speed': 1.0,
      'canNext': r.hasNext,
      'canPrevious': r.hasPrev,
      'liked': RadioLibrary.isFavorite(st.id),
      'repeat': 0,
      'shuffle': false,
      if (r.error != null) 'error': r.error,
    };
  }


  static bool _pausedForFocus = false;

  static Future<Object?> _command(MethodCall call) async {
    final s = _shown;
    final music = s is MusicPlayer ? s : null;
    final book = s is AudiobookPlayer ? s : null;
    final radio = s is RadioPlayer ? s : null;
    final arg = call.arguments;
    switch (call.method) {
      case 'play':
        _pausedForFocus = false;
        if (music != null && !music.playing) _go(music.toggle());
        if (book != null && !book.playing) _go(book.toggle());
        if (radio != null && !radio.playing) _go(radio.toggle());
      case 'pause':
        _pausedForFocus = false;
        _pause(music, book, radio);
      case 'toggle':
        _pausedForFocus = false;
        _go(music?.toggle() ?? book?.toggle() ?? radio?.toggle());
      case 'skipTo':
        if (arg is int) _go(music?.jumpTo(arg) ?? book?.jumpToChapter(arg));
      case 'next':
        _go(music?.next() ?? book?.nextChapter() ?? radio?.next());
      case 'previous':
        _go(music?.previous() ?? book?.previousChapter() ?? radio?.previous());
      case 'seek':
        if (arg is num) _go(music?.seek(Duration(milliseconds: arg.toInt())) ?? book?.seek(Duration(milliseconds: arg.toInt())));
      case 'seekBy':
        if (arg is num) {
          if (book != null) _go(book.skip(arg.toInt()));
          if (music != null) _go(music.seek(music.position.value + Duration(seconds: arg.toInt())));
        }
      case 'like':
        final t = music?.current;
        if (t != null) MusicLibrary.setLiked(t, !MusicLibrary.isLiked(t.id));
        final st = radio?.current;
        if (st != null) unawaited(RadioLibrary.toggleFavorite(st));
      case 'repeat':
        if (music != null && arg is int) {
          final want = switch (arg) {
            1 => LoopMode.one,
            2 => LoopMode.all,
            _ => LoopMode.off,
          };
          for (var i = 0; i < LoopMode.values.length && music.repeat != want; i++) {
            music.cycleRepeat();
          }
        }
      case 'shuffle':
        if (music != null && arg is bool && music.shuffle != arg) music.toggleShuffle();
      case 'speed':
        if (book != null && arg is num) _go(book.setSpeed(arg.toDouble()));
      case 'noisy':
        _pausedForFocus = false;
        _pause(music, book, radio);
      case 'focus':
        _focus('$arg', music, book, radio);
    }
    _schedule();
    return null;
  }

  static void _go(Future<void>? action) {
    if (action != null) unawaited(action.catchError((Object _) {}));
  }

  static void _pause(MusicPlayer? music, AudiobookPlayer? book, RadioPlayer? radio) {
    if (music != null && (music.playing || music.resolving)) music.pause();
    if (book != null && (book.playing || book.loading)) book.pause();
    if (radio != null && (radio.playing || radio.loading)) radio.pause();
  }

  static void _focus(String what, MusicPlayer? music, AudiobookPlayer? book, RadioPlayer? radio) {
    final playing =
        (music != null && (music.playing || music.resolving)) ||
        (book != null && (book.playing || book.loading)) ||
        (radio != null && (radio.playing || radio.loading));
    switch (what) {
      case 'loss':
        _pausedForFocus = false;
        _pause(music, book, radio);
      case 'transient':
        if (!playing) return;
        _pausedForFocus = true;
        _pause(music, book, radio);
      case 'gain':
        if (!_pausedForFocus) return;
        _pausedForFocus = false;
        if (music != null && !music.playing) _go(music.toggle());
        if (book != null && !book.playing) _go(book.toggle());
        if (radio != null && !radio.playing) _go(radio.toggle());
    }
  }

  static Future<void> _quiet(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
    }
  }

  @visibleForTesting
  static void debugReset() {
    if (_started) {
      AudioFocus.owner.removeListener(_ownerChanged);
      MusicLibrary.likesListenable.removeListener(_schedule);
      RadioLibrary.favorites.removeListener(_schedule);
    }
    for (final p in [?_music]) {
      p
        ..removeListener(_schedule)
        ..duration.removeListener(_schedule)
        ..position.removeListener(_moved);
    }
    for (final p in [?_book]) {
      p
        ..removeListener(_schedule)
        ..duration.removeListener(_schedule)
        ..position.removeListener(_moved);
    }
    for (final p in [?_radio]) {
      p.removeListener(_schedule);
    }
    _started = false;
    _music = null;
    _book = null;
    _radio = null;
    _queued = false;
    _cleared = true;
    _itemsSent = null;
    _pausedForFocus = false;
  }
}
