package com.vyse.player.exoplayer

internal object SlowLinkPolicy {

  const val READ_TIMEOUT_MS = 10_000L

  const val MAX_PATIENCE_MS = 600_000L

  data class Run(val bytes: Long, val errors: Int, val sinceMs: Long)

  fun next(previous: Run?, bytesLoaded: Long, nowMs: Long): Run =
    if (previous == null || bytesLoaded > previous.bytes) {
      Run(bytes = bytesLoaded, errors = 1, sinceMs = nowMs)
    } else {
      previous.copy(errors = previous.errors + 1)
    }

  fun stalledForMs(run: Run, nowMs: Long): Long = (nowMs - run.sinceMs).coerceAtLeast(0L) + READ_TIMEOUT_MS

  fun retries(slow: Boolean, run: Run, nowMs: Long, patienceMs: Long, usualRetries: Int): Boolean {
    if (run.errors <= usualRetries) return true
    return slow && patienceMs > 0L && stalledForMs(run, nowMs) < patienceMs
  }

  fun patienceMs(networkTimeout: String?): Long {
    val seconds = networkTimeout?.trim()?.toDoubleOrNull() ?: return 0L
    if (seconds.isNaN() || seconds <= 0.0) return 0L
    return (seconds * 1000.0).toLong().coerceIn(0L, MAX_PATIENCE_MS)
  }
}
