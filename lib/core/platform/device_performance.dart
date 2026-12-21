import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import 'async_singleton.dart';
import 'device_channel.dart';
import 'platform_detector.dart';
import 'tizen_tv.dart';

enum VisualEffectsSetting { auto, full, reduced }

class DevicePerformance {
  DevicePerformance._();

  static final AsyncSingleton<DevicePerformance> _singleton = AsyncSingleton();
  @visibleForTesting
  static set debugDetectionGate(Future<void>? value) => _singleton.debugGate = value;

  static const int _lowMemThresholdBytes = 2252 << 20;

  bool _autoReduced = false;
  VisualEffectsSetting _override = VisualEffectsSetting.auto;

  bool? _is64Bit;
  bool? _isLowRam;
  int? _totalMemBytes;
  String? _renderer, _rendererAutomatic;

  static Future<DevicePerformance> getInstance({VisualEffectsSetting override = VisualEffectsSetting.auto}) =>
      _singleton.getInstance(() => DevicePerformance._().._override = override, (instance) => instance._detect());

  Future<void> _detect() async {
    if (LinuxTv.isTv) return _detectWebOS();
    if (!Platform.isAndroid) return;
    try {
      final result = await deviceChannel.invokeMapMethod<dynamic, dynamic>('getPerformanceSignals');
      if (result == null) return;
      _is64Bit = result['is64Bit'] == true;
      _isLowRam = result['isLowRamDevice'] == true;
      _totalMemBytes = (result['totalMemBytes'] as num?)?.toInt();
      _renderer = result['renderer'] as String?;
      _rendererAutomatic = result['rendererAutomatic'] as String?;
      _autoReduced =
          _is64Bit == false ||
          _isLowRam == true ||
          (_totalMemBytes != null && _totalMemBytes! <= _lowMemThresholdBytes);
      if (_autoReduced) _capSkiaResourceCache();
    } on MissingPluginException {
    } on PlatformException {
    }
  }

  void _detectWebOS() {
    _is64Bit = false;
    try {
      final line = File('/proc/meminfo').readAsLinesSync().firstWhere((l) => l.startsWith('MemTotal:'), orElse: () => '');
      final kb = int.tryParse(RegExp(r'(\d+)').firstMatch(line)?[1] ?? '');
      if (kb != null) _totalMemBytes = kb * 1024;
    } catch (_) {
    }
    _autoReduced = _totalMemBytes != null && _totalMemBytes! <= _lowMemThresholdBytes;
    if (_autoReduced) _capSkiaResourceCache();
  }

  static void _capSkiaResourceCache() {
    SystemChannels.skia.invokeMethod<void>('Skia.setResourceCacheMaxBytes', 48 << 20).ignore();
  }

  static int? get totalMemBytes => _singleton.instance?._totalMemBytes;

  static String? get renderer => _singleton.instance?._renderer;

  static String? get rendererAutomatic => _singleton.instance?._rendererAutomatic;

  static bool get isLowEndHardware => _singleton.instance?._autoReduced ?? false;

  static bool get isReduced {
    final instance = _singleton.instance;
    if (instance == null) return false;
    return switch (instance._override) {
      VisualEffectsSetting.auto => instance._autoReduced,
      VisualEffectsSetting.full => false,
      VisualEffectsSetting.reduced => true,
    };
  }

  static Duration reducedDuration(Duration full) => isReduced ? Duration.zero : full;

  static const int _fullDisplayBudgetMemBytes = 2560 << 20;

  static double _displayBudgetFactor = 1.0;

  @visibleForTesting
  static double? debugDisplayShortestSideOverride;

  static double displayBudgetFactor() => isReduced ? 1.0 : _displayBudgetFactor;

  static void _detectDisplayBudget() {
    final shortestSide = debugDisplayShortestSideOverride ?? _displayShortestSide();
    if (shortestSide == null || shortestSide <= 0) return;
    var factor = math.min(shortestSide / 1080, 2.0);
    final mem = totalMemBytes;
    if (mem != null && mem < _fullDisplayBudgetMemBytes) factor = math.min(factor, 1.5);
    _displayBudgetFactor = math.max(factor, 1.0);
  }

  static double? _displayShortestSide() {
    try {
      return PlatformDispatcher.instance.implicitView?.display.size.shortestSide;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static void debugDetectDisplayBudget() => _detectDisplayBudget();

  static void setOverrideSync(VisualEffectsSetting value) {
    _singleton.instance?._override = value;
    applyImageCacheBudget();
  }

  static void applyImageCacheBudget() {
    _detectDisplayBudget();
    final cache = PaintingBinding.instance.imageCache;
    if (PlatformDetector.isDesktopOS()) {
      cache.maximumSize = 1000;
      cache.maximumSizeBytes = 150 << 20;
    } else if (isReduced) {
      cache.maximumSize = 400;
      cache.maximumSizeBytes = 64 << 20;
    } else if (PlatformDetector.isTV()) {
      cache.maximumSize = 500;
      cache.maximumSizeBytes = ((64 << 20) * displayBudgetFactor()).round();
    } else {
      cache.maximumSize = 800;
      cache.maximumSizeBytes = 100 << 20;
    }
  }

  static String describeDisplay() {
    final view = PlatformDispatcher.instance.implicitView;
    if (view == null) return 'unknown';
    final physical = view.physicalSize;
    final dpr = view.devicePixelRatio;
    final logicalWidth = dpr > 0 ? physical.width / dpr : 0;
    final logicalHeight = dpr > 0 ? physical.height / dpr : 0;
    final display = view.display.size;
    final buffer = StringBuffer(
      '${physical.width.round()}x${physical.height.round()} physical, '
      '${logicalWidth.round()}x${logicalHeight.round()} logical @ ${dpr.toStringAsFixed(2)}x',
    );
    if ((display.width - physical.width).abs() > 1 || (display.height - physical.height).abs() > 1) {
      buffer.write(', display ${display.width.round()}x${display.height.round()}');
    }
    buffer.write(' (budget ${displayBudgetFactor().toStringAsFixed(1)}x)');
    return buffer.toString();
  }

  static String describeSync() {
    final instance = _singleton.instance;
    if (instance == null) return 'unknown';
    final tier = isReduced ? 'reduced' : 'full';
    final signals = <String>[
      if (instance._is64Bit != null) (instance._is64Bit! ? '64-bit' : '32-bit'),
      if (instance._isLowRam != null) 'lowRam:${instance._isLowRam}',
      if (instance._totalMemBytes != null) '${(instance._totalMemBytes! / (1024 * 1024 * 1024)).toStringAsFixed(1)}GiB',
    ];
    if (instance._override != VisualEffectsSetting.auto) {
      return signals.isEmpty ? '$tier (forced)' : '$tier (forced; hw: ${signals.join(', ')})';
    }
    return signals.isEmpty ? tier : '$tier (auto: ${signals.join(', ')})';
  }

  @visibleForTesting
  static void debugReset({bool? autoReduced, VisualEffectsSetting? override, int? totalMemBytes}) {
    _displayBudgetFactor = 1.0;
    debugDisplayShortestSideOverride = null;
    if (autoReduced == null && override == null && totalMemBytes == null) {
      _singleton.debugReset();
      return;
    }
    final instance = _singleton.instance ?? DevicePerformance._();
    _singleton.debugReset(instance: instance);
    if (autoReduced != null) instance._autoReduced = autoReduced;
    if (override != null) instance._override = override;
    if (totalMemBytes != null) instance._totalMemBytes = totalMemBytes;
  }
}
