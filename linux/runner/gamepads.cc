#include "gamepads.h"

#include <errno.h>
#include <fcntl.h>
#include <glib-unix.h>
#include <linux/joystick.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <iterator>
#include <string>

static constexpr int kDevices = 8;

struct VyseGamepadDevice {
  VyseGamepads* owner = nullptr;
  int index = 0;
  int fd = -1;
  guint watch = 0;
  std::string name;
  std::array<uint16_t, KEY_MAX - BTN_MISC + 1> buttons{};
  std::array<uint8_t, ABS_CNT> axes{};
  int button_count = 0;
  int axis_count = 0;
  bool xbox = false;
  bool z_triggers = false;
  bool gas_triggers = false;
  double x = 0, y = 0;
  double sent_x = 0, sent_y = 0;
  int hat_x = 0, hat_y = 0;
  bool lt = false, rt = false;
};

struct _VyseGamepads {
  FlMethodChannel* channel = nullptr;
  GtkWindow* window = nullptr;
  gulong active_handler = 0;
  guint scan_timer = 0;
  bool on = false;
  bool reported = false;
  std::string connected;
  VyseGamepadDevice pads[kDevices];
};

namespace {

void Send(VyseGamepads* self, const char* method, FlValue* args) {
  fl_method_channel_invoke_method(self->channel, method, args, nullptr, nullptr, nullptr);
}

void SendButton(VyseGamepads* self, const char* name, bool down) {
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "name", fl_value_new_string(name));
  fl_value_set_string_take(args, "down", fl_value_new_bool(down));
  Send(self, "button", args);
}

bool Active(VyseGamepads* self) { return self->window != nullptr && gtk_window_is_active(self->window); }

void LetGo(VyseGamepads* self) {
  for (VyseGamepadDevice& pad : self->pads) pad.sent_x = pad.sent_y = 0;
  Send(self, "reset", nullptr);
}

void ReportConnected(VyseGamepads* self) {
  const VyseGamepadDevice* first = nullptr;
  for (const VyseGamepadDevice& pad : self->pads) {
    if (pad.fd >= 0) {
      first = &pad;
      break;
    }
  }
  const std::string name = first ? (first->name.empty() ? "Game controller" : first->name) : "";
  if (self->reported && name == self->connected) return;
  self->reported = true;
  self->connected = name;
  g_autoptr(FlValue) args = name.empty() ? fl_value_new_null() : fl_value_new_string(name.c_str());
  Send(self, "connected", args);
}

const char* ButtonName(const VyseGamepadDevice& pad, int code) {
  switch (code) {
    case BTN_SOUTH:
      return "a";
    case BTN_EAST:
      return "b";
    case BTN_NORTH:
      return pad.xbox ? "x" : "y";
    case BTN_WEST:
      return pad.xbox ? "y" : "x";
    case BTN_TL:
      return "lb";
    case BTN_TR:
      return "rb";
    case BTN_TL2:
      return "lt";
    case BTN_TR2:
      return "rt";
    case BTN_SELECT:
      return "select";
    case BTN_START:
      return "start";
    case BTN_DPAD_UP:
      return "up";
    case BTN_DPAD_DOWN:
      return "down";
    case BTN_DPAD_LEFT:
      return "left";
    case BTN_DPAD_RIGHT:
      return "right";
    default:
      return nullptr;
  }
}

void Stick(VyseGamepadDevice& pad, bool init, bool active) {
  if (init) {
    pad.sent_x = pad.x;
    pad.sent_y = pad.y;
    return;
  }
  if (!active) return;
  if (std::fabs(pad.x - pad.sent_x) <= 0.02 && std::fabs(pad.y - pad.sent_y) <= 0.02) return;
  pad.sent_x = pad.x;
  pad.sent_y = pad.y;
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "x", fl_value_new_float(pad.x));
  fl_value_set_string_take(args, "y", fl_value_new_float(pad.y));
  Send(pad.owner, "stick", args);
}

void Hat(VyseGamepadDevice& pad, int& state, int value, const char* minus, const char* plus, bool quiet) {
  const int now = value > 16384 ? 1 : (value < -16384 ? -1 : 0);
  if (now == state) return;
  if (!quiet && state != 0) SendButton(pad.owner, state < 0 ? minus : plus, false);
  if (!quiet && now != 0) SendButton(pad.owner, now < 0 ? minus : plus, true);
  state = now;
}

