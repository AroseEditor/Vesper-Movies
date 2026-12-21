
import 'dart:io';

import 'package:flutter/services.dart';

import '../player/player.dart';

class DisplayMatch {
  DisplayMatch(this._player);
  final Player _player;

  static const _channel = MethodChannel('vyse/mpv_player');

  bool _windowsChanged = false;
  bool _androidChanged = false;

  Future<bool> match({required double fps, required Duration duration, int width = 0, int height = 0}) async {
    if (fps <= 0) return false;
    try {
      if (Platform.isWindows) return await _matchWindows(fps);
      if (Platform.isAndroid) return await _matchAndroid(fps, duration, width, height);
    } catch (_) {}
    return false;
  }

  Future<void> restore() async {
    try {
      if (_windowsChanged) {
        final ok = await _channel.invokeMethod<bool>('restoreDisplayMode');
        if (ok == true) _windowsChanged = false;
      }
      if (_androidChanged) {
        await _player.clearVideoFrameRate();
        _androidChanged = false;
      }
    } catch (_) {}
  }

  Future<bool> _matchWindows(double fps) async {
    final current = await _channel.invokeMapMethod<String, dynamic>('getCurrentDisplayMode');
    if (current == null) return false;
    final w = current['width'] as int, h = current['height'] as int;
    final currentRate = current['refreshRate'] as num;
    final modes = await _channel.invokeListMethod<Map>('getDisplayModes');
    if (modes == null || modes.isEmpty) return false;
    final best = findBestRefreshRate(fps, modes, w, h);
    if (best == 0 || best == currentRate) return false;
    final ok = await _channel.invokeMethod<bool>('setDisplayMode', {'width': w, 'height': h, 'refreshRate': best});
    if (ok == true) _windowsChanged = true;
    return ok == true;
  }

  Future<bool> _matchAndroid(double fps, Duration duration, int width, int height) async {
    final wasPlaying = _player.state.playing;
    await _player.pause();
    try {
      final switched = await _player.setVideoFrameRate(fps, duration.inMilliseconds, videoWidth: width, videoHeight: height);
      if (switched) {
        _androidChanged = true;
        if (_player.needsDecoderRefreshAfterDisplaySwitch) await _player.seek(_player.state.position);
      }
      return switched;
    } finally {
      if (wasPlaying) await _player.play();
    }
  }

  static double _effectiveRate(num rate) {
    if (rate is double) return rate;
    final nominal = rate + 1;
    if (nominal % 24 == 0 || nominal % 30 == 0) return nominal * 1000 / 1001;
    return rate.toDouble();
  }

  static num findBestRefreshRate(double fps, List<Map> modes, int width, int height) {
    if (fps <= 0) return 0;
    final rates = <num>{
      for (final m in modes)
        if (m['width'] == width && m['height'] == height) m['refreshRate'] as num,
    };
    num best = 0;
    var bestMultiplier = 0;
    var bestDeviation = 0.0;
    for (final rate in rates) {
      final ratio = _effectiveRate(rate) / fps;
      final rounded = ratio.roundToDouble();
      if (rounded < 1) continue;
      final multiplier = rounded.toInt();
      final deviation = (ratio - rounded).abs() / rounded;
      if (deviation > .005) continue;
      if (best == 0 ||
          multiplier < bestMultiplier ||
          (multiplier == bestMultiplier && (deviation < bestDeviation || (deviation == bestDeviation && rate > best)))) {
        best = rate;
        bestMultiplier = multiplier;
        bestDeviation = deviation;
      }
    }
    return best;
  }
}
