package com.vyse.vyse_tv

import android.app.ActivityManager
import android.app.AppOpsManager
import android.content.ActivityNotFoundException
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.hardware.input.InputManager
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.os.SystemClock
import android.provider.OpenableColumns
import android.util.Log
import android.speech.RecognizerIntent
import android.util.Rational
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import androidx.annotation.RequiresApi
import com.vyse.player.DeferredSurfaceTextureListener
import com.vyse.player.ExternalPlayerChannel
import com.vyse.player.FlutterRenderer
import com.vyse.player.FlutterRendererPolicy
import com.vyse.player.RendererChoice
import com.vyse.player.TvDetection
import com.vyse.player.exoplayer.DoviBridge
import com.vyse.player.exoplayer.ExoPlayerPlugin
import com.vyse.player.exoplayer.VideoDecodeCheck
import com.vyse.player.mpv.MpvAudioPlayerPlugin
import com.vyse.player.mpv.MpvPlayerPlugin
import com.vyse.player.shared.DeviceQuirks
import com.vyse.vyse_tv.nowplaying.NowPlayingBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel
import androidx.core.content.FileProvider
import java.io.File
import kotlin.math.abs

class MainActivity : FlutterActivity() {
  private val pipChannelName = "vyse/pip"

  private var flutterTextureView: FlutterTextureView? = null
  private var flutterSurfaceReconnectPending = false
  private var activityStarted = false

  private val externalPlayerChannel = ExternalPlayerChannel(this)

  private var autoPipReady = false
  private var autoPipWidth = 16
  private var autoPipHeight = 9

  private var pendingVoice: MethodChannel.Result? = null
  private var pendingFile: MethodChannel.Result? = null
  private var pendingFileIsBook = false

  private fun speechIntent(prompt: String?): Intent =
    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
      .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
      .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
      .apply { if (!prompt.isNullOrBlank()) putExtra(RecognizerIntent.EXTRA_PROMPT, prompt) }

  private var nativeTextInputFocused = false
  private var imeLeakRestartBudget = 0
  private var lastImeLeakRestartUptime = 0L

  private var deepLinkChannel: MethodChannel? = null
  private var pendingDeepLink: String? = null

  private fun extractDeepLink(intent: Intent?): String? {
    if (intent?.action != Intent.ACTION_VIEW) return null
    val uri = intent.data ?: return null
    val scheme = uri.scheme?.lowercase() ?: return null
    return if (scheme == "vysetv") uri.toString() else null
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    alive++
    super.onCreate(savedInstanceState)
    extractDeepLink(intent)?.let { pendingDeepLink = it }
    if (TvDetection.isTv(this)) installTextEditorProxy()
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    val link = extractDeepLink(intent) ?: return
    val ch = deepLinkChannel
    if (ch != null) {
      ch.invokeMethod("onLink", link)
    } else {
      pendingDeepLink = link
    }
  }

  override fun provideFlutterEngine(context: Context): FlutterEngine? {
    if (TvDetection.isTv(this)) return null
    FlutterEngineCache.getInstance().get(KEPT_ENGINE)?.let { return it }
    @Suppress("DEPRECATION")
    val engine = FlutterEngine(applicationContext, flutterShellArgs.toArray(), true, shouldRestoreAndSaveState())
    FlutterEngineCache.getInstance().put(KEPT_ENGINE, engine)
    return engine
  }

  override fun shouldDestroyEngineWithHost(): Boolean {
    if (TvDetection.isTv(this)) return super.shouldDestroyEngineWithHost()
    if (FlutterEngineCache.getInstance().get(KEPT_ENGINE) == null) return super.shouldDestroyEngineWithHost()
    if (isChangingConfigurations || NowPlayingBridge.active) return false
    FlutterEngineCache.getInstance().remove(KEPT_ENGINE)
    return true
  }

