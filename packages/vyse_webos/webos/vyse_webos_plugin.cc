
#include "include/vyse_webos/vyse_webos_plugin.h"

#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar.h>
#include <flutter/standard_method_codec.h>
#include <flutter_webos.h>

#include <NDL/NDL_media.h>
#include <dlfcn.h>
#include <glib.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <utility>

#pragma weak NDL_MediaInitWithWindowId
#pragma weak NDL_MediaSetPlayer
#pragma weak NDL_MediaMuteDisplay

#ifdef VYSE_HAVE_NDL_SET_DISPLAY_WINDOW
#pragma weak NDL_MediaSetDisplayWindow
#endif

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

typedef flutter::MethodCall<EncodableValue> Call;
typedef std::unique_ptr<flutter::MethodResult<EncodableValue>> Reply;

constexpr int kSlots = 3;

constexpr char kWantsBack[] = "_WEBOS_ACCESS_POLICY_KEYS_BACK";

struct Slot {
  bool started = false;
  bool loaded = false;
  int64_t owner = 0;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> methods;
  std::unique_ptr<flutter::EventChannel<EncodableValue>> events;
  std::unique_ptr<flutter::EventSink<EncodableValue>> sink;
};

class VyseWebosPlugin;
VyseWebosPlugin* g_plugin = nullptr;

std::string MemoryInUse() {
  FILE* status = std::fopen("/proc/self/status", "re");
  if (status == nullptr) return "?";
  char line[160];
  std::string rss = "?";
  while (std::fgets(line, sizeof line, status) != nullptr) {
    if (std::strncmp(line, "VmRSS:", 6) == 0) {
      const char* at = line + 6;
      while (*at == ' ' || *at == '\t') ++at;
      rss = at;
      while (!rss.empty() && (rss.back() == '\n' || rss.back() == ' ')) rss.pop_back();
      break;
    }
  }
  std::fclose(status);
  return rss;
}

std::string Shortened(const std::string& text) {
  std::string out;
  size_t at = 0;
  while (at < text.size()) {
    const size_t scheme = text.find("://", at);
    if (scheme == std::string::npos) {
      out += text.substr(at);
      break;
    }
    size_t host_end = text.find_first_of("/?\"' ", scheme + 3);
    if (host_end == std::string::npos) host_end = text.size();
    out += text.substr(at, host_end - at);
    size_t end = text.find_first_of("\"' ", host_end);
    if (end == std::string::npos) end = text.size();
    if (end > host_end) out += "/...";
    at = end;
  }
  return out;
}

void Note(int slot, const std::string& what) {
  std::fprintf(stderr, "[vyse_webos] player %d: %s (memory in use: %s)\n", slot, what.c_str(),
               MemoryInUse().c_str());
}

void NoteEvent(int slot, const char* json) {
  static std::atomic<int> told{0};
  if (std::strstr(json, "currentTime") != nullptr) return;
  const int n = ++told;
  if (n > 400) return;
  std::string text(json);
  if (text.size() > 600) text = text.substr(0, 600) + "...";
  std::fprintf(stderr, "[vyse_webos] player %d says: %s%s\n", slot, Shortened(text).c_str(),
               n == 400 ? " (and no more of what it says from here on)" : "");
}

std::mutex g_queue_mutex;
std::deque<std::pair<int, std::string>> g_queue;
bool g_drain_scheduled = false;
GMainContext* g_main_context = nullptr;

gboolean DrainOnMainLoop(gpointer);

void Enqueue(int slot, const char* json) {
  if (json == nullptr) return;
  NoteEvent(slot, json);
  std::lock_guard<std::mutex> lock(g_queue_mutex);
  g_queue.emplace_back(slot, std::string(json));
  if (g_drain_scheduled || g_main_context == nullptr) return;
  g_drain_scheduled = true;
  GSource* source = g_idle_source_new();
  g_source_set_callback(source, DrainOnMainLoop, nullptr, nullptr);
  g_source_attach(source, g_main_context);
  g_source_unref(source);
}

void OnSlot0(char* json) { Enqueue(0, json); }
void OnSlot1(char* json) { Enqueue(1, json); }
void OnSlot2(char* json) { Enqueue(2, json); }

void (*const kOnSlot[kSlots])(char*) = {OnSlot0, OnSlot1, OnSlot2};

std::atomic<int> g_holder{-1};
void OnShared(char* json) {
  const int slot = g_holder.load();
  if (slot >= 0) Enqueue(slot, json);
}

bool HasInitWithWindowId() { return &NDL_MediaInitWithWindowId != nullptr; }
bool HasPlayers() { return &NDL_MediaSetPlayer != nullptr; }
bool HasMuteDisplay() { return &NDL_MediaMuteDisplay != nullptr; }

