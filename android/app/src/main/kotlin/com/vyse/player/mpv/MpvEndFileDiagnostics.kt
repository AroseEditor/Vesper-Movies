package com.vyse.player.mpv

import com.edde746.mpv.EndFileReason
import com.edde746.mpv.LogLevel
import com.edde746.mpv.MpvError
import com.edde746.mpv.MpvEvent

internal class MpvEndFileDiagnostics {
  private var errorMessage: String? = null

  companion object {
    const val CAUSE_AUDIO_OUTPUT_FAILED = "audio-output-failed"
  }

  fun onStartFile() {
    errorMessage = null
  }

  fun onLogMessage(message: MpvEvent.LogMessage) {
    if (message.level == LogLevel.Fatal || message.level == LogLevel.Error) {
      errorMessage = message.text.takeIf { it.isNotBlank() }
    }
  }

  fun onEndFile(event: MpvEvent.EndFile): Map<String, Any>? {
    val data = mutableMapOf<String, Any>()
    event.sourceId?.let { data["sourceId"] = it }
    event.reason?.let { reason ->
      data["reason"] = reason.id
      if (reason == EndFileReason.Error) {
        event.error?.let { data["error"] = it.code }
        (errorMessage ?: event.errorMessage)?.let { data["message"] = it }
        if (event.error == MpvError.AoInitFailed) data["cause"] = CAUSE_AUDIO_OUTPUT_FAILED
      }
    }
    errorMessage = null
    return data.takeIf { it.isNotEmpty() }
  }
}
