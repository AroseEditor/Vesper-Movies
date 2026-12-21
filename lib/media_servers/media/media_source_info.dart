import '../support/strings.dart';
import '../utils/track_label_builder.dart' show TrackLabel, TrackLabelBuilder;
import 'chapter_marker_classifier.dart';
import 'media_display_criteria.dart';
import 'media_part_timeline.dart';

class MediaSourceInfo {
  final String videoUrl;
  final List<MediaAudioTrack> audioTracks;
  final List<MediaSubtitleTrack> subtitleTracks;
  final List<MediaChapter> chapters;
  final int? partId;
  final MediaDisplayCriteria? displayCriteria;

  final String? mediaSourceId;

  final int? mediaIndex;
  final int? partIndex;

  final MediaPartTimeline? partTimeline;

  final int? defaultAudioStreamIndex;
  final int? defaultSubtitleStreamIndex;

  final Map<int, TrickplayInfo>? trickplayByWidth;

  final double? videoAspectRatio;

  MediaSourceInfo({
    required this.videoUrl,
    required this.audioTracks,
    required this.subtitleTracks,
    required this.chapters,
    this.partId,
    this.displayCriteria,
    this.mediaSourceId,
    this.mediaIndex,
    this.partIndex,
    this.partTimeline,
    this.defaultAudioStreamIndex,
    this.defaultSubtitleStreamIndex,
    this.trickplayByWidth,
    this.videoAspectRatio,
  });

  MediaSourceInfo copyWith({List<MediaAudioTrack>? audioTracks, List<MediaSubtitleTrack>? subtitleTracks}) {
    return MediaSourceInfo(
      videoUrl: videoUrl,
      audioTracks: audioTracks ?? this.audioTracks,
      subtitleTracks: subtitleTracks ?? this.subtitleTracks,
      chapters: chapters,
      partId: partId,
      displayCriteria: displayCriteria,
      mediaSourceId: mediaSourceId,
      mediaIndex: mediaIndex,
      partIndex: partIndex,
      partTimeline: partTimeline,
      defaultAudioStreamIndex: defaultAudioStreamIndex,
      defaultSubtitleStreamIndex: defaultSubtitleStreamIndex,
      trickplayByWidth: trickplayByWidth,
      videoAspectRatio: videoAspectRatio,
    );
  }
}

class TrickplayInfo {
  final int width;
  final int height;
  final int tileWidth;
  final int tileHeight;
  final int thumbnailCount;
  final int interval;
  final int bandwidth;

  const TrickplayInfo({
    required this.width,
    required this.height,
    required this.tileWidth,
    required this.tileHeight,
    required this.thumbnailCount,
    required this.interval,
    required this.bandwidth,
  });
}

mixin _TrackLabelMixin {
  int get id;
  int? get index;

  int get _fallbackLabelIndex {
    final streamIndex = index ?? id;
    return streamIndex > 0 ? streamIndex - 1 : 0;
  }
}

class MediaAudioTrack with _TrackLabelMixin {
  @override
  final int id;
  @override
  final int? index;
  final String? codec;
  final String? language;
  final String? languageCode;
  final String? title;
  final String? displayTitle;
  final int? channels;
  final bool selected;

  final bool isDefault;
  final bool external;

  MediaAudioTrack({
    required this.id,
    this.index,
    this.codec,
    this.language,
    this.languageCode,
    this.title,
    this.displayTitle,
    this.channels,
    required this.selected,
    this.isDefault = false,
    this.external = false,
  });

  bool get isExternal => external;

  MediaAudioTrack withSelected(bool selected) {
    return MediaAudioTrack(
      id: id,
      index: index,
      codec: codec,
      language: language,
      languageCode: languageCode,
      title: title,
      displayTitle: displayTitle,
      channels: channels,
      selected: selected,
      isDefault: isDefault,
      external: external,
    );
  }

  TrackLabel get label {
    return TrackLabelBuilder.audioLabel(
      title: title,
      language: language,
      languageCode: languageCode,
      codec: codec,
      channels: channels,
      displayTitle: displayTitle,
      index: _fallbackLabelIndex,
    );
  }
}

class MediaSubtitleTrack with _TrackLabelMixin {
  @override
  final int id;
  @override
  final int? index;
  final String? codec;
  final String? language;
  final String? languageCode;
  final String? title;
  final String? displayTitle;
  final bool selected;
  final bool forced;
  final String? key;
  final bool external;
  final bool usesExternalDelivery;

  MediaSubtitleTrack({
    required this.id,
    this.index,
    this.codec,
    this.language,
    this.languageCode,
    this.title,
    this.displayTitle,
    required this.selected,
    required this.forced,
    this.key,
    this.external = false,
    this.usesExternalDelivery = false,
  });

