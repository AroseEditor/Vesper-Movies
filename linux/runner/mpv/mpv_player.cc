#include "mpv_player.h"

#include <epoxy/egl.h>
#include <epoxy/gl.h>
#include <flutter_linux/flutter_linux.h>
#include <gdk/gdk.h>

#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif
#include <locale.h>

#ifndef EGL_CONTEXT_MAJOR_VERSION
#define EGL_CONTEXT_MAJOR_VERSION EGL_CONTEXT_CLIENT_VERSION
#endif
#ifndef EGL_CONTEXT_MINOR_VERSION
#define EGL_CONTEXT_MINOR_VERSION 0x30FB
#endif

#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>

#include "sanitize_utf8.h"

namespace {

bool EnsureProcessNumericLocale() {
  static const bool configured = setlocale(LC_NUMERIC, "C") != nullptr;
  return configured;
}

constexpr uint64_t kVideoParamsUserdata = UINT64_MAX;

constexpr uint64_t kHwdecCurrentUserdata = UINT64_MAX - 1;

constexpr uint64_t kPauseUserdata = UINT64_MAX - 2;

bool ParseSeconds(const std::string& value, double* seconds) {
  if (value.empty()) return false;
  char* end = nullptr;
  const double parsed = std::strtod(value.c_str(), &end);
  if (end != value.c_str() + value.size() || !std::isfinite(parsed)) return false;
  *seconds = parsed;
  return true;
}

}

static void* get_opengl_proc_address(void* ctx, const char* name) {
  (void)ctx;
  return reinterpret_cast<void*>(eglGetProcAddress(name));
}

namespace mpv {
namespace {

NativeRenderTeardownOperations ProductionTeardownOperations() {
  return {
      [](EGLDisplay display, EGLContext context) {
        if (!eglBindAPI(EGL_OPENGL_ES_API) || !eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, context)) {
          g_warning("MPV: Failed to activate EGL context for teardown: 0x%x", eglGetError());
          return false;
        }
        return true;
      },
      [](EGLDisplay display) {
        if (!eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT)) {
          g_warning("MPV: Failed to release EGL context during teardown: 0x%x", eglGetError());
          return false;
        }
        return true;
      },
      [](EGLDisplay display, EGLContext context) {
        if (!eglDestroyContext(display, context)) {
          g_warning("MPV: Failed to destroy EGL context during teardown: 0x%x", eglGetError());
          return false;
        }
        return true;
      },
      [](mpv_render_context* render) { mpv_render_context_free(render); },
      [](mpv_handle* handle) { mpv_terminate_destroy(handle); },
  };
}

#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
NativeRenderTeardownOperations*& TestTeardownOperationsOverride() {
  static NativeRenderTeardownOperations* operations = nullptr;
  return operations;
}
#endif

class NativeRenderTeardownQueue {
 public:
  static NativeRenderTeardownQueue& Instance() {
    static NativeRenderTeardownQueue* const queue = new NativeRenderTeardownQueue();
    return *queue;
  }

  void Enqueue(NativeRenderTeardownBatch batch) {
    if (batch.resources.empty() && !batch.handle) return;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      batches_.push_back(std::move(batch));
      ++generation_;
    }
    condition_.notify_one();
  }

  void Retry() {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      ++generation_;
    }
    condition_.notify_one();
  }

 private:
  NativeRenderTeardownQueue() : worker_([this]() { Run(); }) {}

  void Run() {
#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
    const NativeRenderTeardownOperations operations =
        TestTeardownOperationsOverride() ? *TestTeardownOperationsOverride() : ProductionTeardownOperations();
#else
    const NativeRenderTeardownOperations operations = ProductionTeardownOperations();
#endif
    std::unique_lock<std::mutex> lock(mutex_);
    for (;;) {
      condition_.wait(lock, [this]() { return !batches_.empty(); });
      const uint64_t observed_generation = generation_;
      std::vector<NativeRenderTeardownBatch> work = std::move(batches_);
      batches_.clear();

      lock.unlock();
      std::vector<NativeRenderTeardownBatch> retry;
      for (auto& batch : work) {
        if (!TryReleaseNativeRenderTeardown(batch, operations)) retry.push_back(std::move(batch));
      }
      lock.lock();
      for (auto& batch : retry) batches_.push_back(std::move(batch));

      if (batches_.empty()) continue;

      condition_.wait_for(lock, std::chrono::milliseconds(100), [this, observed_generation]() {
        return generation_ != observed_generation;
      });
    }
  }

  std::mutex mutex_;
  std::condition_variable condition_;
  std::vector<NativeRenderTeardownBatch> batches_;
  uint64_t generation_ = 0;
  std::thread worker_;
};

bool IsSoftwareGlRenderer(const char* renderer) {
  if (renderer == nullptr) return false;
  return strstr(renderer, "llvmpipe") != nullptr || strstr(renderer, "softpipe") != nullptr ||
         strstr(renderer, "swrast") != nullptr || strstr(renderer, "Software Rasterizer") != nullptr;
}

}

#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
void ConfigureNativeRenderTeardownQueueForTesting(NativeRenderTeardownOperations operations) {
  auto*& configured = TestTeardownOperationsOverride();
  if (configured) {
    *configured = std::move(operations);
  } else {
    configured = new NativeRenderTeardownOperations(std::move(operations));
  }
}

void EnqueueNativeRenderTeardownForTesting(NativeRenderTeardownBatch batch) {
  NativeRenderTeardownQueue::Instance().Enqueue(std::move(batch));
}
#endif

bool TryReleaseNativeRenderTeardown(
    NativeRenderTeardownBatch& batch, const NativeRenderTeardownOperations& operations) {
  for (auto it = batch.resources.begin(); it != batch.resources.end();) {
    if (it->context == EGL_NO_CONTEXT || !operations.make_current(it->display, it->context)) {
      ++it;
      continue;
    }

    if (it->render) {
      operations.free_render(it->render);
      it->render = nullptr;
    }
    if (!operations.release_current(it->display)) {
      ++it;
      continue;
    }
    if (!operations.destroy_context(it->display, it->context)) {
      ++it;
      continue;
    }
    it = batch.resources.erase(it);
  }

  if (!batch.resources.empty()) return false;
  if (batch.handle) {
    operations.terminate_handle(batch.handle);
    batch.handle = nullptr;
  }
  batch.callback_keep_alive.reset();
  return true;
}

MpvPlayer::CallbackContext::Lease::Lease(CallbackContext* context, MpvPlayer* player)
    : context_(context), player_(player) {}

MpvPlayer::CallbackContext::Lease::Lease(Lease&& other) noexcept : context_(other.context_), player_(other.player_) {
  other.context_ = nullptr;
  other.player_ = nullptr;
}

