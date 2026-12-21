package com.vyse.player.exoplayer

import android.content.Context
import android.media.AudioDeviceInfo
import android.os.Build
import android.os.Handler
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.util.Clock
import androidx.media3.common.util.UnstableApi
import androidx.media3.decoder.DecoderInputBuffer
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.analytics.PlayerId
import androidx.media3.exoplayer.audio.AudioOutput
import androidx.media3.exoplayer.audio.AudioOutputProvider
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.AudioTrackAudioOutputProvider
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.DefaultAudioTrackBufferSizeProvider
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import com.vyse.player.TvDetection
import io.github.anilbeesetti.nextlib.media3ext.ffdecoder.FfmpegLibrary
import io.github.anilbeesetti.nextlib.media3ext.ffdecoder.FfmpegVideoRenderer
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.abs

@OptIn(UnstableApi::class)
class VyseRenderersFactory(context: Context) : DefaultRenderersFactory(context) {

  private val forceSetOutputSurfaceWorkaround: Boolean = TvDetection.isTv(context)

  val audioDelayUs = AtomicLong(0L)

  private val identityChannelMixingMatrices = Array(DownmixMatrices.MAX_MIXING_CHANNELS) { index ->
    val channelCount = index + 1
    ChannelMixingMatrix(
      channelCount,
      channelCount,
      DownmixMatrices.identityCoefficients(channelCount)
    )
  }

  val channelMixProcessor = ChannelMixingAudioProcessor().apply {
    for (matrix in identityChannelMixingMatrices) putChannelMixingMatrix(matrix)
  }

  fun identityChannelMixingMatrix(channelCount: Int): ChannelMixingMatrix = identityChannelMixingMatrices[channelCount - 1]

  var shouldBlockDirectAudioOutput: ((Format) -> Boolean)? = null

  var onAudioCapabilitiesChanged: (() -> Unit)? = null

  var audioDiagnosticsLogger: ((String, String, String) -> Unit)? = null

  var videoDiagnosticsLogger: ((String, String, String) -> Unit)? = null

  override fun buildVideoRenderers(
    context: Context,
    extensionRendererMode: Int,
    mediaCodecSelector: MediaCodecSelector,
    enableDecoderFallback: Boolean,
    eventHandler: Handler,
    eventListener: VideoRendererEventListener,
    allowedVideoJoiningTimeMs: Long,
    out: ArrayList<Renderer>
  ) {
    super.buildVideoRenderers(
      context,
      extensionRendererMode,
      mediaCodecSelector,
      enableDecoderFallback,
      eventHandler,
      eventListener,
      allowedVideoJoiningTimeMs,
      out
    )
    val index = out.indexOfFirst { it.javaClass == MediaCodecVideoRenderer::class.java }
    if (index < 0) return
    out[index] = DvSanitizingVideoRenderer(
      MediaCodecVideoRenderer.Builder(context)
        .setCodecAdapterFactory(codecAdapterFactory)
        .setMediaCodecSelector(mediaCodecSelector)
        .setAllowedJoiningTimeMs(allowedVideoJoiningTimeMs)
        .setEnableDecoderFallback(enableDecoderFallback)
        .setEventHandler(eventHandler)
        .setEventListener(eventListener)
        .setMaxDroppedFramesToNotify(MAX_DROPPED_VIDEO_FRAME_COUNT_TO_NOTIFY),
      forceSetOutputSurfaceWorkaround,
      videoDiagnosticsLogger
    )
    if (extensionRendererMode != EXTENSION_RENDERER_MODE_OFF &&
      runCatching { FfmpegLibrary.isAvailable() }.getOrDefault(false)
    ) {
      SoftwareVideo.context = context.applicationContext
      FfmpegVideoRenderer.gate = FfmpegVideoRenderer.Gate { format -> SoftwareVideo.allows(format) }
      out.add(
        index + 1,
        FfmpegVideoRenderer(allowedVideoJoiningTimeMs, eventHandler, eventListener, MAX_DROPPED_VIDEO_FRAME_COUNT_TO_NOTIFY)
      )
      videoDiagnosticsLogger?.invoke("info", "video", "Software video decoder: FFmpeg ${FfmpegLibrary.getVersion()} (${SoftwareVideo.mode})")
    } else {
      videoDiagnosticsLogger?.invoke("warn", "video", "Software video decoder not loaded")
    }
  }

