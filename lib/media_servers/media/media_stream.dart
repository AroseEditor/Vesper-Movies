enum MediaStreamKind { video, audio, subtitle, image, data, lyric, unknown }

class MediaStream {
  final String id;
  final MediaStreamKind kind;
  final int? index;
  final String? codec;
  final String? language;
  final String? languageCode;
  final String? title;
  final String? displayTitle;

  final bool selected;

  final bool isDefault;

  final int? channels;

  final double? frameRate;
  final bool hdr;
  final bool dolbyVision;
  final int? dolbyVisionProfile;

  final bool forced;

  final String? sidecarPath;

  const MediaStream({
    required this.id,
    required this.kind,
    this.index,
    this.codec,
    this.language,
    this.languageCode,
    this.title,
    this.displayTitle,
    this.selected = false,
    this.isDefault = false,
    this.channels,
    this.frameRate,
    this.hdr = false,
    this.dolbyVision = false,
    this.dolbyVisionProfile,
    this.forced = false,
    this.sidecarPath,
  });

  bool get isExternal => sidecarPath != null && sidecarPath!.isNotEmpty;
}
