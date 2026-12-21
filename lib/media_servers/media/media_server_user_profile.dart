enum SubtitlePlaybackMode {
  none,
  defaultMode,
  always,
  onlyForced,
  smart;

  static SubtitlePlaybackMode? fromServerValue(Object? value) {
    final normalized = value?.toString().trim().toLowerCase();
    return switch (normalized) {
      'none' => SubtitlePlaybackMode.none,
      'default' => SubtitlePlaybackMode.defaultMode,
      'always' => SubtitlePlaybackMode.always,
      'onlyforced' => SubtitlePlaybackMode.onlyForced,
      'smart' => SubtitlePlaybackMode.smart,
      _ => null,
    };
  }
}

abstract class MediaServerUserProfile {
  bool get autoSelectAudio;

  String? get defaultAudioLanguage;

  String? get defaultSubtitleLanguage;

  SubtitlePlaybackMode? get subtitleMode => null;
}
