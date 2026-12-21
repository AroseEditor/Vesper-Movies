import Cocoa
import FlutterMacOS

class MpvPlayerPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, MpvPluginShared {


  private var playerCore: MpvPlayerCore?
  var eventSink: FlutterEventSink?
  private weak var registrar: FlutterPluginRegistrar?
  var nameToId: [String: Int] = [:]

  var coreBase: MpvPlayerCoreBase? { playerCore }
  func setPlayerVisible(_ visible: Bool, restoreOnWindowVisible: Bool) {
    playerCore?.setVisible(visible, restoreOnWindowVisible: restoreOnWindowVisible)
  }
  func updatePlayerFrame() { playerCore?.updateFrame() }
  func setPlayerVideoZoom(_ scale: Double) { playerCore?.setVideoZoom(scale) }

  private var pipController: MpvPipController?
  private var pipChannel: FlutterMethodChannel?
  private var autoPipEnabled = false
  private var enteredPipViaAuto = false
  private let displayModes = DisplayModeManager()


  static func register(with registrar: FlutterPluginRegistrar) {
    let methodChannel = FlutterMethodChannel(
      name: "vyse/mpv_player",
      binaryMessenger: registrar.messenger
    )

    let eventChannel = FlutterEventChannel(
      name: "vyse/mpv_player/events",
      binaryMessenger: registrar.messenger
    )

    let pipChannel = FlutterMethodChannel(
      name: "vyse/pip",
      binaryMessenger: registrar.messenger
    )

    let instance = MpvPlayerPlugin()
    instance.registrar = registrar
    instance.pipChannel = pipChannel

    registrar.addMethodCallDelegate(instance, channel: methodChannel)
    eventChannel.setStreamHandler(instance)
    pipChannel.setMethodCallHandler(instance.handlePipCall)

    MpvLog.debug("[MpvPlayerPlugin] Registered with Flutter")
  }


  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    self.eventSink = events
    MpvLog.debug("[MpvPlayerPlugin] Event stream connected")
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    self.eventSink = nil
    MpvLog.debug("[MpvPlayerPlugin] Event stream disconnected")
    return nil
  }


  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "initialize":
      handleInitialize(result: result)

    case "dispose":
      handleDispose(result: result)

    case "setProperty":
      handleSetProperty(call: call, result: result)

    case "getProperty":
      handleGetProperty(call: call, result: result)

    case "observeProperty":
      handleObserveProperty(call: call, result: result)

    case "command":
      handleCommand(call: call, result: result)

    case "setVideoRect":
      if let a = call.arguments as? [String: Any],
        let l = (a["left"] as? NSNumber)?.doubleValue, let t = (a["top"] as? NSNumber)?.doubleValue,
        let r = (a["right"] as? NSNumber)?.doubleValue, let b = (a["bottom"] as? NSNumber)?.doubleValue
      {
        let dpr = max((a["devicePixelRatio"] as? NSNumber)?.doubleValue ?? 1, 1)
        playerCore?.vyseSetVideoRect(CGRect(x: l / dpr, y: t / dpr, width: (r - l) / dpr, height: (b - t) / dpr))
      }
      result(nil)
    case "setVisible":
      handleSetVisible(call: call, result: result)

    case "isInitialized":
      result(playerCore?.isInitialized ?? false)

    case "updateFrame":
      handleUpdateFrame(result: result)

    case "setVideoZoom":
      handleSetVideoZoom(call: call, result: result)

    case "setLogLevel":
      handleSetLogLevel(call: call, result: result)

    case "isModeChanged":
      result(displayModes.isModeChanged)

    case "getCurrentDisplayMode":
      withFlutterWindow(result) { result(self.displayModes.currentMode(on: $0)) }

    case "getDisplayModes":
      withFlutterWindow(result) { result(self.displayModes.modes(on: $0)) }

    case "setDisplayMode":
      handleSetDisplayMode(call: call, result: result)

    case "restoreDisplayMode":
      result(displayModes.restore())

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func ensurePipController() -> MpvPipController {
    if let existing = pipController { return existing }
    let controller = MpvPipController()
    controller.delegate = self
    pipController = controller
    return controller
  }

  private func handlePipCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      result(MpvPipController.isSupported)
    case "enter":
      enterPip(manual: true, result: result)
    case "exit":
      pipController?.stopPip()
      result(nil)
    case "setAutoPipReady":
      if let args = call.arguments as? [String: Any], let ready = args["ready"] as? Bool {
        autoPipEnabled = ready
        let pip = ensurePipController()
        pip.setAutoStart(ready)
        NotificationCenter.default.removeObserver(
          self, name: NSApplication.didBecomeActiveNotification, object: nil)
        if ready {
          NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification, object: nil)
        }
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func enterPip(manual: Bool, result: FlutterResult? = nil) {
    guard let playerCore = playerCore else {
      result?([
        "success": false, "errorCode": "failed", "errorMessage": "Player not initialized",
      ])
      return
    }
    guard let window = findFlutterWindow()?.0 else {
      result?(["success": false, "errorCode": "failed", "errorMessage": "No window"])
      return
    }

    let pip = ensurePipController()
    guard !pip.isActive else {
      result?(["success": false, "errorCode": "failed", "errorMessage": "PiP already active"])
      return
    }

    var aspectRatio = NSSize(width: 16, height: 9)
    if let videoSize = playerCore.videoSize {
      aspectRatio = NSSize(width: videoSize.width, height: videoSize.height)
    }

    guard let layers = playerCore.lendVideoLayersForPip() else {
      result?(["success": false, "errorCode": "failed", "errorMessage": "No video layer"])
      return
    }

    enteredPipViaAuto = !manual
    playerCore.isPipActive = true

    pip.startPip(layers: layers, window: window, aspectRatio: aspectRatio)
    pipChannel?.invokeMethod("onPipChanged", arguments: true)
    result?(["success": true])
  }

  func playerWindowHidden() {
    guard autoPipEnabled,
      let pc = playerCore,
      !pc.isPipActive,
      !pc.isPaused,
      pipController?.autoPipEnabled == true
    else { return }
    MpvLog.debug("[MpvPlayerPlugin] Auto-PiP: the window is out of sight, entering PiP")
    enterPip(manual: false)
  }

  @objc private func appDidBecomeActive() {
    guard enteredPipViaAuto, let pip = pipController, pip.isActive else { return }
    MpvLog.debug("[MpvPlayerPlugin] Auto-PiP: app became active, exiting PiP")
    pip.stopPip()
  }


  private func handleInitialize(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else {
        result(FlutterError(code: "ERROR", message: "Plugin deallocated", details: nil))
        return
      }

      if self.playerCore?.isInitialized == true {
        MpvLog.debug("[MpvPlayerPlugin] Already initialized")
        result(true)
        return
      }

      guard let (window, _, _) = self.findFlutterWindow() else {
        MpvLog.debug("[MpvPlayerPlugin] Failed to find Flutter window")
        result(
          FlutterError(
            code: "NO_WINDOW", message: "Could not find Flutter window", details: nil))
        return
      }

      let core = MpvPlayerCore()
      core.delegate = self

      guard core.initialize(in: window) else {
        MpvLog.debug("[MpvPlayerPlugin] Failed to initialize MPV")
        result(
          FlutterError(
            code: "MPV_INIT_FAILED", message: "Failed to initialize MPV", details: nil))
        return
      }

      self.playerCore = core

      core.setVisible(false)

      MpvLog.debug("[MpvPlayerPlugin] Initialized successfully")
      result(true)
    }
  }

  private func handleDispose(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { result(nil); return }
      if let pip = self.pipController, pip.isActive {
        pip.stopPip()
        pip.detachLayers()
        self.playerCore?.isPipActive = false
        self.enteredPipViaAuto = false
        self.pipChannel?.invokeMethod("onPipChanged", arguments: false)
      }
      self.pipController = nil
      self.autoPipEnabled = false
      NotificationCenter.default.removeObserver(
        self, name: NSApplication.didBecomeActiveNotification, object: nil)
      self.playerCore?.dispose()
      self.playerCore = nil
      MpvLog.debug("[MpvPlayerPlugin] Disposed")
      result(nil)
    }
  }

  func didSetPauseProperty(value: String) {
    let isPlaying = value == "no"
    pipController?.setPlaying(isPlaying)
    playerCore?.setPaused(!isPlaying)
  }

  private func handleSetDisplayMode(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      let width = args["width"] as? Int,
      let height = args["height"] as? Int,
      let refreshRate = (args["refreshRate"] as? NSNumber)?.doubleValue
    else {
      result(FlutterError(code: "INVALID_ARGS", message: "Expected width, height and refreshRate", details: nil))
      return
    }
    withFlutterWindow(result) { window in
      self.displayModes.setMode(on: window, width: width, height: height, refreshRate: refreshRate) {
        result($0)
      }
    }
  }


  private func withFlutterWindow(_ result: @escaping FlutterResult, _ body: (NSWindow) -> Void) {
    guard let (window, _, _) = findFlutterWindow() else {
      result(FlutterError(code: "NO_WINDOW", message: "Could not find Flutter window", details: nil))
      return
    }
    body(window)
  }

  private func findFlutterWindow() -> (NSWindow, NSView, NSView)? {
    for window in NSApplication.shared.windows {
      if window is MainFlutterWindow,
        let contentView = window.contentView,
        let contentVC = window.contentViewController
      {
        let flutterView = contentVC.view
        return (window, contentView, flutterView)
      }
    }

    for window in NSApplication.shared.windows {
      if let contentView = window.contentView,
        let contentVC = window.contentViewController
      {
        let flutterView = contentVC.view
        return (window, contentView, flutterView)
      }
    }

    return nil
  }
}


extension MpvPlayerPlugin: MpvPipDelegate {

  func pipWillStart() {
    MpvLog.debug("[MpvPlayerPlugin] PiP will start")
  }

  func pipDidStart() {
    MpvLog.debug("[MpvPlayerPlugin] PiP did start")
  }

  func pipDidStop(restored: Bool) {
    MpvLog.debug("[MpvPlayerPlugin] PiP did stop (restored: \(restored))")
    playerCore?.isPipActive = false
    enteredPipViaAuto = false

    let layers = pipController?.detachLayers() ?? []
    playerCore?.takeBackVideoLayers(layers)

    pipChannel?.invokeMethod("onPipChanged", arguments: false)
  }

  func pipSetPlaying(_ playing: Bool) {
    guard let playerCore else { return }
    playerCore.setPropertyAsync("pause", value: playing ? "no" : "yes") { [weak self] propertyResult in
      guard case .success = propertyResult else { return }
      self?.pipController?.setPlaying(playing)
      playerCore.setPaused(!playing)
    }
  }

  var isPipPlaying: Bool { !(playerCore?.isPaused ?? true) }
}
