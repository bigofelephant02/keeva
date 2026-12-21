#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <atomic>
#include <cstdlib>
#include <thread>
#include <vector>

#include "local_ipc_transport.h"
#include "utils.h"

namespace {

constexpr DWORD kPipeConnectWaitMs = 2000;
constexpr DWORD kPipeWriteTimeoutMs = 2000;

struct HandleGuard {
  HANDLE handle = nullptr;
  ~HandleGuard() {
    if (handle != nullptr && handle != INVALID_HANDLE_VALUE) {
      ::CloseHandle(handle);
    }
  }
};

HANDLE ConnectAppNamedPipe(const wchar_t* pipe_path) {
  for (int attempt = 0; attempt < 2; ++attempt) {
    HANDLE pipe = ::CreateFileW(
        pipe_path,
        GENERIC_READ | GENERIC_WRITE,
        0,
        nullptr,
        OPEN_EXISTING,
        FILE_FLAG_OVERLAPPED,
        nullptr);
    if (pipe != INVALID_HANDLE_VALUE) {
      return pipe;
    }
    if (::GetLastError() != ERROR_PIPE_BUSY || attempt > 0) {
      return INVALID_HANDLE_VALUE;
    }
    if (!::WaitNamedPipeW(pipe_path, kPipeConnectWaitMs)) {
      return INVALID_HANDLE_VALUE;
    }
  }
  return INVALID_HANDLE_VALUE;
}

HANDLE TryConnectVerifiedAppPipe(const wchar_t* path) {
  HANDLE pipe = ConnectAppNamedPipe(path);
  if (pipe != INVALID_HANDLE_VALUE && !keeva::win::VerifyNamedPipePeer(
          pipe, false, keeva::win::LocalIpcPeerRole::kApp)) {
    ::CloseHandle(pipe);
    return INVALID_HANDLE_VALUE;
  }
  return pipe;
}

bool WriteHostStatus(HANDLE output, std::string_view reason) {
  return keeva::win::WriteSyncFrame(output, keeva::win::EncodeHostStatusFrame(reason)).ok();
}

bool LaunchSiblingApp() {
  const auto self = keeva::win::QueryCurrentProcessImagePath();
  if (!self.has_value()) {
    return false;
  }
  const auto app = keeva::win::ResolveSiblingAppExecutablePath(*self);
  if (!app.has_value() || !keeva::win::VerifySiblingAppExecutableForLaunch(*self, *app)) {
    return false;
  }
  const std::wstring parent = app->substr(0, app->find_last_of(L"\\/"));
  STARTUPINFOW startup{};
  startup.cb = static_cast<DWORD>(sizeof(startup));
  PROCESS_INFORMATION process{};
  if (!::CreateProcessW(app->c_str(), nullptr, nullptr, nullptr, FALSE,
                       CREATE_DEFAULT_ERROR_MODE | CREATE_NEW_PROCESS_GROUP,
                       nullptr, parent.c_str(), &startup, &process)) {
    return false;
  }
  ::AllowSetForegroundWindow(process.dwProcessId);
  ::CloseHandle(process.hThread);
  ::CloseHandle(process.hProcess);
  return true;
}

}  // namespace

