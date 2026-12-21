package com.vyse.player.exoplayer

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.util.Log
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioCapabilities

private const val TAG = "AudioOutputPolicy"

internal fun isPassthroughAudioMimeType(mimeType: String): Boolean = when (mimeType) {
  "audio/ac3",
  "audio/eac3",
  "audio/eac3-joc",
  "audio/ac4",
  "audio/vnd.dts",
  "audio/vnd.dts.hd",
  "audio/vnd.dts.uhd",
  MimeTypes.AUDIO_TRUEHD -> true
  else -> false
}

internal fun shouldBlockDirectOutputForPassthrough(mimeType: String, audioPassthroughEnabled: Boolean): Boolean = !audioPassthroughEnabled && isPassthroughAudioMimeType(mimeType)

internal fun isFfmpegDtsMimeType(mimeType: String): Boolean = mimeType == MimeTypes.AUDIO_DTS || mimeType == MimeTypes.AUDIO_DTS_HD

internal fun shouldForceFfmpegDtsDecode(
  mimeType: String,
  directOutputBlocked: () -> Boolean,
  routeCanBitstreamDts: () -> Boolean
): Boolean = isFfmpegDtsMimeType(mimeType) && (directOutputBlocked() || !routeCanBitstreamDts())

internal fun isPcmEncoding(encoding: Int): Boolean = when (encoding) {
  AudioFormat.ENCODING_PCM_8BIT,
  AudioFormat.ENCODING_PCM_16BIT,
  AudioFormat.ENCODING_PCM_FLOAT,
  AudioFormat.ENCODING_PCM_24BIT_PACKED,
  AudioFormat.ENCODING_PCM_32BIT -> true
  else -> false
}

internal enum class MpvIecShape { STEREO_48K, STEREO_192K, SURROUND_192K }

private enum class MpvTransportOrder { RAW_THEN_CARRIER, CARRIER_THEN_RAW }

private class MpvSpdifCodec(
  val name: String,
  val encoding: Int,
  val shape: MpvIecShape,
  val order: MpvTransportOrder
)

private val MPV_SPDIF_CODECS: List<MpvSpdifCodec> = listOf(
  MpvSpdifCodec("ac3", C.ENCODING_AC3, MpvIecShape.STEREO_48K, MpvTransportOrder.RAW_THEN_CARRIER),
  MpvSpdifCodec("eac3", C.ENCODING_E_AC3, MpvIecShape.STEREO_192K, MpvTransportOrder.RAW_THEN_CARRIER),
  MpvSpdifCodec("truehd", C.ENCODING_DOLBY_TRUEHD, MpvIecShape.SURROUND_192K, MpvTransportOrder.CARRIER_THEN_RAW),
  MpvSpdifCodec("dts", C.ENCODING_DTS, MpvIecShape.STEREO_48K, MpvTransportOrder.RAW_THEN_CARRIER),
  MpvSpdifCodec("dts-hd", C.ENCODING_DTS_HD, MpvIecShape.SURROUND_192K, MpvTransportOrder.CARRIER_THEN_RAW)
)

internal fun mpvSpdifCodecs(
  supportsEncoding: (Int) -> Boolean,
  supportsShape: (MpvIecShape) -> Boolean,
  supportsRawTrack: (Int) -> Boolean = { false },
  sinkDecodes: (Int) -> Boolean = { true }
): String {
  val carried = MPV_SPDIF_CODECS.filter {
    supportsEncoding(it.encoding) &&
      sinkDecodes(it.encoding) &&
      when (it.order) {
        MpvTransportOrder.RAW_THEN_CARRIER -> supportsRawTrack(it.encoding) || supportsShape(it.shape)
        MpvTransportOrder.CARRIER_THEN_RAW -> supportsShape(it.shape) || supportsRawTrack(it.encoding)
      }
  }
  val dtsHd = carried.any { it.name == "dts-hd" }
  return (if (dtsHd) carried.filterNot { it.name == "dts" } else carried).joinToString(",") { it.name }
}

@Suppress("DEPRECATION")
@OptIn(UnstableApi::class)
internal fun supportedMpvSpdifCodecs(context: Context): String {
  val audioAttributes = movieMedia3AudioAttributes()
  val capabilities = try {
    AudioCapabilities.getCapabilities(context, audioAttributes, null)
  } catch (error: Exception) {
    Log.w(TAG, "Audio route capabilities unavailable; mpv will decode instead of bitstreaming", error)
    return ""
  }
  val shapeProbed = HashMap<MpvIecShape, Boolean>(3)
  val rawProbed = HashMap<Int, Boolean>(3)
  val sinkDecodesDts by lazy { hdmiSinkDecodesDts(context) }
  val codecs = mpvSpdifCodecs(
    capabilities::supportsEncoding,
    { shape -> shapeProbed.getOrPut(shape) { routeTakesIecShape(context, shape) } },
    { encoding -> rawProbed.getOrPut(encoding) { supportsMpvRawTrack(context, encoding) } },
    { encoding -> !isDtsEncoding(encoding) || sinkDecodesDts }
  )
  if (codecs.isEmpty()) {
    Log.i(TAG, "Route takes no passthrough track mpv can fill; mpv will decode instead of bitstreaming")
  } else {
    Log.i(TAG, "mpv will bitstream: $codecs")
  }
  return codecs
}

