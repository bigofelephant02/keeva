#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <filesystem>

#include "utils.h"
#include "../../../../crates/vault_native/include/keeplune.h"

namespace {
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Microsoft::WRL::ComPtr;

void ChooseVault(HWND owner, Result& result) {
  ComPtr<IFileOpenDialog> dialog;
  HRESULT status = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(dialog.GetAddressOf()));
  if (SUCCEEDED(status)) {
    const COMDLG_FILTERSPEC filter = {L"KeePass (*.kdbx)", L"*.kdbx"};
    status = dialog->SetFileTypes(1, &filter);
  }
  if (SUCCEEDED(status)) {
    status = dialog->SetOptions(FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST |
                                FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR);
  }
  if (SUCCEEDED(status)) status = dialog->Show(owner);
  if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result.Success();
    return;
  }
  ComPtr<IShellItem> item;
  if (SUCCEEDED(status)) status = dialog->GetResult(item.GetAddressOf());
  PWSTR path = nullptr;
  if (SUCCEEDED(status)) status = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
  if (SUCCEEDED(status)) {
    auto selected = Utf8FromUtf16(path);
    CoTaskMemFree(path);
    result.Success(Value(selected));
  } else {
    result.Error("file_access");
  }
}

std::filesystem::path AppDirectory() {
  PWSTR root = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE,
                                 nullptr, &root))) {
    return {};
  }
  const auto directory = std::filesystem::path(root) / L"Keelune";
  CoTaskMemFree(root);
  return directory;
}

void MetadataDirectory(Result& result) {
  const auto directory = AppDirectory();
  std::error_code error;
  if (directory.empty()) {
    result.Error("metadata_unavailable");
    return;
  }
  std::filesystem::create_directories(directory, error);
  if (error) {
    result.Error("metadata_unavailable");
    return;
  }
  result.Success(Value(Utf8FromUtf16(directory.c_str())));
}

const Value* Argument(const Value* arguments, const char* name) {
  const auto* map = arguments ? std::get_if<flutter::EncodableMap>(arguments) : nullptr;
  if (!map) return nullptr;
  const auto found = map->find(Value(name));
  return found == map->end() ? nullptr : &found->second;
}

uint64_t ReadIntegerArgument(const Value* arguments, const char* name) {
  const auto* value = Argument(arguments, name);
  if (!value) return 0;
  if (const auto* large = std::get_if<int64_t>(value); large && *large > 0) return *large;
  if (const auto* narrow = std::get_if<int32_t>(value); narrow && *narrow > 0) return *narrow;
  return 0;
}

void RecoveryScope(const Value* arguments, bool prepare, Result& result) {
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  if (!dll) {
    result.Error("recovery_unavailable");
    return;
  }
  const auto host = ReadIntegerArgument(arguments, "host");
  if (!prepare) {
    const auto close = reinterpret_cast<decltype(&kl_recovery_read_scope_unregister)>(
        GetProcAddress(dll, "kl_recovery_read_scope_unregister"));
    const auto registration = ReadIntegerArgument(arguments, "registration");
    if (!close || !host || !registration) {
      result.Error("recovery_release_unconfirmed");
      return;
    }
    const auto status = close(host, registration);
    if (status == KL_OK || status == KL_INVALID_HANDLE) {
      result.Success(Value(status == KL_OK));
    } else {
      result.Error("recovery_release_unconfirmed");
    }
    return;
  }
  const auto open = reinterpret_cast<decltype(&kl_windows_recovery_read_scope_register)>(
      GetProcAddress(dll, "kl_windows_recovery_read_scope_register"));
  const auto root = AppDirectory();
  const auto source = ReadIntegerArgument(arguments, "source");
  const auto* selection = Argument(arguments, "id");
  const auto* selected = selection ? std::get_if<std::string>(selection) : nullptr;
  if (!open || root.empty() || !host || !source || !selected || selected->empty()) {
    result.Error("recovery_unavailable");
    return;
  }
  const auto directory = root / L"Recovery";
  std::error_code error;
  std::filesystem::create_directories(directory, error);
  const auto path = Utf8FromUtf16(directory.c_str());
  uint64_t registration = 0;
  if (error || path.empty() || open(host, source,
          reinterpret_cast<const uint8_t*>(path.data()), path.size(),
          reinterpret_cast<const uint8_t*>(selected->data()), selected->size(),
          &registration) != KL_OK) {
    result.Error("recovery_unavailable");
    return;
  }
  result.Success(Value(static_cast<int64_t>(registration)));
}
}  // namespace

void RegisterWindowsVaultMethods(flutter::BinaryMessenger* messenger, HWND owner) {
  flutter::MethodChannel<Value> channel(
      messenger, "dev.keeplune/windows", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([owner](const auto& call, auto result) {
    if (call.method_name() == "chooseVault") {
      ChooseVault(owner, *result);
    } else if (call.method_name() == "entryMetadataDirectory") {
      MetadataDirectory(*result);
    } else if (call.method_name() == "prepareDocumentRecoveryReadScope" ||
               call.method_name() == "closeDocumentRecoveryReadScope") {
      RecoveryScope(call.arguments(),
          call.method_name() == "prepareDocumentRecoveryReadScope", *result);
    } else if (call.method_name() == "readPreferences") {
      // Windows has no legacy preference store.
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}
