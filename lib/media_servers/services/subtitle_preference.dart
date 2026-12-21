import '../support/mpv.dart';
import '../utils/subtitle_forced_semantics.dart';

final class SubtitleIntent {
  final String? language;
  final bool forced;

  final String? title;
  final String? codec;
  final bool isExternal;

  const SubtitleIntent({this.language, required this.forced, this.title, this.codec, this.isExternal = false});

  static SubtitleIntent? fromTrack(SubtitleTrack? track) {
    if (track == null || track.id == SubtitleTrack.off.id) return null;
    final hasSemanticMetadata =
        (track.title?.isNotEmpty ?? false) ||
        (track.language?.isNotEmpty ?? false) ||
        (track.codec?.isNotEmpty ?? false);
    if (!hasSemanticMetadata) return null;
    return SubtitleIntent(
      language: track.language,
      forced: track.effectiveForced,
      title: track.title,
      codec: track.codec,
      isExternal: track.isExternal,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SubtitleIntent &&
      other.language == language &&
      other.forced == forced &&
      other.title == title &&
      other.codec == codec &&
      other.isExternal == isExternal;

  @override
  int get hashCode => Object.hash(language, forced, title, codec, isExternal);

  @override
  String toString() => 'SubtitleIntent($language, forced: $forced, title: $title, codec: $codec)';
}

sealed class SubtitlePreference {
  const SubtitlePreference();

  const factory SubtitlePreference.off() = SubtitleOffPreference;
  const factory SubtitlePreference.track(SubtitleTrack track) = SubtitleTrackPreference;
  const factory SubtitlePreference.intent(SubtitleIntent intent) = SubtitleIntentPreference;

  static SubtitlePreference? trackOrNull(SubtitleTrack? track) {
    if (track == null) return null;
    if (track.id == SubtitleTrack.off.id) return const SubtitlePreference.off();
    return SubtitlePreference.track(track);
  }

  static SubtitlePreference? demoteToIntent(SubtitlePreference? preference) {
    switch (preference) {
      case null || SubtitleOffPreference() || SubtitleIntentPreference():
        return preference;
      case SubtitleTrackPreference(:final track):
        final intent = SubtitleIntent.fromTrack(track);
        return intent == null ? null : SubtitlePreference.intent(intent);
    }
  }
}

final class SubtitleOffPreference extends SubtitlePreference {
  const SubtitleOffPreference();

  @override
  bool operator ==(Object other) => other is SubtitleOffPreference;

  @override
  int get hashCode => (SubtitleOffPreference).hashCode;

  @override
  String toString() => 'SubtitlePreference.off';
}

final class SubtitleTrackPreference extends SubtitlePreference {
  final SubtitleTrack track;

  const SubtitleTrackPreference(this.track);

  @override
  bool operator ==(Object other) => other is SubtitleTrackPreference && other.track == track;

  @override
  int get hashCode => track.hashCode;

  @override
  String toString() => 'SubtitlePreference.track(${track.id})';
}

final class SubtitleIntentPreference extends SubtitlePreference {
  final SubtitleIntent intent;

  const SubtitleIntentPreference(this.intent);

  @override
  bool operator ==(Object other) => other is SubtitleIntentPreference && other.intent == intent;

  @override
  int get hashCode => intent.hashCode;

  @override
  String toString() => 'SubtitlePreference.intent($intent)';
}
