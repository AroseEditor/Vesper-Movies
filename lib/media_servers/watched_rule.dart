import 'media/watch_progress.dart';

class WatchedRule {
  WatchedRule(this.threshold);

  final double threshold;

  bool _before = false;
  bool _crossed = false;

  bool isWatched(Duration position, Duration duration) =>
      isWatchedProgress(positionMs: position.inMilliseconds, durationMs: duration.inMilliseconds, threshold: threshold);

  void delivered(Duration position, Duration duration) {
    if (duration <= Duration.zero) return;
    if (isWatched(position, duration)) {
      if (_before) _crossed = true;
    } else if (position > Duration.zero) {
      _before = true;
    }
  }

  bool get serverMarked => _crossed;
}
