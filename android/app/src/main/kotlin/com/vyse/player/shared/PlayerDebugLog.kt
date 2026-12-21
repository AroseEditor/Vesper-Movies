package com.vyse.player.shared

import android.util.Log

object PlayerDebugLog {
  @Volatile var enabled: Boolean = false

  fun isVerbose(level: String?): Boolean = level == "v" || level == "debug" || level == "trace"

  fun applyLogLevel(level: String?) {
    enabled = isVerbose(level)
  }

  inline fun d(tag: String, message: () -> String) {
    if (enabled) Log.d(tag, message())
  }

  inline fun d(tag: String, throwable: Throwable?, message: () -> String) {
    if (enabled) Log.d(tag, message(), throwable)
  }
}
