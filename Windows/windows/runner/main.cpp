#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 두 번 열면 정리 기록을 서로 덮어쓸 수 있다. 이미 열린 창을 앞으로 가져온다.
  HANDLE single = ::CreateMutexW(nullptr, FALSE, L"Local\\ZAKAR.SingleInstance");
  if (single && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    // 먼저 켠 쪽이 아직 창을 만드는 중일 수 있어 잠깐 기다린다.
    for (int i = 0; i < 50; i++) {
      if (HWND open = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"ZAKAR")) {
        if (::IsIconic(open)) ::ShowWindow(open, SW_RESTORE);
        ::SetForegroundWindow(open);
        break;
      }
      ::Sleep(100);
    }
    return EXIT_SUCCESS;
  }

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

  FlutterWindow window(project);
  Win32Window::Point origin(60, 40);
  Win32Window::Size size(1200, 820);
  if (!window.Create(L"ZAKAR", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
