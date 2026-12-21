import '../utils/global_key_utils.dart';
import 'ids.dart';
import 'media_backend.dart';

class MediaPlaylist {
  final String id;
  final MediaBackend backend;
  final String title;
  final String? summary;
  final String? guid;

  final bool smart;

  final String playlistType;

  final int? durationMs;

  final int? leafCount;
  final int? viewCount;

  final int? addedAt;
  final int? updatedAt;
  final int? lastViewedAt;

  final String? compositeImagePath;
  final String? thumbPath;

  final String? serverId;
  final String? serverName;

  const MediaPlaylist({
    required this.id,
    required this.backend,
    required this.title,
    required this.playlistType,
    this.summary,
    this.guid,
    this.smart = false,
    this.durationMs,
    this.leafCount,
    this.viewCount,
    this.addedAt,
    this.updatedAt,
    this.lastViewedAt,
    this.compositeImagePath,
    this.thumbPath,
    this.serverId,
    this.serverName,
  });

  String? get displayImagePath => thumbPath ?? compositeImagePath;

  String get displayTitle => title;

  String get globalKey => serverId != null ? buildGlobalKey(ServerId(serverId!), id) : id;
}
