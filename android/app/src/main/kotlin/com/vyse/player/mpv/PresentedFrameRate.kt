package com.vyse.player.mpv

internal object PresentedFrameRate {
  fun presentsFields(containerFps: Double, estimatedFps: Double?, deinterlaceActive: Boolean): Boolean {
    if (deinterlaceActive) return true
    if (containerFps <= 0.0 || estimatedFps == null || estimatedFps <= 0.0) return false
    val ratio = estimatedFps / containerFps
    return ratio > 1.7 && ratio < 2.3
  }

  fun rateFactor(containerFps: Double, estimatedFps: Double?, deinterlaceActive: Boolean, ivtcActive: Boolean): Float = when {
    ivtcActive -> IVTC_RATE_FACTOR
    presentsFields(containerFps, estimatedFps, deinterlaceActive) -> 2f
    else -> 1f
  }

  const val IVTC_RATE_FACTOR = 0.8f
}
