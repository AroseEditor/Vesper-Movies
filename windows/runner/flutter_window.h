#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>
#include <string>
#include <vector>

#include "gamepads.h"
#include "now_playing.h"
#include "win32_window.h"

class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  flutter::DartProject project_;

  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> taskbar_channel_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> process_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> fonts_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> folders_channel_;
  std::unique_ptr<Gamepads> gamepads_;
  std::unique_ptr<NowPlaying> now_playing_;
  HANDLE kill_job_ = nullptr;
  HICON badge_icon_ = nullptr;
  void SetBadge(const std::vector<uint8_t>* rgba, int width, int height, const std::wstring& label);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
  HBRUSH top_brush_ = nullptr;
  HBRUSH view_brush_ = nullptr;
  int dark_frame_ = -1;
  void SetBackground(COLORREF color);
  void ApplyDarkFrame();
};

#endif