void Trigger(VyseGamepadDevice& pad, bool& state, int value, const char* name, bool quiet) {
  const double t = (value + 32767) / 65534.0;
  const bool now = state ? t >= 0.25 : t > 0.5;
  if (now == state) return;
  state = now;
  if (!quiet) SendButton(pad.owner, name, now);
}

void OnAxis(VyseGamepadDevice& pad, int number, int value, bool init, bool active) {
  if (number < 0 || number >= pad.axis_count) return;
  const bool quiet = init || !active;
  switch (pad.axes[number]) {
    case ABS_X:
      pad.x = std::clamp(value / 32767.0, -1.0, 1.0);
      Stick(pad, init, active);
      break;
    case ABS_Y:
      pad.y = std::clamp(-value / 32767.0, -1.0, 1.0);
      Stick(pad, init, active);
      break;
    case ABS_HAT0X:
      Hat(pad, pad.hat_x, value, "left", "right", quiet);
      break;
    case ABS_HAT0Y:
      Hat(pad, pad.hat_y, value, "up", "down", quiet);
      break;
    case ABS_Z:
      if (pad.z_triggers) Trigger(pad, pad.lt, value, "lt", quiet);
      break;
    case ABS_RZ:
      if (pad.z_triggers) Trigger(pad, pad.rt, value, "rt", quiet);
      break;
    case ABS_BRAKE:
      if (pad.gas_triggers) Trigger(pad, pad.lt, value, "lt", quiet);
      break;
    case ABS_GAS:
      if (pad.gas_triggers) Trigger(pad, pad.rt, value, "rt", quiet);
      break;
    default:
      break;
  }
}

void OnButton(VyseGamepadDevice& pad, int number, bool down, bool quiet) {
  if (quiet || number < 0 || number >= pad.button_count) return;
  const char* name = ButtonName(pad, pad.buttons[number]);
  if (name) SendButton(pad.owner, name, down);
}

void Close(VyseGamepadDevice& pad) {
  if (pad.watch != 0) g_source_remove(pad.watch);
  pad.watch = 0;
  if (pad.fd >= 0) close(pad.fd);
  pad.fd = -1;
  pad.x = pad.y = pad.sent_x = pad.sent_y = 0;
  pad.hat_x = pad.hat_y = 0;
  pad.lt = pad.rt = false;
}

gboolean OnReadable(gint fd, GIOCondition condition, gpointer data) {
  VyseGamepadDevice& pad = *static_cast<VyseGamepadDevice*>(data);
  VyseGamepads* self = pad.owner;
  const bool active = Active(self);
  bool gone = (condition & (G_IO_ERR | G_IO_HUP)) != 0;
  while (!gone) {
    struct js_event event;
    const ssize_t n = read(fd, &event, sizeof(event));
    if (n == static_cast<ssize_t>(sizeof(event))) {
      const bool init = (event.type & JS_EVENT_INIT) != 0;
      const int type = event.type & ~JS_EVENT_INIT;
      if (type == JS_EVENT_BUTTON) OnButton(pad, event.number, event.value != 0, init || !active);
      if (type == JS_EVENT_AXIS) OnAxis(pad, event.number, event.value, init, active);
      continue;
    }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
    gone = true;
  }
  if (!gone) return G_SOURCE_CONTINUE;
  pad.watch = 0;
  Close(pad);
  LetGo(self);
  ReportConnected(self);
  return G_SOURCE_REMOVE;
}

