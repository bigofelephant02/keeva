#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#include <chrono>
#include <cstdlib>
#include <string>
#include <thread>
#include <vector>

#include "local_ipc_transport.h"
#include "utils.h"

namespace {

using keeva::linux_host::ConnectVerifiedUnixSocket;
using keeva::linux_host::EncodeHostStatusFrame;
using keeva::linux_host::FrameReadStatus;
using keeva::linux_host::IsHostLaunchCommand;
using keeva::linux_host::kAppBinaryName;
using keeva::linux_host::kDefaultLocalIpcEndpoint;
using keeva::linux_host::LocalIpcPeerRole;
using keeva::linux_host::QueryCurrentProcessExecutablePath;
using keeva::linux_host::ReadFrame;
using keeva::linux_host::ReadSyncFrame;
using keeva::linux_host::ResolveSiblingExecutablePath;
using keeva::linux_host::ResolveSocketPath;
using keeva::linux_host::SecureWipe;
using keeva::linux_host::WriteFrame;
using keeva::linux_host::WriteSyncFrame;

constexpr int kSocketWriteTimeoutMs = 2000;

bool WriteHostStatus(std::string_view reason) {
  auto frame = EncodeHostStatusFrame(reason);
  const bool ok = WriteSyncFrame(STDOUT_FILENO, frame).ok();
  SecureWipe(frame);
  return ok;
}

bool LaunchSiblingApp() {
  const auto self = QueryCurrentProcessExecutablePath();
  if (!self.has_value()) {
    return false;
  }
  const auto app_path = ResolveSiblingExecutablePath(*self, kAppBinaryName);
  if (!app_path.has_value()) {
    return false;
  }
  struct stat st{};
  if (::lstat(app_path->c_str(), &st) != 0 || !S_ISREG(st.st_mode) ||
      (st.st_mode & 0111) == 0 || (st.st_uid != 0 && st.st_uid != ::geteuid())) {
    return false;
  }
  const pid_t pid = ::fork();
  if (pid < 0) {
    return false;
  }
  if (pid == 0) {
    ::setsid();
    const int devnull = ::open("/dev/null", O_RDWR | O_CLOEXEC);
    if (devnull >= 0) {
      ::dup2(devnull, STDIN_FILENO);
      ::dup2(devnull, STDOUT_FILENO);
      ::dup2(devnull, STDERR_FILENO);
      if (devnull > STDERR_FILENO) {
        ::close(devnull);
      }
    }
    char* const argv[] = {const_cast<char*>(app_path->c_str()), nullptr};
    ::execv(app_path->c_str(), argv);
    ::_exit(127);
  }
  return true;
}

bool HasActiveSocketFile(const std::string& socket_path) {
  struct stat st{};
  return ::lstat(socket_path.c_str(), &st) == 0 && S_ISSOCK(st.st_mode);
}

}  // namespace

int main() {
  ::signal(SIGPIPE, SIG_IGN);

  auto sock_path = ResolveSocketPath(kDefaultLocalIpcEndpoint);
  if (!sock_path.ok()) {
    return EXIT_FAILURE;
  }

  std::vector<uint8_t> first_frame;
  const auto first_status = ReadSyncFrame(STDIN_FILENO, &first_frame);
  if (first_status != FrameReadStatus::kOk) {
    SecureWipe(first_frame);
    return first_status == FrameReadStatus::kEof ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  const bool launch = IsHostLaunchCommand(first_frame);
  int sock_fd = ConnectVerifiedUnixSocket(*sock_path.value, LocalIpcPeerRole::kApp);
  if (sock_fd < 0 && launch) {
    const bool had_socket = HasActiveSocketFile(*sock_path.value);
    if (!LaunchSiblingApp() && !had_socket) {
      SecureWipe(first_frame);
      return WriteHostStatus("launchFailed") ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    const auto deadline =
        std::chrono::steady_clock::now() +
        std::chrono::milliseconds(had_socket ? 450 : 8000);
    while (sock_fd < 0 && std::chrono::steady_clock::now() < deadline) {
      std::this_thread::sleep_for(std::chrono::milliseconds(150));
      sock_fd = ConnectVerifiedUnixSocket(*sock_path.value, LocalIpcPeerRole::kApp);
    }
  }

  if (sock_fd < 0) {
    SecureWipe(first_frame);
    const char* reason = HasActiveSocketFile(*sock_path.value) ? "serviceDisabled"
                         : (launch ? "launchFailed" : "appNotRunning");
    return WriteHostStatus(reason) ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  const bool started = launch ? WriteHostStatus("ready")
                              : WriteFrame(sock_fd, first_frame, kSocketWriteTimeoutMs).ok();
  SecureWipe(first_frame);
  if (!started) {
    ::close(sock_fd);
    return EXIT_FAILURE;
  }

  int exit_code = EXIT_SUCCESS;
  std::vector<uint8_t> buffer;
  while (true) {
    struct pollfd fds[2];
    fds[0] = {STDIN_FILENO, POLLIN, 0};
    fds[1] = {sock_fd, POLLIN, 0};
    const int rc = ::poll(fds, 2, -1);
    if (rc < 0) {
      if (errno == EINTR) continue;
      exit_code = EXIT_FAILURE;
      break;
    }
    if ((fds[1].revents & (POLLIN | POLLHUP | POLLERR)) != 0) {
      const auto st = ReadFrame(sock_fd, &buffer);
      if (st == FrameReadStatus::kEof) {
        SecureWipe(buffer);
        break;
      }
      if (st != FrameReadStatus::kOk) {
        SecureWipe(buffer);
        exit_code = EXIT_FAILURE;
        break;
      }
      const bool ok = WriteSyncFrame(STDOUT_FILENO, buffer).ok();
      SecureWipe(buffer);
      if (!ok) {
        exit_code = EXIT_FAILURE;
        break;
      }
    }
    if ((fds[0].revents & (POLLIN | POLLHUP | POLLERR)) != 0) {
      const auto st = ReadSyncFrame(STDIN_FILENO, &buffer);
      if (st == FrameReadStatus::kEof) {
        SecureWipe(buffer);
        break;
      }
      if (st != FrameReadStatus::kOk) {
        SecureWipe(buffer);
        exit_code = EXIT_FAILURE;
        break;
      }
      const bool ok = WriteFrame(sock_fd, buffer, kSocketWriteTimeoutMs).ok();
      SecureWipe(buffer);
      if (!ok) {
        exit_code = EXIT_FAILURE;
        break;
      }
    }
  }

  ::close(sock_fd);
  return exit_code;
}
