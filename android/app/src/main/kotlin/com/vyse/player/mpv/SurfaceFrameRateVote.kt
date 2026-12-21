package com.vyse.player.mpv

import android.os.Build
import android.util.Log
import android.view.Surface
import com.vyse.player.shared.PlayerDebugLog

internal class SurfaceFrameRateVote(
  private val setFrameRate: (Surface, Float) -> Unit = ::setSurfaceFrameRate
) {
  private var surface: Surface? = null
  private var mediaFrameRate = 0f
  private var rateFactor = 1f
  private var playbackSpeed = 1f
  private var started = false

  private var votedFrameRate = 0f

  fun onSurfaceChanged(surface: Surface?) {
    if (this.surface === surface) return
    clear()
    this.surface = surface
    update(force = true)
  }

  fun onMediaFrameRate(fps: Float) {
    val next = if (fps.isFinite() && fps > 0f) fps else 0f
    if (mediaFrameRate == next) return
    mediaFrameRate = next
    update(force = false)
  }

  fun onPresentedRateFactor(factor: Float) {
    val next = if (factor.isFinite() && factor > 0f) factor else 1f
    if (rateFactor == next) return
    rateFactor = next
    update(force = false)
  }

  fun onPlaybackSpeed(speed: Float) {
    val next = if (speed.isFinite() && speed > 0f) speed else 1f
    if (playbackSpeed == next) return
    playbackSpeed = next
    update(force = false)
  }

  fun onStarted() {
    if (started) return
    started = true
    update(force = false)
  }

  fun onStopped() {
    if (!started) return
    started = false
    clear()
  }

  private fun update(force: Boolean) {
    val target = surface ?: return
    val presentedFrameRate = mediaFrameRate * rateFactor
    val rate = if (started && presentedFrameRate > 0f) presentedFrameRate * playbackSpeed else 0f
    if (!force && rate == votedFrameRate) return
    votedFrameRate = rate
    setFrameRate(target, rate)
  }

  private fun clear() {
    val target = surface ?: return
    if (votedFrameRate == 0f) return
    votedFrameRate = 0f
    setFrameRate(target, 0f)
  }

  companion object {
    private const val TAG = "SurfaceFrameRateVote"

    @Volatile private var apiGateLogged = false

    private fun setSurfaceFrameRate(surface: Surface, frameRate: Float) {
      if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
        if (!apiGateLogged) {
          apiGateLogged = true
          Log.i(TAG, "Surface.setFrameRate unavailable below API 30 (SDK=${Build.VERSION.SDK_INT})")
        }
        return
      }
      if (!surface.isValid) return
      val compatibility = if (frameRate == 0f) Surface.FRAME_RATE_COMPATIBILITY_DEFAULT else Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE
      try {
        surface.setFrameRate(frameRate, compatibility)
        PlayerDebugLog.d(TAG) { "Surface.setFrameRate($frameRate, compatibility=$compatibility)" }
      } catch (e: IllegalStateException) {
        Log.w(TAG, "Surface.setFrameRate($frameRate) failed", e)
      }
    }
  }
}
