class PollTerminatedSignal implements Exception {
  const PollTerminatedSignal();
}

Future<T?> pollWithBackoff<T>({
  required Future<T?> Function() probe,
  required DateTime endTime,
  bool Function()? shouldCancel,
  Duration initial = const Duration(seconds: 1),
  Duration maxBackoff = const Duration(seconds: 5),
}) async {
  var backoff = initial;
  while (DateTime.now().isBefore(endTime)) {
    if (shouldCancel?.call() ?? false) return null;
    try {
      final result = await probe();
      if (result != null) return result;
    } on PollTerminatedSignal {
      return null;
    }
    await Future.delayed(backoff);
    final next = backoff * 2;
    backoff = next > maxBackoff ? maxBackoff : next;
  }
  return null;
}