int wmain() {
  (void)_setmode(_fileno(stdin), _O_BINARY);
  (void)_setmode(_fileno(stdout), _O_BINARY);

  auto pipe_path = keeva::win::ResolveNamedPipePath(keeva::win::kDefaultLocalIpcEndpoint);
  if (!pipe_path.ok()) {
    return EXIT_FAILURE;
  }

  const HANDLE h_stdin = ::GetStdHandle(STD_INPUT_HANDLE);
  const HANDLE h_stdout = ::GetStdHandle(STD_OUTPUT_HANDLE);
  if (h_stdin == INVALID_HANDLE_VALUE || h_stdin == nullptr ||
      h_stdout == INVALID_HANDLE_VALUE || h_stdout == nullptr) {
    return EXIT_FAILURE;
  }
  std::vector<uint8_t> first_frame;
  const auto first_status = keeva::win::ReadSyncFrame(h_stdin, &first_frame);
  if (first_status != keeva::win::FrameReadStatus::kOk) {
    SecureWipe(first_frame);
    return first_status == keeva::win::FrameReadStatus::kEof ? EXIT_SUCCESS : EXIT_FAILURE;
  }
  const bool launch = keeva::win::IsHostLaunchCommand(first_frame);
  HandleGuard pipe{TryConnectVerifiedAppPipe(pipe_path.value->c_str())};
  if (pipe.handle == INVALID_HANDLE_VALUE && launch) {
    const bool was_running = keeva::win::IsKeevaAppRunning();
    if (!LaunchSiblingApp() && !was_running) {
      SecureWipe(first_frame);
      return WriteHostStatus(h_stdout, "launchFailed") ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    const ULONGLONG deadline = ::GetTickCount64() + (was_running ? 450 : 8000);
    while (pipe.handle == INVALID_HANDLE_VALUE && ::GetTickCount64() < deadline) {
      ::Sleep(150);
      pipe.handle = TryConnectVerifiedAppPipe(pipe_path.value->c_str());
    }
  }
  if (pipe.handle == INVALID_HANDLE_VALUE) {
    SecureWipe(first_frame);
    const char* reason = keeva::win::IsKeevaAppRunning() ? "serviceDisabled"
        : (launch ? "launchFailed" : "appNotRunning");
    return WriteHostStatus(h_stdout, reason) ? EXIT_SUCCESS : EXIT_FAILURE;
  }
  const bool started = launch ? WriteHostStatus(h_stdout, "ready")
      : keeva::win::WriteOverlappedFrame(pipe.handle, first_frame, kPipeWriteTimeoutMs).ok();
  SecureWipe(first_frame);
  if (!started) {
    return EXIT_FAILURE;
  }

  HandleGuard stop_event{::CreateEventW(nullptr, TRUE, FALSE, nullptr)};
  if (stop_event.handle == nullptr) {
    return EXIT_FAILURE;
  }

  std::atomic<int> exit_code{EXIT_SUCCESS};
  std::thread pipe_to_stdout([&]() {
    std::vector<uint8_t> frame;
    for (;;) {
      const auto status =
          keeva::win::ReadOverlappedFrame(pipe.handle, &frame, stop_event.handle);
      if (status == keeva::win::FrameReadStatus::kEof ||
          status == keeva::win::FrameReadStatus::kCancelled) {
        SecureWipe(frame);
        ::ExitProcess(EXIT_SUCCESS);
      }
      if (status != keeva::win::FrameReadStatus::kOk) {
        SecureWipe(frame);
        ::ExitProcess(EXIT_FAILURE);
      }
      auto written = keeva::win::WriteSyncFrame(h_stdout, frame);
      SecureWipe(frame);
      if (!written.ok()) {
        ::ExitProcess(EXIT_FAILURE);
      }
    }
  });

  std::vector<uint8_t> stdin_frame;
  for (;;) {
    const auto status = keeva::win::ReadSyncFrame(h_stdin, &stdin_frame);
    if (status == keeva::win::FrameReadStatus::kEof) {
      SecureWipe(stdin_frame);
      break;
    }
    if (status != keeva::win::FrameReadStatus::kOk) {
      SecureWipe(stdin_frame);
      exit_code = EXIT_FAILURE;
      break;
    }
    auto written = keeva::win::WriteOverlappedFrame(
        pipe.handle, stdin_frame, kPipeWriteTimeoutMs, stop_event.handle);
    SecureWipe(stdin_frame);
    if (!written.ok()) {
      exit_code = EXIT_FAILURE;
      break;
    }
  }

  ::SetEvent(stop_event.handle);
  ::CancelIoEx(pipe.handle, nullptr);
  if (pipe_to_stdout.joinable()) {
    pipe_to_stdout.join();
  }
  return exit_code.load();
}
