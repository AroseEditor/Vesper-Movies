import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import '../../core/logs/music_log.dart';
import '../../mpv/mpv.dart';

import '../../models/music/music_track.dart';
import '../../services/music/music_service.dart';
import '../app_settings.dart';
import '../playback/audio_focus.dart';
import 'music_downloads.dart';
import 'music_library.dart';
import 'yt_audio.dart';
import 'yt_music.dart';

enum LoopMode { off, all, one }

typedef MusicAddress = ({String url, String? userAgent});

class MusicPlayer extends ChangeNotifier {
  MusicPlayer._() {
    _made = true;
    _player.streams.playing.listen((v) {
      playing = v;
      notifyListeners();
    });
    _player.streams.buffering.listen((v) {
      buffering = v;
      notifyListeners();
    });
    _player.streams.position.listen((p) {
      position.value = p;
      if (_retries > 0 && p - _mendedAt > const Duration(seconds: 30)) _retries = 0;
      if (_started && p > const Duration(seconds: 15) && _aheadFor != _generation) {
        _aheadFor = _generation;
        _lookAhead();
      }
      if (MusicLog.enabled && !_logSound && p > const Duration(milliseconds: 400)) {
        _logSound = true;
        MusicLog.line('  sound   after ${_logClock.elapsedMilliseconds}ms');
      }
    });
    _player.streams.duration.listen((d) {
      if (d > Duration.zero) duration.value = d;
    });
    _player.streams.completed.listen((done) {
      if (!done) return;
      final at = position.value, len = duration.value;
      MusicLog.line('  ended   at ${fmtClock(at)} of ${fmtClock(len)}');
      if (_started && len > const Duration(seconds: 30) && len - at > const Duration(seconds: 12) && at < len * .9) {
        _trouble('it stopped at ${fmtClock(at)} of ${fmtClock(len)}', ended: true);
      } else {
        _onCompleted();
      }
    });
    _player.streams.error.listen((e) => _trouble('mpv: ${e.message}${e.cause == null ? '' : ' (${e.cause})'}'));
    _player.streams.fileLoaded.listen((_) {
      MusicLog.line('  loaded  after ${_logClock.elapsedMilliseconds}ms');
      _started = true;
      _failStreak = 0;
    });
    if (MusicLog.enabled) {
      MusicLog.line('──────── Vesper Movies started, music log on ────────');
      _player.streams.log.listen((l) {
        if (l.level.index <= PlayerLogLevel.warn.index || l.prefix == 'ffmpeg' || l.prefix == 'cplayer' || l.prefix.startsWith('stream')) {
          MusicLog.line('  mpv     ${l.level.name} [${l.prefix}] ${MusicLog.clip(l.text)}');
        }
      });
      _player.streams.fileLoadFailed.listen((_) => MusicLog.line('  ERROR   mpv could not load the address'));
    }
  }

  final _logClock = Stopwatch();
  bool _logSound = true;
  bool _logLevelSet = false;


  bool _started = false;

  int _retries = 0;

  Duration _mendedAt = Duration.zero;

  int _failStreak = 0;

  bool _userPaused = false;

  bool _stale = false;

  DateTime? _expires;
  DateTime _lastAsk = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _addressDead => _stale || (_expires != null && DateTime.now().isAfter(_expires!.subtract(const Duration(minutes: 1))));

  static DateTime? _expiryOf(String url) {
    final s = int.tryParse(Uri.tryParse(url)?.queryParameters['expire'] ?? '');
    return s == null ? null : DateTime.fromMillisecondsSinceEpoch(s * 1000);
  }

  static final instance = MusicPlayer._();
  static bool _made = false;

  static Future<void> stopIfAny() async {
    if (_made) await instance.stop();
  }

  final _player = Player.audio();
  final position = ValueNotifier(Duration.zero);
  final duration = ValueNotifier(Duration.zero);