bool HasDisplayWindow() {
#ifdef VYSE_HAVE_NDL_SET_DISPLAY_WINDOW
  return &NDL_MediaSetDisplayWindow != nullptr;
#else
  return false;
#endif
}

void UseWindowForOlderLibrary(const std::string& window) {
  static void (*use)(const char*) = nullptr;
  static bool looked = false;
  if (!looked) {
    looked = true;
    use = reinterpret_cast<void (*)(const char*)>(dlsym(RTLD_DEFAULT, "VyseSdlUseWindow"));
    if (use != nullptr) {
      std::fprintf(stderr, "[vyse_webos] the media library's SDL: VyseTV's stand-in, there from the start\n");
      use(window.c_str());
      return;
    }
    if (void* sdl = dlopen("libSDL2-2.0.so.0", RTLD_NOW | RTLD_NOLOAD)) {
      std::fprintf(stderr, "[vyse_webos] the TV's own SDL is loaded already: the media library may get no window\n");
      dlclose(sdl);
    }
    std::string path = "libvyse_sdl.so";
    Dl_info self{};
    if (dladdr(reinterpret_cast<void*>(&UseWindowForOlderLibrary), &self) != 0 &&
        self.dli_fname != nullptr) {
      const std::string here(self.dli_fname);
      const size_t slash = here.rfind('/');
      if (slash != std::string::npos) path = here.substr(0, slash + 1) + "libvyse_sdl.so";
    }
    void* standin = dlopen(path.c_str(), RTLD_NOW | RTLD_GLOBAL);
    if (standin == nullptr) standin = dlopen("libvyse_sdl.so", RTLD_NOW | RTLD_GLOBAL);
    if (standin != nullptr) {
      use = reinterpret_cast<void (*)(const char*)>(dlsym(standin, "VyseSdlUseWindow"));
    }
    std::fprintf(stderr, "[vyse_webos] the media library's SDL: %s\n",
                 use != nullptr ? "VyseTV's stand-in" : dlerror());
  }
  if (use != nullptr) use(window.c_str());
}

void CheckMediaLibrary() {
  static bool checked = false;
  if (checked) return;
  checked = true;
  void* media = dlopen("libNDL_media_impl.so.1", RTLD_NOW | RTLD_LOCAL);
  if (media == nullptr) {
    const char* why = dlerror();
    std::fprintf(stderr, "[vyse_webos] LG's media library does not load with every name it uses: %s\n",
                 why != nullptr ? why : "(no reason given)");
  } else {
    std::fprintf(stderr, "[vyse_webos] LG's media library loads, every name it uses found\n");
  }
  void* sdl = dlopen("libSDL2-2.0.so.0", RTLD_LAZY | RTLD_NOLOAD);
  if (sdl == nullptr) {
    std::fprintf(stderr, "[vyse_webos] no SDL in the app (this TV's media library does not use it)\n");
    return;
  }
  Dl_info where{};
  void* one = dlsym(sdl, "SDL_GetWindowSize");
  const bool found = one != nullptr && dladdr(one, &where) != 0 && where.dli_fname != nullptr;
  const bool ours = dlsym(sdl, "VyseSdlUseWindow") != nullptr;
  std::fprintf(stderr, "[vyse_webos] the media library's SDL: %s (%s)\n",
               ours ? "VyseTV's stand-in" : "THE TV'S OWN: it gives no window",
               found ? where.dli_fname : "?");
  dlclose(sdl);
}

bool HasExportedWindows() {
  void* lib = dlopen("libwayland-webos-client.so.1", RTLD_LAZY | RTLD_NOLOAD);
  if (lib == nullptr) lib = dlopen("libwayland-webos-client.so.1", RTLD_LAZY);
  if (lib == nullptr) return false;
  const bool has = dlsym(lib, "wl_webos_foreign_interface") != nullptr;
  dlclose(lib);
  return has;
}

std::string LastError() {
  std::ostringstream out;
  out << NDL_MediaGetError();
  return out.str();
}

const EncodableValue* Find(const EncodableValue* args, const char* key) {
  if (args == nullptr) return nullptr;
  const EncodableMap* map = std::get_if<EncodableMap>(args);
  if (map == nullptr) return nullptr;
  auto it = map->find(EncodableValue(std::string(key)));
  return it == map->end() ? nullptr : &it->second;
}

std::string TextArg(const EncodableValue* args, const char* key) {
  const EncodableValue* v = Find(args, key);
  if (v == nullptr) return std::string();
  const std::string* s = std::get_if<std::string>(v);
  return s == nullptr ? std::string() : *s;
}

