#include "local_ipc_transport.h"

#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#include <array>
#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <cstring>

namespace keeva::linux_host {

namespace {

bool HasDeletedSuffix(std::string_view path) {
  constexpr std::string_view kSuffix = " (deleted)";
  return path.size() >= kSuffix.size() &&
         path.substr(path.size() - kSuffix.size()) == kSuffix;
}

std::string ReadProcExe(pid_t pid) {
  if (pid <= 0) {
    return "";
  }
  const std::string link = "/proc/" + std::to_string(pid) + "/exe";
  std::array<char, PATH_MAX> buf{};
  const ssize_t n = ::readlink(link.c_str(), buf.data(), buf.size() - 1);
  if (n <= 0) {
    return "";
  }
  buf[static_cast<size_t>(n)] = '\0';
  return std::string(buf.data(), static_cast<size_t>(n));
}

bool WaitReadableOrStop(int fd, int stop_fd) {
  while (true) {
    struct pollfd fds[2];
    nfds_t nfds = 1;
    fds[0] = {fd, POLLIN, 0};
    if (stop_fd >= 0) {
      fds[1] = {stop_fd, POLLIN, 0};
      nfds = 2;
    }
    const int rc = ::poll(fds, nfds, -1);
    if (rc < 0) {
      if (errno == EINTR) {
        continue;
      }
      return false;
    }
    if (nfds == 2 && (fds[1].revents & (POLLIN | POLLHUP | POLLERR)) != 0) {
      return false;
    }
    if ((fds[0].revents & (POLLIN | POLLHUP | POLLERR)) != 0) {
      return true;
    }
  }
}

FrameReadStatus ReadExact(int fd, uint8_t* dst, size_t count, int stop_fd) {
  size_t offset = 0;
  while (offset < count) {
    if (stop_fd >= 0 && !WaitReadableOrStop(fd, stop_fd)) {
      return FrameReadStatus::kCancelled;
    }
    const ssize_t n = ::read(fd, dst + offset, count - offset);
    if (n == 0) {
      return offset == 0 ? FrameReadStatus::kEof : FrameReadStatus::kProtocolError;
    }
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      if (errno == EAGAIN || errno == EWOULDBLOCK) {
        if (stop_fd >= 0) {
          continue;
        }
        return FrameReadStatus::kIoError;
      }
      return FrameReadStatus::kIoError;
    }
    offset += static_cast<size_t>(n);
  }
  return FrameReadStatus::kOk;
}

FileResult<bool> WriteExact(
    int fd, const uint8_t* src, size_t count, int timeout_ms, int stop_fd, bool is_socket) {
  const auto deadline =
      timeout_ms > 0
          ? std::optional(std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms))
          : std::nullopt;
  size_t offset = 0;
  while (offset < count) {
    if (deadline.has_value() || stop_fd >= 0) {
      int wait_ms = -1;
      if (deadline.has_value()) {
        const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
            *deadline - std::chrono::steady_clock::now());
        if (remaining.count() <= 0) {
          return FileResult<bool>::Err("io", PosixError(ETIMEDOUT));
        }
        wait_ms = static_cast<int>(remaining.count());
      }
      struct pollfd fds[2];
      nfds_t nfds = 1;
      fds[0] = {fd, POLLOUT, 0};
      if (stop_fd >= 0) {
        fds[1] = {stop_fd, POLLIN, 0};
        nfds = 2;
      }
      const int rc = ::poll(fds, nfds, wait_ms);
      if (rc < 0) {
        if (errno == EINTR) continue;
        return FileResult<bool>::Err("io", PosixError(errno));
      }
      if (rc == 0) {
        return FileResult<bool>::Err("io", PosixError(ETIMEDOUT));
      }
      if (nfds == 2 && (fds[1].revents & (POLLIN | POLLHUP | POLLERR)) != 0) {
        return FileResult<bool>::Err("io", PosixError(ECANCELED));
      }
    }
    const ssize_t n = is_socket
                          ? ::send(fd, src + offset, count - offset, MSG_NOSIGNAL)
                          : ::write(fd, src + offset, count - offset);
    if (n < 0) {
      if (errno == EINTR) continue;
      if (errno == EAGAIN || errno == EWOULDBLOCK) continue;
      return FileResult<bool>::Err("io", PosixError(errno));
    }
    if (n == 0) {
      return FileResult<bool>::Err("io", PosixError(EPIPE));
    }
    offset += static_cast<size_t>(n);
  }
  return FileResult<bool>::Ok(true);
}

