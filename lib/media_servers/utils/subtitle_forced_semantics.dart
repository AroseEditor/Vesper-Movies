import '../media/media_source_info.dart';
import '../support/mpv.dart';
import 'track_label_builder.dart';


extension MediaSubtitleTrackForcedSemantics on MediaSubtitleTrack {
  bool get effectiveForced => forced || titleSaysForced(title) || titleSaysForced(displayTitle);
}

extension SubtitleTrackForcedSemantics on SubtitleTrack {
  bool get effectiveForced => isForced || titleSaysForced(title);
}
