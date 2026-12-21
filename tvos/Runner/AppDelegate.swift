
import AVFoundation
import Flutter
import UIKit

@objc class VyseFlutterViewController: FlutterViewController {
  private lazy var remoteChannel = FlutterBasicMessageChannel(
    name: "flutter/gamepadtouchevent",
    binaryMessenger: binaryMessenger,
    codec: FlutterJSONMessageCodec.sharedInstance()
  )

  override var canBecomeFirstResponder: Bool { true }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    becomeFirstResponder()
  }

  override func viewWillDisappear(_ animated: Bool) {
    resignFirstResponder()
    super.viewWillDisappear(animated)
  }

  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    if presses.contains(where: { $0.type == .playPause }) {
      remoteChannel.sendMessage(["type": "play_pause", "source": "presses"])
      return
    }
    super.pressesBegan(presses, with: event)
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    if presses.contains(where: { $0.type == .playPause }) { return }
    super.pressesEnded(presses, with: event)
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    if presses.contains(where: { $0.type == .playPause }) { return }
    super.pressesCancelled(presses, with: event)
  }

  override func remoteControlReceived(with event: UIEvent?) {
    guard let subtype = event?.subtype else {
      super.remoteControlReceived(with: event)
      return
    }
    switch subtype {
    case .remoteControlPlay, .remoteControlPause, .remoteControlTogglePlayPause:
      remoteChannel.sendMessage(["type": "play_pause", "source": "remote_control"])
    default:
      super.remoteControlReceived(with: event)
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    } catch {
      MpvLog.error("Failed to configure the audio session: \(error)")
    }
    application.beginReceivingRemoteControlEvents()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    let registry = engineBridge.pluginRegistry
    func add(_ name: String, _ register: (FlutterPluginRegistrar) -> Void) {
      if let registrar = registry.registrar(forPlugin: name) { register(registrar) }
    }
    add("MpvPlayerPlugin") { MpvPlayerPlugin.register(with: $0) }
    add("MpvAudioPlayerPlugin") { MpvAudioPlayerPlugin.register(with: $0) }
    add("MpvAudio2PlayerPlugin") { MpvAudioPlayerPlugin.registerSecondary(with: $0) }
    add("MpvAudio3PlayerPlugin") { MpvAudioPlayerPlugin.registerRadio(with: $0) }
    add("MpvAudioListenerPlugin") { MpvAudioPlayerPlugin.registerListener(with: $0) }
    add("SharedPreferencesPlugin") { SharedPreferencesPlugin.register(with: $0) }
    add("PathProviderPlugin") { PathProviderPlugin.register(with: $0) }
    add("PackageInfoPlusPlugin") { PackageInfoPlusPlugin.register(with: $0) }
    add("DeviceInfoPlusPlugin") { DeviceInfoPlusPlugin.register(with: $0) }
    add("ConnectivityPlusPlugin") { ConnectivityPlusPlugin.register(with: $0) }
    add("KeychainPlugin") { KeychainPlugin.register(with: $0) }
    add("TorrserverFlutterPlugin") { TorrserverFlutterPlugin.register(with: $0) }
    add("VyseUsenetPlugin") { VyseUsenetPlugin.register(with: $0) }
    add("FlutterWebRTCPlugin") { FlutterWebRTCPlugin.register(with: $0) }
    add("LiveKitPlugin") { LiveKitPlugin.register(with: $0) }
    add("AppleTvPlugin") { AppleTvPlugin.register(with: $0) }
  }
}
