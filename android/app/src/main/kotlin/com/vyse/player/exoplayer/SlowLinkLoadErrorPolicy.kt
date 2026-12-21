package com.vyse.player.exoplayer

import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSourceException
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap

@UnstableApi
internal class SlowLinkLoadErrorPolicy(
  private val clock: () -> Long = { SystemClock.elapsedRealtime() }
) : DefaultLoadErrorHandlingPolicy() {

  @Volatile
  var patienceMs: Long = 0L

  private val runs = ConcurrentHashMap<Long, SlowLinkPolicy.Run>()

  @Volatile
  var lastGivenUp: String? = null
    private set

  override fun getMinimumLoadableRetryCount(dataType: Int): Int =
    if (patienceMs > 0L) Int.MAX_VALUE else super.getMinimumLoadableRetryCount(dataType)

  @Volatile
  var onBusy: ((status: Int, waitMs: Long, wait: Int, of: Int) -> Unit)? = null

  @Volatile
  var lastBusy: String? = null
    private set

  private val busyWaits = ConcurrentHashMap<Long, Int>()

  override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
    val busy = ServerBusyPolicy.of(loadErrorInfo.exception)
    if (busy != null) {
      val taskId = loadErrorInfo.loadEventInfo.loadTaskId
      if (busyWaits.size > MAX_TRACKED_LOADS) busyWaits.clear()
      val waited = busyWaits[taskId] ?: 0
      val waitMs = ServerBusyPolicy.waitMs(busy, waited)
      if (waitMs == null) {
        busyWaits.remove(taskId)
        lastBusy = "HTTP ${busy.status}: still busy after $waited waits"
        return C.TIME_UNSET
      }
      if (waitMs > 0L) {
        busyWaits[taskId] = waited + 1
        lastBusy = "HTTP ${busy.status}: waited ${waitMs / 1000} s (${waited + 1} of ${ServerBusyPolicy.MAX_WAITS})"
        runCatching { onBusy?.invoke(busy.status, waitMs, waited + 1, ServerBusyPolicy.MAX_WAITS) }
        return waitMs
      }
    }
    val usual = super.getRetryDelayMsFor(loadErrorInfo)
    val patience = patienceMs
    if (patience <= 0L || usual == C.TIME_UNSET) return usual

    val now = clock()
    val taskId = loadErrorInfo.loadEventInfo.loadTaskId
    if (runs.size > MAX_TRACKED_LOADS) runs.clear()
    val run = SlowLinkPolicy.next(runs[taskId], loadErrorInfo.loadEventInfo.bytesLoaded, now)
    runs[taskId] = run

    val slow = isTimeout(loadErrorInfo.exception)
    val usualRetries = super.getMinimumLoadableRetryCount(loadErrorInfo.mediaLoadData.dataType)
    if (SlowLinkPolicy.retries(slow, run, now, patience, usualRetries)) return usual

    runs.remove(taskId)
    if (slow) {
      lastGivenUp = "silent for ${SlowLinkPolicy.stalledForMs(run, now) / 1000} s over ${run.errors} tries"
    }
    return C.TIME_UNSET
  }

  override fun onLoadTaskConcluded(loadTaskId: Long) {
    runs.remove(loadTaskId)
    busyWaits.remove(loadTaskId)
    super.onLoadTaskConcluded(loadTaskId)
  }

  fun reset() {
    runs.clear()
    busyWaits.clear()
    lastGivenUp = null
    lastBusy = null
  }

  private companion object {
    const val MAX_TRACKED_LOADS = 64

    fun isTimeout(error: Throwable?): Boolean {
      var cause = error
      var depth = 0
      while (cause != null && depth < 12) {
        if (cause is SocketTimeoutException) return true
        if (cause is DataSourceException && cause.reason == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT) return true
        cause = cause.cause
        depth++
      }
      return false
    }
  }
}
