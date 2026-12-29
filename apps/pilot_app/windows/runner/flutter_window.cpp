#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <wincred.h>
#include <windowsx.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayMenuShow = 2001;
constexpr UINT kTrayMenuToggleCore = 2002;
constexpr UINT kTrayMenuModeRule = 2003;
constexpr UINT kTrayMenuModeGlobal = 2004;
constexpr UINT kTrayMenuModeDirect = 2005;
constexpr UINT kTrayMenuHide = 2006;
constexpr UINT kTrayMenuQuit = 2007;
constexpr UINT_PTR kResizeSubclassId = 7331;
constexpr int kHotkeyToggleProxy = 9101;
constexpr int kHotkeyCycleMode = 9102;

int ResizeBorderPx(HWND hwnd) {
  UINT dpi = GetDpiForWindow(hwnd);
  if (dpi == 0) dpi = 96;
  return MulDiv(8, static_cast<int>(dpi), 96);
}

LRESULT HitTestEdge(HWND parent_hwnd, POINT pt) {
  if (IsZoomed(parent_hwnd)) return HTCLIENT;
  RECT rc;
  if (!GetWindowRect(parent_hwnd, &rc)) return HTCLIENT;
  const int b = ResizeBorderPx(parent_hwnd);
  const bool left = pt.x < rc.left + b;
  const bool right = pt.x >= rc.right - b;
  const bool top = pt.y < rc.top + b;
  const bool bottom = pt.y >= rc.bottom - b;
  if (top && left) return HTTOPLEFT;
  if (top && right) return HTTOPRIGHT;
  if (bottom && left) return HTBOTTOMLEFT;
  if (bottom && right) return HTBOTTOMRIGHT;
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  if (top) return HTTOP;
  if (bottom) return HTBOTTOM;
  return HTCLIENT;
}

// Subclass the child FLUTTERVIEW window so edge/corner WM_NCHITTEST returns
// HTTRANSPARENT, forwarding resize hit-testing natively to parent FlutterWindow.
LRESULT CALLBACK ChildResizeSubclassProc(HWND hwnd, UINT msg, WPARAM wparam,
                                         LPARAM lparam, UINT_PTR /*uid*/,
                                         DWORD_PTR ref_data) {
  if (msg == WM_NCHITTEST) {
    HWND parent = reinterpret_cast<HWND>(ref_data);
    POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    if (parent && HitTestEdge(parent, pt) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  }
  return DefSubclassProc(hwnd, msg, wparam, lparam);
}

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  RemoveTrayIcon();
}

void FlutterWindow::InitTrayIcon() {
  HWND hwnd = GetHandle();
  if (!hwnd || tray_installed_) return;
  ZeroMemory(&tray_data_, sizeof(tray_data_));
  tray_data_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_data_.hWnd = hwnd;
  tray_data_.uID = 1;
  tray_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_data_.uCallbackMessage = kWmPilotTray;
  tray_data_.hIcon =
      LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcsncpy_s(tray_data_.szTip, L"FTL Nav Pilot", _TRUNCATE);
  tray_installed_ = Shell_NotifyIconW(NIM_ADD, &tray_data_) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_installed_) {
    Shell_NotifyIconW(NIM_DELETE, &tray_data_);
    tray_installed_ = false;
  }
}

void FlutterWindow::RestoreAndFocus() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(hwnd);
}

void FlutterWindow::BeginGracefulShutdown() {
  HWND hwnd = GetHandle();
  if (!hwnd || shutdown_pending_ || shutdown_ack_) return;
  force_quit_ = true;
  shutdown_pending_ = true;
  if (win_channel_) {
    NotifyTrayCommand("prepare_shutdown");
    // Bounded 2.5s failsafe if Flutter isolate cannot acknowledge in time.
    SetTimer(hwnd, kShutdownTimerId, 2500, nullptr);
  } else {
    CompleteGracefulShutdown();
  }
}

void FlutterWindow::CompleteGracefulShutdown() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  KillTimer(hwnd, kShutdownTimerId);
  shutdown_pending_ = false;
  shutdown_ack_ = true;
  RemoveTrayIcon();
  // Post WM_CLOSE asynchronously to avoid re-entrant DestroyWindow inside MethodChannel.
  PostMessageW(hwnd, WM_CLOSE, 0, 0);
}