  List<MusicTrack> queue = [];
  List<MusicTrack> _original = [];
  int index = -1;
  bool playing = false;
  bool buffering = false;
  bool resolving = false;
  bool shuffle = false;
  LoopMode repeat = LoopMode.off;
  double volume = 100;
  String? error;
  int _generation = 0;
  final _lyrics = <String, Future<LyricsData>>{};

  final autoIds = <String>{};
  bool _extending = false;

  MusicTrack? get current => index >= 0 && index < queue.length ? queue[index] : null;
  bool get hasNext => index < queue.length - 1 || repeat == LoopMode.all;
  List<MusicTrack> get upNext => index < 0 ? const [] : queue.sublist(index + 1);

  Future<LyricsData> lyricsFor(MusicTrack t) => _lyrics.putIfAbsent(t.id, () => MusicService.instance.fetchLyrics(t));

  Future<void> playQueue(List<MusicTrack> tracks, {int start = 0, bool shuffled = false, Duration? at}) async {
    if (tracks.isEmpty) return;
    _failStreak = 0;
    _ahead.clear();
    autoIds.clear();
    _original = [...tracks];
    queue = [...tracks];
    index = start.clamp(0, tracks.length - 1);
    shuffle = shuffled;
    if (shuffled) _shuffleRest(fromStart: true);
    await _playCurrent(resume: at != null && at > Duration.zero ? at : null);
  }

  Future<void> playNow(MusicTrack t) async {
    if (queue.isEmpty) return playQueue([t]);
    queue.insert(index + 1, t);
    _original.add(t);
    index++;
    _failStreak = 0;
    await _playCurrent();
  }

  void addNext(MusicTrack t) {
    if (queue.isEmpty) {
      playQueue([t]);
      return;
    }
    queue.insert(index + 1, t);
    _original.add(t);
    notifyListeners();
  }

  void addToQueue(MusicTrack t) {
    if (queue.isEmpty) {
      playQueue([t]);
      return;
    }
    queue.add(t);
    _original.add(t);
    notifyListeners();
  }

  void removeAt(int i) {
    if (i == index || i < 0 || i >= queue.length) return;
    final t = queue.removeAt(i);
    _original.remove(t);
    if (i < index) index--;
    notifyListeners();
  }

  void reorder(int from, int to) {
    if (from <= index || to <= index || to >= queue.length) return;
    queue.insert(to, queue.removeAt(from));
    notifyListeners();
  }

  Future<void> jumpTo(int i) async {
    if (i < 0 || i >= queue.length) return;
    index = i;
    _failStreak = 0;
    await _playCurrent();
  }

  Future<void> next({bool auto = false}) async {
    if (queue.isEmpty) return;
    if (!auto) _failStreak = 0;
    if (index < queue.length - 1) {
      index++;
    } else if (repeat == LoopMode.all) {
      index = 0;
    } else {
      return;
    }
    await _playCurrent();
  }

  Future<void> previous() async {
    if (position.value > const Duration(seconds: 3) || index <= 0) {
      await _player.seek(Duration.zero);
      return;
    }
    index--;
    _failStreak = 0;
    await _playCurrent();
  }

  Future<void> toggle() async {
    if (current == null) return;
    if (!playing) {
      AudioFocus.claim(this, pause);
      if (_addressDead && !resolving) {
        _retries = 0;
        return _playCurrent(resume: position.value, again: true);
      }
    }
    _userPaused = playing;
    await _player.playOrPause();
  }

  void pause() {
    _userPaused = true;
    _player.pause();
  }

  Future<void> seek(Duration d) async {
    await _player.seek(d);
  }

  Future<void> setVolume(double v) async {
    volume = v.clamp(0, 100);
    notifyListeners();
    await _player.setVolume(volume);
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    if (shuffle) {
      _shuffleRest();
    } else {
      final t = current;
      queue = [..._original];
      index = t == null ? -1 : queue.indexOf(t);
    }
    notifyListeners();
  }