  override fun buildAudioRenderers(
    context: Context,
    extensionRendererMode: Int,
    mediaCodecSelector: MediaCodecSelector,
    enableDecoderFallback: Boolean,
    audioSink: AudioSink,
    eventHandler: Handler,
    eventListener: AudioRendererEventListener,
    out: ArrayList<Renderer>
  ) {
    val firstAudioIndex = out.size
    super.buildAudioRenderers(
      context,
      extensionRendererMode,
      mediaCodecSelector,
      enableDecoderFallback,
      audioSink,
      eventHandler,
      eventListener,
      out
    )
    audioDiagnosticsLogger?.invoke(
      "info",
      "audio",
      "Audio renderers: " + out.subList(firstAudioIndex, out.size).joinToString { it.name }
    )
  }

  private var iecCarrierSink: IecCarrierSink? = null

  fun beginMediaItem() {
    iecCarrierSink?.beginMediaItem()
  }

  override fun buildAudioSink(
    context: Context,
    enableFloatOutput: Boolean,
    enableAudioOutputPlaybackParams: Boolean
  ): AudioSink {
    @Suppress("DEPRECATION")
    val bufferSizeProvider = DefaultAudioTrackBufferSizeProvider.Builder()
      .setMinPcmBufferDurationUs(500_000)
      .setMaxPcmBufferDurationUs(1_000_000)
      .setPcmBufferMultiplicationFactor(4)
      .setPassthroughBufferDurationUs(500_000)
      .build()

    val realProvider = AudioTrackAudioOutputProvider.Builder(context)
      .setAudioTrackBufferSizeProvider(bufferSizeProvider)
      .build()

    val rawPositionUs = AtomicLong(Long.MIN_VALUE)

    val defaultSink = DefaultAudioSink.Builder(context)
      .setEnableFloatOutput(enableFloatOutput)
      .setEnableAudioOutputPlaybackParameters(enableAudioOutputPlaybackParams)
      .setAudioProcessors(arrayOf(channelMixProcessor))
      .setAudioOutputProvider(RawPositionOutputProvider(realProvider, rawPositionUs, audioDiagnosticsLogger))
      .build()

    val processedSink = PositionFixAudioSink(
      defaultSink,
      rawPositionUs,
      audioDelayUs,
      shouldBlockDirectAudioOutput,
      onAudioCapabilitiesChanged,
      audioDiagnosticsLogger
    )

    return IecCarrierSink(
      defaultSink = processedSink,
      carrierSink = buildCarrierSink(context, bufferSizeProvider),
      carrierRouteAvailable = { format -> carrierRouteAvailableFor(context, format) },
      directOutputBlocked = { format -> shouldBlockDirectAudioOutput?.invoke(format) == true },
      log = audioDiagnosticsLogger
    ).also { iecCarrierSink = it }
  }

  private fun carrierRouteAvailableFor(context: Context, format: Format): Boolean = if (format.sampleMimeType == MimeTypes.AUDIO_DTS_HD) supportsDtsHdIecCarrier(context) else supportsIecCarrier(context)

  private fun buildCarrierSink(
    context: Context,
    bufferSizeProvider: DefaultAudioTrackBufferSizeProvider
  ): AudioSink {
    val provider = AudioTrackAudioOutputProvider.Builder(context)
      .setAudioTrackBufferSizeProvider(bufferSizeProvider)
      .apply {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
          setAudioTrackBuilderModifier { builder, config ->
            builder.setAudioFormat(
              android.media.AudioFormat.Builder()
                .setEncoding(android.media.AudioFormat.ENCODING_IEC61937)
                .setChannelMask(android.media.AudioFormat.CHANNEL_OUT_7POINT1_SURROUND)
                .setSampleRate(config.sampleRate)
                .build()
            )
            audioDiagnosticsLogger?.invoke(
              "info",
              "audio",
              "Carrier AudioTrack: encoding=IEC61937 rate=${config.sampleRate} " +
                "mask=0x${android.media.AudioFormat.CHANNEL_OUT_7POINT1_SURROUND.toString(16)} " +
                "buffer=${config.bufferSize}"
            )
          }
        }
      }
      .build()

