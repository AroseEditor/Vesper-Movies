package com.vyse.player.exoplayer

internal object LoadControlPolicy {
  private const val MIB = 1024 * 1024

  const val MEDIA3_DEFAULT_TARGET_BYTES = 2200 * 64 * 1024

  const val MIN_TARGET_BYTES = 32 * MIB

  const val BUFFER_FOR_PLAYBACK_MS = 1_000

  const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 5_000

  private const val BUDGET_DIVISOR = 4

  private const val LOW_MEMORY_MB = 2048

  private const val AUTO_MIN_BUFFER_LOW_MEMORY_MS = 15_000
  private const val AUTO_MAX_BUFFER_LOW_MEMORY_MS = 50_000
  private const val AUTO_MIN_BUFFER_MS = 30_000
  private const val AUTO_MAX_BUFFER_MS = 60_000

  enum class BufferTier(val minBufferMs: Int, val maxBufferMs: Int) {
    AUTO(0, 0),

    LARGE(50_000, 120_000),

    EXTRA_LARGE(80_000, 240_000);

    companion object {
      fun fromWire(value: String?): BufferTier = when (value) {
        "large" -> LARGE
        "extra_large" -> EXTRA_LARGE
        else -> AUTO
      }
    }
  }

  data class BufferDurations(val minBufferMs: Int, val maxBufferMs: Int)

  fun bufferDurations(tier: BufferTier, availableMB: Int): BufferDurations {
    val playStartFloor = maxOf(BUFFER_FOR_PLAYBACK_MS, BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS)
    val (rawMin, rawMax) = if (tier == BufferTier.AUTO) {
      if (availableMB <= LOW_MEMORY_MB) {
        AUTO_MIN_BUFFER_LOW_MEMORY_MS to AUTO_MAX_BUFFER_LOW_MEMORY_MS
      } else {
        AUTO_MIN_BUFFER_MS to AUTO_MAX_BUFFER_MS
      }
    } else {
      tier.minBufferMs to tier.maxBufferMs
    }
    val minBufferMs = rawMin.coerceAtLeast(playStartFloor)
    return BufferDurations(minBufferMs, rawMax.coerceAtLeast(minBufferMs))
  }

  fun autoTargetBufferBytes(largeHeapMB: Int, availableMB: Int): Int {
    var budget = MEDIA3_DEFAULT_TARGET_BYTES.toLong()
    if (largeHeapMB > 0) budget = minOf(budget, largeHeapMB.toLong() / BUDGET_DIVISOR * MIB)
    if (availableMB > 0) budget = minOf(budget, availableMB.toLong() / BUDGET_DIVISOR * MIB)
    return maxOf(budget, MIN_TARGET_BYTES.toLong()).toInt()
  }

  fun readAheadSeconds(targetBufferBytes: Int, bitrateBps: Long): Double? {
    if (bitrateBps <= 0L) return null
    return targetBufferBytes * 8.0 / bitrateBps
  }
}
