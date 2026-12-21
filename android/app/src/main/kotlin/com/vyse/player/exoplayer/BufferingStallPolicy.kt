package com.vyse.player.exoplayer

internal object BufferingStallPolicy {

  const val CHECK_INTERVAL_MS = 2_000L

  const val STALL_TIMEOUT_MS = 12_000L

  const val PROGRESS_EPSILON_MS = 250L

  const val MIN_BUFFER_AHEAD_MS = LoadControlPolicy.BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS + 2_000L

  enum class Verdict {
    HEALTHY,

    WAITING,

    STARVED,

    STALLED
  }

  fun evaluate(
    elapsedMs: Long,
    baselinePositionMs: Long,
    currentPositionMs: Long,
    bufferedPositionMs: Long,
    playbackSpeed: Float = 1f,
    loadControlReady: Boolean? = null,
    loading: Boolean = true
  ): Verdict {
    val speed = if (playbackSpeed > 0f) playbackSpeed else 1f
    val bufferedPlayoutMs = ((bufferedPositionMs - currentPositionMs) / speed).toLong()
    val readyToPlay = loadControlReady == true || !loading || bufferedPlayoutMs >= MIN_BUFFER_AHEAD_MS
    return when {
      currentPositionMs - baselinePositionMs >= PROGRESS_EPSILON_MS -> Verdict.HEALTHY
      !readyToPlay -> Verdict.STARVED
      elapsedMs < STALL_TIMEOUT_MS -> Verdict.WAITING
      else -> Verdict.STALLED
    }
  }

  fun resetsStallClock(verdict: Verdict): Boolean = verdict == Verdict.HEALTHY || verdict == Verdict.STARVED
}
