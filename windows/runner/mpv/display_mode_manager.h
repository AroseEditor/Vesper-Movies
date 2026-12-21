#ifndef DISPLAY_MODE_MANAGER_H_
#define DISPLAY_MODE_MANAGER_H_

#include <Windows.h>

#include <optional>
#include <string>
#include <vector>

namespace mpv {

struct DisplayMode {
  DWORD width;
  DWORD height;
  DWORD refresh_rate;
};

struct DisplayConfigId {
  LUID adapter_id;
  UINT32 id;
};

struct DisplayConfigSnapshot {
  std::vector<DISPLAYCONFIG_PATH_INFO> paths;
  std::vector<DISPLAYCONFIG_MODE_INFO> modes;
  bool vrr_aware = false;

  bool valid() const { return !paths.empty(); }
};

class DisplayRecoveryBackend {
 public:
  virtual ~DisplayRecoveryBackend() = default;

  virtual bool RecordExists() const = 0;
  virtual bool ReadDWORD(const wchar_t* value_name, DWORD& value) = 0;
  virtual bool ReadString(const wchar_t* value_name, std::wstring& value) = 0;
  virtual bool WriteDWORD(const wchar_t* value_name, DWORD value) = 0;
  virtual bool WriteString(const wchar_t* value_name, const std::wstring& value) = 0;
  virtual bool IsDevicePresent(const std::wstring& device_name) const = 0;
  virtual bool RestoreMode(const std::wstring& device_name, DWORD width, DWORD height, DWORD refresh_rate) = 0;
  virtual bool RestoreHDR(const std::wstring& device_name, bool enabled) = 0;
  virtual bool ClearMarker(const wchar_t* value_name) = 0;
  virtual bool DeleteRecord() = 0;
};

class DisplayModeManager {
 public:
  DisplayModeManager();
  ~DisplayModeManager();

  std::vector<DisplayMode> EnumerateDisplayModes(HWND window);

  DisplayMode GetCurrentMode(HWND window);

  void SaveOriginalMode(HWND window);

  bool SetDisplayMode(HWND window, DWORD width, DWORD height, DWORD refresh_rate);

  bool RestoreOriginalMode(HWND window);

  bool IsModeChanged() const { return mode_changed_; }

  bool IsHDRSupported(HWND window);

  bool IsHDREnabled(HWND window);

  void SaveOriginalHDRState(HWND window);

  bool SetHDREnabled(HWND window, bool enabled);

  bool RestoreOriginalHDRState(HWND window);

  bool IsHDRChanged() const { return hdr_changed_; }

  static bool PrepareModeRecovery(
      DisplayRecoveryBackend& backend, const std::wstring& device_name, DWORD width, DWORD height, DWORD refresh_rate);
  static bool PrepareHDRRecovery(DisplayRecoveryBackend& backend, const std::wstring& device_name, bool enabled);

  static bool RecoverIfNeeded();
  static bool RecoverIfNeeded(DisplayRecoveryBackend& backend);
#if defined(VYSE_DISPLAY_MODE_MANAGER_TESTING)
  static bool CompleteRecoveryOperationForTesting(DisplayRecoveryBackend& backend, bool mode);
  static bool FinalizePreparedRecoveryForTesting(DisplayRecoveryBackend& backend, bool mode, bool os_apply_succeeded);
  static bool RecoverIfNeededForTesting(DisplayRecoveryBackend& backend, bool mode_is_live, bool hdr_is_live);
#endif

 private:
  friend class Win32DisplayRecoveryBackend;

  static std::wstring GetMonitorDeviceName(HWND window);

  static std::optional<DisplayConfigId> GetDisplayTargetId(const std::wstring& gdi_device_name);

  static std::vector<DISPLAYCONFIG_PATH_INFO> GetDisplayConfigPaths();

  static bool IsWin11_24H2OrNewer();

  static LONG SetHDRStateForTarget(const DisplayConfigId& target, bool enabled);

  static bool IsHDREnabledForTarget(const DisplayConfigId& target);

  std::wstring original_device_name_;
  DEVMODEW original_devmode_ = {};
  DisplayConfigSnapshot original_config_;
  bool mode_changed_ = false;

  std::wstring original_hdr_device_name_;
  bool original_hdr_enabled_ = false;
  bool hdr_changed_ = false;
};

}

#endif
