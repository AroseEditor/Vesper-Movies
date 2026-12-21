import Flutter
import MediaPlayer
import UIKit

final class NowPlayingCenter: NSObject {
  static let shared = NowPlayingCenter()

  private var channel: FlutterMethodChannel?
  private var items: [[String: Any]] = []
  private var shownKind: String?
  private var targets: [(MPRemoteCommand, Any)] = []
  private var artURL: String?
  private var artwork: MPMediaItemArtwork?
  private var artTask: URLSessionDataTask?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "vyse/now_playing", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "update":
        shared.update(call.arguments as? [String: Any] ?? [:])
        result(nil)
      case "clear":
        shared.clear()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    shared.channel = channel
  }

  private func send(_ method: String, _ argument: Any? = nil) {
    DispatchQueue.main.async { self.channel?.invokeMethod(method, arguments: argument) }
  }


  private func update(_ m: [String: Any]) {
    if let list = m["items"] as? [[String: Any]] { items = list }
    let index = (m["index"] as? NSNumber)?.intValue ?? 0
    guard index >= 0, index < items.count else {
      clear()
      return
    }
    let kind = m["kind"] as? String ?? "music"
    showCommands(kind)
    let center = MPRemoteCommandCenter.shared()
    center.nextTrackCommand.isEnabled = (m["canNext"] as? Bool) ?? false
    if kind == "music" {
      center.likeCommand.isActive = (m["liked"] as? Bool) ?? false
      center.changeRepeatModeCommand.currentRepeatType = {
        switch (m["repeat"] as? NSNumber)?.intValue ?? 0 {
        case 1: return .one
        case 2: return .all
        default: return .off
        }
      }()
      center.changeShuffleModeCommand.currentShuffleType = ((m["shuffle"] as? Bool) ?? false) ? .items : .off
    }

    let item = items[index]
    let playing = (m["playing"] as? Bool) ?? false
    let buffering = (m["buffering"] as? Bool) ?? false
    let speed = (m["speed"] as? NSNumber)?.doubleValue ?? 1
    let positionMs = (m["positionMs"] as? NSNumber)?.doubleValue ?? 0
    let durationMs = (m["durationMs"] as? NSNumber)?.doubleValue ?? (item["durationMs"] as? NSNumber)?.doubleValue ?? 0
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: item["title"] as? String ?? "",
      MPMediaItemPropertyArtist: item["artist"] as? String ?? "",
      MPMediaItemPropertyAlbumTitle: item["album"] as? String ?? "",
      MPNowPlayingInfoPropertyElapsedPlaybackTime: positionMs / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: playing && !buffering ? speed : 0.0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: kind == "book" ? speed : 1.0,
      MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
      MPNowPlayingInfoPropertyPlaybackQueueCount: items.count,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
    ]
    if durationMs > 0 { info[MPMediaItemPropertyPlaybackDuration] = durationMs / 1000 }
    let art = (item["art"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    if art == artURL, let artwork {
      info[MPMediaItemPropertyArtwork] = artwork
    } else {
      loadArtwork(art)
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }

  private func loadArtwork(_ url: String?) {
    artTask?.cancel()
    artTask = nil
    artwork = nil
    artURL = url
    guard let url, let address = URL(string: url) else { return }
    let task = URLSession.shared.dataTask(with: address) { [weak self] data, _, _ in
      guard let data, let image = UIImage(data: data) else { return }
      DispatchQueue.main.async {
        guard let self, self.artURL == url else { return }
        let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        self.artwork = art
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = art
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
      }
    }
    artTask = task
    task.resume()
  }

  private func clear() {
    items = []
    artTask?.cancel()
    artTask = nil
    artwork = nil
    artURL = nil
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    hideCommands()
  }


  private func showCommands(_ kind: String) {
    if shownKind == kind { return }
    hideCommands()
    shownKind = kind
    let center = MPRemoteCommandCenter.shared()
    func on(_ command: MPRemoteCommand, _ handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
      command.isEnabled = true
      targets.append((command, command.addTarget(handler: handler)))
    }
    on(center.playCommand) { [weak self] _ in
      self?.send("play")
      return .success
    }
    on(center.pauseCommand) { [weak self] _ in
      self?.send("pause")
      return .success
    }
    on(center.togglePlayPauseCommand) { [weak self] _ in
      self?.send("toggle")
      return .success
    }
    on(center.nextTrackCommand) { [weak self] _ in
      self?.send("next")
      return .success
    }
    on(center.previousTrackCommand) { [weak self] _ in
      self?.send("previous")
      return .success
    }
    on(center.changePlaybackPositionCommand) { [weak self] event in
      guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      self?.send("seek", Int(e.positionTime * 1000))
      return .success
    }
    if kind == "book" {
      center.skipBackwardCommand.preferredIntervals = [30]
      center.skipForwardCommand.preferredIntervals = [30]
      on(center.skipBackwardCommand) { [weak self] _ in
        self?.send("seekBy", -30)
        return .success
      }
      on(center.skipForwardCommand) { [weak self] _ in
        self?.send("seekBy", 30)
        return .success
      }
      center.changePlaybackRateCommand.supportedPlaybackRates = [0.75, 1, 1.25, 1.5, 1.75, 2]
      on(center.changePlaybackRateCommand) { [weak self] event in
        guard let e = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
        self?.send("speed", Double(e.playbackRate))
        return .success
      }
    } else {
      center.likeCommand.localizedTitle = "Like"
      center.likeCommand.localizedShortTitle = "Like"
      on(center.likeCommand) { [weak self] _ in
        self?.send("like")
        return .success
      }
      on(center.changeRepeatModeCommand) { [weak self] event in
        guard let e = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
        let mode: Int
        switch e.repeatType {
        case .one: mode = 1
        case .all: mode = 2
        default: mode = 0
        }
        self?.send("repeat", mode)
        return .success
      }
      on(center.changeShuffleModeCommand) { [weak self] event in
        guard let e = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
        self?.send("shuffle", e.shuffleType != .off)
        return .success
      }
    }
  }

  private func hideCommands() {
    for (command, target) in targets {
      command.removeTarget(target)
      command.isEnabled = false
    }
    targets = []
    shownKind = nil
  }
}
