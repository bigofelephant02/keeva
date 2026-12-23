#include <windows.h>
#include <commctrl.h>

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <type_traits>
#include <vector>

#include "clipboard_store.h"
#include "file_store.h"
#include "held_windows.h"
#include "local_ipc.h"
#include "local_ipc_transport.h"
#include "platform_channel_handlers.h"
#include "screen_capture.h"
#include "secure_store.h"
#include "single_instance.h"
#include "tray_icon.h"
#include "utils.h"
#include "web_auth.h"
#include "win32_window.h"
#include "resource.h"

namespace {

using keeva::win::ApplicationSupportDirectory;
using keeva::win::AtomicReplaceFile;
using keeva::win::ClearClipboardIfToken;
using keeva::win::ClipboardClearStatus;
using keeva::win::DescribePathReference;
using keeva::win::DecodePathReference;
using keeva::win::DroppedFileHandles;
using keeva::win::EncodePathReference;
using keeva::win::OpenHttpOrHttpsUrl;
using keeva::win::ProcessClipboardImageBytes;
using keeva::win::ReadBoundedFile;
using keeva::win::SaveGrantStore;
using keeva::win::WriteClipboardText;
using keeva::win::WriteExclusiveNewFile;

int g_failures = 0;

void Check(bool condition, const char* expr, int line) {
  if (!condition) {
    std::fprintf(stderr, "FAIL line %d: %s\n", line, expr);
    ++g_failures;
  }
}

#define CHECK(expr) Check((expr), #expr, __LINE__)

struct TempDir {
  std::wstring path;

  TempDir() {
    wchar_t base[MAX_PATH]{};
    const DWORD len = ::GetTempPathW(MAX_PATH, base);
    CHECK(len > 0 && len < MAX_PATH);
    path = std::wstring(base) + L"keeva_win_test_" + std::to_wstring(::GetCurrentProcessId()) +
           L"_" + std::to_wstring(::GetTickCount64());
    CHECK(::CreateDirectoryW(path.c_str(), nullptr) != FALSE);
  }

  ~TempDir() { CleanupRecursive(path); }

  std::wstring Child(const std::wstring& name) const { return path + L"\\" + name; }

 private:
  static void CleanupRecursive(const std::wstring& dir) {
    WIN32_FIND_DATAW fd{};
    const std::wstring pattern = dir + L"\\*";
    HANDLE find = ::FindFirstFileW(pattern.c_str(), &fd);
    if (find != INVALID_HANDLE_VALUE) {
      do {
        if (std::wcscmp(fd.cFileName, L".") == 0 || std::wcscmp(fd.cFileName, L"..") == 0) {
          continue;
        }
        const std::wstring item = dir + L"\\" + fd.cFileName;
        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
          CleanupRecursive(item);
        } else {
          ::SetFileAttributesW(item.c_str(), FILE_ATTRIBUTE_NORMAL);
          ::DeleteFileW(item.c_str());
        }
      } while (::FindNextFileW(find, &fd));
      ::FindClose(find);
    }
    ::RemoveDirectoryW(dir.c_str());
  }
};

std::vector<uint8_t> Bytes(const char* s) {
  return std::vector<uint8_t>(s, s + std::strlen(s));
}

