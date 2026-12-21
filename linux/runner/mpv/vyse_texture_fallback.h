#ifndef VYSE_TEXTURE_FALLBACK_H_
#define VYSE_TEXTURE_FALLBACK_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <mpv/client.h>

#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>

typedef struct _VyseMpvTexture VyseMpvTexture;

namespace vyse {

class TextureFallback {
 public:
  TextureFallback() = default;
  ~TextureFallback();
  TextureFallback(const TextureFallback&) = delete;
  TextureFallback& operator=(const TextureFallback&) = delete;

  static bool Supported(GtkWidget* view);

  bool Start(FlPluginRegistrar* registrar, GtkWidget* view, mpv_handle* mpv, std::string* error);

  void Stop();

  int64_t texture_id() const { return texture_id_; }

  void SetSize(int width, int height);

  void Redraw();

 private:
  static void OnMpvUpdate(void* ctx);
  static gboolean NotifyIdle(gpointer data);
  void RenderThread(mpv_handle* mpv);
  bool EnsureTarget(int width, int height);
  void ReleaseTarget();
  void RenderFrame(void* render_context, int width, int height);

  FlTextureRegistrar* registrar_ = nullptr;
  VyseMpvTexture* texture_ = nullptr;
  int64_t texture_id_ = -1;
  std::thread thread_;

  void* egl_display_ = nullptr;
  bool flip_ = false;
  bool full_resolution_ = false;

  std::mutex lock_;
  std::condition_variable wake_cv_;
  std::condition_variable start_cv_;
  bool stop_ = false;
  bool wake_ = false;
  bool redraw_ = false;
  bool started_ = false;
  bool start_ok_ = false;
  std::string start_error_;
  int want_w_ = 1280;
  int want_h_ = 720;
  guint idle_ = 0;

  unsigned int fbo_ = 0;
  unsigned int tex_ = 0;
  int target_w_ = 0;
  int target_h_ = 0;
  uint8_t* back_ = nullptr;
  size_t back_capacity_ = 0;
};

}

#endif
