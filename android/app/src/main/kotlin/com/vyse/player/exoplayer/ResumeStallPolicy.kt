package com.vyse.player.exoplayer

import androidx.media3.common.C

internal object ResumeStallPolicy {
  const val DEFAULT_CHECK_WINDOW_MS = 1000L

  const val MIN_FRAME_INTERVALS = 4

  const val FALLBACK_FPS = 24f

  const val SEEK_BACK_MS = 250L

  const val MAX_RECHECKS = 2

  const val MAX_RECOVERIES_PER_SESSION = 5

  enum class Verdict { HEALTHY, RECHECK, SKIP_NEAR_EOF, STALLED }

  fun checkWindowMs(formatFps: Float?, detectedFps: Float?, speed: Float): Long {
    val fps = formatFps?.takeIf { it > 1f } ?: detectedFps?.takeIf { it > 1f } ?: FALLBACK_FPS
    val frameIntervalMs = (1000f / fps / speed.coerceAtLeast(0.25f)).toLong()
    return maxOf(DEFAULT_CHECK_WINDOW_MS, MIN_FRAME_INTERVALS * frameIntervalMs)
  }

  fun evaluate(
    baselineFrames: Int,
    currentFrames: Int,
    baselinePositionMs: Long,
    currentPositionMs: Long,
    durationMs: Long,
    windowMs: Long
  ): Verdict = when {
    currentFrames != baselineFrames -> Verdict.HEALTHY
    currentPositionMs - baselinePositionMs < windowMs / 2 -> Verdict.RECHECK
    durationMs != C.TIME_UNSET && durationMs - currentPositionMs < 2 * windowMs -> Verdict.SKIP_NEAR_EOF
    else -> Verdict.STALLED
  }
}
