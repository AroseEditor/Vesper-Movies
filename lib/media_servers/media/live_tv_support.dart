import 'media_source_info.dart';
import '../models/livetv_capture_buffer.dart';
import '../models/livetv_channel.dart';
import '../models/livetv_dvr.dart';
import '../models/livetv_program.dart';
import '../models/media_grab_operation.dart';
import '../models/media_subscription.dart';
import '../models/transcode_quality_preset.dart';

class LiveProgramInfo {
  final String? id;
  final int? durationMs;

  final int? beginsAt;

  const LiveProgramInfo({this.id, this.durationMs, this.beginsAt});

  static const none = LiveProgramInfo();
}

class LiveTimelineUpdate {
  final CaptureBuffer? captureBuffer;
  final CaptureBuffer? playbackStream;

  const LiveTimelineUpdate({this.captureBuffer, this.playbackStream});

  bool get isEmpty => captureBuffer == null && playbackStream == null;
}

abstract class LiveTvPlaybackSession {
  LiveProgramInfo get program;

  LiveTvBackgroundPolicy get backgroundPolicy;

  CaptureBuffer? get captureBuffer;

  List<MediaSubtitleTrack> get subtitleTracks;

  bool get canTimeShift;

  Future<String?> streamUrlAt({int? offsetSeconds, MediaSubtitleTrack? subtitleTrack});

  Future<LiveTimelineUpdate?> reportTimeline({required String state, required int positionMs, required int durationMs});

  Future<void> discard();

  Future<LiveTvPlaybackSession?> recover({required bool directStream, required bool directStreamAudio});
}

enum LiveTvBackgroundPolicy {
  retainSession,

  stopAndExit,
}

enum FavoriteChannelPersistenceMode {
  sharedFullList,

  serverSlice,
}

class LiveTvStreamResolution {
  final String url;
  final String? playSessionId;
  final String? mediaSourceId;
  final String? liveStreamId;
  final String? playMethod;

  const LiveTvStreamResolution({
    required this.url,
    this.playSessionId,
    this.mediaSourceId,
    this.liveStreamId,
    this.playMethod,
  });
}

abstract class LiveTvSupport {
  LiveTvDvrSupport? get dvr;

  Future<bool> isAvailable();

  Future<List<LiveTvChannel>> fetchChannels({String? lineup});

  Future<List<LiveTvProgram>> fetchSchedule({DateTime? from, DateTime? to});

  Future<LiveTvPlaybackSession?> startPlayback(
    String channelKey, {
    String? dvrKey,
    TranscodeQualityPreset quality = TranscodeQualityPreset.original,
  });

  Future<String> buildFavoriteChannelSource({String? lineup});

  String get favoriteStoreKey;

  FavoriteChannelPersistenceMode get favoritePersistenceMode;

  Future<List<FavoriteChannel>> fetchFavoriteChannels({bool migrate = true, void Function()? checkCurrent});

  Future<void> setFavoriteChannels(List<FavoriteChannel> channels, {void Function()? checkCurrent});
}

abstract class LiveTvDvrSupport {
  Future<List<LiveTvDvr>> fetchDvrs();
  Future<void> reloadGuide(String dvrId);

  Future<List<SubscriptionTemplate>> getSubscriptionTemplate(String guid);
  Future<List<MediaSubscription>> fetchRecordingRules({bool includeGrabs = true, bool includeStorage = true});
  Future<MediaSubscription?> createRecordingRule(MediaSubscriptionCreateRequest request);
  Future<MediaSubscription?> updateRecordingRule(
    String subscriptionId,
    Map<String, Object?> prefs, {
    void Function()? checkCurrent,
  });
  Future<void> deleteRecordingRule(String subscriptionId);

  bool get supportsRuleProcessing;
  Future<void> processRecordingRules();
  Future<List<MediaGrabOperation>> fetchScheduledRecordings();
  Future<void> cancelGrab(String operationId);
  Future<List<MediaSubscription>> fetchSubscriptionMapping({
    required String providerId,
    required List<String> ratingKeys,
    bool includeStorage = true,
  });
}
