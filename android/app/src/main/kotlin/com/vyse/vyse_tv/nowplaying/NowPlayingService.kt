package com.vyse.vyse_tv.nowplaying

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.vyse.vyse_tv.MainActivity
import com.vyse.vyse_tv.R

@OptIn(UnstableApi::class)
class NowPlayingService : MediaSessionService() {
  private var session: MediaSession? = null
  private var player: NowPlayingPlayer? = null
  private val main = Handler(Looper.getMainLooper())

  override fun onCreate() {
    super.onCreate()
    val p = NowPlayingPlayer(Looper.getMainLooper())
    player = p
    val builder = MediaSession.Builder(this, p)
      .setId("vyse-now-playing")
      .setCallback(Callback())
    openApp()?.let { builder.setSessionActivity(it) }
    session = builder.build()
    setMediaNotificationProvider(
      DefaultMediaNotificationProvider.Builder(this)
        .setChannelId(CHANNEL_ID)
        .setChannelName(R.string.now_playing_channel)
        .build()
        .also { it.setSmallIcon(R.drawable.ic_notification) },
    )
    NowPlayingBridge.service = this
    refresh()
  }

  override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

  private fun openApp(): PendingIntent? {
    val launch = Intent(this, MainActivity::class.java)
      .setAction(Intent.ACTION_MAIN)
      .addCategory(Intent.CATEGORY_LAUNCHER)
      .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
    return PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
  }

  fun refresh() {
    val s = NowPlayingBridge.state
    player?.changed()
    showButtons(s)
    val playing = s != null && s.playing
    if (playing) holdFocus(s!!)
    keepAwake(playing)
    listenForNoisy(playing)
  }

  fun end() {
    player?.changed()
    dropFocus()
    keepAwake(false)
    listenForNoisy(false)
    stopSelf()
  }

  override fun onDestroy() {
    dropFocus()
    keepAwake(false)
    listenForNoisy(false)
    session?.run {
      player.release()
      release()
    }
    session = null
    player = null
    NowPlayingBridge.serviceGone(this)
    super.onDestroy()
    if (!NowPlayingBridge.active) MainActivity.releaseKeptEngineIfClosed()
  }


  private var shownButtons: Pair<String, Boolean?>? = null

  private fun showButtons(s: NowPlayingBridge.State?) {
    val key = s?.let { it.kind to it.liked }
    if (key == shownButtons) return
    shownButtons = key
    session?.setMediaButtonPreferences(buttons(s))
  }

  private fun buttons(s: NowPlayingBridge.State?): List<CommandButton> = when {
    s == null -> emptyList()
    s.kind == "book" -> listOf(
      CommandButton.Builder(CommandButton.ICON_SKIP_BACK_30)
        .setDisplayName("Back 30 seconds")
        .setSessionCommand(BACK)
        .setSlots(CommandButton.SLOT_BACK)
        .build(),
      CommandButton.Builder(CommandButton.ICON_SKIP_FORWARD_30)
        .setDisplayName("Forward 30 seconds")
        .setSessionCommand(FORWARD)
        .setSlots(CommandButton.SLOT_FORWARD)
        .build(),
    )
    s.liked != null -> listOf(
      CommandButton.Builder(if (s.liked) CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED)
        .setDisplayName(if (s.liked) "Remove from Liked songs" else "Add to Liked songs")
        .setSessionCommand(LIKE)
        .setSlots(CommandButton.SLOT_OVERFLOW)
        .build(),
    )
    else -> emptyList()
  }

