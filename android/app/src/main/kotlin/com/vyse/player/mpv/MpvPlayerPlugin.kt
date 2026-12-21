package com.vyse.player.mpv

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.Configuration
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.util.Log
import com.vyse.player.exoplayer.supportedMpvSpdifCodecs
import com.vyse.player.shared.PlayerChannelBinding
import com.vyse.player.shared.PlayerDebugLog
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicBoolean

internal fun completeMpvPropertyResult(
  result: MethodChannel.Result,
  outcome: Result<Unit>,
  successValue: Any? = null,
  failureDetails: Map<String, Any>? = null
) {
  val failure = outcome.exceptionOrNull()
  when {
    failure == null -> result.success(successValue)
    failure is CancellationException -> completeMpvPropertyNotInitialized(result)
    else -> result.error("SET_PROPERTY_FAILED", "MPV property write was rejected", failureDetails)
  }
}

internal fun completeMpvPropertyNotInitialized(result: MethodChannel.Result) {
  result.error("NOT_INITIALIZED", "Player not initialized", null)
}

open class MpvPlayerPlugin(
  private val channelBase: String = "vyse/mpv_player",
  private val audioOnly: Boolean = false
) : FlutterPlugin,
  MethodChannel.MethodCallHandler,
  EventChannel.StreamHandler,
  ActivityAware,
  com.vyse.player.shared.PlayerDelegate {

  private val tag = if (audioOnly) "MpvAudioPlayerPlugin" else "MpvPlayerPlugin"

  private val channels = PlayerChannelBinding(channelBase, this, this, tag)
  private var playerCore: MpvPlayerCore? = null
  private var activity: Activity? = null
  private var activityBinding: ActivityPluginBinding? = null
  private var applicationContext: Context? = null
  private val nameToId = mutableMapOf<String, Int>()
  private var sessionGeneration = 0

  private var coreInstanceId: Long? = null

  private val disposeWatchdogMs = 6_000L

  private val initWatchdogMs = 20_000L

  internal var createCore: (Context, Boolean, Float, String) -> MpvPlayerCore =
    { context, hardwareDecoding, subtitleRenderScale, logLevel ->
      MpvPlayerCore(context, audioOnly, hardwareDecoding, subtitleRenderScale, logLevel)
    }
  internal var initializeCore: (MpvPlayerCore, (Boolean) -> Unit) -> Unit = { core, onInitialized ->
    core.initialize(onInitialized)
  }

  private fun runOnMain(block: () -> Unit) = channels.runOnMain(block)

  private val pendingInitResults = mutableListOf<MethodChannel.Result>()

  @Volatile private var isInitializing = false
  private var initAttemptCounter = 0
  private var activeInitAttempt: Int? = null

  private val memoryCallbacks = object : ComponentCallbacks2 {
    override fun onTrimMemory(level: Int) {
      playerCore?.onTrimMemory(level)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {}

    @Deprecated("Never called since API 34; kept because ComponentCallbacks requires it.")
    override fun onLowMemory() {
      playerCore?.onTrimMemory(ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW)
    }
  }

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    applicationContext = binding.applicationContext
    binding.applicationContext.registerComponentCallbacks(memoryCallbacks)
    channels.attach(binding)
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    binding.applicationContext.unregisterComponentCallbacks(memoryCallbacks)
    disposeCoreForTeardown()
    activity = null
    activityBinding = null
    applicationContext = null
    channels.detach()
  }

  private fun takeCoreForTeardown(): MpvPlayerCore? {
    ++sessionGeneration
    val core = playerCore
    playerCore = null
    coreInstanceId = null
    cancelPendingInits()
    return core
  }

  private fun disposeCoreForTeardown() {
    takeCoreForTeardown()?.dispose(preserveDisplayMode = false)
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activity = binding.activity
    activityBinding = binding
    PlayerDebugLog.d(tag) { "Attached to activity" }
  }

  override fun onDetachedFromActivity() {
    if (!audioOnly) {
      disposeCoreForTeardown()
    }
    activity = null
    activityBinding = null
    PlayerDebugLog.d(tag) { "Detached from activity" }
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    activity = binding.activity
    activityBinding = binding
    PlayerDebugLog.d(tag) { "Reattached to activity for config changes" }
  }

  override fun onDetachedFromActivityForConfigChanges() {
    if (!audioOnly) {
      disposeCoreForTeardown()
    }
    activity = null
    activityBinding = null
    PlayerDebugLog.d(tag) { "Detached from activity for config changes" }
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
    channels.listen(events)
  }

  override fun onCancel(arguments: Any?) {
    channels.cancel()
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "initialize" -> handleInitialize(call, result)
      "dispose" -> handleDispose(call, result)
      "setProperty" -> handleSetProperty(call, result)
      "getProperty" -> handleGetProperty(call, result)
      "getStats" -> handleGetStats(result)
      "observeProperty" -> handleObserveProperty(call, result)
      "command" -> handleCommand(call, result)
      "setVisible" -> handleSetVisible(call, result)
      "setVideoRect" -> handleSetVideoRect(call, result)
      "updateFrame" -> handleUpdateFrame(result)
      "setVideoFrameRate" -> handleSetVideoFrameRate(call, result)
      "clearVideoFrameRate" -> handleClearVideoFrameRate(result)
      "holdVideoDecoder" -> handleHoldVideoDecoder(call, result)
      "releaseVideoDecoderHold" -> handleReleaseVideoDecoderHold(call, result)
      "requestAudioFocus" -> handleRequestAudioFocus(result)
      "getAudioSpdifCodecs" -> handleGetAudioSpdifCodecs(result)
      "abandonAudioFocus" -> handleAbandonAudioFocus(result)
      "openContentFd" -> handleOpenContentFd(call, result)
      "closeContentFd" -> handleCloseContentFd(call, result)
      "getHeapSize" -> {
        val context: Context? = activity ?: applicationContext
        val am = context?.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        result.success(am?.largeMemoryClass ?: 0)
      }
      "isInitialized" -> result.success(playerCore?.isInitialized ?: false)
      "setLogLevel" -> handleSetLogLevel(call, result)
      else -> result.notImplemented()
    }
  }

  private fun handleGetAudioSpdifCodecs(result: MethodChannel.Result) {
    val context: Context? = activity ?: applicationContext
    result.success(context?.let(::supportedMpvSpdifCodecs) ?: "")
  }

  private fun handleInitialize(call: MethodCall, result: MethodChannel.Result) {
    val hardwareDecoding = call.argument<Boolean>("hardwareDecoding") ?: true
    val subtitleRenderScale = call.argument<Double>("subtitleRenderScale")?.toFloat() ?: 1f
    val logLevel = call.argument<String>("logLevel") ?: "warn"
    val coreContext: Context? = if (audioOnly) applicationContext else activity
    if (coreContext == null) {
      if (audioOnly) {
        result.error("NO_CONTEXT", "Application context not available", null)
      } else {
        result.error("NO_ACTIVITY", "Activity not available", null)
      }
      return
    }

    if (playerCore?.isInitialized == true) {
      PlayerDebugLog.d(tag) { "Already initialized" }
      result.success(true)
      return
    }

    val attempt = synchronized(pendingInitResults) {
      pendingInitResults += result
      if (isInitializing) {
        null
      } else {
        isInitializing = true
        (++initAttemptCounter).also { activeInitAttempt = it }
      }
    }
    if (attempt == null) {
      PlayerDebugLog.d(tag) { "Init already in flight, queuing caller" }
      return
    }

    runOnMain {
      if (!isCurrentInitAttempt(attempt) ||
        (!audioOnly && activity !== coreContext) ||
        (audioOnly && applicationContext !== coreContext)
      ) {
        completePendingInits(attempt, success = false)
        return@runOnMain
      }

      val gen: Int
      val core: MpvPlayerCore
      try {
        if (playerCore != null && playerCore?.isInitialized != true) {
          Log.w(tag, "Discarding stale uninitialized core before re-init")
          playerCore?.dispose()
          playerCore = null
        }

        gen = ++sessionGeneration
        core = createCore(coreContext, hardwareDecoding, subtitleRenderScale, logLevel).apply {
          delegate = this@MpvPlayerPlugin
        }
        playerCore = core
        coreInstanceId = call.argument<Number>("instanceId")?.toLong()
      } catch (e: Exception) {
        Log.e(tag, "Failed to initialize: ${e.message}", e)
        completePendingInits(attempt, success = false, errorMessage = e.message)
        return@runOnMain
      }

      val watchdog = Runnable {
        Log.w(tag, "Init watchdog fired after ${initWatchdogMs}ms; discarding the attempt")
        completePendingInits(attempt, success = false)
      }
      channels.mainHandler.postDelayed(watchdog, initWatchdogMs)

      initializeCore(core) { success ->
        channels.mainHandler.removeCallbacks(watchdog)
        val stale = gen != sessionGeneration ||
          playerCore !== core ||
          !isCurrentInitAttempt(attempt)
        if (stale || !success) {
          if (playerCore === core) {
            playerCore = null
            coreInstanceId = null
          }
          core.dispose()
          if (stale) {
            PlayerDebugLog.d(tag) { "Stale init callback (gen=$gen, current=$sessionGeneration)" }
          } else {
            PlayerDebugLog.d(tag) { "Initialized: false" }
          }
        } else {
          core.setVisible(false)
          PlayerDebugLog.d(tag) { "Initialized: true" }
        }
        completePendingInits(attempt, success = !stale && success)
      }
    }
  }

  private fun isCurrentInitAttempt(attempt: Int): Boolean = synchronized(pendingInitResults) {
    isInitializing && activeInitAttempt == attempt
  }

  private fun cancelPendingInits() {
    val pending = synchronized(pendingInitResults) {
      ++initAttemptCounter
      activeInitAttempt = null
      isInitializing = false
      val copy = pendingInitResults.toList()
      pendingInitResults.clear()
      copy
    }
    pending.forEach { it.success(false) }
  }

  internal fun completePendingInits(
    attempt: Int,
    success: Boolean,
    errorMessage: String? = null
  ) {
    val pending = synchronized(pendingInitResults) {
      if (activeInitAttempt != attempt) return
      activeInitAttempt = null
      isInitializing = false
      val copy = pendingInitResults.toList()
      pendingInitResults.clear()
      copy
    }
    for (r in pending) {
      if (errorMessage != null) {
        r.error("INIT_FAILED", errorMessage, null)
      } else {
        r.success(success)
      }
    }
  }

  private fun handleDispose(call: MethodCall, result: MethodChannel.Result) {
    val token = call.argument<Number>("instanceId")?.toLong()
    val preserveDisplayMode = call.argument<Boolean>("preserveDisplayMode") ?: false
    runOnMain {
      val owner = coreInstanceId
      if (playerCore != null && token != null && owner != null && token != owner) {
        PlayerDebugLog.d(tag) { "Ignoring stale dispose (token=$token, core owner=$owner)" }
        result.success(null)
        return@runOnMain
      }
      val core = takeCoreForTeardown()
      if (core == null) {
        result.success(null)
        return@runOnMain
      }
      val completed = AtomicBoolean(false)
      fun completeOnce(reason: String) {
        if (completed.compareAndSet(false, true)) {
          PlayerDebugLog.d(tag) { reason }
          result.success(null)
        }
      }
      channels.mainHandler.postDelayed({
        completeOnce("Dispose watchdog fired after ${disposeWatchdogMs}ms; teardown continues in background")
      }, disposeWatchdogMs)
      core.dispose(preserveDisplayMode) { completeOnce("Disposed") }
    }
  }

  private fun handleSetProperty(call: MethodCall, result: MethodChannel.Result) {
    val name = call.argument<String>("name")
    val value = call.argument<String>("value")

    if (name == null || value == null) {
      result.error("INVALID_ARGS", "Missing 'name' or 'value'", null)
      return
    }

    val core = playerCore
    if (core?.isInitialized != true) {
      completeMpvPropertyNotInitialized(result)
      return
    }

    core.setProperty(name, value) { outcome ->
      val details = propertyFailureDetails(core, name, outcome)
      if (details != null) Log.w(tag, "MPV rejected property '$name' $details; keeping the previous value")
      completeMpvPropertyResult(result, outcome, failureDetails = details)
    }
  }

  private fun propertyFailureDetails(core: MpvPlayerCore, name: String, outcome: Result<Unit>): Map<String, Any>? = outcome.exceptionOrNull()
    ?.takeUnless { it is CancellationException }
    ?.let { mpvPropertyFailureDetails(name, it, core.sessionFailure) }

  private fun handleGetProperty(call: MethodCall, result: MethodChannel.Result) {
    val name = call.argument<String>("name")

    if (name == null) {
      result.error("INVALID_ARGS", "Missing 'name'", null)
      return
    }

    val core = playerCore
    if (core == null) {
      result.success(null)
      return
    }

    val gen = sessionGeneration
    core.getPropertyAsync(name) { value ->
      if (gen != sessionGeneration || playerCore !== core) {
        result.success(null)
      } else {
        result.success(value)
      }
    }
  }

  private fun handleGetStats(result: MethodChannel.Result) {
    val core = playerCore
    if (core == null) {
      result.success(mapOf("playerType" to "mpv"))
      return
    }

    val gen = sessionGeneration
    core.getStatsAsync { stats ->
      if (gen != sessionGeneration || playerCore !== core) {
        result.success(mapOf("playerType" to "mpv"))
      } else {
        result.success(stats)
      }
    }
  }

  private fun handleObserveProperty(call: MethodCall, result: MethodChannel.Result) {
    val name = call.argument<String>("name")
    val format = call.argument<String>("format")
    val id = call.argument<Int>("id")

    if (name == null || format == null || id == null) {
      result.error("INVALID_ARGS", "Missing 'name', 'format', or 'id'", null)
      return
    }

    val core = playerCore
    if (core?.isInitialized != true) {
      completeMpvPropertyNotInitialized(result)
      return
    }
    nameToId[name] = id
    core.observeProperty(name, format) { outcome ->
      completeMpvPropertyResult(result, outcome, failureDetails = propertyFailureDetails(core, name, outcome))
    }
  }

  private fun handleCommand(call: MethodCall, result: MethodChannel.Result) {
    val args = call.argument<List<String>>("args")

    if (args == null) {
      result.error("INVALID_ARGS", "Missing 'args'", null)
      return
    }

    val core = playerCore
    if (core == null) {
      result.error("NOT_INITIALIZED", "Player not initialized", null)
      return
    }
    core.commandForSource(args.toTypedArray()) { outcome ->
      outcome.fold(
        onSuccess = { playlistEntryId ->
          result.success(playlistEntryId?.let { mapOf("playlistEntryId" to it) })
        },
        onFailure = { error ->
          result.error("COMMAND_FAILED", error.message ?: "mpv command failed", args)
        }
      )
    }
  }

  private fun handleSetLogLevel(call: MethodCall, result: MethodChannel.Result) {
    val level = call.argument<Any>("level") as? String
    if (level == null) {
      result.error("INVALID_ARGS", "Missing or invalid 'level'", null)
      return
    }
    PlayerDebugLog.applyLogLevel(level)
    val core = playerCore
    if (core?.isInitialized != true) {
      completeMpvPropertyNotInitialized(result)
      return
    }
    core.setLogLevel(level) { outcome ->
      when (val failure = outcome.exceptionOrNull()) {
        null -> result.success(null)
        is CancellationException -> completeMpvPropertyNotInitialized(result)
        else -> {
          Log.w(tag, "MPV rejected log level change", failure)
          result.error("SET_LOG_LEVEL_FAILED", "MPV log level change was rejected", null)
        }
      }
    }
  }

  private fun handleSetVisible(call: MethodCall, result: MethodChannel.Result) {
    val visible = call.argument<Boolean>("visible")

    if (visible == null) {
      result.error("INVALID_ARGS", "Missing 'visible'", null)
      return
    }

    playerCore?.setVisible(visible)
    result.success(null)
  }

  private fun handleSetVideoRect(call: MethodCall, result: MethodChannel.Result) {
    val left = call.argument<Number>("left")?.toInt()
    val top = call.argument<Number>("top")?.toInt()
    val right = call.argument<Number>("right")?.toInt()
    val bottom = call.argument<Number>("bottom")?.toInt()
    if (left == null || top == null || right == null || bottom == null) {
      result.error("INVALID_ARGS", "Missing rect", null)
      return
    }
    playerCore?.setVideoRect(left, top, right, bottom)
    result.success(null)
  }

  private fun handleUpdateFrame(result: MethodChannel.Result) {
    playerCore?.updateFrame()
    result.success(null)
  }

  private fun handleSetVideoFrameRate(call: MethodCall, result: MethodChannel.Result) {
    val fps = call.argument<Double>("fps")?.toFloat() ?: 0f
    val duration = call.argument<Number>("duration")?.toLong() ?: 0L
    val extraDelayMs = call.argument<Number>("extraDelayMs")?.toLong() ?: 0L
    val videoWidth = call.argument<Number>("videoWidth")?.toInt() ?: 0
    val videoHeight = call.argument<Number>("videoHeight")?.toInt() ?: 0
    val matchResolution = call.argument<Boolean>("matchResolution") ?: false

    PlayerDebugLog.d(tag) {
      "setVideoFrameRate: fps=$fps, duration=$duration, extraDelayMs=$extraDelayMs, " +
        "video=${videoWidth}x$videoHeight, matchResolution=$matchResolution"
    }
    val core = playerCore
    if (core == null) {
      result.success(false)
      return
    }
    core.setVideoFrameRate(fps, duration, extraDelayMs, videoWidth, videoHeight, matchResolution) { switched ->
      result.success(switched)
    }
  }

  private fun handleClearVideoFrameRate(result: MethodChannel.Result) {
    PlayerDebugLog.d(tag) { "clearVideoFrameRate" }
    playerCore?.clearVideoFrameRate()
    result.success(null)
  }

  private fun handleHoldVideoDecoder(call: MethodCall, result: MethodChannel.Result) {
    val token = call.argument<Number>("token")?.toLong()
    if (token == null) {
      result.error("INVALID_ARGS", "Missing 'token'", null)
      return
    }
    val core = playerCore
    if (core == null) {
      result.success(null)
      return
    }
    core.holdVideoDecoder(token) { format -> result.success(format) }
  }

  private fun handleReleaseVideoDecoderHold(call: MethodCall, result: MethodChannel.Result) {
    call.argument<Number>("token")?.toLong()?.let { playerCore?.releaseVideoDecoderHold(it) }
    result.success(null)
  }

  private fun handleRequestAudioFocus(result: MethodChannel.Result) {
    PlayerDebugLog.d(tag) { "requestAudioFocus" }
    val granted = playerCore?.requestAudioFocus() ?: false
    result.success(granted)
  }

  private fun handleAbandonAudioFocus(result: MethodChannel.Result) {
    PlayerDebugLog.d(tag) { "abandonAudioFocus" }
    playerCore?.abandonAudioFocus()
    result.success(null)
  }

  private fun handleOpenContentFd(call: MethodCall, result: MethodChannel.Result) {
    val uriString = call.argument<String>("uri")
    if (uriString == null) {
      result.error("INVALID_ARGS", "Missing 'uri'", null)
      return
    }

    val contentResolver = (if (audioOnly) applicationContext else activity)?.contentResolver
    if (contentResolver == null) {
      result.error(if (audioOnly) "NO_CONTEXT" else "NO_ACTIVITY", "Context not available", null)
      return
    }

    Thread {
      try {
        val uri = Uri.parse(uriString)
        val pfd = contentResolver.openFileDescriptor(uri, "r")
        if (pfd == null) {
          runOnMain {
            result.error("OPEN_FAILED", "Failed to open file descriptor for $uriString", null)
          }
          return@Thread
        }

        val fd = pfd.detachFd()
        PlayerDebugLog.d(tag) { "Opened content FD $fd for $uriString" }
        runOnMain { result.success(fd) }
      } catch (e: Exception) {
        Log.e(tag, "Failed to open content FD: ${e.message}", e)
        runOnMain { result.error("OPEN_FAILED", e.message, null) }
      }
    }.start()
  }

  private fun handleCloseContentFd(call: MethodCall, result: MethodChannel.Result) {
    val fd = call.argument<Int>("fd")
    if (fd == null || fd < 0) {
      result.error("INVALID_ARGS", "Missing 'fd'", null)
      return
    }
    try {
      ParcelFileDescriptor.adoptFd(fd).close()
      PlayerDebugLog.d(tag) { "Closed content FD $fd" }
      result.success(null)
    } catch (e: Exception) {
      Log.e(tag, "Failed to close content FD $fd: ${e.message}", e)
      result.error("CLOSE_FAILED", e.message, null)
    }
  }


  override fun onPropertyChange(name: String, value: Any?) {
    onPropertyChange(name, value, null)
  }

  override fun onPropertyChange(name: String, value: Any?, sourceId: Long?) {
    val propId = nameToId[name] ?: return
    channels.emitProperty(propId, value, sourceId)
  }

  override fun onEvent(name: String, data: Map<String, Any>?) {
    channels.emitEvent(name, data)
  }
}

class MpvAudioPlayerPlugin : MpvPlayerPlugin(channelBase = "vyse/mpv_audio_player", audioOnly = true)
