import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../support/audio_channel_limit.dart';
import '../support/playback_rate.dart';
import '../models.dart';
import 'audio_rendering_mode.dart';
import 'platform/player_android.dart';
import 'platform/player_android_mpv.dart';
import 'platform/player_apple_mpv.dart';
import 'player_native.dart';
import 'player_state.dart';
import 'player_streams.dart';
import 'platform/player_linux.dart';
import 'platform/player_tizen.dart';
import 'platform/player_webos.dart';
import 'platform/player_windows.dart';
import '../../core/platform/tizen_tv.dart';
import '../../core/platform/webos.dart';
import 'vesper_extras.dart' show SubPicture;
import 'video_decoder_hold.dart';

export 'player_base.dart';
export 'vesper_extras.dart' show SubPicture;
export 'video_decoder_hold.dart';

abstract class Player {
  PlayerState get state;

  PlayerStreams get streams;

  Duration get currentPosition;

  Duration? get outgoingSourcePosition => null;

  Duration get timelineOffset;

  bool get audioPassthroughActive;

  String get playerType;

  Future<void> open(
    Media media, {
    bool play = true,
    bool isLive = false,
    List<SubtitleTrack>? externalSubtitles,
    Duration? timelineDuration,
    Duration timelineOffset = Duration.zero,
  });

  Future<void> play();

  Future<void> pause();

  Future<void> playOrPause();

  Future<void> stop();

  Future<void> seek(Duration position);

  Future<void> setNext(Media? media);

  Future<void> selectAudioTrack(AudioTrack track);

  Future<void> selectSubtitleTrack(SubtitleTrack track);

  Future<void> selectSecondarySubtitleTrack(SubtitleTrack track);

  bool get supportsSecondarySubtitles;

  bool get detectsFpsAfterRender;

  bool get needsDecoderRefreshAfterDisplaySwitch;

  bool get providesNativeStats;

  Future<void> setVolume(double volume);

  double get maxVolume;

  Future<void> setRate(double rate);

  Future<void> setAudioDevice(AudioDevice device);

  Future<void> setProperty(String name, String value);

  Future<String?> getProperty(String name);

  Future<void> setLogLevel(String level);

  Future<void> command(List<String> args);

  Future<void> awaitDisplayModeSwitch({int extraDelayMs = 0});

  VideoDecoderHold? holdVideoDecoderAtPreload();

  Future<void> configureSubtitleFonts();

  Future<void> setAudioPassthrough(bool enabled);

  Future<AudioRenderingMode?> getAudioRenderingMode();

  Future<void> setAudioNormalization(bool enabled);

  Future<void> setAudioChannelLimit(AudioChannelLimit limit, {required int centerBoostDb, required bool normalize});

  Future<bool> setVisible(bool visible, {bool restoreOnWindowVisible = false});

  Future<void> updateFrame();

  Future<bool> isHdrOutputSupported();

  Future<bool> setVideoFrameRate(
    double fps,
    int durationMs, {
    int extraDelayMs = 0,
    int videoWidth = 0,
    int videoHeight = 0,
    bool matchResolution = false,
  });

  Future<void> clearVideoFrameRate();

  Future<void> setSubtitleStyle({
    required double fontSize,
    required String textColor,
    required double borderSize,
    required String borderColor,
    required String bgColor,
    required int bgOpacity,
    int subtitlePosition = 100,
    bool bold = false,
    bool italic = false,
    bool anchorToScreen = false,
  });

  Future<void> setBoxFitMode(int mode);

  Future<void> setAllowMpvFallback(bool allow);

  Future<void> setVideoZoom(double scale);

  Future<Map<String, dynamic>> getStats();

  Future<String> runtimePlayerType();

  Future<bool> requestAudioFocus();

  Future<void> abandonAudioFocus();

  bool get disposed;

  String get currentSubText;
  Stream<String> get subText;
  SubPicture? get currentSubPicture;
  Stream<SubPicture?> get subPicture;
  (int, int) get currentVideoSize;
  Stream<(int, int)> get videoSize;
  Stream<(double, double)> get secondaryLines;

  bool get mpvCore;

  ({String kind, String reason})? get handOver;

  Map<String, Object?>? get handOverFacts;

  Future<bool> addSubtitleFile(String uri, {String? title, String? language});

  Future<void> dispose({bool preserveDisplayMode = false});

  factory Player({bool? useExoPlayer, bool hardwareDecoding = true}) {
    if (useExoPlayer == true && debugExoOnAnyPlatform) return PlayerAndroid();
    if (WebOS.isTv) return PlayerWebos();
    if (TizenTv.isTv) return PlayerTizen();
    if (Platform.isAndroid) {
      final useExo = useExoPlayer ?? false;
      if (useExo) {
        return PlayerAndroid();
      }
      return PlayerAndroidMpv(hardwareDecoding: hardwareDecoding);
    }
    if (Platform.isMacOS || Platform.isIOS) {
      return PlayerAppleMpv();
    }
    if (Platform.isWindows) {
      return PlayerWindows();
    }
    if (Platform.isLinux) {
      return PlayerLinux();
    }
    throw UnsupportedError('Player is not supported on this platform');
  }

  @visibleForTesting
  static bool debugExoOnAnyPlatform = false;

  factory Player.audio({bool secondary = false, bool listener = false, bool radio = false}) {
    if (WebOS.isTv) return PlayerWebos.audio(secondary: secondary || listener || radio);
    if (TizenTv.isTv) return PlayerTizen.audio(secondary: secondary || listener || radio);
    if (Platform.isAndroid || Platform.isMacOS || Platform.isIOS || Platform.isWindows || Platform.isLinux) {
      return PlayerNative.audio(secondary: secondary, listener: listener, radio: radio);
    }
    throw UnsupportedError('Player is not supported on this platform');
  }
}