int64_t IntArg(const EncodableValue* args, const char* key, int64_t fallback) {
  const EncodableValue* v = Find(args, key);
  if (v == nullptr) return fallback;
  if (const int32_t* i = std::get_if<int32_t>(v)) return *i;
  if (const int64_t* l = std::get_if<int64_t>(v)) return *l;
  if (const double* d = std::get_if<double>(v)) return static_cast<int64_t>(*d);
  return fallback;
}

double NumberArg(const EncodableValue* args, const char* key, double fallback) {
  const EncodableValue* v = Find(args, key);
  if (v == nullptr) return fallback;
  if (const double* d = std::get_if<double>(v)) return *d;
  if (const int32_t* i = std::get_if<int32_t>(v)) return static_cast<double>(*i);
  if (const int64_t* l = std::get_if<int64_t>(v)) return static_cast<double>(*l);
  return fallback;
}

bool FlagArg(const EncodableValue* args, const char* key, bool fallback) {
  const EncodableValue* v = Find(args, key);
  if (v == nullptr) return fallback;
  const bool* b = std::get_if<bool>(v);
  return b == nullptr ? fallback : *b;
}

class VyseWebosPlugin : public flutter::Plugin {
 public:
  VyseWebosPlugin(flutter::PluginRegistrar* registrar, FlutterDesktopViewRef view)
      : view_(view) {
    g_plugin = this;
    {
      std::lock_guard<std::mutex> lock(g_queue_mutex);
      if (g_main_context == nullptr) {
        g_main_context = g_main_context_ref_thread_default();
      }
    }

    const flutter::StandardMethodCodec* codec =
        &flutter::StandardMethodCodec::GetInstance();
    for (int i = 0; i < kSlots; ++i) {
      const std::string name = "vyse/webos_media/" + std::to_string(i);
      slots_[i].methods =
          std::make_unique<flutter::MethodChannel<EncodableValue>>(
              registrar->messenger(), name, codec);
      slots_[i].methods->SetMethodCallHandler(
          [this, i](const Call& call, Reply reply) {
            HandleMedia(i, call, std::move(reply));
          });

      slots_[i].events =
          std::make_unique<flutter::EventChannel<EncodableValue>>(
              registrar->messenger(), name + "/events", codec);
      slots_[i].events->SetStreamHandler(
          std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
              [this, i](const EncodableValue*,
                        std::unique_ptr<flutter::EventSink<EncodableValue>>&&
                            sink)
                  -> std::unique_ptr<
                         flutter::StreamHandlerError<EncodableValue>> {
                slots_[i].sink = std::move(sink);
                return nullptr;
              },
              [this, i](const EncodableValue*)
                  -> std::unique_ptr<
                         flutter::StreamHandlerError<EncodableValue>> {
                slots_[i].sink = nullptr;
                return nullptr;
              }));
    }

