package com.vyse.player.exoplayer

import androidx.media3.datasource.HttpDataSource
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

internal object ServerBusyPolicy {

  const val MAX_WAIT_MS = 65_000L

  const val MIN_WAIT_MS = 1_000L

  const val UNSAID_429_WAIT_MS = 15_000L

  const val MAX_WAITS = 2

  data class Busy(val status: Int, val retryAfter: String?)

  fun of(error: Throwable?): Busy? {
    var cause = error
    var depth = 0
    while (cause != null && depth < 8) {
      if (cause is HttpDataSource.InvalidResponseCodeException) {
        val status = cause.responseCode
        if (status != 429 && status != 503) return null
        val retryAfter = cause.headerFields.entries
          .firstOrNull { it.key?.equals("Retry-After", ignoreCase = true) == true }
          ?.value?.firstOrNull()
        return Busy(status, retryAfter)
      }
      cause = cause.cause
      depth++
    }
    return null
  }

  fun waitMs(busy: Busy, waited: Int, nowEpochMs: Long = System.currentTimeMillis()): Long? {
    val said = retryAfterMs(busy.retryAfter, nowEpochMs)
    if (busy.status == 503 && said == null) return 0L
    if (waited >= MAX_WAITS) return null
    return (said ?: UNSAID_429_WAIT_MS).coerceIn(MIN_WAIT_MS, MAX_WAIT_MS)
  }

  fun retryAfterMs(header: String?, nowEpochMs: Long = System.currentTimeMillis()): Long? {
    val value = header?.trim()
    if (value.isNullOrEmpty()) return null
    value.toLongOrNull()?.let { return (it * 1000L).coerceAtLeast(0L) }
    return try {
      val at = ZonedDateTime.parse(value, DateTimeFormatter.RFC_1123_DATE_TIME.withLocale(Locale.US))
      (at.toInstant().toEpochMilli() - nowEpochMs).coerceAtLeast(0L)
    } catch (_: Exception) {
      null
    }
  }
}