void WriteRawFile(const std::wstring& path, const std::vector<uint8_t>& bytes) {
  HANDLE h = ::CreateFileW(
      path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  CHECK(h != INVALID_HANDLE_VALUE);
  DWORD written = 0;
  CHECK(::WriteFile(h, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr) != FALSE);
  CHECK(written == bytes.size());
  ::CloseHandle(h);
}

std::vector<uint8_t> MakeTiny2x2Dib() {
  BITMAPINFOHEADER bih{};
  bih.biSize = sizeof(BITMAPINFOHEADER);
  bih.biWidth = 2;
  bih.biHeight = 2;
  bih.biPlanes = 1;
  bih.biBitCount = 24;
  bih.biCompression = BI_RGB;
  // 2 pixels * 3 bytes = 6 bytes, padded to 4-byte stride = 8 bytes per row * 2 rows = 16 bytes.
  std::vector<uint8_t> dib(sizeof(BITMAPINFOHEADER) + 16, 0x7F);
  std::memcpy(dib.data(), &bih, sizeof(bih));
  return dib;
}

void TestApplicationSupportDirectory() {
  auto dir = ApplicationSupportDirectory();
  CHECK(dir.ok() && !dir.value->empty());
  const auto suffix = std::string("\\Keeva");
  CHECK(dir.value->size() >= suffix.size() &&
        dir.value->compare(dir.value->size() - suffix.size(), suffix.size(), suffix) == 0);
  auto wide = Utf16FromUtf8(*dir.value);
  CHECK(wide.has_value());
  const DWORD attrs = ::GetFileAttributesW(wide->c_str());
  CHECK(attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0);
}

void TestReferenceRoundtripAndInvalid() {
  const std::wstring sample = L"D:\\\u5408\u6210\u5e93\\keeva-\u6d4b\u8bd5.kdbx";
  auto enc = EncodePathReference(sample);
  CHECK(enc.ok());
  auto dec = DecodePathReference(*enc.value);
  CHECK(dec.ok() && *dec.value == sample);
  CHECK(!DecodePathReference("").ok());
  CHECK(!DecodePathReference("!!!not-base64!!!").ok());
}

void TestReadFileBoundsReadonlyAndDirectory(const TempDir& dir) {
  const std::wstring file = dir.Child(L"read-\u6d4b\u8bd5.kdbx");
  WriteRawFile(file, Bytes("hello-world"));
  auto desc = DescribePathReference(file);
  CHECK(desc.ok());
  CHECK(desc.value->writable == true);

  auto read_ok = ReadBoundedFile(desc.value->reference, 11);
  CHECK(read_ok.ok());
  CHECK(read_ok.value->bytes == Bytes("hello-world"));
  CHECK(read_ok.value->identity.has_value());
  CHECK(read_ok.value->identity->scope == "win32-file-id");
  CHECK(read_ok.value->writable == true);

  auto too_large = ReadBoundedFile(desc.value->reference, 10);
  CHECK(!too_large.ok() && too_large.error->code == "tooLarge");

  CHECK(::SetFileAttributesW(file.c_str(), FILE_ATTRIBUTE_READONLY) != FALSE);
  auto ro = ReadBoundedFile(desc.value->reference, 11);
  CHECK(ro.ok() && ro.value->writable == false);
  auto ro_replace = AtomicReplaceFile(desc.value->reference, Bytes("new"));
  CHECK(!ro_replace.ok() && ro_replace.error->code == "permissionDenied");
  CHECK(::SetFileAttributesW(file.c_str(), FILE_ATTRIBUTE_NORMAL) != FALSE);

  auto dir_ref = EncodePathReference(dir.path);
  CHECK(dir_ref.ok());
  auto dir_read = ReadBoundedFile(*dir_ref.value, 100);
  CHECK(!dir_read.ok() && dir_read.error->code == "permissionDenied");
}

void TestWriteNewFileAndAtomicReplace(const TempDir& dir) {
  SaveGrantStore grants;
  const std::wstring existing = dir.Child(L"existing.kdbx");
  WriteRawFile(existing, Bytes("old"));
  CHECK(!grants.CreateGrant(existing).ok());

  const std::wstring target = dir.Child(L"\u65b0\u5efa-\u5e93.kdbx");
  auto grant = grants.CreateGrant(target);
  CHECK(grant.ok());
  CHECK(grant.value->destination_identity.has_value());
  CHECK(::GetFileAttributesW(target.c_str()) == INVALID_FILE_ATTRIBUTES);

  auto created = WriteExclusiveNewFile(grants, grant.value->token, Bytes("initial"));
  CHECK(created.ok());
  CHECK(created.value->identity.has_value());
  CHECK(created.value->reference.writable == true);
  CHECK(!WriteExclusiveNewFile(grants, grant.value->token, Bytes("again")).ok());

  auto read1 = ReadBoundedFile(created.value->reference.reference, 64);
  CHECK(read1.ok() && read1.value->bytes == Bytes("initial"));

  auto replaced = AtomicReplaceFile(created.value->reference.reference, Bytes("updated-payload"));
  CHECK(replaced.ok());
  CHECK(replaced.value->value != read1.value->identity->value);

  auto read2 = ReadBoundedFile(created.value->reference.reference, 64);
  CHECK(read2.ok() && read2.value->bytes == Bytes("updated-payload"));
  CHECK(read2.value->identity->value == replaced.value->value);

  const std::wstring discarded_path = dir.Child(L"discarded.kdbx");
  auto discard_grant = grants.CreateGrant(discarded_path);
  CHECK(discard_grant.ok());
  grants.DiscardGrant(discard_grant.value->token);
  CHECK(!WriteExclusiveNewFile(grants, discard_grant.value->token, Bytes("x")).ok());
  CHECK(::GetFileAttributesW(discarded_path.c_str()) == INVALID_FILE_ATTRIBUTES);

  auto missing_ref = EncodePathReference(dir.Child(L"does-not-exist.kdbx"));
  CHECK(missing_ref.ok());
  auto missing_replace = AtomicReplaceFile(*missing_ref.value, Bytes("x"));
  CHECK(!missing_replace.ok() && missing_replace.error->code == "notFound");

  auto dir_ref = EncodePathReference(dir.path);
  CHECK(dir_ref.ok());
  auto dir_replace = AtomicReplaceFile(*dir_ref.value, Bytes("x"));
  CHECK(!dir_replace.ok() && dir_replace.error->code == "permissionDenied");
}

void TestDropHandlesAndUrlValidation(const TempDir& dir) {
  DroppedFileHandles drops;
  CHECK(!drops.RegisterDrop(dir.path).ok());

  const std::wstring dropped_file = dir.Child(L"dropped.kdbx");
  WriteRawFile(dropped_file, Bytes("drop"));
  auto h1 = drops.RegisterDrop(dropped_file);
  CHECK(h1.ok());
  auto taken = drops.TakeDrop(*h1.value);
  CHECK(taken.ok() && *taken.value == dropped_file);
  CHECK(!drops.TakeDrop(*h1.value).ok());

  auto h2 = drops.RegisterDrop(dropped_file);
  CHECK(h2.ok());
  drops.DiscardDrop(*h2.value);
  CHECK(!drops.TakeDrop(*h2.value).ok());

  CHECK(!OpenHttpOrHttpsUrl(""));
  CHECK(!OpenHttpOrHttpsUrl("file:///C:/Windows/System32/calc.exe"));
  CHECK(!OpenHttpOrHttpsUrl("javascript:alert(1)"));
  CHECK(!OpenHttpOrHttpsUrl("https://example.com\n"));
}

void TestClipboardTextAndImages() {
  HWND clip_hwnd = ::CreateWindowExW(
      0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, nullptr, nullptr);
  CHECK(clip_hwnd != nullptr);

  auto tok1 = WriteClipboardText(clip_hwnd, "synthetic-secret-1", true);
  CHECK(tok1.ok());
  const UINT exclude_fmt = ::RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing");
  const UINT history_fmt = ::RegisterClipboardFormatW(L"CanIncludeInClipboardHistory");
  const UINT cloud_fmt = ::RegisterClipboardFormatW(L"CanUploadToCloudClipboard");
  CHECK(exclude_fmt != 0 && ::IsClipboardFormatAvailable(exclude_fmt) != FALSE);
  CHECK(history_fmt != 0 && ::IsClipboardFormatAvailable(history_fmt) != FALSE);
  CHECK(cloud_fmt != 0 && ::IsClipboardFormatAvailable(cloud_fmt) != FALSE);

  auto tok2 = WriteClipboardText(clip_hwnd, "synthetic-secret-2", false);
  CHECK(tok2.ok() && *tok2.value != *tok1.value);
  CHECK(ClearClipboardIfToken(clip_hwnd, *tok1.value).status == ClipboardClearStatus::kOwnerChanged);
  const auto clear2 = ClearClipboardIfToken(clip_hwnd, *tok2.value);
  CHECK(clear2.status == ClipboardClearStatus::kCleared);
  CHECK(ClearClipboardIfToken(clip_hwnd, *tok2.value).status == ClipboardClearStatus::kOwnerChanged);
  CHECK(ClearClipboardIfToken(clip_hwnd, "not-a-number").status == ClipboardClearStatus::kFailed);
  if (clip_hwnd != nullptr) {
    ::DestroyWindow(clip_hwnd);
  }

  auto empty = ProcessClipboardImageBytes(std::nullopt, std::nullopt, 2048, 4096);
  CHECK(!empty.ok() && empty.error->code == "empty");

  auto dib = MakeTiny2x2Dib();
  auto png = ProcessClipboardImageBytes(std::nullopt, dib, 16, 4096);
  CHECK(png.ok() && png.value->size() >= 8 && (*png.value)[0] == 137 && (*png.value)[1] == 80);

  auto edge_limit = ProcessClipboardImageBytes(png.value, std::nullopt, 1, 4096);
  CHECK(!edge_limit.ok() && edge_limit.error->code == "tooLarge");

  auto byte_limit = ProcessClipboardImageBytes(png.value, std::nullopt, 16, 4);
  CHECK(!byte_limit.ok() && byte_limit.error->code == "tooLarge");

  auto bad_png = ProcessClipboardImageBytes(Bytes("not-a-png"), std::nullopt, 16, 4096);
  CHECK(!bad_png.ok() && bad_png.error->code == "failed");
}

void TestHeldSecondaryWindows() {
  using keeva::win::HeldSecondaryWindows;
  using keeva::win::SecondaryWindowVisibility;

  const auto ordered = HeldSecondaryWindows::OrderedIds(
      {"z", "a", "m", "a"},
      {"m", "stale", "z", "m"});
  CHECK(ordered.size() == 3);
  CHECK(ordered[0] == "m" && ordered[1] == "z" && ordered[2] == "a");

  HeldSecondaryWindows held;
  constexpr uintptr_t kHandle1 = 0x1001;
  constexpr uintptr_t kHandle2 = 0x2002;

  held.BeginPrompt("req-1", "settings", kHandle1, {false, true});
  held.BeginPrompt("req-1", "settings", kHandle1, {true, false});
  held.FinishPrompt("req-1", "settings", false);
  held.MarkHidden("settings", kHandle1, {true, false});
  const auto after_abort = held.TakeRestoreState("settings", kHandle1);
  CHECK(after_abort.has_value() && after_abort->visible && !after_abort->minimized);

  held.BeginPrompt("req-2", "settings", kHandle1, {false, true});
  held.FinishPrompt("req-2", "settings", true);
  held.MarkHidden("settings", kHandle1, {true, false});
  held.MarkHidden("settings", kHandle1, {false, false});
  CHECK(!held.TakeRestoreState("settings", kHandle2).has_value());

  held.BeginPrompt("req-3", "settings", kHandle1, {true, true});
  held.MarkHidden("settings", kHandle1, {false, false});
  const auto restored = held.TakeRestoreState("settings", kHandle1);
  CHECK(restored.has_value() && restored->visible && restored->minimized);
  CHECK(!held.TakeRestoreState("settings", kHandle1).has_value());

  held.MarkHidden("settings", kHandle1, {true, false});
  held.Remove("settings");
  CHECK(!held.TakeRestoreState("settings", kHandle1).has_value());

  held.MarkHidden("settings", kHandle1, {true, false});
  held.RemoveAll();
  CHECK(!held.TakeRestoreState("settings", kHandle1).has_value());
}

void TestSingleInstanceGuard() {
  using keeva::win::ActivateExistingInstanceMessage;
  using keeva::win::SingleInstanceGuard;

  CHECK(ActivateExistingInstanceMessage() != 0);
  const std::wstring mutex_name =
      L"Local\\Keeva.Test.SingleInstance." + std::to_wstring(::GetCurrentProcessId());
  SingleInstanceGuard g1;
  SingleInstanceGuard g2;
  CHECK(g1.Acquire(mutex_name.c_str()));
  CHECK(!g2.Acquire(mutex_name.c_str()));
  g1.Release();
  CHECK(g2.Acquire(mutex_name.c_str()));
}

void TestIconResourceFrames(const char* path, const std::vector<int>& expected_sizes) {
  FILE* input = nullptr;
  CHECK(::fopen_s(&input, path, "rb") == 0);
  if (input == nullptr) {
    return;
  }
  std::fseek(input, 0, SEEK_END);
  const long length = std::ftell(input);
  std::rewind(input);
  std::vector<uint8_t> bytes(static_cast<size_t>(length));
  CHECK(std::fread(bytes.data(), 1, bytes.size(), input) == bytes.size());
  std::fclose(input);
  const auto u16 = [&bytes](size_t offset) {
    return static_cast<uint16_t>(bytes[offset] | bytes[offset + 1] << 8);
  };
  const auto u32 = [&bytes](size_t offset) {
    return static_cast<uint32_t>(bytes[offset]) |
           static_cast<uint32_t>(bytes[offset + 1]) << 8 |
           static_cast<uint32_t>(bytes[offset + 2]) << 16 |
           static_cast<uint32_t>(bytes[offset + 3]) << 24;
  };
  CHECK(bytes.size() >= 6 + expected_sizes.size() * 16);
  CHECK(u16(0) == 0 && u16(2) == 1);
  CHECK(u16(4) == expected_sizes.size());
  for (size_t i = 0; i < expected_sizes.size(); ++i) {
    const size_t entry = 6 + i * 16;
    const int size = expected_sizes[i];
    CHECK(bytes[entry] == (size == 256 ? 0 : size));
    CHECK(bytes[entry + 1] == bytes[entry]);
    CHECK(u16(entry + 4) == 1 && u16(entry + 6) == 32);
    const size_t frame_size = u32(entry + 8);
    const size_t offset = u32(entry + 12);
    CHECK(offset + frame_size <= bytes.size());
    if (offset + frame_size > bytes.size()) {
      continue;
    }
    if (size == 256) {
      const uint8_t signature[] = {137, 80, 78, 71, 13, 10, 26, 10};
      CHECK(std::memcmp(bytes.data() + offset, signature, sizeof(signature)) == 0);
    } else {
      const size_t stride = (size + 31) / 32 * 4;
      const size_t mask_offset = offset + 40 + size * size * 4;
      CHECK(u32(offset) == 40);
      CHECK(u32(offset + 4) == static_cast<uint32_t>(size));
      CHECK(u32(offset + 8) == static_cast<uint32_t>(size * 2));
      CHECK(u16(offset + 12) == 1 && u16(offset + 14) == 32);
      CHECK(u32(offset + 16) == BI_RGB);
      CHECK(frame_size == 40 + size * size * 4 + stride * size);
      bool has_visible = false;
      bool has_transparent = false;
      for (int y = 0; y < size; ++y) {
        for (int x = 0; x < size; ++x) {
          const uint8_t alpha = bytes[offset + 40 + (y * size + x) * 4 + 3];
          const bool mask = (bytes[mask_offset + y * stride + x / 8] & (0x80 >> (x % 8))) != 0;
          CHECK(mask == (alpha == 0));
          has_visible |= alpha != 0;
          has_transparent |= alpha == 0;
        }
      }
      CHECK(has_visible && has_transparent);
    }
    auto wide_path = ::Utf16FromUtf8(path);
    CHECK(wide_path.has_value());
    HICON loaded = static_cast<HICON>(::LoadImageW(
        nullptr, wide_path->c_str(), IMAGE_ICON, size, size, LR_LOADFROMFILE));
    CHECK(loaded != nullptr);
    if (loaded != nullptr) {
      ICONINFO info{};
      CHECK(::GetIconInfo(loaded, &info));
      BITMAP bitmap{};
      CHECK(::GetObjectW(info.hbmColor, sizeof(bitmap), &bitmap) == sizeof(bitmap));
      CHECK(bitmap.bmWidth == size && bitmap.bmHeight == size);
      ::DeleteObject(info.hbmColor);
      ::DeleteObject(info.hbmMask);
      ::DestroyIcon(loaded);
    }
  }
}

void TestWindowMinimizedSizingAndIcons() {
  class HostWindow : public Win32Window {
   public:
    int dpi_changes = 0;
    LRESULT Dispatch(UINT message, WPARAM wparam, LPARAM lparam) {
      return MessageHandler(GetHandle(), message, wparam, lparam);
    }
   protected:
    void OnDpiChanged() override { ++dpi_changes; }
  };
  HostWindow window;
  CHECK(window.Create(L"Synthetic host", {0, 0}, {400, 300}));
  if (window.GetHandle() == nullptr) {
    return;
  }
  CHECK(!window.IsVisible());
  CHECK(::SendMessageW(window.GetHandle(), WM_GETICON, ICON_BIG, 0) != 0);
  CHECK(::SendMessageW(window.GetHandle(), WM_GETICON, ICON_SMALL, 0) != 0);
  const LPARAM default_icon = reinterpret_cast<LPARAM>(::LoadIconW(nullptr, IDI_APPLICATION));
  CHECK(::SendMessageW(window.GetHandle(), WM_GETICON, ICON_BIG, 0) != default_icon);
  CHECK(::SendMessageW(window.GetHandle(), WM_GETICON, ICON_SMALL, 0) != default_icon);
  WNDCLASSEXW registered{};
  registered.cbSize = sizeof(registered);
  CHECK(::GetClassInfoExW(::GetModuleHandleW(nullptr),
                         keeva::win::kMainWindowClassName, &registered));
  CHECK(registered.hIcon != nullptr);
  CHECK(registered.hIconSm != nullptr);
  HWND child = ::CreateWindowExW(0, L"STATIC", L"", WS_CHILD, 0, 0, 120, 90,
                                window.GetHandle(), nullptr, ::GetModuleHandleW(nullptr), nullptr);
  CHECK(child != nullptr);
  window.SetChildContent(child);
  ::MoveWindow(child, 0, 0, 120, 90, FALSE);
  RECT before{};
  ::GetWindowRect(child, &before);
  CHECK(window.Dispatch(WM_SIZE, SIZE_MINIMIZED, 0) == 0);
  RECT after{};
  ::GetWindowRect(child, &after);
  CHECK(::EqualRect(&before, &after));
  RECT suggested{};
  ::GetWindowRect(window.GetHandle(), &suggested);
  const HICON old_icon = reinterpret_cast<HICON>(
      ::SendMessageW(window.GetHandle(), WM_GETICON, ICON_BIG, 0));
  window.Dispatch(WM_DPICHANGED, MAKELONG(96, 96), reinterpret_cast<LPARAM>(&suggested));
  CHECK(window.dpi_changes == 1);
  CHECK(::SendMessageW(window.GetHandle(), WM_GETICON, ICON_BIG, 0) != 0);
  ICONINFO released{};
  CHECK(!::GetIconInfo(old_icon, &released));
  const LONG_PTR style = ::GetWindowLongPtrW(window.GetHandle(), GWL_STYLE);
  ::SetWindowLongPtrW(window.GetHandle(), GWL_STYLE, style | WS_MINIMIZE);
  CHECK(::IsIconic(window.GetHandle()));
  NCCALCSIZE_PARAMS actual{};
  actual.rgrc[0] = suggested;
  NCCALCSIZE_PARAMS expected = actual;
  const LRESULT expected_result = ::DefWindowProcW(
      window.GetHandle(), WM_NCCALCSIZE, TRUE, reinterpret_cast<LPARAM>(&expected));
  const LRESULT actual_result = window.Dispatch(
      WM_NCCALCSIZE, TRUE, reinterpret_cast<LPARAM>(&actual));
  CHECK(actual_result == expected_result);
  CHECK(::EqualRect(&actual.rgrc[0], &expected.rgrc[0]));
  ::SetWindowLongPtrW(window.GetHandle(), GWL_STYLE, style);
  CHECK(!window.IsVisible());
  window.Destroy();
  CHECK(window.GetHandle() == nullptr);
  CHECK(!::IsWindow(child));
}

void TestWindowReentrantChildDestroyDuringOnDestroy() {
  class HostWindow : public Win32Window {
   public:
    int reentrant_messages = 0;

    void OwnChild(HWND child) {
      child_.reset(child);
      SetChildContent(child);
    }

   protected:
    void OnDestroy() override {
      destroying_ = true;
      RECT before{};
      CHECK(::GetWindowRect(child_.get(), &before));
      ::SendMessageW(GetHandle(), WM_SIZE, SIZE_RESTORED, 0);
      RECT after{};
      CHECK(::GetWindowRect(child_.get(), &after));
      CHECK(::EqualRect(&before, &after));
      child_.reset();
      destroying_ = false;
    }

    LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                           LPARAM lparam) noexcept override {
      if (destroying_ && message == WM_PARENTNOTIFY && LOWORD(wparam) == WM_DESTROY) {
        ++reentrant_messages;
        CHECK(child_ == nullptr);
      }
      return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
    }

   private:
    struct ChildDeleter {
      void operator()(HWND child) const noexcept {
        CHECK(::DestroyWindow(child));
      }
    };
    std::unique_ptr<std::remove_pointer_t<HWND>, ChildDeleter> child_;
    bool destroying_ = false;
  };

  HostWindow window;
  CHECK(window.Create(L"Synthetic reentrant host", {0, 0}, {400, 300}));
  if (window.GetHandle() == nullptr) {
    return;
  }
  HWND child = ::CreateWindowExW(0, L"STATIC", L"", WS_CHILD, 0, 0, 120, 90,
                                window.GetHandle(), nullptr, ::GetModuleHandleW(nullptr), nullptr);
  CHECK(child != nullptr);
  if (child == nullptr) {
    window.Destroy();
    return;
  }
  window.OwnChild(child);
  CHECK(::MoveWindow(child, 0, 0, 120, 90, FALSE));
  CHECK(!window.IsVisible());
  window.Destroy();
  CHECK(window.reentrant_messages > 0);
  CHECK(window.GetHandle() == nullptr);
  CHECK(!::IsWindow(child));
}

