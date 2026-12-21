package com.vyse.player.exoplayer

import androidx.media3.common.C

internal object EndOfStreamPolicy {
  const val STALL_TIMEOUT_MS = 10_000

  const val FRAME_STALL_MS = 5_000L

  const val FALLBACK_END_GUARD_MS = 1_000L

  fun isFinishedFile(
    hasPlaybackOutput: Boolean,
    hasVideoOutput: Boolean,
    isLive: Boolean,
    durationMs: Long,
    positionMs: Long,
    frameStallMs: Long
  ): Boolean = hasPlaybackOutput &&
    !isLive &&
    durationMs != C.TIME_UNSET &&
    durationMs > 0L &&
    positionMs >= durationMs &&
    (!hasVideoOutput || frameStallMs >= FRAME_STALL_MS)

  fun fallbackStartPositionMs(positionMs: Long, durationMs: Long, isLive: Boolean): Long {
    if (isLive || durationMs == C.TIME_UNSET || durationMs <= 0L) return positionMs.coerceAtLeast(0L)
    return positionMs.coerceIn(0L, (durationMs - FALLBACK_END_GUARD_MS).coerceAtLeast(0L))
  }
}
