#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shobjidl.h>
#include <windows.h>

#include <cstdlib>

#include "flutter_window.h"
#include "utils.h"

namespace {
bool IsMultiInstanceAllowed() {
  wchar_t buf[16] = {};
  DWORD len = GetEnvironmentVariableW(L"FTLNAV_PILOT_ALLOW_MULTI_INSTANCE",
                                      buf, 16);
  return len > 0 && (buf[0] == L'1' || buf[0] == L't' || buf[0] == L'T');
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Bind an explicit Windows AppUserModelID so Windows 11 taskbar reliably displays our icon.
  SetCurrentProcessExplicitAppUserModelID(L"FTLNav.Pilot.Desktop");

  // Single-instance Win32 Mutex guard (immune to Hyper-V/WSL2 TCP excluded port ranges).
  HANDLE single_mutex = nullptr;
  if (!IsMultiInstanceAllowed()) {
    single_mutex = CreateMutexW(nullptr, TRUE, L"Local\\FTLNavPilotSingleInstance");
    if (single_mutex && GetLastError() == ERROR_ALREADY_EXISTS) {
      HWND existing = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"FTL Nav Pilot");
      if (existing) {
        PostMessageW(existing, kWmPilotWake, 0, 0);
      }
      CloseHandle(single_mutex);
      return EXIT_SUCCESS;
    }
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(80, 50);
  Win32Window::Size size(1340, 860);
  if (!window.Create(L"FTL Nav Pilot", origin, size)) {
    if (single_mutex) CloseHandle(single_mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_mutex) {
    ReleaseMutex(single_mutex);
    CloseHandle(single_mutex);
  }
  return EXIT_SUCCESS;
}
