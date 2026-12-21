#include "screensaver_inhibit.h"
#include <dbus/dbus.h>

namespace vyse {
namespace {

constexpr int kTimeoutMs = 1000;

DBusConnection* SessionBus() {
  DBusError err;
  dbus_error_init(&err);
  DBusConnection* bus = dbus_bus_get(DBUS_BUS_SESSION, &err);
  dbus_error_free(&err);
  return bus;
}

dbus_uint32_t CallInhibit(const char* dest, const char* path,
                          const char* iface, const char* reason,
                          bool session_manager) {
  DBusConnection* bus = SessionBus();
  if (!bus) return 0;
  DBusMessage* call = dbus_message_new_method_call(dest, path, iface, "Inhibit");
  const char* app = "VyseTV";
  if (session_manager) {
    const dbus_uint32_t xid = 0;
    const dbus_uint32_t flags = 8;
    dbus_message_append_args(call, DBUS_TYPE_STRING, &app, DBUS_TYPE_UINT32,
                             &xid, DBUS_TYPE_STRING, &reason,
                             DBUS_TYPE_UINT32, &flags, DBUS_TYPE_INVALID);
  } else {
    dbus_message_append_args(call, DBUS_TYPE_STRING, &app,
                             DBUS_TYPE_STRING, &reason, DBUS_TYPE_INVALID);
  }
  DBusError err;
  dbus_error_init(&err);
  DBusMessage* reply =
      dbus_connection_send_with_reply_and_block(bus, call, kTimeoutMs, &err);
  dbus_message_unref(call);
  dbus_error_free(&err);
  if (!reply) return 0;
  dbus_uint32_t cookie = 0;
  dbus_message_get_args(reply, nullptr, DBUS_TYPE_UINT32, &cookie,
                        DBUS_TYPE_INVALID);
  dbus_message_unref(reply);
  return cookie;
}

void CallUninhibit(const char* dest, const char* path, const char* iface,
                   const char* method, dbus_uint32_t cookie) {
  DBusConnection* bus = SessionBus();
  if (!bus) return;
  DBusMessage* call = dbus_message_new_method_call(dest, path, iface, method);
  dbus_message_append_args(call, DBUS_TYPE_UINT32, &cookie, DBUS_TYPE_INVALID);
  DBusMessage* reply =
      dbus_connection_send_with_reply_and_block(bus, call, kTimeoutMs, nullptr);
  dbus_message_unref(call);
  if (reply) dbus_message_unref(reply);
}

}

void ScreensaverInhibitor::Acquire(const char* reason) {
  if (mode_ != 0) return;
  dbus_uint32_t c = CallInhibit("org.freedesktop.ScreenSaver",
                                "/org/freedesktop/ScreenSaver",
                                "org.freedesktop.ScreenSaver", reason, false);
  if (!c)
    c = CallInhibit("org.freedesktop.ScreenSaver", "/ScreenSaver",
                    "org.freedesktop.ScreenSaver", reason, false);
  if (c) { cookie_ = c; mode_ = 1; return; }
  c = CallInhibit("org.gnome.SessionManager", "/org/gnome/SessionManager",
                  "org.gnome.SessionManager", reason, true);
  if (c) { cookie_ = c; mode_ = 2; }
}

void ScreensaverInhibitor::Release() {
  if (mode_ == 1)
    CallUninhibit("org.freedesktop.ScreenSaver",
                  "/org/freedesktop/ScreenSaver",
                  "org.freedesktop.ScreenSaver", "UnInhibit", cookie_);
  else if (mode_ == 2)
    CallUninhibit("org.gnome.SessionManager", "/org/gnome/SessionManager",
                  "org.gnome.SessionManager", "Uninhibit", cookie_);
  cookie_ = 0;
  mode_ = 0;
}

}
