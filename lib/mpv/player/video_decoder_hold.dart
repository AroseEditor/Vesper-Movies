typedef DemuxedVideoFormat = ({double? fps, int width, int height});

class VideoDecoderHold {
  VideoDecoderHold({required this.format, required Future<void> Function() release}) : _release = release;

  final Future<DemuxedVideoFormat?> format;

  final Future<void> Function() _release;

  Future<void> release() => _release();
}