  private inner class Callback : MediaSession.Callback {
    override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult {
      val commands = MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS.buildUpon()
        .add(BACK)
        .add(FORWARD)
        .add(LIKE)
        .build()
      return MediaSession.ConnectionResult.AcceptedResultBuilder(session)
        .setAvailableSessionCommands(commands)
        .setMediaButtonPreferences(buttons(NowPlayingBridge.state))
        .build()
    }

    override fun onCustomCommand(
      session: MediaSession,
      controller: MediaSession.ControllerInfo,
      customCommand: SessionCommand,
      args: Bundle,
    ): ListenableFuture<SessionResult> {
      when (customCommand.customAction) {
        ACTION_BACK -> {
          NowPlayingBridge.optimistic { it.copy(positionMs = (it.positionMs - 30_000).coerceAtLeast(0)) }
          NowPlayingBridge.send("seekBy", -30)
        }
        ACTION_FORWARD -> {
          NowPlayingBridge.optimistic { it.copy(positionMs = it.positionMs + 30_000) }
          NowPlayingBridge.send("seekBy", 30)
        }
        ACTION_LIKE -> {
          NowPlayingBridge.optimistic { it.copy(liked = it.liked?.not()) }
          NowPlayingBridge.send("like")
        }
        else -> return Futures.immediateFuture(SessionResult(SessionResult.RESULT_ERROR_NOT_SUPPORTED))
      }
      refresh()
      return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
    }
  }


  private val audio by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }
  private var focusRequest: AudioFocusRequest? = null
  private var hasFocus = false

  private val focusChange = AudioManager.OnAudioFocusChangeListener { change ->
    when (change) {
      AudioManager.AUDIOFOCUS_LOSS -> {
        hasFocus = false
        NowPlayingBridge.send("focus", "loss")
      }
      AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> NowPlayingBridge.send("focus", "transient")
      AudioManager.AUDIOFOCUS_GAIN -> {
        hasFocus = true
        NowPlayingBridge.send("focus", "gain")
      }
    }
  }

  private fun holdFocus(s: NowPlayingBridge.State) {
    if (hasFocus) return
    val attributes = AudioAttributes.Builder()
      .setUsage(AudioAttributes.USAGE_MEDIA)
      .setContentType(if (s.kind == "book") AudioAttributes.CONTENT_TYPE_SPEECH else AudioAttributes.CONTENT_TYPE_MUSIC)
      .build()
    hasFocus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(attributes)
        .setWillPauseWhenDucked(false)
        .setOnAudioFocusChangeListener(focusChange, main)
        .build()
      focusRequest = request
      audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    } else {
      @Suppress("DEPRECATION")
      audio.requestAudioFocus(focusChange, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }
  }

  private fun dropFocus() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      focusRequest?.let { audio.abandonAudioFocusRequest(it) }
    } else {
      @Suppress("DEPRECATION")
      audio.abandonAudioFocus(focusChange)
    }
    focusRequest = null
    hasFocus = false
  }


  private var noisyRegistered = false
  private val noisy = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
        NowPlayingBridge.optimistic { it.copy(playing = false) }
        player?.changed()
        NowPlayingBridge.send("noisy")
      }
    }
  }

  private fun listenForNoisy(on: Boolean) {
    if (on == noisyRegistered) return
    noisyRegistered = on
    if (on) {
      ContextCompat.registerReceiver(this, noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED)
    } else {
      try {
        unregisterReceiver(noisy)
      } catch (_: IllegalArgumentException) {
      }
    }
  }


  private var wakeLock: PowerManager.WakeLock? = null
  private var wifiLock: WifiManager.WifiLock? = null

  private fun keepAwake(on: Boolean) {
    if (on) {
      if (wakeLock == null) {
        wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
          .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "VyseTV:now-playing")
          .apply {
            setReferenceCounted(false)
            acquire()
          }
      }
      if (wifiLock == null) {
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        @Suppress("DEPRECATION")
        wifiLock = wifi?.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "VyseTV:now-playing")?.apply {
          setReferenceCounted(false)
          acquire()
        }
      }
    } else {
      wakeLock?.let { if (it.isHeld) it.release() }
      wakeLock = null
      wifiLock?.let { if (it.isHeld) it.release() }
      wifiLock = null
    }
  }

  companion object {
    private const val CHANNEL_ID = "vyse_now_playing"
    private const val ACTION_BACK = "vyse.back30"
    private const val ACTION_FORWARD = "vyse.forward30"
    private const val ACTION_LIKE = "vyse.like"
    private val BACK = SessionCommand(ACTION_BACK, Bundle.EMPTY)
    private val FORWARD = SessionCommand(ACTION_FORWARD, Bundle.EMPTY)
    private val LIKE = SessionCommand(ACTION_LIKE, Bundle.EMPTY)
  }
}
