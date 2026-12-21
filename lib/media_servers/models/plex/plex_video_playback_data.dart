import '../../media/media_source_info.dart';
import '../../media/media_version.dart';

class PlexVideoPlaybackData {
  final String? videoUrl;

  final MediaSourceInfo? mediaInfo;

  final List<MediaVersion> availableVersions;

  final int selectedMediaIndex;

  final int selectedPartIndex;

  PlexVideoPlaybackData({
    required this.videoUrl,
    required this.mediaInfo,
    required this.availableVersions,
    this.selectedMediaIndex = 0,
    this.selectedPartIndex = 0,
  });

  bool get hasValidVideoUrl => videoUrl != null && videoUrl!.isNotEmpty;
}
