import '../media/chapter_marker_classifier.dart';
import '../media/media_version.dart';
import '../media/media_source_info.dart';
import '../utils/jellyfin_time.dart';
import '../utils/json_utils.dart';
import 'file_info_parser.dart';
import 'jellyfin_display_metadata.dart';
import 'jellyfin_mappers.dart';

MediaSourceInfo jellyfinMediaSourceToMediaSourceInfo(
  Map<String, dynamic> source, {
  Object? chapters,
  Object? trickplay,
  int? mediaIndex,
}) {
  final rawStreams = source['MediaStreams'];
  final parsedStreams = walkStreams(rawStreams is List ? rawStreams : null, const JellyfinFileInfoStreamReader());
  const int? partId = null;
  final defaultAudioStreamIndex = flexibleInt(source['DefaultAudioStreamIndex']);
  final defaultSubtitleStreamIndex = flexibleInt(source['DefaultSubtitleStreamIndex']);
  final audioTracks = _withDefaultAudioSelection(parsedStreams.audioTracks, defaultAudioStreamIndex);
  final subtitleTracks = _withDefaultSubtitleSelection(parsedStreams.subtitleTracks, defaultSubtitleStreamIndex);

  final mappedChapters = <MediaChapter>[];
  if (chapters is List) {
    for (var i = 0; i < chapters.length; i++) {
      final entry = chapters[i];
      if (entry is! Map<String, dynamic>) continue;
      final startMs = jellyfinTicksToMs(entry['StartPositionTicks']) ?? 0;
      mappedChapters.add(MediaChapter(id: i, index: i, startTimeOffset: startMs, title: entry['Name'] as String?));
    }
    MediaChapter.backfillEndOffsets(mappedChapters);
  }

  final mediaSourceId = source['Id'] as String?;
  final trickplayByWidth = _parseTrickplayManifest(trickplay, mediaSourceId);
  final videoStream = parsedStreams.videoStream;
  final videoWidth = flexibleInt(videoStream?['Width']);
  final videoHeight = flexibleInt(videoStream?['Height']);
  final videoAspectRatio = videoWidth != null && videoHeight != null && videoHeight > 0
      ? videoWidth / videoHeight
      : null;

  return MediaSourceInfo(
    videoUrl: '',
    audioTracks: audioTracks,
    subtitleTracks: subtitleTracks,
    chapters: mappedChapters,
    partId: partId,
    displayCriteria: jellyfinDisplayCriteriaFromStream(source, parsedStreams.videoStream),
    mediaSourceId: mediaSourceId,
    mediaIndex: mediaIndex,
    defaultAudioStreamIndex: defaultAudioStreamIndex,
    defaultSubtitleStreamIndex: defaultSubtitleStreamIndex,
    trickplayByWidth: trickplayByWidth,
    videoAspectRatio: videoAspectRatio,
  );
}

List<MediaAudioTrack> _withDefaultAudioSelection(List<MediaAudioTrack> tracks, int? defaultStreamIndex) {
  if (defaultStreamIndex == null) return tracks;
  return [for (final track in tracks) track.withSelected(track.index == defaultStreamIndex)];
}

List<MediaSubtitleTrack> _withDefaultSubtitleSelection(List<MediaSubtitleTrack> tracks, int? defaultStreamIndex) {
  return [
    for (final track in tracks) track.withSelected(defaultStreamIndex != null && track.index == defaultStreamIndex),
  ];
}

PlaybackExtras jellyfinPlaybackExtrasFromRaw(
  dynamic raw,
  String itemId, {
  required ChapterMarkerClassifier classifier,
  String? introPattern,
  String? creditsPattern,
  bool forceChapterFallback = false,
  List<MediaMarker> markers = const [],
}) {
  String segment(String value) => Uri.encodeComponent(value);
  String query(String value) => Uri.encodeComponent(value);

  final chapters = raw is Map<String, dynamic> ? raw['Chapters'] : null;
  final runtimeMs = raw is Map<String, dynamic> ? jellyfinTicksToMs(raw['RunTimeTicks']) : null;
  final mapped = <MediaChapter>[];
  if (chapters is List) {
    for (var i = 0; i < chapters.length; i++) {
      final entry = chapters[i];
      if (entry is! Map<String, dynamic>) continue;
      final startMs = jellyfinTicksToMs(entry['StartPositionTicks']) ?? 0;
      final imageTag = entry['ImageTag'];
      final thumb = imageTag is String && imageTag.isNotEmpty
          ? '/Items/${segment(itemId)}/Images/Chapter/$i?tag=${query(imageTag)}'
          : null;
      mapped.add(
        MediaChapter(id: i, index: i, startTimeOffset: startMs, title: entry['Name']?.toString(), thumb: thumb),
      );
    }
    MediaChapter.backfillEndOffsets(mapped, runtimeMs: runtimeMs);
  }
  return PlaybackExtras.withChapterFallback(
    chapters: mapped,
    markers: markers,
    classifier: classifier,
    introPatternStr: introPattern,
    creditsPatternStr: creditsPattern,
    forceChapterFallback: forceChapterFallback,
  );
}

