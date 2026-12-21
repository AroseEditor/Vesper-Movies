#ifndef MPV_PLUGIN_H_
#define MPV_PLUGIN_H_

#include <flutter_linux/flutter_linux.h>

#include <memory>

#include "mpv_player.h"

G_BEGIN_DECLS

#define MPV_PLUGIN_TYPE (mpv_plugin_get_type())

G_DECLARE_FINAL_TYPE(MpvPlugin, mpv_plugin, MPV, PLUGIN, GObject)

MpvPlugin* mpv_plugin_new(FlPluginRegistrar* registrar, const gchar* channel_name, gboolean audio_only);

void mpv_plugin_register_with_registrar(FlPluginRegistrar* registrar);

void mpv_audio_plugin_register_with_registrar(FlPluginRegistrar* registrar);

void mpv_audio2_plugin_register_with_registrar(FlPluginRegistrar* registrar);
void mpv_audio3_plugin_register_with_registrar(FlPluginRegistrar* registrar);
void mpv_audio_listener_plugin_register_with_registrar(FlPluginRegistrar* registrar);

G_END_DECLS

#endif