MpvPlayer::CallbackContext::Lease& MpvPlayer::CallbackContext::Lease::operator=(Lease&& other) noexcept {
  if (this != &other) {
    Release();
    context_ = other.context_;
    player_ = other.player_;
    other.context_ = nullptr;
    other.player_ = nullptr;
  }
  return *this;
}

MpvPlayer::CallbackContext::Lease::~Lease() { Release(); }

void MpvPlayer::CallbackContext::Lease::Release() {
  if (!context_) return;
  context_->ReleaseLease();
  context_ = nullptr;
  player_ = nullptr;
}

MpvPlayer::CallbackContext::CallbackContext(MpvPlayer* player)
    : player_(player), main_context_(g_main_context_ref_thread_default()) {}

MpvPlayer::CallbackContext::~CallbackContext() { g_main_context_unref(main_context_); }

MpvPlayer::CallbackContext::Lease MpvPlayer::CallbackContext::Acquire() {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!player_) return Lease();
  ++in_flight_;
  return Lease(this, player_);
}

void MpvPlayer::CallbackContext::WaitUntilDetached() {
  std::unique_lock<std::mutex> lock(mutex_);
  quiescent_.wait(lock, [this]() { return player_ == nullptr; });
}
void MpvPlayer::CallbackContext::DetachAndWait() {
  std::unique_lock<std::mutex> lock(mutex_);
  player_ = nullptr;
  quiescent_.notify_all();
  quiescent_.wait(lock, [this]() { return in_flight_ == 0; });
}

void MpvPlayer::CallbackContext::ReleaseLease() {
  std::lock_guard<std::mutex> lock(mutex_);
  --in_flight_;
  if (in_flight_ == 0) quiescent_.notify_all();
}

struct MpvPlayer::SourceCallbackData {
  explicit SourceCallbackData(std::shared_ptr<CallbackContext> callback_context)
      : context(std::move(callback_context)) {}

  std::shared_ptr<CallbackContext> context;
  guint source_id = 0;
};

MpvPlayer::MpvPlayer(bool audio_only)
    : audio_only_(audio_only), callback_context_(std::make_shared<CallbackContext>(this)) {}

MpvPlayer::~MpvPlayer() { Dispose(); }

bool MpvPlayer::IsInitialized() const {
  std::lock_guard<std::mutex> lock(native_mutex_);
  return mpv_ != nullptr && (audio_only_ || mpv_gl_ != nullptr);
}

bool MpvPlayer::HasMpvHandle() const {
  std::lock_guard<std::mutex> lock(native_mutex_);
  return mpv_ != nullptr;
}

bool MpvPlayer::Initialize() {
  std::lock_guard<std::mutex> lock(native_mutex_);
  if (disposed_) {
    g_warning("MPV: initialization requested after disposal");
    return false;
  }
  if (mpv_) {
    return true;
  }

  if (!EnsureProcessNumericLocale()) {
    g_warning("MPV: Failed to establish the process-wide C numeric locale");
    return false;
  }

  mpv_ = mpv_create();
  if (!mpv_) {
    g_warning("MPV: mpv_create() failed");
    return false;
  }

  vyse::mpv_common::ApplyCommonStartupOptions(mpv_, audio_only_);
  mpv_set_option_string(mpv_, "terminal", "no");

  if (!audio_only_) {
    mpv_set_option_string(mpv_, "vo", "libmpv");
    mpv_set_option_string(mpv_, "hwdec", "auto");

    mpv_set_option_string(mpv_, "hdr-compute-peak", "auto");
    mpv_set_option_string(mpv_, "target-colorspace-hint", vyse::mpv_common::TargetColorspaceHint(hdr_enabled_));
  }

  mpv_request_log_messages(mpv_, "info");

  int err = mpv_initialize(mpv_);
  if (err < 0) {
    g_warning("MPV: mpv_initialize() failed: %s", mpv_error_string(err));
    mpv_destroy(mpv_);
    mpv_ = nullptr;
    return false;
  }

  mpv_set_wakeup_callback(mpv_, OnMpvWakeup, callback_context_.get());
  mpv_observe_property(mpv_, 0, "current-ao", MPV_FORMAT_STRING);
  mpv_observe_property(mpv_, 0, "audio-device-list", MPV_FORMAT_NONE);
  if (!audio_only_) {
    source_hdr_metadata_ = SourceHdrMetadata();
    mpv_observe_property(mpv_, kVideoParamsUserdata, "video-params", MPV_FORMAT_NODE);
    mpv_observe_property(mpv_, kHwdecCurrentUserdata, "hwdec-current", MPV_FORMAT_STRING);

    mpv_observe_property(mpv_, kPauseUserdata, "pause", MPV_FORMAT_FLAG);
  }

  g_message("MPV: Initialization successful (%s)", audio_only_ ? "audio-only" : "render context deferred");
  return true;
}

void MpvPlayer::RetryPendingNativeTeardown() { NativeRenderTeardownQueue::Instance().Retry(); }

