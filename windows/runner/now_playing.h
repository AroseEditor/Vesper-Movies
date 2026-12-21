#ifndef RUNNER_NOW_PLAYING_H_
#define RUNNER_NOW_PLAYING_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

class NowPlaying {
 public:
  NowPlaying(flutter::BinaryMessenger* messenger, HWND window);
  ~NowPlaying();

  NowPlaying(const NowPlaying&) = delete;
  NowPlaying& operator=(const NowPlaying&) = delete;

  static constexpr UINT kMessage = WM_APP + 0x561;
  static constexpr WPARAM kSeek = 100;

  void OnMessage(WPARAM what, LPARAM value);

 private:
  struct Item {
    std::string title, artist, album, art;
  };
  struct Controls;

  bool Ready();
  void Update(const flutter::EncodableMap& state);
  void Clear();
  void Send(const char* method, flutter::EncodableValue args = flutter::EncodableValue());

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<Controls> controls_;
  std::vector<Item> items_;
  std::string shown_;
  bool showing_ = false;
  bool failed_ = false;
};

#endif
