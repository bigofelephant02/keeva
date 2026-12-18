#include "platform_channel_handlers.h"

#include "utils.h"

namespace keeva::win {

namespace {

const flutter::EncodableValue* FindArg(const flutter::EncodableMap* map, const char* key) {
  if (map == nullptr) {
    return nullptr;
  }
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return nullptr;
  }
  return &it->second;
}

flutter::EncodableValue EncodeErrorDetails(const std::optional<SystemError>& system) {
  if (!system.has_value()) {
    return flutter::EncodableValue();
  }
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("domain"), flutter::EncodableValue(system->domain)},
      {flutter::EncodableValue("code"), flutter::EncodableValue(system->code)},
  });
}

flutter::EncodableValue EncodeIdentity(const std::optional<FileIdentity>& identity) {
  if (!identity.has_value()) {
    return flutter::EncodableValue();
  }
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("scope"), flutter::EncodableValue(identity->scope)},
      {flutter::EncodableValue("value"), flutter::EncodableValue(identity->value)},
  });
}

flutter::EncodableMap EncodeReferenceMap(const FileReferenceInfo& info) {
  flutter::EncodableMap map{
      {flutter::EncodableValue("reference"), flutter::EncodableValue(info.reference)},
      {flutter::EncodableValue("displayName"), flutter::EncodableValue(info.display_name)},
      {flutter::EncodableValue("directory"), flutter::EncodableValue(info.directory)},
  };
  if (info.writable.has_value()) {
    map.emplace(flutter::EncodableValue("writable"), flutter::EncodableValue(*info.writable));
  }
  return map;
}

flutter::EncodableMap EncodeSaveGrantMap(const SaveGrantInfo& info) {
  flutter::EncodableMap map{
      {flutter::EncodableValue("token"), flutter::EncodableValue(info.token)},
      {flutter::EncodableValue("displayName"), flutter::EncodableValue(info.display_name)},
      {flutter::EncodableValue("directory"), flutter::EncodableValue(info.directory)},
  };
  if (info.destination_identity.has_value()) {
    map.emplace(
        flutter::EncodableValue("destinationIdentity"),
        EncodeIdentity(info.destination_identity));
  }
  return map;
}

const char* ClipboardClearStatusWire(ClipboardClearStatus status) {
  switch (status) {
    case ClipboardClearStatus::kCleared:
      return "cleared";
    case ClipboardClearStatus::kOwnerChanged:
      return "ownerChanged";
    case ClipboardClearStatus::kFailed:
      return "failed";
  }
  return "failed";
}

void WipeEncodableMapBytes(flutter::EncodableValue& map_value, const char* key) {
  if (auto* map = std::get_if<flutter::EncodableMap>(&map_value)) {
    auto it = map->find(flutter::EncodableValue(key));
    if (it != map->end()) {
      if (auto* vec = std::get_if<std::vector<uint8_t>>(&it->second)) {
        SecureWipe(*vec);
      }
    }
  }
}

}  // namespace

const flutter::EncodableMap* AsArgMap(const flutter::EncodableValue* value) {
  if (value == nullptr) {
    return nullptr;
  }
  return std::get_if<flutter::EncodableMap>(value);
}

std::optional<std::string> GetStringArg(const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* s = std::get_if<std::string>(val)) {
    return *s;
  }
  return std::nullopt;
}

std::optional<bool> GetBoolArg(const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* b = std::get_if<bool>(val)) {
    return *b;
  }
  return std::nullopt;
}

std::optional<int64_t> GetIntArg(const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* i32 = std::get_if<int32_t>(val)) {
    return static_cast<int64_t>(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(val)) {
    return *i64;
  }
  return std::nullopt;
}

std::optional<double> GetDoubleArg(const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* d = std::get_if<double>(val)) {
    return *d;
  }
  if (const auto* i32 = std::get_if<int32_t>(val)) {
    return static_cast<double>(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(val)) {
    return static_cast<double>(*i64);
  }
  return std::nullopt;
}