bool Open(VyseGamepadDevice& pad) {
  char path[32];
  snprintf(path, sizeof(path), "/dev/input/js%d", pad.index);
  const int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) return false;

  char name[128] = "";
  if (ioctl(fd, JSIOCGNAME(sizeof(name)), name) < 0) name[0] = '\0';
  pad.name = name;
  unsigned char buttons = 0, axes = 0;
  if (ioctl(fd, JSIOCGBUTTONS, &buttons) < 0) buttons = 0;
  if (ioctl(fd, JSIOCGAXES, &axes) < 0) axes = 0;
  pad.button_count = std::min<int>(buttons, static_cast<int>(pad.buttons.size()));
  pad.axis_count = std::min<int>(axes, static_cast<int>(pad.axes.size()));
  pad.buttons.fill(0);
  pad.axes.fill(0);
  if (ioctl(fd, JSIOCGBTNMAP, pad.buttons.data()) < 0) {
    static const uint16_t kUsual[] = {BTN_A, BTN_B, BTN_X, BTN_Y, BTN_TL, BTN_TR, BTN_SELECT, BTN_START};
    std::copy(std::begin(kUsual), std::end(kUsual), pad.buttons.begin());
  }
  if (ioctl(fd, JSIOCGAXMAP, pad.axes.data()) < 0) {
    static const uint8_t kUsual[] = {ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ, ABS_HAT0X, ABS_HAT0Y};
    std::copy(std::begin(kUsual), std::end(kUsual), pad.axes.begin());
  }

  std::string lower = pad.name;
  std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  pad.xbox = lower.find("xbox") != std::string::npos || lower.find("x-box") != std::string::npos;
  auto has_button = [&pad](int code) {
    for (int i = 0; i < pad.button_count; i++) {
      if (pad.buttons[i] == code) return true;
    }
    return false;
  };
  auto has_axis = [&pad](int code) {
    for (int i = 0; i < pad.axis_count; i++) {
      if (pad.axes[i] == code) return true;
    }
    return false;
  };
  const bool trigger_buttons = has_button(BTN_TL2) || has_button(BTN_TR2);
  pad.z_triggers = !trigger_buttons && has_axis(ABS_RX) && has_axis(ABS_RY);
  pad.gas_triggers = !trigger_buttons;

  pad.fd = fd;
  pad.x = pad.y = pad.sent_x = pad.sent_y = 0;
  pad.hat_x = pad.hat_y = 0;
  pad.lt = pad.rt = false;
  pad.watch = g_unix_fd_add(fd, static_cast<GIOCondition>(G_IO_IN | G_IO_ERR | G_IO_HUP), OnReadable, &pad);
  return true;
}

gboolean OnScan(gpointer data) {
  auto* self = static_cast<VyseGamepads*>(data);
  bool found = false;
  for (VyseGamepadDevice& pad : self->pads) {
    if (pad.fd < 0 && Open(pad)) found = true;
  }
  if (found) ReportConnected(self);
  return G_SOURCE_CONTINUE;
}

void SetOn(VyseGamepads* self, bool on) {
  if (on == self->on) return;
  self->on = on;
  if (on) {
    OnScan(self);
    if (!self->reported) ReportConnected(self);
    self->scan_timer = g_timeout_add_seconds(2, OnScan, self);
    return;
  }
  if (self->scan_timer != 0) g_source_remove(self->scan_timer);
  self->scan_timer = 0;
  for (VyseGamepadDevice& pad : self->pads) Close(pad);
  self->reported = false;
  self->connected.clear();
}

void OnCall(FlMethodChannel* channel, FlMethodCall* call, gpointer data) {
  auto* self = static_cast<VyseGamepads*>(data);
  if (strcmp(fl_method_call_get_name(call), "enable") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  FlValue* args = fl_method_call_get_args(call);
  SetOn(self, args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(args));
  fl_method_call_respond_success(call, nullptr, nullptr);
}

void OnActiveChanged(GtkWindow* window, GParamSpec* spec, gpointer data) {
  auto* self = static_cast<VyseGamepads*>(data);
  if (self->on && !gtk_window_is_active(window)) LetGo(self);
}

}

VyseGamepads* vyse_gamepads_new(FlBinaryMessenger* messenger, GtkWindow* window) {
  auto* self = new VyseGamepads();
  for (int i = 0; i < kDevices; i++) {
    self->pads[i].owner = self;
    self->pads[i].index = i;
  }
  self->window = window;
  g_object_add_weak_pointer(G_OBJECT(window), reinterpret_cast<gpointer*>(&self->window));
  self->active_handler = g_signal_connect(window, "notify::is-active", G_CALLBACK(OnActiveChanged), self);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "vyse/gamepad", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, OnCall, self, nullptr);
  return self;
}

void vyse_gamepads_free(VyseGamepads* self) {
  if (self == nullptr) return;
  SetOn(self, false);
  if (self->window != nullptr) {
    g_signal_handler_disconnect(self->window, self->active_handler);
    g_object_remove_weak_pointer(G_OBJECT(self->window), reinterpret_cast<gpointer*>(&self->window));
  }
  fl_method_channel_set_method_call_handler(self->channel, nullptr, nullptr, nullptr);
  g_clear_object(&self->channel);
  delete self;
}
