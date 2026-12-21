enum TranscodeQualityPreset {
  original(null, null, null),
  p240_320(320, '420x240', 30),
  p320_720(720, '576x320', 40),
  p480_1_5mbps(1500, '720x480', 60),
  p720_2mbps(2000, '1280x720', 60),
  p720_3mbps(3000, '1280x720', 75),
  p720_4mbps(4000, '1280x720', 100),
  p1080_8mbps(8000, '1920x1080', 60),
  p1080_10mbps(10000, '1920x1080', 75),
  p1080_12mbps(12000, '1920x1080', 90),
  p1080_20mbps(20000, '1920x1080', 100);

  const TranscodeQualityPreset(this.videoBitrateKbps, this.videoResolution, this.videoQuality);

  final int? videoBitrateKbps;
  final String? videoResolution;
  final int? videoQuality;

  bool get isOriginal => this == TranscodeQualityPreset.original;

  int? get resolutionHeight {
    final r = videoResolution;
    if (r == null) return null;
    final parts = r.split('x');
    if (parts.length != 2) return null;
    return int.tryParse(parts[1]);
  }

  bool coversSource({required int? bitrateKbps, required int? heightPx}) {
    final capKbps = videoBitrateKbps;
    final capHeight = resolutionHeight;
    if (capKbps == null || capHeight == null) return false;
    if (bitrateKbps == null || bitrateKbps <= 0 || heightPx == null || heightPx <= 0) return false;
    return bitrateKbps <= capKbps && heightPx <= capHeight;
  }

  static final List<TranscodeQualityPreset> displayOrder = List.unmodifiable([
    original,
    ...values.where((p) => !p.isOriginal).toList().reversed,
  ]);

  static TranscodeQualityPreset resolveStartupDefault({
    required bool serverSupportsTranscoding,
    required bool onCellularOnly,
    required TranscodeQualityPreset? cellularDefault,
    required TranscodeQualityPreset generalDefault,
  }) {
    if (!serverSupportsTranscoding) return original;
    if (onCellularOnly && cellularDefault != null) return cellularDefault;
    return generalDefault;
  }
}

enum TranscodeDecisionOutcome {
  transcodeOk,

  directPlayOnly,

  failed,
}
