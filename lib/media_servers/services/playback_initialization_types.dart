import '../media/media_server_exceptions.dart';
import '../support/strings.dart';
import '../media/media_item.dart';
import '../media/media_part_timeline.dart';
import '../media/media_source_info.dart';
import '../media/media_version.dart';
import '../models/audio_quality_preset.dart';
import '../models/transcode_quality_preset.dart';
import '../support/mpv.dart';
import 'subtitle_preference.dart';

class PlaybackInitializationOptions {
  final MediaItem metadata;

  final int selectedMediaIndex;

  final String? selectedMediaSourceId;

  final String? preferredVersionSignature;

  final TranscodeQualityPreset qualityPreset;

  final AudioQualityPreset? audioQualityPreset;

  final int? selectedAudioStreamId;

  final AudioTrack? preferredAudioTrack;

  final SubtitlePreference? preferredSubtitleTrack;

  final String? sessionIdentifier;

  final String? transcodeSessionId;

  final Duration? startPosition;

  final bool forceTranscode;

  const PlaybackInitializationOptions({
    required this.metadata,
    required this.selectedMediaIndex,
    this.selectedMediaSourceId,
    this.preferredVersionSignature,
    this.qualityPreset = TranscodeQualityPreset.original,
    this.audioQualityPreset,
    this.selectedAudioStreamId,
    this.preferredAudioTrack,
    this.preferredSubtitleTrack,
    this.sessionIdentifier,
    this.transcodeSessionId,
    this.startPosition,
    this.forceTranscode = false,
  });
}

class PlaybackSubtitleSidecar {
  final int? sourceStreamId;
  final SubtitleTrack track;
  final bool preload;

  const PlaybackSubtitleSidecar({required this.sourceStreamId, required this.track, this.preload = false});
}

class ExternalPlaybackTarget {
  final String url;
  final List<SubtitleTrack> subtitles;

  final MediaPartTimeline? partTimeline;

  const ExternalPlaybackTarget({required this.url, this.subtitles = const [], this.partTimeline});
}

enum TranscodeFallbackReason {
  directPlayOnly,

  decisionFailed,
}

class PlaybackInitializationResult {
  final List<MediaVersion> availableVersions;
  final String? videoUrl;
  final MediaSourceInfo? mediaInfo;

  final List<PlaybackSubtitleSidecar> subtitleSidecars;
  final bool isOffline;

  final bool isTranscoding;

  final TranscodeFallbackReason? fallbackReason;

  final int? activeAudioStreamId;

  final String? playSessionId;

  final String? playMethod;

  final int selectedMediaIndex;

  final String? selectedMediaSourceId;

  bool get usesLocalMedia => isOffline;

  MediaVersion? get selectedVersion => selectedMediaIndex >= 0 && selectedMediaIndex < availableVersions.length
      ? availableVersions[selectedMediaIndex]
      : null;

  List<SubtitleTrack> get externalSubtitles => subtitleSidecars.map((sidecar) => sidecar.track).toList(growable: false);

  PlaybackInitializationResult({
    required this.availableVersions,
    this.videoUrl,
    this.mediaInfo,
    this.subtitleSidecars = const [],
    this.isOffline = false,
    this.isTranscoding = false,
    this.fallbackReason,
    this.activeAudioStreamId,
    this.playSessionId,
    this.playMethod,
    this.selectedMediaIndex = 0,
    this.selectedMediaSourceId,
  });
}

enum PlaybackFailureReason {
  authenticationRequired,

  playbackNotAllowed,
  serverUnavailable,
  cancelled,
  invalidPlaybackData,
  noPlayableSource,
  unknown,
}

class PlaybackException implements Exception {
  final String message;
  final PlaybackFailureReason reason;

  const PlaybackException(this.message, {this.reason = PlaybackFailureReason.unknown});

  @override
  String toString() => message;
}

PlaybackException classifyPlaybackFailure(Object error) {
  if (error is MediaServerHttpException && error.statusCode == 403) {
    return PlaybackException(t.messages.playbackNotAllowedBody, reason: PlaybackFailureReason.playbackNotAllowed);
  }
  if (error is MediaServerAuthException || error is MediaServerHttpException && error.statusCode == 401) {
    return PlaybackException(
      t.messages.playbackAuthenticationRequired,
      reason: PlaybackFailureReason.authenticationRequired,
    );
  }
  if (error is MediaServerHttpException) {
    if (error.isCancellation) {
      return PlaybackException(t.messages.playbackCancelled, reason: PlaybackFailureReason.cancelled);
    }
    final status = error.statusCode;
    if (error.isTransient || status != null && status >= 500) {
      return PlaybackException(t.messages.playbackServerUnavailable, reason: PlaybackFailureReason.serverUnavailable);
    }
    if (error.type == MediaServerHttpErrorType.unknown && status != null && status < 400) {
      return PlaybackException(t.messages.playbackDataInvalid, reason: PlaybackFailureReason.invalidPlaybackData);
    }
  }
  if (error is FormatException || error is TypeError) {
    return PlaybackException(t.messages.playbackDataInvalid, reason: PlaybackFailureReason.invalidPlaybackData);
  }
  return PlaybackException(t.messages.playbackFailed);
}