private fun routeTakesIecShape(context: Context, shape: MpvIecShape): Boolean = when (shape) {
  MpvIecShape.STEREO_48K -> supportsMpvIecShape(context)
  MpvIecShape.STEREO_192K -> supportsMpvHighRateIecShape(context)
  MpvIecShape.SURROUND_192K -> supportsIecCarrier(context)
}

private const val MPV_IEC_SAMPLE_RATE = 48_000
private const val MPV_IEC_CHANNEL_COUNT = 2
private const val MPV_IEC_HIGH_SAMPLE_RATE = 192_000

internal fun supportsMpvIecShape(context: Context): Boolean = iecRouteSupported(
  sdkInt = Build.VERSION.SDK_INT,
  canSizeBuffer = { canSizeIecBuffer(MPV_IEC_SAMPLE_RATE, AudioFormat.CHANNEL_OUT_STEREO) },
  bitstreamSupported = {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
      iecBitstreamSupported(iecProbeFormat(MPV_IEC_SAMPLE_RATE, AudioFormat.CHANNEL_OUT_STEREO))
  },
  directPlaybackSupported = {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
      iecDirectPlaybackSupported(iecProbeFormat(MPV_IEC_SAMPLE_RATE, AudioFormat.CHANNEL_OUT_STEREO))
  },
  hdmiRouteAdvertised = { hdmiAdvertisesIecRoute(context, MPV_IEC_SAMPLE_RATE, MPV_IEC_CHANNEL_COUNT) }
)

internal fun supportsMpvRawTrack(context: Context, encoding: Int): Boolean {
  val sampleRate = mpvRawSampleRate(encoding)
  val channelMask = mpvRawChannelMask(encoding)
  return iecRouteSupported(
    sdkInt = Build.VERSION.SDK_INT,
    canSizeBuffer = { canSizeDirectBuffer(sampleRate, channelMask, encoding) },
    bitstreamSupported = {
      Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        rawTrackDirectSupported(directProbeFormat(encoding, sampleRate, channelMask))
    },
    directPlaybackSupported = {
      Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
        iecDirectPlaybackSupported(directProbeFormat(encoding, sampleRate, channelMask))
    },
    hdmiRouteAdvertised = { mpvRawTrackWithoutOracle(encoding) }
  )
}

internal fun mpvRawTrackWithoutOracle(encoding: Int): Boolean = MPV_SPDIF_CODECS.any { it.encoding == encoding && it.order == MpvTransportOrder.RAW_THEN_CARRIER }

internal fun mpvRawSampleRate(encoding: Int): Int = if (encoding == C.ENCODING_DOLBY_TRUEHD) MPV_IEC_HIGH_SAMPLE_RATE else MPV_IEC_SAMPLE_RATE

internal fun mpvRawChannelMask(encoding: Int): Int = when (encoding) {
  C.ENCODING_DTS_HD, C.ENCODING_DOLBY_TRUEHD -> AudioFormat.CHANNEL_OUT_7POINT1_SURROUND
  else -> AudioFormat.CHANNEL_OUT_STEREO
}

internal fun rawTrackDirectModeUsable(support: Int): Boolean = support != AudioManager.DIRECT_PLAYBACK_NOT_SUPPORTED

internal fun iecShapeDirectModeUsable(support: Int): Boolean = (support and AudioManager.DIRECT_PLAYBACK_BITSTREAM_SUPPORTED) != 0

internal fun supportsMpvHighRateIecShape(context: Context): Boolean = iecRouteSupported(
  sdkInt = Build.VERSION.SDK_INT,
  canSizeBuffer = { canSizeIecBuffer(MPV_IEC_HIGH_SAMPLE_RATE, AudioFormat.CHANNEL_OUT_STEREO) },
  bitstreamSupported = {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
      iecBitstreamSupported(iecProbeFormat(MPV_IEC_HIGH_SAMPLE_RATE, AudioFormat.CHANNEL_OUT_STEREO))
  },
  directPlaybackSupported = {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
      iecDirectPlaybackSupported(iecProbeFormat(MPV_IEC_HIGH_SAMPLE_RATE, AudioFormat.CHANNEL_OUT_STEREO))
  },
  hdmiRouteAdvertised = { hdmiAdvertisesIecRoute(context, MPV_IEC_HIGH_SAMPLE_RATE, MPV_IEC_CHANNEL_COUNT) }
)

