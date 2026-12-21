#ifndef MPV_PLAYER_H_
#define MPV_PLAYER_H_

#include <Windows.h>
#include <flutter/encodable_value.h>
#include <mpv/client.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "../../../shared/mpv/mpv_player_common.h"

namespace mpv {
struct InnerWindowSubclassState;

inline constexpr DWORD kVideoHostWindowStyle = WS_CHILD | WS_CLIPSIBLINGS | WS_DISABLED;

class MpvPlayer {
 public:
  using EventCallback = std::function<void(const flutter::EncodableValue&)>;

  explicit MpvPlayer(bool audio_only = false);
  ~MpvPlayer();

  bool Initialize(HWND view);

  void Dispose();

  bool IsInitialized() const { return mpv_ != nullptr; }

  void Command(const std::vector<std::string>& args);

  using StatusCallback = vyse::mpv_common::StatusCallback;
  using CommandCallback = vyse::mpv_common::CommandCallback;
  using GetPropertyCallback = vyse::mpv_common::GetPropertyCallback;

  void CommandAsync(const std::vector<std::string>& args, CommandCallback callback);

  void SetProperty(const std::string& name, const std::string& value);

  void SetPropertyAsync(const std::string& name, const std::string& value, StatusCallback callback);

  void GetPropertyAsync(const std::string& name, GetPropertyCallback callback);

  void ObserveProperty(const std::string& name, const std::string& format, int id);

  HWND GetHwnd() const { return hwnd_; }

  void SetRect(RECT rect, double device_pixel_ratio);

  void SetVisible(bool visible);

  void SetLogLevel(const std::string& level);

  void SetEventCallback(EventCallback callback);

  void NotifyPowerSuspend();
  void NotifyPowerResume();

  void NotifyDisplayChange(WPARAM wparam, LPARAM lparam);

 private:
  friend class MpvPlayerPropertyContractTestPeer;

  void StartEventLoop();
  void StopEventLoop();
  void EventLoop();
  void HandleMpvEvent(mpv_event* event);
  void SendPropertyChange(const char* name, mpv_node* data);
  void SendActiveSourceEvent(const std::string& name);
  void SendPlaybackRestartEvent(const double* position_seconds);
  void SendEvent(const std::string& name, const flutter::EncodableMap& data = {});
  void DeliverEvent(flutter::EncodableValue message, bool is_log_message);
  void ReleaseHeldEvents();
  void MaybeRunAudioRecovery();
  void TryAudioReload(const char* reason, int attempt, uint64_t request_generation);
  void LogRecovery(const std::string& text);
  void LogHdrPipelineOnce();
  void EnsureMpvInnerSubclassed();
  void DetachMpvInnerSubclass();

  const bool audio_only_;
  mpv_handle* mpv_ = nullptr;
  HWND hwnd_ = nullptr;
  HWND forward_target_view_ = nullptr;
  std::mutex inner_subclass_mutex_;
  std::shared_ptr<InnerWindowSubclassState> inner_subclass_;

  std::thread event_thread_;
  std::atomic<bool> running_{false};
  EventCallback event_callback_;
  std::mutex callback_mutex_;
  vyse::mpv_common::AudioRecoveryState audio_recovery_;
  bool audio_output_failed_ = false;

  vyse::mpv_common::AsyncRequestRegistry pending_requests_;
  vyse::mpv_common::PropertyObservationRegistry observed_properties_;
  vyse::mpv_common::ErrorEndFileHold<flutter::EncodableValue> held_events_;
  int64_t active_source_id_ = 0;
  bool has_active_source_id_ = false;

  bool hdr_enabled_ = true;
  bool adreno_tone_map_workaround_ = false;
  bool hdr_config_logged_ = false;

  void SetHDREnabled(bool enabled, StatusCallback callback = nullptr);
};

}

#endif
