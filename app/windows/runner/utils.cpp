#include "utils.h"

#include <windows.h>

#include <shellapi.h>

std::optional<std::string> Utf8FromUtf16(std::wstring_view utf16) {
  if (utf16.empty()) {
    return std::string();
  }
  if (utf16.size() > static_cast<size_t>(INT_MAX)) {
    return std::nullopt;
  }
  const int input_len = static_cast<int>(utf16.size());
  const int target_len = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16.data(), input_len, nullptr, 0, nullptr, nullptr);
  if (target_len <= 0) {
    return std::nullopt;
  }
  std::string out(static_cast<size_t>(target_len), '\0');
  const int written = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16.data(), input_len, out.data(), target_len, nullptr,
      nullptr);
  if (written != target_len) {
    SecureWipe(out);
    return std::nullopt;
  }
  return out;
}

std::optional<std::wstring> Utf16FromUtf8(std::string_view utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  if (utf8.size() > static_cast<size_t>(INT_MAX)) {
    return std::nullopt;
  }
  const int input_len = static_cast<int>(utf8.size());
  const int target_len = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), input_len, nullptr, 0);
  if (target_len <= 0) {
    return std::nullopt;
  }
  std::wstring out(static_cast<size_t>(target_len), L'\0');
  const int written = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), input_len, out.data(), target_len);
  if (written != target_len) {
    SecureWipe(out);
    return std::nullopt;
  }
  return out;
}

std::vector<std::string> GetCommandLineArguments() {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return {};
  }
  std::vector<std::string> args;
  for (int i = 1; i < argc; ++i) {
    if (auto converted = Utf8FromUtf16(argv[i])) {
      args.push_back(std::move(*converted));
    }
  }
  ::LocalFree(argv);
  return args;
}

std::wstring ExecutableDataDirectory() {
  std::wstring buffer(MAX_PATH, L'\0');
  for (;;) {
    const DWORD len =
        ::GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (len == 0) {
      return L"data";
    }
    if (len < buffer.size()) {
      buffer.resize(len);
      break;
    }
    if (buffer.size() >= 32768) {
      return L"data";
    }
    buffer.resize(buffer.size() * 2, L'\0');
  }
  const size_t slash = buffer.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return L"data";
  }
  return buffer.substr(0, slash) + L"\\data";
}

void SecureWipe(std::vector<uint8_t>& buffer) {
  if (!buffer.empty()) {
    ::SecureZeroMemory(buffer.data(), buffer.size());
    buffer.clear();
  }
}

void SecureWipe(std::string& text) {
  if (!text.empty()) {
    ::SecureZeroMemory(text.data(), text.size());
    text.clear();
  }
}

void SecureWipe(std::wstring& text) {
  if (!text.empty()) {
    ::SecureZeroMemory(text.data(), text.size() * sizeof(wchar_t));
    text.clear();
  }
}
