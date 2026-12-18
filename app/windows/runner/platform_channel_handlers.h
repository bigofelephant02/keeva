#ifndef RUNNER_PLATFORM_CHANNEL_HANDLERS_H_
#define RUNNER_PLATFORM_CHANNEL_HANDLERS_H_

#include <flutter/encodable_value.h>
#include <flutter/method_result.h>
#include <windows.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "clipboard_store.h"
#include "file_store.h"
#include "screen_capture.h"
#include "tray_icon.h"

namespace keeva::win {

const flutter::EncodableMap* AsArgMap(const flutter::EncodableValue* value);
std::optional<std::string> GetStringArg(const flutter::EncodableMap* map, const char* key);
std::optional<bool> GetBoolArg(const flutter::EncodableMap* map, const char* key);
std::optional<int64_t> GetIntArg(const flutter::EncodableMap* map, const char* key);
std::optional<double> GetDoubleArg(const flutter::EncodableMap* map, const char* key);
std::optional<std::vector<uint8_t>> GetBytesArg(const flutter::EncodableMap* map, const char* key);
std::vector<std::string> GetStringListArg(const flutter::EncodableMap* map, const char* key);

void ReplyFileOpError(
    flutter::MethodResult<flutter::EncodableValue>* result, const FileOpError& error);

using PostToMainFn = std::function<void(std::function<void()>)>;
using AsyncTask = std::function<void(PostToMainFn)>;
using AsyncRunner = std::function<void(AsyncTask)>;

void HandleReadFileCall(
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandleAtomicReplaceCall(
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandleWriteNewFileCall(
    const flutter::EncodableMap* args,
    const std::shared_ptr<SaveGrantStore>& grants,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandleCreateReferenceCall(
    const flutter::EncodableMap* args,
    const std::shared_ptr<DroppedFileHandles>& drops,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandlePickOpenFileCall(
    HWND owner,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandlePickSaveFileCall(
    HWND owner,
    SaveGrantStore& grants,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandleClipboardWriteCall(
    HWND owner,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandleClipboardClearCall(
    HWND owner,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

void HandleClipboardReadImageCall(
    HWND owner,
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

std::optional<TrayItemPresentation> ParseTrayItemPresentation(
    const flutter::EncodableValue* value);

void HandleCaptureScreenImageCall(
    HWND owner,
    const std::vector<HWND>& extra_windows,
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

}  // namespace keeva::win

#endif  // RUNNER_PLATFORM_CHANNEL_HANDLERS_H_
