import '../../core/logs/app_logger.dart';
import '../utils/session_identifier.dart';
import 'jellyfin_client.dart';
import 'playback_report_session.dart';

class JellyfinLiveSessionTracker {
  JellyfinLiveSessionTracker({String? playSessionId, this.mediaSourceId, this.liveStreamId, this.playMethod})
    : _playSessionId = playSessionId ?? generateSessionIdentifier();

  final String _playSessionId;
  final String? mediaSourceId;
  final String? liveStreamId;
  final String? playMethod;
  PlaybackReportSession? _session;

  Future<void> report({
    required JellyfinClient client,
    required String itemId,
    required String state,
    required Duration position,
    required Duration duration,
  }) async {
    try {
      final session = _session ??= PlaybackReportSession(
        client: client,
        itemId: itemId,
        playSessionId: _playSessionId,
        playMethod: playMethod,
        liveStreamId: liveStreamId,
      );
      await session.report(
        PlaybackReportSnapshot(
          state: state,
          position: position,
          duration: duration,
          resolveStreamSelection: () => PlaybackStreamSelection(mediaSourceId: mediaSourceId),
        ),
      );
    } catch (e) {
      appLogger.d('Jellyfin live progress report failed', error: e);
    }
  }
}
