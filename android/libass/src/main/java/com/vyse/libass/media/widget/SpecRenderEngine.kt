package com.vyse.libass.media.widget

import com.vyse.libass.AssAtlasFrame

internal class SpecRenderEngine(
  private val slotCount: Int,
  private val speculationEnabled: Boolean,
  private val renderAt: (timeMs: Long, slot: Int) -> AssAtlasFrame?,
  private val stateGeneration: () -> Long,
  private val glTakenSlot: () -> Int,
  private val debugLog: ((String) -> Unit)? = null
) {

  sealed class Outcome {
    object Skip : Outcome()

    class Post(val slot: Int, val frame: AssAtlasFrame, val newContent: Boolean, val specHit: Boolean) : Outcome()
  }

  class SpecWrite(val slot: Int, val frame: AssAtlasFrame)

  private var specPtsUs = UNSET
  private var specSlot = -1
  private var specIsLibassLast = false
  private var specGen = 0L

  private var libassLastSlot = -1
  private var libassLastFrame: AssAtlasFrame? = null
  private var lastPostedSlot = -1

  private val deltas = LongArray(DELTA_SAMPLES)
  private var deltaCount = 0
  private var deltaIndex = 0
  private var lastPinnedPtsUs = UNSET

  @Volatile
  var specHits = 0L
    private set

  @Volatile
  var specMisses = 0L
    private set

  @Volatile
  var specSkips = 0L
    private set

  @Volatile
  var blankClearCount = 0L
    private set

  fun service(ptsUs: Long, pinned: Boolean): Outcome {
    if (pinned) updateDeltaEstimator(ptsUs)

    val ptsMs = toLibassMs(ptsUs)
    if (specPtsUs != UNSET) {
      val specPtsMs = toLibassMs(specPtsUs)
      val genNow = stateGeneration()
      val hit = genNow == specGen && ptsMs == specPtsMs
      val slot = if (specIsLibassLast) libassLastSlot else specSlot
      val frame = libassLastFrame
      val specPts = specPtsUs
      specPtsUs = UNSET
      if (hit && slot >= 0 && frame != null) {
        specHits++
        lastPostedSlot = slot
        debugLog?.invoke(
          "hit pts=${ptsMs}ms spec=${specPtsMs}ms dUs=${ptsUs - specPts} slot=$slot"
        )
        return Outcome.Post(slot, frame, newContent = false, specHit = true)
      }
      specMisses++
      debugLog?.invoke(
        "miss pts=${ptsMs}ms spec=${specPtsMs}ms dUs=${ptsUs - specPts} " +
          "gen=${if (genNow == specGen) "ok" else "CHANGED"} slot=$slot frame=${frame != null}"
      )
    } else {
      debugLog?.invoke("no-spec pts=${ptsMs}ms")
    }

    val target = renderTargetSlot() ?: return Outcome.Skip
    val frame = renderAt(ptsMs, target) ?: return Outcome.Skip
    if (frame.changed == 0) {
      if (isImplicitBlank(frame)) {
        blankClearCount++
        libassLastSlot = target
        libassLastFrame = frame
        lastPostedSlot = target
        return Outcome.Post(target, frame, newContent = true, specHit = false)
      }
      val lastSlot = libassLastSlot
      val lastFrame = libassLastFrame ?: return Outcome.Skip
      if (lastSlot < 0) return Outcome.Skip
      lastPostedSlot = lastSlot
      return Outcome.Post(lastSlot, lastFrame, newContent = false, specHit = false)
    }
    libassLastSlot = target
    libassLastFrame = frame
    lastPostedSlot = target
    return Outcome.Post(target, frame, newContent = true, specHit = false)
  }

  fun speculateAfter(servicedPtsUs: Long, pinned: Boolean, hasPending: Boolean): SpecWrite? {
    if (!speculationEnabled) return null
    if (!pinned || hasPending || !deltaValid()) {
      specSkips++
      debugLog?.invoke(
        "spec-skip after=${servicedPtsUs / 1000}ms pinned=$pinned pending=$hasPending cadence=${deltaValid()}"
      )
      return null
    }
    val target = renderTargetSlot() ?: run {
      specSkips++
      debugLog?.invoke("spec-skip after=${servicedPtsUs / 1000}ms no-free-slot")
      return null
    }
    val gen = stateGeneration()
    val specPts = servicedPtsUs + medianDeltaUs()
    val frame = renderAt(toLibassMs(specPts), target) ?: run {
      specSkips++
      return null
    }
    specGen = gen
    specPtsUs = specPts
    if (frame.changed == 0) {
      if (isImplicitBlank(frame)) {
        blankClearCount++
        libassLastSlot = target
        libassLastFrame = frame
        specIsLibassLast = false
        specSlot = target
        return SpecWrite(target, frame)
      }
      specIsLibassLast = true
      specSlot = -1
      return null
    }
    libassLastSlot = target
    libassLastFrame = frame
    specIsLibassLast = false
    specSlot = target
    return SpecWrite(target, frame)
  }

  private fun isImplicitBlank(frame: AssAtlasFrame): Boolean = !frame.hasOutput && libassLastFrame?.hasOutput == true

  fun prefetch(ptsUs: Long): SpecWrite? {
    specPtsUs = UNSET
    val target = renderTargetSlot() ?: return null
    val frame = renderAt(toLibassMs(ptsUs), target) ?: return null
    prefetchCount++
    if (frame.changed == 0) return null
    libassLastSlot = target
    libassLastFrame = frame
    return SpecWrite(target, frame)
  }

  @Volatile
  var prefetchCount = 0L
    private set

  private fun renderTargetSlot(): Int? {
    val taken = if (slotCount > 2) glTakenSlot() else -1
    val last = libassLastSlot
    if (last >= 0 && last != lastPostedSlot && last != taken) return last
    for (s in 0 until slotCount) {
      if (s != lastPostedSlot && s != taken) return s
    }
    return null
  }

  private fun updateDeltaEstimator(ptsUs: Long) {
    val prev = lastPinnedPtsUs
    lastPinnedPtsUs = ptsUs
    if (prev == UNSET) return
    val d = ptsUs - prev
    if (d <= 0 || d > MAX_DELTA_US) {
      deltaCount = 0
      deltaIndex = 0
      return
    }
    deltas[deltaIndex] = d
    deltaIndex = (deltaIndex + 1) % DELTA_SAMPLES
    if (deltaCount < DELTA_SAMPLES) deltaCount++
  }

  private fun deltaValid() = deltaCount >= MIN_DELTA_SAMPLES

  private fun medianDeltaUs(): Long {
    val copy = deltas.copyOfRange(0, deltaCount)
    copy.sort()
    return copy[deltaCount / 2]
  }

  private fun toLibassMs(ptsUs: Long): Long = Math.floorDiv(ptsUs, 1_000L)

  private companion object {
    const val UNSET = Long.MIN_VALUE
    const val DELTA_SAMPLES = 8
    const val MIN_DELTA_SAMPLES = 4
    const val MAX_DELTA_US = 250_000L
  }
}
