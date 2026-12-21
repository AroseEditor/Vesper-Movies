enum AudioChannelLimit {
  original,
  surround51,
  stereo;

  AudioChannelLimit get onExoPlayer => this == surround51 ? original : this;

  static List<AudioChannelLimit> available({required bool exoPlayer}) => exoPlayer ? const [original, stereo] : values;
}