bool SkipWs(std::string_view text, size_t* pos) {
  while (*pos < text.size() &&
         (text[*pos] == ' ' || text[*pos] == '\t' || text[*pos] == '\r' || text[*pos] == '\n')) {
    ++(*pos);
  }
  return *pos < text.size();
}

std::optional<std::string> ParseJsonString(std::string_view text, size_t* pos) {
  if (!SkipWs(text, pos) || text[*pos] != '"') return std::nullopt;
  ++(*pos);
  std::string out;
  while (*pos < text.size()) {
    char ch = text[(*pos)++];
    if (ch == '"') return out;
    if (ch == '\\' || static_cast<unsigned char>(ch) < 0x20) return std::nullopt;
    out.push_back(ch);
  }
  return std::nullopt;
}

}  // namespace

bool IsHostLaunchCommand(const std::vector<uint8_t>& frame) {
  if (frame.empty() || frame.size() > 256) {
    return false;
  }
  const std::string_view text(reinterpret_cast<const char*>(frame.data()), frame.size());
  size_t pos = 0;
  if (!SkipWs(text, &pos) || text[pos++] != '{') return false;
  bool seen_v = false;
  bool seen_kind = false;
  bool valid_v = false;
  bool valid_kind = false;
  for (int field = 0; field < 2; ++field) {
    auto key = ParseJsonString(text, &pos);
    if (!key.has_value() || !SkipWs(text, &pos) || text[pos++] != ':') return false;
    if (*key == "v" && !seen_v) {
      seen_v = true;
      if (!SkipWs(text, &pos) || text[pos++] != '1') return false;
      valid_v = true;
    } else if (*key == "kind" && !seen_kind) {
      seen_kind = true;
      auto val = ParseJsonString(text, &pos);
      if (!val.has_value() || *val != "launch") return false;
      valid_kind = true;
    } else {
      return false;
    }
    if (!SkipWs(text, &pos)) return false;
    if (field == 0) {
      if (text[pos++] != ',') return false;
    } else {
      if (text[pos++] != '}') return false;
    }
  }
  while (pos < text.size() &&
         (text[pos] == ' ' || text[pos] == '\t' || text[pos] == '\r' || text[pos] == '\n')) {
    ++pos;
  }
  return seen_v && seen_kind && valid_v && valid_kind && pos == text.size();
}

std::vector<uint8_t> EncodeHostStatusFrame(std::string_view reason) {
  std::string json = "{\"v\":1,\"kind\":\"hostStatus\",\"reason\":\"";
  json.append(reason);
  json.append("\"}");
  return std::vector<uint8_t>(json.begin(), json.end());
}

bool ValidateLocalIpcEndpoint(std::string_view endpoint) {
  if (endpoint.empty() || endpoint == "." || endpoint == "..") {
    return false;
  }
  for (unsigned char ch : endpoint) {
    if (ch == '/' || ch == '\\' || ch < 0x20 || ch == 0x7F) {
      return false;
    }
  }
  return true;
}

FileResult<std::string> ResolveSocketDirectory() {
  const char* runtime_dir = ::getenv("XDG_RUNTIME_DIR");
  if (runtime_dir != nullptr && runtime_dir[0] == '/') {
    std::string base(runtime_dir);
    while (base.size() > 1 && base.back() == '/') {
      base.pop_back();
    }
    return EnsurePrivateDirectory(base + "/keeva");
  }
  const char* cache_home = ::getenv("XDG_CACHE_HOME");
  if (cache_home != nullptr && cache_home[0] == '/') {
    std::string base(cache_home);
    while (base.size() > 1 && base.back() == '/') {
      base.pop_back();
    }
    return EnsurePrivateDirectory(base + "/tech.taicheng.keeva.ipc");
  }
  auto home = QueryHomeDirectory();
  if (!home.has_value()) {
    return FileResult<std::string>::Err("permissionDenied", PosixError(EACCES));
  }
  return EnsurePrivateDirectory(*home + "/.cache/tech.taicheng.keeva.ipc");
}