bool MpvPlayer::InitRenderContextForSurface(EGLDisplay display, EGLConfig config, EGLSurface surface, int depth_bits) {
  RetryPendingNativeTeardown();

  std::lock_guard<std::mutex> lock(native_mutex_);
  if (audio_only_ || disposed_) {
    g_warning("MPV: Video-plane render context requested for an unavailable player");
    return false;
  }
  if (mpv_gl_) return true;
  if (!mpv_) {
    g_warning("MPV: Cannot create render context - mpv not initialized");
    return false;
  }
  if (display == EGL_NO_DISPLAY || surface == EGL_NO_SURFACE) {
    g_warning("MPV: Video plane provided no usable EGL display or surface");
    return false;
  }
  if (!eglBindAPI(EGL_OPENGL_ES_API)) {
    g_warning("MPV: Failed to bind OpenGL ES API: 0x%x", eglGetError());
    return false;
  }

  struct EsVersion {
    EGLint major;
    EGLint minor;
  };
  static constexpr EsVersion kPreferredEsVersions[] = {{3, 2}, {3, 1}, {3, 0}, {2, 0}};
  EGLContext candidate_context = EGL_NO_CONTEXT;
  EGLint chosen_major = 0;
  EGLint chosen_minor = 0;
  for (const EsVersion& version : kPreferredEsVersions) {
    const EGLint context_attribs[] = {
        EGL_CONTEXT_MAJOR_VERSION, version.major, EGL_CONTEXT_MINOR_VERSION, version.minor, EGL_NONE};
    candidate_context = eglCreateContext(display, config, EGL_NO_CONTEXT, context_attribs);
    if (candidate_context != EGL_NO_CONTEXT) {
      chosen_major = version.major;
      chosen_minor = version.minor;
      break;
    }
  }
  if (candidate_context == EGL_NO_CONTEXT) {
    for (const EGLint client_version : {3, 2}) {
      const EGLint context_attribs[] = {EGL_CONTEXT_CLIENT_VERSION, client_version, EGL_NONE};
      candidate_context = eglCreateContext(display, config, EGL_NO_CONTEXT, context_attribs);
      if (candidate_context != EGL_NO_CONTEXT) {
        chosen_major = client_version;
        chosen_minor = 0;
        break;
      }
    }
  }
  if (candidate_context == EGL_NO_CONTEXT) {
    g_warning("MPV: Failed to create the video-plane EGL context: 0x%x", eglGetError());
    return false;
  }
  g_message("MPV video plane: requested OpenGL ES %d.%d", chosen_major, chosen_minor);

  auto destroy_candidate_context = [&]() {
    if (eglGetCurrentContext() == candidate_context) {
      eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    }
    if (!eglDestroyContext(display, candidate_context)) {
      g_warning("MPV: Failed to destroy rejected video-plane EGL context: 0x%x", eglGetError());
    }
  };

  if (!eglMakeCurrent(display, surface, surface, candidate_context)) {
    g_warning("MPV: Failed to activate the video-plane EGL context: 0x%x", eglGetError());
    destroy_candidate_context();
    return false;
  }

  const GLubyte* gl_version = glGetString(GL_VERSION);
  const GLubyte* gl_renderer = glGetString(GL_RENDERER);
  const bool software_renderer = IsSoftwareGlRenderer(reinterpret_cast<const char*>(gl_renderer));
  g_message(
      "MPV video plane: GL_VERSION='%s' GL_RENDERER='%s' dispatch_compute=%s image_load_store=%s",
      gl_version ? reinterpret_cast<const char*>(gl_version) : "(null)",
      gl_renderer ? reinterpret_cast<const char*>(gl_renderer) : "(null)",
      eglGetProcAddress("glDispatchCompute") ? "yes" : "no", eglGetProcAddress("glBindImageTexture") ? "yes" : "no");

  const char* egl_exts = eglQueryString(display, EGL_EXTENSIONS);
  const GLubyte* gl_exts = glGetString(GL_EXTENSIONS);
  const bool has_dma_buf = egl_exts != nullptr && strstr(egl_exts, "EGL_EXT_image_dma_buf_import") != nullptr;
  const bool has_image_base = egl_exts != nullptr && strstr(egl_exts, "EGL_KHR_image_base") != nullptr;
  const bool has_oes_egl_image =
      gl_exts != nullptr && strstr(reinterpret_cast<const char*>(gl_exts), "GL_OES_EGL_image") != nullptr;
  if (!has_dma_buf || !has_image_base || !has_oes_egl_image) {
    g_warning(
        "MPV video plane: VAAPI dmabuf interop prerequisites missing "
        "(EGL_EXT_image_dma_buf_import=%d EGL_KHR_image_base=%d GL_OES_EGL_image=%d); "
        "hardware decoding may silently fall back to software",
        has_dma_buf, has_image_base, has_oes_egl_image);
  }

  if (!eglSwapInterval(display, 0)) {
    g_warning("MPV: could not disable EGL swap throttling on the video plane: 0x%x", eglGetError());
  }

  mpv_opengl_init_params gl_init_params{};
  gl_init_params.get_proc_address = get_opengl_proc_address;
  gl_init_params.get_proc_address_ctx = nullptr;
  mpv_render_param params[] = {
      {MPV_RENDER_PARAM_API_TYPE, const_cast<char*>(MPV_RENDER_API_TYPE_OPENGL)},
      {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init_params},
      {MPV_RENDER_PARAM_INVALID, nullptr},
      {MPV_RENDER_PARAM_INVALID, nullptr},
  };

#ifdef GDK_WINDOWING_WAYLAND
  GdkDisplay* gdk_display = gdk_display_get_default();
  if (GDK_IS_WAYLAND_DISPLAY(gdk_display) && !software_renderer) {
    params[2].type = MPV_RENDER_PARAM_WL_DISPLAY;
    params[2].data = gdk_wayland_display_get_wl_display(gdk_display);
  } else if (software_renderer) {
    g_message("MPV video plane: software GL renderer; not handing mpv the Wayland display for VAAPI interop");
  }
#endif

  mpv_render_context* candidate_gl = nullptr;
  const int error = mpv_render_context_create(&candidate_gl, mpv_, params);
  if (error < 0 || candidate_gl == nullptr) {
    g_warning("MPV: mpv_render_context_create() failed for the video plane: %s", mpv_error_string(error));
    if (candidate_gl) mpv_render_context_free(candidate_gl);
    destroy_candidate_context();
    return false;
  }

  egl_display_ = display;
  egl_context_ = candidate_context;
  surface_depth_bits_ = depth_bits > 0 ? depth_bits : 8;
  mpv_gl_ = candidate_gl;
  mpv_render_context_set_update_callback(mpv_gl_, OnMpvRenderUpdate, callback_context_.get());
  if (!eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT)) {
    g_warning("MPV: could not unbind the video-plane EGL context after creation: 0x%x", eglGetError());
  }
  g_message("MPV: Render context created on the Wayland video plane");
  return true;
}

bool MpvPlayer::RenderToSurface(EGLSurface surface, int width, int height) {
  mpv_render_context* render_context = nullptr;
  EGLDisplay display = EGL_NO_DISPLAY;
  EGLContext context = EGL_NO_CONTEXT;
  int depth_bits = 8;
  {
    std::lock_guard<std::mutex> lock(native_mutex_);
    if (disposed_ || !mpv_gl_ || egl_context_ == EGL_NO_CONTEXT || surface == EGL_NO_SURFACE) return false;
    if (width < 1 || height < 1) return false;
    render_context = mpv_gl_;
    display = egl_display_;
    context = egl_context_;
    depth_bits = surface_depth_bits_;
  }

  if (!eglBindAPI(EGL_OPENGL_ES_API) || !eglMakeCurrent(display, surface, surface, context)) {
    g_warning("MPV: Failed to activate the video-plane EGL context for render: 0x%x", eglGetError());
    return false;
  }

  needs_redraw_.store(false);

  mpv_opengl_fbo mpv_fbo{};
  mpv_fbo.fbo = 0;
  mpv_fbo.w = width;
  mpv_fbo.h = height;
  mpv_fbo.internal_format = depth_bits >= 16 ? GL_RGBA16F : depth_bits >= 10 ? GL_RGB10_A2 : GL_RGBA8;

  int flip_y = 1;
  int depth = depth_bits;
  mpv_render_param params[] = {
      {MPV_RENDER_PARAM_OPENGL_FBO, &mpv_fbo},
      {MPV_RENDER_PARAM_FLIP_Y, &flip_y},
      {MPV_RENDER_PARAM_DEPTH, &depth},
      {MPV_RENDER_PARAM_INVALID, nullptr},
  };
  mpv_render_context_render(render_context, params);
  return true;
}