    return DefaultAudioSink.Builder(context)
      .setEnableFloatOutput(false)
      .setAudioProcessorChain(EmptyAudioProcessorChain())
      .setAudioOutputProvider(provider)
      .build()
  }
}

@OptIn(UnstableApi::class)
private class EmptyAudioProcessorChain : DefaultAudioSink.AudioProcessorChain {
  override fun getAudioProcessors(): Array<AudioProcessor> = emptyArray()
  override fun applyPlaybackParameters(playbackParameters: PlaybackParameters): PlaybackParameters = playbackParameters
  override fun applySkipSilenceEnabled(skipSilenceEnabled: Boolean): Boolean = false
  override fun getMediaDuration(playoutDuration: Long): Long = playoutDuration
  override fun getSkippedOutputFrameCount(): Long = 0L
}

@OptIn(UnstableApi::class)
private class PositionFixAudioSink(
  sink: AudioSink,
  private val rawPositionUs: AtomicLong,
  private val audioDelayUs: AtomicLong,
  private val shouldBlockDirectAudioOutput: ((Format) -> Boolean)?,
  private val onAudioCapabilitiesChanged: (() -> Unit)?,
  private val log: ((String, String, String) -> Unit)?
) : ForwardingAudioSink(sink) {

  private var startMediaTimeUs = Long.MIN_VALUE
  private var suppressedErrorCount = 0

  private var currentSpeed = 1.0f
  private var refMediaTimeUs = Long.MIN_VALUE
  private var refRawPositionUs = 0L

  private var recoveryDurationUs = 0L
  private val loggedDirectBlockMimeTypes = mutableSetOf<String>()
  private var loggedFirstBuffer = false

  override fun supportsFormat(format: Format): Boolean {
    if (blocksDirectAudioOutput(format)) return false
    return super.supportsFormat(format)
  }

  override fun getFormatSupport(format: Format): Int {
    if (blocksDirectAudioOutput(format)) return AudioSink.SINK_FORMAT_UNSUPPORTED
    return super.getFormatSupport(format)
  }

  private fun blocksDirectAudioOutput(format: Format): Boolean {
    if (shouldBlockDirectAudioOutput?.invoke(format) != true) return false
    val mimeType = format.sampleMimeType ?: "unknown"
    if (loggedDirectBlockMimeTypes.add(mimeType)) {
      log?.invoke(
        "info",
        "audio",
        "Blocking direct $mimeType output; decoded PCM output will be preferred"
      )
    }
    return true
  }

  override fun handleBuffer(
    buffer: ByteBuffer,
    presentationTimeUs: Long,
    encodedAccessUnitCount: Int
  ): Boolean {
    if (!loggedFirstBuffer && buffer.hasRemaining()) {
      loggedFirstBuffer = true
      log?.invoke(
        "debug",
        "audio-sink",
        "First buffer: size=${buffer.remaining()}B, pts=${presentationTimeUs}us, accessUnits=$encodedAccessUnitCount"
      )
    }
    if (startMediaTimeUs == Long.MIN_VALUE) {
      startMediaTimeUs = presentationTimeUs
      refMediaTimeUs = presentationTimeUs
      refRawPositionUs = 0
      val delayUs = audioDelayUs.get()
      recoveryDurationUs = if (delayUs == 0L) 0L else maxOf(200_000L, 2L * abs(delayUs))
    }
    return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount)
  }

  override fun setPlaybackParameters(playbackParameters: PlaybackParameters) {
    val rawPos = rawPositionUs.get()
    if (rawPos > 0 && refMediaTimeUs != Long.MIN_VALUE) {
      refMediaTimeUs = refMediaTimeUs + ((rawPos - refRawPositionUs) * currentSpeed).toLong()
      refRawPositionUs = rawPos
    }
    currentSpeed = playbackParameters.speed
    super.setPlaybackParameters(playbackParameters)
  }

  override fun getCurrentPositionUs(sourceEnded: Boolean): Long {
    val delegatePos = super.getCurrentPositionUs(sourceEnded)
    if (delegatePos == Long.MIN_VALUE || refMediaTimeUs == Long.MIN_VALUE) {
      return delegatePos
    }

    val rawPos = rawPositionUs.get()
    val basePos = if (rawPos <= 0) {
      delegatePos
    } else {
      val expectedPos = refMediaTimeUs + ((rawPos - refRawPositionUs) * currentSpeed).toLong()
      if (expectedPos > delegatePos + 30_000) expectedPos else delegatePos
    }

    val delayUs = audioDelayUs.get()
    if (delayUs == 0L) return basePos

    val elapsedUs = basePos - startMediaTimeUs
    val netOffsetUs = if (recoveryDurationUs <= 0L || elapsedUs >= recoveryDurationUs) {
      delayUs
    } else {
      (delayUs * elapsedUs) / recoveryDurationUs
    }
    return basePos + netOffsetUs
  }


  override fun setListener(listener: AudioSink.Listener) {
    super.setListener(
      @OptIn(UnstableApi::class) object : AudioSink.Listener {
        override fun onPositionDiscontinuity() = listener.onPositionDiscontinuity()
        override fun onPositionAdvancing(playoutStartSystemTimeUs: Long) = listener.onPositionAdvancing(playoutStartSystemTimeUs)
        override fun onUnderrun(bufferSize: Int, bufferSizeMs: Long, elapsedSinceLastFeedMs: Long) = listener.onUnderrun(bufferSize, bufferSizeMs, elapsedSinceLastFeedMs)
        override fun onSkipSilenceEnabledChanged(skipSilenceEnabled: Boolean) = listener.onSkipSilenceEnabledChanged(skipSilenceEnabled)
        override fun onOffloadBufferEmptying() = listener.onOffloadBufferEmptying()
        override fun onOffloadBufferFull() = listener.onOffloadBufferFull()
        override fun onAudioCapabilitiesChanged() {
          onAudioCapabilitiesChanged?.invoke()
          listener.onAudioCapabilitiesChanged()
        }
        override fun onAudioTrackInitialized(audioTrackConfig: AudioSink.AudioTrackConfig) = listener.onAudioTrackInitialized(audioTrackConfig)
        override fun onAudioTrackReleased(audioTrackConfig: AudioSink.AudioTrackConfig) = listener.onAudioTrackReleased(audioTrackConfig)
        override fun onSilenceSkipped() = listener.onSilenceSkipped()
        override fun onAudioSessionIdChanged(audioSessionId: Int) = listener.onAudioSessionIdChanged(audioSessionId)

        override fun onAudioSinkError(audioSinkError: Exception) {
          if (isTimestampDiscontinuity(audioSinkError)) {
            suppressedErrorCount++
            return
          }
          listener.onAudioSinkError(audioSinkError)
        }
      }
    )
  }

  override fun flush() {
    startMediaTimeUs = Long.MIN_VALUE
    refMediaTimeUs = Long.MIN_VALUE
    refRawPositionUs = 0
    recoveryDurationUs = 0L
    rawPositionUs.set(Long.MIN_VALUE)
    super.flush()
  }

  override fun reset() {
    startMediaTimeUs = Long.MIN_VALUE
    refMediaTimeUs = Long.MIN_VALUE
    refRawPositionUs = 0
    recoveryDurationUs = 0L
    currentSpeed = 1.0f
    rawPositionUs.set(Long.MIN_VALUE)
    suppressedErrorCount = 0
    super.reset()
  }

  private fun isTimestampDiscontinuity(e: Exception): Boolean {
    val name = e.javaClass.simpleName
    val msg = e.message ?: ""
    return name == "InvalidAudioTrackTimestampException" ||
      name == "UnexpectedDiscontinuityException" ||
      msg.contains("timestamp discontinuity", ignoreCase = true)
  }
}

