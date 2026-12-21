package com.vyse.player.shared

import kotlin.math.abs
import kotlin.math.roundToInt

object DisplayModeSelector {
  const val RATE_TOLERANCE = 0.1f

  const val MAX_CADENCE_PERIOD = 4

  const val CADENCE_TOLERANCE = 0.05f

  data class ModeInfo(val modeId: Int, val width: Int, val height: Int, val refreshRate: Float) {
    val area: Long get() = width.toLong() * height
  }

  data class RefreshRateMatch(val reason: String, val priority: Int, val error: Float, val multiple: Int)

  data class Selection(val mode: ModeInfo, val reason: String)

  private data class Candidate(val mode: ModeInfo, val match: RefreshRateMatch)

  data class Cadence(val period: Int, val drift: Float)

  private data class CadenceCandidate(val mode: ModeInfo, val cadence: Cadence)

  fun matchRefreshRate(refreshRate: Float, fps: Float): RefreshRateMatch? {
    if (refreshRate <= 0f || fps <= 0f) return null

    val exactError = abs(refreshRate - fps)
    if (exactError < RATE_TOLERANCE) {
      return RefreshRateMatch(reason = "exact", priority = 0, error = exactError, multiple = 1)
    }

    val multiple = (refreshRate / fps).roundToInt()
    if (multiple > 1) {
      val multipleError = abs(refreshRate - (fps * multiple))
      if (multipleError < RATE_TOLERANCE * multiple) {
        return RefreshRateMatch(reason = "${multiple}x", priority = 1, error = multipleError, multiple = multiple)
      }
    }

    return null
  }

  private fun rateRanking(currentMode: ModeInfo): Comparator<Candidate> = compareBy<Candidate> { it.match.priority }
    .thenBy { it.match.priority != 0 && it.mode.modeId != currentMode.modeId }
    .thenByDescending { it.match.multiple }
    .thenBy { it.match.error }
    .thenBy { it.mode.modeId != currentMode.modeId }

  fun cadence(refreshRate: Float, fps: Float): Cadence? {
    if (refreshRate <= 0f || fps <= 0f) return null
    val ratio = refreshRate / fps
    if (ratio < 1f) return null
    for (period in 2..MAX_CADENCE_PERIOD) {
      val vsyncs = ratio * period
      val rounded = vsyncs.roundToInt()
      val error = abs(vsyncs - rounded)
      if (error >= CADENCE_TOLERANCE) continue
      return Cadence(period = if (rounded % period == 0) 1 else period, drift = error / period)
    }
    return null
  }

  private fun shortestCadence(fps: Float, currentMode: ModeInfo, modes: Sequence<ModeInfo>): CadenceCandidate? = modes
    .mapNotNull { mode -> cadence(mode.refreshRate, fps)?.let { CadenceCandidate(mode, it) } }
    .minWithOrNull(
      compareBy<CadenceCandidate> { it.cadence.period }
        .thenBy { it.mode.modeId != currentMode.modeId }
        .thenBy { it.cadence.drift }
        .thenByDescending { it.mode.refreshRate }
    )

  fun findBestMode(
    fps: Float,
    currentMode: ModeInfo,
    supportedModes: List<ModeInfo>,
    videoWidth: Int,
    videoHeight: Int,
    matchResolution: Boolean
  ): Selection? {
    if (matchResolution && videoWidth > 0 && videoHeight > 0) {
      resolutionMatch(fps, currentMode, supportedModes, videoWidth, videoHeight)?.let { return it }
    }
    return cadenceMatch(fps, currentMode, supportedModes, videoWidth, videoHeight)
  }

  private fun resolutionMatch(
    fps: Float,
    currentMode: ModeInfo,
    supportedModes: List<ModeInfo>,
    videoWidth: Int,
    videoHeight: Int
  ): Selection? {
    val candidates = supportedModes.filter { it.width >= videoWidth && it.height >= videoHeight }
    if (candidates.isEmpty()) return null

    val targetArea = candidates.minOf { it.area }
    val bucket = candidates.filter { it.area == targetArea }

    if (fps > 0f) {
      bucket
        .mapNotNull { mode -> matchRefreshRate(mode.refreshRate, fps)?.let { Candidate(mode, it) } }
        .minWithOrNull(rateRanking(currentMode))
        ?.let { return Selection(it.mode, "resolution + ${it.match.reason} rate, error=${it.match.error}") }

      shortestCadence(fps, currentMode, bucket.asSequence())
        ?.let { return Selection(it.mode, "resolution + ${it.cadence.period}-frame cadence") }
    }

    val fallback = bucket.minWithOrNull(
      compareBy<ModeInfo> { abs(it.refreshRate - currentMode.refreshRate) }.thenByDescending { it.refreshRate }
    )
    return fallback?.let { Selection(it, "resolution only") }
  }

  private fun cadenceMatch(
    fps: Float,
    currentMode: ModeInfo,
    supportedModes: List<ModeInfo>,
    videoWidth: Int,
    videoHeight: Int
  ): Selection? {
    supportedModes.asSequence()
      .filter { it.width == currentMode.width && it.height == currentMode.height }
      .mapNotNull { mode -> matchRefreshRate(mode.refreshRate, fps)?.let { Candidate(mode, it) } }
      .minWithOrNull(rateRanking(currentMode))
      ?.let { return Selection(it.mode, "${it.match.reason}, error=${it.match.error}") }

    if (videoWidth > 0 && videoHeight > 0) {
      supportedModes.asSequence()
        .filter { it.width >= videoWidth && it.height >= videoHeight }
        .mapNotNull { mode -> matchRefreshRate(mode.refreshRate, fps)?.let { Candidate(mode, it) } }
        .minWithOrNull(
          compareBy<Candidate> { abs(it.mode.area - currentMode.area) }.then(rateRanking(currentMode))
        )
        ?.let { return Selection(it.mode, "${it.match.reason}, error=${it.match.error}") }
    }

    val sameResolution = supportedModes.asSequence()
      .filter { it.width == currentMode.width && it.height == currentMode.height }
    val currentPeriod = cadence(currentMode.refreshRate, fps)?.period ?: Int.MAX_VALUE
    return shortestCadence(fps, currentMode, sameResolution)
      ?.takeIf { it.cadence.period < currentPeriod }
      ?.let { Selection(it.mode, "${it.cadence.period}-frame cadence") }
  }
}