void MpvPlayer::Dispose() {
  if (disposed_.exchange(true)) {
    return;
  }

  screensaver_inhibitor_.Release();

  {
    std::lock_guard<std::mutex> lock(native_mutex_);
    if (mpv_) {
      const char* stop_command[] = {"stop", nullptr};
      const int stop_result = mpv_command_async(mpv_, 0, stop_command);
      if (stop_result < 0) {
        g_warning("MPV: Failed to enqueue stop during disposal: %s", mpv_error_string(stop_result));
      }
    }
    if (mpv_gl_) {
      mpv_render_context_set_update_callback(mpv_gl_, nullptr, nullptr);
    }
    if (mpv_) {
      mpv_set_wakeup_callback(mpv_, nullptr, nullptr);
    }
  }
  callback_context_->DetachAndWait();

  {
    std::lock_guard<std::mutex> lock(callback_mutex_);
    redraw_callback_ = nullptr;
    event_callback_ = nullptr;
    source_metadata_callback_ = nullptr;
  }

  auto cancelled = pending_requests_.CancelAll();
  for (auto& callback : cancelled.status) {
    callback(MPV_ERROR_UNINITIALIZED);
  }
  for (auto& callback : cancelled.commands) {
    callback(MPV_ERROR_UNINITIALIZED, nullptr);
  }
  for (auto& callback : cancelled.properties) {
    callback(-1, "");
  }

  RemoveTrackedSources();

  if (egl_context_ != EGL_NO_CONTEXT && eglGetCurrentContext() == egl_context_) {
    if (!eglMakeCurrent(egl_display_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT)) {
      g_warning("MPV: Failed to release the video-plane EGL context before teardown: 0x%x", eglGetError());
    }
  }

  NativeRenderTeardownBatch teardown;
  {
    std::lock_guard<std::mutex> lock(native_mutex_);
    if (mpv_gl_ || egl_context_ != EGL_NO_CONTEXT) {
      teardown.resources.push_back({mpv_gl_, egl_display_, egl_context_});
    }
    teardown.handle = mpv_;
    teardown.callback_keep_alive = callback_context_;
    mpv_gl_ = nullptr;
    mpv_ = nullptr;
    egl_display_ = EGL_NO_DISPLAY;
    egl_context_ = EGL_NO_CONTEXT;
    source_hdr_metadata_ = SourceHdrMetadata();
  }
  NativeRenderTeardownQueue::Instance().Enqueue(std::move(teardown));

  observed_properties_.Clear();
}

void MpvPlayer::Command(const std::vector<std::string>& args) { CommandAsync(args, nullptr); }

void MpvPlayer::CommandAsync(const std::vector<std::string>& args, CommandCallback callback) {
  if (disposed_ || !mpv_) {
    if (callback) callback(MPV_ERROR_UNINITIALIZED, nullptr);
    return;
  }

  vyse::mpv_common::SubmitCommandAsync(mpv_, pending_requests_, args, std::move(callback));
}

void MpvPlayer::SetProperty(const std::string& name, const std::string& value) {
  SetPropertyAsync(name, value, nullptr);
}

void MpvPlayer::SetPropertyAsync(const std::string& name, const std::string& value, StatusCallback callback) {
#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
  if (test_property_write_) {
    test_property_write_(name, value, std::move(callback));
    return;
  }
#endif
  if (disposed_ || !mpv_) {
    if (callback) callback(MPV_ERROR_UNINITIALIZED);
    return;
  }

  if (name == "hdr-enabled") {
    SetHDREnabled(vyse::mpv_common::ParseEnabledFlag(value), std::move(callback));
    return;
  }
  vyse::mpv_common::SubmitSetPropertyAsync(
      mpv_, pending_requests_, name, value, [this, name, value, cb = std::move(callback)](int error) mutable {
        if (error < 0 && !disposed_) {
          std::string logged = value;
          if (logged.size() > vyse::mpv_common::kSetPropertyErrorDescriptionLimit) {
            logged.resize(vyse::mpv_common::kSetPropertyErrorDescriptionLimit);
          }
          g_warning("MPV: setProperty '%s'='%s' failed: %s", name.c_str(), logged.c_str(), mpv_error_string(error));
        }
        if (cb) cb(error);
      });
}

void MpvPlayer::SetPropertyAsync(const std::string& name, double value, StatusCallback callback) {
  if (disposed_ || !mpv_) {
    if (callback) callback(MPV_ERROR_UNINITIALIZED);
    return;
  }
  vyse::mpv_common::SubmitSetPropertyAsync(
      mpv_, pending_requests_, name, value, [this, name, value, cb = std::move(callback)](int error) mutable {
        if (error < 0 && !disposed_) {
          g_warning("MPV: setProperty '%s'=%g failed: %s", name.c_str(), value, mpv_error_string(error));
        }
        if (cb) cb(error);
      });
}

bool MpvPlayer::ReadSourceHdrMetadata(SourceHdrMetadata* out) {
  if (out == nullptr) return false;
  std::lock_guard<std::mutex> lock(native_mutex_);
  if (disposed_ || !mpv_) return false;
  *out = source_hdr_metadata_;
  return true;
}

void MpvPlayer::UpdateSourceHdrMetadata(const mpv_node* params) {
  {
    std::lock_guard<std::mutex> lock(native_mutex_);
    source_hdr_metadata_ = ParseSourceHdrMetadata(params);
  }

  SourceMetadataCallback callback;
  {
    std::lock_guard<std::mutex> lock(callback_mutex_);
    callback = source_metadata_callback_;
  }
  if (callback) callback();
}

void MpvPlayer::SetSourceMetadataCallback(SourceMetadataCallback callback) {
  std::lock_guard<std::mutex> lock(callback_mutex_);
  source_metadata_callback_ = std::move(callback);
}

void MpvPlayer::GetPropertyAsync(const std::string& name, GetPropertyCallback callback) {
#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
  if (test_property_read_) {
    test_property_read_(name, std::move(callback));
    return;
  }
#endif
  if (disposed_ || !mpv_) {
    if (callback) callback(MPV_ERROR_UNINITIALIZED, "");
    return;
  }

  vyse::mpv_common::SubmitGetPropertyAsync(mpv_, pending_requests_, name, std::move(callback));
}

void MpvPlayer::ObserveProperty(const std::string& name, const std::string& format, int id) {
  if (disposed_ || !mpv_) return;

  const auto request = observed_properties_.Register(name, format, id);
  if (!request.added) return;
  mpv_observe_property(mpv_, request.userdata, name.c_str(), request.format);
}

void MpvPlayer::SetEventCallback(EventCallback callback) {
  std::lock_guard<std::mutex> lock(callback_mutex_);
  event_callback_ = std::move(callback);
}

