#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "calendar.h"
#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  HANDLE instance_lock = CreateMutexW(nullptr, FALSE, L"Local\\com.yyn123.haowai");
  if (instance_lock && GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND previous = FindWindowW(L"Yyn123HaowaiWindow", nullptr);
    if (previous) {
      ShowWindow(previous, IsIconic(previous) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(previous);
    }
    CloseHandle(instance_lock);
    return 0;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  InitNotifications();

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(32, 32);
  Win32Window::Size size(1060, 720);
  if (!window.Create(L"号外", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (instance_lock) CloseHandle(instance_lock);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