  TrackLabel get label {
    return labelForIndex(_fallbackLabelIndex);
  }

  TrackLabel labelForIndex(int visibleIndex) {
    return TrackLabelBuilder.subtitleLabel(
      title: title,
      language: language,
      languageCode: languageCode,
      codec: codec,
      forced: forced,
      displayTitle: displayTitle,
      index: visibleIndex,
    );
  }

  bool get isExternalFile => external;

  bool get isExternal => external || usesExternalDelivery || (key != null && key!.isNotEmpty);

  MediaSubtitleTrack withSelected(bool selected) => _rebuild(selected: selected);

  MediaSubtitleTrack withoutSidecarIdentity() =>
      key == null && !usesExternalDelivery ? this : _rebuild(dropSidecarIdentity: true);

  MediaSubtitleTrack _rebuild({bool? selected, bool dropSidecarIdentity = false}) {
    return MediaSubtitleTrack(
      id: id,
      index: index,
      codec: codec,
      language: language,
      languageCode: languageCode,
      title: title,
      displayTitle: displayTitle,
      selected: selected ?? this.selected,
      forced: forced,
      key: dropSidecarIdentity ? null : key,
      external: external,
      usesExternalDelivery: dropSidecarIdentity ? false : usesExternalDelivery,
    );
  }
}

class MediaChapter {
  final int id;
  final int? index;
  final int? startTimeOffset;
  final int? endTimeOffset;
  final String? title;
  final String? thumb;

  MediaChapter({required this.id, this.index, this.startTimeOffset, this.endTimeOffset, this.title, this.thumb});

  static List<MediaChapter> backfillEndOffsets(List<MediaChapter> chapters, {int? runtimeMs}) {
    for (var i = 0; i < chapters.length - 1; i++) {
      final c = chapters[i];
      if (c.endTimeOffset != null) continue;
      chapters[i] = MediaChapter(
        id: c.id,
        index: c.index,
        startTimeOffset: c.startTimeOffset,
        endTimeOffset: chapters[i + 1].startTimeOffset,
        title: c.title,
        thumb: c.thumb,
      );
    }
    if (runtimeMs != null && chapters.isNotEmpty) {
      final last = chapters.last;
      final start = last.startTimeOffset;
      if (last.endTimeOffset == null && start != null && runtimeMs > start) {
        chapters[chapters.length - 1] = MediaChapter(
          id: last.id,
          index: last.index,
          startTimeOffset: start,
          endTimeOffset: runtimeMs,
          title: last.title,
          thumb: last.thumb,
        );
      }
    }
    return chapters;
  }

  String get label => title ?? t.common.chapterNumber(number: (index ?? 0) + 1);

  Duration get startTime => Duration(milliseconds: startTimeOffset ?? 0);
  Duration? get endTime => endTimeOffset != null ? Duration(milliseconds: endTimeOffset!) : null;

  static int? indexAtPosition(Duration position, List<MediaChapter> chapters) {
    final positionMs = position.inMilliseconds;
    for (int i = 0; i < chapters.length; i++) {
      final chapter = chapters[i];
      final startMs = chapter.startTimeOffset ?? 0;
      final endMs =
          chapter.endTimeOffset ??
          (i < chapters.length - 1 ? chapters[i + 1].startTimeOffset ?? 0 : double.maxFinite.toInt());
      if (positionMs >= startMs && positionMs < endMs) return i;
    }
    return null;
  }

  static int? seekTargetIndex(
    Duration position,
    List<MediaChapter> chapters, {
    required bool forward,
    Duration previousRestartThreshold = const Duration(seconds: 3),
  }) {
    final positionMs = position.inMilliseconds;
    if (forward) {
      for (int i = 0; i < chapters.length; i++) {
        if ((chapters[i].startTimeOffset ?? 0) > positionMs) return i;
      }
      return null;
    }

    final thresholdMs = previousRestartThreshold.inMilliseconds;
    for (int i = chapters.length - 1; i >= 0; i--) {
      if (positionMs > (chapters[i].startTimeOffset ?? 0) + thresholdMs) return i;
    }
    return null;
  }
}

class MediaMarker {
  final int id;
  final String type;
  final int startTimeOffset;
  final int endTimeOffset;

  MediaMarker({required this.id, required this.type, required this.startTimeOffset, required this.endTimeOffset});

  Duration get startTime => Duration(milliseconds: startTimeOffset);
  Duration get endTime => Duration(milliseconds: endTimeOffset);

  bool get isCredits => type == 'credits';

  bool containsPosition(Duration position) {
    final posMs = position.inMilliseconds;
    return posMs >= startTimeOffset && posMs < endTimeOffset;
  }
}

class PlaybackExtras {
  final List<MediaChapter> chapters;
  final List<MediaMarker> markers;