void MpvPlayer::SetRedrawCallback(RedrawCallback callback) {
  std::lock_guard<std::mutex> lock(callback_mutex_);
  redraw_callback_ = std::move(callback);
}

void MpvPlayer::SetLogLevel(const std::string& level) {
  if (disposed_ || !mpv_) return;
  mpv_request_log_messages(mpv_, level.c_str());
}

void MpvPlayer::OnMpvWakeup(void* ctx) {
  auto* context = static_cast<CallbackContext*>(ctx);
  auto lease = context->Acquire();
  if (!lease) return;

  MpvPlayer* player = lease.player();
  if (!player->disposed_) {
    player->ScheduleWakeupSource();
  }
}

void MpvPlayer::OnMpvRenderUpdate(void* ctx) {
  auto* context = static_cast<CallbackContext*>(ctx);
  auto lease = context->Acquire();
  if (!lease) return;

  MpvPlayer* player = lease.player();
  if (player->disposed_) return;

  bool expected = false;
  if (!player->needs_redraw_.compare_exchange_strong(expected, true)) {
    return;
  }

  player->ScheduleRedrawSource();
}

void MpvPlayer::DestroySourceCallbackData(gpointer data) { delete static_cast<SourceCallbackData*>(data); }

void MpvPlayer::ScheduleWakeupSource() {
  std::lock_guard<std::mutex> lock(source_mutex_);
  if (disposed_ || wakeup_source_id_ != 0) return;

  GSource* source = g_idle_source_new();
  g_source_set_priority(source, G_PRIORITY_HIGH_IDLE);
  auto* data = new SourceCallbackData(callback_context_);
  g_source_set_callback(source, DispatchWakeupSource, data, DestroySourceCallbackData);
  data->source_id = g_source_attach(source, callback_context_->main_context());
  wakeup_source_id_ = data->source_id;
  g_source_unref(source);
}

void MpvPlayer::ScheduleRedrawSource() {
  std::lock_guard<std::mutex> lock(source_mutex_);
  if (disposed_ || redraw_source_id_ != 0) return;

  GSource* source = g_idle_source_new();
  auto* data = new SourceCallbackData(callback_context_);
  g_source_set_callback(source, DispatchRedrawSource, data, DestroySourceCallbackData);
  data->source_id = g_source_attach(source, callback_context_->main_context());
  redraw_source_id_ = data->source_id;
  g_source_unref(source);

  if (redraw_source_id_ == 0) {
    needs_redraw_ = false;
  }
}

void MpvPlayer::ScheduleRecoverySource() {
  std::lock_guard<std::mutex> lock(source_mutex_);
  if (disposed_ || recovery_source_id_ != 0) return;

  GSource* source = g_timeout_source_new(100);
  auto* data = new SourceCallbackData(callback_context_);
  g_source_set_callback(source, DispatchRecoverySource, data, DestroySourceCallbackData);
  data->source_id = g_source_attach(source, callback_context_->main_context());
  recovery_source_id_ = data->source_id;
  g_source_unref(source);
}

gboolean MpvPlayer::DispatchWakeupSource(gpointer data) {
  auto* source_data = static_cast<SourceCallbackData*>(data);
  auto lease = source_data->context->Acquire();
  if (!lease) return G_SOURCE_REMOVE;

  MpvPlayer* player = lease.player();
  {
    std::lock_guard<std::mutex> lock(player->source_mutex_);
    if (player->wakeup_source_id_ == source_data->source_id) {
      player->wakeup_source_id_ = 0;
    }
  }
  if (!player->disposed_ && player->mpv_) {
    player->ProcessEvents();
  }
  return G_SOURCE_REMOVE;
}

gboolean MpvPlayer::DispatchRedrawSource(gpointer data) {
  auto* source_data = static_cast<SourceCallbackData*>(data);
  auto lease = source_data->context->Acquire();
  if (!lease) return G_SOURCE_REMOVE;

  MpvPlayer* player = lease.player();
  {
    std::lock_guard<std::mutex> lock(player->source_mutex_);
    if (player->redraw_source_id_ == source_data->source_id) {
      player->redraw_source_id_ = 0;
    }
  }
  if (player->disposed_) return G_SOURCE_REMOVE;

  RedrawCallback callback;
  {
    std::lock_guard<std::mutex> lock(player->callback_mutex_);
    callback = player->redraw_callback_;
  }
  if (callback) callback();
  return G_SOURCE_REMOVE;
}

gboolean MpvPlayer::DispatchRecoverySource(gpointer data) {
  auto* source_data = static_cast<SourceCallbackData*>(data);
  auto lease = source_data->context->Acquire();
  if (!lease) return G_SOURCE_REMOVE;

  MpvPlayer* player = lease.player();
  if (player->disposed_) return G_SOURCE_REMOVE;

  player->MaybeRunAudioRecovery();
  if (player->audio_recovery_.HasPendingWork()) {
    return G_SOURCE_CONTINUE;
  }

  std::lock_guard<std::mutex> lock(player->source_mutex_);
  if (player->recovery_source_id_ == source_data->source_id) {
    player->recovery_source_id_ = 0;
  }
  return G_SOURCE_REMOVE;
}

void MpvPlayer::RemoveTrackedSources() {
  std::lock_guard<std::mutex> lock(source_mutex_);
  GMainContext* context = callback_context_->main_context();
  auto remove = [context](guint& source_id) {
    if (source_id == 0) return;
    GSource* source = g_main_context_find_source_by_id(context, source_id);
    if (source) g_source_destroy(source);
    source_id = 0;
  };
  remove(wakeup_source_id_);
  remove(redraw_source_id_);
  remove(recovery_source_id_);
}

bool MpvPlayer::ProcessEvents() {
#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
  const bool has_events = test_event_wait_ || mpv_;
#else
  const bool has_events = mpv_ != nullptr;
#endif
  if (disposed_ || !has_events) return false;

  bool running = true;
  while (true) {
#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
    mpv_event* event = test_event_wait_ ? test_event_wait_() : mpv_wait_event(mpv_, 0);
#else
    mpv_event* event = mpv_wait_event(mpv_, 0);
#endif
    if (event->event_id == MPV_EVENT_NONE) {
      break;
    }
    if (event->event_id == MPV_EVENT_SHUTDOWN) {
      running = false;
      break;
    }
    const bool began_hold = vyse::mpv_common::IsErrorEndFile(event) && held_events_.Begin();
    HandleMpvEvent(event);
    if (!began_hold && held_events_.CountDequeued()) ReleaseHeldEvents();
  }
  ReleaseHeldEvents();
  return running;
}

void MpvPlayer::LogRecovery(const std::string& text) {
  g_warning("MPV audio-recovery: %s", text.c_str());
  FlValue* data = fl_value_new_map();
  fl_value_set_string_take(data, "prefix", fl_value_new_string("audio-recovery"));
  fl_value_set_string_take(data, "level", fl_value_new_string("warn"));
  fl_value_set_string_take(data, "text", fl_value_new_string(text.c_str()));
  SendEvent("log-message", data);
  fl_value_unref(data);
}

