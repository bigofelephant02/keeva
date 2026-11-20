// Standalone Windows system regression. Compile with MSVC /EHsc /std:c++17,
// link user32.lib, and run without NDEBUG to keep the checks active.
#include "../apps/desktop/windows/runner/protected_clipboard.h"

#include <cassert>
#include <cstdio>
#include <cwchar>
#include <future>
#include <thread>

#ifdef NDEBUG
#error This system test requires assertions
#endif

int main() {
  HWINSTA initial = GetProcessWindowStation();
  HWINSTA station = CreateWindowStationW(nullptr, 0, WINSTA_ALL_ACCESS, nullptr);
  assert(station && station != initial && SetProcessWindowStation(station));
  USEROBJECTFLAGS flags{};
  assert(GetUserObjectInformationW(station, UOI_FLAGS, &flags, sizeof(flags), nullptr));
  assert(!(flags.dwFlags & WSF_VISIBLE));
  HDESK desk = CreateDesktopW(L"KeeluneClipboardVerification", nullptr, nullptr,
      0, DESKTOP_CREATEWINDOW | DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS, nullptr);
  assert(desk && SetThreadDesktop(desk));
  HWND owner = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 1, 1,
                               nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  assert(owner && OpenClipboard(owner));
  if (CountClipboardFormats() != 0) {
    assert(!GetClipboardOwner());
    auto stale = GetClipboardData(CF_UNICODETEXT);
    auto* stale_text = static_cast<const wchar_t*>(GlobalLock(stale));
    assert(stale_text && std::wcscmp(stale_text, L"synthetic only") == 0);
    GlobalUnlock(stale);
    assert(EmptyClipboard());
  }
  assert(CloseClipboard());
  Clipboard clipboard;
  const auto original_context = clipboard.Context();
  const auto expires = [](int seconds) {
    return static_cast<uint64_t>(std::time(nullptr) + seconds);
  };
  assert(clipboard.Copy(owner, original_context, "synthetic only", 0, expires(30)));
  assert(clipboard.Notice(owner).has_value());
  assert(GetClipboardOwner() == owner && IsClipboardFormatAvailable(CF_UNICODETEXT));
  assert(OpenClipboard(owner));
  auto* text_handle = GetClipboardData(CF_UNICODETEXT);
  assert(text_handle);
  auto* text = static_cast<const wchar_t*>(GlobalLock(text_handle));
  assert(text && std::wcscmp(text, L"synthetic only") == 0);
  GlobalUnlock(text_handle);
  for (const auto* format : {L"CanIncludeInClipboardHistory", L"CanUploadToCloudClipboard"}) {
    auto* handle = GetClipboardData(RegisterClipboardFormatW(format));
    assert(handle);
    auto* marker = static_cast<const DWORD*>(GlobalLock(handle));
    assert(marker && *marker == 0);
    GlobalUnlock(handle);
  }
  assert(CloseClipboard());
  std::promise<void> opened, release;
  auto unhold = release.get_future();
  std::thread peer([&] {
    assert(SetThreadDesktop(desk) && OpenClipboard(nullptr));
    opened.set_value();
    unhold.wait();
    assert(CloseClipboard());
  });
  opened.get_future().wait();
  assert(clipboard.HandleWindowEvent(owner, WM_CLOSE, 0));
  assert(!clipboard.Notice(owner).has_value());
  release.set_value();
  peer.join();
  assert(clipboard.HandleWindowEvent(owner, WM_TIMER, Clipboard::kTimer));
  assert(!IsClipboardFormatAvailable(CF_UNICODETEXT));
  assert(clipboard.Notice(owner) == 0);
  assert(clipboard.HandleWindowEvent(owner, WM_TIMER, Clipboard::kTimer));
  assert(clipboard.Notice(owner) == 0);
  assert(!clipboard.Copy(owner, original_context, "synthetic only", 0, expires(30)));
  assert(clipboard.Copy(owner, clipboard.Context(), "synthetic only", 0, expires(1)));
  Sleep(1250);
  MSG timer{};
  assert(PeekMessageW(&timer, owner, WM_TIMER, WM_TIMER, PM_REMOVE));
  assert(clipboard.HandleWindowEvent(owner, timer.message, timer.wParam));
  assert(!IsClipboardFormatAvailable(CF_UNICODETEXT));
  assert(clipboard.Notice(owner) == 0);
  HWND other = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 1, 1,
                               nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  assert(other);
  constexpr wchar_t foreign[] = L"second synthetic copy";
  const auto publish_foreign = [&] {
    assert(OpenClipboard(other) && EmptyClipboard());
    assert(Clipboard::Publish(CF_UNICODETEXT, foreign, sizeof(foreign)) && CloseClipboard());
  };
  publish_foreign();
  assert(!clipboard.Notice(owner).has_value());
  assert(clipboard.Copy(owner, clipboard.Context(), "synthetic only", 0, expires(30)));
  publish_foreign();
  assert(clipboard.Revoke(owner));
  assert(GetClipboardOwner() == other && IsClipboardFormatAvailable(CF_UNICODETEXT));
  assert(OpenClipboard(other) && EmptyClipboard() && CloseClipboard());
  DestroyWindow(other);
  DestroyWindow(owner);
  std::puts("Windows clipboard passed synthetic copy, history/cloud flags, busy revoke retry, expiry and preservation of a newer copy");
}
