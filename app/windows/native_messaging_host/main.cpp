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

}  // namespace

int wmain() {
  (void)_setmode(_fileno(stdin), _O_BINARY);
  (void)_setmode(_fileno(stdout), _O_BINARY);

  auto pipe_path = keelune::win::ResolveNamedPipePath(keelune::win::kDefaultLocalIpcEndpoint);
  if (!pipe_path.ok()) {
    return EXIT_FAILURE;
  }

  HandleGuard pipe{ConnectAppNamedPipe(pipe_path.value->c_str())};
  if (pipe.handle == INVALID_HANDLE_VALUE) {
    return EXIT_FAILURE;
  }

  if (!keelune::win::VerifyNamedPipePeer(
          pipe.handle, false, keelune::win::LocalIpcPeerRole::kApp)) {
    return EXIT_FAILURE;
  }

  const HANDLE h_stdin = ::GetStdHandle(STD_INPUT_HANDLE);
  const HANDLE h_stdout = ::GetStdHandle(STD_OUTPUT_HANDLE);
  if (h_stdin == INVALID_HANDLE_VALUE || h_stdin == nullptr ||
      h_stdout == INVALID_HANDLE_VALUE || h_stdout == nullptr) {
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
          keelune::win::ReadOverlappedFrame(pipe.handle, &frame, stop_event.handle);
      if (status == keelune::win::FrameReadStatus::kEof ||
          status == keelune::win::FrameReadStatus::kCancelled) {
        SecureWipe(frame);
        ::ExitProcess(EXIT_SUCCESS);
      }
      if (status != keelune::win::FrameReadStatus::kOk) {
        SecureWipe(frame);
        ::ExitProcess(EXIT_FAILURE);
      }
      auto written = keelune::win::WriteSyncFrame(h_stdout, frame);
      SecureWipe(frame);
      if (!written.ok()) {
        ::ExitProcess(EXIT_FAILURE);
      }
    }
  });

  std::vector<uint8_t> stdin_frame;
  for (;;) {
    const auto status = keelune::win::ReadSyncFrame(h_stdin, &stdin_frame);
    if (status == keelune::win::FrameReadStatus::kEof) {
      SecureWipe(stdin_frame);
      break;
    }
    if (status != keelune::win::FrameReadStatus::kOk) {
      SecureWipe(stdin_frame);
      exit_code = EXIT_FAILURE;
      break;
    }
    auto written = keelune::win::WriteOverlappedFrame(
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
