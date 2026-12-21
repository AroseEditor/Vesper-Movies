package com.vyse.player.exoplayer

internal object DecoderHangPolicy {

  const val CHECK_INTERVAL_MS = 1_000L

  const val HANG_TIMEOUT_MS = 5_000L

  const val MIN_BUFFER_AHEAD_MS: Long = LoadControlPolicy.BUFFER_FOR_PLAYBACK_MS.toLong()

  enum class Verdict {
    DECODING,

    STARVED,

    WAITING,

    HUNG
  }

  fun isFed(inputQueued: Int, bufferedAheadMs: Long): Boolean = inputQueued > 0 && bufferedAheadMs >= MIN_BUFFER_AHEAD_MS

  fun evaluate(fedForMs: Long, inputQueued: Int, outputTotal: Int, bufferedAheadMs: Long): Verdict = when {
    outputTotal > 0 -> Verdict.DECODING
    !isFed(inputQueued, bufferedAheadMs) -> Verdict.STARVED
    fedForMs < HANG_TIMEOUT_MS -> Verdict.WAITING
    else -> Verdict.HUNG
  }
}
