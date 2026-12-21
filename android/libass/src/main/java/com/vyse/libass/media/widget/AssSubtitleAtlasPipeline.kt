package com.vyse.libass.media.widget

import android.opengl.EGL14
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES20
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Process
import android.util.Log
import android.view.Surface
import androidx.media3.common.C
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import com.vyse.libass.AssAtlasFrame
import com.vyse.libass.AssFrameTimestamps
import com.vyse.libass.media.AssHandler
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.locks.LockSupport

@UnstableApi
internal object AssAtlasPipelineConfig {
  internal const val TIMING_LOGS = false

  internal const val FALLBACK_ATLAS_W = 2048

  internal const val FALLBACK_ATLAS_H = 4096

  internal const val ATLAS_PIXEL_BUDGET = 16 * 1024 * 1024

  internal const val MAX_QUADS = 16384

  internal const val MAX_ATLAS_PAGES = 4

  internal const val BYTES_PER_VERTEX = 32
  internal const val BYTES_PER_QUAD = BYTES_PER_VERTEX * 6

  internal const val SPECULATION_ENABLED = true

  internal const val COMPOSITOR_PHASE_LEAD_ENABLED = false

  @Volatile
  internal var renderScale = 1.0f

  internal fun scaledForRender(px: Int): Int = if (renderScale == 1.0f) px else Math.round(px * renderScale)
}

internal class AtlasPayload(
  val slotIndex: Int,
  var atlasBuf: ByteBuffer,
  val vertexBuf: ByteBuffer,
  var pageCapacity: Int,
  var frame: AssAtlasFrame,
  var presentationTimeUs: Long,
  var releaseTimeNs: Long,
  var sourcePresentationTimeUs: Long = presentationTimeUs,
  var phaseLeadUs: Long = 0L,
  var contentSeq: Long = 0L,
  var requestSeq: Long = 0L,
  var stateGeneration: Long = 0L
) {
  fun growAtlas(pages: Int, atlasW: Int, atlasH: Int) {
    atlasBuf = ByteBuffer.allocateDirect(atlasW * atlasH * pages).order(ByteOrder.nativeOrder())
    pageCapacity = pages
  }
}

private class AtlasDrawSnapshot(
  val atlasBuf: ByteBuffer,
  val vertexBuf: ByteBuffer,
  val frame: AssAtlasFrame,
  val sourcePresentationTimeUs: Long,
  val presentationTimeUs: Long,
  val releaseTimeNs: Long,
  val phaseLeadUs: Long,
  val contentSeq: Long,
  val requestSeq: Long,
  val stateGeneration: Long
)

private fun AtlasPayload.snapshot(): AtlasDrawSnapshot = AtlasDrawSnapshot(
  atlasBuf = atlasBuf,
  vertexBuf = vertexBuf,
  frame = frame,
  sourcePresentationTimeUs = sourcePresentationTimeUs,
  presentationTimeUs = presentationTimeUs,
  releaseTimeNs = releaseTimeNs,
  phaseLeadUs = phaseLeadUs,
  contentSeq = contentSeq,
  requestSeq = requestSeq,
  stateGeneration = stateGeneration
)

internal class AtlasSlots(
  val payloads: Array<AtlasPayload>,
  val atlasW: Int,
  val atlasH: Int
)

