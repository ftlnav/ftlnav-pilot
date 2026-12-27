#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shellapi.h>

#include <memory>

#include "win32_window.h"

constexpr UINT kWmPilotTray = WM_APP + 100;
constexpr UINT kWmPilotWake = WM_APP + 101;
constexpr UINT_PTR kShutdownTimerId = 9091;

// Native Win32 host window with frameless DWM chrome, system tray,
// ordered graceful FFI shutdown, bounds persistence, and MethodChannel.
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
  void InitTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayContextMenu();
  void RestoreAndFocus();
  void BeginGracefulShutdown();
  void CompleteGracefulShutdown();
  void NotifyTrayCommand(const std::string& command);
  void NotifyWindowStateChanged();
  void NotifyWindowBoundsChanged();

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> win_channel_;
  HWND flutter_view_hwnd_ = nullptr;
  HICON app_icon_big_ = nullptr;
  HICON app_icon_small_ = nullptr;
  NOTIFYICONDATAW tray_data_{};
  bool tray_installed_ = false;
  bool close_to_tray_ = true;
  bool force_quit_ = false;
  bool shutdown_pending_ = false;
  bool shutdown_ack_ = false;
  bool dark_frame_ = true;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
