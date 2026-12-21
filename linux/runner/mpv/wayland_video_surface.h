#ifndef VYSE_LINUX_MPV_WAYLAND_VIDEO_SURFACE_H_
#define VYSE_LINUX_MPV_WAYLAND_VIDEO_SURFACE_H_

#include <EGL/egl.h>
#include <gtk/gtk.h>

#include <cstdint>
#include <functional>
#include <string>

#include "hdr_metadata.h"

struct wl_callback;
struct wl_compositor;
struct wl_display;
struct wl_egl_window;
struct wl_output;
struct wl_subcompositor;
struct wl_subsurface;
struct wl_surface;
struct wp_color_management_surface_v1;
struct wp_color_management_surface_feedback_v1;
struct wp_color_manager_v1;
struct wp_image_description_v1;
struct wp_image_description_info_v1;

namespace mpv {

struct PreferredColorDescription {
  bool valid = false;
  bool pq = false;
  bool bt2020 = false;
  uint32_t max_luminance = 0;
  uint32_t min_luminance_scaled = 0;
  uint32_t reference_luminance = 0;
};

class WaylandVideoSurface {
 public:
  WaylandVideoSurface() = default;
  ~WaylandVideoSurface();

  WaylandVideoSurface(const WaylandVideoSurface&) = delete;
  WaylandVideoSurface& operator=(const WaylandVideoSurface&) = delete;

  static bool IsSupported(GdkDisplay* display);

  bool Create(GtkWidget* view, std::string* error);

  void Destroy();

  bool valid() const { return egl_surface_ != EGL_NO_SURFACE; }
  EGLDisplay egl_display() const { return egl_display_; }
  EGLConfig egl_config() const { return egl_config_; }
  EGLSurface egl_surface() const { return egl_surface_; }

  int32_t width() const { return width_; }
  int32_t height() const { return height_; }
  bool has_size() const { return rect_valid_; }

  void SetRect(int32_t x, int32_t y, int32_t width, int32_t height, int32_t scale);

  void SetVisible(bool visible);
  bool visible() const { return visible_; }

  bool frame_pending() const { return frame_pending_; }

  bool first_frame_presented() const { return first_frame_presented_; }

  void SetFrameCallback(std::function<void()> callback) { on_frame_ = std::move(callback); }

  void SetForcedRenderCallback(std::function<void()> callback) { on_forced_render_ = std::move(callback); }

  bool PreparePresent();

  bool CompletePresent(bool swapped);

  bool supports_hdr() const { return supports_hdr_; }

  const PreferredColorDescription& preferred() const { return preferred_; }

  bool output_is_hdr() const {
    return preferred_.valid && OutputHasHdrHeadroom(preferred_.max_luminance, preferred_.reference_luminance);
  }

  void SetPreferredChangedCallback(std::function<void()> callback) { on_preferred_changed_ = std::move(callback); }

  void SetMonitorEnteredCallback(std::function<void(GdkMonitor*)> callback) {
    on_monitor_entered_ = std::move(callback);
  }

  int depth_bits() const { return depth_bits_; }

  void BeginHdrTransition(bool describe, const HdrMetadata& metadata, std::function<void(uint64_t, bool)> on_settled);

  bool CommitHdrTransition(uint64_t token);

  void AbortHdrTransition(uint64_t token);

  bool hdr_transition_staged() const { return transition_staged_; }

  bool ForceUndescribed();

  bool CanDescribeSource(const HdrMetadata& metadata) const;

  bool hdr_active() const { return hdr_active_; }

  static constexpr int kTransitionTimeoutSeconds = 5;
  static constexpr int kBootstrapRoundtrips = 4;

 private:
  bool BindGlobals(GdkDisplay* display, std::string* error);
  void BuildImageDescription();
  bool InitEgl(std::string* error);
  void RequestParentCommit();
  void ClearFrameCallback();
  void DetachBuffer();
  void ClearStagedDescription();
  void DiscardTransition();
  void SettleTransition(bool ok);

  static void HandleFrameDone(void* data, wl_callback* callback, uint32_t time);
  static void HandleSurfaceEnter(void* data, wl_surface* surface, wl_output* output);
  static void HandleSurfaceLeave(void* data, wl_surface* surface, wl_output* output);
  static void HandleSurfacePreferredBufferScale(void* data, wl_surface* surface, int32_t factor);
  static void HandleSurfacePreferredBufferTransform(void* data, wl_surface* surface, uint32_t transform);
  static void HandleImageDescriptionReady(void* data, wp_image_description_v1* desc, uint32_t identity);
  static void HandleImageDescriptionReady2(
      void* data, wp_image_description_v1* desc, uint32_t identity_hi, uint32_t identity_lo);
  static void HandleImageDescriptionFailed(
      void* data, wp_image_description_v1* desc, uint32_t cause, const char* message);

  void ArmTransitionWatchdog();
  void CancelTransitionWatchdog();
  guint watchdog_source_ = 0;

  static constexpr int kFrameAckTimeoutMs = 500;
  static constexpr int kMaxConsecutiveFrameAckMisses = 5;
  void ArmFrameAckWatchdog();
  void CancelFrameAckWatchdog();
  guint frame_ack_source_ = 0;
  int consecutive_frame_acks_missed_ = 0;

  static constexpr int kStalledRepresentIntervalMs = 1000;
  void ArmStalledRepresentTimer();
  void CancelStalledRepresentTimer();
  guint stalled_represent_source_ = 0;