@UnstableApi
internal class AssAtlasPipeline(
  surface: Surface,
  width: Int,
  height: Int,
  private val assHandler: AssHandler,
  lowRamDevice: Boolean = false,
  refreshRateHz: Float = 60f
) {
  private val surfaceWidth = width
  private val surfaceHeight = height

  var preSwapProbe: ((releaseTimeNs: Long) -> Unit)?
    get() = glThread.preSwapProbe
    set(value) {
      glThread.preSwapProbe = value
    }

  private val vsyncNs = (1_000_000_000.0 / (if (refreshRateHz >= 1f) refreshRateHz else 60f)).toLong()

  private val slotCount = if (lowRamDevice) 2 else 3
  private val speculationEnabled = AssAtlasPipelineConfig.SPECULATION_ENABLED && slotCount >= 3

  private val dimsResolved = java.util.concurrent.atomic.AtomicBoolean(false)
  private val dimsLatch = java.util.concurrent.CountDownLatch(1)

  @Volatile private var atlasW = 0

  @Volatile private var atlasH = 0

  private fun resolveAtlasDims(maxTextureSize: Int): Pair<Int, Int> {
    if (dimsResolved.compareAndSet(false, true)) {
      if (maxTextureSize < 4096) {
        atlasW = AssAtlasPipelineConfig.FALLBACK_ATLAS_W
        atlasH = AssAtlasPipelineConfig.FALLBACK_ATLAS_H
      } else {
        val w = if (surfaceWidth > 2048) 4096 else 2048
        atlasW = w
        atlasH = minOf(maxTextureSize, AssAtlasPipelineConfig.ATLAS_PIXEL_BUDGET / w)
      }
      if (AssAtlasPipelineConfig.TIMING_LOGS) {
        Log.d("AssAtlasPipeline", "atlas dims ${atlasW}x$atlasH (glMaxTexture=$maxTextureSize)")
      }
      dimsLatch.countDown()
    }
    return atlasW to atlasH
  }

  private var slots: AtlasSlots? = null

  private fun rendererStateGeneration(): Long = assHandler.render?.let {
    (System.identityHashCode(it).toLong() shl 32) or (it.stateGeneration.toLong() and 0xffffffffL)
  } ?: -1L

  private fun acquireSlots(): AtlasSlots {
    slots?.let { return it }
    if (!dimsLatch.await(1, java.util.concurrent.TimeUnit.SECONDS)) {
      resolveAtlasDims(0)
    }
    val w = atlasW
    val h = atlasH
    val payloads = Array(slotCount) { index ->
      AtlasPayload(
        slotIndex = index,
        atlasBuf = ByteBuffer.allocateDirect(w * h).order(ByteOrder.nativeOrder()),
        vertexBuf = ByteBuffer.allocateDirect(
          AssAtlasPipelineConfig.MAX_QUADS * AssAtlasPipelineConfig.BYTES_PER_QUAD
        ).order(ByteOrder.nativeOrder()),
        pageCapacity = 1,
        frame = AssAtlasFrame(0, 0, 0, 0, 0),
        presentationTimeUs = 0L,
        releaseTimeNs = C.TIME_UNSET
      )
    }
    return AtlasSlots(payloads, w, h).also { slots = it }
  }

  @Volatile private var glLastTakenSlot = -1

  private val pendingPayload = AtomicReference<AtlasPayload?>(null)
  private val latestReadyRequestSeq = AtomicLong(0L)
  private val glThread = AtlasGlThread(
    surface,
    width,
    height,
    assHandler,
    vsyncNs = vsyncNs,
    takePending = {
      pendingPayload.getAndSet(null)?.also { glLastTakenSlot = it.slotIndex }
    },
    latestReadyRequestSeq = { latestReadyRequestSeq.get() },
    currentStateGeneration = ::rendererStateGeneration,
    resolveAtlasDims = ::resolveAtlasDims
  )
  private val libassThread = AtlasLibassThread(
    assHandler,
    acquireSlots = ::acquireSlots,
    speculationEnabled = speculationEnabled,
    glTakenSlot = { glLastTakenSlot },
    stateGeneration = ::rendererStateGeneration,
    onFrameReady = { payload ->
      latestReadyRequestSeq.set(payload.requestSeq)
      pendingPayload.set(payload)
      glThread.triggerDraw()
    }
  )

  fun start() {
    if (AssAtlasPipelineConfig.TIMING_LOGS) {
      Log.d(
        "AssAtlasPipeline",
        "start surface=${surfaceWidth}x$surfaceHeight slots=$slotCount speculation=$speculationEnabled"
      )
    }
    glThread.start()
    libassThread.start()
  }

  fun requestRender(presentationTimeUs: Long, releaseTimeNs: Long) {
    libassThread.enqueue(presentationTimeUs, releaseTimeNs)
  }

  fun invalidate() {
    libassThread.invalidate()
  }

  fun onSurfaceSizeChanged(width: Int, height: Int) {
    glThread.onSurfaceSizeChanged(width, height)
  }

  val swapCount: Long get() = glThread.swapCount

  val lateSwapCount: Long get() = glThread.lateSwapCount

  val maxLateMs: Long get() = glThread.maxLateMs

  val renderCount: Long get() = libassThread.renderCount

  val changedRenderCount: Long get() = libassThread.changedRenderCount

  val overflowCount: Long get() = libassThread.overflowCount

  val lastLibassMs: Long get() = libassThread.lastLibassMs

  val maxLibassMs: Long get() = libassThread.maxLibassMs

  val libassMsHistogram: List<Long> get() = libassThread.histogramSnapshot()

  val specHits: Long get() = libassThread.specHits

  val specMisses: Long get() = libassThread.specMisses

  val specSkips: Long get() = libassThread.specSkips

  val blankClearCount: Long get() = libassThread.blankClearCount

  val prefetchCount: Long get() = libassThread.prefetchCount

  val coalescedRequestCount: Long get() = libassThread.coalescedRequestCount

  val staleGenerationCount: Long get() = libassThread.staleGenerationCount

  val supersededBeforeSwapCount: Long get() = glThread.supersededBeforeSwapCount

  val staleBeforeSwapCount: Long get() = glThread.staleBeforeSwapCount

  val minLeadChangedMs: Long get() = glThread.minLeadChangedMs

  val phaseLeadMs: Long get() = libassThread.phaseLeadUs / 1000

  val lastSwapLeadMs: Long get() = glThread.lastSwapLeadMs

  val lastSwapHeadroomMs: Long get() = glThread.lastSwapHeadroomMs

  val lastScheduledSleepMs: Long get() = glThread.lastScheduledSleepMs

  val swapLeadMs: Long get() = glThread.swapLeadNs / 1_000_000

  val presentTimingEnabled: Boolean get() = glThread.presentTimingEnabled

  val presentSource: String get() = glThread.presentSource

  val lastPresentErrorMs: Long get() = glThread.lastPresentErrorMs

  val worstPresentErrorMs: Long get() = glThread.worstPresentErrorMs

  val presentMeasuredCount: Long get() = glThread.presentMeasuredCount

  val presentInvalidCount: Long get() = glThread.presentInvalidCount

  val presentDroppedCount: Long get() = glThread.presentDroppedCount

  val presentErrorHistogram: List<Long> get() = glThread.presentErrorHistogram

  fun releaseAndWait() {
    libassThread.releaseAndWait()
    glThread.releaseAndWait()
  }
}

private fun postShutdownAndWait(
  handler: Handler,
  releaseWhat: Int,
  onReleased: () -> Unit
) {
  val latch = Object()
  synchronized(latch) {
    handler.obtainMessage(releaseWhat, Ack(latch, onReleased)).sendToTarget()
    try {
      latch.wait(1_000)
    } catch (_: InterruptedException) {
      Thread.currentThread().interrupt()
    }
  }
}

private class Ack(val latch: Any, val release: () -> Unit)

private class PhaseAdjustedFrame(
  val sourcePtsUs: Long,
  val renderPtsUs: Long,
  val releaseNs: Long,
  val phaseLeadUs: Long,
  val releaseLeadNs: Long
)

private class SubtitleFramePhaseEstimator {
  private val ptsDeltasUs = LongArray(DELTA_SAMPLES)
  private val releaseDeltasNs = LongArray(DELTA_SAMPLES)
  private var deltaCount = 0
  private var deltaIndex = 0
  private var lastPtsUs = UNSET
  private var lastReleaseNs = C.TIME_UNSET

  @Synchronized
  fun adjust(ptsUs: Long, releaseNs: Long): PhaseAdjustedFrame {
    if (!AssAtlasPipelineConfig.COMPOSITOR_PHASE_LEAD_ENABLED || releaseNs == C.TIME_UNSET) {
      return PhaseAdjustedFrame(ptsUs, ptsUs, releaseNs, 0L, 0L)
    }

    observe(ptsUs, releaseNs)
    if (deltaCount < MIN_DELTA_SAMPLES) {
      return PhaseAdjustedFrame(ptsUs, ptsUs, releaseNs, 0L, 0L)
    }

    val ptsLeadUs = median(ptsDeltasUs, deltaCount)
    val releaseLeadNs = median(releaseDeltasNs, deltaCount)
    return PhaseAdjustedFrame(
      sourcePtsUs = ptsUs,
      renderPtsUs = saturatedAdd(ptsUs, ptsLeadUs),
      releaseNs = saturatedAdd(releaseNs, releaseLeadNs),
      phaseLeadUs = ptsLeadUs,
      releaseLeadNs = releaseLeadNs
    )
  }

  private fun observe(ptsUs: Long, releaseNs: Long) {
    val prevPtsUs = lastPtsUs
    val prevReleaseNs = lastReleaseNs
    lastPtsUs = ptsUs
    lastReleaseNs = releaseNs
    if (prevPtsUs == UNSET || prevReleaseNs == C.TIME_UNSET) return

    val ptsDeltaUs = ptsUs - prevPtsUs
    val releaseDeltaNs = releaseNs - prevReleaseNs
    if (ptsDeltaUs <= 0 ||
      ptsDeltaUs > MAX_DELTA_US ||
      releaseDeltaNs <= 0 ||
      releaseDeltaNs > MAX_DELTA_NS
    ) {
      deltaCount = 0
      deltaIndex = 0
      return
    }

    ptsDeltasUs[deltaIndex] = ptsDeltaUs
    releaseDeltasNs[deltaIndex] = releaseDeltaNs
    deltaIndex = (deltaIndex + 1) % DELTA_SAMPLES
    if (deltaCount < DELTA_SAMPLES) deltaCount++
  }

