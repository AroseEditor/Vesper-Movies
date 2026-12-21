package com.vyse.player.shared

import android.app.Activity
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.view.Display
import android.view.WindowManager
import androidx.annotation.RequiresApi

class FrameRateManager(
  private val activity: Activity,
  private val handler: Handler,
  private val log: (String) -> Unit = { message -> PlayerDebugLog.d(TAG) { message } }
) {
  companion object {
    private const val TAG = "FrameRateManager"
    private const val DISPLAY_SETTLE_MS = 2000L
    private const val WATCHDOG_MARGIN_MS = 3000L

    private const val HDR_EXIT_SETTLE_MS = 400L
  }

  private var currentVideoFps: Float = 0f
  private var currentVideoWidth: Int = 0
  private var currentVideoHeight: Int = 0
  private var currentMatchResolution: Boolean = false
  private var displayListener: DisplayManager.DisplayListener? = null
  private var pendingSettleRunnable: Runnable? = null
  private var watchdogRunnable: Runnable? = null
  private var pendingCompletion: ((switched: Boolean) -> Unit)? = null

  private val restoreHandler = Handler(android.os.Looper.getMainLooper())
  private var pendingRestoreRunnable: Runnable? = null

  private fun getDisplayManager(): DisplayManager = activity.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager

  fun setVideoFrameRate(
    fps: Float,
    videoDurationMs: Long,
    extraDelayMs: Long,
    videoWidth: Int = 0,
    videoHeight: Int = 0,
    matchResolution: Boolean = false,
    onComplete: (switched: Boolean) -> Unit
  ) {
    cancelPendingRestore()
    currentVideoFps = fps
    currentVideoWidth = videoWidth
    currentVideoHeight = videoHeight
    currentMatchResolution = matchResolution
    val hasResolutionTarget = matchResolution && videoWidth > 0 && videoHeight > 0
    if (fps <= 0f && !hasResolutionTarget) {
      PlayerDebugLog.d(TAG) { "setVideoFrameRate: no usable target (fps=$fps, video=${videoWidth}x$videoHeight), skipping" }
      onComplete(false)
      return
    }

    log(
      "request fps=$fps, duration=${videoDurationMs}ms, extraDelayMs=$extraDelayMs, " +
        "video=${videoWidth}x$videoHeight, matchResolution=$matchResolution, " +
        "API=${Build.VERSION.SDK_INT}, currentMode=${currentModeDescription()}"
    )

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
      setDisplayMode(fps, extraDelayMs, onComplete)
    } else {
      onComplete(false)
    }
  }

  fun clearVideoFrameRate(hdrActive: Boolean = false) {
    PlayerDebugLog.d(TAG) { "clearVideoFrameRate(hdrActive=$hdrActive)" }
    currentVideoFps = 0f
    firePendingCompletion("clear", switched = false)
    cancelPendingRestore()
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
    if ((activity.window?.attributes?.preferredDisplayModeId ?: 0) == 0) return
    if (hdrActive) {
      val restore = Runnable {
        pendingRestoreRunnable = null
        PlayerDebugLog.d(TAG) { "restoring default display mode after HDR exit" }
        restorePreferredDisplayMode()
      }
      pendingRestoreRunnable = restore
      restoreHandler.postDelayed(restore, HDR_EXIT_SETTLE_MS)
    } else {
      restorePreferredDisplayMode()
    }
  }

  private fun restorePreferredDisplayMode() {
    val window = activity.window ?: return
    val attrs = window.attributes ?: return
    PlayerDebugLog.d(TAG) {
      "restorePreferredDisplayMode: preferredDisplayModeId=${attrs.preferredDisplayModeId} -> 0, " +
        "before currentMode=${currentModeDescription()}"
    }
    attrs.preferredDisplayModeId = 0
    window.attributes = attrs
    PlayerDebugLog.d(TAG) { "restorePreferredDisplayMode: applied, after currentMode=${currentModeDescription()}" }
  }

  private fun cancelPendingRestore() {
    pendingRestoreRunnable?.let { restoreHandler.removeCallbacks(it) }
    pendingRestoreRunnable = null
  }

  fun releasePending() {
    PlayerDebugLog.d(TAG) { "releasePending" }
    currentVideoFps = 0f
    firePendingCompletion("release", switched = false)
  }

  private fun cancelPendingCallbacks() {
    pendingSettleRunnable?.let { handler.removeCallbacks(it) }
    watchdogRunnable?.let { handler.removeCallbacks(it) }
    pendingSettleRunnable = null
    watchdogRunnable = null
  }

  private fun firePendingCompletion(reason: String, switched: Boolean) {
    cancelPendingCallbacks()
    displayListener?.let {
      getDisplayManager().unregisterDisplayListener(it)
      displayListener = null
    }
    val cb = pendingCompletion ?: return
    pendingCompletion = null
    log("complete reason=$reason, switched=$switched, currentMode=${currentModeDescription()}")
    cb(switched)
  }

  private fun registerDisplayListener(
    fps: Float,
    targetModeId: Int,
    startModeId: Int,
    extraDelayMs: Long,
    onComplete: (switched: Boolean) -> Unit
  ) {
    firePendingCompletion("superseded", switched = false)
    pendingCompletion = onComplete

    displayListener = object : DisplayManager.DisplayListener {
      override fun onDisplayAdded(displayId: Int) = Unit
      override fun onDisplayRemoved(displayId: Int) = Unit
      override fun onDisplayChanged(displayId: Int) {
        if (displayId != (currentDisplay()?.displayId ?: Display.DEFAULT_DISPLAY)) return
        if (!currentMatchesRequest(fps, targetModeId, startModeId)) {
          log("ignoring unrelated display change, currentMode=${currentModeDescription()}")
          return
        }
        getDisplayManager().unregisterDisplayListener(this)
        displayListener = null
        cancelPendingCallbacks()

        val settle = Runnable {
          firePendingCompletion("display settled", switched = currentMatchesRequest(fps, targetModeId, startModeId))
        }
        pendingSettleRunnable = settle
        handler.postDelayed(settle, DISPLAY_SETTLE_MS + extraDelayMs)
      }
    }
    getDisplayManager().registerDisplayListener(displayListener, handler)

    val watchdog = Runnable { firePendingCompletion("watchdog", switched = currentMatchesRequest(fps, targetModeId, startModeId)) }
    watchdogRunnable = watchdog
    handler.postDelayed(watchdog, DISPLAY_SETTLE_MS + extraDelayMs + WATCHDOG_MARGIN_MS)
  }

  private fun currentMatchesRequest(fps: Float, targetModeId: Int, startModeId: Int): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
    val current = currentDisplayMode() ?: return false
    if (current.modeId == startModeId) return false
    if (current.modeId == targetModeId) return true
    return DisplayModeSelector.matchRefreshRate(current.refreshRate, fps) != null
  }

  private fun currentModeDescription(): String = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
    describeMode(currentDisplayMode())
  } else {
    "unavailable"
  }

  fun describeDisplay(): String {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return "modes unavailable"
    val display = currentDisplay() ?: return "display unavailable"
    val supported = display.supportedModes ?: return "current=${describeMode(display.mode)} modes unavailable"
    return "current=${describeMode(display.mode)} supported=${describeSupportedModes(supported)}"
  }

  @RequiresApi(Build.VERSION_CODES.M)
  private fun currentDisplay(): Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
    activity.display
  } else {
    @Suppress("DEPRECATION")
    (activity.getSystemService(Context.WINDOW_SERVICE) as WindowManager).defaultDisplay
  }

  @RequiresApi(Build.VERSION_CODES.M)
  private fun currentDisplayMode(): Display.Mode? = currentDisplay()?.mode

  @RequiresApi(Build.VERSION_CODES.M)
  private fun describeMode(mode: Display.Mode?): String {
    if (mode == null) return "unknown"
    return "#${mode.modeId} ${mode.physicalWidth}x${mode.physicalHeight}@${mode.refreshRate}Hz"
  }

  @RequiresApi(Build.VERSION_CODES.M)
  private fun describeSupportedModes(modes: Array<Display.Mode>): String = modes.joinToString(prefix = "[", postfix = "]") { describeMode(it) }

  @RequiresApi(Build.VERSION_CODES.M)
  private fun Display.Mode.toModeInfo(): DisplayModeSelector.ModeInfo = DisplayModeSelector.ModeInfo(modeId, physicalWidth, physicalHeight, refreshRate)

  @RequiresApi(Build.VERSION_CODES.M)
  private fun setDisplayMode(fps: Float, extraDelayMs: Long, onComplete: (switched: Boolean) -> Unit) {
    log("setDisplayMode fps=$fps, matchResolution=$currentMatchResolution")
    val display = currentDisplay()
    if (display == null) {
      log("display unavailable")
      onComplete(false)
      return
    }

    val supportedModes = display.supportedModes
    if (supportedModes == null) {
      log("supported display modes unavailable")
      onComplete(false)
      return
    }
    val currentMode = display.mode
    log("supported modes=${describeSupportedModes(supportedModes)}")

    val selection = DisplayModeSelector.findBestMode(
      fps,
      currentMode.toModeInfo(),
      supportedModes.map { it.toModeInfo() },
      currentVideoWidth,
      currentVideoHeight,
      currentMatchResolution
    )
    if (selection == null) {
      val cleanMultiple = supportedModes.any { DisplayModeSelector.matchRefreshRate(it.refreshRate, fps) != null }
      val lowestRate = supportedModes.minOfOrNull { it.refreshRate }
      log(
        "no matching display mode for ${fps}fps at ${currentMode.physicalWidth}x${currentMode.physicalHeight} " +
          "(video=${currentVideoWidth}x$currentVideoHeight, matchResolution=$currentMatchResolution)" +
          (if (cleanMultiple) "" else "; no exposed mode is a clean multiple of ${fps}fps") +
          " (lowest exposed rate=${lowestRate}Hz)"
      )
      onComplete(false)
      return
    }

    val modeToUse = supportedModes.firstOrNull { it.modeId == selection.mode.modeId }
    if (modeToUse == null) {
      log("selected mode #${selection.mode.modeId} disappeared from supported modes")
      onComplete(false)
      return
    }
    val window = activity.window
    if (modeToUse.modeId == currentMode.modeId) {
      if (window != null && window.attributes.preferredDisplayModeId != modeToUse.modeId) {
        log("current mode already matches ${fps}fps (${selection.reason}), pinning it")
        window.attributes = window.attributes.apply { preferredDisplayModeId = modeToUse.modeId }
      } else {
        log("current mode already matches ${fps}fps (${selection.reason}), no switch needed")
      }
      onComplete(false)
      return
    }

    log("switching to ${describeMode(modeToUse)} for ${fps}fps (${selection.reason})")
    if (window == null) {
      log("window unavailable")
      onComplete(false)
      return
    }
    registerDisplayListener(fps, modeToUse.modeId, currentMode.modeId, extraDelayMs, onComplete)
    window.attributes = window.attributes.apply { preferredDisplayModeId = modeToUse.modeId }
  }
}
