#include "utils.h"

#include <fcntl.h>
#include <limits.h>
#include <pwd.h>
#include <sys/stat.h>
#include <unistd.h>

#include <array>
#include <cerrno>
#include <cstring>

namespace keeva::linux_host {

namespace {

constexpr char kBase64Alphabet[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

int Base64Value(unsigned char ch) {
  if (ch >= 'A' && ch <= 'Z') return ch - 'A';
  if (ch >= 'a' && ch <= 'z') return ch - 'a' + 26;
  if (ch >= '0' && ch <= '9') return ch - '0' + 52;
  if (ch == '+') return 62;
  if (ch == '/') return 63;
  return -1;
}

bool CreateParentChain(std::string_view path) {
  if (path.empty() || path == "/") {
    return true;
  }
  std::string current;
  current.reserve(path.size());
  size_t i = 0;
  if (path.front() == '/') {
    current.push_back('/');
    i = 1;
  }
  while (i < path.size()) {
    size_t next = path.find('/', i);
    if (next == std::string_view::npos) {
      next = path.size();
    }
    std::string_view segment = path.substr(i, next - i);
    if (!segment.empty() && segment != ".") {
      if (current.size() > 1 || (!current.empty() && current.back() != '/')) {
        current.push_back('/');
      }
      current.append(segment);
      if (::mkdir(current.c_str(), 0700) != 0 && errno != EEXIST) {
        return false;
      }
    }
    i = next + 1;
  }
  return true;
}

}  // namespace

void SecureWipeBytes(void* data, size_t size) {
  if (data == nullptr || size == 0) {
    return;
  }
#if defined(__GLIBC__) && (__GLIBC__ > 2 || (__GLIBC__ == 2 && __GLIBC_MINOR__ >= 25))
  ::explicit_bzero(data, size);
#else
  volatile uint8_t* ptr = static_cast<volatile uint8_t*>(data);
  while (size-- > 0) {
    *ptr++ = 0;
  }
#endif
}

void SecureWipe(std::string& value) {
  if (!value.empty()) {
    SecureWipeBytes(value.data(), value.size());
    value.clear();
  }
}

void SecureWipe(std::vector<uint8_t>& value) {
  if (!value.empty()) {
    SecureWipeBytes(value.data(), value.size());
    value.clear();
  }
}

std::string Base64Encode(const std::vector<uint8_t>& data) {
  std::string out;
  out.reserve(((data.size() + 2) / 3) * 4);
  size_t i = 0;
  while (i + 3 <= data.size()) {
    uint32_t triple = (static_cast<uint32_t>(data[i]) << 16) |
                      (static_cast<uint32_t>(data[i + 1]) << 8) |
                      static_cast<uint32_t>(data[i + 2]);
    out.push_back(kBase64Alphabet[(triple >> 18) & 0x3F]);
    out.push_back(kBase64Alphabet[(triple >> 12) & 0x3F]);
    out.push_back(kBase64Alphabet[(triple >> 6) & 0x3F]);
    out.push_back(kBase64Alphabet[triple & 0x3F]);
    i += 3;
  }
  const size_t rem = data.size() - i;
  if (rem == 1) {
    uint32_t triple = static_cast<uint32_t>(data[i]) << 16;
    out.push_back(kBase64Alphabet[(triple >> 18) & 0x3F]);
    out.push_back(kBase64Alphabet[(triple >> 12) & 0x3F]);
    out.push_back('=');
    out.push_back('=');
  } else if (rem == 2) {
    uint32_t triple = (static_cast<uint32_t>(data[i]) << 16) |
                      (static_cast<uint32_t>(data[i + 1]) << 8);
    out.push_back(kBase64Alphabet[(triple >> 18) & 0x3F]);
    out.push_back(kBase64Alphabet[(triple >> 12) & 0x3F]);
    out.push_back(kBase64Alphabet[(triple >> 6) & 0x3F]);
    out.push_back('=');
  }
  return out;
}

std::optional<std::vector<uint8_t>> Base64Decode(std::string_view encoded) {
  if (encoded.empty()) {
    return std::vector<uint8_t>{};
  }
  if ((encoded.size() % 4) != 0) {
    return std::nullopt;
  }
  std::vector<uint8_t> out;
  out.reserve((encoded.size() / 4) * 3);
  for (size_t i = 0; i < encoded.size(); i += 4) {
    const unsigned char c0 = static_cast<unsigned char>(encoded[i]);
    const unsigned char c1 = static_cast<unsigned char>(encoded[i + 1]);
    const unsigned char c2 = static_cast<unsigned char>(encoded[i + 2]);
    const unsigned char c3 = static_cast<unsigned char>(encoded[i + 3]);
    const int v0 = Base64Value(c0);
    const int v1 = Base64Value(c1);
    if (v0 < 0 || v1 < 0) {
      SecureWipe(out);
      return std::nullopt;
    }
    const bool pad2 = (c2 == '=');
    const bool pad3 = (c3 == '=');
    if (pad2 && !pad3) {
      SecureWipe(out);
      return std::nullopt;
    }
    if ((pad2 || pad3) && (i + 4 != encoded.size())) {
      SecureWipe(out);
      return std::nullopt;
    }
    const int v2 = pad2 ? 0 : Base64Value(c2);
    const int v3 = pad3 ? 0 : Base64Value(c3);
    if (v2 < 0 || v3 < 0) {
      SecureWipe(out);
      return std::nullopt;
    }
    const uint32_t triple = (static_cast<uint32_t>(v0) << 18) |
                            (static_cast<uint32_t>(v1) << 12) |
                            (static_cast<uint32_t>(v2) << 6) |
                            static_cast<uint32_t>(v3);
    out.push_back(static_cast<uint8_t>((triple >> 16) & 0xFF));
    if (!pad2) {
      out.push_back(static_cast<uint8_t>((triple >> 8) & 0xFF));
    }
    if (!pad3) {
      out.push_back(static_cast<uint8_t>(triple & 0xFF));
    }
  }
  return out;
}

std::optional<std::string> QueryCurrentProcessExecutablePath() {
  std::array<char, PATH_MAX> buf{};
  const ssize_t n = ::readlink("/proc/self/exe", buf.data(), buf.size() - 1);
  if (n <= 0) {
    return std::nullopt;
  }
  buf[static_cast<size_t>(n)] = '\0';
  return std::string(buf.data(), static_cast<size_t>(n));
}

std::optional<std::string> QueryHomeDirectory() {
  struct passwd pwd{};
  struct passwd* result = nullptr;
  long buf_size = ::sysconf(_SC_GETPW_R_SIZE_MAX);
  if (buf_size <= 0) {
    buf_size = 16384;
  }
  std::vector<char> buf(static_cast<size_t>(buf_size));
  if (::getpwuid_r(::getuid(), &pwd, buf.data(), buf.size(), &result) == 0 &&
      result != nullptr && result->pw_dir != nullptr && result->pw_dir[0] == '/') {
    return std::string(result->pw_dir);
  }
  const char* env_home = ::getenv("HOME");
  if (env_home != nullptr && env_home[0] == '/') {
    return std::string(env_home);
  }
  return std::nullopt;
}

FileResult<std::string> EnsurePrivateDirectory(std::string_view path) {
  if (path.empty() || path.front() != '/' || path.find('\0') != std::string_view::npos) {
    return FileResult<std::string>::Err("invalidReference");
  }
  std::string owned(path);
  while (owned.size() > 1 && owned.back() == '/') {
    owned.pop_back();
  }
  struct stat st{};
  if (::lstat(owned.c_str(), &st) != 0) {
    if (errno != ENOENT) {
      const int err = errno;
      if (err == ENOTDIR || err == ELOOP || err == EACCES || err == EPERM) {
        return FileResult<std::string>::Err("permissionDenied", PosixError(err));
      }
      return FileResult<std::string>::Err("io", PosixError(err));
    }
    if (!CreateParentChain(owned)) {
      const int err = errno;
      if (err == EACCES || err == EPERM || err == EROFS) {
        return FileResult<std::string>::Err("permissionDenied", PosixError(err));
      }
      return FileResult<std::string>::Err("io", PosixError(err));
    }
  } else if (S_ISLNK(st.st_mode)) {
    return FileResult<std::string>::Err("permissionDenied", PosixError(ELOOP));
  } else if (!S_ISDIR(st.st_mode)) {
    return FileResult<std::string>::Err("permissionDenied", PosixError(ENOTDIR));
  }

  const int fd = ::open(owned.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) {
    const int err = errno;
    // Linux returns ENOTDIR (20) rather than ELOOP (40) for O_DIRECTORY | O_NOFOLLOW on a symlink.
    if (err == ENOTDIR || err == ELOOP || err == EACCES || err == EPERM) {
      return FileResult<std::string>::Err("permissionDenied", PosixError(err));
    }
    return FileResult<std::string>::Err("io", PosixError(err));
  }
  struct stat dir_st{};
  const int fstat_rc = ::fstat(fd, &dir_st);
  const int fstat_err = errno;
  if (fstat_rc != 0) {
    ::close(fd);
    return FileResult<std::string>::Err("io", PosixError(fstat_err));
  }
  if (!S_ISDIR(dir_st.st_mode) || dir_st.st_uid != ::geteuid()) {
    ::close(fd);
    return FileResult<std::string>::Err("permissionDenied", PosixError(EACCES));
  }
  if ((dir_st.st_mode & 0777) != 0700) {
    if (::fchmod(fd, 0700) != 0) {
      const int err = errno;
      ::close(fd);
      return FileResult<std::string>::Err("permissionDenied", PosixError(err));
    }
  }
  ::close(fd);
  return FileResult<std::string>::Ok(std::move(owned));
}

}  // namespace keeva::linux_host