FileResult<std::string> ResolveSocketPathInDir(std::string_view dir, std::string_view endpoint) {
  if (!ValidateLocalIpcEndpoint(endpoint)) {
    return FileResult<std::string>::Err("invalidReference");
  }
  auto verified_dir = EnsurePrivateDirectory(dir);
  if (!verified_dir.ok()) {
    return verified_dir;
  }
  std::string path = *verified_dir.value + "/" + std::string(endpoint);
  struct sockaddr_un probe{};
  if (path.size() >= sizeof(probe.sun_path)) {
    return FileResult<std::string>::Err("invalidReference", PosixError(ENAMETOOLONG));
  }
  return FileResult<std::string>::Ok(std::move(path));
}

FileResult<std::string> ResolveSocketPath(std::string_view endpoint) {
  if (!ValidateLocalIpcEndpoint(endpoint)) {
    return FileResult<std::string>::Err("invalidReference");
  }
  auto dir = ResolveSocketDirectory();
  if (!dir.ok()) {
    return dir;
  }
  std::string path = *dir.value + "/" + std::string(endpoint);
  struct sockaddr_un probe{};
  if (path.size() >= sizeof(probe.sun_path)) {
    return FileResult<std::string>::Err("invalidReference", PosixError(ENAMETOOLONG));
  }
  return FileResult<std::string>::Ok(std::move(path));
}

std::optional<std::string> ResolveSiblingExecutablePath(
    std::string_view self_exe_path, std::string_view target_binary_name) {
  if (self_exe_path.empty() || self_exe_path.front() != '/' || target_binary_name.empty()) {
    return std::nullopt;
  }
  if (HasDeletedSuffix(self_exe_path)) {
    return std::nullopt;
  }
  const size_t slash = self_exe_path.find_last_of('/');
  if (slash == std::string_view::npos) {
    return std::nullopt;
  }
  return std::string(self_exe_path.substr(0, slash + 1)) + std::string(target_binary_name);
}

bool VerifyPeerIdentityFields(
    std::string_view self_exe_path,
    std::string_view peer_exe_path,
    LocalIpcPeerRole expected_role,
    uint32_t self_uid,
    uint32_t peer_uid) {
  if (self_uid != peer_uid || self_exe_path.empty() || peer_exe_path.empty()) {
    return false;
  }
  if (HasDeletedSuffix(self_exe_path) || HasDeletedSuffix(peer_exe_path)) {
    return false;
  }
  const std::string_view expected_binary =
      expected_role == LocalIpcPeerRole::kApp ? kAppBinaryName : kHelperBinaryName;
  auto expected_path = ResolveSiblingExecutablePath(self_exe_path, expected_binary);
  return expected_path.has_value() && *expected_path == peer_exe_path;
}

bool VerifyUnixPeer(int fd, LocalIpcPeerRole expected_role) {
  struct ucred cred{};
  socklen_t len = sizeof(cred);
  if (::getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &len) != 0 ||
      len != sizeof(cred) || cred.pid <= 0) {
    return false;
  }
  const uint32_t self_uid = static_cast<uint32_t>(::geteuid());
  if (static_cast<uint32_t>(cred.uid) != self_uid) {
    return false;
  }

  int pidfd = -1;
#ifdef SO_PEERPIDFD
  socklen_t pidfd_len = sizeof(pidfd);
  if (::getsockopt(fd, SOL_SOCKET, SO_PEERPIDFD, &pidfd, &pidfd_len) != 0) {
    pidfd = -1;
  }
#endif

  const auto self_exe = QueryCurrentProcessExecutablePath();
  const std::string peer_exe = ReadProcExe(cred.pid);
  bool ok = self_exe.has_value() &&
            VerifyPeerIdentityFields(*self_exe, peer_exe, expected_role, self_uid,
                                     static_cast<uint32_t>(cred.uid));

  if (pidfd >= 0) {
    if (ok) {
      struct pollfd pfd{pidfd, POLLIN, 0};
      const int prc = ::poll(&pfd, 1, 0);
      if (prc > 0 && (pfd.revents & POLLIN) != 0) {
        ok = false;
      }
    }
    ::close(pidfd);
  } else if (ok) {
    struct ucred recheck{};
    socklen_t rlen = sizeof(recheck);
    if (::getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &recheck, &rlen) != 0 ||
        recheck.pid != cred.pid || recheck.uid != cred.uid) {
      ok = false;
    }
  }
  return ok;
}

