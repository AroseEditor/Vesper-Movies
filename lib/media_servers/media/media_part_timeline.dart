import 'media_part.dart';

class MediaPartSpan {
  const MediaPartSpan({required this.partId, required this.start, required this.duration});

  final String partId;

  final Duration start;

  final Duration duration;

  Duration get end => start + duration;
}

class MediaPartTimeline {
  const MediaPartTimeline._(this.parts, this.currentIndex);

  static MediaPartTimeline? fromParts(List<MediaPart> parts, {int currentIndex = 0}) {
    if (parts.length < 2 || currentIndex < 0 || currentIndex >= parts.length) return null;
    final spans = <MediaPartSpan>[];
    var start = Duration.zero;
    for (final part in parts) {
      final durationMs = part.durationMs;
      if (durationMs == null || durationMs <= 0) return null;
      final duration = Duration(milliseconds: durationMs);
      spans.add(MediaPartSpan(partId: part.id, start: start, duration: duration));
      start += duration;
    }
    return MediaPartTimeline._(List.unmodifiable(spans), currentIndex);
  }

  final List<MediaPartSpan> parts;
  final int currentIndex;

  MediaPartSpan get current => parts[currentIndex];

  Duration get duration => parts.last.end;

  bool get hasNext => currentIndex < parts.length - 1;

  int indexAt(Duration position) {
    for (var i = 0; i < parts.length - 1; i++) {
      if (position < parts[i].end) return i;
    }
    return parts.length - 1;
  }

  bool covers(Duration position) => indexAt(position) == currentIndex;
}
