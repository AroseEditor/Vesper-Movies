import '../utils/json_utils.dart';

class CaptureBuffer {
  final double startedAt;
  final double seekStartSeconds;
  final double seekEndSeconds;

  const CaptureBuffer({required this.startedAt, required this.seekStartSeconds, required this.seekEndSeconds});

  int get seekableStartEpoch => (startedAt + seekStartSeconds).round();

  int get seekableEndEpoch => (startedAt + seekEndSeconds).round();

  int get seekableDurationSeconds => (seekEndSeconds - seekStartSeconds).round();

  static CaptureBuffer? fromTranscodeSession(Map<String, dynamic> session) {
    final timeStamp = flexibleDouble(session['timeStamp']);
    final minOffset = flexibleDouble(session['minOffsetAvailable']);
    final maxOffset = flexibleDouble(session['maxOffsetAvailable']);
    if (timeStamp == null || minOffset == null || maxOffset == null) return null;
    return CaptureBuffer(startedAt: timeStamp, seekStartSeconds: minOffset, seekEndSeconds: maxOffset);
  }

  @override
  String toString() =>
      'CaptureBuffer(startedAt: $startedAt, seek: $seekStartSeconds..$seekEndSeconds, '
      'range: $seekableStartEpoch..$seekableEndEpoch)';
}
