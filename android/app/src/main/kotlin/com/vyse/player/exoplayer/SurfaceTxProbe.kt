package com.vyse.player.exoplayer

import android.view.SurfaceControl
import androidx.annotation.Keep

@Keep
object SurfaceTxProbe {
  init {
    System.loadLibrary("asskt")
  }

  const val SOURCE_VIDEO = 0
  const val SOURCE_OVERLAY = 1

  @Volatile
  @JvmStatic
  var sink: ((Long, Long, Long, Int, Int, Int, Long) -> Unit)? = null

  @JvmStatic
  external fun nativeAttach(transaction: SurfaceControl.Transaction, tag: Long, source: Int)

  @Keep
  @JvmStatic
  fun onResult(
    tag: Long,
    latchNs: Long,
    releaseNs: Long,
    surfaceCount: Int,
    fenceState: Int,
    source: Int,
    callbackNs: Long
  ) {
    val s = sink ?: return
    s.invoke(tag, latchNs, releaseNs, surfaceCount, fenceState, source, callbackNs)
  }
}
