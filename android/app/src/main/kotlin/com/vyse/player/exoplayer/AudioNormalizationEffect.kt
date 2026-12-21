package com.vyse.player.exoplayer

import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.LoudnessEnhancer
import android.os.Build
import androidx.annotation.RequiresApi

class AudioNormalizationEffect(private val log: (String, String, String) -> Unit) {

  private companion object {
    const val EFFECT_PRIORITY = 0

    const val FRAME_DURATION_MS = 10f
    const val MBC_CUTOFF_HZ = 20_000f
    const val MBC_ATTACK_MS = 30f
    const val MBC_RELEASE_MS = 300f
    const val MBC_RATIO = 4f
    const val MBC_THRESHOLD_DB = -34f
    const val MBC_KNEE_DB = 6f
    const val MBC_NOISE_GATE_DB = -90f
    const val MBC_EXPANDER_RATIO = 1f
    const val MBC_POST_GAIN_DB = 15f
    const val LIMITER_ATTACK_MS = 1f
    const val LIMITER_RELEASE_MS = 60f
    const val LIMITER_RATIO = 10f
    const val LIMITER_THRESHOLD_DB = -3f
    const val DEFAULT_CHANNEL_COUNT = 2
    const val MAX_CHANNEL_COUNT = 8

    const val LOUDNESS_ENHANCER_GAIN_MB = 900
  }

  private var dynamicsProcessing: DynamicsProcessing? = null
  private var loudnessEnhancer: LoudnessEnhancer? = null
  private var attachedSessionId = 0
  private var attachedChannelCount = 0

  val isActive: Boolean get() = dynamicsProcessing != null || loudnessEnhancer != null

  val describe: String
    get() = when {
      dynamicsProcessing != null -> "DynamicsProcessing"
      loudnessEnhancer != null -> "LoudnessEnhancer"
      else -> "off"
    }

  fun attach(sessionId: Int, channelCount: Int?) {
    val channels = (channelCount ?: DEFAULT_CHANNEL_COUNT).coerceIn(1, MAX_CHANNEL_COUNT)
    if (sessionId == attachedSessionId && channels == attachedChannelCount && isActive) return
    release()
    if (sessionId == 0) return
    attachedSessionId = sessionId
    attachedChannelCount = channels
    if (Build.VERSION.SDK_INT >= 28 && tryDynamicsProcessing(sessionId, channels)) return
    tryLoudnessEnhancer(sessionId)
  }

  fun release() {
    dynamicsProcessing?.let { effect ->
      runCatching { effect.setEnabled(false) }
      runCatching { effect.release() }
    }
    dynamicsProcessing = null
    loudnessEnhancer?.let { effect ->
      runCatching { effect.setEnabled(false) }
      runCatching { effect.release() }
    }
    loudnessEnhancer = null
    attachedSessionId = 0
    attachedChannelCount = 0
  }

  @RequiresApi(28)
  private fun tryDynamicsProcessing(sessionId: Int, channelCount: Int): Boolean = try {
    val band = DynamicsProcessing.MbcBand(
      true,
      MBC_CUTOFF_HZ,
      MBC_ATTACK_MS,
      MBC_RELEASE_MS,
      MBC_RATIO,
      MBC_THRESHOLD_DB,
      MBC_KNEE_DB,
      MBC_NOISE_GATE_DB,
      MBC_EXPANDER_RATIO,
      0f,
      MBC_POST_GAIN_DB
    )
    val mbc = DynamicsProcessing.Mbc(
      true,
      true,
      1
    ).apply { setBand(0, band) }
    val limiter = DynamicsProcessing.Limiter(
      true,
      true,
      0,
      LIMITER_ATTACK_MS,
      LIMITER_RELEASE_MS,
      LIMITER_RATIO,
      LIMITER_THRESHOLD_DB,
      0f
    )
    val channel = DynamicsProcessing.Channel(
      0f,
      false,
      0,
      true,
      1,
      false,
      0,
      true
    ).apply {
      setMbc(mbc)
      setLimiter(limiter)
    }
    val config = DynamicsProcessing.Config.Builder(
      DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
      channelCount,
      false,
      0,
      true,
      1,
      false,
      0,
      true
    )
      .setPreferredFrameDuration(FRAME_DURATION_MS)
      .setAllChannelsTo(channel)
      .build()
    dynamicsProcessing = DynamicsProcessing(EFFECT_PRIORITY, sessionId, config).apply { setEnabled(true) }
    log("info", "audio-normalization", "DynamicsProcessing attached (session=$sessionId, channels=$channelCount)")
    true
  } catch (e: Exception) {
    log(
      "warn",
      "audio-normalization",
      "DynamicsProcessing unavailable (${e.javaClass.simpleName}: ${e.message}); trying LoudnessEnhancer"
    )
    dynamicsProcessing = null
    false
  }

  private fun tryLoudnessEnhancer(sessionId: Int) {
    try {
      loudnessEnhancer = LoudnessEnhancer(sessionId).apply {
        setTargetGain(LOUDNESS_ENHANCER_GAIN_MB)
        setEnabled(true)
      }
      log("info", "audio-normalization", "LoudnessEnhancer attached (session=$sessionId, gain=${LOUDNESS_ENHANCER_GAIN_MB}mB)")
    } catch (e: Exception) {
      loudnessEnhancer = null
      attachedSessionId = 0
      attachedChannelCount = 0
      log(
        "warn",
        "audio-normalization",
        "No loudness effect available on this device (${e.javaClass.simpleName}: ${e.message})"
      )
    }
  }
}
