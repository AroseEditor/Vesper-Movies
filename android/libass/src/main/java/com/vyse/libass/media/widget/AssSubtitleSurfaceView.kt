package com.vyse.libass.media.widget

import android.app.ActivityManager
import android.content.Context
import android.graphics.PixelFormat
import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.media3.common.util.UnstableApi
import com.vyse.libass.media.AssHandler

@UnstableApi
class AssSubtitleSurfaceView(
  context: Context,
  private val assHandler: AssHandler
) : SurfaceView(context),
  SurfaceHolder.Callback {

  private var pipeline: AssAtlasPipeline? = null
  private var preSwapProbe: ((Long) -> Unit)? = null

  init {
    setZOrderMediaOverlay(true)
    holder.setFormat(PixelFormat.TRANSLUCENT)
    holder.addCallback(this)
  }

  fun setPreSwapProbe(hook: ((Long) -> Unit)?) {
    preSwapProbe = hook
    pipeline?.preSwapProbe = hook
  }

  fun requestRender(presentationTimeUs: Long, releaseTimeNs: Long) {
    pipeline?.requestRender(presentationTimeUs, releaseTimeNs)
  }

  fun invalidateSubtitles() {
    pipeline?.invalidate()
  }

  val swapCount: Long get() = pipeline?.swapCount ?: 0L

  val lateSwapCount: Long get() = pipeline?.lateSwapCount ?: 0L

  val maxLateMs: Long get() = pipeline?.maxLateMs ?: 0L

  val renderCount: Long get() = pipeline?.renderCount ?: 0L

  val changedRenderCount: Long get() = pipeline?.changedRenderCount ?: 0L

  val overflowCount: Long get() = pipeline?.overflowCount ?: 0L

  val lastLibassMs: Long get() = pipeline?.lastLibassMs ?: 0L

  val maxLibassMs: Long get() = pipeline?.maxLibassMs ?: 0L

  val libassMsHistogram: List<Long> get() = pipeline?.libassMsHistogram ?: emptyList()

  val specHits: Long get() = pipeline?.specHits ?: 0L

  val specMisses: Long get() = pipeline?.specMisses ?: 0L

  val specSkips: Long get() = pipeline?.specSkips ?: 0L

  val blankClearCount: Long get() = pipeline?.blankClearCount ?: 0L

  val prefetchCount: Long get() = pipeline?.prefetchCount ?: 0L

  val coalescedRequestCount: Long get() = pipeline?.coalescedRequestCount ?: 0L

  val staleGenerationCount: Long get() = pipeline?.staleGenerationCount ?: 0L

  val supersededBeforeSwapCount: Long get() = pipeline?.supersededBeforeSwapCount ?: 0L

  val staleBeforeSwapCount: Long get() = pipeline?.staleBeforeSwapCount ?: 0L

  val minLeadChangedMs: Long? get() = pipeline?.minLeadChangedMs?.takeIf { it != Long.MAX_VALUE }

  val phaseLeadMs: Long get() = pipeline?.phaseLeadMs ?: 0L

  val lastSwapLeadMs: Long get() = pipeline?.lastSwapLeadMs ?: 0L

  val lastSwapHeadroomMs: Long get() = pipeline?.lastSwapHeadroomMs ?: 0L

  val lastScheduledSleepMs: Long get() = pipeline?.lastScheduledSleepMs ?: 0L

  val swapLeadMs: Long get() = pipeline?.swapLeadMs ?: 0L

  val presentTimingEnabled: Boolean get() = pipeline?.presentTimingEnabled ?: false

  val presentSource: String get() = pipeline?.presentSource ?: "off:no-pipeline"

  val lastPresentErrorMs: Long? get() = pipeline?.lastPresentErrorMs.takeIf { presentMeasuredCount > 0 }

  val worstPresentErrorMs: Long? get() = pipeline?.worstPresentErrorMs.takeIf { presentMeasuredCount > 0 }

  val presentMeasuredCount: Long get() = pipeline?.presentMeasuredCount ?: 0L

  val presentInvalidCount: Long get() = pipeline?.presentInvalidCount ?: 0L

  val presentDroppedCount: Long get() = pipeline?.presentDroppedCount ?: 0L

  val presentErrorHistogram: List<Long> get() = pipeline?.presentErrorHistogram ?: emptyList()

  override fun surfaceCreated(holder: SurfaceHolder) {
    val rect = holder.surfaceFrame
    assHandler.setOverlaySurfaceSize(rect.width(), rect.height())
    val lowRam = (context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)
      ?.isLowRamDevice ?: false
    val refreshRate = display?.refreshRate?.takeIf { it >= 1f } ?: 60f
    pipeline = AssAtlasPipeline(holder.surface, rect.width(), rect.height(), assHandler, lowRam, refreshRate)
      .also {
        it.preSwapProbe = preSwapProbe
        it.start()
      }
  }

  override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
    assHandler.setOverlaySurfaceSize(width, height)
    pipeline?.onSurfaceSizeChanged(width, height)
  }

  override fun surfaceDestroyed(holder: SurfaceHolder) {
    pipeline?.releaseAndWait()
    pipeline = null
  }
}