  private fun median(values: LongArray, count: Int): Long {
    val copy = values.copyOfRange(0, count)
    copy.sort()
    return copy[count / 2]
  }

  private fun saturatedAdd(value: Long, delta: Long): Long = if (delta > 0 && value > Long.MAX_VALUE - delta) Long.MAX_VALUE else value + delta

  private companion object {
    const val UNSET = Long.MIN_VALUE
    const val DELTA_SAMPLES = 8
    const val MIN_DELTA_SAMPLES = 4
    const val MAX_DELTA_US = 250_000L
    const val MAX_DELTA_NS = 250_000_000L
  }
}

@UnstableApi
private class AtlasLibassThread(
  private val assHandler: AssHandler,
  private val acquireSlots: () -> AtlasSlots,
  private val speculationEnabled: Boolean,
  private val glTakenSlot: () -> Int,
  private val stateGeneration: () -> Long,
  private val onFrameReady: (AtlasPayload) -> Unit
) : HandlerThread(TAG, Process.THREAD_PRIORITY_DISPLAY) {

  private class PendingFrame(
    val sourcePtsUs: Long,
    val ptsUs: Long,
    val releaseNs: Long,
    val phaseLeadUs: Long,
    val releaseLeadNs: Long,
    val sequence: Long,
    val enqueueNs: Long = System.nanoTime()
  )

  private lateinit var handler: Handler

  private val pending = AtomicReference<PendingFrame?>(null)
  private val phaseEstimator = SubtitleFramePhaseEstimator()
  private val requestSeqCounter = AtomicLong(0L)

  @Volatile private var lastRequestedPtsUs = UNSET
  private var contentSeqCounter = 0L

  private var hasEverPosted = false

  private var tracklessClearedGeneration = Long.MIN_VALUE

  private var engine: SpecRenderEngine? = null
  private var engineStateGeneration = Long.MIN_VALUE

  val specHits: Long get() = engine?.specHits ?: 0L
  val specMisses: Long get() = engine?.specMisses ?: 0L
  val specSkips: Long get() = engine?.specSkips ?: 0L
  val blankClearCount: Long get() = engine?.blankClearCount ?: 0L
  val prefetchCount: Long get() = engine?.prefetchCount ?: 0L

  @Volatile var coalescedRequestCount = 0L
    private set

  @Volatile var staleGenerationCount = 0L
    private set

  @Volatile var phaseLeadUs = 0L
    private set

  @Volatile var renderCount = 0L
    private set

  @Volatile var changedRenderCount = 0L
    private set

  @Volatile var overflowCount = 0L
    private set

  @Volatile var lastLibassMs = 0L
    private set

  @Volatile var maxLibassMs = 0L
    private set

  private val histogram = java.util.concurrent.atomic.AtomicLongArray(5)

  fun histogramSnapshot(): List<Long> = List(histogram.length()) { histogram.get(it) }

  private fun recordChangedRenderMs(ms: Long) {
    val bucket = when {
      ms <= 10 -> 0
      ms <= 25 -> 1
      ms <= 42 -> 2
      ms <= 84 -> 3
      else -> 4
    }
    histogram.incrementAndGet(bucket)
  }

  override fun start() {
    super.start()
    handler = Handler(looper) { msg ->
      when (msg.what) {
        MSG_RENDER -> drainAndRender()
        MSG_RELEASE -> {
          val ack = msg.obj as Ack
          ack.release()
          quit()
          synchronized(ack.latch) { (ack.latch as Object).notifyAll() }
        }
      }
      true
    }
  }

  fun enqueue(presentationTimeUs: Long, releaseTimeNs: Long) {
    if (!::handler.isInitialized) return
    val adjusted = phaseEstimator.adjust(presentationTimeUs, releaseTimeNs)
    phaseLeadUs = adjusted.phaseLeadUs
    val sequence = requestSeqCounter.incrementAndGet()
    val dropped = pending.getAndSet(
      PendingFrame(
        sourcePtsUs = adjusted.sourcePtsUs,
        ptsUs = adjusted.renderPtsUs,
        releaseNs = adjusted.releaseNs,
        phaseLeadUs = adjusted.phaseLeadUs,
        releaseLeadNs = adjusted.releaseLeadNs,
        sequence = sequence
      )
    )
    if (dropped != null) {
      coalescedRequestCount++
      if (AssAtlasPipelineConfig.TIMING_LOGS) {
        Log.d(
          TAG,
          "drop seq=${dropped.sequence} src=${dropped.sourcePtsUs / 1000}ms pts=${dropped.ptsUs / 1000}ms " +
            "agedMs=${(System.nanoTime() - dropped.enqueueNs) / 1_000_000} " +
            "replacedBySeq=$sequence replacedBySrc=${presentationTimeUs / 1000}ms replacedByPts=${adjusted.renderPtsUs / 1000}ms"
        )
      }
    }
    handler.removeMessages(MSG_RENDER)
    handler.sendEmptyMessage(MSG_RENDER)
  }

  fun invalidate() {
    val pts = lastRequestedPtsUs
    if (pts == UNSET) return
    enqueue(pts, C.TIME_UNSET)
  }

  private fun ensureEngine(slots: AtlasSlots, generation: Long): SpecRenderEngine {
    engine?.takeIf { engineStateGeneration == generation }?.let { return it }
    engineStateGeneration = generation
    unchangedStreak = 0
    return SpecRenderEngine(
      slotCount = slots.payloads.size,
      speculationEnabled = speculationEnabled,
      renderAt = { timeMs, slot -> timedRender(timeMs, slots, slot) },
      stateGeneration = stateGeneration,
      glTakenSlot = glTakenSlot,
      debugLog = if (AssAtlasPipelineConfig.TIMING_LOGS) ({ msg -> Log.d(TAG, msg) }) else null
    ).also { engine = it }
  }

  private var unchangedStreak = 0

  private fun timedRender(timeMs: Long, slots: AtlasSlots, slot: Int): AssAtlasFrame? {
    val render = assHandler.render ?: return null
    val payload = slots.payloads[slot]
    val t0 = System.nanoTime()
    var frame = render.renderFrameAtlas(timeMs, payload.atlasBuf, slots.atlasW, slots.atlasH, payload.vertexBuf)
      ?: return null
    if (frame.requiredPages > payload.pageCapacity && payload.pageCapacity < AssAtlasPipelineConfig.MAX_ATLAS_PAGES) {
      payload.growAtlas(
        minOf(frame.requiredPages, AssAtlasPipelineConfig.MAX_ATLAS_PAGES),
        slots.atlasW,
        slots.atlasH
      )
      frame = render.renderFrameAtlas(timeMs, payload.atlasBuf, slots.atlasW, slots.atlasH, payload.vertexBuf)
        ?: return null
    }
    val libassMs = (System.nanoTime() - t0) / 1_000_000
    renderCount++
    lastLibassMs = libassMs
    if (libassMs > maxLibassMs) maxLibassMs = libassMs
    if (frame.truncated > 0) overflowCount++
    if (frame.changed != 0) {
      changedRenderCount++
      recordChangedRenderMs(libassMs)
      unchangedStreak = 0
    } else {
      unchangedStreak++
    }
    return frame
  }

  private fun drainAndRender() {
    val request = pending.getAndSet(null) ?: return
    val sourcePts = request.sourcePtsUs
    val pts = request.ptsUs
    val releaseNs = request.releaseNs
    lastRequestedPtsUs = sourcePts
    val tDrain = System.nanoTime()
    val waitMs = (tDrain - request.enqueueNs) / 1_000_000
    val render = assHandler.render ?: return
    if (!render.hasTrack) {
      val tracklessGeneration = stateGeneration()
      if (hasEverPosted && tracklessClearedGeneration != tracklessGeneration) {
        tracklessClearedGeneration = tracklessGeneration
        postBlankClear(request, tracklessGeneration)
      }
      return
    }
    tracklessClearedGeneration = Long.MIN_VALUE
    val slots = acquireSlots()
    val generation = stateGeneration()
    val engine = ensureEngine(slots, generation)
    val pinned = releaseNs != C.TIME_UNSET
    val budgetMs = if (pinned) (releaseNs - tDrain) / 1_000_000 else -1L

    when (val outcome = engine.service(pts, pinned)) {
      is SpecRenderEngine.Outcome.Post -> {
        if (stateGeneration() != generation) {
          staleGenerationCount++
          engineStateGeneration = Long.MIN_VALUE
          if (AssAtlasPipelineConfig.TIMING_LOGS) {
            Log.d(TAG, "stale-render req=${request.sequence} pts=${pts / 1000}ms")
          }
          return
        }
        val payload = slots.payloads[outcome.slot]
        if (outcome.newContent) {
          payload.frame = outcome.frame
          payload.contentSeq = ++contentSeqCounter
        }
        payload.sourcePresentationTimeUs = sourcePts
        payload.presentationTimeUs = pts
        payload.releaseTimeNs = releaseNs
        payload.phaseLeadUs = request.phaseLeadUs
        payload.requestSeq = request.sequence
        payload.stateGeneration = generation
        onFrameReady(payload)
        hasEverPosted = true
        if (AssAtlasPipelineConfig.TIMING_LOGS) {
          Log.d(
            TAG,
            "render req=${request.sequence} src=${sourcePts / 1000}ms pts=${pts / 1000}ms phaseLeadMs=${request.phaseLeadUs / 1000} " +
              "releaseLeadMs=${request.releaseLeadNs / 1_000_000} seq=${payload.contentSeq} waitMs=$waitMs budgetMs=$budgetMs " +
              "libassMs=$lastLibassMs lockWaitMs=${assHandler.render?.lastLockWaitMs} " +
              "specHit=${outcome.specHit} changed=${payload.frame.changed} output=${payload.frame.hasOutput} quads=${payload.frame.quadCount} " +
              "atlas=${payload.frame.atlasWidth}x${payload.frame.atlasHeight} truncated=${payload.frame.truncated} " +
              "mode=${payload.frame.mode}"
          )
        }
      }
      SpecRenderEngine.Outcome.Skip -> {
        if (AssAtlasPipelineConfig.TIMING_LOGS) {
          Log.d(TAG, "skip pts=${pts / 1000}ms waitMs=$waitMs budgetMs=$budgetMs (no content)")
        }
      }
    }

    if (stateGeneration() != generation) return
    engine.speculateAfter(pts, pinned, hasPending = pending.get() != null)?.let { write ->
      val payload = slots.payloads[write.slot]
      payload.frame = write.frame
      payload.contentSeq = ++contentSeqCounter
      if (AssAtlasPipelineConfig.TIMING_LOGS) {
        Log.d(
          TAG,
          "spec after=${pts / 1000}ms seq=${payload.contentSeq} libassMs=$lastLibassMs " +
            "lockWaitMs=${assHandler.render?.lastLockWaitMs} slot=${write.slot} output=${write.frame.hasOutput} quads=${write.frame.quadCount}"
        )
      }
    }

    maybePrefetch(engine, slots, pts, pinned)
  }

  private fun postBlankClear(request: PendingFrame, generation: Long) {
    val slots = acquireSlots()
    val payload = slots.payloads.first { it.slotIndex != glTakenSlot() }
    payload.frame = AssAtlasFrame(0, 0, 0, 0, 0)
    payload.contentSeq = ++contentSeqCounter
    payload.sourcePresentationTimeUs = request.sourcePtsUs
    payload.presentationTimeUs = request.ptsUs
    payload.releaseTimeNs = request.releaseNs
    payload.phaseLeadUs = request.phaseLeadUs
    payload.requestSeq = request.sequence
    payload.stateGeneration = generation
    onFrameReady(payload)
    if (AssAtlasPipelineConfig.TIMING_LOGS) {
      Log.d(TAG, "trackless-clear req=${request.sequence} pts=${request.ptsUs / 1000}ms gen=$generation")
    }
  }

  private var lastPrefetchedStartMs = Long.MIN_VALUE

  private var lastPrefetchNs = Long.MIN_VALUE / 2

  private fun maybePrefetch(engine: SpecRenderEngine, slots: AtlasSlots, ptsUs: Long, pinned: Boolean) {
    if (!speculationEnabled) return
    if (!pinned) return
    if (pending.get() != null) return
    if (unchangedStreak < PREFETCH_STATIC_STREAK) return
    val now = System.nanoTime()
    if (now - lastPrefetchNs < PREFETCH_COOLDOWN_NS) return
    val track = assHandler.track ?: return
    val nowMs = Math.floorDiv(ptsUs, 1_000L)
    val targetMs = track.nextEventStartMs(nowMs + PREFETCH_MIN_AHEAD_MS)
    if (targetMs < 0 || targetMs == lastPrefetchedStartMs) return
    if (targetMs > nowMs + PREFETCH_HORIZON_MS) return
    val nextChangeMs = track.nextEventChangeMs(nowMs)
    if (nextChangeMs in 0 until targetMs) {
      val runwayMs = nextChangeMs - nowMs
      val costEstimateMs = (maxLibassMs * 5 / 4).coerceIn(PREFETCH_COST_FLOOR_MS, PREFETCH_COST_CEIL_MS)
      if (runwayMs < costEstimateMs + PREFETCH_SAFETY_MS) return
    }
    lastPrefetchedStartMs = targetMs
    lastPrefetchNs = now
    engine.prefetch(targetMs * 1000)?.let { write ->
      val payload = slots.payloads[write.slot]
      payload.frame = write.frame
      payload.contentSeq = ++contentSeqCounter
    }
    if (AssAtlasPipelineConfig.TIMING_LOGS) {
      Log.d(
        TAG,
        "prefetch evt=${targetMs}ms aheadMs=${targetMs - nowMs} " +
          "tookMs=${(System.nanoTime() - now) / 1_000_000} libassMs=$lastLibassMs"
      )
    }
  }

  fun releaseAndWait() {
    if (!::handler.isInitialized) {
      quit()
      return
    }
    postShutdownAndWait(handler, MSG_RELEASE) { }
  }

  companion object {
    private const val TAG = "AssLibassThread"
    private const val MSG_RENDER = 1
    private const val MSG_RELEASE = 2
    private const val UNSET = Long.MIN_VALUE

    private const val PREFETCH_MIN_AHEAD_MS = 1_000L

    private const val PREFETCH_HORIZON_MS = 15_000L

    private const val PREFETCH_STATIC_STREAK = 3

    private const val PREFETCH_COOLDOWN_NS = 2_000_000_000L

    private const val PREFETCH_COST_FLOOR_MS = 250L
    private const val PREFETCH_COST_CEIL_MS = 1_500L

    private const val PREFETCH_SAFETY_MS = 150L
  }
}