  void cycleRepeat() {
    repeat = LoopMode.values[(repeat.index + 1) % LoopMode.values.length];
    notifyListeners();
  }

  Future<void> startRadio(MusicTrack t) async {
    await playQueue([t]);
    await _extend(force: true);
  }

  Future<void> playWatchPlaylist(String playlistId) async {
    try {
      final items = await YtMusic.instance.watchPlaylist(playlistId);
      final tracks = ytTracks(items);
      if (tracks.isNotEmpty) await playQueue(tracks);
    } catch (_) {}
  }

  Future<void> _extend({bool force = false}) async {
    final last = queue.isEmpty ? null : queue.last;
    if (last == null || _extending) return;
    if (!force && (!AppSettings.musicAutoplay.value || repeat != LoopMode.off || index < queue.length - 2)) return;
    _extending = true;
    try {
      final have = {for (final t in queue) t.id};
      final more = [for (final t in ytTracks(await YtMusic.instance.radio(last.id))) if (have.add(t.id)) t].take(25).toList();
      if (more.isEmpty || queue.isEmpty) return;
      queue.addAll(more);
      _original.addAll(more);
      autoIds.addAll(more.map((t) => t.id));
      notifyListeners();
    } catch (_) {
    } finally {
      _extending = false;
    }
  }

  Future<void> stop() async {
    _generation++;
    _ahead.clear();
    await _player.stop();
    queue = [];
    _original = [];
    autoIds.clear();
    index = -1;
    AudioFocus.release(this);
    notifyListeners();
  }

  void _shuffleRest({bool fromStart = false}) {
    if (fromStart) {
      queue = [...queue]..shuffle(math.Random());
      index = queue.isEmpty ? -1 : 0;
      return;
    }
    final t = current;
    final rest = [...queue]..remove(t);
    rest.shuffle(math.Random());
    queue = [?t, ...rest];
    index = t == null ? -1 : 0;
  }

  void _onCompleted() {
    if (resolving) return;
    if (repeat == LoopMode.one) {
      _player.seek(Duration.zero).then((_) => _player.play());
    } else if (hasNext) {
      next();
    } else if (AppSettings.musicAutoplay.value) {
      _extend(force: true).then((_) {
        if (index < queue.length - 1) next();
      });
    }
  }