void FlutterWindow::NotifyTrayCommand(const std::string& command) {
  if (!win_channel_) return;
  win_channel_->InvokeMethod(
      "onTrayCommand",
      std::make_unique<flutter::EncodableValue>(command));
}

void FlutterWindow::NotifyWindowStateChanged() {
  if (!win_channel_) return;
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  flutter::EncodableMap state;
  state[flutter::EncodableValue("maximized")] =
      flutter::EncodableValue(IsZoomed(hwnd) == TRUE);
  win_channel_->InvokeMethod(
      "onWindowState",
      std::make_unique<flutter::EncodableValue>(state));
}

void FlutterWindow::NotifyWindowBoundsChanged() {
  if (!win_channel_ || shutdown_pending_ || shutdown_ack_) return;
  HWND hwnd = GetHandle();
  if (!hwnd || IsIconic(hwnd)) return;
  RECT rc;
  if (!GetWindowRect(hwnd, &rc)) return;
  int w = rc.right - rc.left;
  int h = rc.bottom - rc.top;
  if (w < 800 || h < 540) return;
  flutter::EncodableMap bounds;
  bounds[flutter::EncodableValue("x")] = flutter::EncodableValue(static_cast<int>(rc.left));
  bounds[flutter::EncodableValue("y")] = flutter::EncodableValue(static_cast<int>(rc.top));
  bounds[flutter::EncodableValue("width")] = flutter::EncodableValue(w);
  bounds[flutter::EncodableValue("height")] = flutter::EncodableValue(h);
  bounds[flutter::EncodableValue("maximized")] = flutter::EncodableValue(IsZoomed(hwnd) == TRUE);
  win_channel_->InvokeMethod(
      "onWindowBounds",
      std::make_unique<flutter::EncodableValue>(bounds));
}