@UnstableApi
private class AtlasGlThread(
  private val surface: Surface,
  @Volatile private var width: Int,
  @Volatile private var height: Int,
  private val assHandler: AssHandler,
  private val vsyncNs: Long,
  private val takePending: () -> AtlasPayload?,
  private val latestReadyRequestSeq: () -> Long,
  private val currentStateGeneration: () -> Long,
  private val resolveAtlasDims: (maxTextureSize: Int) -> Pair<Int, Int>
) : HandlerThread(TAG, Process.THREAD_PRIORITY_DISPLAY) {

  @Volatile var preSwapProbe: ((releaseTimeNs: Long) -> Unit)? = null

  private val releaseDeltasNs = LongArray(8)
  private var releaseDeltaCount = 0
  private var releaseDeltaIndex = 0
  private var lastCadenceReleaseNs = C.TIME_UNSET

  @Volatile private var measuredIntervalNs: Long = vsyncNs

  @Volatile var swapLeadNs: Long =
    (vsyncNs / 2).coerceIn(SCHEDULED_SWAP_LEAD_MIN_NS, SCHEDULED_SWAP_LEAD_MAX_NS)
    private set

  private fun updateSwapLead(releaseNs: Long) {
    val prev = lastCadenceReleaseNs
    lastCadenceReleaseNs = releaseNs
    if (prev == C.TIME_UNSET) return
    val d = releaseNs - prev
    if (d <= 0 || d > MAX_RELEASE_DELTA_NS) {
      releaseDeltaCount = 0
      releaseDeltaIndex = 0
      return
    }
    releaseDeltasNs[releaseDeltaIndex] = d
    releaseDeltaIndex = (releaseDeltaIndex + 1) % releaseDeltasNs.size
    if (releaseDeltaCount < releaseDeltasNs.size) releaseDeltaCount++
    if (releaseDeltaCount >= 4) {
      val copy = releaseDeltasNs.copyOf(releaseDeltaCount)
      copy.sort()
      measuredIntervalNs = copy[releaseDeltaCount / 2]
      swapLeadNs = (measuredIntervalNs / 2).coerceIn(
        SCHEDULED_SWAP_LEAD_MIN_NS,
        SCHEDULED_SWAP_LEAD_MAX_NS
      )
    }
  }

  private lateinit var handler: Handler
  private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
  private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
  private var eglSurface: EGLSurface = EGL14.EGL_NO_SURFACE

  private val renderer = AtlasRenderer(assHandler)
  private var lastUploadedPayload: AtlasPayload? = null
  private var lastUploadedSeq = -1L
  private var lastSwappedSeq = -1L

  @Volatile var swapCount = 0L
    private set

  @Volatile var lateSwapCount = 0L
    private set

  @Volatile var maxLateMs = 0L
    private set

  @Volatile var minLeadChangedMs = Long.MAX_VALUE
    private set

  @Volatile var lastSwapLeadMs = 0L
    private set

  @Volatile var lastSwapHeadroomMs = 0L
    private set

  @Volatile var lastScheduledSleepMs = 0L
    private set

  @Volatile var supersededBeforeSwapCount = 0L
    private set

  @Volatile var staleBeforeSwapCount = 0L
    private set

  @Volatile var presentTimingEnabled = false
    private set

  @Volatile var presentSource = "off:uninit"
    private set

  private val ptFrameId = LongArray(PRESENT_RING)
  private val ptReleaseNs = LongArray(PRESENT_RING)
  private var ptHead = 0
  private var ptCount = 0

  @Volatile var lastPresentErrorMs = 0L
    private set

  @Volatile var worstPresentErrorMs = 0L
    private set

  @Volatile var presentMeasuredCount = 0L
    private set

  @Volatile var presentInvalidCount = 0L
    private set

  @Volatile var presentDroppedCount = 0L
    private set

  private val ptBuckets = LongArray(PRESENT_BUCKETS)
  val presentErrorHistogram: List<Long> get() = ptBuckets.toList()

  private var lastGenerationSeen = Long.MIN_VALUE

  override fun start() {
    super.start()
    handler = Handler(looper) { msg ->
      try {
        when (msg.what) {
          MSG_INIT -> initEgl()
          MSG_DRAW -> drawAndSwap()
          MSG_SIZE_CHANGED -> sizeChanged(width, height)
          MSG_RELEASE -> {
            val ack = msg.obj as Ack
            ack.release()
            quit()
            synchronized(ack.latch) { (ack.latch as Object).notifyAll() }
          }
        }
      } catch (e: Exception) {
        Log.e(TAG, "GL thread error", e)
        releaseEgl()
      }
      true
    }
    handler.sendEmptyMessage(MSG_INIT)
  }

  fun onSurfaceSizeChanged(width: Int, height: Int) {
    this.width = width
    this.height = height
    handler.sendEmptyMessage(MSG_SIZE_CHANGED)
  }

  fun triggerDraw() {
    if (!::handler.isInitialized) return
    handler.removeMessages(MSG_DRAW)
    handler.sendEmptyMessage(MSG_DRAW)
  }

  fun releaseAndWait() {
    if (!::handler.isInitialized) {
      quit()
      return
    }
    postShutdownAndWait(handler, MSG_RELEASE) { releaseEgl() }
  }

  private fun initEgl() {
    try {
      eglDisplay = GlUtil.getDefaultEglDisplay()
      eglContext = GlUtil.createEglContext(eglDisplay)
      eglSurface = GlUtil.createEglSurface(eglDisplay, surface, C.COLOR_TRANSFER_SDR, false)
      EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
      renderer.onSurfaceCreated()
      val maxTexture = IntArray(1)
      GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE, maxTexture, 0)
      val (atlasW, atlasH) = resolveAtlasDims(maxTexture[0])
      renderer.allocateAtlasTexture(atlasW, atlasH)
      sizeChanged(width, height)
      initPresentTiming()
    } catch (e: GlUtil.GlException) {
      Log.e(TAG, "Failed to initialize EGL", e)
    }
  }

  private fun initPresentTiming() {
    ptHead = 0
    ptCount = 0
    val status = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
      AssFrameTimestamps.ERR_UNSUPPORTED
    } else {
      try {
        AssFrameTimestamps.nativeInit()
      } catch (t: Throwable) {
        Log.w(TAG, "frame-timestamp init failed; present timing disabled", t)
        AssFrameTimestamps.ERR_NO_PROC
      }
    }
    presentTimingEnabled = status >= 0
    presentSource = AssFrameTimestamps.sourceLabel(status)
  }

  private fun sizeChanged(width: Int, height: Int) {
    renderer.onSurfaceChanged(width, height)
    if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
      GlUtil.clearFocusedBuffers()
      EGL14.eglSwapBuffers(eglDisplay, eglSurface)
    }
  }

  private fun drawAndSwap() {
    if (eglDisplay == EGL14.EGL_NO_DISPLAY) return
    drainPresentTimestamps()
    val payload = takePending() ?: return

    val t0 = System.nanoTime()
    val snapshot = payload.snapshot()
    val reuse = payload === lastUploadedPayload && snapshot.contentSeq == lastUploadedSeq
    renderer.onDrawFrame(snapshot, reuseUploads = reuse)
    lastUploadedPayload = payload
    lastUploadedSeq = snapshot.contentSeq
    val t1 = System.nanoTime()

    val pinned = snapshot.releaseTimeNs != C.TIME_UNSET
    val contentChanged = snapshot.contentSeq != lastSwappedSeq
    if (pinned) updateSwapLead(snapshot.releaseTimeNs)
    val presentTarget = snapshot.releaseTimeNs
    val scheduledSleepMs = if (pinned) sleepUntilScheduledSwap(presentTarget) else 0L
    val latestReadySeq = latestReadyRequestSeq()
    val currentGeneration = currentStateGeneration()
    if (currentGeneration != lastGenerationSeen) {
      lastGenerationSeen = currentGeneration
      minLeadChangedMs = Long.MAX_VALUE
    }
    val stale = snapshot.stateGeneration != currentGeneration
    val superseded = !pinned && snapshot.requestSeq < latestReadySeq
    if (stale || superseded) {
      if (stale) staleBeforeSwapCount++
      if (superseded) supersededBeforeSwapCount++
      lastScheduledSleepMs = scheduledSleepMs
      if (AssAtlasPipelineConfig.TIMING_LOGS) {
        Log.d(
          TAG,
          "skip-before-swap req=${snapshot.requestSeq} latest=$latestReadySeq " +
            "stale=$stale gen=${snapshot.stateGeneration}/$currentGeneration " +
            "src=${snapshot.sourcePresentationTimeUs / 1000}ms pts=${snapshot.presentationTimeUs / 1000}ms " +
            "sleepMs=$scheduledSleepMs pinned=$pinned"
        )
      }
      return
    }
    if (pinned) {
      preSwapProbe?.invoke(presentTarget)
      EGLExt.eglPresentationTimeANDROID(eglDisplay, eglSurface, presentTarget)
    }
    val frameId = if (pinned && presentTimingEnabled) {
      try {
        AssFrameTimestamps.nativeGetNextFrameId()
      } catch (t: Throwable) {
        presentTimingEnabled = false
        -1L
      }
    } else {
      -1L
    }
    EGL14.eglSwapBuffers(eglDisplay, eglSurface)
    val t2 = System.nanoTime()
    if (frameId >= 0) recordSwappedFrame(frameId, presentTarget)
    var headroomMs = -1L
    var leadMs = -1L
    if (pinned) {
      swapCount++
      headroomMs = (presentTarget - t0) / 1_000_000
      val lateNs = t2 - presentTarget
      leadMs = -lateNs / 1_000_000
      lastSwapHeadroomMs = headroomMs
      lastSwapLeadMs = leadMs
      lastScheduledSleepMs = scheduledSleepMs
      if (lateNs > LATE_THRESHOLD_NS) {
        lateSwapCount++
        val lateMs = lateNs / 1_000_000
        if (lateMs > maxLateMs) maxLateMs = lateMs
      }
      if (contentChanged) {
        if (leadMs < minLeadChangedMs) minLeadChangedMs = leadMs
      }
      if (swapCount % SYNC_LOG_INTERVAL_SWAPS == 0L) {
        Log.i(
          TAG,
          "[ASS-sync] swaps=$swapCount late=$lateSwapCount maxLateMs=$maxLateMs " +
            "minLeadChangedMs=${if (minLeadChangedMs == Long.MAX_VALUE) "n/a" else minLeadChangedMs} " +
            "present=$presentSource presentErrMs=$lastPresentErrorMs worstPresentMs=$worstPresentErrorMs " +
            "presentHist=${ptBuckets.joinToString(",")} measured=$presentMeasuredCount " +
            "presentInvalid=$presentInvalidCount presentDropped=$presentDroppedCount " +
            "src=${snapshot.sourcePresentationTimeUs / 1000}ms pts=${snapshot.presentationTimeUs / 1000}ms " +
            "phaseLeadMs=${snapshot.phaseLeadUs / 1000} sleepMs=$scheduledSleepMs headroomMs=$headroomMs leadMs=$leadMs " +
            "req=${snapshot.requestSeq} seq=${snapshot.contentSeq} superseded=$supersededBeforeSwapCount stale=$staleBeforeSwapCount " +
            "changed=$contentChanged reused=$reuse"
        )
      }
    }
    lastSwappedSeq = snapshot.contentSeq
    if (AssAtlasPipelineConfig.TIMING_LOGS) {
      Log.d(
        TAG,
        "swap src=${snapshot.sourcePresentationTimeUs / 1000}ms pts=${snapshot.presentationTimeUs / 1000}ms " +
          "phaseLeadMs=${snapshot.phaseLeadUs / 1000} req=${snapshot.requestSeq} seq=${snapshot.contentSeq} " +
          "quads=${snapshot.frame.quadCount} reused=$reuse drawMs=${(t1 - t0) / 1_000_000} " +
          "sleepMs=$scheduledSleepMs swapMs=${(t2 - t1) / 1_000_000} headroomMs=$headroomMs leadMs=$leadMs pinned=$pinned"
      )
    }
  }

  private fun sleepUntilScheduledSwap(releaseTimeNs: Long): Long {
    val startNs = System.nanoTime()
    val wakeNs = releaseTimeNs - swapLeadNs
    var remainingNs = wakeNs - startNs
    while (remainingNs > SCHEDULED_SWAP_SPIN_NS && !Thread.currentThread().isInterrupted) {
      LockSupport.parkNanos(remainingNs)
      remainingNs = wakeNs - System.nanoTime()
    }
    return ((System.nanoTime() - startNs).coerceAtLeast(0L)) / 1_000_000
  }

  private fun recordSwappedFrame(frameId: Long, releaseNs: Long) {
    if (ptCount == PRESENT_RING) {
      ptHead = (ptHead + 1) % PRESENT_RING
      ptCount--
      presentDroppedCount++
    }
    val tail = (ptHead + ptCount) % PRESENT_RING
    ptFrameId[tail] = frameId
    ptReleaseNs[tail] = releaseNs
    ptCount++
  }

  private fun drainPresentTimestamps() {
    if (!presentTimingEnabled) return
    while (ptCount > 0) {
      val idx = ptHead
      val present = try {
        AssFrameTimestamps.nativeGetDisplayPresentTime(ptFrameId[idx])
      } catch (t: Throwable) {
        presentTimingEnabled = false
        return
      }
      if (present == AssFrameTimestamps.PENDING) return
      ptHead = (ptHead + 1) % PRESENT_RING
      ptCount--
      if (present <= 0L) {
        presentInvalidCount++
        continue
      }
      recordPresentError(present - ptReleaseNs[idx])
    }
  }

  private fun recordPresentError(errorNs: Long) {
    presentMeasuredCount++
    val errorMs = errorNs / 1_000_000
    lastPresentErrorMs = errorMs
    if (Math.abs(errorMs) > Math.abs(worstPresentErrorMs)) worstPresentErrorMs = errorMs
    val frac = errorNs.toDouble() / vsyncNs.toDouble()
    val bucket = when {
      frac < -1.5 -> 0
      frac < -0.5 -> 1
      frac < 0.5 -> 2
      frac < 1.5 -> 3
      else -> 4
    }
    ptBuckets[bucket]++
  }

  private fun releaseEgl() {
    if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
      try {
        renderer.onSurfaceDestroyed()
        GlUtil.destroyEglSurface(eglDisplay, eglSurface)
        GlUtil.destroyEglContext(eglDisplay, eglContext)
      } catch (e: GlUtil.GlException) {
        Log.e(TAG, "Failed to release EGL", e)
      } finally {
        eglDisplay = EGL14.EGL_NO_DISPLAY
        eglContext = EGL14.EGL_NO_CONTEXT
        eglSurface = EGL14.EGL_NO_SURFACE
      }
    }
  }

  companion object {
    private const val TAG = "AssSurfaceGlThread"
    private const val MSG_INIT = 1
    private const val MSG_DRAW = 2
    private const val MSG_SIZE_CHANGED = 3
    private const val MSG_RELEASE = 4
    private const val SYNC_LOG_INTERVAL_SWAPS = 120L

    private const val SCHEDULED_SWAP_LEAD_MIN_NS = 6_000_000L
    private const val SCHEDULED_SWAP_LEAD_MAX_NS = 18_000_000L
    private const val SCHEDULED_SWAP_SPIN_NS = 200_000L
    private const val MAX_RELEASE_DELTA_NS = 250_000_000L
    private const val PRESENT_RING = 16
    private const val PRESENT_BUCKETS = 5

    private const val LATE_THRESHOLD_NS = 4_000_000L
  }
}

