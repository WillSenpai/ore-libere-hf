#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"
#include "video_window.h"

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

  const bool native_engine =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--motore=nativo") != command_line_arguments.end();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);

  // L'ordine conta: |window| (overlay) va distrutta prima di |video|.
  VideoWindow video;
  FlutterWindow window(project, native_engine ? &video : nullptr);
  if (native_engine) {
    if (!video.Create(L"player_desktop", origin, size) ||
        !window.Create(L"player_desktop overlay", origin, size,
                       video.GetHandle())) {
      return EXIT_FAILURE;
    }
    video.SetOverlay(&window);
    video.SetQuitOnClose(true);
    video.Show();
  } else {
    if (!window.Create(L"player_desktop", origin, size)) {
      return EXIT_FAILURE;
    }
    window.SetQuitOnClose(true);
  }

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
