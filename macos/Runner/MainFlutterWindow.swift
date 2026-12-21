import Cocoa
import FlutterMacOS
import GameController
import window_manager

class MainFlutterWindow: NSWindow {
  private var gamepads: Gamepads?

  override func awakeFromNib() {
    UserDefaults.standard.set(false, forKey: "AppleMenuBarVisibleInFullscreen")

    let flutterViewController = FlutterViewController()
    self.isOpaque = true
    self.backgroundColor = NSColor.black
    flutterViewController.backgroundColor = NSColor.clear

    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    MpvPlayerPlugin.register(with: flutterViewController.registrar(forPlugin: "MpvPlayerPlugin"))
    MpvAudioPlayerPlugin.register(with: flutterViewController.registrar(forPlugin: "MpvAudioPlayerPlugin"))
    MpvAudioPlayerPlugin.registerSecondary(with: flutterViewController.registrar(forPlugin: "MpvAudio2PlayerPlugin"))
    MpvAudioPlayerPlugin.registerRadio(with: flutterViewController.registrar(forPlugin: "MpvAudio3PlayerPlugin"))
    MpvAudioPlayerPlugin.registerListener(with: flutterViewController.registrar(forPlugin: "MpvAudioListenerPlugin"))

    gamepads = Gamepads(messenger: flutterViewController.registrar(forPlugin: "VyseGamepads").messenger, window: self)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}

final class Gamepads {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var on = false
  private var watching: [NSObjectProtocol] = []
  private var stickX: Float = 0
  private var stickY: Float = 0

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    channel = FlutterMethodChannel(name: "vyse/gamepad", binaryMessenger: messenger)
    self.window = window
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "enable" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.setOn(call.arguments as? Bool ?? false)
      result(nil)
    }
  }

  private func setOn(_ value: Bool) {
    guard value != on else { return }
    on = value
    let center = NotificationCenter.default
    if value {
      watching = [
        center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
          guard let self, let controller = note.object as? GCController else { return }
          self.bind(controller)
          self.reportConnected()
        },
        center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
          self?.letGo()
          self?.reportConnected()
        },
        center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
          self?.letGo()
        },
      ]
      GCController.controllers().forEach { bind($0) }
      reportConnected()
    } else {
      watching.forEach { center.removeObserver($0) }
      watching = []
      GCController.controllers().forEach { unbind($0) }
      stickX = 0
      stickY = 0
    }
  }

  private var inFront: Bool { NSApp.isActive && window?.isKeyWindow == true }

  private func bind(_ controller: GCController) {
    guard let pad = controller.extendedGamepad else { return }
    func send(_ input: GCControllerButtonInput?, _ name: String) {
      input?.pressedChangedHandler = { [weak self] _, _, pressed in self?.button(name, pressed) }
    }
    send(pad.dpad.up, "up")
    send(pad.dpad.down, "down")
    send(pad.dpad.left, "left")
    send(pad.dpad.right, "right")
    send(pad.buttonA, "a")
    send(pad.buttonB, "b")
    send(pad.buttonX, "x")
    send(pad.buttonY, "y")
    send(pad.leftShoulder, "lb")
    send(pad.rightShoulder, "rb")
    send(pad.leftTrigger, "lt")
    send(pad.rightTrigger, "rt")
    send(pad.buttonMenu, "start")
    send(pad.buttonOptions, "select")
    pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in self?.stick(x, y) }
  }

  private func unbind(_ controller: GCController) {
    guard let pad = controller.extendedGamepad else { return }
    let buttons: [GCControllerButtonInput?] = [
      pad.dpad.up, pad.dpad.down, pad.dpad.left, pad.dpad.right, pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY,
      pad.leftShoulder, pad.rightShoulder, pad.leftTrigger, pad.rightTrigger, pad.buttonMenu, pad.buttonOptions,
    ]
    buttons.forEach { $0?.pressedChangedHandler = nil }
    pad.leftThumbstick.valueChangedHandler = nil
  }

  private func button(_ name: String, _ down: Bool) {
    guard on, inFront else { return }
    channel.invokeMethod("button", arguments: ["name": name, "down": down])
  }

  private func stick(_ x: Float, _ y: Float) {
    guard on, inFront, abs(x - stickX) > 0.02 || abs(y - stickY) > 0.02 else { return }
    stickX = x
    stickY = y
    channel.invokeMethod("stick", arguments: ["x": Double(x), "y": Double(y)])
  }

  private func letGo() {
    stickX = 0
    stickY = 0
    channel.invokeMethod("reset", arguments: nil)
  }

  private func reportConnected() {
    let first = GCController.controllers().first { $0.extendedGamepad != nil }
    channel.invokeMethod("connected", arguments: first.map { $0.vendorName ?? "Game controller" })
  }
}

extension WindowManager {
  @objc public func window(
    _ window: NSWindow,
    willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
  ) -> NSApplication.PresentationOptions {
    return [.fullScreen, .autoHideMenuBar, .autoHideToolbar, .autoHideDock]
  }
}
