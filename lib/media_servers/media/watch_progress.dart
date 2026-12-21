bool isWatchedProgress({required int positionMs, required int durationMs, required double threshold}) {
  if (durationMs <= 0) return false;
  return positionMs / durationMs >= threshold;
}
