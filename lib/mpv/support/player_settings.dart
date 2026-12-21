
enum SubtitleRenderResolution { screen, video, threeQuarter, half, third, quarter }

extension SubtitleRenderResolutionScale on SubtitleRenderResolution {
  double get androidRenderScale => switch (this) {
    SubtitleRenderResolution.screen => 1.0,
    SubtitleRenderResolution.video => 1.0,
    SubtitleRenderResolution.threeQuarter => 0.75,
    SubtitleRenderResolution.half => 0.5,
    SubtitleRenderResolution.third => 1 / 3,
    SubtitleRenderResolution.quarter => 0.25,
  };
}

abstract final class PlayerSettings {
  static SubtitleRenderResolution subtitleRenderResolution = SubtitleRenderResolution.screen;

  static bool lowEndHardware = false;
}