  PlaybackExtras({required this.chapters, required this.markers});

  bool get hasCreditsMarkers => markers.any((marker) => marker.isCredits);

  PlaybackExtras withoutCreditsMarkers() =>
      PlaybackExtras(chapters: chapters, markers: markers.where((marker) => !marker.isCredits).toList());

  static const defaultIntroPattern = r'(?:^|\b)(?:intro(?:duction)?|opening)(?:\b|$)|^op(?:\s?\d+)?$';
  static const defaultCreditsPattern = r'(?:^|\b)(?:outro|credits?|ending)(?:\b|$)|^ed(?:\s?\d+)?$';

  static String? _classifyChapterTitle(String title, RegExp introPattern, RegExp creditsPattern) {
    if (introPattern.hasMatch(title)) return 'intro';
    if (creditsPattern.hasMatch(title)) return 'credits';
    return null;
  }

  static RegExp? _customPattern(String? pattern, String defaultPattern) {
    if (pattern == null || pattern.trim().isEmpty || pattern == defaultPattern) return null;
    return RegExp(pattern, caseSensitive: false);
  }

  static const maxChapterIntroDuration = ChapterMarkerClassifier.maxIntroDuration;

  static const minChapterCreditsStartFraction = 0.75;

  factory PlaybackExtras.withChapterFallback({
    required List<MediaChapter> chapters,
    required List<MediaMarker> markers,
    required ChapterMarkerClassifier classifier,
    String? introPatternStr,
    String? creditsPatternStr,
    bool forceChapterFallback = false,
  }) {
    final customIntro = _customPattern(introPatternStr, defaultIntroPattern);
    final customCredits = _customPattern(creditsPatternStr, defaultCreditsPattern);
    final introPattern = customIntro ?? RegExp(defaultIntroPattern, caseSensitive: false);
    final creditsPattern = customCredits ?? RegExp(defaultCreditsPattern, caseSensitive: false);

    final runtimeMs = chapters.fold<int>(0, (furthest, ch) {
      final offset = ch.endTimeOffset ?? ch.startTimeOffset ?? 0;
      return offset > furthest ? offset : furthest;
    });
    final minCreditsStartMs = runtimeMs * minChapterCreditsStartFraction;

    final spanned = <(MediaChapter, ChapterSpan)>[];
    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      final start = ch.startTimeOffset;
      final end = ch.endTimeOffset ?? (i + 1 < chapters.length ? chapters[i + 1].startTimeOffset : null);
      if (start == null || end == null || end < start) continue;
      spanned.add((ch, (title: ch.title, startMs: start, endMs: end)));
    }
    final picks = customIntro != null && customCredits != null
        ? null
        : classifier.pick([for (final (_, span) in spanned) span]);

    final synthetic = <MediaMarker>[];
    for (var i = 0; i < spanned.length; i++) {
      final (ch, span) = spanned[i];
      final title = ch.title;
      bool matches(RegExp pattern) => title != null && title.isNotEmpty && pattern.hasMatch(title);

      final String type;
      if (customIntro != null ? matches(customIntro) : picks!.intro == i) {
        if (span.endMs - span.startMs > maxChapterIntroDuration.inMilliseconds) continue;
        type = 'intro';
      } else if (customCredits != null ? matches(customCredits) : picks!.credits == i) {
        if (span.startMs < minCreditsStartMs) continue;
        type = 'credits';
      } else {
        continue;
      }
      synthetic.add(MediaMarker(id: ch.id, type: type, startTimeOffset: span.startMs, endTimeOffset: span.endMs));
    }

    if (markers.isNotEmpty) {
      final reclassified = markers.map((m) {
        if (m.type == 'intro' || m.type == 'credits') return m;
        final newType = _classifyChapterTitle(m.type, introPattern, creditsPattern);
        if (newType != null) {
          return MediaMarker(
            id: m.id,
            type: newType,
            startTimeOffset: m.startTimeOffset,
            endTimeOffset: m.endTimeOffset,
          );
        }
        return m;
      }).toList();

      if (synthetic.isEmpty) return PlaybackExtras(chapters: chapters, markers: reclassified);

      final syntheticTypes = synthetic.map((m) => m.type).toSet();
      final nativeTypes = reclassified.map((m) => m.type).toSet();
      final merged = forceChapterFallback
          ? <MediaMarker>[...reclassified.where((m) => !syntheticTypes.contains(m.type)), ...synthetic]
          : <MediaMarker>[...reclassified, ...synthetic.where((m) => !nativeTypes.contains(m.type))];
      merged.sort((a, b) => a.startTimeOffset.compareTo(b.startTimeOffset));
      return PlaybackExtras(chapters: chapters, markers: merged);
    }

    return PlaybackExtras(chapters: chapters, markers: synthetic);
  }
}
