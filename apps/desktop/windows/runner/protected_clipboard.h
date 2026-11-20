#ifndef RUNNER_PROTECTED_CLIPBOARD_H_
#define RUNNER_PROTECTED_CLIPBOARD_H_

#include <windows.h>
#include <wtsapi32.h>

#include <climits>
#include <cstdint>
#include <cstring>
#include <ctime>
#include <optional>
#include <string>

struct Clipboard {
  static constexpr UINT_PTR kTimer = 0x4b4c;
  bool copied_sensitive_text = false;
  uint64_t generation = 1;
  std::optional<DWORD> expiry_clear_sequence;

  std::string Context() const { return std::to_string(generation); }

  bool Revoke(HWND owner) {
    ++generation;
    return Clear(owner);
  }
  uint64_t copied_at = 0;
  uint64_t lifetime = 0;

  uint64_t Remaining() const {
    const auto elapsed = (GetTickCount64() - copied_at) / 1000;
    return lifetime > elapsed ? lifetime - elapsed : 0;
  }

  bool OwnsCopy(HWND owner) const {
    // Windows may advance the sequence when it synthesizes text formats.
    return copied_sensitive_text && GetClipboardOwner() == owner;
  }

  std::optional<int64_t> Notice(HWND owner) const {
    if (OwnsCopy(owner)) {
      const auto remaining = Remaining();
      if (remaining != 0) return static_cast<int64_t>(remaining);
      return std::nullopt;
    }
    if (expiry_clear_sequence &&
        GetClipboardSequenceNumber() == *expiry_clear_sequence) {
      return 0;
    }
    return std::nullopt;
  }

  bool Clear(HWND owner, bool expiry = false) {
    expiry_clear_sequence.reset();
    if (OwnsCopy(owner)) {
      // Once withdrawn, a busy clipboard must be retried at the next tick.
      lifetime = 0;
      if (!OpenClipboard(owner)) return false;
      bool cleared = true;
      if (OwnsCopy(owner)) {
        cleared = EmptyClipboard();
        if (cleared && expiry) {
          const DWORD sequence = GetClipboardSequenceNumber();
          if (sequence != 0) expiry_clear_sequence = sequence;
        }
      }
      CloseClipboard();
      if (!cleared) return false;
    }
    copied_sensitive_text = false;
    KillTimer(owner, kTimer);
    return true;
  }

  bool HandleWindowEvent(HWND owner, UINT message, WPARAM event) {
    if (message == WM_CLOSE) return !Revoke(owner);
    if (message == WM_TIMER && event == kTimer) {
      if (copied_sensitive_text && (!Remaining() || !OwnsCopy(owner))) {
        Clear(owner, true);
      }
      return true;
    }
    if ((message == WM_WTSSESSION_CHANGE &&
         (event == WTS_SESSION_LOCK || event == WTS_CONSOLE_DISCONNECT ||
          event == WTS_REMOTE_DISCONNECT || event == WTS_SESSION_LOGOFF)) ||
        (message == WM_POWERBROADCAST && event == PBT_APMSUSPEND) ||
        (message == WM_ENDSESSION && event != FALSE) || message == WM_DESTROY) {
      Revoke(owner);
    }
    return false;
  }

  static bool Publish(UINT format, const void* data, size_t size) {
    if (!format) return false;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size);
    if (!memory) return false;
    void* target = GlobalLock(memory);
    if (target) {
      std::memcpy(target, data, size);
      GlobalUnlock(memory);
      if (SetClipboardData(format, memory)) return true;
      if (void* wipe = GlobalLock(memory)) {
        SecureZeroMemory(wipe, size);
        GlobalUnlock(memory);
      }
    }
    GlobalFree(memory);
    return false;
  }

  bool Copy(HWND owner, const std::string& context, const std::string& text,
            uint64_t start, uint64_t end) {
    if (context != Context() || text.empty() || text.size() > INT_MAX ||
        text.find('\0') != std::string::npos) return false;
    const auto within_window = [start, end](uint64_t now) {
      return (!start || now >= start) && now < end;
    };
    if (!within_window(static_cast<uint64_t>(std::time(nullptr)))) return false;
    const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
        text.data(), static_cast<int>(text.size()), nullptr, 0);
    if (!count) return false;
    std::wstring wide(static_cast<size_t>(count), L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
        static_cast<int>(text.size()), wide.data(), count);
    bool copied = false;
    if (OpenClipboard(owner)) {
      const auto now = static_cast<uint64_t>(std::time(nullptr));
      if (within_window(now) && SetTimer(owner, kTimer, 250, nullptr)) {
        if (EmptyClipboard()) {
          expiry_clear_sequence.reset();
          const DWORD disabled = 0;
          copied = Publish(RegisterClipboardFormatW(L"CanIncludeInClipboardHistory"),
                           &disabled, sizeof(disabled)) &&
              Publish(RegisterClipboardFormatW(L"CanUploadToCloudClipboard"),
                      &disabled, sizeof(disabled)) &&
              Publish(CF_UNICODETEXT, wide.c_str(), (wide.size() + 1) * sizeof(wchar_t));
          if (!copied) EmptyClipboard();
          copied_sensitive_text = copied;
          copied_at = GetTickCount64();
          lifetime = end - now;
        }
        if (!copied_sensitive_text) KillTimer(owner, kTimer);
      }
      CloseClipboard();
    }
    SecureZeroMemory(wide.data(), wide.size() * sizeof(wchar_t));
    return copied;
  }
};

#endif  // RUNNER_PROTECTED_CLIPBOARD_H_