@OptIn(UnstableApi::class)
internal class SubtitleDelayRenderer(
  private val delegate: Renderer,
  private val delayUs: AtomicLong
) : Renderer by delegate {
  override fun render(positionUs: Long, elapsedRealtimeUs: Long) {
    delegate.render(positionUs - delayUs.get(), elapsedRealtimeUs)
  }
}

@OptIn(UnstableApi::class)
internal class DvSanitizingVideoRenderer(
  builder: Builder,
  private val forceSetOutputSurfaceWorkaround: Boolean,
  private val log: ((String, String, String) -> Unit)?
) : MediaCodecVideoRenderer(builder) {

  private val sanitizer = DvBitstreamSanitizer()

  override fun supportsFormat(mediaCodecSelector: MediaCodecSelector, format: Format): Int {
    if (SoftwareVideo.leftToSoftware(format)) {
      return androidx.media3.exoplayer.RendererCapabilities.create(androidx.media3.common.C.FORMAT_UNSUPPORTED_SUBTYPE)
    }
    return super.supportsFormat(mediaCodecSelector, format)
  }

  private var stripHdr10PlusSei = false
  private var stripDvRpu = false
  private var loggedSurfaceWorkaround = false

  override fun codecNeedsSetOutputSurfaceWorkaround(name: String): Boolean {
    if (forceSetOutputSurfaceWorkaround) {
      if (!loggedSurfaceWorkaround) {
        loggedSurfaceWorkaround = true
        log?.invoke(
          "info",
          "video",
          "TV setOutputSurface workaround active: codec will fully re-init on surface changes (codec=$name)"
        )
      }
      return true
    }
    return super.codecNeedsSetOutputSurfaceWorkaround(name)
  }

  private var sanitizedSampleCount = 0L
  private var totalSanitizeTimeUs = 0L
  private var maxSanitizeTimeUs = 0L
  private var totalStrippedNals = 0L
  private var totalStrippedBytes = 0L

  override fun onCodecInitialized(
    name: String,
    configuration: MediaCodecAdapter.Configuration,
    initializedTimestampMs: Long,
    initializationDurationMs: Long
  ) {
    super.onCodecInitialized(name, configuration, initializedTimestampMs, initializationDurationMs)
    val codecs = configuration.format.codecs?.lowercase() ?: ""
    val dvHevcFormat = configuration.format.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION &&
      (codecs.startsWith("dvhe.") || codecs.startsWith("dvh1."))
    val codecMimeType = configuration.codecInfo.codecMimeType
    val newStripHdr10PlusSei = dvHevcFormat && codecMimeType == MimeTypes.VIDEO_DOLBY_VISION
    val newStripDvRpu = dvHevcFormat &&
      codecMimeType == MimeTypes.VIDEO_H265 &&
      isBlCompatibleDvProfile(codecs)
    if (newStripHdr10PlusSei != stripHdr10PlusSei || newStripDvRpu != stripDvRpu) {
      log?.invoke(
        "info",
        "video",
        "DV bitstream sanitizing: stripHdr10PlusSei=$newStripHdr10PlusSei, " +
          "stripDvRpu=$newStripDvRpu (codec=$name, codecs=${configuration.format.codecs})"
      )
    }
    stripHdr10PlusSei = newStripHdr10PlusSei
    stripDvRpu = newStripDvRpu
  }

  override fun onQueueInputBuffer(buffer: DecoderInputBuffer) {
    if (stripHdr10PlusSei || stripDvRpu) {
      val data = buffer.data
      if (data != null && data.hasRemaining() && !buffer.isEncrypted) {
        val sizeBefore = data.remaining()
        val startNs = System.nanoTime()
        val stripped = sanitizer.sanitize(data, stripHdr10PlusSei, stripDvRpu)
        val elapsedUs = (System.nanoTime() - startNs) / 1_000
        sanitizedSampleCount++
        totalSanitizeTimeUs += elapsedUs
        if (elapsedUs > maxSanitizeTimeUs) maxSanitizeTimeUs = elapsedUs
        totalStrippedNals += stripped
        totalStrippedBytes += sizeBefore - data.remaining()
        if (sanitizedSampleCount <= 3 || sanitizedSampleCount % 500 == 0L) {
          log?.invoke(
            "debug",
            "dv-sanitize",
            "Sample #$sanitizedSampleCount: ${sizeBefore}B -> ${data.remaining()}B, " +
              "stripped=$stripped, took=${elapsedUs}us " +
              "(avg=${totalSanitizeTimeUs / sanitizedSampleCount}us, max=${maxSanitizeTimeUs}us, " +
              "totalNals=$totalStrippedNals, totalBytes=${totalStrippedBytes}B)"
          )
        }
      }
    }
    super.onQueueInputBuffer(buffer)
  }

  private fun isBlCompatibleDvProfile(codecs: String): Boolean = codecs.startsWith("dvhe.07") ||
    codecs.startsWith("dvh1.07") ||
    codecs.startsWith("dvhe.08") ||
    codecs.startsWith("dvh1.08")
}