  @Suppress("DEPRECATION")
  override fun getFlutterShellArgs(): FlutterShellArgs {
    val args = super.getFlutterShellArgs()
    val automatic = FlutterRendererPolicy.select(
      isEWaste = DeviceQuirks.isEWaste,
      manufacturer = Build.MANUFACTURER,
      isAndroidTv = TvDetection.isTv(this),
      sdkInt = Build.VERSION.SDK_INT,
      supportsVulkan11 = packageManager.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_VERSION, 0x401000),
      is64Bit = Process.is64Bit()
    )
    val renderer = if (TvDetection.isTv(this)) RendererChoice.resolve(this, automatic) else automatic
    rendererInUse = renderer
    rendererAutomatic = automatic
    renderer.shellArgument?.let { args.add(it) }
    val lowRam = isLowRamClass()
    args.add("--old-gen-heap-size=${if (lowRam) 256 else defaultOldGenHeapSizeMegabytes()}")
    Log.i(TAG, "Renderer ${renderer.diagnosticName} (automatic: ${automatic.diagnosticName}), little memory: $lowRam")
    return args
  }

  private var rendererInUse: FlutterRenderer? = null
  private var rendererAutomatic: FlutterRenderer? = null

  private fun memoryInfo(): Pair<ActivityManager, ActivityManager.MemoryInfo> {
    val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
    val info = ActivityManager.MemoryInfo()
    activityManager.getMemoryInfo(info)
    return activityManager to info
  }

  private fun isLowRamClass(): Boolean {
    val (activityManager, info) = memoryInfo()
    return !Process.is64Bit() || activityManager.isLowRamDevice || info.totalMem <= LOW_MEM_THRESHOLD_BYTES
  }

  private fun defaultOldGenHeapSizeMegabytes(): Int = (memoryInfo().second.totalMem / 1e6 / 2).toInt()

  private inner class TextEditorProxyView(context: Context, private val flutterView: View) : View(context) {
    init {
      isFocusable = true
      isFocusableInTouchMode = true
      importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    override fun onCheckIsTextEditor(): Boolean = nativeTextInputFocused

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? = flutterView.onCreateInputConnection(outAttrs)

    override fun checkInputConnectionProxy(view: View): Boolean = view === flutterView
  }

  private fun installTextEditorProxy() {
    val flutterView = findViewById<View>(FLUTTER_VIEW_ID) as? ViewGroup ?: return
    flutterView.descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
    val proxy = TextEditorProxyView(this, flutterView)
    flutterView.addView(proxy, FrameLayout.LayoutParams(1, 1))
    if (flutterView.isFocused) proxy.requestFocus()
  }

  private fun isImeVisible(): Boolean {
    val insets = window.decorView.rootWindowInsets ?: return false
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
      return insets.isVisible(WindowInsets.Type.ime())
    }
    @Suppress("DEPRECATION")
    return insets.systemWindowInsetBottom > 0
  }

  private fun consumeLeakedImeNavigationKey(event: KeyEvent): Boolean {
    if (!nativeTextInputFocused || imeLeakRestartBudget <= 0) return false
    when (event.keyCode) {
      KeyEvent.KEYCODE_DPAD_UP,
      KeyEvent.KEYCODE_DPAD_DOWN,
      KeyEvent.KEYCODE_DPAD_LEFT,
      KeyEvent.KEYCODE_DPAD_RIGHT,
      KeyEvent.KEYCODE_DPAD_CENTER -> Unit
      else -> return false
    }
    if (!isImeVisible()) return false
    if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
      val now = SystemClock.uptimeMillis()
      if (now - lastImeLeakRestartUptime >= IME_LEAK_RESTART_MIN_INTERVAL_MS) {
        lastImeLeakRestartUptime = now
        imeLeakRestartBudget--
        findViewById<View>(FLUTTER_VIEW_ID)?.let { view ->
          (getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).restartInput(view)
        }
      }
    }
    return true
  }

  override fun dispatchKeyEvent(event: KeyEvent): Boolean {
    if (consumeLeakedImeNavigationKey(event)) return true
    return super.dispatchKeyEvent(event)
  }

  private var gamepadChannel: MethodChannel? = null

  private var highRefresh = true

  private fun applyRefreshRate() {
    if (TvDetection.isTv(this) || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
    val w = window ?: return
    val shown = runCatching {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else @Suppress("DEPRECATION") windowManager.defaultDisplay
    }.getOrNull() ?: return
    val now = shown.mode
    val best = if (!highRefresh) 0f else shown.supportedModes
      .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }
      .maxOfOrNull { it.refreshRate } ?: 0f
    if (w.attributes.preferredRefreshRate == best) return
    w.attributes = w.attributes.apply { preferredRefreshRate = best }
    Log.i("VyseDisplay", "preferredRefreshRate=$best (modes: ${shown.supportedModes.joinToString { "${it.physicalWidth}x${it.physicalHeight}@${it.refreshRate}" }})")
  }

  override fun onResume() {
    super.onResume()
    applyRefreshRate()
  }
  private var gamepadHatX = 0
  private var gamepadHatY = 0
  private var gamepadLt = false
  private var gamepadRt = false
  private var gamepadStickX = 0f
  private var gamepadStickY = 0f
  private var gamepadPassedOn = false
  private var gamepadWatching = false

  override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
    val channel = gamepadChannel
    if (gamepadOn && channel != null && event.isFromSource(InputDevice.SOURCE_JOYSTICK) &&
      event.actionMasked == MotionEvent.ACTION_MOVE
    ) {
      if (!nativeTextInputFocused && !isImeVisible()) {
        gamepadPassedOn = false
        readGamepad(event, channel)
        return true
      }
      if (!gamepadPassedOn) {
        gamepadPassedOn = true
        letGoOfGamepad(channel)
      }
    }
    return super.dispatchGenericMotionEvent(event)
  }

  private fun readGamepad(event: MotionEvent, channel: MethodChannel) {
    fun button(name: String, down: Boolean) = channel.invokeMethod("button", mapOf("name" to name, "down" to down))
    fun hat(value: Float) = if (value > 0.5f) 1 else if (value < -0.5f) -1 else 0

    val hatX = hat(event.getAxisValue(MotionEvent.AXIS_HAT_X))
    if (hatX != gamepadHatX) {
      if (gamepadHatX != 0) button(if (gamepadHatX < 0) "left" else "right", false)
      if (hatX != 0) button(if (hatX < 0) "left" else "right", true)
      gamepadHatX = hatX
    }
    val hatY = hat(event.getAxisValue(MotionEvent.AXIS_HAT_Y))
    if (hatY != gamepadHatY) {
      if (gamepadHatY != 0) button(if (gamepadHatY < 0) "up" else "down", false)
      if (hatY != 0) button(if (hatY < 0) "up" else "down", true)
      gamepadHatY = hatY
    }

    val lt = maxOf(event.getAxisValue(MotionEvent.AXIS_LTRIGGER), event.getAxisValue(MotionEvent.AXIS_BRAKE))
    if (!gamepadLt && lt > 0.5f || gamepadLt && lt < 0.25f) {
      gamepadLt = !gamepadLt
      button("lt", gamepadLt)
    }
    val rt = maxOf(event.getAxisValue(MotionEvent.AXIS_RTRIGGER), event.getAxisValue(MotionEvent.AXIS_GAS))
    if (!gamepadRt && rt > 0.5f || gamepadRt && rt < 0.25f) {
      gamepadRt = !gamepadRt
      button("rt", gamepadRt)
    }

    val x = event.getAxisValue(MotionEvent.AXIS_X)
    val y = -event.getAxisValue(MotionEvent.AXIS_Y)
    if (abs(x - gamepadStickX) > 0.02f || abs(y - gamepadStickY) > 0.02f) {
      gamepadStickX = x
      gamepadStickY = y
      channel.invokeMethod("stick", mapOf("x" to x.toDouble(), "y" to y.toDouble()))
    }
  }

  private fun letGoOfGamepad(channel: MethodChannel?) {
    gamepadHatX = 0
    gamepadHatY = 0
    gamepadLt = false
    gamepadRt = false
    gamepadStickX = 0f
    gamepadStickY = 0f
    channel?.invokeMethod("reset", null)
  }

  private val gamepadDevices = object : InputManager.InputDeviceListener {
    override fun onInputDeviceAdded(deviceId: Int) = reportGamepads()

    override fun onInputDeviceChanged(deviceId: Int) = reportGamepads()

    override fun onInputDeviceRemoved(deviceId: Int) {
      letGoOfGamepad(gamepadChannel)
      reportGamepads()
    }
  }

  private fun watchGamepads(on: Boolean) {
    if (on == gamepadWatching) return
    gamepadWatching = on
    val input = getSystemService(Context.INPUT_SERVICE) as InputManager
    if (on) input.registerInputDeviceListener(gamepadDevices, null) else input.unregisterInputDeviceListener(gamepadDevices)
  }

  private fun reportGamepads() {
    val channel = gamepadChannel ?: return
    if (!gamepadOn) return
    val pad = InputDevice.getDeviceIds().asSequence().mapNotNull { InputDevice.getDevice(it) }.firstOrNull {
      !it.isVirtual && it.supportsSource(InputDevice.SOURCE_GAMEPAD) && it.supportsSource(InputDevice.SOURCE_JOYSTICK)
    }
    channel.invokeMethod("connected", pad?.name)
  }


  override fun getRenderMode(): RenderMode = RenderMode.texture

  override fun getTransparencyMode(): TransparencyMode = TransparencyMode.transparent

  override fun onFlutterTextureViewCreated(flutterTextureView: FlutterTextureView) {
    this.flutterTextureView = flutterTextureView
    val original = flutterTextureView.surfaceTextureListener ?: return
    flutterTextureView.surfaceTextureListener =
      DeferredSurfaceTextureListener(
        delegate = original,
        onSurfaceAvailable = ::tryReconnectFlutterSurface,
        onResize = { swapFlutterSurface(flutterTextureView) }
      ) { surface ->
        flutterTextureView.isAvailable && flutterTextureView.surfaceTexture === surface
      }
  }

  override fun onStop() {
    activityStarted = false
    if (TvDetection.isTv(this)) flutterSurfaceReconnectPending = true
    watchGamepads(false)
    letGoOfGamepad(gamepadChannel)
    super.onStop()
  }

  override fun onStart() {
    super.onStart()
    activityStarted = true
    tryReconnectFlutterSurface()
    if (gamepadOn) {
      watchGamepads(true)
      reportGamepads()
    }
  }

  private fun tryReconnectFlutterSurface() {
    if (!activityStarted || !flutterSurfaceReconnectPending) return
    val textureView = flutterTextureView ?: return
    textureView.post {
      if (!activityStarted ||
        !flutterSurfaceReconnectPending ||
        textureView !== flutterTextureView ||
        !textureView.isAttachedToWindow ||
        !textureView.isAvailable
      ) {
        return@post
      }
      Log.i(TAG, "Reconnecting Flutter texture surface after Android TV standby")
      swapFlutterSurface(textureView)
      flutterSurfaceReconnectPending = false
    }
  }

  private fun swapFlutterSurface(textureView: FlutterTextureView) {
    textureView.pause()
    textureView.resume()
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    flutterEngine.plugins.add(MpvPlayerPlugin())
    flutterEngine.plugins.add(ExoPlayerPlugin())
    flutterEngine.plugins.add(MpvAudioPlayerPlugin())
    flutterEngine.plugins.add(MpvAudio2PlayerPlugin())
    flutterEngine.plugins.add(MpvAudio3PlayerPlugin())
    flutterEngine.plugins.add(MpvAudioListenerPlugin())
    externalPlayerChannel.attach(flutterEngine.dartExecutor.binaryMessenger)
    NowPlayingBridge.attach(flutterEngine.dartExecutor.binaryMessenger, this)

    gamepadChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/gamepad").also { channel ->
      channel.setMethodCallHandler { call, result ->
        if (call.method != "enable") {
          result.notImplemented()
          return@setMethodCallHandler
        }
        gamepadOn = call.arguments as? Boolean ?: false
        letGoOfGamepad(null)
        watchGamepads(gamepadOn && activityStarted)
        reportGamepads()
        result.success(null)
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/display").setMethodCallHandler { call, result ->
      if (call.method != "highRefresh") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      highRefresh = call.arguments as? Boolean ?: true
      applyRefreshRate()
      result.success(null)
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/device").setMethodCallHandler { call, result ->
      if (call.method == "getPlaybackCapabilities") {
        result.success(runCatching { DoviBridge.capabilities(this) }.getOrDefault(emptyMap<String, Any?>()))
        return@setMethodCallHandler
      }
      if (call.method == "videoDecodable") {
        val asked = (call.argument<List<Map<String, Any?>>>("variants") ?: emptyList())
        val app = applicationContext
        Thread {
          val answers = asked.map { v ->
            runCatching {
              VideoDecodeCheck.verdict(
                app,
                v["codecs"] as? String,
                (v["width"] as? Number)?.toInt() ?: 0,
                (v["height"] as? Number)?.toInt() ?: 0,
                (v["frameRate"] as? Number)?.toDouble() ?: 0.0
              )
            }.getOrDefault("unknown")
          }
          runOnUiThread { result.success(answers) }
        }.start()
        return@setMethodCallHandler
      }
      if (call.method == "hasHardwareDecoder") {
        val mime = call.argument<String>("mime") ?: "video/av01"
        Thread {
          val ok = runCatching { VideoDecodeCheck.hasHardwareDecoder(mime) }.getOrDefault(false)
          runOnUiThread { result.success(ok) }
        }.start()
        return@setMethodCallHandler
      }
      if (call.method == "restartApp") {
        val pm = packageManager
        val launch = pm.getLaunchIntentForPackage(packageName) ?: pm.getLeanbackLaunchIntentForPackage(packageName)
        val component = launch?.component
        if (component == null) {
          result.success(false)
          return@setMethodCallHandler
        }
        result.success(true)
        window.decorView.postDelayed({
          startActivity(Intent.makeRestartActivityTask(component))
          Runtime.getRuntime().exit(0)
        }, 250)
        return@setMethodCallHandler
      }
      if (call.method == "rendererStarted") {
        RendererChoice.confirm(this)
        result.success(null)
        return@setMethodCallHandler
      }
      if (call.method != "getPerformanceSignals") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val (activityManager, info) = memoryInfo()
      result.success(
        mapOf(
          "is64Bit" to Process.is64Bit(),
          "isLowRamDevice" to activityManager.isLowRamDevice,
          "totalMemBytes" to info.totalMem,
          "renderer" to rendererInUse?.diagnosticName,
          "rendererAutomatic" to rendererAutomatic?.diagnosticName
        )
      )
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/voice").setMethodCallHandler { call, result ->
      if (call.method != "listen") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val intent = speechIntent(call.argument<String>("prompt"))
      if (intent.resolveActivity(packageManager) == null) {
        result.error("UNAVAILABLE", "Nothing on this device listens for speech.", null)
        return@setMethodCallHandler
      }
      pendingVoice?.success(null)
      pendingVoice = result
      try {
        @Suppress("DEPRECATION")
        startActivityForResult(intent, VOICE_REQUEST)
      } catch (e: ActivityNotFoundException) {
        pendingVoice = null
        result.error("UNAVAILABLE", "Nothing on this device listens for speech.", null)
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/files").setMethodCallHandler { call, result ->
      if (call.method != "pickSubtitle" && call.method != "pickBook") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      pendingFileIsBook = call.method == "pickBook"
      val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
        .addCategory(Intent.CATEGORY_OPENABLE)
        .setType("*/*")
      if (intent.resolveActivity(packageManager) == null) {
        result.error("UNAVAILABLE", "This device has no file picker.", null)
        return@setMethodCallHandler
      }
      pendingFile?.success(null)
      pendingFile = result
      try {
        @Suppress("DEPRECATION")
        startActivityForResult(intent, FILE_REQUEST)
      } catch (e: ActivityNotFoundException) {
        pendingFile = null
        result.error("UNAVAILABLE", "This device has no file picker.", null)
      }
    }

    deepLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/deep_link").also { ch ->
      ch.setMethodCallHandler { call, result ->
        if (call.method == "getInitialLink") {
          val link = pendingDeepLink
          pendingDeepLink = null
          result.success(link)
        } else {
          result.notImplemented()
        }
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/text_input").setMethodCallHandler { call, result ->
      if (call.method != "setNativeTextInputFocused") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val was = nativeTextInputFocused
      nativeTextInputFocused = call.arguments as? Boolean ?: false
      if (nativeTextInputFocused && !was) imeLeakRestartBudget = IME_LEAK_RESTART_BUDGET
      result.success(null)
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/update").setMethodCallHandler { call, result ->
      if (call.method != "install") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      try {
        val file = File(call.argument<String>("path") ?: "")
        if (!file.isFile) {
          result.error("NO_FILE", "The update file is missing.", null)
          return@setMethodCallHandler
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
        startActivity(
          Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        result.success(true)
      } catch (e: Exception) {
        result.error("INSTALL_FAILED", "Android couldn't open the installer.", e.message)
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pipChannelName).setMethodCallHandler { call, result ->
      when (call.method) {
        "isSupported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isPipSupportedDevice())
        "enter" -> {
          if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(mapOf("success" to false, "errorCode" to "android_version"))
            return@setMethodCallHandler
          }
          if (!isPipSupportedDevice()) {
            result.success(mapOf("success" to false, "errorCode" to "not_supported"))
            return@setMethodCallHandler
          }
          if (!isPipPermissionGranted()) {
            result.success(mapOf("success" to false, "errorCode" to "permission_disabled"))
            return@setMethodCallHandler
          }
          try {
            val width = call.argument<Int>("width") ?: 16
            val height = call.argument<Int>("height") ?: 9
            val success = enterPictureInPictureMode(buildPipParams(width, height))
            result.success(if (success) mapOf("success" to true) else mapOf("success" to false, "errorCode" to "failed"))
          } catch (e: IllegalStateException) {
            result.success(mapOf("success" to false, "errorCode" to "not_supported"))
          } catch (e: Exception) {
            Log.w(TAG, "Failed to enter PiP", e)
            result.success(mapOf("success" to false, "errorCode" to "unknown", "errorMessage" to e.message))
          }
        }
        "setAutoPipReady" -> {
          if (!isPipSupportedDevice()) {
            autoPipReady = false
            result.success(true)
            return@setMethodCallHandler
          }
          autoPipReady = call.argument<Boolean>("ready") ?: false
          autoPipWidth = call.argument<Int>("width") ?: 16
          autoPipHeight = call.argument<Int>("height") ?: 9
          if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
              setPictureInPictureParams(buildPipParams(autoPipWidth, autoPipHeight, autoEnterEnabled = autoPipReady))
            } catch (e: Exception) {
              Log.w(TAG, "Failed to set auto-PiP params", e)
            }
          }
          result.success(true)
        }
        else -> result.notImplemented()
      }
    }
  }

  @Deprecated("FlutterActivity still routes results through here")
  @Suppress("DEPRECATION")
  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    if (requestCode == VOICE_REQUEST) {
      val heard = if (resultCode == RESULT_OK) data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() else null
      pendingVoice?.success(heard)
      pendingVoice = null
      return
    }
    if (requestCode == FILE_REQUEST) {
      val answer = pendingFile
      pendingFile = null
      val uri = if (resultCode == RESULT_OK) data?.data else null
      if (answer == null) return
      if (uri == null) {
        answer.success(null)
        return
      }
      val book = pendingFileIsBook
      Thread {
        val copied = runCatching { copyPicked(uri, book) }
        runOnUiThread {
          copied.fold(
            onSuccess = { answer.success(it) },
            onFailure = { answer.error("UNREADABLE", it.message ?: "The file could not be read.", null) },
          )
        }
      }.start()
      return
    }
    if (!externalPlayerChannel.onActivityResult(requestCode, resultCode, data)) {
      super.onActivityResult(requestCode, resultCode, data)
    }
  }

  private fun copyPicked(uri: android.net.Uri, book: Boolean = false): String {
    val unnamed = if (book) "book.epub" else "subtitle.srt"
    var name = unnamed
    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
      if (c.moveToFirst()) c.getString(0)?.takeIf { it.isNotBlank() }?.let { name = it }
    }
    name = name.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_").trim('.', ' ').ifEmpty { unnamed }
    val dir = File(cacheDir, "picked").apply { mkdirs() }
    dir.listFiles()?.forEach { it.delete() }
    val out = File(dir, name)
    val input = contentResolver.openInputStream(uri) ?: throw IllegalStateException("The file could not be opened.")
    input.use { src ->
      out.outputStream().use { dst ->
        val buf = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
          val n = src.read(buf)
          if (n < 0) break
          total += n
          if (total > (if (book) MAX_BOOK_BYTES else MAX_PICKED_BYTES)) {
            throw IllegalStateException(if (book) "That file is too big to be a book." else "That file is too big for a subtitle.")
          }
          dst.write(buf, 0, n)
        }
      }
    }
    return out.absolutePath
  }

  override fun onDestroy() {
    externalPlayerChannel.dispose()
    watchGamepads(false)
    super.onDestroy()
    alive--
  }


  override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
    super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
    flutterEngine?.let { engine ->
      MethodChannel(engine.dartExecutor.binaryMessenger, pipChannelName).invokeMethod("onPipChanged", isInPictureInPictureMode)
      (engine.plugins.get(ExoPlayerPlugin::class.java) as? ExoPlayerPlugin)?.onPipModeChanged(isInPictureInPictureMode)
    }
  }

  override fun onUserLeaveHint() {
    super.onUserLeaveHint()
    if (isPipSupportedDevice() &&
      Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
      Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
      autoPipReady &&
      isPipPermissionGranted()
    ) {
      try {
        flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
          MethodChannel(messenger, pipChannelName).invokeMethod("onAutoPipEntering", null)
        }
        enterPictureInPictureMode(buildPipParams(autoPipWidth, autoPipHeight))
      } catch (e: Exception) {
        Log.w(TAG, "Failed to enter auto-PiP", e)
      }
    }
  }

  private fun isPipSupportedDevice(): Boolean =
    !TvDetection.isTv(this) && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

  @RequiresApi(Build.VERSION_CODES.O)
  private fun isPipPermissionGranted(): Boolean {
    val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
    @Suppress("DEPRECATION")
    return appOps.checkOpNoThrow(AppOpsManager.OPSTR_PICTURE_IN_PICTURE, applicationInfo.uid, packageName) ==
      AppOpsManager.MODE_ALLOWED
  }

  @RequiresApi(Build.VERSION_CODES.O)
  private fun buildPipParams(width: Int, height: Int, autoEnterEnabled: Boolean? = null): PictureInPictureParams {
    val (w, h) = if (width <= 0 || height <= 0) {
      Pair(16, 9)
    } else {
      val ratio = width.toFloat() / height.toFloat()
      when {
        ratio < 1f / 2.39f -> Pair(100, 239)
        ratio > 2.39f -> Pair(239, 100)
        else -> Pair(width, height)
      }
    }
    val builder = PictureInPictureParams.Builder().setAspectRatio(Rational(w, h))
    if (autoEnterEnabled != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      builder.setAutoEnterEnabled(autoEnterEnabled)
    }
    return builder.build()
  }

  class MpvAudio2PlayerPlugin : MpvPlayerPlugin(channelBase = "vyse/mpv_audio_player_2", audioOnly = true)

  class MpvAudio3PlayerPlugin : MpvPlayerPlugin(channelBase = "vyse/mpv_audio_player_3", audioOnly = true)

  class MpvAudioListenerPlugin : MpvPlayerPlugin(channelBase = "vyse/mpv_audio_listener", audioOnly = true)

  companion object {
    @Volatile private var alive = 0

    private var gamepadOn = false

    private const val KEPT_ENGINE = "vyse_main"

    fun releaseKeptEngineIfClosed() {
      if (alive > 0) return
      val engine = FlutterEngineCache.getInstance().get(KEPT_ENGINE) ?: return
      FlutterEngineCache.getInstance().remove(KEPT_ENGINE)
      engine.destroy()
    }

    private const val TAG = "VyseMainActivity"

    private const val VOICE_REQUEST = 7301
    private const val FILE_REQUEST = 7302
    private const val MAX_PICKED_BYTES = 20L shl 20
    private const val MAX_BOOK_BYTES = 400L shl 20

    private const val LOW_MEM_THRESHOLD_BYTES = 2252L shl 20

    private const val IME_LEAK_RESTART_BUDGET = 2
    private const val IME_LEAK_RESTART_MIN_INTERVAL_MS = 1000L
  }
}
