import '../utils/global_key_utils.dart';
import 'ids.dart';
import 'media_backend.dart';
import 'media_kind.dart';

class MediaLibrary {
  final String id;
  final MediaBackend backend;
  final String title;

  final MediaKind kind;

  final List<MediaKind> defaultBrowseKinds;

  final String? language;

  final int? updatedAt;
  final int? createdAt;

  final bool hidden;

  final bool isShared;

  final String? serverId;
  final String? serverName;

  const MediaLibrary({
    required this.id,
    required this.backend,
    required this.title,
    this.kind = MediaKind.unknown,
    this.defaultBrowseKinds = const [],
    this.language,
    this.updatedAt,
    this.createdAt,
    this.hidden = false,
    this.isShared = false,
    this.serverId,
    this.serverName,
  });

  String get globalKey => serverId != null ? buildGlobalKey(ServerId(serverId!), id) : id;
}