std::optional<std::vector<uint8_t>> GetBytesArg(
    const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* b = std::get_if<std::vector<uint8_t>>(val)) {
    return *b;
  }
  return std::nullopt;
}

std::vector<std::string> GetStringListArg(const flutter::EncodableMap* map, const char* key) {
  std::vector<std::string> out;
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return out;
  }
  if (const auto* list = std::get_if<flutter::EncodableList>(val)) {
    for (const auto& item : *list) {
      if (const auto* s = std::get_if<std::string>(&item)) {
        out.push_back(*s);
      }
    }
  }
  return out;
}

void ReplyFileOpError(
    flutter::MethodResult<flutter::EncodableValue>* result, const FileOpError& error) {
  result->Error(error.code, "", EncodeErrorDetails(error.system));
}

void HandleReadFileCall(
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto ref = GetStringArg(args, "reference");
  auto max_bytes = GetIntArg(args, "maxBytes");
  if (!ref.has_value()) {
    result->Error("invalidReference");
    return;
  }
  if (!max_bytes.has_value() || *max_bytes < 0) {
    result->Error("io");
    return;
  }
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
  run_async([shared, ref = std::move(*ref), limit = *max_bytes](auto post) {
    auto read = ReadBoundedFile(ref, limit);
    post([shared, read = std::move(read)]() mutable {
      if (!read.ok()) {
        ReplyFileOpError(shared.get(), *read.error);
        return;
      }
      flutter::EncodableMap payload{
          {flutter::EncodableValue("bytes"),
           flutter::EncodableValue(std::move(read.value->bytes))},
          {flutter::EncodableValue("identity"), EncodeIdentity(read.value->identity)},
      };
      if (read.value->writable.has_value()) {
        payload.emplace(
            flutter::EncodableValue("writable"),
            flutter::EncodableValue(*read.value->writable));
      }
      flutter::EncodableValue reply_value(std::move(payload));
      shared->Success(reply_value);
      WipeEncodableMapBytes(reply_value, "bytes");
    });
  });
}

void HandleAtomicReplaceCall(
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto ref = GetStringArg(args, "reference");
  auto bytes = GetBytesArg(args, "bytes");
  if (!ref.has_value()) {
    result->Error("invalidReference");
    return;
  }
  if (!bytes.has_value()) {
    result->Error("io");
    return;
  }
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
  run_async([shared, ref = std::move(*ref), payload = std::move(*bytes)](auto post) mutable {
    auto replaced = AtomicReplaceFile(ref, payload);
    SecureWipe(payload);
    post([shared, replaced = std::move(replaced)]() {
      if (!replaced.ok()) {
        ReplyFileOpError(shared.get(), *replaced.error);
      } else {
        shared->Success(EncodeIdentity(replaced.value));
      }
    });
  });
}

void HandleWriteNewFileCall(
    const flutter::EncodableMap* args,
    const std::shared_ptr<SaveGrantStore>& grants,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto grant = GetStringArg(args, "grant");
  auto bytes = GetBytesArg(args, "bytes");
  if (!grant.has_value() || !bytes.has_value()) {
    result->Error("io");
    return;
  }
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
  run_async([grants, shared, grant = std::move(*grant),
             payload = std::move(*bytes)](auto post) mutable {
    auto created = WriteExclusiveNewFile(*grants, grant, payload);
    SecureWipe(payload);
    post([shared, created = std::move(created)]() {
      if (!created.ok()) {
        ReplyFileOpError(shared.get(), *created.error);
        return;
      }
      auto map = EncodeReferenceMap(created.value->reference);
      map.emplace(
          flutter::EncodableValue("identity"),
          EncodeIdentity(created.value->identity));
      shared->Success(flutter::EncodableValue(std::move(map)));
    });
  });
}