    window_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
        registrar->messenger(), "vyse/webos_window", codec);
    window_->SetMethodCallHandler([this](const Call& call, Reply reply) {
      HandleWindow(call, std::move(reply));
    });

    if (view_ != nullptr) {
      FlutterDesktopViewSetWindowProperty(view_, kWantsBack, "true");
      FlutterDesktopViewAddListener(
          view_, "appLifecycleState",
          [](const std::string& state) {
            if (g_plugin != nullptr) g_plugin->AppStateChanged(state);
          });
    }
  }

  ~VyseWebosPlugin() override {
    for (int i = 0; i < kSlots; ++i) {
      if (slots_[i].loaded && SelectQuietly(i)) NDL_MediaUnload();
      slots_[i].loaded = false;
      slots_[i].sink = nullptr;
    }
    if (g_plugin == this) g_plugin = nullptr;
  }

  void Drain() {
    std::deque<std::pair<int, std::string>> waiting;
    {
      std::lock_guard<std::mutex> lock(g_queue_mutex);
      g_drain_scheduled = false;
      waiting.swap(g_queue);
    }
    for (const auto& item : waiting) {
      const int slot = item.first;
      if (slot < 0 || slot >= kSlots || !slots_[slot].sink) continue;
      Send(slot, "media", "json", item.second);
    }
  }

  void AppStateChanged(const std::string& state) {
    for (int i = 0; i < kSlots; ++i) {
      if (slots_[i].sink) Send(i, "app", "state", state);
    }
  }

 private:
  void Send(int slot, const char* name, const char* key,
            const std::string& text) {
    EncodableMap data;
    data[EncodableValue(std::string(key))] = EncodableValue(text);
    EncodableMap event;
    event[EncodableValue(std::string("type"))] =
        EncodableValue(std::string("event"));
    event[EncodableValue(std::string("name"))] =
        EncodableValue(std::string(name));
    event[EncodableValue(std::string("data"))] = EncodableValue(data);
    slots_[slot].sink->Success(EncodableValue(event));
  }

  bool SelectQuietly(int slot) {
    if (!HasPlayers()) return holder_ == slot;
    return NDL_MediaSetPlayer(slot) == 0;
  }

  bool Select(int slot, Reply& reply) {
    if (SelectQuietly(slot)) return true;
    if (!HasPlayers()) {
      reply->Error("NO_PLAYER", "The TV's one player is playing something else");
    } else {
      reply->Error("NO_PLAYER", "The TV gave no player: " + LastError());
    }
    return false;
  }

  void TakeTheOnePlayer(int index) {
    if (holder_ >= 0 && holder_ != index) {
      Slot& other = slots_[holder_];
      if (other.loaded) {
        NDL_MediaUnload();
        other.loaded = false;
        if (other.sink) Send(holder_, "taken", "by", std::to_string(index));
      }
    }
    holder_ = index;
    g_holder.store(index);
  }

  void HandleMedia(int index, const Call& call, Reply reply) {
    Slot& slot = slots_[index];
    const std::string& method = call.method_name();
    const EncodableValue* args = call.arguments();

    if (method == "initialize") {
      slot.owner = IntArg(args, "instanceId", 0);
      reply->Success(EncodableValue(true));
      return;
    }

    if (method == "capabilities") {
      EncodableMap has;
      has[EncodableValue(std::string("initWithWindowId"))] =
          EncodableValue(HasInitWithWindowId());
      has[EncodableValue(std::string("players"))] = EncodableValue(HasPlayers());
      has[EncodableValue(std::string("muteDisplay"))] =
          EncodableValue(HasMuteDisplay());
      has[EncodableValue(std::string("displayWindow"))] =
          EncodableValue(HasDisplayWindow());
      has[EncodableValue(std::string("exportedWindows"))] =
          EncodableValue(HasExportedWindows());
      Note(index, std::string("this TV has: window ids ") + (HasInitWithWindowId() ? "yes" : "no") +
                      ", players " + (HasPlayers() ? "yes" : "no (one, shared)") +
                      ", mute display " + (HasMuteDisplay() ? "yes" : "no") +
                      ", exported windows " + (HasExportedWindows() ? "yes" : "no"));
      reply->Success(EncodableValue(has));
      return;
    }

    if (method == "dispose") {
      const int64_t who = IntArg(args, "instanceId", 0);
      if (who == slot.owner) {
        if (slot.loaded && SelectQuietly(index)) NDL_MediaUnload();
        slot.loaded = false;
        slot.owner = 0;
      }
      reply->Success();
      return;
    }

    if (method == "load") {
      const std::string uri = TextArg(args, "uri");
      const std::string payload = TextArg(args, "payload");
      const std::string window = TextArg(args, "windowId");
      if (uri.empty()) {
        reply->Error("NO_ADDRESS", "Nothing to open");
        return;
      }
      Note(index, "to open " + Shortened(uri) + " in window " + (window.empty() ? "(none: sound alone)" : window));
      if (!HasInitWithWindowId()) {
        UseWindowForOlderLibrary(window);
        CheckMediaLibrary();
      }
      const bool one_player = !HasPlayers();
      if (one_player) {
        TakeTheOnePlayer(index);
        Note(index, "has the TV's one player");
      } else {
        const bool selected = Select(index, reply);
        Note(index, std::string("NDL_MediaSetPlayer: ") + (selected ? "yes" : "no, " + LastError()));
        if (!selected) return;
      }
      bool& started = one_player ? one_player_started_ : slot.started;
      if (!started) {
        const bool with_id = !window.empty() && HasInitWithWindowId();
        Note(index, with_id ? "NDL_MediaInitWithWindowId..." : "NDL_MediaInit...");
        const int failed = with_id ? NDL_MediaInitWithWindowId(0, window.c_str()) : NDL_MediaInit(0);
        Note(index, std::string(with_id ? "NDL_MediaInitWithWindowId: " : "NDL_MediaInit: ") +
                        (failed == 0 ? "started" : "FAILED, " + LastError()));
        if (failed != 0) {
          reply->Error("NO_PLAYER", "The TV's player did not start: " + LastError());
          return;
        }
        if (NDL_MediaSubscribeEvents(one_player ? OnShared : kOnSlot[index]) != 0) {
          Note(index, "NDL_MediaSubscribeEvents: no events, " + LastError());
        }
        started = true;
      } else if (slot.loaded) {
        NDL_MediaUnload();
        Note(index, "NDL_MediaUnload (the one before)");
      }
      slot.loaded = false;
      Note(index, "NDL_MediaLoadWithOption, with " + Shortened(payload));
      if (NDL_MediaLoadWithOption(uri.c_str(), payload.c_str()) != 0) {
        Note(index, "NDL_MediaLoadWithOption: FAILED, " + LastError());
        reply->Error("LOAD_FAILED", LastError());
        return;
      }
      Note(index, "NDL_MediaLoadWithOption: loading");
      slot.loaded = true;
      reply->Success();
      return;
    }

    if (method == "unload") {
      if (slot.loaded && SelectQuietly(index)) NDL_MediaUnload();
      slot.loaded = false;
      reply->Success();
      return;
    }

    if (!slot.loaded) {
      if (method == "position") {
        reply->Success(EncodableValue(static_cast<int64_t>(-1)));
      } else {
        reply->Success();
      }
      return;
    }
    if (!Select(index, reply)) return;

    int failed = 0;
    if (method == "play") {
      failed = NDL_MediaPlay();
    } else if (method == "pause") {
      failed = NDL_MediaPause();
    } else if (method == "seek") {
      failed = NDL_MediaSeekTo(IntArg(args, "positionMs", 0));
    } else if (method == "setRate") {
      failed = NDL_MediaSetPlaybackRate(NumberArg(args, "rate", 1.0));
    } else if (method == "selectTrack") {
      const std::string type = TextArg(args, "type");
      failed = NDL_MediaSelectTrack(type.c_str(),
                                    static_cast<int>(IntArg(args, "index", 0)));
    } else if (method == "setSubtitleEnable") {
      failed = NDL_MediaSetSubtitleEnable(FlagArg(args, "enable", false));
    } else if (method == "setSubtitleSync") {
      failed = NDL_MediaSetSubtitleSync(static_cast<int>(IntArg(args, "ms", 0)));
    } else if (method == "muteDisplay") {
      if (HasMuteDisplay()) failed = NDL_MediaMuteDisplay(FlagArg(args, "mute", false));
    } else if (method == "setDisplayWindow") {
#ifdef VYSE_HAVE_NDL_SET_DISPLAY_WINDOW
      if (HasDisplayWindow()) {
        failed = NDL_MediaSetDisplayWindow(static_cast<int>(IntArg(args, "x", 0)),
                                           static_cast<int>(IntArg(args, "y", 0)),
                                           static_cast<int>(IntArg(args, "w", 0)),
                                           static_cast<int>(IntArg(args, "h", 0)),
                                           static_cast<int>(IntArg(args, "flag", 0)));
      }
#endif
    } else if (method == "position") {
      const long long at = NDL_MediaGetCurrentPosition();
      reply->Success(EncodableValue(static_cast<int64_t>(at)));
      return;
    } else {
      reply->NotImplemented();
      return;
    }

    if (method == "play" || method == "pause" || method == "muteDisplay" || failed != 0) {
      Note(index, method + ": " + (failed == 0 ? "done" : "FAILED, " + LastError()));
    }
    if (failed != 0) {
      reply->Error("COMMAND_FAILED", method + ": " + LastError());
    } else {
      reply->Success();
    }
  }

  void HandleWindow(const Call& call, Reply reply) {
    if (call.method_name() == "setProperty") {
      const std::string name = TextArg(call.arguments(), "name");
      const std::string value = TextArg(call.arguments(), "value");
      if (view_ == nullptr || name.empty()) {
        reply->Error("NO_WINDOW", "There is no window to set it on");
        return;
      }
      FlutterDesktopViewSetWindowProperty(view_, name.c_str(), value.c_str());
      reply->Success();
      return;
    }
    reply->NotImplemented();
  }

  FlutterDesktopViewRef view_;
  Slot slots_[kSlots];
  int holder_ = -1;
  bool one_player_started_ = false;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> window_;
};

gboolean DrainOnMainLoop(gpointer) {
  if (g_plugin != nullptr) {
    g_plugin->Drain();
  } else {
    std::lock_guard<std::mutex> lock(g_queue_mutex);
    g_drain_scheduled = false;
    g_queue.clear();
  }
  return G_SOURCE_REMOVE;
}

}

void VyseWebosPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  flutter::PluginRegistrar* wrapper =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrar>(registrar);
  wrapper->AddPlugin(std::make_unique<VyseWebosPlugin>(
      wrapper, FlutterDesktopPluginRegistrarGetView(registrar)));
}