  void BeginPreferredQuery();
  void ClearPreferredQuery();
  void CommitPreferredQuery();

  static void HandlePreferredChanged(void* data, wp_color_management_surface_feedback_v1* feedback, uint32_t identity);
  static void HandlePreferredChanged2(
      void* data, wp_color_management_surface_feedback_v1* feedback, uint32_t identity_hi, uint32_t identity_lo);
  static void HandlePreferredReady(void* data, wp_image_description_v1* desc, uint32_t identity);
  static void HandlePreferredReady2(
      void* data, wp_image_description_v1* desc, uint32_t identity_hi, uint32_t identity_lo);
  static void HandlePreferredFailed(void* data, wp_image_description_v1* desc, uint32_t cause, const char* message);

  static void HandleInfoDone(void* data, wp_image_description_info_v1* info);
  static void HandleInfoIccFile(void* data, wp_image_description_info_v1* info, int32_t icc, uint32_t icc_size);
  static void HandleInfoPrimaries(
      void* data, wp_image_description_info_v1* info, int32_t r_x, int32_t r_y, int32_t g_x, int32_t g_y, int32_t b_x,
      int32_t b_y, int32_t w_x, int32_t w_y);
  static void HandleInfoPrimariesNamed(void* data, wp_image_description_info_v1* info, uint32_t primaries);
  static void HandleInfoTfPower(void* data, wp_image_description_info_v1* info, uint32_t eexp);
  static void HandleInfoTfNamed(void* data, wp_image_description_info_v1* info, uint32_t tf);
  static void HandleInfoLuminances(
      void* data, wp_image_description_info_v1* info, uint32_t min_lum, uint32_t max_lum, uint32_t reference_lum);
  static void HandleInfoTargetPrimaries(
      void* data, wp_image_description_info_v1* info, int32_t r_x, int32_t r_y, int32_t g_x, int32_t g_y, int32_t b_x,
      int32_t b_y, int32_t w_x, int32_t w_y);
  static void HandleInfoTargetLuminance(
      void* data, wp_image_description_info_v1* info, uint32_t min_lum, uint32_t max_lum);
  static void HandleInfoTargetMaxCll(void* data, wp_image_description_info_v1* info, uint32_t max_cll);
  static void HandleInfoTargetMaxFall(void* data, wp_image_description_info_v1* info, uint32_t max_fall);

  static void HandleManagerIntent(void* data, wp_color_manager_v1* manager, uint32_t intent);
  static void HandleManagerFeature(void* data, wp_color_manager_v1* manager, uint32_t feature);
  static void HandleManagerTransferFunction(void* data, wp_color_manager_v1* manager, uint32_t tf);
  static void HandleManagerPrimaries(void* data, wp_color_manager_v1* manager, uint32_t primaries);
  static void HandleManagerDone(void* data, wp_color_manager_v1* manager);

  GtkWidget* view_ = nullptr;

  wl_display* wl_display_ = nullptr;
  wl_compositor* compositor_ = nullptr;
  wl_subcompositor* subcompositor_ = nullptr;
  wl_surface* surface_ = nullptr;
  wl_subsurface* subsurface_ = nullptr;
  wl_egl_window* egl_window_ = nullptr;

  EGLDisplay egl_display_ = EGL_NO_DISPLAY;
  EGLConfig egl_config_ = nullptr;
  EGLSurface egl_surface_ = EGL_NO_SURFACE;

  int32_t x_ = 0;
  int32_t y_ = 0;
  int32_t width_ = 0;
  int32_t height_ = 0;
  int32_t scale_ = 1;
  int32_t scale_sent_ = 1;
  int32_t view_x_ = 0;
  int32_t view_y_ = 0;
  bool visible_ = false;
  bool rect_valid_ = false;
  bool first_frame_presented_ = false;
  bool frame_pending_ = false;
  wl_callback* frame_callback_ = nullptr;
  std::function<void()> on_frame_;
  std::function<void()> on_forced_render_;
  std::function<void(GdkMonitor*)> on_monitor_entered_;

  wp_color_manager_v1* color_manager_ = nullptr;
  wp_color_management_surface_v1* color_surface_ = nullptr;
  wp_image_description_v1* staged_description_ = nullptr;
  bool transition_staged_ = false;
  uint64_t transition_token_ = 0;
  bool staged_describe_ = false;
  HdrMetadata staged_metadata_;
  std::function<void(uint64_t, bool)> on_transition_settled_;

  wp_color_management_surface_feedback_v1* color_feedback_ = nullptr;
  wp_image_description_v1* preferred_description_ = nullptr;
  wp_image_description_info_v1* preferred_info_ = nullptr;
  PreferredColorDescription preferred_;
  PreferredColorDescription pending_preferred_;
  std::function<void()> on_preferred_changed_;
  HdrMetadata metadata_;
  int depth_bits_ = 8;
  bool supports_hdr_ = false;
  bool supports_pq_ = false;
  bool supports_hlg_ = false;
  bool supports_bt2020_ = false;
  CompositorLuminanceSupport luminance_support_;
  struct ManagerCaps {
    bool parametric = false;
    bool perceptual = false;
    bool pq = false;
    bool hlg = false;
    bool bt2020 = false;
    bool mastering = false;
    bool extended_target_volume = false;
    bool done = false;
  };
  ManagerCaps manager_caps_;
  bool hdr_active_ = false;
};

}

#endif