void HandleCreateReferenceCall(
    const flutter::EncodableMap* args,
    const std::shared_ptr<DroppedFileHandles>& drops,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto handle = GetStringArg(args, "handle");
  if (!handle.has_value() || !drops) {
    result->Error("io");
    return;
  }
  auto path = drops->TakeDrop(*handle);
  if (!path.ok()) {
    ReplyFileOpError(result.get(), *path.error);
    return;
  }
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
  run_async([shared, dropped_path = std::move(*path.value)](auto post) {
    auto described = DescribePathReference(dropped_path);
    post([shared, described = std::move(described)]() {
      if (!described.ok()) {
        ReplyFileOpError(shared.get(), *described.error);
      } else {
        shared->Success(flutter::EncodableValue(EncodeReferenceMap(*described.value)));
      }
    });
  });
}

void HandlePickOpenFileCall(
    HWND owner,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto exts = GetStringListArg(args, "allowedExtensions");
  auto picked = PickOpenFileDialog(owner, exts);
  if (!picked.ok()) {
    ReplyFileOpError(result.get(), *picked.error);
  } else if (!picked.value->has_value()) {
    result->Success();
  } else {
    result->Success(flutter::EncodableValue(EncodeReferenceMap(**picked.value)));
  }
}

void HandlePickSaveFileCall(
    HWND owner,
    SaveGrantStore& grants,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto suggested = GetStringArg(args, "suggestedName").value_or("");
  const auto exts = GetStringListArg(args, "allowedExtensions");
  auto picked = PickSaveFileDialog(owner, grants, suggested, exts);
  if (!picked.ok()) {
    ReplyFileOpError(result.get(), *picked.error);
  } else if (!picked.value->has_value()) {
    result->Success();
  } else {
    result->Success(flutter::EncodableValue(EncodeSaveGrantMap(**picked.value)));
  }
}

void HandleClipboardWriteCall(
    HWND owner,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto text = GetStringArg(args, "text");
  auto concealed = GetBoolArg(args, "concealed");
  if (!text.has_value() || !concealed.has_value()) {
    result->Error("invalidArgument");
    return;
  }
  auto written = WriteClipboardText(owner, *text, *concealed);
  SecureWipe(*text);
  if (!written.ok()) {
    ReplyFileOpError(result.get(), *written.error);
  } else {
    result->Success(flutter::EncodableValue(*written.value));
  }
}

void HandleClipboardClearCall(
    HWND owner,
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto token = GetStringArg(args, "clipboardToken");
  if (!token.has_value()) {
    result->Error("invalidArgument");
    return;
  }
  const auto cleared = ClearClipboardIfToken(owner, *token);
  result->Success(flutter::EncodableValue(ClipboardClearStatusWire(cleared.status)));
}

void HandleClipboardReadImageCall(
    HWND /*owner*/,
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto max_edge = GetIntArg(args, "maxEdgePx");
  auto max_bytes = GetIntArg(args, "maxBytes");
  if (!max_edge.has_value() || !max_bytes.has_value()) {
    result->Error("failed");
    return;
  }
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
  run_async([shared, max_edge = *max_edge, max_bytes = *max_bytes](auto post) {
    auto image = ReadClipboardImage(nullptr, max_edge, max_bytes);
    post([shared, image = std::move(image)]() mutable {
      if (!image.ok()) {
        ReplyFileOpError(shared.get(), *image.error);
        return;
      }
      flutter::EncodableValue reply_value(std::move(*image.value));
      SecureWipe(*image.value);
      shared->Success(reply_value);
      if (auto* vec = std::get_if<std::vector<uint8_t>>(&reply_value)) {
        SecureWipe(*vec);
      }
    });
  });
}

