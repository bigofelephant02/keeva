#include <windows.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "clipboard_store.h"
#include "file_store.h"
#include "held_windows.h"
#include "single_instance.h"
#include "utils.h"

namespace {

using keelune::win::ApplicationSupportDirectory;
using keelune::win::AtomicReplaceFile;
using keelune::win::ClearClipboardIfToken;
using keelune::win::ClipboardClearStatus;
using keelune::win::DescribePathReference;
using keelune::win::DecodePathReference;
using keelune::win::DroppedFileHandles;
using keelune::win::EncodePathReference;
using keelune::win::OpenHttpOrHttpsUrl;
using keelune::win::ProcessClipboardImageBytes;
using keelune::win::ReadBoundedFile;
using keelune::win::SaveGrantStore;
using keelune::win::WriteClipboardText;
using keelune::win::WriteExclusiveNewFile;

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
    path = std::wstring(base) + L"keelune_win_test_" + std::to_wstring(::GetCurrentProcessId()) +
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
  const auto suffix = std::string("\\Keelune");
  CHECK(dir.value->size() >= suffix.size() &&
        dir.value->compare(dir.value->size() - suffix.size(), suffix.size(), suffix) == 0);
  auto wide = Utf16FromUtf8(*dir.value);
  CHECK(wide.has_value());
  const DWORD attrs = ::GetFileAttributesW(wide->c_str());
  CHECK(attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0);
}

void TestReferenceRoundtripAndInvalid() {
  const std::wstring sample = L"D:\\\u5408\u6210\u5e93\\keelune-\u6d4b\u8bd5.kdbx";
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
  using keelune::win::HeldSecondaryWindows;
  using keelune::win::SecondaryWindowVisibility;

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
  using keelune::win::ActivateExistingInstanceMessage;
  using keelune::win::SingleInstanceGuard;

  CHECK(ActivateExistingInstanceMessage() != 0);
  const std::wstring mutex_name =
      L"Local\\Keelune.Test.SingleInstance." + std::to_wstring(::GetCurrentProcessId());
  SingleInstanceGuard g1;
  SingleInstanceGuard g2;
  CHECK(g1.Acquire(mutex_name.c_str()));
  CHECK(!g2.Acquire(mutex_name.c_str()));
  g1.Release();
  CHECK(g2.Acquire(mutex_name.c_str()));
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
  if (g_failures > 0) {
    std::fprintf(stderr, "Total failures: %d\n", g_failures);
    return 1;
  }
  std::printf("All Windows host unit tests passed.\n");
  return 0;
}
