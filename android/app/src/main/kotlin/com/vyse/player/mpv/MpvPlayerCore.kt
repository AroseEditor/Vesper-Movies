package com.vyse.player.mpv

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.hardware.display.DisplayManager
import android.media.AudioAttributes
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import com.edde746.mpv.*
import com.vyse.player.NativeModuleCache
import com.vyse.player.TvDetection
import com.vyse.player.exoplayer.DoviBridge
import com.vyse.player.shared.AudioFocusManager
import com.vyse.player.shared.DeviceQuirks
import com.vyse.player.shared.FrameRateManager
import com.vyse.player.shared.PlayerDebugLog
import com.vyse.player.shared.PlayerDelegate
import com.vyse.player.shared.PlayerSurfaceHost
import com.vyse.player.shared.SurfacePlayerCore
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
class MpvPlayerCore private constructor(
  private val context: Context,
  private val audioOnly: Boolean,
  private val hardwareDecoding: Boolean,
  private val osdRenderScale: Float,
  private val initialLogLevel: String,
  private val propertyWriterOverride: (suspend (String, String) -> Unit)?,
  private val commandRunnerOverride: (suspend (Array<String>) -> Long?)?,
  initializedForTesting: Boolean
) : SurfaceHolder.Callback,
  SurfacePlayerCore {
  constructor(
    context: Context,
    audioOnly: Boolean = false,
    hardwareDecoding: Boolean = true,
    osdRenderScale: Float = 1f,
    initialLogLevel: String = "warn"
  ) : this(context, audioOnly, hardwareDecoding, osdRenderScale, initialLogLevel, null, null, false)

  internal constructor(
    context: Context,
    audioOnly: Boolean,
    propertyWriter: (suspend (String, String) -> Unit)?
  ) : this(context, audioOnly, true, 1f, "warn", propertyWriter, null, true)

  internal constructor(
    context: Context,
    audioOnly: Boolean,
    propertyWriter: (suspend (String, String) -> Unit)?,
    commandRunner: suspend (Array<String>) -> Long?
  ) : this(context, audioOnly, true, 1f, "warn", propertyWriter, commandRunner, true)

  companion object {
    private const val TAG = "MpvPlayerCore"

    private const val SURFACE_HANDOFF_TIMEOUT_MS = 2_000L

    private const val HOOK_TIMEOUT_MS = 3_000L

    private const val DECODER_HOLD_TIMEOUT_MS = 20_000L

    private const val CORE_UNRESPONSIVE_MS = 30_000L

    private const val STATS_SWEEP_TIMEOUT_MS = 6_000L

    private const val FIELD_OUTPUT_SETTLE_MS = 600L

    private val FORWARD_CACHE_BYTES = Regex("\"fw-bytes\"\\s*:\\s*(\\d+)")

    private val dvDecoderCandidates: List<GpuVoPolicy.DvDecoderCandidate> by lazy {
      MediaCodecQuery.dvDecoderCandidates.also { candidates ->
        Log.i(
          TAG,
          "Dolby Vision decoders: " + candidates.joinToString(prefix = "[", postfix = "]") {
            "${it.name} ${it.mime} profiles=${it.profiles.joinToString(",") { p -> "0x${p.toString(16)}" }}" +
              (if (it.isSoftwareOnly) " software-only" else "")
          }
        )
      }
    }

    internal fun needsToneMapping(
      gamma: String?,
      displayHdrSupported: Boolean,
      conversionMode: String,
      sdkInt: Int
    ): Boolean = !displayHdrSupported &&
      GpuVoPolicy.needsToneMapping(
        gamma = gamma,
        displayHdrTypes = IntArray(0),
        dolbyVisionDecoder = false,
        hdrOutput = true,
        conversionMode = conversionMode,
        sdkInt = sdkInt
      )

    internal fun needsSoftwareDecode(
      codec: String?,
      codecProfile: String?,
      hardwareHigh10: Boolean,
      hardwareAv1: Boolean
    ): Boolean = GpuVoPolicy.needsSoftwareDecode(
      codec,
      codecProfile,
      hardwareHigh10,
      hardwareHevcMain10 = true,
      hardwareAv1 = hardwareAv1
    )

    internal fun cheapRenderReplacements(current: (String) -> String?): Map<String, String> {
      val replaced = LinkedHashMap<String, String>()
      for (option in GpuVoPolicy.CHEAP_RENDER_OPTIONS.keys) {
        if (option == "tone-mapping") continue
        val value = current(option)
        if (value == null || !GpuVoPolicy.isDefaultRenderOption(option, value)) {
          PlayerDebugLog.d(TAG) { "Render tier keeps $option=$value (not the mpv default)" }
          continue
        }
        replaced[option] = value
      }
      return replaced
    }

    internal fun initialVideoOutput(hardwareDecoding: Boolean): String = if (hardwareDecoding) "mediacodec,gpu" else "gpu,gpu-next"

    internal fun initialDecoderEntries(sdkInt: Int): List<Pair<String, String>> = buildList {
      add("ndk_codec" to "0")
      if (sdkInt >= Build.VERSION_CODES.S) add("async" to "1")
      add("priority" to "0")
    }

    internal val DECODER_QUEUE_OPTIONS: List<Pair<String, String>> = listOf(
      "vd-queue-enable" to "yes",
      "vd-queue-max-samples" to "12",
      "vd-queue-max-secs" to "0.5",
      "vd-queue-max-bytes" to "48MiB"
    )

    private val UNUSED_BUILTIN_SCRIPT_OPTIONS: List<String> = listOf(
      "load-stats-overlay",
      "load-console",
      "load-auto-profiles",
      "load-select",
      "load-positioning",
      "load-commands",
      "load-context-menu"
    )

    internal fun wantsHdrSurface(transfer: String?): Boolean = transfer == "smpte2084" || transfer == "arib-std-b67"
  }

  private val activity: Activity
    get() = context as Activity

  private var surfaceView: SurfaceView? = null
  private var osdSurfaceView: SurfaceView? = null
  private var surfaceContainer: android.widget.FrameLayout? = null

  @Volatile private var pendingOsdSurface: Surface? = null

  @Volatile private var attachedOsdSurface: Surface? = null

  private val gpuVoReasons = LinkedHashSet<String>()

  @Volatile private var activeGpuVoTarget: String? = null

  @Volatile private var appliedGpuVoTarget: String? = null

  @Volatile private var softwareVideoOutput: String = initialVideoOutput(hardwareDecoding = false)

  private val hwdecHoldReasons = LinkedHashSet<String>()

  @Volatile private var hwdecHeld: Boolean = false

  private val parkedHwdec = java.util.concurrent.atomic.AtomicReference<String?>()

  private val decoderOptions = DecoderOptions()

  private val operatingRate = DecoderOperatingRate()

  private var userFramedrop = false

  private var pendingVidUnavailableLogged = false

  private val cheapRenderRestore = LinkedHashMap<String, String>()

  @Volatile private var cheapRenderTierActive: Boolean = false

  @Volatile private var currentDvConversionMode: String = "auto"

  @Volatile private var dvOutputAllowed: Boolean = true

  @Volatile private var pendingDvProfile: Int? = null

  @Volatile private var hdrSurfaceDecided: Boolean = false

  @Volatile private var hdrDisplayActive: Boolean = false

  @Volatile private var displayHdrSupported: Boolean = false

  @Volatile private var displayDvSupported: Boolean = false

  @Volatile private var hdrSdrConversionMode: String = "auto"

  @Volatile private var videoGamma: String? = null

  private val hdrToneMapLock = Any()

  @Volatile private var videoDisplayWidth: Int = 0

  @Volatile private var videoDisplayHeight: Int = 0

  @Volatile private var videoPanscan: Float = 0f

  @Volatile private var videoZoomLog2: Float = 0f

  @Volatile private var videoStretch: Boolean = false

  private data class VideoRectUpdate(val epoch: Long, val rect: VideoRectPolicy.Rect)

  private val pendingVideoRectUpdate = AtomicReference<VideoRectUpdate?>()

  private val usesMediaCodecVo: Boolean
    get() = !audioOnly && hardwareDecoding
  private var overlayLayoutListener: ViewTreeObserver.OnGlobalLayoutListener? = null

  @Volatile private var disposing: Boolean = false
  private var nativeDisposalComplete: CountDownLatch? = null

  @Volatile private var pendingSurface: Surface? = null

  @Volatile private var attachedSurface: Surface? = null
  private var placeholder: MpvPlaceholderSurface? = null

  @Volatile private var placeholderSurface: Surface? = null

  @Volatile private var lastAppliedSurfaceSize: String? = null

  @Volatile private var lastKnownSurfaceWidth: Int = 0

  @Volatile private var lastKnownSurfaceHeight: Int = 0
  var delegate: PlayerDelegate? = null
  var isInitialized: Boolean = false
    private set

  init {
    if (initializedForTesting) isInitialized = true
  }

  @Volatile private var player: MpvPlayer? = null
  private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
  private val endFileDiagnostics = MpvEndFileDiagnostics()

  @Volatile private var hookHandler: (suspend (name: String) -> org.json.JSONObject?)? = null

  private val decoderHold = DecoderHold()

  private val mpvListener = object : MpvPlayer.Listener {
    override fun onPropertyChange(change: PropertyChange) {
      scope.launch { onMpvPropertyChange(change) }
    }

    override fun onEvent(event: MpvEvent) {
      scope.launch { onMpvEvent(event) }
    }

    override fun onHook(player: MpvPlayer, name: String, id: Long) {
      scope.launch(start = CoroutineStart.UNDISPATCHED) {
        val hold = if (name == "on_preloaded") decoderHold.take() else null
        try {
          val handle = hookHandler
          var track: org.json.JSONObject? = null
          if (handle != null && withTimeoutOrNull(HOOK_TIMEOUT_MS) { track = handle(name) } == null) {
            Log.w(TAG, "Hook $name handler overran; continuing playback")
          }
          if (hold != null) holdDecoderForDisplay(hold, track)
        } catch (e: CancellationException) {
          PlayerDebugLog.d(TAG) { "Hook $name handler canceled" }
        } catch (e: Exception) {
          Log.w(TAG, "Hook $name handler failed; continuing playback", e)
        } finally {
          hold?.let {
            it.answer(null)
            decoderHold.finish(it)
          }
          player.continueHook(id)
        }
      }
    }
  }

  private val nativeFailure = AtomicReference<Exception?>()

  internal val sessionFailure: Exception? get() = nativeFailure.get()

  private val nativeOwnershipLock = Any()

  @Volatile private var videoSurfaceGeneration = 0L

  @Volatile private var osdSurfaceGeneration = 0L
  private var attachedVideoGeneration = -1L
  private var attachedOsdGeneration = -1L

  private val writeOperations = MpvOperationQueue(timeoutMs = CORE_UNRESPONSIVE_MS, onTimeout = ::failNativeOperations)

  private val readOperations = MpvOperationQueue(timeoutIsFatal = false)

  private fun condemnSession(error: Exception): Boolean {
    if (!nativeFailure.compareAndSet(null, error)) return false
    writeOperations.close(error)
    readOperations.close(error)
    return true
  }

  private fun failNativeOperations(error: Exception) {
    if (!condemnSession(error)) return
    runOnMain { failVideoOutput("native operation", error) }
  }

  private fun <T> submitMpvOperation(
    queue: MpvOperationQueue,
    name: String,
    onComplete: (Result<T>) -> Unit,
    block: suspend CoroutineScope.() -> T
  ): Job = scope.launch(start = CoroutineStart.UNDISPATCHED) {
    val outcome = try {
      Result.success(queue.run(name, block))
    } catch (error: Throwable) {
      Result.failure(error)
    }
    withContext(NonCancellable + Dispatchers.Main) {
      onComplete(outcome)
    }
  }

  private fun launchMpvWrite(name: String, block: suspend CoroutineScope.() -> Unit): Job = submitMpvOperation(writeOperations, name, { outcome ->
    val error = outcome.exceptionOrNull()
    if (error != null && error !is CancellationException) Log.w(TAG, "MPV $name failed", error)
  }, block)

  private fun largeMemoryClassMB(): Int = (context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.largeMemoryClass ?: 0

  @Volatile private var appliedDemuxerBudget: DemuxerBudget? = null

  @Volatile private var steadyDemuxerBudget: DemuxerBudget? = null
  private var demuxerRestoreJob: Job? = null
  private var lastDemuxerNarrowAtMs = 0L

  private inline fun demuxerBudgetWrites(budget: DemuxerBudget, write: (String, String) -> Unit) {
    write("demuxer-max-bytes", budget.aheadBytes.toString())
    write("demuxer-max-back-bytes", budget.backBytes.toString())
  }

  fun onTrimMemory(level: Int) {
    if (!isInitialized || disposing) return
    val heapClassMB = largeMemoryClassMB()
    val floor = DemuxerBudget.forTrimLevel(heapClassMB, level) ?: return
    if (appliedDemuxerBudget?.narrowedTo(floor) == appliedDemuxerBudget) return
    val untrimmed = steadyDemuxerBudget == appliedDemuxerBudget
    scope.launch(start = CoroutineStart.UNDISPATCHED) {
      val probe = probeDemuxer(snapshotHeld = untrimmed)
      val wanted = DemuxerBudget.forTrimLevel(heapClassMB, level, probe.streamByteRate) ?: return@launch
      val current = appliedDemuxerBudget ?: return@launch
      val next = current.narrowedTo(wanted)
      if (next == current) return@launch
      if (probe.held != null && steadyDemuxerBudget == current) steadyDemuxerBudget = probe.held
      appliedDemuxerBudget = next
      lastDemuxerNarrowAtMs = SystemClock.elapsedRealtime()
      emitLog("info", "memory", "trim level $level: ${describeBudget(next, probe.streamByteRate)}")
      launchMpvWrite("demuxer budget") {
        demuxerBudgetWrites(next) { name, value -> writeProperty(name, value) }
      }
      scheduleDemuxerRestore()
    }
  }

  private class DemuxerProbe(val streamByteRate: Long, val held: DemuxerBudget?)

  private suspend fun probeDemuxer(snapshotHeld: Boolean): DemuxerProbe = try {
    readOperations.run("demuxer cache rate") {
      val streamByteRate = DemuxerBudget.streamByteRate(
        cachedBytes = forwardCacheBytes(readProperty("demuxer-cache-state")),
        cachedSeconds = readProperty("demuxer-cache-duration")?.toDoubleOrNull() ?: 0.0,
        fileBytes = readProperty("file-size")?.toLongOrNull() ?: 0L,
        fileSeconds = readProperty("duration")?.toDoubleOrNull() ?: 0.0
      )
      val held = if (snapshotHeld) {
        val ahead = readProperty("demuxer-max-bytes")?.toLongOrNull()
        val back = readProperty("demuxer-max-back-bytes")?.toLongOrNull()
        if (ahead != null && back != null) DemuxerBudget(ahead, back) else null
      } else {
        null
      }
      DemuxerProbe(streamByteRate, held)
    }
  } catch (e: CancellationException) {
    throw e
  } catch (e: Exception) {
    Log.w(TAG, "Demuxer cache rate unreadable", e)
    DemuxerProbe(0L, null)
  }

  private fun scheduleDemuxerRestore() {
    if (demuxerRestoreJob?.isActive == true) return
    demuxerRestoreJob = scope.launch {
      while (true) {
        delay(DemuxerBudget.RESTORE_POLL_MS)
        if (!isInitialized || disposing) return@launch
        if (SystemClock.elapsedRealtime() - lastDemuxerNarrowAtMs < DemuxerBudget.RESTORE_QUIET_MS) continue
        val current = appliedDemuxerBudget ?: return@launch
        val steady = steadyDemuxerBudget ?: return@launch
        val next = current.widenedToward(steady) ?: return@launch
        val memory = memoryInfo() ?: continue
        if (!current.canWiden(next, memory.availMem, memory.threshold, memory.lowMemory)) continue
        appliedDemuxerBudget = next
        val line = "memory recovered (${memory.availMem / (1024 * 1024)}MB free, " +
          "threshold ${memory.threshold / (1024 * 1024)}MB): ${describeBounds(next)}"
        Log.i(TAG, line)
        emitLog("info", "memory", line)
        launchMpvWrite("demuxer budget") {
          demuxerBudgetWrites(next) { name, value -> writeProperty(name, value) }
        }
      }
    }
  }

  private fun memoryInfo(): ActivityManager.MemoryInfo? {
    val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return null
    return ActivityManager.MemoryInfo().also { manager.getMemoryInfo(it) }
  }

  private fun forwardCacheBytes(state: String?): Long = FORWARD_CACHE_BYTES.find(state ?: return 0L)?.groupValues?.get(1)?.toLongOrNull() ?: 0L

  private fun describeBounds(budget: DemuxerBudget): String = "demuxer budget -> ${budget.aheadBytes / (1024 * 1024)}MB ahead, " +
    "${budget.backBytes / (1024 * 1024)}MB back"

  private fun describeBudget(budget: DemuxerBudget, streamByteRate: Long): String {
    val bounds = describeBounds(budget)
    if (streamByteRate <= 0L) return "$bounds (stream byte rate unknown)"
    return bounds + " (%.1fs at %.1f MB/s)".format(
      Locale.ROOT,
      budget.aheadBytes.toDouble() / streamByteRate,
      streamByteRate / 1_000_000.0
    )
  }

  private var frameRateManager: FrameRateManager? = null
  private val handler = Handler(Looper.getMainLooper())

  private val mainHandler = Handler(Looper.getMainLooper())

  @Volatile private var vyseVideoRect: IntArray? = null

  fun setVideoRect(left: Int, top: Int, right: Int, bottom: Int) {
    vyseVideoRect = intArrayOf(left, top, right, bottom)
    runOnMain { applyVyseVideoRect() }
  }

  private fun applyVyseVideoRect() {
    val rect = vyseVideoRect ?: return
    val container = surfaceContainer ?: return
    val lp = container.layoutParams as? android.widget.FrameLayout.LayoutParams ?: return
    val width = (rect[2] - rect[0]).coerceAtLeast(1)
    val height = (rect[3] - rect[1]).coerceAtLeast(1)
    val gravity = android.view.Gravity.TOP or android.view.Gravity.START
    if (lp.width == width && lp.height == height && lp.leftMargin == rect[0] && lp.topMargin == rect[1] && lp.gravity == gravity) return
    lp.width = width
    lp.height = height
    lp.leftMargin = rect[0]
    lp.topMargin = rect[1]
    lp.gravity = gravity
    container.layoutParams = lp
  }

  private fun runOnMain(block: () -> Unit) {
    if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post(block)
  }

  private var audioFocusManager: AudioFocusManager? = null

  @Volatile private var cachedPaused: Boolean = true

  @Volatile private var desiredPaused: Boolean = true

  @Volatile private var pausedForSurfaceLoss: Boolean = false

  @Volatile private var pausedForAudioFocusLoss: Boolean = false

  @Volatile private var hasAttachedSurface: Boolean = false

  @Volatile private var attachedToPlaceholder: Boolean = false

  @Volatile private var videoOutputRestoring: Boolean = false

  @Volatile private var videoOutputFailure: Exception? = null

  @Volatile private var deferredResumeRequested: Boolean = false

  @Volatile private var resumeBlockedByPublicPause: Boolean = false

  private data class PublicPauseIntent(
    val generation: Long,
    val previousBlocked: Boolean,
    val previousDesiredPaused: Boolean
  )

  private val publicPauseIntentLock = Any()
  private var publicPauseIntentGeneration = 0L
  private val publicPauseWriteMutex = Mutex()

  @Volatile private var videoOutputEpoch: Long = 0L
  private val videoOutputMutex = Mutex()
  private var pendingVideoOutputRefreshJob: Job? = null

  private var flutterOverlayApplied = false

  private fun ensureFlutterOverlayOnTop() {
    if (audioOnly || disposing || flutterOverlayApplied) return
    val contentView = activity.findViewById<ViewGroup>(android.R.id.content)
    contentView.post {
      if (disposing || player == null) return@post
      flutterOverlayApplied = PlayerSurfaceHost.ensureFlutterOverlayOnTop(contentView, surfaceContainer)
    }
  }

  @Suppress("DEPRECATION")
  private fun currentDisplay(): android.view.Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
    activity.display
  } else {
    activity.windowManager.defaultDisplay
  }

  private fun currentDisplayFpsOverride(): String? {
    if (audioOnly) return null
    val refreshRate = currentDisplay()?.mode?.refreshRate ?: return null
    if (refreshRate <= 0f) return null
    return refreshRate.toString()
  }

  @Volatile private var publishedDisplayFpsOverride: String? = null

  private fun updateDisplayFpsOverride(reason: String, onComplete: () -> Unit = {}) {
    val fps = currentDisplayFpsOverride()
    if (fps == null) {
      PlayerDebugLog.d(TAG) { "Skipping display-fps-override update ($reason): no display rate" }
      onComplete()
      return
    }
    if (fps == publishedDisplayFpsOverride || !scope.isActive || (player == null && propertyWriterOverride == null)) {
      onComplete()
      return
    }

    submitMpvOperation(writeOperations, "display rate", { onComplete() }) {
      writeProperty("display-fps-override", fps)
      publishedDisplayFpsOverride = fps
      PlayerDebugLog.d(TAG) { "Updated display-fps-override=$fps ($reason)" }
    }
  }

  private var displayListener: DisplayManager.DisplayListener? = null

  private fun registerDisplayListener() {
    if (audioOnly || displayListener != null) return
    val listener = object : DisplayManager.DisplayListener {
      override fun onDisplayAdded(displayId: Int) = Unit
      override fun onDisplayRemoved(displayId: Int) = Unit
      override fun onDisplayChanged(displayId: Int) {
        if (disposing || displayId != (currentDisplay()?.displayId ?: android.view.Display.DEFAULT_DISPLAY)) return
        updateDisplayFpsOverride("display changed")
      }
    }
    displayListener = listener
    (context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager).registerDisplayListener(listener, handler)
  }

  private fun unregisterDisplayListener() {
    val listener = displayListener ?: return
    displayListener = null
    (context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager).unregisterDisplayListener(listener)
  }

  private val frameRateVote = SurfaceFrameRateVote()

  private fun syncSurfaceFrameRateVote() {
    if (audioOnly) return
    runOnMain {
      frameRateVote.onSurfaceChanged(attachedSurface?.takeIf { !disposing && hasAttachedRealSurface() })
    }
  }

  fun initialize(onResult: (Boolean) -> Unit) {
    if (disposing || nativeFailure.get() != null) {
      onResult(false)
      return
    }
    if (isInitialized) {
      PlayerDebugLog.d(TAG) { "Already initialized" }
      onResult(true)
      return
    }

    try {
      disposing = false
      endFileDiagnostics.onStartFile()
      cachedPaused = true
      desiredPaused = true
      pausedForSurfaceLoss = false
      pausedForAudioFocusLoss = false
      pendingSurface = null
      attachedSurface = null
      attachedToPlaceholder = false
      hasAttachedSurface = false
      videoOutputRestoring = false
      videoOutputFailure = null
      deferredResumeRequested = false
      synchronized(publicPauseIntentLock) {
        publicPauseIntentGeneration += 1L
        resumeBlockedByPublicPause = false
      }
      videoOutputEpoch = 0L
      lastAppliedSurfaceSize = null
      lastKnownSurfaceWidth = 0
      lastKnownSurfaceHeight = 0
      synchronized(gpuVoReasons) {
        gpuVoReasons.clear()
        activeGpuVoTarget = null
      }
      appliedGpuVoTarget = null
      synchronized(hwdecHoldReasons) {
        hwdecHoldReasons.clear()
        hwdecHeld = false
      }
      parkedHwdec.set(null)
      synchronized(cheapRenderRestore) {
        cheapRenderRestore.clear()
        cheapRenderTierActive = false
      }
      attachedOsdSurface = null
      videoDisplayWidth = 0
      videoDisplayHeight = 0
      videoPanscan = 0f
      videoZoomLog2 = 0f
      pendingVideoRectUpdate.set(null)
      currentDvConversionMode = "auto"
      dvOutputAllowed = true
      pendingDvProfile = null
      hdrSurfaceDecided = false
      hdrDisplayActive = false
      displayHdrSupported = false
      displayDvSupported = false
      hdrSdrConversionMode = "auto"
      videoGamma = null
      frameRateVote.onMediaFrameRate(0f)
      frameRateVote.onPlaybackSpeed(1f)
      publishedDisplayFpsOverride = null

      audioFocusManager = AudioFocusManager(
        context = context,
        handler = handler,
        contentType = if (audioOnly) AudioAttributes.CONTENT_TYPE_MUSIC else AudioAttributes.CONTENT_TYPE_MOVIE,
        onPause = {
          pauseForAudioFocusLoss()
        },
        onResume = {
          resumeAfterAudioFocusGain("audio focus gain")
        },
        isPaused = { desiredPaused }
      )
      if (!audioOnly) {
        displayHdrSupported = DoviBridge.displaySupportsHdr(context)
        displayDvSupported = DoviBridge.displaySupportsDolbyVision(context)

        frameRateManager = FrameRateManager(
          activity = activity,
          handler = handler,
          log = { emitLog("info", "framerate", it) }
        )
        emitLog(
          "info",
          "display",
          "hdr=$displayHdrSupported dv=$displayDvSupported ${frameRateManager!!.describeDisplay()}"
        )

        surfaceContainer = PlayerSurfaceHost.createContainer(activity)
        surfaceView = PlayerSurfaceHost.createVideoSurface(activity, this@MpvPlayerCore)
        surfaceContainer!!.addView(surfaceView)
        if (usesMediaCodecVo) {
          osdSurfaceView = PlayerSurfaceHost.createOsdSurface(activity, osdSurfaceCallback, osdRenderScale)
          surfaceContainer!!.addView(osdSurfaceView)
        }

        val contentView = PlayerSurfaceHost.attachToContent(activity, surfaceContainer!!)
        applyVyseVideoRect()
        flutterOverlayApplied = PlayerSurfaceHost.ensureFlutterOverlayOnTop(contentView, surfaceContainer)
        ensureFlutterOverlayOnTop()
        overlayLayoutListener = ViewTreeObserver.OnGlobalLayoutListener {
          ensureFlutterOverlayOnTop()
          val sv = surfaceView
          if (sv != null) applySurfaceSize(sv.width, sv.height)
          applyVideoRectLayout()
        }
        contentView.viewTreeObserver.addOnGlobalLayoutListener(overlayLayoutListener)

        PlayerDebugLog.d(TAG) { "SurfaceView added to content view" }
      }

      scope.launch {
        try {
          if (!audioOnly) {
            readOperations.run("placeholder initialization") {
              withContext(NonCancellable) {
                val created = MpvPlaceholderSurface.create()
                val adopted = withContext(Dispatchers.Main) {
                  if (disposing || nativeFailure.get() != null) {
                    false
                  } else {
                    placeholder = created
                    placeholderSurface = created.surface
                    true
                  }
                }
                if (!adopted) created.close()
              }
            }
          }
          if (disposing) {
            onResult(false)
            return@launch
          }
          val displayFpsOverride = currentDisplayFpsOverride()
          val heapClassMB = largeMemoryClassMB()
          val demuxerBudget = DemuxerBudget.forHeapClassMB(heapClassMB)
          val p = writeOperations.run("initialization") {
            withContext(NonCancellable) {
              val created = MpvPlayer.create(context.applicationContext, mpvListener, HOOK_TIMEOUT_MS + DECODER_HOLD_TIMEOUT_MS) {
                PlayerDebugLog.applyLogLevel(initialLogLevel)
                setLogLevel(initialLogLevel)
                if (audioOnly) {
                  setOption("vid", "no")
                  setOption("force-window", "no")
                  setOption("audio-display", "no")
                  setOption("gapless-audio", "weak")
                } else {
                  if (TvDetection.isTv(context)) setOption("profile", "fast")
                  setOption("vo", initialVideoOutput(hardwareDecoding))
                  setOption("gpu-context", "android")
                  setOption("opengl-es", "yes")
                  if (DeviceQuirks.raisesGraphicsBlackInDolbyVision) {
                    setOption("vo-mediacodec-letterbox-fill", "no")
                  }
                  if (DeviceQuirks.videoPlaneLagsGraphics(TvDetection.isTv(context))) {
                    setOption("vo-mediacodec-osd-vsync-delay", "1")
                  }
                  decoderOptions.putAll(initialDecoderEntries(Build.VERSION.SDK_INT))
                  setOption("vd-lavc-o", decoderOptions.compose())
                  setOption("hwdec-codecs", "h264,hevc,mpeg2video,vp8,vp9,av1")
                  if (hardwareDecoding) {
                    for ((name, value) in DECODER_QUEUE_OPTIONS) setOption(name, value)
                  }
                  setOption("vd-lavc-film-grain", "cpu")
                  if (displayFpsOverride != null) {
                    setOption("display-fps-override", displayFpsOverride)
                  }
                }
                if (demuxerBudget != null) {
                  demuxerBudgetWrites(demuxerBudget) { name, value -> setOption(name, value) }
                }
                setOption("ao", "audiotrack,opensles")
                setOption("keep-open", "yes")
                setOption("ytdl", "no")
                for (name in UNUSED_BUILTIN_SCRIPT_OPTIONS) setOption(name, "no")
              }
              val adopted = synchronized(nativeOwnershipLock) {
                if (disposing || nativeFailure.get() != null) {
                  false
                } else {
                  player = created
                  true
                }
              }
              if (!adopted) {
                created.close()
                throw CancellationException("MPV initialization retired")
              }
              created
            }
          }
          NativeModuleCache.invalidate()
          if (demuxerBudget != null) {
            appliedDemuxerBudget = demuxerBudget
            steadyDemuxerBudget = demuxerBudget
            emitLog("info", "memory", "${describeBounds(demuxerBudget)} (heap class ${heapClassMB}MB)")
          }
          if (displayFpsOverride != null) {
            publishedDisplayFpsOverride = displayFpsOverride
            PlayerDebugLog.d(TAG) { "Initial display-fps-override=$displayFpsOverride" }
          }

          if (disposing || nativeFailure.get() != null) {
            onResult(false)
            return@launch
          }
          if (usesMediaCodecVo) {
            hookHandler = { name ->
              if (name == "on_preloaded" && !disposing) {
                writeOperations.run("preloaded hook") {
                  val track = pendingVideoTrack(p)
                  applyDvReshapePolicy(p, track)
                  applySoftwareDecodePolicy(p, track)
                  applyDecoderOperatingRate(track)
                  applyFramedropPolicy()
                  track
                }
              } else {
                null
              }
            }
          } else if (!audioOnly) {
            hookHandler = { name ->
              if (name == "on_preloaded" && !disposing) {
                writeOperations.run("preloaded hook") {
                  pendingVideoTrack(p).also { applySoftwareDvReshapeOutput(it) }
                }
              } else {
                null
              }
            }
          }

          if (!audioOnly) {
            registerDisplayListener()
            updateDisplayFpsOverride("initialize")
            refreshVideoOutput("initialize")
          }
          if (!usesMediaCodecVo && !audioOnly) {
            launchMpvWrite("render tier") {
              try {
                applyRenderTier(p, glVoActive = true)
              } catch (e: CancellationException) {
                PlayerDebugLog.d(TAG) { "Canceled render tier setup" }
              } catch (e: Exception) {
                Log.w(TAG, "Render tier setup failed", e)
              }
            }
          }

          readOperations.run("internal property observation") {
            if (!audioOnly) p.observeProperty("container-fps", PropertyFormat.Double)
            if (usesMediaCodecVo) {
              p.observeProperty("dwidth", PropertyFormat.Int64)
              p.observeProperty("dheight", PropertyFormat.Int64)
              p.observeProperty("hwdec-current", PropertyFormat.String)
              p.observeProperty("vo-format-rejected", PropertyFormat.Flag)
              p.observeProperty("glsl-shaders", PropertyFormat.String)
              p.observeProperty("video-params/gamma", PropertyFormat.String)
            }
          }

          isInitialized = true
          PlayerDebugLog.d(TAG) { "Initialized successfully" }
          onResult(true)
        } catch (e: Throwable) {
          Log.e(TAG, "Failed to initialize native: ${e.message}", e)
          onResult(false)
        }
      }
    } catch (e: Throwable) {
      Log.e(TAG, "Failed to initialize: ${e.message}", e)
      onResult(false)
    }
  }


  private fun emitLog(level: String, prefix: String, text: String) {
    delegate?.onEvent(
      "log-message",
      mapOf(
        "prefix" to prefix,
        "level" to level,
        "text" to text
      )
    )
  }

  private fun lifecycleData(
    sourceId: Long?,
    positionSeconds: Double? = null
  ): Map<String, Any>? {
    if (sourceId == null && positionSeconds == null) return null
    return buildMap {
      sourceId?.let { put("sourceId", it) }
      positionSeconds?.let { put("positionSeconds", it) }
    }
  }

  private fun onMpvEvent(event: MpvEvent) {
    when (event) {
      is MpvEvent.EndFile -> {
        decoderHold.onFileEnded()
        delegate?.onEvent("end-file", endFileDiagnostics.onEndFile(event))
      }
      is MpvEvent.StartFile -> {
        decoderHold.onFileStarted()
        endFileDiagnostics.onStartFile()
        setGpuVoRequirement(GpuVoPolicy.REASON_FORMAT_REJECTED, false)
        frameRateVote.onMediaFrameRate(0f)
        frameRateVote.onPresentedRateFactor(1f)
        delegate?.onEvent("start-file", lifecycleData(event.sourceId))
      }
      is MpvEvent.FileLoaded -> {
        delegate?.onEvent("file-loaded", lifecycleData(event.sourceId))
      }
      is MpvEvent.PlaybackRestart -> {
        if (!audioOnly) measurePresentedRate()
        delegate?.onEvent(
          "playback-restart",
          lifecycleData(event.sourceId, event.positionSeconds)
        )
      }
      is MpvEvent.LogMessage -> onMpvLog(event)
    }
  }

  private fun onMpvPropertyChange(change: PropertyChange) {
    if (change is PropertyChange.None) return
    val value: Any? = when (change) {
      is PropertyChange.Flag -> change.value
      is PropertyChange.Int64 -> change.value
      is PropertyChange.Double -> change.value
      is PropertyChange.Str -> change.value
      is PropertyChange.None -> null
    }
    if (change.name == "pause" && change is PropertyChange.Flag) {
      cachedPaused = change.value
      if (change.value) {
        frameRateVote.onStopped()
      } else {
        frameRateVote.onStarted()
        if (!audioOnly) measurePresentedRate()
      }
    }
    if (change.name == "speed" && change is PropertyChange.Double) {
      frameRateVote.onPlaybackSpeed(change.value.toFloat())
      if (usesMediaCodecVo) {
        launchMpvWrite("operating rate") {
          operatingRate.onSpeed(change.value)?.let { writeOperatingRate(it, "speed ${change.value}") }
        }
      }
    }
    delegate?.onPropertyChange(change.name, value, change.sourceId)

    if (!audioOnly && change is PropertyChange.Double && change.name == "container-fps") {
      frameRateVote.onMediaFrameRate(change.value.toFloat())
    }
    if (!usesMediaCodecVo) return
    when (change) {
      is PropertyChange.Int64 -> onVideoDisplaySize(change.name, change.value.toInt())
      is PropertyChange.Flag -> if (change.name == "vo-format-rejected" && change.value) onVoFormatRejected()
      is PropertyChange.Str -> when (change.name) {
        "hwdec-current" -> onDecoderState(change.value)
        "glsl-shaders" -> onShaderState(change.value)
        "video-params/gamma" -> onHdrToneMapState(change.value)
      }
      else -> {}
    }
  }

  private var presentedRateMeasurement: Job? = null

  private fun measurePresentedRate() {
    presentedRateMeasurement?.cancel()
    presentedRateMeasurement = scope.launch {
      delay(FIELD_OUTPUT_SETTLE_MS)
      if (disposing || cachedPaused) return@launch
      val rateFactor = try {
        readOperations.run("presented rate") {
          PresentedFrameRate.rateFactor(
            containerFps = readProperty("container-fps")?.toDoubleOrNull() ?: 0.0,
            estimatedFps = readProperty("estimated-vf-fps")?.toDoubleOrNull(),
            deinterlaceActive = readProperty("deinterlace-active") == "yes",
            ivtcActive = readProperty("ivtc-active") == "yes"
          )
        }
      } catch (e: CancellationException) {
        throw e
      } catch (e: Exception) {
        Log.w(TAG, "Presented rate unreadable", e)
        return@launch
      }
      if (!disposing) frameRateVote.onPresentedRateFactor(rateFactor)
    }
  }

  private fun onMpvLog(msg: MpvEvent.LogMessage) {
    endFileDiagnostics.onLogMessage(msg)
    emitLog(msg.level.name.lowercase(), msg.prefix, msg.text)
  }


  override fun requestAudioFocus(): Boolean {
    val granted = audioFocusManager?.requestAudioFocus() ?: false
    if (granted && pausedForAudioFocusLoss) {
      resumeAfterAudioFocusGain("audio focus request granted")
    }
    return granted
  }

  override fun abandonAudioFocus() {
    audioFocusManager?.abandonAudioFocus()
  }


  override fun surfaceCreated(holder: SurfaceHolder) {
    PlayerDebugLog.d(TAG) { "Surface created" }
    if (disposing) return

    val surface = holder.surface
    pendingSurface = surface.takeIf { it.isValid }
    videoSurfaceGeneration += 1L
    videoOutputEpoch += 1L
    rememberCurrentSurfaceSize()
    if (player == null) {
      PlayerDebugLog.d(TAG) { "Deferring video output refresh until MPV init completes" }
      return
    }

    refreshVideoOutput("surfaceCreated")
  }

  override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
    PlayerDebugLog.d(TAG) { "Surface changed: ${width}x$height" }
    rememberSurfaceSize(width, height)
    refreshVideoOutput("surfaceChanged")
  }

  override fun surfaceDestroyed(holder: SurfaceHolder) {
    PlayerDebugLog.d(TAG) { "Surface destroyed" }
    pendingSurface = null
    if (disposing) {
      awaitNativeDisposal()
      return
    }
    if (player == null) return
    handoffDestroyedSurface("surfaceDestroyed", videoLost = true)
  }


  private val osdSurfaceCallback = object : SurfaceHolder.Callback {
    override fun surfaceCreated(holder: SurfaceHolder) {
      if (disposing) return
      pendingOsdSurface = holder.surface.takeIf { it.isValid }
      osdSurfaceGeneration += 1L
      PlayerDebugLog.d(TAG) { "OSD surface created" }
      videoOutputEpoch += 1L
      if (player != null && currentCandidateSurface() != null) {
        refreshVideoOutput("osdSurfaceCreated")
      }
      if (activeGpuVoTarget != appliedGpuVoTarget) applyGpuVoTarget()
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
      applyVideoRectLayout(force = true)
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
      PlayerDebugLog.d(TAG) { "OSD surface destroyed" }
      pendingOsdSurface = null
      if (disposing) {
        awaitNativeDisposal()
        return
      }
      if (player == null) return
      handoffDestroyedSurface("osdSurfaceDestroyed", videoLost = false)
    }
  }

  private fun onVideoDisplaySize(name: String, size: Int) {
    if (size <= 0) return
    when (name) {
      "dwidth" -> if (size != videoDisplayWidth) {
        videoDisplayWidth = size
        applyVideoRectLayout()
      }
      "dheight" -> if (size != videoDisplayHeight) {
        videoDisplayHeight = size
        applyVideoRectLayout()
      }
    }
  }

  private fun setGpuVoRequirement(reason: String, active: Boolean) {
    if (!usesMediaCodecVo || disposing) return
    var switching = false
    val transition = synchronized(gpuVoReasons) {
      val changed = if (active) gpuVoReasons.add(reason) else gpuVoReasons.remove(reason)
      if (!changed) return
      val desired = GpuVoPolicy.targetFor(gpuVoReasons)
      val line = "${activeGpuVoTarget ?: "mediacodec"} -> ${desired ?: "mediacodec"} " +
        "(reasons=[${gpuVoReasons.joinToString(",")}])"
      switching = desired != activeGpuVoTarget
      if (switching) activeGpuVoTarget = desired
      line
    }
    emitLog("info", "video-route", transition)
    if (switching) applyGpuVoTarget()
  }

  private fun applyGpuVoTarget() {
    runOnMain {
      if (disposing || nativeFailure.get() != null) return@runOnMain
      val preparedTarget = activeGpuVoTarget
      if (preparedTarget == null) {
        osdSurfaceView?.visibility = View.VISIBLE
        if (appliedGpuVoTarget == null) applyVideoRectLayout(force = true)
      } else {
        resetVideoSurfaceToFullContainer()
      }
      launchMpvWrite("renderer transition") {
        try {
          videoOutputMutex.withLock {
            if (disposing || videoOutputFailure != null) return@withLock
            val target = synchronized(gpuVoReasons) { activeGpuVoTarget }
            if (target != preparedTarget || target == appliedGpuVoTarget) return@withLock
            val p = player
            val surface = attachedSurface?.takeIf { it.isValid }
            val osd = if (target == null && !attachedToPlaceholder) pendingOsdSurface?.takeIf { it.isValid } else null
            if (p != null && target == null && !attachedToPlaceholder && osdSurfaceView != null && osd == null) {
              return@withLock
            }
            rebuildVideoOutput(p) {
              if (p != null && surface != null) {
                attachSurfaces(p, surface, osd, target ?: "mediacodec")
                attachedOsdSurface = osd
              } else {
                writeProperty("vo", target ?: "mediacodec")
              }
            }
            appliedGpuVoTarget = target
            if (p == null) return@withLock
            applyRenderTier(p, glVoActive = target != null)
            applySurfaceSizeInternal(p, force = true)
            if (target == null) applyVideoRectLayout(force = true)
          }
          runOnMain {
            if (!disposing && appliedGpuVoTarget != null && activeGpuVoTarget == appliedGpuVoTarget) {
              osdSurfaceView?.visibility = View.GONE
            }
          }
        } catch (e: CancellationException) {
          PlayerDebugLog.d(TAG) { "Canceled vo transition write" }
        } catch (e: Exception) {
          runOnMain { failVideoOutput("VO transition", e) }
        }
      }
    }
  }

  private suspend fun applyDvReshapePolicy(p: MpvPlayer, track: org.json.JSONObject?) {
    val profile = track?.takeIf { it.has("dolby-vision-profile") }?.getInt("dolby-vision-profile")
    pendingDvProfile = profile
    val routing = dvRouting()
    val mode = routing.conversionMode
    val p5Decoder = GpuVoPolicy.nativeDvDecoder(dvDecoderCandidates, 5)
    val needs = GpuVoPolicy.needsDvReshaping(
      doviProfile = profile,
      conversionMode = mode,
      nativeP5Decoder = p5Decoder != null,
      softwareDecode = false
    )
    val options = GpuVoPolicy.dvDecoderOptions(mode, routing.displaySupportsDv, profile, nativeP5Decoder = p5Decoder != null)
    writeDvDecoderOptions(options)
    if (profile != null) {
      val fileDecoder = if (profile == 5) p5Decoder else GpuVoPolicy.nativeDvDecoder(dvDecoderCandidates, profile)
      val decision = "profile=$profile mode=$mode dvOutput=${if (dvOutputAllowed) "yes" else "no"} " +
        "decoder=${fileDecoder ?: "none"} nativeP5Decoder=${p5Decoder ?: "none"} " +
        "displayDv=$displayDvSupported dolby_vision=${if (options.dolbyVision) 1 else 0} dv_p7_mode=${options.p7Mode} " +
        "path=${if (needs) "software decode + gpu-next reshaping" else "video plane"}"
      Log.i(TAG, "DV routing: $decision")
      emitLog("info", "dv-route", decision)
    }
    if (holdHwdec(p, GpuVoPolicy.REASON_DV_RESHAPE, needs) && needs) {
      Log.i(TAG, "DV P5 (bitstream) without native support: software decode + gpu-next reshaping")
    }
    setGpuVoRequirement(GpuVoPolicy.REASON_DV_RESHAPE, needs)
  }

  private suspend fun writeDvDecoderOptions(options: GpuVoPolicy.DvDecoderOptions) {
    decoderOptions.put("dolby_vision" to if (options.dolbyVision) "1" else "0", "dv_p7_mode" to options.p7Mode)
    writeProperty("vd-lavc-o", decoderOptions.compose())
  }

  private fun dvRouting(): GpuVoPolicy.DvRouting = GpuVoPolicy.dvRouting(currentDvConversionMode, displayDvSupported, dvOutputAllowed)

  private suspend fun applySoftwareDvReshapeOutput(track: org.json.JSONObject?) {
    val profile = track?.takeIf { it.has("dolby-vision-profile") }?.getInt("dolby-vision-profile")
    pendingDvProfile = profile
    val mode = dvRouting().conversionMode
    val needs = GpuVoPolicy.needsDvReshaping(profile, mode, nativeP5Decoder = false, softwareDecode = true)
    val output = if (needs) "gpu-next" else initialVideoOutput(hardwareDecoding = false)
    if (output == softwareVideoOutput) return
    val decision = "profile=$profile mode=$mode path=software decode, vo=$output"
    Log.i(TAG, "DV routing: $decision")
    emitLog("info", "dv-route", decision)
    writeProperty("vo", output)
    softwareVideoOutput = output
  }

  private suspend fun applySoftwareDecodePolicy(p: MpvPlayer, track: org.json.JSONObject?) {
    val codec = track?.optString("codec")
    val codecProfile = track?.optString("codec-profile")
    val hardwareHigh10 = MediaCodecQuery.hardwareAvcHigh10
    val hardwareAv1 = MediaCodecQuery.hardwareAv1
    PlayerDebugLog.d(TAG) { "Decode routing: codec=$codec profile=$codecProfile hardwareHigh10=$hardwareHigh10 hardwareAv1=$hardwareAv1" }
    val needs = needsSoftwareDecode(codec, codecProfile, hardwareHigh10, hardwareAv1)
    if (holdHwdec(p, GpuVoPolicy.REASON_CODEC_SW_DECODE, needs) && needs) {
      Log.i(TAG, "$codec profile=$codecProfile without hardware support: native software decode on the GL vo")
    }
    setGpuVoRequirement(GpuVoPolicy.REASON_CODEC_SW_DECODE, needs)
  }

  private suspend fun applyDecoderOperatingRate(track: org.json.JSONObject?) {
    val fps = track?.optDouble("demux-fps", 0.0)?.takeIf { it.isFinite() && it > 0.0 } ?: 0.0
    val width = track?.optInt("demux-w", 0) ?: 0
    val height = track?.optInt("demux-h", 0) ?: 0
    val mime = MediaCodecQuery.mimeTypeForCodec(track?.optString("codec"))
    val codecMax = mime?.let { MediaCodecQuery.maxDecoderFrameRate(it, width, height) }
    decoderOptions.put("frame_rate" to fps.takeIf { it > 0.0 }?.let { String.format(Locale.ROOT, "%.3f", it) })
    writeProperty("vd-lavc-o", decoderOptions.compose())
    operatingRate.onFile(fps, codecMax)?.let {
      writeOperatingRate(it, "file: fps=$fps ${width}x$height codecMax=${codecMax ?: "unknown"}")
    }
  }

  private suspend fun writeOperatingRate(rate: Int, reason: String) {
    writeProperty("hwdec-mediacodec-operating-rate", rate.toString())
    Log.i(TAG, "Decoder operating rate $rate ($reason)")
  }

  private suspend fun applyFramedropPolicy() {
    if (userFramedrop) return
    val hardwarePlane = usesMediaCodecVo && !hwdecHeld
    writeProperty("framedrop", if (hardwarePlane) "decoder+vo" else "vo")
  }

  private suspend fun holdHwdec(p: MpvPlayer, reason: String, needs: Boolean): Boolean {
    val transition: Boolean? = synchronized(hwdecHoldReasons) {
      val changed = if (needs) hwdecHoldReasons.add(reason) else hwdecHoldReasons.remove(reason)
      if (!changed) return false
      val held = hwdecHoldReasons.isNotEmpty()
      if (held == hwdecHeld) {
        null
      } else {
        hwdecHeld = held
        held
      }
    }
    when (transition) {
      true -> {
        parkedHwdec.set(p.getString("hwdec") ?: "no")
        writeProperty("hwdec", "no")
      }
      false -> {
        val restore = parkedHwdec.getAndSet(null)
        if (restore != null && restore != "no") writeProperty("hwdec", restore)
      }
      null -> {}
    }
    return true
  }

  private suspend fun applyRenderTier(p: MpvPlayer, glVoActive: Boolean) {
    val wanted = GpuVoPolicy.needsCheapRenderTier(
      glVoActive = glVoActive,
      textureNorm16 = GlCapabilities.textureNorm16
    )
    val transition: Boolean = synchronized(cheapRenderRestore) {
      if (wanted == cheapRenderTierActive) return
      cheapRenderTierActive = wanted
      wanted
    }
    if (transition) {
      val replaced = cheapRenderReplacements { p.getString(it) }
      for (option in replaced.keys) writeProperty(option, GpuVoPolicy.CHEAP_RENDER_OPTIONS.getValue(option))
      synchronized(cheapRenderRestore) { cheapRenderRestore.putAll(replaced) }
      Log.i(TAG, "Cheap render tier (no GL_EXT_texture_norm16): ${replaced.keys.joinToString(",")}")
    } else {
      val restore = synchronized(cheapRenderRestore) { LinkedHashMap(cheapRenderRestore).also { cheapRenderRestore.clear() } }
      for ((option, value) in restore) writeProperty(option, value)
    }
  }

  private suspend fun pendingVideoTrack(p: MpvPlayer): org.json.JSONObject? {
    val tracks = videoTracks(p)
    if (tracks.isEmpty()) return null
    val vid = p.getString("vid")
    val auto = vid == null || vid == "auto"
    val pendingVid = if (auto) p.getString("pending-vid") else null
    if (auto && pendingVid == null && !pendingVidUnavailableLogged) {
      pendingVidUnavailableLogged = true
      Log.w(TAG, "libmpv has no pending-vid property; decode routing assumes the first video track")
    }
    val id = GpuVoPolicy.pendingVideoTrackId(vid, pendingVid, tracks.map { it.optLong("id") })
    PlayerDebugLog.d(TAG) { "Pending video track: vid=$vid pending-vid=$pendingVid -> ${id ?: "none"} of ${tracks.size}" }
    return tracks.firstOrNull { it.optLong("id") == id }
  }

  private suspend fun rebuildVideoOutput(p: MpvPlayer?, block: suspend () -> Unit) {
    val vid = if (p != null && needsParkedRebuild(p)) p.getString("vid")?.toLongOrNull() else null
    if (vid == null) {
      block()
      return
    }
    Log.i(TAG, "Parking video track $vid across the output rebuild (BigOcean AV1)")
    writeProperty("vid", "no")
    try {
      block()
    } finally {
      writeProperty("vid", vid.toString())
      runCommand("seek", "0", "relative", "exact")
    }
  }

  private suspend fun handOffSurfaces(p: MpvPlayer, video: Surface, osd: Surface?) {
    if (appliedGpuVoTarget == null) attachSurfaces(p, video, osd) else rebuildVideoOutput(p) { attachSurfaces(p, video, osd) }
  }

  private suspend fun needsParkedRebuild(p: MpvPlayer): Boolean {
    if (!MediaCodecQuery.bigOceanAv1) return false
    return GpuVoPolicy.needsParkedRebuild(
      codec = p.getString("current-tracks/video/codec"),
      hwdec = p.getString("hwdec"),
      bigOceanAv1 = true
    )
  }

  private fun onVoFormatRejected() {
    setGpuVoRequirement(GpuVoPolicy.REASON_FORMAT_REJECTED, true)
  }

  private fun onDecoderState(hwdecCurrent: String) {
    if (GpuVoPolicy.softwareDecodeNeedsDvReshaping(pendingDvProfile, dvRouting().conversionMode, hwdecCurrent)) {
      Log.i(TAG, "DV P5 decoded in software (hwdec-current=$hwdecCurrent): gpu-next reshaping")
      setGpuVoRequirement(GpuVoPolicy.REASON_DV_RESHAPE, true)
    }
  }

  private fun onShaderState(shaders: String) {
    setGpuVoRequirement(GpuVoPolicy.REASON_SHADERS, shaders.isNotBlank())
  }

  private fun onHdrToneMapState(gamma: String) {
    videoGamma = gamma
    refreshHdrToneMapRequirement()
  }

  private fun refreshHdrToneMapRequirement() {
    synchronized(hdrToneMapLock) {
      val needsToneMap = needsToneMapping(
        gamma = videoGamma,
        displayHdrSupported = displayHdrSupported,
        conversionMode = hdrSdrConversionMode,
        sdkInt = Build.VERSION.SDK_INT
      )
      setGpuVoRequirement(GpuVoPolicy.REASON_TONE_MAP, needsToneMap)
    }
  }

  private suspend fun videoTracks(p: MpvPlayer): List<org.json.JSONObject> {
    val json = p.getString("track-list") ?: return emptyList()
    return try {
      val tracks = org.json.JSONArray(json)
      (0 until tracks.length())
        .map { tracks.getJSONObject(it) }
        .filter { it.optString("type") == "video" }
        .sortedByDescending { it.optBoolean("selected") }
    } catch (e: Exception) {
      Log.w(TAG, "Failed to parse track-list", e)
      emptyList()
    }
  }

  private fun applyVideoRectLayout(force: Boolean = false) {
    if (!usesMediaCodecVo) return
    runOnMain {
      if (disposing || activeGpuVoTarget != null || appliedGpuVoTarget != null) return@runOnMain
      if (force) pendingVideoRectUpdate.set(null)
      val container = surfaceContainer ?: return@runOnMain
      val size = VideoRectPolicy.sizeFor(
        containerWidth = container.width,
        containerHeight = container.height,
        videoWidth = if (videoStretch) container.width else videoDisplayWidth,
        videoHeight = if (videoStretch) container.height else videoDisplayHeight,
        panscan = videoPanscan,
        videoZoomLog2 = videoZoomLog2
      ) ?: return@runOnMain
      val view = surfaceView ?: return@runOnMain
      val osd = osdSurfaceView ?: return@runOnMain
      val lp = view.layoutParams as android.widget.FrameLayout.LayoutParams
      if (lp.width != size.width || lp.height != size.height || lp.gravity != android.view.Gravity.CENTER) {
        lp.width = size.width
        lp.height = size.height
        lp.gravity = android.view.Gravity.CENTER
        view.layoutParams = lp
        return@runOnMain
      }
      if (view.isLayoutRequested || osd.isLayoutRequested) return@runOnMain
      val rect = VideoRectPolicy.rectFor(
        osd.width,
        osd.height,
        view.left - osd.left,
        view.top - osd.top,
        view.right - osd.left,
        view.bottom - osd.top
      ) ?: return@runOnMain
      publishVideoRect(rect)
    }
  }

  private fun publishVideoRect(rect: VideoRectPolicy.Rect) {
    val p = player
    if (p == null && propertyWriterOverride == null) return
    val update = VideoRectUpdate(videoOutputEpoch, rect)
    if (pendingVideoRectUpdate.get() == update) return
    pendingVideoRectUpdate.set(update)
    launchMpvWrite("video rectangle") {
      try {
        videoOutputMutex.withLock {
          ensureActive()
          if (pendingVideoRectUpdate.get() !== update ||
            !isCurrentVideoOutputEpoch(update.epoch) ||
            player !== p ||
            activeGpuVoTarget != null
          ) {
            return@withLock
          }
          writeProperty("vo-mediacodec-video-rect", rect.propertyValue())
        }
      } catch (e: CancellationException) {
        pendingVideoRectUpdate.compareAndSet(update, null)
      } catch (e: Exception) {
        pendingVideoRectUpdate.compareAndSet(update, null)
        Log.w(TAG, "Failed to apply video rectangle to MPV", e)
      }
    }
  }

  private fun resetVideoSurfaceToFullContainer() {
    val view = surfaceView ?: return
    val lp = view.layoutParams as android.widget.FrameLayout.LayoutParams
    if (lp.width == android.widget.FrameLayout.LayoutParams.MATCH_PARENT) return
    lp.width = android.widget.FrameLayout.LayoutParams.MATCH_PARENT
    lp.height = android.widget.FrameLayout.LayoutParams.MATCH_PARENT
    lp.gravity = android.view.Gravity.NO_GRAVITY
    view.layoutParams = lp
  }

  private fun rememberSurfaceSize(width: Int, height: Int) {
    if (width <= 0 || height <= 0) return
    lastKnownSurfaceWidth = width
    lastKnownSurfaceHeight = height
  }

  private fun rememberCurrentSurfaceSize() {
    val sv = surfaceView ?: return
    rememberSurfaceSize(sv.width, sv.height)
  }

  private fun currentCandidateSurface(): Surface? = pendingSurface?.takeIf { it.isValid }

  private fun hasAttachedRealSurface(): Boolean = hasAttachedSurface && !attachedToPlaceholder && (attachedSurface?.isValid == true)

  private fun hasReadyVideoOutput(): Boolean = audioOnly || (videoOutputFailure == null && hasAttachedRealSurface() && !videoOutputRestoring)

  private fun isCurrentVideoOutputEpoch(epoch: Long): Boolean = !disposing && videoOutputFailure == null && epoch == videoOutputEpoch

  private fun isVideoOutputRefreshCurrent(epoch: Long): Boolean {
    if (!isCurrentVideoOutputEpoch(epoch)) return false
    return hasAttachedRealSurface()
  }

  private suspend fun attachSurfaces(p: MpvPlayer, video: Surface, osd: Surface?, renderer: String? = null) {
    val videoGeneration = if (video === placeholderSurface) 0L else videoSurfaceGeneration
    val osdGeneration = osdSurfaceGeneration
    p.attachSurfaces(video, osd, videoGeneration, osdGeneration, renderer)
    currentCoroutineContext().ensureActive()
    attachedVideoGeneration = videoGeneration
    attachedOsdGeneration = osdGeneration
  }

  private fun refreshVideoOutput(reason: String) {
    if (audioOnly || disposing || videoOutputFailure != null) return

    rememberCurrentSurfaceSize()
    val p = player
    val surface = currentCandidateSurface()
    if (p == null) {
      pendingSurface = surface?.takeIf { it.isValid }
      PlayerDebugLog.d(TAG) { "refreshVideoOutput($reason): player not ready yet" }
      return
    }

    if (surface == null || !surface.isValid) {
      videoOutputRestoring = true
      PlayerDebugLog.d(TAG) { "refreshVideoOutput($reason): no valid surface available" }
      return
    }

    val refreshEpoch = videoOutputEpoch
    videoOutputRestoring = true
    flutterOverlayApplied = false
    ensureFlutterOverlayOnTop()
    PlayerDebugLog.d(TAG) { "refreshVideoOutput($reason): scheduling async refresh (epoch=$refreshEpoch)" }
    pendingVideoOutputRefreshJob = launchMpvWrite("video output refresh") {
      try {
        videoOutputMutex.withLock {
          if (!isCurrentVideoOutputEpoch(refreshEpoch)) {
            PlayerDebugLog.d(TAG) { "Skipping stale MPV video output refresh ($reason, epoch=$refreshEpoch)" }
            return@withLock
          }
          if (!surface.isValid) {
            videoOutputRestoring = true
            PlayerDebugLog.d(TAG) { "Skipping MPV video output refresh with invalid surface ($reason, epoch=$refreshEpoch)" }
            return@withLock
          }

          val osd = pendingOsdSurface?.takeIf { usesMediaCodecVo && appliedGpuVoTarget == null && it.isValid }
          val needsAttach = !hasAttachedSurface ||
            attachedSurface !== surface ||
            osd !== attachedOsdSurface ||
            attachedVideoGeneration != videoSurfaceGeneration ||
            attachedOsdGeneration != osdSurfaceGeneration
          val wasAttachedToPlaceholder = attachedToPlaceholder
          val wasPausedForSurfaceLoss = pausedForSurfaceLoss
          if (needsAttach) {
            handOffSurfaces(p, surface, osd)
            attachedOsdSurface = osd
            attachedSurface = surface
            hasAttachedSurface = true
            attachedToPlaceholder = false
            PlayerDebugLog.d(TAG) { "refreshVideoOutput($reason): attached surface" }
          } else {
            PlayerDebugLog.d(TAG) { "refreshVideoOutput($reason): surface already attached, refreshing surface state" }
          }
          syncSurfaceFrameRateVote()

          if (!isVideoOutputRefreshCurrent(refreshEpoch)) {
            PlayerDebugLog.d(TAG) { "Skipping stale MPV video output refresh after attach ($reason, epoch=$refreshEpoch)" }
            return@withLock
          }
          applySurfaceSizeInternal(p, force = true)
          if (!isVideoOutputRefreshCurrent(refreshEpoch)) {
            PlayerDebugLog.d(TAG) { "Skipping stale MPV video output refresh after surface size ($reason, epoch=$refreshEpoch)" }
            return@withLock
          }
          applyVideoRectLayout(force = needsAttach)
          videoOutputRestoring = false
          applyDeferredResumeIfNeeded(p, reason)
          if (wasPausedForSurfaceLoss) {
            pausedForSurfaceLoss = false
            PlayerDebugLog.d(TAG) { "Cleared surface-loss pause after $reason" }
          }
          if (wasAttachedToPlaceholder) {
            PlayerDebugLog.d(TAG) { "Restored MPV real surface after placeholder ($reason)" }
          }
          PlayerDebugLog.d(TAG) { "Video output ready after $reason" }
        }
      } catch (e: CancellationException) {
        PlayerDebugLog.d(TAG) { "Canceled pending MPV video output refresh ($reason, epoch=$refreshEpoch)" }
      } catch (e: Exception) {
        runOnMain { failVideoOutput("refresh ($reason)", e) }
      }
    }
  }

  private fun applySurfaceSize(width: Int, height: Int) {
    val p = player ?: return
    if (disposing || width <= 0 || height <= 0) return
    rememberSurfaceSize(width, height)
    if (!hasReadyVideoOutput()) return
    launchMpvWrite("surface size") {
      try {
        applySurfaceSizeInternal(p)
      } catch (e: Exception) {
        Log.w(TAG, "Failed to apply surface size to MPV", e)
      }
    }
  }

  private suspend fun applySurfaceSizeInternal(p: MpvPlayer, force: Boolean = false) {
    if (disposing) return
    val width = lastKnownSurfaceWidth
    val height = lastKnownSurfaceHeight
    if (width <= 0 || height <= 0) return

    val size = "${width}x$height"
    if (!force && size == lastAppliedSurfaceSize) return
    p.setProperty("android-surface-size", size)
    lastAppliedSurfaceSize = size
    PlayerDebugLog.d(TAG) { "Applied MPV surface size $size${if (force) " (forced)" else ""}" }
  }

  private fun handoffDestroyedSurface(reason: String, videoLost: Boolean) {
    val p = player ?: return
    if (videoOutputFailure != null) return
    if (!videoLost && activeGpuVoTarget != null && appliedGpuVoTarget != null && attachedOsdSurface == null) {
      videoOutputEpoch++
      if (videoOutputRestoring) refreshVideoOutput("osdRetiredDuringRefresh")
      return
    }
    videoOutputRestoring = true
    val epoch = videoOutputEpoch + 1L
    videoOutputEpoch = epoch
    val completed = CountDownLatch(1)
    val failure = AtomicReference<Exception?>()
    launchMpvWrite("surface retirement") {
      try {
        videoOutputMutex.withLock {
          if (!isCurrentVideoOutputEpoch(epoch)) return@withLock
          val target = if (videoLost) placeholderSurface else currentCandidateSurface() ?: placeholderSurface
          check(target != null && target.isValid) { "No valid MPV surface for $reason" }
          val isPlaceholder = target === placeholderSurface
          val pauseAfterRetirement = isPlaceholder && !attachedToPlaceholder
          val osd = if (isPlaceholder) {
            null
          } else {
            pendingOsdSurface?.takeIf {
              usesMediaCodecVo && appliedGpuVoTarget == null && it.isValid
            }
          }
          if (attachedSurface !== target || attachedOsdSurface !== osd) {
            handOffSurfaces(p, target, osd)
          }
          attachedSurface = target
          attachedOsdSurface = osd
          hasAttachedSurface = true
          attachedToPlaceholder = isPlaceholder
          lastAppliedSurfaceSize = null
          completed.countDown()
          if (pauseAfterRetirement) {
            publicPauseWriteMutex.withLock {
              if (!(p.getFlag("pause") ?: cachedPaused)) {
                p.setProperty("pause", true)
                cachedPaused = true
                pausedForSurfaceLoss = true
              }
            }
          }
          syncSurfaceFrameRateVote()
          if (!isCurrentVideoOutputEpoch(epoch)) return@withLock
          videoOutputRestoring = isPlaceholder
          if (!isPlaceholder) {
            applySurfaceSizeInternal(p, force = true)
            if (!isCurrentVideoOutputEpoch(epoch)) return@withLock
            applyDeferredResumeIfNeeded(p, reason)
            pausedForSurfaceLoss = false
          }
          PlayerDebugLog.d(TAG) { "Surface handoff complete ($reason, epoch=$epoch, placeholder=$isPlaceholder)" }
        }
      } catch (error: Exception) {
        failure.set(error)
        runOnMain { failVideoOutput(reason, error) }
      } finally {
        completed.countDown()
      }
    }
    val acknowledged = try {
      completed.await(SURFACE_HANDOFF_TIMEOUT_MS, TimeUnit.MILLISECONDS)
    } catch (error: InterruptedException) {
      Thread.currentThread().interrupt()
      false
    }
    val error = failure.get()
    if (error != null) {
      failVideoOutput(reason, error)
    } else if (!acknowledged) {
      Log.w(TAG, "Surface handoff ($reason) unacknowledged after ${SURFACE_HANDOFF_TIMEOUT_MS}ms; retirement stays queued")
    }
  }

  private fun failVideoOutput(reason: String, error: Exception) {
    if (disposing || videoOutputFailure != null) return
    condemnSession(error)
    videoOutputFailure = error
    videoOutputEpoch += 1L
    videoOutputRestoring = true
    deferredResumeRequested = false
    Log.e(TAG, "MPV video output failed during $reason", error)
    if (!audioOnly) {
      delegate?.onEvent(
        "end-file",
        mapOf("reason" to "error", "message" to "Video output failed", "cause" to "$reason: ${error.message}")
      )
    }
  }

  private fun awaitNativeDisposal() {
    val completed = nativeDisposalComplete ?: return
    try {
      if (!completed.await(SURFACE_HANDOFF_TIMEOUT_MS, TimeUnit.MILLISECONDS)) {
        Log.e(TAG, "Native teardown did not release the destroyed surface within ${SURFACE_HANDOFF_TIMEOUT_MS}ms")
      }
    } catch (error: InterruptedException) {
      Thread.currentThread().interrupt()
      Log.e(TAG, "Interrupted waiting for native surface retirement", error)
    }
  }

  private fun normalizePauseValue(value: String): Boolean? = when (value.lowercase()) {
    "yes", "true", "1" -> true
    "no", "false", "0" -> false
    else -> null
  }

  private fun pauseForAudioFocusLoss() {
    val shouldPause = synchronized(publicPauseIntentLock) {
      (!desiredPaused).also { pausedForAudioFocusLoss = it }
    }
    if (!shouldPause) {
      PlayerDebugLog.d(TAG) { "Skipping audio-focus pause because playback is already desirably paused" }
      return
    }

    launchMpvWrite("audio focus pause") {
      try {
        publicPauseWriteMutex.withLock {
          if (!pausedForAudioFocusLoss || disposing) return@withLock
          writeProperty("pause", "yes")
          cachedPaused = true
        }
      } catch (error: CancellationException) {
        PlayerDebugLog.d(TAG) { "Canceled audio-focus pause" }
      } catch (error: Exception) {
        Log.w(TAG, "Failed to pause on focus loss", error)
      }
    }
  }

  private fun resumeAfterAudioFocusGain(reason: String) {
    val shouldResume = synchronized(publicPauseIntentLock) {
      if (!pausedForAudioFocusLoss) {
        false
      } else {
        pausedForAudioFocusLoss = false
        true
      }
    }
    if (shouldResume) requestAutoResume(reason)
  }

  private fun rollbackFailedPublicPauseIntent(intent: PublicPauseIntent) {
    synchronized(publicPauseIntentLock) {
      if (publicPauseIntentGeneration == intent.generation) {
        resumeBlockedByPublicPause = intent.previousBlocked
        desiredPaused = intent.previousDesiredPaused
      }
    }
  }

  private fun completePublicResumeNoOp(onComplete: ((Result<Unit>) -> Unit)?) {
    runOnMain {
      val completion: Result<Unit> = if (disposing || !isInitialized || !scope.isActive) {
        Result.failure(CancellationException("MPV core unavailable"))
      } else {
        Result.success(Unit)
      }
      onComplete?.invoke(completion)
    }
  }

  private fun requestAutoResume(reason: String) {
    val p = player
    if (p == null && propertyWriterOverride == null) return
    if (disposing) return

    val intentGeneration = synchronized(publicPauseIntentLock) {
      if (resumeBlockedByPublicPause) {
        deferredResumeRequested = false
        PlayerDebugLog.d(TAG) { "Skipping auto-resume after $reason because playback is explicitly paused" }
        return
      }

      if (!hasReadyVideoOutput()) {
        deferredResumeRequested = true
        PlayerDebugLog.d(TAG) { "Deferring auto-resume after $reason until video output is ready" }
        return
      }
      publicPauseIntentGeneration
    }

    launchMpvWrite("auto resume") {
      try {
        publicPauseWriteMutex.withLock {
          val shouldResume = synchronized(publicPauseIntentLock) {
            !pausedForAudioFocusLoss &&
              !resumeBlockedByPublicPause &&
              publicPauseIntentGeneration == intentGeneration
          }
          if (!shouldResume) {
            PlayerDebugLog.d(TAG) { "Skipping stale auto-resume after $reason" }
            return@withLock
          }
          val isPaused = p?.getFlag("pause") ?: cachedPaused
          if (isPaused) {
            PlayerDebugLog.d(TAG) { "Auto-resuming playback after $reason" }
            if (p != null) {
              p.setProperty("pause", false)
            } else {
              writeProperty("pause", "no")
            }
            cachedPaused = false
          } else {
            PlayerDebugLog.d(TAG) { "Skipping auto-resume after $reason because playback is already running" }
          }
        }
      } catch (e: Exception) {
        Log.w(TAG, "Failed to resume after $reason", e)
      }
    }
  }

  private suspend fun applyDeferredResumeIfNeeded(p: MpvPlayer, reason: String) {
    publicPauseWriteMutex.withLock {
      val shouldResume = synchronized(publicPauseIntentLock) {
        if (!deferredResumeRequested) {
          false
        } else if (pausedForAudioFocusLoss) {
          PlayerDebugLog.d(TAG) { "Keeping deferred auto-resume pending after $reason until audio focus returns" }
          false
        } else if (resumeBlockedByPublicPause) {
          deferredResumeRequested = false
          PlayerDebugLog.d(TAG) { "Dropping deferred auto-resume after $reason because playback is explicitly paused" }
          false
        } else {
          deferredResumeRequested = false
          true
        }
      }
      if (!shouldResume) return@withLock
      if (p.getFlag("pause") == true) {
        PlayerDebugLog.d(TAG) { "Applying deferred auto-resume after $reason" }
        p.setProperty("pause", false)
        cachedPaused = false
      } else {
        PlayerDebugLog.d(TAG) { "Skipping deferred auto-resume after $reason because playback is already running" }
      }
    }
  }

  private suspend fun writeProperty(name: String, value: String) {
    currentCoroutineContext().ensureActive()
    val writer = propertyWriterOverride
    if (writer != null) {
      writer(name, value)
    } else {
      val currentPlayer = player ?: throw CancellationException("MPV player unavailable")
      currentPlayer.setProperty(name, value)
    }
  }

  private suspend fun runCommand(vararg args: String) {
    currentCoroutineContext().ensureActive()
    val runner = commandRunnerOverride
    if (runner != null) {
      runner(arrayOf(*args))
    } else {
      val currentPlayer = player ?: throw CancellationException("MPV player unavailable")
      currentPlayer.command(*args)
    }
  }

  internal var propertyReaderOverride: (suspend (String) -> String?)? = null

  private suspend fun readProperty(name: String): String? {
    if (!isInitialized || disposing || nativeFailure.get() != null) return null
    val reader = propertyReaderOverride
    return try {
      if (reader != null) reader(name) else player?.getString(name)
    } catch (e: Exception) {
      null
    }
  }

  fun setPauseIntentForLoad(paused: Boolean) {
    if (!isInitialized || disposing || !scope.isActive) return

    synchronized(publicPauseIntentLock) {
      publicPauseIntentGeneration += 1L
      desiredPaused = paused
      resumeBlockedByPublicPause = paused
      if (paused) {
        cachedPaused = true
        pausedForSurfaceLoss = false
        pausedForAudioFocusLoss = false
        deferredResumeRequested = false
      } else if (!pausedForSurfaceLoss && !pausedForAudioFocusLoss && !deferredResumeRequested) {
        cachedPaused = false
      }
    }
    PlayerDebugLog.d(TAG) { "Load pause intent updated: paused=$paused" }
  }

  private fun applyDvConversionMode(value: String, onComplete: ((Result<Unit>) -> Unit)?) {
    val mode = value.trim().lowercase()
    if (mode !in GpuVoPolicy.DV_CONVERSION_MODES) {
      onComplete?.invoke(Result.failure(IllegalArgumentException("Invalid DV conversion mode: $value")))
      return
    }
    currentDvConversionMode = mode
    reapplyDvDecoderOptions("DV conversion mode '$value'", onComplete)
  }

  private fun applyDvOutput(value: String, onComplete: ((Result<Unit>) -> Unit)?) {
    dvOutputAllowed = when (value.trim().lowercase()) {
      "yes" -> true
      "no" -> false
      else -> {
        onComplete?.invoke(Result.failure(IllegalArgumentException("Invalid Dolby Vision output: $value")))
        return
      }
    }
    reapplyDvDecoderOptions("Dolby Vision output '$value'", onComplete)
  }

  private fun reapplyDvDecoderOptions(change: String, onComplete: ((Result<Unit>) -> Unit)?) {
    submitMpvOperation(writeOperations, "DV conversion", { onComplete?.invoke(it) }) {
      val profile = pendingDvProfile
      val routing = dvRouting()
      val p5Decoder = GpuVoPolicy.nativeDvDecoder(dvDecoderCandidates, 5)
      val options = GpuVoPolicy.dvDecoderOptions(
        routing.conversionMode,
        routing.displaySupportsDv,
        profile,
        nativeP5Decoder = p5Decoder != null
      )
      Log.i(
        TAG,
        "$change (displayDV=$displayDvSupported dvOutput=${if (dvOutputAllowed) "yes" else "no"} profile=$profile " +
          "p5Decoder=${p5Decoder ?: "none"}) -> dolby_vision=${if (options.dolbyVision) 1 else 0} dv_p7_mode=${options.p7Mode}"
      )
      writeDvDecoderOptions(options)
    }
  }

  private fun applyHdrSdrConversion(value: String, onComplete: ((Result<Unit>) -> Unit)?) {
    val mode = value.trim().lowercase()
    if (mode !in GpuVoPolicy.HDR_SDR_CONVERSION_MODES) {
      onComplete?.invoke(Result.failure(IllegalArgumentException("Invalid HDR-to-SDR conversion mode: $value")))
      return
    }
    hdrSdrConversionMode = mode
    emitLog("info", "video-route", "HDR-to-SDR conversion: $mode (displayHDR=$displayHdrSupported sdk=${Build.VERSION.SDK_INT})")
    refreshHdrToneMapRequirement()
    onComplete?.invoke(Result.success(Unit))
  }

  private fun applyContentColorTransfer(value: String, onComplete: ((Result<Unit>) -> Unit)?) {
    val transfer = value.trim().lowercase()
    if (hdrSurfaceDecided) {
      onComplete?.invoke(Result.success(Unit))
      return
    }
    hdrSurfaceDecided = true
    val wants = wantsHdrSurface(transfer)
    val displayHdr = wants && displayHdrSupported
    hdrDisplayActive = displayHdr
    val outputFormat = if (wants) EglHdrCaps.pqOutputFormat() else null
    if (!wants || !displayHdr || outputFormat == null) {
      if (wants) {
        Log.i(TAG, "HDR GL surface unavailable (transfer=$transfer displayHdr=$displayHdr eglFormat=$outputFormat)")
      }
      onComplete?.invoke(Result.success(Unit))
      return
    }
    Log.i(TAG, "HDR GL surface engaged: BT.2020 PQ / $outputFormat for transfer=$transfer")
    submitMpvOperation<Unit>(writeOperations, "HDR surface", { onComplete?.invoke(it) }) {
      try {
        writeProperty("android-surface-colorspace", "bt2020-pq")
        writeProperty("egl-output-format", outputFormat)
        writeProperty("target-trc", "pq")
        writeProperty("target-prim", "bt.2020")
      } catch (e: MpvException) {
        Log.w(TAG, "HDR GL surface not applied: ${e.message}")
      }
    }
  }

  fun setLogLevel(level: String, onComplete: (Result<Unit>) -> Unit) {
    if (!isInitialized || disposing || !scope.isActive) {
      onComplete(Result.failure(CancellationException("MPV core unavailable")))
      return
    }
    submitMpvOperation(writeOperations, "log level", onComplete) {
      val p = player ?: throw CancellationException("MPV player unavailable")
      p.setLogLevel(level)
    }
  }

  fun setProperty(name: String, value: String, onComplete: ((Result<Unit>) -> Unit)? = null) {
    if (!isInitialized || disposing || !scope.isActive) {
      onComplete?.invoke(Result.failure(CancellationException("MPV core unavailable")))
      return
    }

    nativeFailure.get()?.let {
      onComplete?.invoke(Result.failure(it))
      return
    }

    if (name == "dv-conversion-mode") {
      applyDvConversionMode(value, onComplete)
      return
    }

    if (name == "dolby-vision-output") {
      applyDvOutput(value, onComplete)
      return
    }

    if (name == "hdr-sdr-conversion") {
      applyHdrSdrConversion(value, onComplete)
      return
    }

    if (name == "content-color-transfer") {
      applyContentColorTransfer(value, onComplete)
      return
    }

    if (name == "vd-lavc-o") {
      submitMpvOperation(writeOperations, "decoder options", { onComplete?.invoke(it) }) {
        decoderOptions.setUser(value)
        writeProperty("vd-lavc-o", decoderOptions.compose())
      }
      return
    }

    if (name == "hwdec-mediacodec-operating-rate" || name == "framedrop") {
      submitMpvOperation(writeOperations, "pinned $name", { onComplete?.invoke(it) }) {
        writeProperty(name, value)
        Log.i(TAG, "$name pinned by the user's config: $value")
        if (name == "framedrop") userFramedrop = true else operatingRate.pin()
      }
      return
    }

    if (name == "panscan" || name == "video-zoom") {
      val parsed = value.toFloatOrNull()
      if (parsed != null) {
        if (name == "panscan") videoPanscan = parsed else videoZoomLog2 = parsed
        applyVideoRectLayout()
      }
    }

    if (name == "video-aspect-override") {
      val stretch = (value.toFloatOrNull() ?: -1f) > 0f
      if (stretch != videoStretch) {
        videoStretch = stretch
        applyVideoRectLayout(force = true)
      }
    }

    if (name == "hwdec" && hwdecHeld) {
      parkedHwdec.set(value)
      onComplete?.invoke(Result.success(Unit))
      return
    }

    val paused = if (name == "pause") normalizePauseValue(value) else null
    if (paused == false) {
      videoOutputFailure?.let { error ->
        runOnMain { onComplete?.invoke(Result.failure(error)) }
        return
      }
    }
    val pauseIntent = paused?.let {
      synchronized(publicPauseIntentLock) {
        PublicPauseIntent(
          generation = ++publicPauseIntentGeneration,
          previousBlocked = resumeBlockedByPublicPause,
          previousDesiredPaused = desiredPaused
        ).also {
          resumeBlockedByPublicPause = paused
          desiredPaused = paused
        }
      }
    }

    if (paused == false && pauseIntent != null) {
      val shouldReclaimAudioFocus = synchronized(publicPauseIntentLock) {
        publicPauseIntentGeneration == pauseIntent.generation && pausedForAudioFocusLoss
      }
      if (shouldReclaimAudioFocus) {
        val focusGranted = audioFocusManager?.requestAudioFocus() == true
        if (!focusGranted) {
          Log.w(TAG, "Audio focus request denied; keeping public resume pending")
          completePublicResumeNoOp(onComplete)
          return
        }

        synchronized(publicPauseIntentLock) {
          if (publicPauseIntentGeneration == pauseIntent.generation && pausedForAudioFocusLoss) {
            pausedForAudioFocusLoss = false
          }
        }
      }
    }

    if (paused == false && pauseIntent != null && !hasReadyVideoOutput()) {
      runOnMain {
        if (!isInitialized || disposing || !scope.isActive) {
          onComplete?.invoke(Result.failure(CancellationException("MPV core unavailable")))
          return@runOnMain
        }
        var deferredForSurface = false
        val interruptedAgain = synchronized(publicPauseIntentLock) {
          if (publicPauseIntentGeneration != pauseIntent.generation) {
            false
          } else if (pausedForAudioFocusLoss) {
            true
          } else {
            deferredResumeRequested = true
            deferredForSurface = true
            false
          }
        }
        if (interruptedAgain) {
          PlayerDebugLog.d(TAG) { "Public resume deferred by a newer audio-focus loss" }
          onComplete?.invoke(Result.success(Unit))
        } else {
          if (deferredForSurface) {
            PlayerDebugLog.d(TAG) { "Deferring public resume until video output is ready" }
          }
          onComplete?.invoke(Result.success(Unit))
        }
      }
      return
    }

    var interruptedBeforeWrite = false
    submitMpvOperation(writeOperations, "property write", { outcome ->
      if (outcome.isFailure && pauseIntent != null) rollbackFailedPublicPauseIntent(pauseIntent)
      val completion = if (disposing || !isInitialized) {
        Result.failure(CancellationException("MPV core unavailable"))
      } else {
        outcome
      }
      val isCurrent = pauseIntent == null ||
        synchronized(publicPauseIntentLock) { publicPauseIntentGeneration == pauseIntent.generation }
      if (isCurrent && completion.isSuccess && !interruptedBeforeWrite && paused != null) {
        cachedPaused = paused
        pausedForSurfaceLoss = false
        deferredResumeRequested = false
        PlayerDebugLog.d(TAG) { "Public pause state updated: paused=$paused" }
      }
      onComplete?.invoke(completion)
    }) {
      if (pauseIntent == null) {
        writeProperty(name, value)
      } else {
        publicPauseWriteMutex.withLock {
          val shouldWrite = synchronized(publicPauseIntentLock) {
            val isCurrent = publicPauseIntentGeneration == pauseIntent.generation
            if (isCurrent && paused == false && pausedForAudioFocusLoss) {
              interruptedBeforeWrite = true
              false
            } else {
              isCurrent
            }
          }
          if (shouldWrite) writeProperty(name, value)
        }
      }
    }
  }

  fun getProperty(name: String): String? {
    if (Looper.myLooper() == Looper.getMainLooper()) {
      Log.w(TAG, "Refusing synchronous getProperty($name) on the main thread")
      return null
    }
    return runBlocking(Dispatchers.IO) { readProperty(name) }
  }

  fun getPropertyAsync(name: String, onResult: (String?) -> Unit) {
    if (!isInitialized || disposing) {
      onResult(null)
      return
    }

    submitMpvOperation(readOperations, "property read", { outcome ->
      onResult(if (!disposing && isInitialized) outcome.getOrNull() else null)
    }) { readProperty(name) }
  }

  fun getStatsAsync(onResult: (Map<String, Any?>) -> Unit) {
    val unavailable = mapOf<String, Any?>("playerType" to "mpv")
    if (!isInitialized || disposing || !scope.isActive) {
      onResult(unavailable)
      return
    }
    scope.launch(start = CoroutineStart.UNDISPATCHED) {
      val stats = try {
        withContext(Dispatchers.IO) { withTimeoutOrNull(STATS_SWEEP_TIMEOUT_MS) { readStats() } }
      } catch (_: CancellationException) {
        null
      }
      withContext(NonCancellable) {
        onResult(if (!disposing && isInitialized) stats ?: unavailable else unavailable)
      }
    }
  }

  fun getStats(): Map<String, Any?> {
    if (Looper.myLooper() == Looper.getMainLooper()) {
      Log.w(TAG, "Refusing synchronous getStats() on the main thread")
      return mapOf("playerType" to "mpv")
    }
    return runBlocking(Dispatchers.IO) { readStats() }
  }

  private suspend fun readStats(): Map<String, Any?> {
    val hasVideo = readProperty("video-params/w") != null

    val stats = mutableMapOf<String, Any?>(
      "playerType" to "mpv",
      "video-codec" to readProperty("video-codec"),
      "video-params/w" to readProperty("video-params/w"),
      "video-params/h" to readProperty("video-params/h"),
      "videoWidth" to readProperty("dwidth"),
      "videoHeight" to readProperty("dheight"),
      "container-fps" to readProperty("container-fps"),
      "estimated-vf-fps" to readProperty("estimated-vf-fps"),
      "deinterlace-active" to readProperty("deinterlace-active"),
      "ivtc-active" to readProperty("ivtc-active"),
      "video-bitrate" to readProperty("video-bitrate"),
      "hwdec-current" to readProperty("hwdec-current"),
      "audio-codec-name" to readProperty("audio-codec-name"),
      "audio-params/samplerate" to readProperty("audio-params/samplerate"),
      "audio-params/hr-channels" to readProperty("audio-params/hr-channels"),
      "audio-params/format" to readProperty("audio-params/format"),
      "audio-out-params/hr-channels" to readProperty("audio-out-params/hr-channels"),
      "current-tracks/audio/codec-profile" to readProperty("current-tracks/audio/codec-profile"),
      "current-tracks/audio/demux-samplerate" to readProperty("current-tracks/audio/demux-samplerate"),
      "current-tracks/audio/demux-channel-count" to readProperty("current-tracks/audio/demux-channel-count"),
      "audio-bitrate" to readProperty("audio-bitrate"),
      "total-avsync-change" to readProperty("total-avsync-change"),
      "demuxer-cache-state" to readProperty("demuxer-cache-state"),
      "demuxer-max-bytes" to readProperty("demuxer-max-bytes"),
      "demuxer-max-back-bytes" to readProperty("demuxer-max-back-bytes"),
      "cache-speed" to readProperty("cache-speed"),
      "frame-drop-count" to readProperty("frame-drop-count"),
      "decoder-frame-drop-count" to readProperty("decoder-frame-drop-count"),
      "demuxer-cache-duration" to readProperty("demuxer-cache-duration")
    )

    if (hasVideo) {
      stats["display-fps"] = readProperty("display-fps")
      stats["video-params/pixelformat"] = readProperty("video-params/pixelformat")
      stats["video-params/hw-pixelformat"] = readProperty("video-params/hw-pixelformat")
      stats["video-params/colormatrix"] = readProperty("video-params/colormatrix")
      stats["video-params/primaries"] = readProperty("video-params/primaries")
      stats["video-params/gamma"] = readProperty("video-params/gamma")
      stats["video-params/max-luma"] = readProperty("video-params/max-luma")
      stats["video-params/min-luma"] = readProperty("video-params/min-luma")
      stats["video-params/max-cll"] = readProperty("video-params/max-cll")
      stats["video-params/max-fall"] = readProperty("video-params/max-fall")
      stats["video-params/aspect-name"] = readProperty("video-params/aspect-name")
      stats["video-params/rotate"] = readProperty("video-params/rotate")
      val dvProfile = readProperty("current-tracks/video/dolby-vision-profile")?.toIntOrNull()
      if (dvProfile != null) {
        stats["dvSourceProfile"] = dvProfile
        stats["dvRoute"] = GpuVoPolicy.dvRoute(
          doviProfile = dvProfile,
          decoderOptions = readProperty("vd-lavc-o"),
          candidates = dvDecoderCandidates,
          hwdecCurrent = stats["hwdec-current"] as String?,
          currentVo = readProperty("current-vo")
        )?.id
      }
    }

    return stats
  }

  fun observeProperty(name: String, format: String, onComplete: (Result<Unit>) -> Unit) {
    val p = player
    if (!isInitialized || disposing || p == null) {
      onComplete(Result.failure(CancellationException("MPV core unavailable")))
      return
    }
    val fmt = when (format) {
      "double" -> PropertyFormat.Double
      "flag" -> PropertyFormat.Flag
      "string" -> PropertyFormat.String
      else -> PropertyFormat.None
    }
    submitMpvOperation(readOperations, "property observation", onComplete) { p.observeProperty(name, fmt) }
  }

  fun command(args: Array<String>, onComplete: ((Boolean) -> Unit)? = null) {
    commandForSource(args) { onComplete?.invoke(it.isSuccess) }
  }

  fun commandForSource(args: Array<String>, onComplete: (Result<Long?>) -> Unit) {
    if (!isInitialized || disposing || args.isEmpty() || !scope.isActive) {
      onComplete(Result.failure(IllegalStateException("MPV player unavailable")))
      return
    }
    submitMpvOperation(writeOperations, "command", onComplete) {
      val runner = commandRunnerOverride
      if (runner != null) {
        runner(args)
      } else {
        val p = player ?: throw IllegalStateException("MPV player unavailable")
        p.command(*args)
      }
    }
  }

  override fun setVisible(visible: Boolean) {
    if (audioOnly || disposing) return
    runOnMain {
      if (disposing) return@runOnMain
      surfaceContainer?.visibility = if (visible) View.VISIBLE else View.INVISIBLE
      if (visible) {
        flutterOverlayApplied = false
        ensureFlutterOverlayOnTop()
        rememberCurrentSurfaceSize()
        val surface = currentCandidateSurface()
        if (surface != null) {
          pendingSurface = surface
          refreshVideoOutput("setVisible")
        } else {
          val sv = surfaceView
          if (sv != null) {
            applySurfaceSize(sv.width, sv.height)
          }
        }
      }
      PlayerDebugLog.d(TAG) { "setVisible($visible)" }
    }
  }

  override fun onPipModeChanged(isInPipMode: Boolean) {
  }

  override fun updateFrame() {
    if (audioOnly || disposing) return
    runOnMain {
      if (disposing) return@runOnMain
      flutterOverlayApplied = false
      ensureFlutterOverlayOnTop()
      rememberCurrentSurfaceSize()
      val p = player
      if (p == null) {
        PlayerDebugLog.d(TAG) { "updateFrame(): skipping Android MPV surface refresh because player is not ready" }
        return@runOnMain
      }
      if (!hasReadyVideoOutput()) {
        val surface = currentCandidateSurface()
        if (surface != null) {
          pendingSurface = surface
          refreshVideoOutput("updateFrame")
        } else {
          PlayerDebugLog.d(TAG) { "updateFrame(): skipping Android MPV surface refresh because no surface is attached" }
        }
        return@runOnMain
      }
      launchMpvWrite("surface frame") {
        try {
          applySurfaceSizeInternal(p, force = true)
        } catch (e: Exception) {
          Log.w(TAG, "Failed to update Android MPV surface frame", e)
        }
      }
    }
  }


  override fun setVideoFrameRate(
    fps: Float,
    videoDurationMs: Long,
    extraDelayMs: Long,
    videoWidth: Int,
    videoHeight: Int,
    matchResolution: Boolean,
    onComplete: (switched: Boolean) -> Unit
  ) {
    val mgr = frameRateManager
    if (mgr == null) {
      onComplete(false)
      return
    }
    mgr.setVideoFrameRate(fps, videoDurationMs, extraDelayMs, videoWidth, videoHeight, matchResolution) { switched ->
      updateDisplayFpsOverride("frame rate switch, switched=$switched") {
        onComplete(switched)
      }
    }
  }

  override fun clearVideoFrameRate() {
    frameRateManager?.clearVideoFrameRate(hdrActive = hdrDisplayActive)
  }

  fun holdVideoDecoder(token: Long, onPreloaded: (Map<String, Any?>?) -> Unit) {
    if (audioOnly || disposing) {
      onPreloaded(null)
      return
    }
    decoderHold.arm(token) { format -> runOnMain { onPreloaded(format) } }
  }

  fun releaseVideoDecoderHold(token: Long) {
    decoderHold.release(token)
  }

  private suspend fun holdDecoderForDisplay(hold: DecoderHold.Hold, track: org.json.JSONObject?) {
    if (track == null || disposing) return
    val fps = track.optDouble("demux-fps").takeIf { it.isFinite() && it > 0.0 }
    val width = track.optInt("demux-w")
    val height = track.optInt("demux-h")
    hold.answer(mapOf("fps" to fps, "width" to width, "height" to height))
    val started = SystemClock.elapsedRealtime()
    val released = withTimeoutOrNull(DECODER_HOLD_TIMEOUT_MS) { hold.released.await() } != null
    val heldMs = SystemClock.elapsedRealtime() - started
    emitLog(
      "info",
      "framerate",
      if (released) {
        "video decoder held ${heldMs}ms for the display (fps=$fps, ${width}x$height)"
      } else {
        "display not ready after ${heldMs}ms; opening the video decoder"
      }
    )
  }


  private val pendingDisposalCallbacks = mutableListOf<() -> Unit>()
  private var disposalSettled = false

  private fun settleDisposal(onComplete: (() -> Unit)?) {
    val queued = synchronized(pendingDisposalCallbacks) {
      disposalSettled = true
      val copy = pendingDisposalCallbacks.toList()
      pendingDisposalCallbacks.clear()
      copy
    }
    onComplete?.invoke()
    queued.forEach { it.invoke() }
  }

  fun dispose(preserveDisplayMode: Boolean = false, onComplete: (() -> Unit)? = null) {
    if (disposing) {
      val alreadySettled = synchronized(pendingDisposalCallbacks) {
        if (disposalSettled || onComplete == null) {
          true
        } else {
          pendingDisposalCallbacks += onComplete
          false
        }
      }
      if (alreadySettled) onComplete?.invoke()
      return
    }
    disposing = true
    check(Looper.myLooper() == Looper.getMainLooper())
    PlayerDebugLog.d(TAG) { "Disposing" }
    synchronized(pendingDisposalCallbacks) { disposalSettled = false }

    val disposalComplete = CountDownLatch(1)
    nativeDisposalComplete = disposalComplete

    handler.removeCallbacksAndMessages(null)

    frameRateManager?.let { manager ->
      if (preserveDisplayMode) manager.releasePending() else manager.clearVideoFrameRate(hdrActive = hdrDisplayActive)
    }
    frameRateManager = null
    audioFocusManager?.release()
    audioFocusManager = null
    unregisterDisplayListener()
    frameRateVote.onStopped()
    frameRateVote.onSurfaceChanged(null)
    decoderHold.close()

    scope.cancel()
    pendingVideoOutputRefreshJob?.cancel()
    pendingVideoOutputRefreshJob = null
    demuxerRestoreJob?.cancel()
    demuxerRestoreJob = null
    writeOperations.close()
    readOperations.close()

    val p = synchronized(nativeOwnershipLock) { player }
    if (p != null) {
      hasAttachedSurface = false
      attachedSurface = null
      pausedForSurfaceLoss = false
      attachedToPlaceholder = false
      videoOutputRestoring = false
      lastAppliedSurfaceSize = null
      videoOutputEpoch += 1L
    }

    val sv = surfaceView
    val osdSv = osdSurfaceView
    val container = surfaceContainer
    val contentView = if (audioOnly) null else activity.findViewById<ViewGroup>(android.R.id.content)
    val retiringPlaceholder = placeholder

    surfaceContainer = null
    surfaceView = null
    osdSurfaceView = null
    pendingOsdSurface = null
    attachedOsdSurface = null
    pendingVideoRectUpdate.set(null)

    overlayLayoutListener?.let { listener ->
      contentView?.viewTreeObserver?.removeOnGlobalLayoutListener(listener)
    }
    overlayLayoutListener = null

    pendingSurface = null
    placeholderSurface = null
    placeholder = null
    pausedForSurfaceLoss = false
    pausedForAudioFocusLoss = false
    attachedToPlaceholder = false
    videoOutputRestoring = false
    deferredResumeRequested = false
    synchronized(publicPauseIntentLock) {
      publicPauseIntentGeneration += 1L
      resumeBlockedByPublicPause = false
      desiredPaused = true
    }
    videoOutputEpoch = 0L
    isInitialized = false

    if (p != null) {
      Thread {
        try {
          p.close()
        } catch (e: Exception) {
          Log.w(TAG, "MPV close failed", e)
          Handler(Looper.getMainLooper()).post { settleDisposal(onComplete) }
          return@Thread
        } finally {
          disposalComplete.countDown()
        }
        retiringPlaceholder?.close()
        player = null
        PlayerDebugLog.d(TAG) { "Disposed (native)" }
        Handler(Looper.getMainLooper()).post {
          sv?.holder?.removeCallback(this)
          osdSv?.holder?.removeCallback(osdSurfaceCallback)
          if (container?.parent != null) {
            contentView?.removeView(container)
          }
          settleDisposal(onComplete)
        }
      }.start()
    } else {
      disposalComplete.countDown()
      retiringPlaceholder?.close()
      Handler(Looper.getMainLooper()).postAtFrontOfQueue {
        sv?.holder?.removeCallback(this)
        osdSv?.holder?.removeCallback(osdSurfaceCallback)
        if (container?.parent != null) {
          contentView?.removeView(container)
        }
      }
      settleDisposal(onComplete)
    }
  }
}
