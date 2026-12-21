library;

const int _ticksPerMs = 10_000;

int? jellyfinTicksToMs(Object? ticks) {
  if (ticks is num) return ticks ~/ _ticksPerMs;
  return null;
}

int msToJellyfinTicks(int ms) => ms * _ticksPerMs;

int? jellyfinIsoToEpochSeconds(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final dt = DateTime.tryParse(iso);
  if (dt == null) return null;
  return dt.millisecondsSinceEpoch ~/ 1000;
}

String? jellyfinIsoToYmd(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final i = iso.indexOf('T');
  return i > 0 ? iso.substring(0, i) : iso;
}
