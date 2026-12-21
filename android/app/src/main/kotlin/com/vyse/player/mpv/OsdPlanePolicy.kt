package com.vyse.player.mpv

import kotlin.math.roundToInt

internal object OsdPlanePolicy {
  data class Size(val width: Int, val height: Int)

  fun fixedSizeFor(viewWidth: Int, viewHeight: Int, renderScale: Float): Size? {
    if (viewWidth <= 0 || viewHeight <= 0) return null
    if (!(renderScale > 0f) || renderScale >= 1f) return null
    return Size(
      width = scaledEven(viewWidth, renderScale),
      height = scaledEven(viewHeight, renderScale)
    )
  }

  private fun scaledEven(value: Int, scale: Float): Int {
    val scaled = (value * scale).roundToInt().coerceAtLeast(2)
    return scaled and 1.inv()
  }
}