void TestWindowActivatePreservesMaximizedAndClearsTopmost() {
  Win32Window window(true);
  CHECK(window.Create(L"Synthetic activate test", {40, 40}, {480, 320}));
  HWND hwnd = window.GetHandle();
  CHECK(hwnd != nullptr);
  if (hwnd == nullptr) {
    return;
  }

  // Hidden -> ActivateWindow makes it visible without leaving WS_EX_TOPMOST set.
  CHECK(!window.IsVisible());
  window.ActivateWindow();
  CHECK(window.IsVisible());
  CHECK(!window.IsMinimized());
  CHECK((::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0);

  // Maximized -> ActivateWindow must keep maximized geometry instead of SW_SHOWNORMAL.
  ::ShowWindow(hwnd, SW_MAXIMIZE);
  CHECK(::IsZoomed(hwnd) != FALSE);
  window.ActivateWindow();
  CHECK(::IsZoomed(hwnd) != FALSE);
  CHECK((::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0);

  // Hide while maximized -> ActivateWindow restores visibility and keeps maximized state.
  window.HideWindow();
  CHECK(!window.IsVisible());
  window.ActivateWindow();
  CHECK(window.IsVisible());
  CHECK(::IsZoomed(hwnd) != FALSE);
  CHECK((::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0);

  // Minimized -> ActivateWindow restores from iconic state.
  ::ShowWindow(hwnd, SW_MINIMIZE);
  CHECK(window.IsMinimized());
  window.ActivateWindow();
  CHECK(!window.IsMinimized());
  CHECK(window.IsVisible());
  CHECK((::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0);

  window.Destroy();
}

void TestWindowInactiveActivateDoesNotFocusChild() {
  struct FocusCounter {
    int set_focus_count = 0;
    static LRESULT CALLBACK SubclassProc(
        HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam,
        UINT_PTR subclass_id, DWORD_PTR ref_data) noexcept {
      auto* self = reinterpret_cast<FocusCounter*>(ref_data);
      if (msg == WM_SETFOCUS && self != nullptr) {
        ++self->set_focus_count;
      } else if (msg == WM_NCDESTROY) {
        ::RemoveWindowSubclass(hwnd, SubclassProc, subclass_id);
      }
      return ::DefSubclassProc(hwnd, msg, wparam, lparam);
    }
  };

  Win32Window window(true);
  CHECK(window.Create(L"Synthetic focus guard test", {60, 60}, {420, 280}));
  HWND hwnd = window.GetHandle();
  CHECK(hwnd != nullptr);
  if (hwnd == nullptr) {
    return;
  }
  HWND child = ::CreateWindowExW(
      0, L"STATIC", L"", WS_CHILD | WS_VISIBLE, 0, 0, 420, 280,
      hwnd, nullptr, ::GetModuleHandleW(nullptr), nullptr);
  CHECK(child != nullptr);
  if (child == nullptr) {
    window.Destroy();
    return;
  }

  FocusCounter counter;
  window.SetChildContent(child);
  CHECK(::SetWindowSubclass(
            child, FocusCounter::SubclassProc, 99,
            reinterpret_cast<DWORD_PTR>(&counter)) != FALSE);

  window.ActivateWindow();
  // Move focus to the parent first so any SetFocus(child) emits WM_SETFOCUS.
  ::SetFocus(hwnd);
  counter.set_focus_count = 0;

  // Deactivating must NOT steal focus back to child_content_.
  ::SendMessageW(hwnd, WM_ACTIVATE, MAKEWPARAM(WA_INACTIVE, FALSE), 0);
  CHECK(counter.set_focus_count == 0);

  // Activating while minimized (HIWORD != 0) must NOT focus child_content_.
  ::SendMessageW(hwnd, WM_ACTIVATE, MAKEWPARAM(WA_ACTIVE, TRUE), 0);
  CHECK(counter.set_focus_count == 0);

  // Active non-minimized WM_ACTIVATE restores focus to child_content_ when foreground.
  if (::GetForegroundWindow() == hwnd) {
    ::SendMessageW(hwnd, WM_ACTIVATE, MAKEWPARAM(WA_ACTIVE, FALSE), 0);
    CHECK(counter.set_focus_count > 0);
  }

  window.Destroy();
}

void TestTrayIconPresentation() {
  using keeva::win::EscapeMenuAmpersands;
  using keeva::win::FormatTrayTooltip;
  using keeva::win::TrayAction;
  using keeva::win::TrayItemPresentation;

  TrayItemPresentation valid{
      "Keeva - Demo",
      {
          TrayAction{"show", "Show", true, "ref-show"},
          TrayAction{"lock", "Lock", false, ""},
      },
  };
  valid.primary_reference = "opaque-primary";
  valid.actions[0].separator_before = true;
  valid.actions.push_back(TrayAction{"quit", "Quit", true, "ref-quit", true});
  CHECK(valid.IsValid());
  HMENU menu = keeva::win::CreateTrayPopupMenu(valid);
  CHECK(menu != nullptr);
  if (menu != nullptr) {
    CHECK(::GetMenuItemCount(menu) == 6);
    CHECK((::GetMenuState(menu, 1, MF_BYPOSITION) & MF_SEPARATOR) != 0);
    CHECK((::GetMenuState(menu, 2, MF_BYPOSITION) & MF_SEPARATOR) == 0);
    CHECK((::GetMenuState(menu, 4, MF_BYPOSITION) & MF_SEPARATOR) != 0);
    ::DestroyMenu(menu);
  }
  HMENU headerless = keeva::win::CreateTrayPopupMenu(
      TrayItemPresentation{"", {TrayAction{"one", "One", true, "opaque", true}}, ""});
  CHECK(headerless != nullptr);
  if (headerless != nullptr) {
    CHECK(::GetMenuItemCount(headerless) == 1);
    CHECK((::GetMenuState(headerless, 0, MF_BYPOSITION) & MF_SEPARATOR) == 0);
    ::DestroyMenu(headerless);
  }
  CHECK(valid.EnabledReferenceForIndex(0) == std::optional<std::string>("ref-show"));
  CHECK(!valid.EnabledReferenceForIndex(1).has_value());
  CHECK(!valid.EnabledReferenceForIndex(9).has_value());

  TrayItemPresentation invalid{
      "Keeva",
      {TrayAction{"broken", "Broken", true, ""}},
  };
  CHECK(!invalid.IsValid());

  CHECK(EscapeMenuAmpersands(L"Lock & Quit && More") == L"Lock && Quit &&&& More");
  CHECK(FormatTrayTooltip(L"") == L"Keeva");
  const std::wstring long_header(200, L'A');
  CHECK(FormatTrayTooltip(long_header).size() == 127);

  const auto icon_path = ::Utf16FromUtf8(KEEVA_WINDOWS_APP_ICON_PATH);
  CHECK(icon_path.has_value());
  HICON loaded_ico = static_cast<HICON>(::LoadImageW(
      nullptr, icon_path->c_str(), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), LR_LOADFROMFILE));
  CHECK(loaded_ico != nullptr);
  if (loaded_ico != nullptr) {
    ::DestroyIcon(loaded_ico);
  }

  HWND tray_hwnd = ::CreateWindowExW(
      0, L"STATIC", L"KeevaTrayTest", 0, 0, 0, 0, 0,
      nullptr, nullptr, ::GetModuleHandleW(nullptr), nullptr);
  CHECK(tray_hwnd != nullptr);
  if (tray_hwnd != nullptr) {
    keeva::win::TrayIconController tray;
    std::vector<std::string> selected;
    const auto on_select = [&selected](const std::string& reference) { selected.push_back(reference); };
    tray.Attach(tray_hwnd, WM_APP + 42, on_select, []() { return false; });
    CHECK(keeva::win::DispatchTrayPrimary(valid, WM_LBUTTONUP, false, on_select));
    CHECK(keeva::win::DispatchTrayPrimary(valid, WM_LBUTTONDBLCLK, false, on_select));
    CHECK(selected == std::vector<std::string>({"opaque-primary", "opaque-primary"}));
    CHECK(keeva::win::DispatchTrayPrimary(valid, WM_LBUTTONUP, true, on_select));
    CHECK(!keeva::win::DispatchTrayPrimary(valid, WM_RBUTTONUP, false, on_select));
    CHECK(!keeva::win::DispatchTrayPrimary(valid, WM_CONTEXTMENU, false, on_select));
    CHECK(selected.size() == 2);
    valid.primary_reference.clear();
    CHECK(keeva::win::DispatchTrayPrimary(valid, WM_LBUTTONUP, false, on_select));
    CHECK(selected.size() == 2);
    CHECK(!tray.SetPresentation(invalid));
    tray.OnDpiChanged();
    CHECK(tray.SetPresentation(std::nullopt));
    tray.HandleTrayMessage(WM_LBUTTONUP);
    CHECK(selected.size() == 2);
    tray.Remove();
    ::DestroyWindow(tray_hwnd);
  }
}

uint32_t ReadBigEndianU32(const std::vector<uint8_t>& bytes, size_t offset) {
  return (static_cast<uint32_t>(bytes[offset]) << 24) |
         (static_cast<uint32_t>(bytes[offset + 1]) << 16) |
         (static_cast<uint32_t>(bytes[offset + 2]) << 8) |
         static_cast<uint32_t>(bytes[offset + 3]);
}

void TestScreenCaptureEncoderAndDisplaySelection() {
  using keeva::win::ComputeBoundedDimensions;
  using keeva::win::DisplayMonitorInfo;
  using keeva::win::EncodeBoundedGrayscalePng;
  using keeva::win::SelectCaptureDisplay;

  CHECK(ComputeBoundedDimensions(800, 600, 1024) == std::make_pair(800, 600));
  CHECK(ComputeBoundedDimensions(3840, 2160, 1920) == std::make_pair(1920, 1080));
  CHECK(ComputeBoundedDimensions(1080, 2400, 1200) == std::make_pair(540, 1200));
  CHECK(ComputeBoundedDimensions(10000, 1, 100) == std::make_pair(100, 1));
  CHECK(!ComputeBoundedDimensions(0, 100, 100).has_value());
  CHECK(!ComputeBoundedDimensions(100, 100, 0).has_value());

  const HMONITOR mon1 = reinterpret_cast<HMONITOR>(static_cast<uintptr_t>(0x101));
  const HMONITOR mon2 = reinterpret_cast<HMONITOR>(static_cast<uintptr_t>(0x202));
  const std::vector<DisplayMonitorInfo> monitors{
      DisplayMonitorInfo{1, mon1, RECT{0, 0, 1920, 1080}, false},
      DisplayMonitorInfo{2, mon2, RECT{1920, 0, 3840, 1080}, true},
  };
  const auto explicit_hit = SelectCaptureDisplay(monitors, 1, mon2);
  CHECK(explicit_hit.has_value() && explicit_hit->id == 1);
  CHECK(!SelectCaptureDisplay(monitors, 99, mon2).has_value());
  const auto preferred_hit = SelectCaptureDisplay(monitors, std::nullopt, mon1);
  CHECK(preferred_hit.has_value() && preferred_hit->id == 1);
  const auto primary_hit = SelectCaptureDisplay(monitors, std::nullopt, nullptr);
  CHECK(primary_hit.has_value() && primary_hit->id == 2);
  CHECK(!SelectCaptureDisplay({}, std::nullopt, nullptr).has_value());

  constexpr int kWidth = 64;
  constexpr int kHeight = 32;
  std::vector<uint8_t> bgra(static_cast<size_t>(kWidth * kHeight * 4), 0);
  for (int y = 0; y < kHeight; ++y) {
    for (int x = 0; x < kWidth; ++x) {
      const size_t idx = static_cast<size_t>((y * kWidth + x) * 4);
      bgra[idx + 0] = static_cast<uint8_t>((x * 4) & 0xFF);
      bgra[idx + 1] = static_cast<uint8_t>((y * 8) & 0xFF);
      bgra[idx + 2] = static_cast<uint8_t>(((x + y) * 3) & 0xFF);
      bgra[idx + 3] = 255;
    }
  }

  const auto encoded = EncodeBoundedGrayscalePng(
      bgra.data(), kWidth, kHeight, kWidth * 4, 32, 65536);
  CHECK(encoded.ok());
  const auto& png = *encoded.value;
  CHECK(png.size() >= 26);
  CHECK(png[0] == 137 && png[1] == 80 && png[2] == 78 && png[3] == 71);
  CHECK(png[4] == 13 && png[5] == 10 && png[6] == 26 && png[7] == 10);
  CHECK(ReadBigEndianU32(png, 16) == 32);
  CHECK(ReadBigEndianU32(png, 20) == 16);
  CHECK(png[24] == 8);
  CHECK(png[25] == 0);

  const auto too_small = EncodeBoundedGrayscalePng(
      bgra.data(), kWidth, kHeight, kWidth * 4, 32, 16);
  CHECK(!too_small.ok() && too_small.error->code == "tooLarge");

  const auto bad_edge = EncodeBoundedGrayscalePng(
      bgra.data(), kWidth, kHeight, kWidth * 4, 0, 65536);
  CHECK(!bad_edge.ok() && bad_edge.error->code == "failed");

  const auto bad_ptr = EncodeBoundedGrayscalePng(
      nullptr, kWidth, kHeight, kWidth * 4, 32, 65536);
  CHECK(!bad_ptr.ok() && bad_ptr.error->code == "failed");
}

void TestWebAuthValidationAndLifecycle() {
  using keeva::win::ExtractCallbackUriFromArgs;
  using keeva::win::FilterOutCallbackUriArgs;
  using keeva::win::IsValidCustomCallbackScheme;
  using keeva::win::IsValidHttpsAuthUrl;
  using keeva::win::kCopyDataWebAuthCallbackMagic;
  using keeva::win::ParseWebAuthCopyData;
  using keeva::win::WebAuthController;
  using keeva::win::WebAuthOutcome;

  CHECK(IsValidCustomCallbackScheme("keeva"));
  CHECK(IsValidCustomCallbackScheme("keeva-auth+1.0"));
  CHECK(!IsValidCustomCallbackScheme(""));
  CHECK(!IsValidCustomCallbackScheme("1scheme"));
  CHECK(!IsValidCustomCallbackScheme("https"));
  CHECK(!IsValidCustomCallbackScheme("HTTP"));
  CHECK(!IsValidCustomCallbackScheme("javascript"));

  CHECK(IsValidHttpsAuthUrl("https://synthetic.invalid/oauth2/authorize?state=abc"));
  CHECK(IsValidHttpsAuthUrl("HTTPS://synthetic.invalid:8443/auth"));
  CHECK(!IsValidHttpsAuthUrl("http://synthetic.invalid/auth"));
  CHECK(!IsValidHttpsAuthUrl("https:///missing-host"));
  CHECK(!IsValidHttpsAuthUrl("https://:8443/missing-host"));
  CHECK(!IsValidHttpsAuthUrl("https://synthetic.invalid/a b"));

  const std::vector<std::string> argv{
      "--flag",
      "https://synthetic.invalid/ignored",
      "keeva://auth/dropbox?code=123&state=xyz",
      "--other",
  };
  CHECK(ExtractCallbackUriFromArgs(argv) ==
        std::optional<std::string>("keeva://auth/dropbox?code=123&state=xyz"));
  const auto filtered = FilterOutCallbackUriArgs(argv);
  CHECK(filtered.size() == 3);
  CHECK(filtered[0] == "--flag" && filtered[1] == "https://synthetic.invalid/ignored" &&
        filtered[2] == "--other");

  std::string valid_uri = "keeva://auth/dropbox?code=ok";
  COPYDATASTRUCT valid_cds{};
  valid_cds.dwData = kCopyDataWebAuthCallbackMagic;
  valid_cds.cbData = static_cast<DWORD>(valid_uri.size());
  valid_cds.lpData = valid_uri.data();
  std::string parsed_uri;
  CHECK(ParseWebAuthCopyData(&valid_cds, &parsed_uri) && parsed_uri == valid_uri);

  COPYDATASTRUCT wrong_magic = valid_cds;
  wrong_magic.dwData = 0x1234;
  CHECK(!ParseWebAuthCopyData(&wrong_magic, &parsed_uri));

  std::string http_uri = "https://synthetic.invalid/not-custom";
  COPYDATASTRUCT blocked_scheme = valid_cds;
  blocked_scheme.cbData = static_cast<DWORD>(http_uri.size());
  blocked_scheme.lpData = http_uri.data();
  CHECK(!ParseWebAuthCopyData(&blocked_scheme, &parsed_uri));

  int launch_calls = 0;
  bool next_launch_ok = true;
  int timer_starts = 0;
  int timer_stops = 0;
  WebAuthController controller([&](std::string_view) {
    ++launch_calls;
    return next_launch_ok;
  });
  controller.AttachTimers(
      [&](UINT) { ++timer_starts; },
      [&]() { ++timer_stops; });

  std::optional<WebAuthOutcome> invalid_res;
  controller.Start("http://synthetic.invalid", "keeva",
                   [&](WebAuthOutcome o) { invalid_res = std::move(o); });
  CHECK(invalid_res.has_value() && !invalid_res->ok && invalid_res->error_code == "invalid_request");
  CHECK(launch_calls == 0);

  std::optional<WebAuthOutcome> first_res;
  controller.Start("https://synthetic.invalid/auth", "keeva",
                   [&](WebAuthOutcome o) { first_res = std::move(o); });
  CHECK(controller.has_active() && launch_calls == 1 && timer_starts == 1);

  std::optional<WebAuthOutcome> concurrent_res;
  controller.Start("https://synthetic.invalid/auth2", "keeva",
                   [&](WebAuthOutcome o) { concurrent_res = std::move(o); });
  CHECK(concurrent_res.has_value() && !concurrent_res->ok && concurrent_res->error_code == "failed");

  CHECK(!controller.HandleCallbackUri("other://auth/dropbox?code=1"));
  CHECK(controller.has_active());
  CHECK(controller.HandleCallbackUri("KeEvA://auth/dropbox?code=synthetic"));
  CHECK(!controller.has_active() && timer_stops == 1);
  CHECK(first_res.has_value() && first_res->ok &&
        first_res->callback_url == "KeEvA://auth/dropbox?code=synthetic");
  CHECK(!controller.HandleCallbackUri("keeva://auth/dropbox?code=dup"));

  next_launch_ok = false;
  std::optional<WebAuthOutcome> fail_launch_res;
  controller.Start("https://synthetic.invalid/auth", "keeva",
                   [&](WebAuthOutcome o) { fail_launch_res = std::move(o); });
  CHECK(!controller.has_active() && fail_launch_res.has_value() &&
        !fail_launch_res->ok && fail_launch_res->error_code == "failed" && timer_stops == 2);

  next_launch_ok = true;
  std::optional<WebAuthOutcome> timeout_res;
  controller.Start("https://synthetic.invalid/auth", "keeva",
                   [&](WebAuthOutcome o) { timeout_res = std::move(o); });
  controller.OnTimeout();
  CHECK(!controller.has_active() && timeout_res.has_value() &&
        !timeout_res->ok && timeout_res->error_code == "failed" && timer_stops == 3);
  CHECK(!controller.HandleCallbackUri("keeva://auth/dropbox?code=late"));

  std::optional<WebAuthOutcome> cancel_res;
  controller.Start("https://synthetic.invalid/auth", "keeva",
                   [&](WebAuthOutcome o) { cancel_res = std::move(o); });
  controller.CancelActive();
  CHECK(!controller.has_active() && cancel_res.has_value() &&
        !cancel_res->ok && cancel_res->error_code == "cancelled" && timer_stops == 4);
  CHECK(!controller.HandleCallbackUri("keeva://auth/dropbox?code=late2"));
}

struct FakeWrapperState {
  bool available = true;
  int is_available_calls = 0;
  int wrap_calls = 0;
  int unwrap_calls = 0;
};

class FakeKeyWrapper final : public keeva::win::KeyWrappingBackend {
 public:
  explicit FakeKeyWrapper(FakeWrapperState* state) : state_(state) {}

  bool IsAvailable() override {
    ++state_->is_available_calls;
    return state_->available;
  }

  keeva::win::FileResult<std::vector<uint8_t>> WrapKey(
      const std::vector<uint8_t>& dek) override {
    if (!state_->available) {
      return keeva::win::FileResult<std::vector<uint8_t>>::Err("unavailable");
    }
    ++state_->wrap_calls;
    std::vector<uint8_t> wrapped = dek;
    for (uint8_t& b : wrapped) {
      b ^= 0xA5;
    }
    return keeva::win::FileResult<std::vector<uint8_t>>::Ok(std::move(wrapped));
  }

  keeva::win::FileResult<std::vector<uint8_t>> UnwrapKey(
      const std::vector<uint8_t>& wrapped) override {
    if (!state_->available) {
      return keeva::win::FileResult<std::vector<uint8_t>>::Err("unavailable");
    }
    ++state_->unwrap_calls;
    std::vector<uint8_t> dek = wrapped;
    for (uint8_t& b : dek) {
      b ^= 0xA5;
    }
    return keeva::win::FileResult<std::vector<uint8_t>>::Ok(std::move(dek));
  }

 private:
  FakeWrapperState* state_;
};

struct FakeHelloState {
  bool available = true;
  int is_available_calls = 0;
  keeva::win::HelloVerifyStatus next_status = keeva::win::HelloVerifyStatus::kVerified;
  int verify_calls = 0;
  int cancel_calls = 0;
};

class FakeHelloVerifier final : public keeva::win::HelloVerifier {
 public:
  explicit FakeHelloVerifier(FakeHelloState* state) : state_(state) {}

  bool IsAvailable() override {
    ++state_->is_available_calls;
    return state_->available;
  }

  keeva::win::HelloVerifyStatus Verify(HWND, std::wstring_view) override {
    ++state_->verify_calls;
    return state_->next_status;
  }

  void CancelActive() override { ++state_->cancel_calls; }

 private:
  FakeHelloState* state_;
};

void TestSecureStoreEnvelopesAndPolicies(const TempDir& dir) {
  using keeva::win::HelloVerifyStatus;
  using keeva::win::WindowsSecureStore;

  const std::wstring env_dir = dir.path + L"\\envelopes";
  FakeWrapperState wrap_state;
  FakeHelloState hello_state;
  WindowsSecureStore store(
      env_dir,
      std::make_unique<FakeKeyWrapper>(&wrap_state),
      std::make_unique<FakeHelloVerifier>(&hello_state));

  CHECK(store.BiometricCapability() == "windowsHello");
  wrap_state.available = false;
  CHECK(store.BiometricCapability() == "unavailable");
  wrap_state.available = true;
  hello_state.available = false;
  CHECK(store.BiometricCapability() == "unavailable");
  hello_state.available = true;
  CHECK(store.BiometricCapability() == "windowsHello");

  const std::vector<uint8_t> secret1 = Bytes("synthetic-remote-secret");
  CHECK(store.Put(nullptr, "conn-1", secret1, "whenUnlockedThisDeviceOnly", "").ok());
  CHECK(hello_state.verify_calls == 0);
  auto listed = store.List();
  CHECK(listed.ok() && listed.value->size() == 1 && (*listed.value)[0] == "conn-1");
  const int wrapper_probes_before_get = wrap_state.is_available_calls;
  const int hello_probes_before_get = hello_state.is_available_calls;
  auto got1 = store.Get(nullptr, "conn-1", "");
  CHECK(got1.ok() && *got1.value == secret1 && hello_state.verify_calls == 0);
  CHECK(wrap_state.is_available_calls == wrapper_probes_before_get);
  CHECK(hello_state.is_available_calls == hello_probes_before_get);

  const std::vector<uint8_t> secret2 = Bytes("synthetic-remote-secret-v2");
  CHECK(store.Put(nullptr, "conn-1", secret2, "whenUnlockedThisDeviceOnly", "").ok());
  auto got2 = store.Get(nullptr, "conn-1", "");
  CHECK(got2.ok() && *got2.value == secret2);
  CHECK(store.Delete("conn-1").ok());
  auto missing_get = store.Get(nullptr, "conn-1", "");
  CHECK(!missing_get.ok() && missing_get.error->code == "notFound");
  auto missing_del = store.Delete("conn-1");
  CHECK(missing_del.ok() && *missing_del.value);

  store.CancelPendingAuth();
  CHECK(hello_state.cancel_calls == 1);

  wrap_state.available = false;
  auto no_tpm = store.Put(nullptr, "conn-no-tpm", secret1, "whenUnlockedThisDeviceOnly", "");
  CHECK(!no_tpm.ok() && no_tpm.error->code == "unavailable");
  wrap_state.available = true;

  auto bio_set = store.Put(nullptr, "quick-bad", secret1, "biometryCurrentSet", "Unlock");
  CHECK(!bio_set.ok() && bio_set.error->code == "unavailable");

  auto empty_prompt = store.Put(nullptr, "quick-1", secret1, "windowsHello", "  \t ");
  CHECK(!empty_prompt.ok() && empty_prompt.error->code == "invalidArgument");

  hello_state.next_status = HelloVerifyStatus::kCancelled;
  auto cancelled_put = store.Put(nullptr, "quick-1", secret1, "windowsHello", "Enable Hello");
  CHECK(!cancelled_put.ok() && cancelled_put.error->code == "cancelled");
  CHECK(!store.Get(nullptr, "quick-1", "Unlock").ok());

  hello_state.next_status = HelloVerifyStatus::kVerified;
  CHECK(store.Put(nullptr, "quick-1", secret1, "windowsHello", "Enable Hello").ok());

  const int verify_before_list = hello_state.verify_calls;
  const int unwrap_before_list = wrap_state.unwrap_calls;
  auto list_after_put = store.List();
  CHECK(list_after_put.ok() && list_after_put.value->size() == 1 &&
        (*list_after_put.value)[0] == "quick-1");
  CHECK(hello_state.verify_calls == verify_before_list);
  CHECK(wrap_state.unwrap_calls == unwrap_before_list);

  auto silent_get = store.Get(nullptr, "quick-1", "   ");
  CHECK(!silent_get.ok() && silent_get.error->code == "unavailable");
  CHECK(hello_state.verify_calls == verify_before_list);

  hello_state.next_status = HelloVerifyStatus::kCancelled;
  auto cancelled_get = store.Get(nullptr, "quick-1", "Unlock");
  CHECK(!cancelled_get.ok() && cancelled_get.error->code == "cancelled");
  CHECK(wrap_state.unwrap_calls == unwrap_before_list);

  // Stale auth generation captured before CancelPendingAuth must never invoke HelloVerifier::Verify.
  const uint64_t stale_gen = store.CurrentAuthGeneration();
  store.CancelPendingAuth();
  CHECK(store.CurrentAuthGeneration() != stale_gen);
  const int verify_before_stale = hello_state.verify_calls;
  auto stale_get = store.Get(nullptr, "quick-1", "Unlock", stale_gen);
  CHECK(!stale_get.ok() && stale_get.error->code == "cancelled");
  CHECK(hello_state.verify_calls == verify_before_stale);
  auto stale_put = store.Put(nullptr, "quick-1", secret1, "windowsHello", "Enable Hello", stale_gen);
  CHECK(!stale_put.ok() && stale_put.error->code == "cancelled");
  CHECK(hello_state.verify_calls == verify_before_stale);

  hello_state.next_status = HelloVerifyStatus::kVerified;
  const int wrapper_probes_before_verified_get = wrap_state.is_available_calls;
  const int hello_probes_before_verified_get = hello_state.is_available_calls;
  auto verified_get = store.Get(nullptr, "quick-1", "Unlock");
  CHECK(verified_get.ok() && *verified_get.value == secret1);
  CHECK(wrap_state.is_available_calls == wrapper_probes_before_verified_get);
  CHECK(hello_state.is_available_calls == hello_probes_before_verified_get);

  const int unwrap_before_unavailable_hello = wrap_state.unwrap_calls;
  hello_state.next_status = HelloVerifyStatus::kUnavailable;
  auto unavailable_hello_get = store.Get(nullptr, "quick-1", "Unlock");
  CHECK(!unavailable_hello_get.ok() && unavailable_hello_get.error->code == "unavailable");
  CHECK(wrap_state.unwrap_calls == unwrap_before_unavailable_hello);
  hello_state.next_status = HelloVerifyStatus::kVerified;

  wrap_state.available = false;
  auto unavailable_tpm_get = store.Get(nullptr, "quick-1", "Unlock");
  CHECK(!unavailable_tpm_get.ok() && unavailable_tpm_get.error->code == "unavailable");
  wrap_state.available = true;

  WIN32_FIND_DATAW fd{};
  HANDLE find_h = ::FindFirstFileW((env_dir + L"\\*.env").c_str(), &fd);
  CHECK(find_h != INVALID_HANDLE_VALUE);
  if (find_h != INVALID_HANDLE_VALUE) {
    const std::wstring file_path = env_dir + L"\\" + fd.cFileName;
    ::FindClose(find_h);
    HANDLE fh = ::CreateFileW(
        file_path.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
        OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    CHECK(fh != INVALID_HANDLE_VALUE);
    if (fh != INVALID_HANDLE_VALUE) {
      DWORD sz = ::GetFileSize(fh, nullptr);
      std::vector<uint8_t> raw(sz, 0);
      DWORD nr = 0;
      CHECK(::ReadFile(fh, raw.data(), sz, &nr, nullptr) && nr == sz);
      CHECK(raw.size() > 16 && raw[8] == 2);
      raw[8] = 1;
      ::SetFilePointer(fh, 0, nullptr, FILE_BEGIN);
      DWORD nw = 0;
      CHECK(::WriteFile(fh, raw.data(), sz, &nw, nullptr) && nw == sz);
      ::CloseHandle(fh);
      auto downgrade = store.Get(nullptr, "quick-1", "");
      CHECK(!downgrade.ok() && downgrade.error->code == "failed");

      raw[8] = 2;
      raw.back() ^= 0xFF;
      fh = ::CreateFileW(
          file_path.c_str(), GENERIC_WRITE, 0, nullptr,
          OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
      CHECK(fh != INVALID_HANDLE_VALUE);
      if (fh != INVALID_HANDLE_VALUE) {
        CHECK(::WriteFile(fh, raw.data(), sz, &nw, nullptr) && nw == sz);
        ::CloseHandle(fh);
      }
      auto corrupt = store.Get(nullptr, "quick-1", "Unlock");
      CHECK(!corrupt.ok() && corrupt.error->code == "failed");
    }
  }
}

void TestLocalIpcNamedPipeLoopback() {
  using keeva::win::FileResult;
  using keeva::win::FrameReadStatus;
  using keeva::win::kLocalIpcPeerHelper;
  using keeva::win::kMaxLocalIpcFrameBytes;
  using keeva::win::LocalIpcEventPayload;
  using keeva::win::LocalIpcPeerRole;
  using keeva::win::LocalIpcServer;
  using keeva::win::ReadOverlappedFrame;
  using keeva::win::ResolveNamedPipePath;
  using keeva::win::ValidateLocalIpcEndpoint;
  using keeva::win::VerifyPeerIdentityFields;
  using keeva::win::WriteOverlappedFrame;

  const auto bytes = [](std::string_view value) { return std::vector<uint8_t>(value.begin(), value.end()); };
  for (const char* packet : {"{\"v\":1,\"kind\":\"launch\"}", " { \"kind\" : \"launch\", \"v\" : 1 } "}) {
    CHECK(keeva::win::IsHostLaunchCommand(bytes(packet)));
  }
  for (const char* packet : {
      "{\"v\":true,\"kind\":\"launch\"}", "{\"v\":\"1\",\"kind\":\"launch\"}",
      "{\"v\":2,\"kind\":\"launch\"}", "{\"v\":1,\"kind\":\"handshake\"}",
      "{\"v\":1,\"kind\":\"launch\",\"extra\":0}", "{\"v\":1,\"kind\":\"launch\"}garbage", "invalid"}) {
    CHECK(!keeva::win::IsHostLaunchCommand(bytes(packet)));
  }
  CHECK(keeva::win::EncodeHostStatusFrame("appNotRunning") ==
        bytes("{\"v\":1,\"kind\":\"hostStatus\",\"reason\":\"appNotRunning\"}"));
  CHECK(keeva::win::EncodeHostStatusFrame("invalid").empty());
  const std::wstring test_mutex = L"Local\\Keeva.Launch.Test." + std::to_wstring(::GetCurrentProcessId());
  CHECK(!keeva::win::IsKeevaAppRunning(test_mutex.c_str()));
  {
    keeva::win::SingleInstanceGuard running;
    CHECK(running.Acquire(test_mutex.c_str()));
    CHECK(keeva::win::IsKeevaAppRunning(test_mutex.c_str()));
  }
  CHECK(!keeva::win::IsKeevaAppRunning(test_mutex.c_str()));

  CHECK(ValidateLocalIpcEndpoint("ipc.sock"));
  CHECK(ValidateLocalIpcEndpoint("test-1"));
  CHECK(!ValidateLocalIpcEndpoint(""));
  CHECK(!ValidateLocalIpcEndpoint("."));
  CHECK(!ValidateLocalIpcEndpoint(".."));
  CHECK(!ValidateLocalIpcEndpoint("a/b"));
  CHECK(!ValidateLocalIpcEndpoint("a\\b"));
  CHECK(!ValidateLocalIpcEndpoint("bad\ncfg"));

  auto resolved_a = ResolveNamedPipePath("ipc.sock");
  auto resolved_b = ResolveNamedPipePath("ipc.sock");
  CHECK(resolved_a.ok() && resolved_b.ok() && *resolved_a.value == *resolved_b.value);
  CHECK(resolved_a.value->rfind(L"\\\\.\\pipe\\Keeva.", 0) == 0);

  const std::wstring app_exe = L"C:\\Program Files\\Keeva\\Keeva.exe";
  const std::wstring helper_exe = L"C:\\Program Files\\Keeva\\KeevaNativeMessagingHost.exe";
  const std::wstring wrong_dir_helper = L"C:\\Temp\\KeevaNativeMessagingHost.exe";
  CHECK(keeva::win::ResolveSiblingAppExecutablePath(helper_exe) == std::optional<std::wstring>(app_exe));
  CHECK(!keeva::win::ResolveSiblingAppExecutablePath(app_exe).has_value());
  CHECK(!keeva::win::ResolveSiblingAppExecutablePath(L"KeevaNativeMessagingHost.exe").has_value());
  CHECK(!keeva::win::VerifySiblingAppExecutableForLaunch(helper_exe, L"C:\\synthetic-missing\\Keeva.exe"));
  CHECK(VerifyPeerIdentityFields(
      app_exe, helper_exe, LocalIpcPeerRole::kHelper, std::nullopt, std::nullopt, false));
  CHECK(!VerifyPeerIdentityFields(
      app_exe, wrong_dir_helper, LocalIpcPeerRole::kHelper, std::nullopt, std::nullopt, false));
  CHECK(!VerifyPeerIdentityFields(
      app_exe, app_exe, LocalIpcPeerRole::kHelper, std::nullopt, std::nullopt, false));
  CHECK(VerifyPeerIdentityFields(
      helper_exe, app_exe, LocalIpcPeerRole::kApp, std::nullopt, std::nullopt, false));

  const std::string leaf1(40, 'a');
  const std::string leaf2(40, 'b');
  CHECK(VerifyPeerIdentityFields(
      app_exe, helper_exe, LocalIpcPeerRole::kHelper, leaf1, leaf1, true));
  CHECK(!VerifyPeerIdentityFields(
      app_exe, helper_exe, LocalIpcPeerRole::kHelper, leaf1, leaf1, false));
  CHECK(!VerifyPeerIdentityFields(
      app_exe, helper_exe, LocalIpcPeerRole::kHelper, leaf1, leaf2, true));
  CHECK(!VerifyPeerIdentityFields(
      app_exe, helper_exe, LocalIpcPeerRole::kHelper, leaf1, std::nullopt, true));

  const std::wstring test_pipe =
      L"\\\\.\\pipe\\Keeva.Test." + std::to_wstring(::GetCurrentProcessId());
  struct EventCollector {
    std::mutex mutex;
    std::condition_variable cv;
    std::vector<LocalIpcEventPayload> events;

    void Push(LocalIpcEventPayload ev) {
      std::lock_guard<std::mutex> lock(mutex);
      events.push_back(std::move(ev));
      cv.notify_all();
    }

    bool WaitForCount(size_t target) {
      std::unique_lock<std::mutex> lock(mutex);
      return cv.wait_for(
          lock, std::chrono::milliseconds(3000), [&]() { return events.size() >= target; });
    }
  };

  EventCollector collector;
  LocalIpcServer server(
      [&](LocalIpcEventPayload ev) { collector.Push(std::move(ev)); },
      [&](std::string_view) { return FileResult<std::wstring>::Ok(test_pipe); },
      [](HANDLE, std::string* out_peer) {
        if (out_peer != nullptr) {
          *out_peer = kLocalIpcPeerHelper;
        }
        return true;
      });

  CHECK(server.Listen("loopback").ok());
  auto dup_listen = server.Listen("loopback");
  CHECK(!dup_listen.ok() && dup_listen.error->code == "alreadyExists");

  HANDLE client = ::CreateFileW(
      test_pipe.c_str(),
      GENERIC_READ | GENERIC_WRITE,
      0,
      nullptr,
      OPEN_EXISTING,
      FILE_FLAG_OVERLAPPED,
      nullptr);
  CHECK(client != INVALID_HANDLE_VALUE);
  if (client != INVALID_HANDLE_VALUE) {
    CHECK(collector.WaitForCount(1));
    std::string conn_id;
    {
      std::lock_guard<std::mutex> lock(collector.mutex);
      CHECK(collector.events[0].kind == LocalIpcEventPayload::Kind::kConnected);
      CHECK(collector.events[0].peer == kLocalIpcPeerHelper);
      conn_id = collector.events[0].connection_id;
    }

    const std::vector<uint8_t> client_msg = Bytes("hello-from-client");
    CHECK(WriteOverlappedFrame(client, client_msg, 2000).ok());
    CHECK(collector.WaitForCount(2));
    {
      std::lock_guard<std::mutex> lock(collector.mutex);
      CHECK(collector.events[1].kind == LocalIpcEventPayload::Kind::kMessage);
      CHECK(collector.events[1].connection_id == conn_id);
      CHECK(collector.events[1].bytes == client_msg);
    }

    const std::vector<uint8_t> server_msg = Bytes("hello-from-server");
    CHECK(server.Send(conn_id, server_msg).ok());
    std::vector<uint8_t> client_rx;
    CHECK(ReadOverlappedFrame(client, &client_rx, nullptr) == FrameReadStatus::kOk);
    CHECK(client_rx == server_msg);

    std::vector<uint8_t> oversized(kMaxLocalIpcFrameBytes + 1, 0x5A);
    auto too_big = server.Send(conn_id, oversized);
    CHECK(!too_big.ok() && too_big.error->code == "tooLarge");

    ::CloseHandle(client);
    CHECK(collector.WaitForCount(3));
    {
      std::lock_guard<std::mutex> lock(collector.mutex);
      CHECK(collector.events[2].kind == LocalIpcEventPayload::Kind::kDisconnected);
      CHECK(collector.events[2].connection_id == conn_id);
    }
  }
  CHECK(server.Stop("loopback").ok());
  auto stop_again = server.Stop("loopback");
  CHECK(!stop_again.ok() && stop_again.error->code == "notFound");

  const std::wstring reject_pipe =
      L"\\\\.\\pipe\\Keeva.Reject." + std::to_wstring(::GetCurrentProcessId());
  EventCollector reject_collector;
  LocalIpcServer reject_server(
      [&](LocalIpcEventPayload ev) { reject_collector.Push(std::move(ev)); },
      [&](std::string_view) { return FileResult<std::wstring>::Ok(reject_pipe); },
      [](HANDLE, std::string*) { return false; });
  CHECK(reject_server.Listen("reject").ok());
  HANDLE rejected_client = ::CreateFileW(
      reject_pipe.c_str(),
      GENERIC_READ | GENERIC_WRITE,
      0,
      nullptr,
      OPEN_EXISTING,
      FILE_FLAG_OVERLAPPED,
      nullptr);
  if (rejected_client != INVALID_HANDLE_VALUE) {
    std::vector<uint8_t> dummy;
    const auto rx_status = ReadOverlappedFrame(rejected_client, &dummy, nullptr);
    CHECK(rx_status != FrameReadStatus::kOk);
    ::CloseHandle(rejected_client);
  }
  reject_server.Shutdown();
  {
    std::lock_guard<std::mutex> lock(reject_collector.mutex);
    CHECK(reject_collector.events.empty());
  }
}

struct RecordingState {
  bool succeeded = false;
  bool not_implemented = false;
  std::optional<flutter::EncodableValue> value;
  std::string error_code;
  std::optional<flutter::EncodableValue> error_details;
};

class RecordingMethodResult final : public flutter::MethodResult<flutter::EncodableValue> {
 public:
  explicit RecordingMethodResult(RecordingState* state) : state_(state) {}

 protected:
  void SuccessInternal(const flutter::EncodableValue* result) override {
    state_->succeeded = true;
    if (result != nullptr) {
      state_->value = *result;
    }
  }

  void ErrorInternal(
      const std::string& code,
      const std::string& /*message*/,
      const flutter::EncodableValue* details) override {
    state_->error_code = code;
    if (details != nullptr) {
      state_->error_details = *details;
    }
  }

  void NotImplementedInternal() override { state_->not_implemented = true; }

 private:
  RecordingState* state_;
};

void TestPlatformChannelHandlersAndSyncFraming(const TempDir& dir) {
  using keeva::win::DescribePathReference;
  using keeva::win::DroppedFileHandles;
  using keeva::win::FileOpError;
  using keeva::win::FrameReadStatus;
  using keeva::win::HandleClipboardReadImageCall;
  using keeva::win::HandleCreateReferenceCall;
  using keeva::win::HandleReadFileCall;
  using keeva::win::ParseTrayItemPresentation;
  using keeva::win::ReadSyncFrame;
  using keeva::win::ReplyFileOpError;
  using keeva::win::SystemError;
  using keeva::win::WriteSyncFrame;

  auto immediate_runner = [](keeva::win::AsyncTask task) {
    task([](std::function<void()> cb) {
      if (cb) {
        cb();
      }
    });
  };

  {
    RecordingState state;
    RecordingMethodResult res(&state);
    ReplyFileOpError(&res, FileOpError{"io", SystemError{"win32", 5}});
    CHECK(!state.succeeded && state.error_code == "io" && state.error_details.has_value());
    const auto* details = std::get_if<flutter::EncodableMap>(&*state.error_details);
    CHECK(details != nullptr);
    if (details != nullptr) {
      auto dom = details->find(flutter::EncodableValue("domain"));
      auto code = details->find(flutter::EncodableValue("code"));
      const auto* dom_str = dom != details->end() ? std::get_if<std::string>(&dom->second) : nullptr;
      const auto* code_i64 = code != details->end() ? std::get_if<int64_t>(&code->second) : nullptr;
      const auto* code_i32 = code != details->end() ? std::get_if<int32_t>(&code->second) : nullptr;
      CHECK(dom_str != nullptr && *dom_str == "win32");
      CHECK((code_i64 != nullptr && *code_i64 == 5) || (code_i32 != nullptr && *code_i32 == 5));
    }
  }

  {
    flutter::EncodableValue valid_tray(flutter::EncodableMap{
        {flutter::EncodableValue("header"), flutter::EncodableValue("Keeva")},
        {flutter::EncodableValue("primaryReference"), flutter::EncodableValue("open")},
        {flutter::EncodableValue("actions"),
         flutter::EncodableValue(flutter::EncodableList{
             flutter::EncodableValue(flutter::EncodableMap{
                 {flutter::EncodableValue("id"), flutter::EncodableValue("open")},
                 {flutter::EncodableValue("title"), flutter::EncodableValue("Open")},
                 {flutter::EncodableValue("enabled"), flutter::EncodableValue(true)},
                 {flutter::EncodableValue("reference"), flutter::EncodableValue("open")},
                 {flutter::EncodableValue("separatorBefore"), flutter::EncodableValue(false)},
             }),
         })},
    });
    auto parsed = ParseTrayItemPresentation(&valid_tray);
    CHECK(parsed.has_value() && parsed->actions.size() == 1);

    flutter::EncodableValue bad_tray(flutter::EncodableMap{
        {flutter::EncodableValue("header"), flutter::EncodableValue("Keeva")},
        {flutter::EncodableValue("actions"),
         flutter::EncodableValue(flutter::EncodableList{
             flutter::EncodableValue(flutter::EncodableMap{
                 {flutter::EncodableValue("id"), flutter::EncodableValue("bad")},
                 {flutter::EncodableValue("title"), flutter::EncodableValue("Bad")},
                 {flutter::EncodableValue("enabled"), flutter::EncodableValue(true)},
                 {flutter::EncodableValue("reference"), flutter::EncodableValue("")},
             }),
         })},
    });
    CHECK(!ParseTrayItemPresentation(&bad_tray).has_value());
  }

  {
    const std::wstring sample = dir.path + L"\\handler_sample.bin";
    const std::vector<uint8_t> content = Bytes("handler-payload");
    HANDLE fh = ::CreateFileW(
        sample.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    CHECK(fh != INVALID_HANDLE_VALUE);
    if (fh != INVALID_HANDLE_VALUE) {
      DWORD written = 0;
      CHECK(::WriteFile(fh, content.data(), static_cast<DWORD>(content.size()), &written, nullptr) &&
            written == content.size());
      ::CloseHandle(fh);
    }
    auto described = DescribePathReference(sample);
    CHECK(described.ok());

    RecordingState bad_state;
    flutter::EncodableMap missing_ref{{flutter::EncodableValue("maxBytes"), flutter::EncodableValue(1024)}};
    HandleReadFileCall(&missing_ref, immediate_runner, std::make_unique<RecordingMethodResult>(&bad_state));
    CHECK(bad_state.error_code == "invalidReference");

    RecordingState ok_state;
    flutter::EncodableMap read_args{
        {flutter::EncodableValue("reference"), flutter::EncodableValue(described.value->reference)},
        {flutter::EncodableValue("maxBytes"), flutter::EncodableValue(static_cast<int64_t>(1024))},
    };
    HandleReadFileCall(&read_args, immediate_runner, std::make_unique<RecordingMethodResult>(&ok_state));
    CHECK(ok_state.succeeded && ok_state.value.has_value());

    auto drops = std::make_shared<DroppedFileHandles>();
    auto reg = drops->RegisterDrop(sample);
    CHECK(reg.ok());
    RecordingState ref_state;
    flutter::EncodableMap ref_args{
        {flutter::EncodableValue("handle"), flutter::EncodableValue(*reg.value)},
    };
    HandleCreateReferenceCall(&ref_args, drops, immediate_runner, std::make_unique<RecordingMethodResult>(&ref_state));
    CHECK(ref_state.succeeded && ref_state.value.has_value());

    RecordingState img_state;
    flutter::EncodableMap empty_args;
    HandleClipboardReadImageCall(nullptr, &empty_args, immediate_runner, std::make_unique<RecordingMethodResult>(&img_state));
    CHECK(img_state.error_code == "failed");
  }

  {
    HANDLE read_pipe = nullptr;
    HANDLE write_pipe = nullptr;
    CHECK(::CreatePipe(&read_pipe, &write_pipe, nullptr, 0) != FALSE);
    if (read_pipe != nullptr && write_pipe != nullptr) {
      const std::vector<uint8_t> frame = Bytes("{\"ok\":true}");
      CHECK(WriteSyncFrame(write_pipe, frame).ok());
      std::vector<uint8_t> decoded;
      CHECK(ReadSyncFrame(read_pipe, &decoded) == FrameReadStatus::kOk);
      CHECK(decoded == frame);
      ::CloseHandle(write_pipe);
      CHECK(ReadSyncFrame(read_pipe, &decoded) == FrameReadStatus::kEof);
      ::CloseHandle(read_pipe);
    }
  }
}

}  // namespace

int main() {
  TempDir dir;
  TestApplicationSupportDirectory();
  TestReferenceRoundtripAndInvalid();
  TestReadFileBoundsReadonlyAndDirectory(dir);
  TestWriteNewFileAndAtomicReplace(dir);
  TestDropHandlesAndUrlValidation(dir);
  TestClipboardTextAndImages();
  TestHeldSecondaryWindows();
  TestSingleInstanceGuard();
  TestIconResourceFrames(KEEVA_WINDOWS_APP_ICON_PATH, {16, 24, 32, 48, 64, 256});
  TestIconResourceFrames(KEEVA_WINDOWS_TRAY_ICON_PATH, {16, 20, 24, 32, 48});
  TestWindowMinimizedSizingAndIcons();
  TestWindowReentrantChildDestroyDuringOnDestroy();
  TestWindowActivatePreservesMaximizedAndClearsTopmost();
  TestWindowInactiveActivateDoesNotFocusChild();
  {
    const HWND fake_child = reinterpret_cast<HWND>(static_cast<uintptr_t>(1));
    CHECK(!ShouldFocusChildOnActivate(MAKEWPARAM(WA_ACTIVE, 0), false, fake_child));
    CHECK(!ShouldFocusChildOnActivate(MAKEWPARAM(WA_CLICKACTIVE, 0), false, fake_child));
    CHECK(!ShouldFocusChildOnActivate(MAKEWPARAM(WA_INACTIVE, 0), true, fake_child));
    CHECK(!ShouldFocusChildOnActivate(MAKEWPARAM(WA_ACTIVE, 1), true, fake_child));
    CHECK(!ShouldFocusChildOnActivate(MAKEWPARAM(WA_ACTIVE, 0), true, nullptr));
    CHECK(ShouldFocusChildOnActivate(MAKEWPARAM(WA_ACTIVE, 0), true, fake_child));
  }
  TestTrayIconPresentation();
  TestScreenCaptureEncoderAndDisplaySelection();
  TestWebAuthValidationAndLifecycle();
  TestSecureStoreEnvelopesAndPolicies(dir);
  TestLocalIpcNamedPipeLoopback();
  TestPlatformChannelHandlersAndSyncFraming(dir);
  {
    const std::wstring bounds_path = dir.path + L"\\window_bounds_test.json";
    CHECK(!LoadSavedWindowBounds(bounds_path).has_value());
    SavedWindowBounds saved{-2500, 1400, 3000, 2000, true};
    CHECK(SaveWindowBounds(bounds_path, saved));
    auto loaded = LoadSavedWindowBounds(bounds_path);
    CHECK(loaded.has_value());
    if (loaded.has_value()) {
      CHECK(loaded->left == -2500 && loaded->top == 1400 &&
            loaded->width == 3000 && loaded->height == 2000 && loaded->maximized);
      const RECT work{0, 0, 1920, 1040};
      const RECT clamped = ClampWindowRectToWorkArea(*loaded, work, 320, 240);
      CHECK(clamped.left == 0 && clamped.top == 0 &&
            clamped.right == 1920 && clamped.bottom == 1040);
    }
    const RECT work{100, 50, 1380, 770};
    const RECT shifted = ClampWindowRectToWorkArea(
        SavedWindowBounds{1200, 700, 400, 300, false}, work, 320, 240);
    CHECK(shifted.left == 980 && shifted.top == 470 &&
          shifted.right == 1380 && shifted.bottom == 770);

    HANDLE bad = ::CreateFileW(
        bounds_path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (bad != INVALID_HANDLE_VALUE) {
      const char corrupt[] = "{\"left\":10,\"width\":-5}";
      DWORD nw = 0;
      ::WriteFile(bad, corrupt, static_cast<DWORD>(sizeof(corrupt) - 1), &nw, nullptr);
      ::CloseHandle(bad);
    }
    CHECK(!LoadSavedWindowBounds(bounds_path).has_value());
  }
  if (g_failures > 0) {
    std::fprintf(stderr, "Total failures: %d\n", g_failures);
    return 1;
  }
  std::printf("All Windows host unit tests passed.\n");
  return 0;
}
