package com.vyse.player.exoplayer

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import io.github.anilbeesetti.nextlib.media3ext.ffdecoder.FfmpegLibrary
import java.util.concurrent.ConcurrentHashMap

@OptIn(UnstableApi::class)
internal object SoftwareVideo {
  const val AUTO = "auto"
  const val HARDWARE = "hardware"
  const val SOFTWARE = "software"

  @Volatile
  var mode: String = AUTO
    set(value) {
      field = if (value == HARDWARE || value == SOFTWARE) value else AUTO
    }

  @Volatile
  var context: Context? = null

  private const val AUTO_MAX_PIXELS = 1920L * 1088L

  fun allows(format: Format): Boolean = when (mode) {
    HARDWARE -> false
    SOFTWARE -> true
    else -> autoAllows(format)
  }

  fun leftToSoftware(format: Format): Boolean {
    if (mode != SOFTWARE || format.cryptoType != C.CRYPTO_TYPE_NONE) return false
    val mime = format.sampleMimeType ?: return false
    return runCatching { FfmpegLibrary.supportsFormat(mime) }.getOrDefault(false)
  }

  private fun autoAllows(format: Format): Boolean {
    val w = format.width
    val h = format.height
    if (w <= 0 || h <= 0 || w.toLong() * h > AUTO_MAX_PIXELS) return false
    return !deviceTakes(format)
  }

  private val asked = ConcurrentHashMap<String, Boolean>()

  private fun deviceTakes(format: Format): Boolean {
    val mime = format.sampleMimeType ?: return true
    val key = "$mime|${format.codecs}|${format.width}x${format.height}|${format.frameRate}|${format.colorInfo?.colorTransfer}"
    return asked.getOrPut(key) {
      runCatching {
        val app = context ?: return@runCatching true
        val alternative = MediaCodecUtil.getAlternativeCodecMimeType(format)
        val decoders = MediaCodecUtil.getDecoderInfos(mime, false, false) +
          (if (alternative != null) MediaCodecUtil.getDecoderInfos(alternative, false, false) else emptyList())
        decoders.any { runCatching { it.isFormatSupported(app, format) }.getOrDefault(false) }
      }.getOrDefault(true)
    }
  }
}
