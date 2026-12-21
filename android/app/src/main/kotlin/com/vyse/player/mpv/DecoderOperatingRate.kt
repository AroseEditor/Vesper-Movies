package com.vyse.player.mpv

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

internal class DecoderOperatingRate {
  private var containerFps = 0.0
  private var codecMaxFps: Int? = null
  private var playbackSpeed = 1.0
  private var pinned = false

  fun pin() {
    pinned = true
  }

  fun onFile(containerFps: Double, codecMaxFps: Int?): Int? {
    this.containerFps = containerFps
    this.codecMaxFps = codecMaxFps
    return current()
  }

  fun onSpeed(speed: Double): Int? {
    if (!speed.isFinite() || speed <= 0.0 || speed == playbackSpeed) return null
    playbackSpeed = speed
    return current()
  }

  private fun current(): Int? = if (pinned) null else rate(containerFps, playbackSpeed, codecMaxFps)

  companion object {
    const val FLOOR_FPS = 60.0

    const val HEADROOM = 2.0

    const val CEILING_FPS = 240

    fun rate(containerFps: Double, playbackSpeed: Double, codecMaxFps: Int?): Int {
      val fps = if (containerFps > 0.0) containerFps else 0.0
      val upper = min(codecMaxFps?.takeIf { it > 0 } ?: CEILING_FPS, CEILING_FPS)
      return min(ceil(max(HEADROOM * fps, FLOOR_FPS) * playbackSpeed).toInt(), upper)
    }
  }
}
