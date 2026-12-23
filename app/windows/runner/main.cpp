#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>

#include "flutter_window.h"
#include "rust_host.h"
#include "single_instance.h"
#include "utils.h"
#include "web_auth.h"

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

  auto raw_args = GetCommandLineArguments();
  auto callback_uri = keeva::win::ExtractCallbackUriFromArgs(raw_args);
  auto dart_args = keeva::win::FilterOutCallbackUriArgs(raw_args);
  for (auto& arg : raw_args) {
    SecureWipe(arg);
  }
  raw_args.clear();

  keeva::win::SingleInstanceGuard single_instance;
  if (!single_instance.Acquire()) {
    keeva::win::SingleInstanceGuard::NotifyExistingMainWindow(
        callback_uri.has_value()
            ? std::optional<std::string_view>(*callback_uri)
            : std::nullopt);
    if (callback_uri.has_value()) {
      SecureWipe(*callback_uri);
    }
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }
  if (callback_uri.has_value()) {
    SecureWipe(*callback_uri);
  }

  const std::wstring data_dir = ExecutableDataDirectory();
  keeva::win::AppHost app_host(data_dir);
  app_host.SetMainDartArguments(dart_args);
  if (!app_host.Start()) {
    ::CoUninitialize();
    return EXIT_FAILURE;
  }

  if (!app_host.ActivateMainWindow()) {
    app_host.Shutdown();
    ::CoUninitialize();
    return EXIT_FAILURE;
  }

  ::MSG msg{};
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  app_host.Shutdown();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