internal fun supportsIecCarrier(context: Context): Boolean = iecRouteSupported(
  sdkInt = Build.VERSION.SDK_INT,
  canSizeBuffer = { canSizeIecBuffer(IecCarrier.SAMPLE_RATE, AudioFormat.CHANNEL_OUT_7POINT1_SURROUND) },
  bitstreamSupported = {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
      iecBitstreamSupported(iecProbeFormat(IecCarrier.SAMPLE_RATE, AudioFormat.CHANNEL_OUT_7POINT1_SURROUND))
  },
  directPlaybackSupported = {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
      iecDirectPlaybackSupported(iecProbeFormat(IecCarrier.SAMPLE_RATE, AudioFormat.CHANNEL_OUT_7POINT1_SURROUND))
  },
  hdmiRouteAdvertised = { hdmiAdvertisesIecRoute(context, IecCarrier.SAMPLE_RATE, IecCarrier.CHANNEL_COUNT) }
)

internal fun dtsHdCarrierUsable(
  supportsEncoding: (Int) -> Boolean,
  supportsCarrier: () -> Boolean,
  sinkDecodesDts: () -> Boolean = { true }
): Boolean = supportsEncoding(C.ENCODING_DTS_HD) && sinkDecodesDts() && supportsCarrier()

internal fun supportsDtsHdIecCarrier(context: Context): Boolean = dtsHdCarrierUsable(
  supportsEncoding = { encoding -> routeSupportsEncoding(context, encoding) },
  supportsCarrier = { supportsIecCarrier(context) },
  sinkDecodesDts = { hdmiSinkDecodesDts(context) }
)

internal fun isDtsEncoding(encoding: Int): Boolean = encoding == C.ENCODING_DTS || encoding == C.ENCODING_DTS_HD

private const val ENCODING_DTS_UHD_P1 = 27
private const val ENCODING_DTS_HD_MA = 29
private const val ENCODING_DTS_UHD_P2 = 30

private fun isDtsSinkEncoding(encoding: Int): Boolean = when (encoding) {
  AudioFormat.ENCODING_DTS,
  AudioFormat.ENCODING_DTS_HD,
  ENCODING_DTS_UHD_P1,
  ENCODING_DTS_HD_MA,
  ENCODING_DTS_UHD_P2 -> true
  else -> false
}

internal fun sinkAdvertisesDts(hdmiSinkEncodings: List<IntArray>): Boolean {
  val undescribed = { encodings: IntArray -> encodings.none { !isPcmEncoding(it) && it != AudioFormat.ENCODING_IEC61937 } }
  if (hdmiSinkEncodings.isEmpty() || hdmiSinkEncodings.any(undescribed)) return true
  return hdmiSinkEncodings.any { encodings -> encodings.any(::isDtsSinkEncoding) }
}

internal class AudioOutputRef(val type: Int, val address: String, val encodings: IntArray = IntArray(0))

internal fun movieSinkEncodings(
  outputs: List<AudioOutputRef>,
  activeRoute: List<AudioOutputRef>?,
  isHdmiOutput: (Int) -> Boolean = ::isHdmiOutputType
): List<IntArray> {
  val hdmiOutputs = outputs.filter { isHdmiOutput(it.type) }
  if (activeRoute.isNullOrEmpty()) return hdmiOutputs.map { it.encodings }
  val activeHdmi = activeRoute.filter { isHdmiOutput(it.type) }
  if (activeHdmi.isEmpty()) return emptyList()
  return hdmiOutputs
    .filter { device -> activeHdmi.any { it.type == device.type && it.address == device.address } }
    .ifEmpty { hdmiOutputs }
    .map { it.encodings }
}

private fun isHdmiOutputType(type: Int): Boolean = type == AudioDeviceInfo.TYPE_HDMI ||
  type == AudioDeviceInfo.TYPE_HDMI_ARC ||
  (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && type == AudioDeviceInfo.TYPE_HDMI_EARC)

private fun movieHdmiSinkEncodings(manager: AudioManager): List<IntArray> {
  val outputs = manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { device ->
    val address = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) device.address else ""
    AudioOutputRef(device.type, address, device.encodings)
  }
  val activeRoute = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
    manager.getAudioDevicesForAttributes(movieAudioAttributes()).map { AudioOutputRef(it.type, it.address) }
  } else {
    null
  }
  return movieSinkEncodings(outputs, activeRoute)
}

@Volatile private var lastLoggedSinkVerdict: String? = null