@OptIn(UnstableApi::class)
internal class RawPositionOutputProvider(
  private val delegate: AudioOutputProvider,
  private val rawPositionUs: AtomicLong,
  private val log: ((String, String, String) -> Unit)?,
  private val sdkInt: Int = Build.VERSION.SDK_INT
) : AudioOutputProvider {

  private var cachedOutput: RawPositionAudioOutput? = null
  private var cachedConfig: AudioOutputProvider.OutputConfig? = null

  private val unsettledReleases = LinkedHashSet<RawPositionAudioOutput>()

  override fun getFormatSupport(config: AudioOutputProvider.FormatConfig) = delegate.getFormatSupport(config)

  override fun getOutputConfig(config: AudioOutputProvider.FormatConfig) = delegate.getOutputConfig(config)

  override fun getAudioOutput(config: AudioOutputProvider.OutputConfig): AudioOutput {
    val cached = cachedOutput
    if (cached != null && cachedConfig == config) {
      cachedOutput = null
      cached.markReacquired()
      return cached
    }
    cached?.forceRelease()
    cachedOutput = null
    cachedConfig = null

    val realOutput = delegate.getAudioOutput(config)
    cachedConfig = config
    return RawPositionAudioOutput(
      delegate = realOutput,
      rawPositionUs = rawPositionUs,
      provider = this,
      mayCache = AudioOutputCachePolicy.mayCache(config.encoding, config.isOffload, sdkInt),
      log = log
    )
  }

  fun returnToCache(output: RawPositionAudioOutput) {
    val existing = cachedOutput
    if (existing != null && existing !== output) {
      existing.forceRelease()
    }
    cachedOutput = output
  }

  fun onRealReleaseStarted(output: RawPositionAudioOutput) {
    unsettledReleases.add(output)
  }

  fun onReleaseSettled(output: RawPositionAudioOutput) {
    unsettledReleases.remove(output)
  }

  override fun addListener(listener: AudioOutputProvider.Listener) = delegate.addListener(listener)

  override fun removeListener(listener: AudioOutputProvider.Listener) = delegate.removeListener(listener)

  override fun setClock(clock: Clock) = delegate.setClock(clock)

  override fun release() {
    cachedOutput?.forceRelease()
    cachedOutput = null
    cachedConfig = null
    for (output in unsettledReleases.toList()) output.settleReleaseNow()
    unsettledReleases.clear()
    delegate.release()
  }
}

