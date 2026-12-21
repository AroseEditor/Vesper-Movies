package com.vyse.player.exoplayer

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import java.util.Locale

@OptIn(UnstableApi::class)
object VideoDecodeCheck {

  private const val HD_LINES = 1088
  private const val HD_WIDTH = 1920

  private const val MAX_TRACKS = 6

  fun biggerThanHd(format: Format?): Boolean {
    if (format == null) return false
    val w = format.width
    val h = format.height
    if (w <= 0 || h <= 0) return false
    return maxOf(w, h) > HD_WIDTH + 128 || minOf(w, h) > HD_LINES
  }

  fun trackLines(tracks: Tracks): String? {
    val lines = mutableListOf<String>()
    for (group in tracks.groups) {
      if (group.type != C.TRACK_TYPE_VIDEO) continue
      for (i in 0 until group.length) {
        if (lines.size >= MAX_TRACKS) break
        val f = group.getTrackFormat(i)
        val support = runCatching { group.getTrackSupport(i) }.getOrDefault(-1)
        val playing = group.isTrackSelected(i)
        lines += "${describe(f)}: ${supportWords(support)}${if (playing) " (playing)" else ""}"
      }
    }
    return lines.takeIf { it.isNotEmpty() }?.joinToString("\n")
  }

  fun supportWords(support: Int): String = when (support) {
    C.FORMAT_HANDLED -> "the decoder takes it"
    C.FORMAT_EXCEEDS_CAPABILITIES -> "beyond what the decoder lists (EXCEEDS_CAPABILITIES)"
    C.FORMAT_UNSUPPORTED_SUBTYPE -> "no decoder for this codec (UNSUPPORTED_SUBTYPE)"
    C.FORMAT_UNSUPPORTED_DRM -> "protected, not playable here (UNSUPPORTED_DRM)"
    C.FORMAT_UNSUPPORTED_TYPE -> "not supported (UNSUPPORTED_TYPE)"
    else -> runCatching { Util.getFormatSupportString(support) }.getOrDefault("not known")
  }

  fun describe(f: Format): String = listOfNotNull(
    if (f.width > 0 && f.height > 0) "${f.width}×${f.height}" else null,
    f.codecs?.takeIf { it.isNotBlank() } ?: f.sampleMimeType,
    f.frameRate.takeIf { it > 0f }?.let { "${String.format(Locale.US, "%.3f", it).trimEnd('0').trimEnd('.')} fps" }
  ).joinToString(" ").ifEmpty { "video" }

  fun decoderLimit(context: Context, format: Format?): String? {
    if (format == null) return null
    val mime = format.sampleMimeType ?: return null
    if (!MimeTypes.isVideo(mime)) return null
    return runCatching {
      val decoders = decodersFor(format)
      if (decoders.isEmpty()) return@runCatching "No decoder on this device for $mime"
      decoders.take(3).joinToString("\n") { info ->
        val caps = info.capabilities?.videoCapabilities
        val max = caps?.let { "up to ${it.supportedWidths.upper}×${it.supportedHeights.upper}" }
        val words = when (judge(context, info, format)) {
          Judgement.TAKES -> "takes it"
          Judgement.NOT_THIS_LEVEL -> "not its profile or level"
          Judgement.NOT_THIS_SIZE -> "not at this size or rate"
        }
        listOfNotNull("${info.name}${if (info.softwareOnly) " (software)" else ""}", max, words).joinToString(", ")
      }
    }.getOrNull()
  }

  private enum class Judgement { TAKES, NOT_THIS_LEVEL, NOT_THIS_SIZE }

  private fun judge(context: Context, info: MediaCodecInfo, format: Format): Judgement {
    if (runCatching { info.isFormatSupported(context, format) }.getOrDefault(false)) return Judgement.TAKES
    val w = format.width
    val h = format.height
    if (w <= 0 || h <= 0) return Judgement.NOT_THIS_LEVEL
    val rate = if (format.frameRate > 0f) format.frameRate.toDouble() else Format.NO_VALUE.toDouble()
    val sized = runCatching { info.isVideoSizeAndRateSupported(w, h, rate) }.getOrDefault(true)
    return if (sized) Judgement.NOT_THIS_LEVEL else Judgement.NOT_THIS_SIZE
  }

  private fun decodersFor(format: Format): List<MediaCodecInfo> {
    val mime = format.sampleMimeType ?: return emptyList()
    val alternative = MediaCodecUtil.getAlternativeCodecMimeType(format)
    val all = MediaCodecUtil.getDecoderInfos(mime, false, false) +
      (if (alternative != null) MediaCodecUtil.getDecoderInfos(alternative, false, false) else emptyList())
    return all.sortedBy { if (it.hardwareAccelerated) 0 else 1 }
  }

  fun verdict(context: Context, codecs: String?, width: Int, height: Int, frameRate: Double): String {
    if (width <= 0 || height <= 0) return "unknown"
    val video = codecs?.let { Util.getCodecsOfType(it, C.TRACK_TYPE_VIDEO) }?.takeIf { it.isNotBlank() } ?: return "unknown"
    val mime = MimeTypes.getVideoMediaMimeType(video) ?: return "unknown"
    val format = Format.Builder()
      .setSampleMimeType(mime)
      .setCodecs(video)
      .setWidth(width)
      .setHeight(height)
      .setFrameRate(if (frameRate > 0) frameRate.toFloat() else Format.NO_VALUE.toFloat())
      .build()
    return runCatching {
      val decoders = decodersFor(format)
      if (decoders.isEmpty()) return@runCatching "no"
      val judged = decoders.map { judge(context, it, format) }
      when {
        judged.any { it == Judgement.TAKES } -> "yes"
        judged.any { it == Judgement.NOT_THIS_LEVEL } -> "level"
        else -> "no"
      }
    }.getOrDefault("unknown")
  }

  fun hasHardwareDecoder(mime: String): Boolean = runCatching {
    MediaCodecUtil.getDecoderInfos(mime, false, false).any { it.hardwareAccelerated && !it.softwareOnly }
  }.getOrDefault(false)
}
