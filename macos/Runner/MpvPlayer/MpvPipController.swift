import AVFoundation
import Cocoa
import QuartzCore

protocol MpvPipDelegate: AnyObject {
  func pipWillStart()
  func pipDidStart()
  func pipDidStop(restored: Bool)
  func pipSetPlaying(_ playing: Bool)
  var isPipPlaying: Bool { get }
}

class MpvPipController: NSObject, PIPViewControllerDelegate {


  private lazy var pip: PIPViewController = {
    let vc = PIPViewController()
    vc.delegate = self
    return vc
  }()

  private var pipVideoVC: NSViewController?
  private var pipVideoView: MpvPipVideoView?

  weak var delegate: MpvPipDelegate?
  private(set) var isActive = false
  var autoPipEnabled = false

  private weak var sourceWindow: NSWindow?


  static var isSupported: Bool { true }

  func startPip(layers: [CALayer], window: NSWindow, aspectRatio: NSSize) {
    guard !isActive else { return }

    sourceWindow = window

    let videoView = MpvPipVideoView(layers: layers, size: window.contentView?.bounds.size ?? aspectRatio)
    let vc = NSViewController()
    vc.view = videoView

    pipVideoVC = vc
    pipVideoView = videoView

    pip.playing = delegate?.isPipPlaying ?? false
    pip.aspectRatio = aspectRatio
    pip.replacementWindow = window
    pip.replacementRect = window.contentView?.frame ?? .zero

    delegate?.pipWillStart()

    pip.presentAsPicture(inPicture: vc)
    isActive = true
    delegate?.pipDidStart()
  }

  func stopPip() {
    guard isActive, let pipVideoVC else { return }
    pip.dismiss(pipVideoVC)
  }

  func setPlaying(_ playing: Bool) {
    pip.playing = playing
  }

  func setAspectRatio(_ size: NSSize) {
    pip.aspectRatio = size
  }

  func setAutoStart(_ enabled: Bool) {
    autoPipEnabled = enabled
  }

  @discardableResult
  func detachLayers() -> [CALayer] {
    let layers = pipVideoView?.releaseLayers() ?? []
    pipVideoView = nil
    pipVideoVC = nil
    return layers
  }


  func pipShouldClose(_ pip: PIPViewController) -> Bool {
    prepareForClose()
    return true
  }

  func pipWillClose(_ pip: PIPViewController) {
    prepareForClose()
  }

  func pipDidClose(_ pip: PIPViewController) {
    isActive = false
    delegate?.pipDidStop(restored: true)
  }

  func pipActionPlay(_ pip: PIPViewController) {
    delegate?.pipSetPlaying(true)
  }

  func pipActionPause(_ pip: PIPViewController) {
    delegate?.pipSetPlaying(false)
  }

  func pipActionStop(_ pip: PIPViewController) {
    delegate?.pipSetPlaying(false)
  }


  private func prepareForClose() {
    guard let window = sourceWindow else { return }
    pip.replacementWindow = window
    pip.replacementRect = window.contentView?.frame ?? .zero
    NSApp.activate(ignoringOtherApps: true)
    window.deminiaturize(nil)
  }
}

private final class MpvPipVideoView: NSView {
  init(layers: [CALayer], size: NSSize) {
    super.init(frame: NSRect(origin: .zero, size: size))
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layers.forEach { layer?.addSublayer($0) }
    CATransaction.commit()
    sizeLayers()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    guard let superview else { return }
    autoresizingMask = [.width, .height]
    frame = superview.bounds
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    sizeLayers()
  }

  override func layout() {
    super.layout()
    sizeLayers()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    sizeLayers()
  }

  func releaseLayers() -> [CALayer] {
    let layers = layer?.sublayers ?? []
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layers.forEach { $0.removeFromSuperlayer() }
    CATransaction.commit()
    return layers
  }

  private func sizeLayers() {
    guard let layers = layer?.sublayers, bounds.width > 0, bounds.height > 0 else { return }
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for sublayer in layers where sublayer is AVSampleBufferDisplayLayer {
      sublayer.bounds = CGRect(origin: .zero, size: bounds.size)
      sublayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
      sublayer.contentsScale = scale
    }
    CATransaction.commit()
  }
}
