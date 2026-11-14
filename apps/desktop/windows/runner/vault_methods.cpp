#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <filesystem>

#include "utils.h"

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

void MetadataDirectory(Result& result) {
  PWSTR root = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE,
                                 nullptr, &root))) {
    result.Error("metadata_unavailable");
    return;
  }
  const auto directory = std::filesystem::path(root) / L"Keelune";
  CoTaskMemFree(root);
  std::error_code error;
  std::filesystem::create_directories(directory, error);
  if (error) {
    result.Error("metadata_unavailable");
    return;
  }
  result.Success(Value(Utf8FromUtf16(directory.c_str())));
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
    } else if (call.method_name() == "readPreferences") {
      // Windows has no legacy preference store.
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}