void FlutterWindow::ShowTrayContextMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kTrayMenuShow, L"Show FTL Nav Pilot");
  AppendMenuW(menu, MF_STRING, kTrayMenuToggleCore, L"Start / Stop Proxy Core");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kTrayMenuModeRule, L"Mode: Rule");
  AppendMenuW(menu, MF_STRING, kTrayMenuModeGlobal, L"Mode: Global");
  AppendMenuW(menu, MF_STRING, kTrayMenuModeDirect, L"Mode: Direct");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kTrayMenuHide, L"Hide Window");
  AppendMenuW(menu, MF_STRING, kTrayMenuQuit, L"Quit & Disconnect");

  POINT pt;
  GetCursorPos(&pt);
  SetForegroundWindow(hwnd);
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY,
                            pt.x, pt.y, 0, hwnd, nullptr);
  PostMessage(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);

  switch (cmd) {
    case kTrayMenuShow:
      RestoreAndFocus();
      break;
    case kTrayMenuToggleCore:
      NotifyTrayCommand("toggle_core");
      break;
    case kTrayMenuModeRule:
      NotifyTrayCommand("mode_rule");
      break;
    case kTrayMenuModeGlobal:
      NotifyTrayCommand("mode_global");
      break;
    case kTrayMenuModeDirect:
      NotifyTrayCommand("mode_direct");
      break;
    case kTrayMenuHide:
      ShowWindow(hwnd, SW_HIDE);
      break;
    case kTrayMenuQuit:
      BeginGracefulShutdown();
      break;
    default:
      break;
  }
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  HWND hwnd = GetHandle();
  HINSTANCE hinst = GetModuleHandle(nullptr);
  app_icon_big_ = static_cast<HICON>(LoadImageW(
      hinst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXICON), GetSystemMetrics(SM_CYICON), LR_DEFAULTCOLOR));
  app_icon_small_ = static_cast<HICON>(LoadImageW(
      hinst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_DEFAULTCOLOR));
  if (app_icon_big_) {
    SendMessageW(hwnd, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(app_icon_big_));
  }
  if (app_icon_small_) {
    SendMessageW(hwnd, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(app_icon_small_));
    SendMessageW(hwnd, WM_SETICON, ICON_SMALL2, reinterpret_cast<LPARAM>(app_icon_small_));
  }
  MARGINS shadow = {0, 0, 0, 1};
  DwmExtendFrameIntoClientArea(hwnd, &shadow);
  BOOL dark = TRUE;
  DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
  DWORD corner_pref = 2;  // DWMWCP_ROUND
  DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner_pref,
                        sizeof(corner_pref));
  SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER);

  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  win_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "ftlnav.pilot/window",
          &flutter::StandardMethodCodec::GetInstance());

  win_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND self_hwnd = GetHandle();
        const auto& name = call.method_name();
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());

        auto get_bool = [&](const char* key, bool fallback) -> bool {
          if (!args) return fallback;
          auto it = args->find(flutter::EncodableValue(key));
          if (it != args->end()) {
            if (const auto* b = std::get_if<bool>(&it->second)) return *b;
          }
          return fallback;
        };

        auto get_int = [&](const char* key, int fallback) -> int {
          if (!args) return fallback;
          auto it = args->find(flutter::EncodableValue(key));
          if (it != args->end()) {
            if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
            if (const auto* v64 = std::get_if<int64_t>(&it->second)) return static_cast<int>(*v64);
          }
          return fallback;
        };

        if (name == "setAlwaysOnTop") {
          bool enabled = get_bool("enabled", false);
          SetWindowPos(self_hwnd, enabled ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0,
                       0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
          result->Success(flutter::EncodableValue(enabled));
        } else if (name == "setCloseToTray") {
          close_to_tray_ = get_bool("enabled", true);
          result->Success(flutter::EncodableValue(close_to_tray_));
        } else if (name == "setWindowBounds") {
          int x = get_int("x", 80);
          int y = get_int("y", 50);
          int w = get_int("width", 1340);
          int h = get_int("height", 860);
          bool max = get_bool("maximized", false);
          if (w >= 960 && h >= 640 && w <= 4096 && h <= 2400 &&
              x > -2000 && x < 6000 && y > -2000 && y < 4000) {
            SetWindowPos(self_hwnd, nullptr, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
          }
          if (max) {
            ShowWindow(self_hwnd, SW_MAXIMIZE);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (name == "startDrag") {
          ReleaseCapture();
          SendMessage(self_hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success(flutter::EncodableValue(true));
        } else if (name == "minimize") {
          ShowWindow(self_hwnd, SW_MINIMIZE);
          result->Success(flutter::EncodableValue(true));
        } else if (name == "toggleMaximize") {
          bool now_max = IsZoomed(self_hwnd) == TRUE;
          ShowWindow(self_hwnd, now_max ? SW_RESTORE : SW_MAXIMIZE);
          NotifyWindowStateChanged();
          result->Success(flutter::EncodableValue(!now_max));
        } else if (name == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(self_hwnd) == TRUE));
        } else if (name == "closeWindow") {
          if (close_to_tray_ && !force_quit_) {
            ShowWindow(self_hwnd, SW_HIDE);
            result->Success(flutter::EncodableValue("hidden"));
          } else {
            result->Success(flutter::EncodableValue("shutting_down"));
            BeginGracefulShutdown();
          }
        } else if (name == "confirmShutdown") {
          result->Success(flutter::EncodableValue(true));
          CompleteGracefulShutdown();
        } else if (name == "quitApp") {
          result->Success(flutter::EncodableValue(true));
          BeginGracefulShutdown();
        } else if (name == "setDarkFrame") {
          dark_frame_ = get_bool("dark", true);
          BOOL d = dark_frame_ ? TRUE : FALSE;
          DwmSetWindowAttribute(self_hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &d,
                                sizeof(d));
          result->Success(flutter::EncodableValue(dark_frame_));
        } else if (name == "hideToTray") {
          ShowWindow(self_hwnd, SW_HIDE);
          result->Success(flutter::EncodableValue(true));
        } else if (name == "setGlobalHotkeys") {
          bool en = get_bool("enabled", true);
          UnregisterHotKey(self_hwnd, kHotkeyToggleProxy);
          UnregisterHotKey(self_hwnd, kHotkeyCycleMode);
          bool ok = true;
          if (en) {
            bool r1 = RegisterHotKey(self_hwnd, kHotkeyToggleProxy,
                                     MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'P') == TRUE;
            bool r2 = RegisterHotKey(self_hwnd, kHotkeyCycleMode,
                                     MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'M') == TRUE;
            ok = r1 && r2;
          }
          result->Success(flutter::EncodableValue(ok));
        } else if (name == "verifyOsUser") {
          // Windows Hello / OS Credential UI prompt for 010-CMD Level 2 audited writes.
          CREDUI_INFOW info = {};
          info.cbSize = sizeof(info);
          info.hwndParent = self_hwnd;
          info.pszCaptionText = L"FTL Nav Fleet Commander (Level 2)";
          info.pszMessageText =
              L"Verify Windows Hello / OS credentials to commit this audited fleet operation.";
          ULONG auth_pkg = 0;
          LPVOID out_buf = nullptr;
          ULONG out_size = 0;
          BOOL save = FALSE;
          DWORD err = CredUIPromptForWindowsCredentialsW(
              &info, 0, &auth_pkg, nullptr, 0, &out_buf, &out_size, &save,
              CREDUIWIN_GENERIC);
          if (out_buf) {
            SecureZeroMemory(out_buf, out_size);
            CoTaskMemFree(out_buf);
          }
          result->Success(flutter::EncodableValue(err == ERROR_SUCCESS));
        } else {
          result->NotImplemented();
        }
      });

  RegisterHotKey(hwnd, kHotkeyToggleProxy, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'P');
  RegisterHotKey(hwnd, kHotkeyCycleMode, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'M');

  flutter_view_hwnd_ = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(flutter_view_hwnd_);
  if (flutter_view_hwnd_) {
    SetWindowSubclass(flutter_view_hwnd_, ChildResizeSubclassProc,
                      kResizeSubclassId, reinterpret_cast<DWORD_PTR>(hwnd));
  }
  InitTrayIcon();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  UnregisterHotKey(GetHandle(), kHotkeyToggleProxy);
  UnregisterHotKey(GetHandle(), kHotkeyCycleMode);
  KillTimer(GetHandle(), kShutdownTimerId);
  if (flutter_view_hwnd_) {
    RemoveWindowSubclass(flutter_view_hwnd_, ChildResizeSubclassProc,
                         kResizeSubclassId);
    flutter_view_hwnd_ = nullptr;
  }
  if (app_icon_big_) {
    DestroyIcon(app_icon_big_);
    app_icon_big_ = nullptr;
  }
  if (app_icon_small_) {
    DestroyIcon(app_icon_small_);
    app_icon_small_ = nullptr;
  }
  RemoveTrayIcon();
  win_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kWmPilotWake) {
    RestoreAndFocus();
    return 0;
  }

  if (message == WM_HOTKEY) {
    if (win_channel_) {
      if (wparam == kHotkeyToggleProxy) {
        win_channel_->InvokeMethod("hotkeyToggleProxy", nullptr);
      } else if (wparam == kHotkeyCycleMode) {
        win_channel_->InvokeMethod("hotkeyCycleMode", nullptr);
      }
    }
    return 0;
  }

  if (message == WM_TIMER && wparam == kShutdownTimerId) {
    CompleteGracefulShutdown();
    return 0;
  }

  if (message == kWmPilotTray) {
    if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
      RestoreAndFocus();
      return 0;
    }
    if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
      ShowTrayContextMenu();
      return 0;
    }
  }

  if (message == WM_NCCALCSIZE && wparam == TRUE) {
    if (IsZoomed(hwnd)) {
      auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
      int pad_x = GetSystemMetrics(SM_CXSIZEFRAME) +
                  GetSystemMetrics(SM_CXPADDEDBORDER);
      int pad_y = GetSystemMetrics(SM_CYSIZEFRAME) +
                  GetSystemMetrics(SM_CXPADDEDBORDER);
      params->rgrc[0].left += pad_x;
      params->rgrc[0].top += pad_y;
      params->rgrc[0].right -= pad_x;
      params->rgrc[0].bottom -= pad_y;
    }
    return 0;
  }

  if (message == WM_NCHITTEST) {
    POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    LRESULT edge = HitTestEdge(hwnd, pt);
    if (edge != HTCLIENT) {
      return edge;
    }
  }

  if (message == WM_CLOSE) {
    if (close_to_tray_ && !force_quit_) {
      ShowWindow(hwnd, SW_HIDE);
      return 0;
    }
    if (!shutdown_ack_) {
      BeginGracefulShutdown();
      return 0;
    }
    RemoveTrayIcon();
  }

  if (message == WM_EXITSIZEMOVE) {
    NotifyWindowBoundsChanged();
  }

  if (message == WM_SIZE) {
    NotifyWindowStateChanged();
  }

  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
    case WM_GETMINMAXINFO: {
      auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
      mmi->ptMinTrackSize.x = 760;
      mmi->ptMinTrackSize.y = 560;
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
