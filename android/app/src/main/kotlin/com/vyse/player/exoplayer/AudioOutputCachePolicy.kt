package com.vyse.player.exoplayer

internal object AudioOutputCachePolicy {

  const val MIN_SDK_INT = 25

  fun mayCache(encoding: Int, isOffload: Boolean, sdkInt: Int): Boolean {
    if (sdkInt < MIN_SDK_INT) return false
    if (isOffload) return false
    return isPcmEncoding(encoding)
  }
}