@UnstableApi
private class AtlasRenderer(private val assHandler: AssHandler) {

  private val vertexShaderCode = """
        attribute vec2 a_Position;
        attribute vec2 a_TexCoord;
        attribute vec4 a_Color;
        uniform vec2 u_SurfaceSize;
        varying vec2 v_TexCoord;
        varying vec4 v_Color;
        void main() {
            vec2 clip = (a_Position / u_SurfaceSize) * 2.0 - 1.0;
            clip.y = -clip.y;
            gl_Position = vec4(clip, 0.0, 1.0);
            v_TexCoord = a_TexCoord;
            v_Color = a_Color;
        }
  """.trimIndent()

  private val fragmentShaderCode = """
        precision mediump float;
        varying vec2 v_TexCoord;
        varying vec4 v_Color;
        uniform sampler2D u_Texture;
        uniform float u_Rgba;
        void main() {
            vec4 texel = texture2D(u_Texture, v_TexCoord);
            float alpha = v_Color.a * texel.a;
            gl_FragColor = mix(vec4(v_Color.rgb * alpha, alpha), texel, u_Rgba);
        }
  """.trimIndent()

  private var surfaceSize = Size.ZERO
  private lateinit var glProgram: GlProgram

  private val atlasTexIds = IntArray(AssAtlasPipelineConfig.MAX_ATLAS_PAGES)
  private var allocatedPages = 0
  private var vertexBufferId = 0

