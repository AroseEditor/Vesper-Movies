import Foundation
import Libmpv

class MpvAudioPlayerCore: MpvPlayerCoreBase {

  func initialize() -> Bool {
    guard !isInitialized else {
      MpvLog.debug("[MpvAudioPlayerCore] Already initialized")
      return true
    }

    let created = createMpvContext { [self] mpv in
      checkError(mpv_set_option_string(mpv, "vid", "no"))
      checkError(mpv_set_option_string(mpv, "audio-display", "no"))
      checkError(mpv_set_option_string(mpv, "force-window", "no"))
      checkError(mpv_set_option_string(mpv, "gapless-audio", "weak"))
      checkError(mpv_set_option_string(mpv, "keep-open", "yes"))
    }
    guard created else { return false }

    isInitialized = true
    MpvLog.debug("[MpvAudioPlayerCore] Initialized successfully")
    return true
  }

  func dispose() {
    guard beginDisposal() else { return }

    disposeSharedState(destroySynchronously: false)
    isInitialized = false
    MpvLog.debug("[MpvAudioPlayerCore] Disposed")
  }

  deinit {
    dispose()
  }
}