  Future<MusicStreamResult?> _loggedLookup(MusicTrack t, {bool fresh = false}) => runZoned(
        () => MusicService.instance.getAudioStream(t, fresh: fresh),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, text) {
            MusicLog.line('  said    ${MusicLog.clip(text, 400)}');
            parent.print(zone, text);
          },
        ),
      );

  @visibleForTesting
  static Future<MusicAddress?> Function(MusicTrack t)? debugLookup;

  @visibleForTesting
  static int debugAsked = 0;

  @visibleForTesting
  static Future<MusicAddress?> Function(MusicTrack t, {required bool fresh})? debugOwnLookup;

  Future<MusicAddress?> _ask(MusicTrack t, {bool fresh = false}) async {
    debugAsked++;
    final hook = debugLookup;
    if (hook != null) return hook(t);
    final own = debugOwnLookup;
    try {
      if (own != null) {
        final r = await own(t, fresh: fresh);
        if (r != null) return r;
      } else {
        final r = await YtAudio.instance.find(t.id, fresh: fresh);
        if (r != null) {
          MusicLog.line('  own     ${r.client} itag ${r.itag} ${r.mimeType.split(';').first}');
          return (url: r.url, userAgent: r.userAgent);
        }
        MusicLog.line('  own     found nothing: asking the other lookup');
      }
    } on YtBotCheck catch (e) {
      MusicLog.line('  own     BOT CHECK: ${MusicLog.clip(e.reason, 200)}');
      rethrow;
    } catch (e) {
      MusicLog.line('  own     failed: ${MusicLog.clip('$e', 200)}');
    }
    if (own != null) return null;
    final r = await (MusicLog.enabled ? _loggedLookup(t, fresh: fresh) : MusicService.instance.getAudioStream(t, fresh: fresh));
    return r == null ? null : (url: r.url, userAgent: r.userAgent);
  }

  Future<MusicAddress?> _lookup(MusicTrack t, int gen, {bool fresh = false}) async {
    final ahead = _ahead.remove(t.id);
    if (ahead != null && !fresh) {
      final r = await ahead;
      final ends = r == null ? null : _expiryOf(r.url);
      if (r != null && (ends == null || DateTime.now().isBefore(ends.subtract(const Duration(minutes: 5))))) {
        MusicLog.line('  lookup  found while the song before played');
        return r;
      }
    }
    for (var attempt = 1; ; attempt++) {
      Object? failure;
      StackTrace? trace;
      try {
        final r = await _ask(t, fresh: fresh).timeout(const Duration(seconds: 20));
        if (r != null) return r;
        MusicLog.line('  lookup  try $attempt found nothing at ${_logClock.elapsedMilliseconds}ms');
      } on YtBotCheck {
        return null;
      } catch (e, st) {
        failure = e;
        trace = st;
        MusicLog.line('  lookup  try $attempt failed at ${_logClock.elapsedMilliseconds}ms: ${MusicLog.clip('$e', 300)}');
      }
      if (attempt == 2 || gen != _generation) {
        if (failure != null) Error.throwWithStackTrace(failure, trace!);
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (gen != _generation) {
        if (failure != null) Error.throwWithStackTrace(failure, trace!);
        return null;
      }
    }
  }

  final _ahead = <String, Future<MusicAddress?>>{};

  @visibleForTesting
  void debugLookAhead() => _lookAhead();

  int _aheadFor = -1;

  void _lookAhead() {
    if (index + 1 >= queue.length) return;
    final next = queue[index + 1];
    if (_ahead.containsKey(next.id)) return;
    _ahead
      ..clear()
      ..[next.id] = () async {
        for (var attempt = 1; attempt <= 2; attempt++) {
          try {
            final r = await _ask(next).timeout(const Duration(seconds: 20));
            if (r != null) return r;
          } on YtBotCheck {
            return null;
          } catch (_) {}
          if (attempt == 1) await Future<void>.delayed(const Duration(seconds: 2));
        }
        return null;
      }();
  }

  void _trouble(String why, {bool ended = false}) {
    final t = current;
    if (t == null) return;
    if (resolving) {
      if (_openCalled) _pendingTrouble = why;
      return;
    }
    MusicLog.line('  BROKE   ${t.id}: $why  (started=$_started tries=$_retries paused=$_userPaused)');
    if (_userPaused) {
      _stale = true;
      return;
    }
    YtAudio.instance.forget(t.id);
    if (_retries < (_started ? 2 : 1)) {
      _retries++;
      _mendedAt = position.value;
      unawaited(_playCurrent(resume: _started ? position.value : null, again: true));
    } else if (ended) {
      _onCompleted();
    } else {
      _giveUp(t, _generation);
    }
  }

  void _giveUp(MusicTrack t, int gen) {
    _failStreak++;
    if (_failStreak >= 3) {
      error = "The last $_failStreak songs wouldn't play. Check your connection, or try again in a few minutes.";
    } else {
      error = "Couldn't play ${t.title}";
      if (index < queue.length - 1) {
        unawaited(Future<void>.delayed(Duration(milliseconds: 800 * _failStreak), () {
          if (gen == _generation) next(auto: true);
        }));
      }
    }
    MusicLog.line('  GAVE UP ${t.id}  (in a row: $_failStreak${_failStreak >= 3 ? ', the queue stops here' : ''})');
    notifyListeners();
  }

  bool _openCalled = false;
  String? _pendingTrouble;

  Future<void> _playCurrent({Duration? resume, bool again = false}) async {
    final t = current;
    if (t == null) return;
    final gen = ++_generation;
    AudioFocus.claim(this, pause);
    error = null;
    resolving = true;
    _started = false;
    _stale = false;
    _userPaused = false;
    _openCalled = false;
    _pendingTrouble = null;
    if (!again) _retries = 0;
    if (resume == null) {
      position.value = Duration.zero;
      duration.value = Duration(seconds: t.durationSeconds);
    }
    notifyListeners();
    final sinceLast = DateTime.now().difference(_lastAsk);
    _lastAsk = DateTime.now();
    if (MusicLog.enabled) {
      _logClock
        ..reset()
        ..start();
      _logSound = true;
      MusicLog.line('${again ? 'AGAIN ' : 'PLAY  '}  ${t.id}  "${t.title}" by ${t.artist}  ${t.durationSeconds}s  (${index + 1} of ${queue.length})${resume == null ? '' : '  from ${fmtClock(resume)}'}');
      if (!_logLevelSet) {
        _logLevelSet = true;
        unawaited(_player.setLogLevel('info').catchError((Object _) {}));
      }
    }
    try {
      await _player.pause();
      if (sinceLast < const Duration(milliseconds: 700)) {
        await Future<void>.delayed(const Duration(milliseconds: 450));
        if (gen != _generation) return;
      }
      final localPath = (!again && debugLookup == null && debugOwnLookup == null)
          ? await MusicDownloads.localPathFor(t.id)
          : null;
      if (gen != _generation) return;
      if (localPath != null) {
        _expires = null;
        _openCalled = true;
        MusicLog.line('  offline $localPath');
        await _player.open(Media(localPath, start: resume));
        if (gen == _generation && !again) {
          MusicLibrary.recordPlay(t);
          unawaited(_extend());
        }
        return;
      }
      final stream = await _lookup(t, gen, fresh: again);
      if (gen != _generation) {
        MusicLog.line('  dropped ${t.id}: another song was picked while this one was looked up');
        return;
      }
      final url = stream?.url ?? t.previewUrl;
      if (MusicLog.enabled) {
        MusicLog.line('  lookup  ${_logClock.elapsedMilliseconds}ms  ${stream == null ? 'NOTHING came back' : MusicLog.url(stream.url)}');
        if (stream == null) MusicLog.line('  preview ${MusicLog.url(t.previewUrl)}');
        if (stream?.userAgent != null) MusicLog.line('  agent   ${MusicLog.clip(stream?.userAgent, 120)}');
      }
      if (url == null || url.isEmpty) throw StateError('No stream for ${t.title}');
      final ua = stream?.userAgent;
      _expires = _expiryOf(url);
      _openCalled = true;
      await _player.open(Media(url, headers: ua == null ? null : {'User-Agent': ua}, start: resume));
      if (MusicLog.enabled) {
        MusicLog.line('  opened  ${_logClock.elapsedMilliseconds}ms');
        _logSound = false;
        unawaited(Future.delayed(const Duration(seconds: 10), () {
          if (gen == _generation && !_logSound) {
            MusicLog.line('  SILENT  ${t.id} ten seconds after opening: playing=$playing buffering=$buffering at ${fmtClock(position.value)}');
          }
        }));
      }
      if (gen == _generation && !again) {
        MusicLibrary.recordPlay(t);
        unawaited(_extend());
      }
    } catch (e, st) {
      if (MusicLog.enabled) {
        MusicLog.line('  FAILED  ${t.id} after ${_logClock.elapsedMilliseconds}ms: ${MusicLog.clip('$e', 400)}');
        for (final l in '$st'.split('\n').take(8)) {
          if (l.trim().isNotEmpty) MusicLog.line('          $l');
        }
      }
      if (gen != _generation) return;
      _pendingTrouble = null;
      _giveUp(t, gen);
    } finally {
      if (gen == _generation) {
        resolving = false;
        notifyListeners();
        final broke = _pendingTrouble;
        _pendingTrouble = null;
        if (broke != null) _trouble(broke);
      }
    }
  }
}

String fmtClock(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final ss = sec.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}
