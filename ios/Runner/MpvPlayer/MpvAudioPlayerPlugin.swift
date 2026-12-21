#if os(iOS) || os(tvOS)
  import Flutter
#elseif os(macOS)
  import FlutterMacOS
#endif

class MpvAudioPlayerPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, MpvPluginShared {

  private var playerCore: MpvAudioPlayerCore?
  var eventSink: FlutterEventSink?
  var nameToId: [String: Int] = [:]

  var coreBase: MpvPlayerCoreBase? { playerCore }
  func setPlayerVisible(_ visible: Bool, restoreOnWindowVisible _: Bool) {}
  func updatePlayerFrame() {}
  func setPlayerVideoZoom(_: Double) {}
  func didSetPauseProperty(value _: String) {}


  static func register(with registrar: FlutterPluginRegistrar) {
    register(with: registrar, channel: "vyse/mpv_audio_player")
  }

  static func registerSecondary(with registrar: FlutterPluginRegistrar) {
    register(with: registrar, channel: "vyse/mpv_audio_player_2")
  }

  static func registerRadio(with registrar: FlutterPluginRegistrar) {
    register(with: registrar, channel: "vyse/mpv_audio_player_3")
  }

  static func registerListener(with registrar: FlutterPluginRegistrar) {
    register(with: registrar, channel: "vyse/mpv_audio_listener")
  }

  private static func register(with registrar: FlutterPluginRegistrar, channel: String) {
    #if os(macOS)
      let messenger = registrar.messenger
    #else
      let messenger = registrar.messenger()
    #endif

    let methodChannel = FlutterMethodChannel(
      name: channel,
      binaryMessenger: messenger
    )
    let eventChannel = FlutterEventChannel(
      name: "\(channel)/events",
      binaryMessenger: messenger
    )

    let instance = MpvAudioPlayerPlugin()
    registrar.addMethodCallDelegate(instance, channel: methodChannel)
    eventChannel.setStreamHandler(instance)
  }


  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    self.eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    self.eventSink = nil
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
    case "isInitialized":
      result(playerCore?.isInitialized ?? false)
    case "setVisible", "updateFrame":
      result(nil)
    case "setLogLevel":
      handleSetLogLevel(call: call, result: result)
    case "getAudioSpdifCodecs":
      result(MpvPlayerCoreBase.audioSpdifCodecs)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handleInitialize(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        result(FlutterError(code: "ERROR", message: "Plugin deallocated", details: nil))
        return
      }

      if self.playerCore?.isInitialized == true {
        result(true)
        return
      }

      let core = MpvAudioPlayerCore()
      core.delegate = self

      guard core.initialize() else {
        result(
          FlutterError(
            code: "MPV_INIT_FAILED", message: "Failed to initialize MPV audio core", details: nil))
        return
      }

      self.playerCore = core
      result(true)
    }
  }

  private func handleDispose(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { result(nil); return }
      self.playerCore?.dispose()
      self.playerCore = nil
      result(nil)
    }
  }
}