@OptIn(UnstableApi::class)
internal class RawPositionAudioOutput(
  private val delegate: AudioOutput,
  private val rawPositionUs: AtomicLong,
  private val provider: RawPositionOutputProvider,
  private val mayCache: Boolean,
  private val log: ((String, String, String) -> Unit)?
) : AudioOutput {

  private var loggedFirstWrite = false
  private var writeCount = 0L
  private var writtenBytes = 0L
  private var failed = false

  private val listeners = mutableListOf<AudioOutput.Listener>()
  private var releaseSignalled = false

  private val currentListener: AudioOutput.Listener?
    get() = listeners.lastOrNull()

  private val forwarder = object : AudioOutput.Listener {
    override fun onPositionAdvancing(playoutStartSystemTimeMs: Long) {
      currentListener?.onPositionAdvancing(playoutStartSystemTimeMs)
    }

    override fun onOffloadDataRequest() {
      currentListener?.onOffloadDataRequest()
    }

    override fun onOffloadPresentationEnded() {
      currentListener?.onOffloadPresentationEnded()
    }

    override fun onUnderrun() {
      currentListener?.onUnderrun()
    }

    override fun onReleased() {
      provider.onReleaseSettled(this@RawPositionAudioOutput)
      signalReleased()
    }
  }

  init {
    delegate.addListener(forwarder)
  }

  override fun getPositionUs(): Long {
    val pos = delegate.getPositionUs()
    rawPositionUs.set(pos)
    return pos
  }

  override fun play() = delegate.play()
  override fun pause() = delegate.pause()

  @Throws(AudioOutput.WriteException::class)
  override fun write(buffer: ByteBuffer, size: Int, presentationTimeUs: Long): Boolean {
    val before = buffer.position()
    val handled = try {
      delegate.write(buffer, size, presentationTimeUs)
    } catch (e: AudioOutput.WriteException) {
      failed = true
      rawPositionUs.set(Long.MIN_VALUE)
      log?.invoke("warn", "audio-output", "Write failed; AudioTrack will not be reused: ${e.message}")
      throw e
    }
    val written = buffer.position() - before
    if (written > 0) {
      writeCount++
      writtenBytes += written.toLong()
      if (!loggedFirstWrite) {
        loggedFirstWrite = true
        log?.invoke(
          "debug",
          "audio-output",
          "First write: wrote=${written}B, handled=$handled, pts=${presentationTimeUs}us, writes=$writeCount, total=${writtenBytes}B"
        )
      }
    }
    return handled
  }

  override fun flush() {
    rawPositionUs.set(Long.MIN_VALUE)
    loggedFirstWrite = false
    writeCount = 0
    writtenBytes = 0
    delegate.flush()
  }

  override fun stop() = delegate.stop()

  override fun release() {
    rawPositionUs.set(Long.MIN_VALUE)
    if (!failed && mayCache) {
      delegate.stop()
      delegate.flush()
      provider.returnToCache(this)
      signalReleased()
      return
    }
    startRealRelease()
  }

  fun forceRelease() {
    rawPositionUs.set(Long.MIN_VALUE)
    startRealRelease()
  }

  fun settleReleaseNow() {
    provider.onReleaseSettled(this)
    signalReleased()
  }

  fun markReacquired() {
    releaseSignalled = false
  }

  private fun startRealRelease() {
    provider.onRealReleaseStarted(this)
    delegate.release()
  }

  private fun signalReleased() {
    if (releaseSignalled) return
    releaseSignalled = true
    val notified = listeners.toList()
    listeners.clear()
    for (listener in notified) listener.onReleased()
  }

  override fun setVolume(volume: Float) = delegate.setVolume(volume)
  override fun isOffloadedPlayback() = delegate.isOffloadedPlayback()
  override fun getAudioSessionId() = delegate.getAudioSessionId()
  override fun getSampleRate() = delegate.getSampleRate()
  override fun getBufferSizeInFrames() = delegate.getBufferSizeInFrames()
  override fun getPlaybackParameters() = delegate.getPlaybackParameters()
  override fun isStalled() = delegate.isStalled()
  override fun addListener(listener: AudioOutput.Listener) {
    listeners.add(listener)
  }
  override fun removeListener(listener: AudioOutput.Listener) {
    listeners.remove(listener)
  }
  override fun setPlaybackParameters(playbackParameters: PlaybackParameters) = delegate.setPlaybackParameters(playbackParameters)
  override fun setOffloadDelayPadding(delayInFrames: Int, paddingInFrames: Int) = delegate.setOffloadDelayPadding(delayInFrames, paddingInFrames)
  override fun setOffloadEndOfStream() = delegate.setOffloadEndOfStream()
  override fun setPlayerId(playerId: PlayerId) = delegate.setPlayerId(playerId)
  override fun attachAuxEffect(effectId: Int) = delegate.attachAuxEffect(effectId)
  override fun setAuxEffectSendLevel(level: Float) = delegate.setAuxEffectSendLevel(level)
  override fun setPreferredDevice(preferredDevice: AudioDeviceInfo?) = delegate.setPreferredDevice(preferredDevice)
}