void MpvPlayer::TryAudioReload(const char* reason, int attempt, uint64_t request_generation) {
  LogRecovery("issuing ao-reload (reason=" + std::string(reason) + ", attempt " + std::to_string(attempt) + ")");
  const std::string reason_copy = reason;
  auto callback_context = callback_context_;
  CommandAsync({"ao-reload"}, [callback_context, reason_copy, attempt, request_generation](int error, const mpv_node*) {
    auto lease = callback_context->Acquire();
    if (!lease) return;
    MpvPlayer* player = lease.player();
    player->audio_recovery_.CompleteReload(request_generation);
    player->LogRecovery(
        "ao-reload completed (reason=" + reason_copy + ", attempt " + std::to_string(attempt) +
        ", error=" + std::to_string(error) + ")");
  });
}

void MpvPlayer::MaybeRunAudioRecovery() {
  const auto action = audio_recovery_.NextReload(vyse::mpv_common::AudioRecoveryState::Clock::now());
  if (action.reason == vyse::mpv_common::AudioReloadReason::kNone) {
    return;
  }
  if (action.reason == vyse::mpv_common::AudioReloadReason::kGiveUp) {
    LogRecovery("audio output failed after " + std::to_string(action.attempt) + " reloads; ending playback");
    audio_output_failed_ = true;
    Command({"stop"});
    return;
  }
  const char* reason = action.reason == vyse::mpv_common::AudioReloadReason::kResume ? "resume" : "null-fallback";
  TryAudioReload(reason, action.attempt, action.request_generation);
  if (action.exhausted) {
    LogRecovery("audio recovery budget exhausted; ending playback if this reload fails");
  }
}

void MpvPlayer::EnsureAudioRecoveryTimer() {
  if (!audio_recovery_.HasPendingWork()) return;
  ScheduleRecoverySource();
}

void MpvPlayer::UpdateScreensaverInhibit() {
  if (audio_only_ || !screensaver_file_active_ || screensaver_paused_) {
    screensaver_inhibitor_.Release();
    return;
  }
  screensaver_inhibitor_.Acquire("playing video");
}

void MpvPlayer::HandleMpvEvent(mpv_event* event) {
  if (vyse::mpv_common::DispatchReplyEvent(
          pending_requests_, event, [](const char* value) { return SanitizeUtf8(value); })) {
    return;
  }

  switch (event->event_id) {
    case MPV_EVENT_LOG_MESSAGE: {
      auto* msg = static_cast<mpv_event_log_message*>(event->data);
      if (!msg) break;

      FlValue* data = fl_value_new_map();
      fl_value_set_string_take(data, "prefix", fl_value_new_string(SanitizeUtf8(msg->prefix).c_str()));
      fl_value_set_string_take(data, "level", fl_value_new_string(SanitizeUtf8(msg->level).c_str()));
      fl_value_set_string_take(data, "text", fl_value_new_string(SanitizeUtf8(msg->text).c_str()));
      SendEvent("log-message", data);
      fl_value_unref(data);
      break;
    }
    case MPV_EVENT_PROPERTY_CHANGE: {
      auto* prop = static_cast<mpv_event_property*>(event->data);
      if (!prop || !prop->name) break;
      mpv_node node = vyse::mpv_common::ExtractPropertyNode(prop);

      if (event->reply_userdata == kVideoParamsUserdata) {
        UpdateSourceHdrMetadata(&node);
        break;
      }
      if (event->reply_userdata == kHwdecCurrentUserdata) {
        const char* value = node.format == MPV_FORMAT_STRING ? node.u.string : nullptr;
        g_message("MPV: hwdec-current=%s", value && value[0] != '\0' ? value : "(none)");
        break;
      }

      if (event->reply_userdata == kPauseUserdata) {
        if (prop->format == MPV_FORMAT_FLAG && prop->data) {
          screensaver_paused_ = *static_cast<int*>(prop->data) != 0;
          UpdateScreensaverInhibit();
        }
        break;
      }

      const auto notice = vyse::mpv_common::ObserveAudioRecoveryProperty(audio_recovery_, event, prop);
      if (notice.message) LogRecovery(notice.message);
      if (notice.scheduled_work) EnsureAudioRecoveryTimer();

      SendPropertyChange(prop->name, &node);
      break;
    }
    case MPV_EVENT_END_FILE: {
      audio_recovery_.SetFileLoaded(false);

      screensaver_file_active_ = false;
      UpdateScreensaverInhibit();

      const bool audio_output_failed = audio_output_failed_;
      audio_output_failed_ = false;
      {
        std::lock_guard<std::mutex> lock(native_mutex_);
        source_hdr_metadata_ = SourceHdrMetadata();
      }
      FlushPendingRestartPositions();
      auto* end = static_cast<mpv_event_end_file*>(event->data);
      if (!end) break;
      const int reason =
          audio_output_failed ? static_cast<int>(MPV_END_FILE_REASON_ERROR) : static_cast<int>(end->reason);
      const int error = audio_output_failed ? static_cast<int>(MPV_ERROR_AO_INIT_FAILED) : end->error;
      FlValue* data = fl_value_new_map();
      fl_value_set_string_take(data, "sourceId", fl_value_new_int(end->playlist_entry_id));
      fl_value_set_string_take(data, "reason", fl_value_new_int(reason));
      if (reason == MPV_END_FILE_REASON_ERROR) {
        fl_value_set_string_take(data, "error", fl_value_new_int(error));
        fl_value_set_string_take(data, "message", fl_value_new_string(SanitizeUtf8(mpv_error_string(error)).c_str()));
        if (audio_output_failed) {
          fl_value_set_string_take(data, "cause", fl_value_new_string(vyse::mpv_common::kAudioOutputFailedCause));
        }
      }
      SendEvent("end-file", data);
      fl_value_unref(data);
      break;
    }
    case MPV_EVENT_START_FILE: {
      auto* start = static_cast<mpv_event_start_file*>(event->data);
      if (!start) break;
      FlushPendingRestartPositions();
      active_source_id_ = start->playlist_entry_id;
      has_active_source_id_ = true;
      SendActiveSourceEvent("start-file");
      break;
    }
    case MPV_EVENT_FILE_LOADED: {
      audio_recovery_.SetFileLoaded(true);
      screensaver_file_active_ = true;
      UpdateScreensaverInhibit();
      EnsureAudioRecoveryTimer();
      SendActiveSourceEvent("file-loaded");
      break;
    }
    case MPV_EVENT_PLAYBACK_RESTART: {
      const bool has_source_id = has_active_source_id_;
      const int64_t source_id = active_source_id_;
      const uint64_t epoch = restart_epoch_;
      auto on_position = [this, has_source_id, source_id, epoch](int error, const std::string& value) {
        if (disposed_ || epoch != restart_epoch_) return;
        --pending_restart_positions_;
        double seconds = 0.0;
        const bool has_position = error >= 0 && ParseSeconds(value, &seconds);
        SendPlaybackRestartEvent(has_source_id, source_id, has_position ? &seconds : nullptr);
      };
#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
      if (test_property_read_) {
        ++pending_restart_positions_;
        test_property_read_("time-pos", std::move(on_position));
        break;
      }
#endif
      if (!mpv_) {
        SendPlaybackRestartEvent(has_source_id, source_id, nullptr);
        break;
      }
      ++pending_restart_positions_;
      vyse::mpv_common::SubmitGetPropertyAsync(mpv_, pending_requests_, "time-pos", std::move(on_position));
      break;
    }
    default:
      break;
  }
}

