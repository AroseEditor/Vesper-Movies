package com.vyse.vyse_tv.nowplaying

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object NowPlayingBridge {
  private const val TAG = "VyseNowPlaying"
  const val CHANNEL = "vyse/now_playing"

  data class Item(val id: String, val title: String, val artist: String, val album: String, val art: String?, val durationMs: Long)

  data class State(
    val kind: String,
    val items: List<Item>,
    val index: Int,
    val playing: Boolean,
    val buffering: Boolean,
    val ended: Boolean,
    val positionMs: Long,
    val positionAt: Long,
    val durationMs: Long,
    val speed: Float,
    val canNext: Boolean,
    val canPrevious: Boolean,
    val liked: Boolean?,
    val repeat: Int,
    val shuffle: Boolean,
    val error: String?,
  ) {
    val current: Item? get() = items.getOrNull(index)
  }

  private val main = Handler(Looper.getMainLooper())

  @Volatile var state: State? = null
    private set

  private var channel: MethodChannel? = null
  private var appContext: Context? = null

  @Volatile var service: NowPlayingService? = null

  fun attach(messenger: BinaryMessenger, context: Context) {
    appContext = context.applicationContext
    channel = MethodChannel(messenger, CHANNEL).also { ch ->
      ch.setMethodCallHandler { call, result ->
        when (call.method) {
          "update" -> {
            @Suppress("UNCHECKED_CAST")
            apply(call.arguments as? Map<String, Any?> ?: emptyMap())
            result.success(null)
          }
          "clear" -> {
            clear()
            result.success(null)
          }
          else -> result.notImplemented()
        }
      }
    }
  }

  val active: Boolean get() = state != null

  fun send(method: String, argument: Any? = null) {
    main.post {
      val ch = channel
      if (ch == null) {
        Log.w(TAG, "no app to send $method to")
        return@post
      }
      ch.invokeMethod(method, argument)
    }
  }

  fun optimistic(change: (State) -> State) {
    val s = state ?: return
    state = change(s.copy(positionMs = NowPlayingPlayer.currentPositionMs(s), positionAt = SystemClock.elapsedRealtime()))
  }

  private fun apply(m: Map<String, Any?>) {
    val before = state
    @Suppress("UNCHECKED_CAST")
    val items = (m["items"] as? List<Map<String, Any?>>)?.map { i ->
      Item(
        id = i["id"] as? String ?: "",
        title = i["title"] as? String ?: "",
        artist = i["artist"] as? String ?: "",
        album = i["album"] as? String ?: "",
        art = (i["art"] as? String)?.takeIf { it.isNotBlank() },
        durationMs = (i["durationMs"] as? Number)?.toLong() ?: 0L,
      )
    } ?: before?.items ?: emptyList()
    val s = State(
      kind = m["kind"] as? String ?: "music",
      items = items,
      index = (m["index"] as? Number)?.toInt() ?: 0,
      playing = m["playing"] as? Boolean ?: false,
      buffering = m["buffering"] as? Boolean ?: false,
      ended = m["ended"] as? Boolean ?: false,
      positionMs = (m["positionMs"] as? Number)?.toLong() ?: 0L,
      positionAt = SystemClock.elapsedRealtime(),
      durationMs = (m["durationMs"] as? Number)?.toLong() ?: 0L,
      speed = (m["speed"] as? Number)?.toFloat() ?: 1f,
      canNext = m["canNext"] as? Boolean ?: false,
      canPrevious = m["canPrevious"] as? Boolean ?: true,
      liked = m["liked"] as? Boolean,
      repeat = (m["repeat"] as? Number)?.toInt() ?: 0,
      shuffle = m["shuffle"] as? Boolean ?: false,
      error = m["error"] as? String,
    )
    if (s.items.isEmpty()) {
      clear()
      return
    }
    state = s
    val running = service
    if (running != null) {
      running.refresh()
    } else {
      start()
    }
  }

  private fun start() {
    val context = appContext ?: return
    try {
      context.startService(Intent(context, NowPlayingService::class.java))
    } catch (e: Exception) {
      Log.w(TAG, "the media service could not start now: ${e.message}")
    }
  }

  private fun clear() {
    state = null
    service?.end()
  }

  fun serviceGone(s: NowPlayingService) {
    if (service === s) service = null
  }
}
