#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>

#include "flutter_window.h"
#include "single_instance.h"
#include "utils.h"
#include "window_manager.h"

namespace {

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE* unused = nullptr;
    if (freopen_s(&unused, "CONOUT$", "w", stdout) == 0) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr) == 0) {
      _dup2(_fileno(stderr), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  if (FAILED(::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {
    return EXIT_FAILURE;
  }

  keelune::win::SingleInstanceGuard single_instance;
  if (!single_instance.Acquire()) {
    keelune::win::SingleInstanceGuard::NotifyExistingMainWindow();
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(ExecutableDataDirectory());
  project.set_dart_entrypoint_arguments(GetCommandLineArguments());
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  keelune::win::WindowManager window_manager;
  FlutterWindow window(project, "main", false, &window_manager);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1120, 760);
  if (!window.Create(L"Keelune", origin, size)) {
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg{};
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
