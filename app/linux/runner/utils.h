#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace keeva::linux_host {

struct SystemError {
  std::string domain;
  int32_t code = 0;
};

struct FileOpError {
  std::string code;
  std::optional<SystemError> system;
};

template <typename T>
struct FileResult {
  std::optional<T> value;
  std::optional<FileOpError> error;

  bool ok() const { return value.has_value() && !error.has_value(); }

  static FileResult<T> Ok(T v) { return FileResult<T>{std::move(v), std::nullopt}; }

  static FileResult<T> Err(std::string code, std::optional<SystemError> sys = std::nullopt) {
    return FileResult<T>{std::nullopt, FileOpError{std::move(code), std::move(sys)}};
  }
};

inline SystemError PosixError(int err) {
  return SystemError{"posix", static_cast<int32_t>(err)};
}

void SecureWipeBytes(void* data, size_t size);
void SecureWipe(std::string& value);
void SecureWipe(std::vector<uint8_t>& value);

std::string Base64Encode(const std::vector<uint8_t>& data);
std::optional<std::vector<uint8_t>> Base64Decode(std::string_view encoded);

std::optional<std::string> QueryCurrentProcessExecutablePath();
std::optional<std::string> QueryHomeDirectory();

FileResult<std::string> EnsurePrivateDirectory(std::string_view path);

}  // namespace keeva::linux_host

#endif  // RUNNER_UTILS_H_
