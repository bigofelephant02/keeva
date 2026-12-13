#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

std::optional<std::string> Utf8FromUtf16(std::wstring_view utf16);
std::optional<std::wstring> Utf16FromUtf8(std::string_view utf8);

std::vector<std::string> GetCommandLineArguments();
std::wstring ExecutableDataDirectory();

void SecureWipe(std::vector<uint8_t>& buffer);
void SecureWipe(std::string& text);
void SecureWipe(std::wstring& text);

#endif  // RUNNER_UTILS_H_
