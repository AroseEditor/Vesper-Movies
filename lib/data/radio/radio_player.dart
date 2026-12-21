import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/radio/radio_station.dart';
import '../../mpv/mpv.dart';
import '../playback/audio_focus.dart';
import 'radio_library.dart';
import 'radio_service.dart';

class RadioPlayer extends ChangeNotifier {
  RadioPlayer._() {
    _created = this;
    _player.streams.playing.listen((v) {
      if (_parked) return;
      playing = v;
      if (v) {
        error = null;
        _startMetadataPoll();
      } else {
        _metaTimer?.cancel();
      }
      notifyListeners();
    });
    _player.streams.buffering.listen((v) {
      if (_parked) return;
      buffering = v;
      notifyListeners();
    });
    _player.streams.error.listen((e) {
      if (_parked || current == null) return;
      final msg = e.message.trim();
      error = msg.isEmpty ? 'Stream interrupted' : msg;
      playing = false;
      loading = false;
      notifyListeners();
    });
  }

  static final instance = RadioPlayer._();
  static RadioPlayer? _created;

  final _player = Player.audio(radio: true);

  RadioStation? current;
  List<RadioStation> queue = const [];
  bool playing = false;
  bool buffering = false;
  bool loading = false;
  String? error;
  String? liveTrack;

  DateTime? sleepAt;
  Timer? _sleepTimer;
  Timer? _metaTimer;

  bool _parked = false;
  int _generation = 0;

  bool get active => current != null;

  @visibleForTesting
  void debugShow(RadioStation station, {List<RadioStation>? queue, bool playing = true}) {
    current = station;
    this.queue = queue ?? [station];
    this.playing = playing;
    loading = false;
    buffering = false;
    error = null;
    notifyListeners();
  }
  bool get sleeping => sleepAt != null;

  int get currentIndex {
    final c = current;
    if (c == null) return -1;
    return queue.indexWhere((s) => s.id == c.id);
  }

  bool get hasNext => queue.length > 1;
  bool get hasPrev => queue.length > 1;

  Future<void> play(RadioStation station, {List<RadioStation>? queue}) async {
    final gen = ++_generation;
    _parked = false;
    AudioFocus.claim(this, _park);

    if (queue != null && queue.isNotEmpty) {
      this.queue = List.unmodifiable(
        queue.any((s) => s.id == station.id) ? queue : [station, ...queue],
      );
    } else if (!this.queue.any((s) => s.id == station.id)) {
      this.queue = List.unmodifiable([station, ...this.queue].take(60));
    }

    current = station;
    error = null;
    liveTrack = station.nowPlaying;
    loading = true;
    buffering = true;
    notifyListeners();

    unawaited(RadioLibrary.recordRecent(station));
    RadioService.instance.registerClick(station);

    try {
      final url = await RadioService.instance.resolvePlayableUrl(station);
      if (gen != _generation) return;
      await _player.open(Media(url), play: true);
      if (gen != _generation) return;
      playing = true;
      _pollMetadata();
    } catch (e) {
      if (gen == _generation) {
        playing = false;
        buffering = false;
        error = "Couldn't tune ${station.name}";
      }
    } finally {
      if (gen == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> toggle() async {
    final s = current;
    if (s == null) return;
    if (playing || loading) {
      await pause();
    } else {
      await play(s);
    }
  }

  Future<void> pause() async {
    if (current == null) return;
    _park();
  }

  void _park() {
    _parked = true;
    _generation++;
    _metaTimer?.cancel();
    loading = false;
    playing = false;
    buffering = false;
    notifyListeners();
    unawaited(_player.stop().catchError((Object _) {}));
  }

  Future<void> next() async {
    if (queue.isEmpty) return;
    if (queue.length == 1) {
      await play(queue.first);
      return;
    }
    final idx = currentIndex;
    final nextIdx = idx < 0 ? 0 : (idx + 1) % queue.length;
    await play(queue[nextIdx]);
  }

  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (queue.length == 1) {
      await play(queue.first);
      return;
    }
    final idx = currentIndex;
    final prevIdx = idx <= 0 ? queue.length - 1 : idx - 1;
    await play(queue[prevIdx]);
  }

  void setSleep(Duration? after) {
    _sleepTimer?.cancel();
    sleepAt = after == null ? null : DateTime.now().add(after);
    if (after != null) {
      _sleepTimer = Timer(after, () {
        sleepAt = null;
        pause();
      });
    }
    notifyListeners();
  }

  Future<void> stop() async {
    _parked = false;
    _generation++;
    _metaTimer?.cancel();
    _sleepTimer?.cancel();
    sleepAt = null;
    playing = false;
    buffering = false;
    loading = false;
    current = null;
    liveTrack = null;
    error = null;
    notifyListeners();
    try {
      await _player.stop();
    } catch (_) {}
    AudioFocus.release(this);
  }

  void _startMetadataPoll() {
    _metaTimer?.cancel();
    _metaTimer = Timer.periodic(const Duration(seconds: 6), (_) => _pollMetadata());
  }

  Future<void> _pollMetadata() async {
    final c = current;
    if (c == null || _parked || !playing) return;
    try {
      final raw = (await _player.getProperty('media-title'))?.trim() ?? '';
      if (raw.isEmpty || _parked || !identical(current, c)) return;
      final lower = raw.toLowerCase();
      if (lower == c.name.toLowerCase() ||
          lower.startsWith('http://') ||
          lower.startsWith('https://') ||
          lower.endsWith('.mp3') ||
          lower.endsWith('.aac') ||
          lower.endsWith('.m3u8')) {
        return;
      }
      if (raw != liveTrack) {
        liveTrack = raw;
        notifyListeners();
      }
    } catch (_) {}
  }

  static Future<void> stopIfAny() async => _created?.stop();
}