  private var rgbaTexId = 0
  private var rgbaAllocW = 0
  private var rgbaAllocH = 0

  private var aPosition = 0
  private var aTexCoord = 0
  private var aColor = 0
  private var uTexture = 0
  private var uSurfaceSize = 0
  private var uRgba = 0

  private var atlasAllocatedW = 0
  private var atlasAllocatedH = 0

  fun allocateAtlasTexture(width: Int, height: Int) {
    atlasAllocatedW = width
    atlasAllocatedH = height
    allocatedPages = 0
    ensurePageTexture(0)
  }

  private fun ensurePageTexture(page: Int) {
    while (allocatedPages <= page && allocatedPages < atlasTexIds.size) {
      val p = allocatedPages
      val tex = IntArray(1)
      GLES20.glGenTextures(1, tex, 0)
      atlasTexIds[p] = tex[0]
      GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, atlasTexIds[p])
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
      GLES20.glTexImage2D(
        GLES20.GL_TEXTURE_2D, 0, GLES20.GL_ALPHA,
        atlasAllocatedW, atlasAllocatedH, 0,
        GLES20.GL_ALPHA, GLES20.GL_UNSIGNED_BYTE, null
      )
      allocatedPages = p + 1
    }
  }

  fun onSurfaceCreated() {
    glProgram = GlProgram(vertexShaderCode, fragmentShaderCode)
    GlUtil.checkGlError()
    glProgram.use()

    aPosition = glProgram.getAttributeArrayLocationAndEnable("a_Position")
    aTexCoord = glProgram.getAttributeArrayLocationAndEnable("a_TexCoord")
    aColor = glProgram.getAttributeArrayLocationAndEnable("a_Color")
    uTexture = glProgram.getUniformLocation("u_Texture")
    uSurfaceSize = glProgram.getUniformLocation("u_SurfaceSize")
    uRgba = glProgram.getUniformLocation("u_Rgba")

    GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
    GLES20.glUniform1i(uTexture, 0)

    val buf = IntArray(1)
    GLES20.glGenBuffers(1, buf, 0)
    vertexBufferId = buf[0]

    GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
    GLES20.glEnable(GLES20.GL_BLEND)
    GLES20.glBlendFuncSeparate(
      GLES20.GL_ONE,
      GLES20.GL_ONE_MINUS_SRC_ALPHA,
      GLES20.GL_ONE,
      GLES20.GL_ONE_MINUS_SRC_ALPHA
    )
  }

  fun onSurfaceChanged(width: Int, height: Int) {
    surfaceSize = Size(width, height)
    val frameW = AssAtlasPipelineConfig.scaledForRender(width)
    val frameH = AssAtlasPipelineConfig.scaledForRender(height)
    assHandler.render?.setFrameSize(frameW, frameH)
    GLES20.glViewport(0, 0, width, height)
    GLES20.glUniform2f(uSurfaceSize, frameW.toFloat(), frameH.toFloat())
  }

  fun onDrawFrame(payload: AtlasDrawSnapshot, reuseUploads: Boolean) {
    GlUtil.clearFocusedBuffers()

    val frame = payload.frame
    val quadCount = frame.quadCount
    if (quadCount == 0) return

    if (!reuseUploads) {
      uploadVertices(payload.vertexBuf, quadCount)
    }

    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vertexBufferId)
    val stride = AssAtlasPipelineConfig.BYTES_PER_VERTEX
    GLES20.glVertexAttribPointer(aPosition, 2, GLES20.GL_FLOAT, false, stride, 0)
    GLES20.glVertexAttribPointer(aTexCoord, 2, GLES20.GL_FLOAT, false, stride, 8)
    GLES20.glVertexAttribPointer(aColor, 4, GLES20.GL_FLOAT, false, stride, 16)
    GLES20.glActiveTexture(GLES20.GL_TEXTURE0)

    if (frame.mode == AssAtlasFrame.MODE_COMPOSITE) {
      GLES20.glUniform1f(uRgba, 1f)
      bindCompositeTexture()
      if (!reuseUploads) uploadComposite(payload.atlasBuf, frame.atlasWidth, frame.pageHeights[0])
      GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, quadCount * 6)
      return
    }

    GLES20.glUniform1f(uRgba, 0f)
    var quadOffset = 0
    for (p in 0 until frame.pageCount) {
      val pageQuads = frame.pageQuadCounts[p]
      if (pageQuads > 0) {
        ensurePageTexture(p)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, atlasTexIds[p])
        if (!reuseUploads) uploadPage(payload.atlasBuf, p, frame.atlasWidth, frame.pageHeights[p])
        GLES20.glDrawArrays(GLES20.GL_TRIANGLES, quadOffset * 6, pageQuads * 6)
      }
      quadOffset += pageQuads
    }
  }

  private fun bindCompositeTexture() {
    if (rgbaTexId == 0) {
      val tex = IntArray(1)
      GLES20.glGenTextures(1, tex, 0)
      rgbaTexId = tex[0]
      GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, rgbaTexId)
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
      GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
      rgbaAllocW = 0
      rgbaAllocH = 0
    } else {
      GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, rgbaTexId)
    }
  }

  private fun uploadComposite(atlasBuf: ByteBuffer, width: Int, height: Int) {
    if (width <= 0 || height <= 0) return
    atlasBuf.clear()
    atlasBuf.limit(width * height * 4)
    atlasBuf.position(0)
    if (width == rgbaAllocW && height <= rgbaAllocH) {
      GLES20.glTexSubImage2D(
        GLES20.GL_TEXTURE_2D, 0, 0, 0, width, height,
        GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, atlasBuf
      )
    } else {
      GLES20.glTexImage2D(
        GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA,
        width, height, 0,
        GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, atlasBuf
      )
      rgbaAllocW = width
      rgbaAllocH = height
    }
  }

  private fun uploadPage(atlasBuf: ByteBuffer, page: Int, atlasW: Int, pageH: Int) {
    if (pageH <= 0) return
    if (atlasW != atlasAllocatedW || pageH > atlasAllocatedH) {
      Log.w("AssAtlasRenderer", "page upload ${atlasW}x$pageH outside allocation ${atlasAllocatedW}x$atlasAllocatedH")
      return
    }
    val start = page * atlasW * atlasAllocatedH
    atlasBuf.clear()
    atlasBuf.limit(start + atlasW * pageH)
    atlasBuf.position(start)
    GLES20.glTexSubImage2D(
      GLES20.GL_TEXTURE_2D, 0, 0, 0, atlasW, pageH,
      GLES20.GL_ALPHA, GLES20.GL_UNSIGNED_BYTE, atlasBuf
    )
  }

  private fun uploadVertices(vertexBuf: ByteBuffer, quadCount: Int) {
    val size = quadCount * AssAtlasPipelineConfig.BYTES_PER_QUAD
    vertexBuf.position(0).limit(size)
    GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vertexBufferId)
    GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, size, vertexBuf, GLES20.GL_STREAM_DRAW)
  }

  fun onSurfaceDestroyed() {
    if (allocatedPages > 0) {
      GLES20.glDeleteTextures(allocatedPages, atlasTexIds, 0)
      atlasTexIds.fill(0)
      allocatedPages = 0
    }
    if (rgbaTexId != 0) {
      val tex = intArrayOf(rgbaTexId)
      GLES20.glDeleteTextures(1, tex, 0)
      rgbaTexId = 0
      rgbaAllocW = 0
      rgbaAllocH = 0
    }
    if (vertexBufferId != 0) {
      val buf = intArrayOf(vertexBufferId)
      GLES20.glDeleteBuffers(1, buf, 0)
      vertexBufferId = 0
    }
    if (::glProgram.isInitialized) glProgram.delete()
  }
}