namespace {

struct FlValueNodeBuilder {
  using Value = FlValue*;
  using ListBuilder = FlValue*;
  using MapBuilder = FlValue*;

  static Value Null() { return fl_value_new_null(); }
  static Value Boolean(bool value) { return fl_value_new_bool(value); }
  static Value Int(int64_t value) { return fl_value_new_int(value); }
  static Value Double(double value) { return fl_value_new_float(value); }
  static Value String(const char* value, size_t length) {
    return fl_value_new_string(SanitizeUtf8(value, length).c_str());
  }

  static ListBuilder NewList() { return fl_value_new_list(); }
  static void Append(ListBuilder& list, Value value) { fl_value_append_take(list, value); }
  static Value FinishList(ListBuilder list) { return list; }

  static MapBuilder NewMap() { return fl_value_new_map(); }
  static void Insert(MapBuilder& map, const char* key, size_t key_length, Value value) {
    fl_value_set_string_take(map, SanitizeUtf8(key, key_length).c_str(), value);
  }
  static Value FinishMap(MapBuilder map) { return map; }
  static void AbandonMap(MapBuilder& map) { fl_value_unref(map); }
};

}

FlValue* MpvPlayer::NodeToFlValue(mpv_node* node) { return vyse::mpv_common::ConvertNode<FlValueNodeBuilder>(node); }

FlValue* MpvPlayer::NodeToFlValue(mpv_node* node, vyse::mpv_common::NodeConversionBudget* budget) {
  return vyse::mpv_common::ConvertNode<FlValueNodeBuilder>(node, 0, budget);
}

void MpvPlayer::SendPropertyChange(const char* name, mpv_node* data) {
  if (!name) return;

  int id = 0;
  if (!observed_properties_.LookupId(name, &id)) return;

  FlValue* list = fl_value_new_list();
  fl_value_append_take(list, fl_value_new_int(id));
  if (data) {
    fl_value_append_take(list, NodeToFlValue(data));
  } else {
    fl_value_append_take(list, fl_value_new_null());
  }
  if (has_active_source_id_) {
    fl_value_append_take(list, fl_value_new_int(active_source_id_));
  } else {
    fl_value_append_take(list, fl_value_new_null());
  }

  DeliverEvent(list, false);
  fl_value_unref(list);
}

void MpvPlayer::SendActiveSourceEvent(const std::string& name) {
  FlValue* data = nullptr;
  if (has_active_source_id_) {
    data = fl_value_new_map();
    fl_value_set_string_take(data, "sourceId", fl_value_new_int(active_source_id_));
  }
  SendEvent(name, data);
  if (data) fl_value_unref(data);
}

void MpvPlayer::SendPlaybackRestartEvent(bool has_source_id, int64_t source_id, const double* position_seconds) {
  const bool has_position = position_seconds && std::isfinite(*position_seconds);
  FlValue* data = nullptr;
  if (has_source_id || has_position) {
    data = fl_value_new_map();
    if (has_source_id) {
      fl_value_set_string_take(data, "sourceId", fl_value_new_int(source_id));
    }
    if (has_position) {
      fl_value_set_string_take(data, "positionSeconds", fl_value_new_float(*position_seconds));
    }
  }
  SendEvent("playback-restart", data);
  if (data) fl_value_unref(data);
}

void MpvPlayer::FlushPendingRestartPositions() {
  for (; pending_restart_positions_ > 0; --pending_restart_positions_) {
    SendPlaybackRestartEvent(has_active_source_id_, active_source_id_, nullptr);
  }
  ++restart_epoch_;
}

void MpvPlayer::SendEvent(const std::string& name, FlValue* data) {
  FlValue* event_map = fl_value_new_map();
  fl_value_set_string_take(event_map, "type", fl_value_new_string("event"));
  fl_value_set_string_take(event_map, "name", fl_value_new_string(name.c_str()));
  if (data) {
    fl_value_set_string_take(event_map, "data", fl_value_ref(data));
  }

  DeliverEvent(event_map, name == "log-message");
  fl_value_unref(event_map);
}

void MpvPlayer::DeliverEvent(FlValue* message, bool is_log_message) {
  if (held_events_.ShouldHold(is_log_message)) {
    held_events_.Hold(fl_value_ref(message));
    return;
  }
  EventCallback callback;
  {
    std::lock_guard<std::mutex> lock(callback_mutex_);
    callback = event_callback_;
  }
  if (callback) callback(message);
}

void MpvPlayer::ReleaseHeldEvents() {
  for (FlValue* message : held_events_.Release()) {
    DeliverEvent(message, false);
    fl_value_unref(message);
  }
}

void MpvPlayer::ApplyPropertySequence(
    std::shared_ptr<std::vector<PropertyChange>> changes, size_t index, StatusCallback callback) {
  if (changes == nullptr || index >= changes->size()) {
    if (callback) callback(MPV_ERROR_SUCCESS);
    return;
  }
  const PropertyChange& change = (*changes)[index];
  SetPropertyAsync(change.name, change.value, [this, changes, index, cb = std::move(callback)](int error) mutable {
    if (vyse::mpv_common::SetPropertyStatusSucceeded(error)) {
      ApplyPropertySequence(changes, index + 1, std::move(cb));
      return;
    }
    RollbackPropertySequence(changes, index, error, std::move(cb));
  });
}

void MpvPlayer::RollbackPropertySequence(
    std::shared_ptr<std::vector<PropertyChange>> changes, size_t undo_count, int failure, StatusCallback callback) {
  if (changes == nullptr || undo_count == 0) {
    if (callback) callback(failure);
    return;
  }
  const size_t index = undo_count - 1;
  const PropertyChange& change = (*changes)[index];
  SetPropertyAsync(
      change.name, change.rollback, [this, changes, index, failure, cb = std::move(callback)](int error) mutable {
        if (vyse::mpv_common::SetPropertyStatusSucceeded(error)) {
          RollbackPropertySequence(changes, index, failure, std::move(cb));
          return;
        }
        g_warning(
            "MPV: could not restore %s while unwinding a refused output colour space; "
            "forcing SDR",
            (*changes)[index].name.c_str());
        ForceSdrOutput(0, failure, std::move(cb));
      });
}