std::optional<TrayItemPresentation> ParseTrayItemPresentation(
    const flutter::EncodableValue* value) {
  const auto* fields = AsArgMap(value);
  if (fields == nullptr) {
    return std::nullopt;
  }
  auto header = GetStringArg(fields, "header");
  const auto* actions_val = FindArg(fields, "actions");
  if (!header.has_value() || actions_val == nullptr) {
    return std::nullopt;
  }
  const auto* actions_list = std::get_if<flutter::EncodableList>(actions_val);
  if (actions_list == nullptr) {
    return std::nullopt;
  }
  TrayItemPresentation presentation;
  presentation.header = std::move(*header);
  if (const auto* primary = FindArg(fields, "primaryReference");
      primary != nullptr && !primary->IsNull()) {
    auto reference = GetStringArg(fields, "primaryReference");
    if (!reference.has_value()) {
      return std::nullopt;
    }
    presentation.primary_reference = std::move(*reference);
  }
  presentation.actions.reserve(actions_list->size());
  for (const auto& entry_val : *actions_list) {
    const auto* entry = AsArgMap(&entry_val);
    if (entry == nullptr) {
      return std::nullopt;
    }
    auto id = GetStringArg(entry, "id");
    auto title = GetStringArg(entry, "title");
    auto enabled = GetBoolArg(entry, "enabled");
    auto reference = GetStringArg(entry, "reference");
    if (!id.has_value() || !title.has_value() || !enabled.has_value() ||
        !reference.has_value()) {
      return std::nullopt;
    }
    if (*enabled && reference->empty()) {
      return std::nullopt;
    }
    bool separator_before = false;
    if (const auto* separator = FindArg(entry, "separatorBefore");
        separator != nullptr && !separator->IsNull()) {
      auto parsed = GetBoolArg(entry, "separatorBefore");
      if (!parsed.has_value()) {
        return std::nullopt;
      }
      separator_before = *parsed;
    }
    presentation.actions.push_back(TrayAction{
        std::move(*id),
        std::move(*title),
        *enabled,
        std::move(*reference),
        separator_before,
    });
  }
  if (!presentation.IsValid()) {
    return std::nullopt;
  }
  return presentation;
}

void HandleCaptureScreenImageCall(
    HWND owner,
    const std::vector<HWND>& extra_windows,
    const flutter::EncodableMap* args,
    const AsyncRunner& run_async,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto max_edge = GetIntArg(args, "maxEdgePx");
  auto max_bytes = GetIntArg(args, "maxBytes");
  if (!max_edge.has_value() || *max_edge <= 0 || !max_bytes.has_value() || *max_bytes <= 0) {
    result->Error("failed");
    return;
  }
  auto exclude_self = GetBoolArg(args, "excludeSelf");
  if (!exclude_self.has_value()) {
    result->Error("invalidArgument");
    return;
  }
  std::optional<uint32_t> display_id;
  if (const auto* raw_display = FindArg(args, "displayId");
      raw_display != nullptr && !raw_display->IsNull()) {
    int64_t parsed_id = -1;
    if (const auto* i32 = std::get_if<int32_t>(raw_display)) {
      parsed_id = static_cast<int64_t>(*i32);
    } else if (const auto* i64 = std::get_if<int64_t>(raw_display)) {
      parsed_id = *i64;
    } else {
      result->Error("invalidArgument");
      return;
    }
    if (parsed_id < 0 || parsed_id > static_cast<int64_t>(UINT32_MAX)) {
      result->Error("invalidArgument");
      return;
    }
    display_id = static_cast<uint32_t>(parsed_id);
  }

  const ScreenCaptureContext context =
      SnapshotScreenCaptureContext(owner, *exclude_self, extra_windows);
  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
  run_async([shared,
             context,
             display_id,
             exclude_self = *exclude_self,
             max_edge = *max_edge,
             max_bytes = *max_bytes](auto post) {
    auto captured = CaptureScreenImagePng(
        context, display_id, exclude_self, max_edge, max_bytes);
    post([shared, captured = std::move(captured)]() mutable {
      if (!captured.ok()) {
        ReplyFileOpError(shared.get(), *captured.error);
        return;
      }
      flutter::EncodableValue reply_value(std::move(*captured.value));
      SecureWipe(*captured.value);
      shared->Success(reply_value);
      if (auto* vec = std::get_if<std::vector<uint8_t>>(&reply_value)) {
        SecureWipe(*vec);
      }
    });
  });
}

}  // namespace keeva::win