List<MediaMarker> jellyfinMediaSegmentsToMarkers(dynamic raw) {
  final items = raw is Map ? raw['Items'] : raw;
  if (items is! List) return const [];

  final markers = <MediaMarker>[];
  for (var i = 0; i < items.length; i++) {
    final entry = items[i];
    if (entry is! Map) continue;
    final type = _jellyfinSegmentMarkerType(entry['Type']?.toString());
    final start = jellyfinTicksToMs(entry['StartTicks']);
    final end = jellyfinTicksToMs(entry['EndTicks']);
    if (type == null || start == null || end == null || end <= start) continue;
    markers.add(MediaMarker(id: i, type: type, startTimeOffset: start, endTimeOffset: end));
  }
  return markers;
}

String? _jellyfinSegmentMarkerType(String? value) {
  switch (value?.toLowerCase()) {
    case 'intro':
      return 'intro';
    case 'outro':
    case 'credits':
      return 'credits';
  }
  return null;
}

Map<int, TrickplayInfo>? _parseTrickplayManifest(Object? raw, String? sourceId) {
  if (raw is! Map) return null;
  if (raw.isEmpty) return null;

  final Map resolutionMap;
  if (raw.values.any(_looksLikeTrickplayInfo)) {
    resolutionMap = raw;
  } else {
    if (sourceId != null) {
      final byId = raw[sourceId];
      if (byId is! Map) return null;
      resolutionMap = byId;
    } else {
      Map? soleCandidate;
      for (final candidate in raw.values) {
        if (candidate is! Map) continue;
        if (soleCandidate != null) return null;
        soleCandidate = candidate;
      }
      if (soleCandidate == null) return null;
      resolutionMap = soleCandidate;
    }
  }

  final result = <int, TrickplayInfo>{};
  resolutionMap.forEach((key, value) {
    if (value is! Map) return;
    final width = flexibleInt(key) ?? flexibleInt(value['Width']);
    final height = flexibleInt(value['Height']);
    final tileWidth = flexibleInt(value['TileWidth']);
    final tileHeight = flexibleInt(value['TileHeight']);
    final thumbnailCount = flexibleInt(value['ThumbnailCount']);
    final interval = flexibleInt(value['Interval']);
    if (width == null ||
        height == null ||
        tileWidth == null ||
        tileHeight == null ||
        thumbnailCount == null ||
        interval == null) {
      return;
    }
    if (width <= 0 || height <= 0 || tileWidth <= 0 || tileHeight <= 0 || thumbnailCount <= 0 || interval <= 0) {
      return;
    }
    final bandwidth = flexibleInt(value['Bandwidth']) ?? 0;
    result[width] = TrickplayInfo(
      width: width,
      height: height,
      tileWidth: tileWidth,
      tileHeight: tileHeight,
      thumbnailCount: thumbnailCount,
      interval: interval,
      bandwidth: bandwidth,
    );
  });

  return result.isEmpty ? null : result;
}

bool _looksLikeTrickplayInfo(Object? v) => v is Map && v.containsKey('Width') && v.containsKey('Height');

List<MediaVersion> jellyfinSourcesToVersions(List<dynamic> sources) {
  final names = <String?>[];
  for (final src in sources) {
    names.add(src is Map<String, dynamic> ? src['Name'] as String? : null);
  }
  final useName = names.where((n) => n != null && n.isNotEmpty).toSet().length > 1;

  final versions = <MediaVersion>[];
  for (var i = 0; i < sources.length; i++) {
    final src = sources[i];
    if (src is! Map<String, dynamic>) continue;
    final sourceId = (src['Id'] as String?) ?? '';
    versions.add(
      jellyfinMediaSourceToVersion(
        src,
        versionId: sourceId.isNotEmpty ? sourceId : i.toString(),
        partId: i.toString(),
        streamPath: sourceId,
        includePartDuration: true,
        name: useName ? src['Name'] as String? : null,
      ),
    );
  }
  return versions;
}
