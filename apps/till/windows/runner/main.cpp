#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <wchar.h>

#include "flutter_window.h"
#include "window_place.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // The screen that faces the client opens on the second monitor when there is one.
  const bool display = command_line != nullptr && wcsstr(command_line, L"--customer-display") != nullptr;

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1366, 768);
  if (display) {
    size = Win32Window::Size(1024, 720);
    if (::GetSystemMetrics(SM_CMONITORS) > 1) origin = Win32Window::Point(static_cast<unsigned int>(::GetSystemMetrics(SM_CXSCREEN) + 20), 20);
  }
  if (!window.Create(display ? L"RxPos Pro - customer display" : L"RxPos Pro", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  // The till opens where it was closed: same size, same place and monitor, and full screen if it was.
  if (!display) {
    window.SetShowCommand(window_place::Restore(window.GetHandle()));
    window.SetKeepPlace(true);
  }

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