private fun hdmiSinkDecodesDts(context: Context): Boolean = try {
  val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
  val hdmiSinkEncodings = movieHdmiSinkEncodings(manager)
  sinkAdvertisesDts(hdmiSinkEncodings).also { decodes ->
    val verdict = "$decodes ${hdmiSinkEncodings.joinToString { it.contentToString() }}"
    if (verdict != lastLoggedSinkVerdict) {
      lastLoggedSinkVerdict = verdict
      if (!decodes) {
        Log.i(TAG, "HDMI sink advertises no DTS (${hdmiSinkEncodings.joinToString { it.contentToString() }}); DTS will not be bitstreamed")
      }
    }
  }
} catch (error: Exception) {
  Log.w(TAG, "HDMI sink inspection failed; keeping the DTS carrier decision to the route probes", error)
  true
}

@Suppress("DEPRECATION")
@OptIn(UnstableApi::class)
private fun routeSupportsEncoding(context: Context, encoding: Int): Boolean = try {
  AudioCapabilities.getCapabilities(context, movieMedia3AudioAttributes(), null).supportsEncoding(encoding)
} catch (error: Exception) {
  Log.w(TAG, "Audio route capabilities unavailable; DTS-HD will not bitstream", error)
  false
}

internal fun iecRouteSupported(
  sdkInt: Int,
  canSizeBuffer: () -> Boolean,
  bitstreamSupported: () -> Boolean,
  directPlaybackSupported: () -> Boolean,
  hdmiRouteAdvertised: () -> Boolean
): Boolean = when {
  sdkInt < Build.VERSION_CODES.N -> false
  !canSizeBuffer() -> false
  sdkInt >= Build.VERSION_CODES.TIRAMISU -> bitstreamSupported()
  sdkInt >= Build.VERSION_CODES.Q -> directPlaybackSupported()
  else -> hdmiRouteAdvertised()
}

private fun canSizeIecBuffer(sampleRate: Int, channelMask: Int): Boolean = canSizeDirectBuffer(sampleRate, channelMask, AudioFormat.ENCODING_IEC61937)

private fun canSizeDirectBuffer(sampleRate: Int, channelMask: Int, encoding: Int): Boolean = try {
  AudioTrack.getMinBufferSize(sampleRate, channelMask, encoding) > 0
} catch (error: Exception) {
  false
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private fun iecBitstreamSupported(format: AudioFormat): Boolean = iecShapeDirectModeUsable(directPlaybackSupport(format))

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private fun rawTrackDirectSupported(format: AudioFormat): Boolean = rawTrackDirectModeUsable(directPlaybackSupport(format))

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private fun directPlaybackSupport(format: AudioFormat): Int = try {
  AudioManager.getDirectPlaybackSupport(format, movieAudioAttributes())
} catch (error: Exception) {
  Log.w(TAG, "Direct playback probe failed; not offering bitstream output", error)
  AudioManager.DIRECT_PLAYBACK_NOT_SUPPORTED
}

@RequiresApi(Build.VERSION_CODES.Q)
@Suppress("DEPRECATION")
private fun iecDirectPlaybackSupported(format: AudioFormat): Boolean = try {
  AudioTrack.isDirectPlaybackSupported(format, movieAudioAttributes())
} catch (error: Exception) {
  Log.w(TAG, "IEC 61937 route probe failed; not offering bitstream output", error)
  false
}

private fun hdmiAdvertisesIecRoute(context: Context, sampleRate: Int, channelCount: Int): Boolean = try {
  val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
  manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { device ->
    (device.type == AudioDeviceInfo.TYPE_HDMI || device.type == AudioDeviceInfo.TYPE_HDMI_ARC) &&
      device.encodings.contains(AudioFormat.ENCODING_IEC61937) &&
      device.sampleRates.contains(sampleRate) &&
      device.channelCounts.contains(channelCount)
  }
} catch (error: Exception) {
  Log.w(TAG, "HDMI route inspection failed; not offering IEC 61937 output", error)
  false
}

private fun iecProbeFormat(sampleRate: Int, channelMask: Int): AudioFormat = directProbeFormat(AudioFormat.ENCODING_IEC61937, sampleRate, channelMask)

private fun directProbeFormat(encoding: Int, sampleRate: Int, channelMask: Int): AudioFormat = AudioFormat.Builder()
  .setEncoding(encoding)
  .setChannelMask(channelMask)
  .setSampleRate(sampleRate)
  .build()

private fun movieMedia3AudioAttributes(): AudioAttributes = AudioAttributes.Builder()
  .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
  .setUsage(C.USAGE_MEDIA)
  .build()

private fun movieAudioAttributes(): android.media.AudioAttributes = movieMedia3AudioAttributes().getPlatformAudioAttributes()