void MpvPlayer::RecordAppliedOutputProperty(const std::string& name, const std::string& value) {
  if (name == "target-peak") {
    applied_target_peak_ = value;
  } else if (name == "target-prim") {
    applied_target_prim_ = value;
  } else if (name == "target-trc") {
    applied_target_trc_ = value;
  } else if (name == "tone-mapping") {
    applied_tone_mapping_ = value;
  }
}

void MpvPlayer::ForceSdrOutput(size_t index, int failure, StatusCallback callback) {
  static const char* const kResetOrder[] = {"target-trc", "target-prim", "tone-mapping", "target-peak"};
  constexpr size_t kResetCount = sizeof(kResetOrder) / sizeof(kResetOrder[0]);
  if (index >= kResetCount) {
    hdr_unwind_result_ = HdrOutputResult::kForcedSdr;
    output_state_known_ = true;
    if (callback) callback(failure);
    return;
  }
  SetPropertyAsync(kResetOrder[index], "auto", [this, index, failure, cb = std::move(callback)](int error) mutable {
    if (vyse::mpv_common::SetPropertyStatusSucceeded(error)) {
      RecordAppliedOutputProperty(kResetOrder[index], "auto");
      ForceSdrOutput(index + 1, failure, std::move(cb));
      return;
    }
    hdr_unwind_result_ = HdrOutputResult::kUnknown;
    output_state_known_ = false;
    g_warning(
        "MPV: output colour space is no longer commandable; what the plane emits "
        "is unknown");
    if (cb) cb(failure);
  });
}

bool MpvPlayer::CanCommandOutputProperties() const {
#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
  if (test_property_write_) return true;
#endif
  return !disposed_ && mpv_ != nullptr;
}

#ifdef VYSE_MPV_PLAYER_LIFECYCLE_TEST
void MpvPlayer::ConfigurePropertyWritesForTesting(PropertyWriteForTesting writer) {
  test_property_write_ = std::move(writer);
}

void MpvPlayer::ConfigurePropertyReadsForTesting(PropertyReadForTesting reader) {
  test_property_read_ = std::move(reader);
}

void MpvPlayer::ConfigureEventWaitsForTesting(EventWaitForTesting wait) { test_event_wait_ = std::move(wait); }

MpvPlayer::AppliedOutputColourSpace MpvPlayer::AppliedOutputColourSpaceForTesting() const {
  return {applied_target_trc_, applied_target_prim_, applied_tone_mapping_, applied_target_peak_};
}
#endif

void MpvPlayer::SetHdrOutput(SourceTransfer transfer, uint32_t target_peak_nits, HdrOutputCallback callback) {
  if (!CanCommandOutputProperties()) {
    if (callback) {
      callback(output_state_known_ ? HdrOutputResult::kRestored : HdrOutputResult::kUnknown, MPV_ERROR_UNINITIALIZED);
    }
    return;
  }
  hdr_queue_.push_back(HdrOutputRequest{transfer, target_peak_nits, std::move(callback)});
  if (hdr_sequence_in_flight_) return;
  RunPendingHdrOutput();
}

void MpvPlayer::RunPendingHdrOutput() {
  if (!CanCommandOutputProperties()) {
    hdr_sequence_in_flight_ = false;
    auto orphaned = std::move(hdr_queue_);
    hdr_queue_.clear();
    for (auto& request : orphaned) {
      if (request.callback) {
        request.callback(
            output_state_known_ ? HdrOutputResult::kRestored : HdrOutputResult::kUnknown, MPV_ERROR_UNINITIALIZED);
      }
    }
    return;
  }
  if (hdr_queue_.empty()) {
    hdr_sequence_in_flight_ = false;
    return;
  }
  HdrOutputRequest request = std::move(hdr_queue_.front());
  hdr_queue_.pop_front();
  hdr_sequence_in_flight_ = true;
  hdr_unwind_result_ = HdrOutputResult::kRestored;

  const bool enabled = request.transfer != SourceTransfer::kSdr;
  const char* primaries = enabled ? "bt.2020" : "auto";
  const bool tone_map_here = request.peak_nits >= 10 && request.peak_nits <= kPqMaxLuminanceNits;
  const std::string peak = tone_map_here ? std::to_string(request.peak_nits) : std::string("auto");
  const char* curve = request.transfer == SourceTransfer::kHlg
                          ? "hlg"
                          : (request.transfer == SourceTransfer::kPq ? "pq" : (tone_map_here ? "srgb" : "auto"));

  const char* operator_name = (tone_map_here && !enabled) ? "mobius" : "auto";

  if (output_state_known_ && applied_target_trc_ == curve && applied_target_prim_ == primaries &&
      applied_tone_mapping_ == operator_name && applied_target_peak_ == peak) {
    if (request.callback) request.callback(HdrOutputResult::kApplied, 0);
    RunPendingHdrOutput();
    return;
  }

  g_message(
      "MPV: output colour target peak=%s prim=%s trc=%s tone-mapping=%s", peak.c_str(), primaries, curve,
      operator_name);

  auto changes = std::make_shared<std::vector<PropertyChange>>();
  changes->push_back({"target-trc", curve, applied_target_trc_});
  changes->push_back({"target-prim", primaries, applied_target_prim_});
  changes->push_back({"tone-mapping", operator_name, applied_tone_mapping_});
  changes->push_back({"target-peak", peak, applied_target_peak_});
  ApplyPropertySequence(changes, 0, [this, changes, callback = std::move(request.callback)](int error) {
    const bool ok = vyse::mpv_common::SetPropertyStatusSucceeded(error);
    if (ok && !disposed_) {
      for (const PropertyChange& change : *changes) {
        RecordAppliedOutputProperty(change.name, change.value);
      }
      output_state_known_ = true;
    }
    const HdrOutputResult result =
        ok ? HdrOutputResult::kApplied : (output_state_known_ ? hdr_unwind_result_ : HdrOutputResult::kUnknown);
    if (callback) callback(result, error);
    RunPendingHdrOutput();
  });
}

void MpvPlayer::SetHDREnabled(bool enabled, StatusCallback callback) {
  SetPropertyAsync(
      "target-colorspace-hint", vyse::mpv_common::TargetColorspaceHint(enabled),
      [this, enabled, callback = std::move(callback)](int error) mutable {
        if (vyse::mpv_common::SetPropertyStatusSucceeded(error) && !disposed_) {
          hdr_enabled_ = enabled;
        }
        if (callback) callback(error);
      });
}
}
