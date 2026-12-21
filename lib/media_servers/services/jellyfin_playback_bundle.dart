import '../media/media_version.dart';

class JellyfinPlaybackBundle {
  final List<MediaVersion> availableVersions;

  final Map<String, dynamic> selectedSource;

  final List<dynamic> chapters;

  final String? container;

  final String? selectedSourceId;

  final int selectedSourceIndex;

  final Object? trickplay;

  const JellyfinPlaybackBundle({
    required this.availableVersions,
    required this.selectedSource,
    required this.chapters,
    this.container,
    this.selectedSourceId,
    this.selectedSourceIndex = 0,
    this.trickplay,
  });

  String? get pinnedSourceId {
    final id = selectedSourceId?.trim();
    return id == null || id.isEmpty ? null : id;
  }
}
