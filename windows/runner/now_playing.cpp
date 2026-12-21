#include "now_playing.h"

#include <flutter/standard_method_codec.h>
#include <systemmediatransportcontrolsinterop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Storage.Streams.h>

#include <chrono>
#include <utility>

namespace {

using winrt::Windows::Foundation::TimeSpan;
using winrt::Windows::Foundation::Uri;
using winrt::Windows::Media::MediaPlaybackStatus;
using winrt::Windows::Media::MediaPlaybackType;
using winrt::Windows::Media::PlaybackPositionChangeRequestedEventArgs;
using winrt::Windows::Media::SystemMediaTransportControls;
using winrt::Windows::Media::SystemMediaTransportControlsButton;
using winrt::Windows::Media::SystemMediaTransportControlsButtonPressedEventArgs;
using winrt::Windows::Media::SystemMediaTransportControlsTimelineProperties;
using winrt::Windows::Storage::Streams::RandomAccessStreamReference;

const flutter::EncodableValue* Find(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

std::string Text(const flutter::EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text ? *text : std::string();
}

int64_t Number(const flutter::EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  if (!value) return 0;
  if (const auto* i = std::get_if<int32_t>(value)) return *i;
  if (const auto* l = std::get_if<int64_t>(value)) return *l;
  if (const auto* d = std::get_if<double>(value)) return static_cast<int64_t>(*d);
  return 0;
}

bool Flag(const flutter::EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* flag = value ? std::get_if<bool>(value) : nullptr;
  return flag && *flag;
}

TimeSpan Ms(int64_t ms) {
  return std::chrono::duration_cast<TimeSpan>(std::chrono::milliseconds(ms < 0 ? 0 : ms));
}

bool IsWebAddress(const std::string& text) {
  return text.rfind("https://", 0) == 0 || text.rfind("http://", 0) == 0;
}

}

struct NowPlaying::Controls {
  SystemMediaTransportControls smtc{nullptr};
  winrt::event_token pressed{};
  winrt::event_token seek{};
};

NowPlaying::NowPlaying(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window), controls_(std::make_unique<Controls>()) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "vyse/now_playing", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "update") {
          if (const auto* state = std::get_if<flutter::EncodableMap>(call.arguments())) Update(*state);
          result->Success();
        } else if (call.method_name() == "clear") {
          Clear();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

NowPlaying::~NowPlaying() {
  channel_->SetMethodCallHandler(nullptr);
  Clear();
  if (controls_->smtc) {
    try {
      controls_->smtc.ButtonPressed(controls_->pressed);
      controls_->smtc.PlaybackPositionChangeRequested(controls_->seek);
    } catch (...) {
    }
  }
}

bool NowPlaying::Ready() {
  if (controls_->smtc) return true;
  if (failed_) return false;
  try {
    const auto interop =
        winrt::get_activation_factory<SystemMediaTransportControls, ISystemMediaTransportControlsInterop>();
    winrt::check_hresult(interop->GetForWindow(
        window_, winrt::guid_of<SystemMediaTransportControls>(), winrt::put_abi(controls_->smtc)));
    const HWND window = window_;
    controls_->pressed = controls_->smtc.ButtonPressed(
        [window](const SystemMediaTransportControls&,
                 const SystemMediaTransportControlsButtonPressedEventArgs& args) {
          ::PostMessage(window, kMessage, static_cast<WPARAM>(args.Button()), 0);
        });
    controls_->seek = controls_->smtc.PlaybackPositionChangeRequested(
        [window](const SystemMediaTransportControls&, const PlaybackPositionChangeRequestedEventArgs& args) {
          const auto ms =
              std::chrono::duration_cast<std::chrono::milliseconds>(args.RequestedPlaybackPosition()).count();
          ::PostMessage(window, kMessage, kSeek, static_cast<LPARAM>(ms));
        });
    return true;
  } catch (...) {
    controls_->smtc = nullptr;
    failed_ = true;
    return false;
  }
}

void NowPlaying::Update(const flutter::EncodableMap& state) {
  if (const auto* value = Find(state, "items")) {
    if (const auto* list = std::get_if<flutter::EncodableList>(value)) {
      items_.clear();
      items_.reserve(list->size());
      for (const auto& entry : *list) {
        const auto* item = std::get_if<flutter::EncodableMap>(&entry);
        items_.push_back(item ? Item{Text(*item, "title"), Text(*item, "artist"), Text(*item, "album"),
                                     Text(*item, "art")}
                              : Item{});
      }
    }
  }
  const int64_t index = Number(state, "index");
  if (index < 0 || index >= static_cast<int64_t>(items_.size())) return Clear();
  if (!Ready()) return;
  const Item& item = items_[static_cast<size_t>(index)];
  const bool playing = Flag(state, "playing");
  const bool buffering = Flag(state, "buffering");
  const int64_t duration = Number(state, "durationMs");
  const int64_t position = Number(state, "positionMs");
  try {
    auto& smtc = controls_->smtc;
    if (!showing_) {
      smtc.IsEnabled(true);
      smtc.IsPlayEnabled(true);
      smtc.IsPauseEnabled(true);
      showing_ = true;
    }
    smtc.IsNextEnabled(Flag(state, "canNext"));
    smtc.IsPreviousEnabled(Flag(state, "canPrevious"));

    const std::string shown = item.title + '\n' + item.artist + '\n' + item.album + '\n' + item.art;
    if (shown != shown_) {
      shown_ = shown;
      auto updater = smtc.DisplayUpdater();
      updater.ClearAll();
      updater.Type(MediaPlaybackType::Music);
      auto music = updater.MusicProperties();
      music.Title(winrt::to_hstring(item.title));
      music.Artist(winrt::to_hstring(item.artist));
      music.AlbumTitle(winrt::to_hstring(item.album));
      if (IsWebAddress(item.art)) {
        try {
          updater.Thumbnail(RandomAccessStreamReference::CreateFromUri(Uri(winrt::to_hstring(item.art))));
        } catch (...) {
        }
      }
      updater.Update();
    }

    smtc.PlaybackStatus(playing ? (buffering ? MediaPlaybackStatus::Changing : MediaPlaybackStatus::Playing)
                                : MediaPlaybackStatus::Paused);

    SystemMediaTransportControlsTimelineProperties timeline;
    timeline.StartTime(Ms(0));
    timeline.MinSeekTime(Ms(0));
    timeline.EndTime(Ms(duration));
    timeline.MaxSeekTime(Ms(duration));
    timeline.Position(Ms(duration > 0 && position > duration ? duration : position));
    smtc.UpdateTimelineProperties(timeline);
  } catch (...) {
  }
}

void NowPlaying::Clear() {
  shown_.clear();
  if (!showing_ || !controls_->smtc) return;
  showing_ = false;
  try {
    auto& smtc = controls_->smtc;
    smtc.PlaybackStatus(MediaPlaybackStatus::Closed);
    auto updater = smtc.DisplayUpdater();
    updater.ClearAll();
    updater.Update();
    smtc.IsEnabled(false);
  } catch (...) {
  }
}

void NowPlaying::OnMessage(WPARAM what, LPARAM value) {
  if (what == kSeek) return Send("seek", flutter::EncodableValue(static_cast<int64_t>(value)));
  switch (static_cast<SystemMediaTransportControlsButton>(what)) {
    case SystemMediaTransportControlsButton::Play:
      return Send("play");
    case SystemMediaTransportControlsButton::Pause:
    case SystemMediaTransportControlsButton::Stop:
      return Send("pause");
    case SystemMediaTransportControlsButton::Next:
      return Send("next");
    case SystemMediaTransportControlsButton::Previous:
      return Send("previous");
    default:
      return;
  }
}

void NowPlaying::Send(const char* method, flutter::EncodableValue args) {
  if (channel_) channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(std::move(args)));
}
