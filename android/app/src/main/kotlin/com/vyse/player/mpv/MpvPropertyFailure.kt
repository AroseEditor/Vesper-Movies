package com.vyse.player.mpv

import com.edde746.mpv.MpvException

internal fun mpvPropertyFailureDetails(property: String, failure: Throwable, sessionFailure: Throwable?): Map<String, Any> {
  val details = linkedMapOf<String, Any>("property" to property, "sessionFailed" to (failure === sessionFailure))
  val mpvError = (failure as? MpvException)?.let(::mpvErrorCode)
  when {
    failure is MpvOperationTimeout -> {
      details["failure"] = "unresponsive"
      details["operation"] = failure.operation
    }
    mpvError != null -> {
      details["failure"] = "mpvError"
      details["mpvError"] = mpvError
      details["mpvErrorName"] = mpvErrorName(mpvError)
    }
    else -> {
      details["failure"] = "exception"
      details["exception"] = failure.javaClass.simpleName.ifEmpty { failure.javaClass.name }
    }
  }
  return details
}

private val mpvErrorSuffix = Regex("""error (-\d+)$""")

private fun mpvErrorCode(error: MpvException): Int? = error.message?.let { mpvErrorSuffix.find(it) }?.groupValues?.get(1)?.toIntOrNull()

private fun mpvErrorName(code: Int): String = when (code) {
  -1 -> "event queue full"
  -2 -> "memory allocation failed"
  -3 -> "core not initialized"
  -4 -> "invalid parameter"
  -5 -> "option not found"
  -6 -> "unsupported format for accessing option"
  -7 -> "error setting option"
  -8 -> "property not found"
  -9 -> "unsupported format for accessing property"
  -10 -> "property unavailable"
  -11 -> "error accessing property"
  -12 -> "error running command"
  -13 -> "loading failed"
  -14 -> "audio output initialization failed"
  -15 -> "video output initialization failed"
  -16 -> "no audio or video data played"
  -17 -> "unrecognized file format"
  -18 -> "not supported"
  -19 -> "operation not implemented"
  -20 -> "something happened"
  else -> "unknown error"
}
