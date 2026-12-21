package com.vyse.player.mpv

import android.content.ComponentCallbacks2

data class DemuxerBudget(val aheadBytes: Long, val backBytes: Long) {
  val totalBytes: Long get() = aheadBytes + backBytes

  fun narrowedTo(wanted: DemuxerBudget): DemuxerBudget = DemuxerBudget(aheadBytes = minOf(aheadBytes, wanted.aheadBytes), backBytes = minOf(backBytes, wanted.backBytes))

  fun widenedToward(steady: DemuxerBudget): DemuxerBudget? = when {
    aheadBytes < steady.aheadBytes -> {
      val rung = TIERS.firstOrNull { it.aheadBytes > aheadBytes }?.aheadBytes ?: steady.aheadBytes
      copy(aheadBytes = minOf(rung, steady.aheadBytes))
    }
    backBytes < steady.backBytes -> copy(backBytes = steady.backBytes)
    else -> null
  }

  fun canWiden(next: DemuxerBudget, availMemBytes: Long, thresholdBytes: Long, lowMemory: Boolean): Boolean {
    if (lowMemory) return false
    val threshold = if (thresholdBytes > 0) thresholdBytes else UNKNOWN_THRESHOLD_BYTES
    return availMemBytes - threshold >= RESTORE_HEADROOM_FACTOR * (next.totalBytes - totalBytes)
  }

  companion object {
    private const val MIB = 1024L * 1024L

    private const val TIGHT_TIER_MAX_MB = 256
    private const val MID_TIER_MAX_MB = 512

    private val TIERS = listOf(
      DemuxerBudget(aheadBytes = 32 * MIB, backBytes = 16 * MIB),
      DemuxerBudget(aheadBytes = 64 * MIB, backBytes = 32 * MIB),
      DemuxerBudget(aheadBytes = 100 * MIB, backBytes = 48 * MIB)
    )

    const val RESTORE_POLL_MS = 30_000L

    const val RESTORE_QUIET_MS = 60_000L

    private const val RESTORE_HEADROOM_FACTOR = 4L

    private const val UNKNOWN_THRESHOLD_BYTES = 256L * 1024L * 1024L

    private const val CRITICAL_AHEAD_BYTES = 32L * 1024L * 1024L

    private const val CRITICAL_AHEAD_SECONDS = 6

    private const val MIN_MEASURABLE_CACHE_SECONDS = 1.0

    fun forHeapClassMB(largeMemoryClassMB: Int): DemuxerBudget? = when {
      largeMemoryClassMB <= 0 -> null
      largeMemoryClassMB <= TIGHT_TIER_MAX_MB -> TIERS[0]
      largeMemoryClassMB <= MID_TIER_MAX_MB -> TIERS[1]
      else -> TIERS[2]
    }

    fun forTrimLevel(largeMemoryClassMB: Int, level: Int, streamByteRate: Long = 0L): DemuxerBudget? {
      val steady = forHeapClassMB(largeMemoryClassMB) ?: return null
      return when (level) {
        ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL,
        ComponentCallbacks2.TRIM_MEMORY_COMPLETE -> DemuxerBudget(
          aheadBytes = criticalAheadBytes(steady.aheadBytes, streamByteRate),
          backBytes = 0
        )
        ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW,
        ComponentCallbacks2.TRIM_MEMORY_BACKGROUND,
        ComponentCallbacks2.TRIM_MEMORY_MODERATE -> steady.copy(backBytes = 0)
        else -> null
      }
    }

    fun criticalAheadBytes(steadyAheadBytes: Long, streamByteRate: Long): Long = minOf(maxOf(CRITICAL_AHEAD_BYTES, streamByteRate * CRITICAL_AHEAD_SECONDS), steadyAheadBytes)

    fun streamByteRate(cachedBytes: Long, cachedSeconds: Double, fileBytes: Long, fileSeconds: Double): Long {
      val cached = if (cachedBytes > 0 && cachedSeconds >= MIN_MEASURABLE_CACHE_SECONDS) {
        (cachedBytes / cachedSeconds).toLong()
      } else {
        0L
      }
      val average = if (fileBytes > 0 && fileSeconds > 0.0) (fileBytes / fileSeconds).toLong() else 0L
      return maxOf(cached, average)
    }
  }
}