int ConnectUnixSocket(const std::string& socket_path) {
  struct sockaddr_un addr{};
  if (socket_path.size() >= sizeof(addr.sun_path)) {
    errno = ENAMETOOLONG;
    return -1;
  }
  const int fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (fd < 0) {
    return -1;
  }
  addr.sun_family = AF_UNIX;
  std::memcpy(addr.sun_path, socket_path.c_str(), socket_path.size() + 1);
  if (::connect(fd, reinterpret_cast<struct sockaddr*>(&addr), sizeof(addr)) != 0) {
    const int err = errno;
    ::close(fd);
    errno = err;
    return -1;
  }
  return fd;
}

int ConnectVerifiedUnixSocket(const std::string& socket_path, LocalIpcPeerRole expected_role) {
  const int fd = ConnectUnixSocket(socket_path);
  if (fd < 0) {
    return -1;
  }
  if (!VerifyUnixPeer(fd, expected_role)) {
    ::close(fd);
    errno = EACCES;
    return -1;
  }
  return fd;
}

FrameReadStatus ReadFrame(int fd, std::vector<uint8_t>* out_bytes, int stop_fd) {
  if (out_bytes != nullptr) {
    SecureWipe(*out_bytes);
  }
  uint8_t header[4]{};
  const auto hdr_status = ReadExact(fd, header, sizeof(header), stop_fd);
  if (hdr_status != FrameReadStatus::kOk) {
    return hdr_status;
  }
  const uint32_t length =
      static_cast<uint32_t>(header[0]) |
      (static_cast<uint32_t>(header[1]) << 8) |
      (static_cast<uint32_t>(header[2]) << 16) |
      (static_cast<uint32_t>(header[3]) << 24);
  if (length > kMaxLocalIpcFrameBytes) {
    return FrameReadStatus::kProtocolError;
  }
  std::vector<uint8_t> payload(length);
  if (length > 0) {
    const auto body_status = ReadExact(fd, payload.data(), length, stop_fd);
    if (body_status != FrameReadStatus::kOk) {
      SecureWipe(payload);
      return body_status;
    }
  }
  if (out_bytes != nullptr) {
    *out_bytes = std::move(payload);
  } else {
    SecureWipe(payload);
  }
  return FrameReadStatus::kOk;
}

FileResult<bool> WriteFrame(
    int fd, const std::vector<uint8_t>& bytes, int timeout_ms, int stop_fd) {
  if (bytes.size() > kMaxLocalIpcFrameBytes) {
    return FileResult<bool>::Err("tooLarge", PosixError(EMSGSIZE));
  }
  const uint32_t length = static_cast<uint32_t>(bytes.size());
  std::vector<uint8_t> frame(4 + bytes.size());
  frame[0] = static_cast<uint8_t>(length & 0xFF);
  frame[1] = static_cast<uint8_t>((length >> 8) & 0xFF);
  frame[2] = static_cast<uint8_t>((length >> 16) & 0xFF);
  frame[3] = static_cast<uint8_t>((length >> 24) & 0xFF);
  if (!bytes.empty()) {
    std::memcpy(frame.data() + 4, bytes.data(), bytes.size());
  }
  auto res = WriteExact(fd, frame.data(), frame.size(), timeout_ms, stop_fd, true);
  SecureWipe(frame);
  return res;
}

FrameReadStatus ReadSyncFrame(int fd, std::vector<uint8_t>* out_bytes) {
  return ReadFrame(fd, out_bytes, -1);
}

FileResult<bool> WriteSyncFrame(int fd, const std::vector<uint8_t>& bytes) {
  if (bytes.size() > kMaxLocalIpcFrameBytes) {
    return FileResult<bool>::Err("tooLarge", PosixError(EMSGSIZE));
  }
  const uint32_t length = static_cast<uint32_t>(bytes.size());
  std::vector<uint8_t> frame(4 + bytes.size());
  frame[0] = static_cast<uint8_t>(length & 0xFF);
  frame[1] = static_cast<uint8_t>((length >> 8) & 0xFF);
  frame[2] = static_cast<uint8_t>((length >> 16) & 0xFF);
  frame[3] = static_cast<uint8_t>((length >> 24) & 0xFF);
  if (!bytes.empty()) {
    std::memcpy(frame.data() + 4, bytes.data(), bytes.size());
  }
  auto res = WriteExact(fd, frame.data(), frame.size(), 0, -1, false);
  SecureWipe(frame);
  return res;
}

}  // namespace keeva::linux_host
