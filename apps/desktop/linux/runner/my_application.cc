#include "my_application.h"
#include "content_actions.h"
#include "directory_grant.h"
#include "session_events.h"

#include <flutter_linux/flutter_linux.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <cstdlib>
#include <cerrno>
#include <cstring>
#include <string>
#include <vector>

#include "keeplune.h"
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Persist bounded opaque application data in the user’s XDG state directory.
static void app_state(FlMethodCall* call, const gchar* filename, bool write) {
  constexpr gsize max_size = 64 * 1024;
  g_autofree gchar* directory =
      g_build_filename(g_get_user_state_dir(), "keelune", nullptr);
  g_autofree gchar* path = g_build_filename(directory, filename, nullptr);
  if (write) {
    auto* argument = fl_method_call_get_args(call);
    if (argument != nullptr && fl_value_get_type(argument) == FL_VALUE_TYPE_STRING) {
      const gchar* value = fl_value_get_string(argument);
      const gsize size = strlen(value);
      if (size <= max_size && g_mkdir_with_parents(directory, 0700) == 0 &&
          g_file_set_contents_full(
              path, value, size,
              static_cast<GFileSetContentsFlags>(
                  G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE),
              0600, nullptr)) {
        fl_method_call_respond_success(call, nullptr, nullptr);
        return;
      }
    }
  } else {
    g_autoptr(GFile) file = g_file_new_for_path(path);
    g_autoptr(GError) error = nullptr;
    g_autoptr(GFileInputStream) stream = g_file_read(file, nullptr, &error);
    if (stream == nullptr && g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NOT_FOUND)) {
      fl_method_call_respond_success(call, nullptr, nullptr);
      return;
    }
    g_autofree gchar* contents = static_cast<gchar*>(g_malloc(max_size + 1));
    gsize size = 0;
    if (stream != nullptr &&
        g_input_stream_read_all(G_INPUT_STREAM(stream), contents, max_size + 1,
                                &size, nullptr, nullptr) &&
        size <= max_size && g_utf8_validate(contents, size, nullptr)) {
      contents[size] = '\0';
      g_autoptr(FlValue) value = fl_value_new_string(contents);
      fl_method_call_respond_success(call, value, nullptr);
      return;
    }
  }
  fl_method_call_respond_error(call, "app_state", nullptr, nullptr, nullptr);
}

namespace {
uint64_t output_argument(FlValue* args, const char* key) {
  auto* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_INT) return 0;
  const auto number = fl_value_get_int(value);
  return number > 0 ? static_cast<uint64_t>(number) : 0;
}

void* loaded_vault_library() {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) return nullptr;
  g_autofree gchar* directory = g_path_get_dirname(executable);
  g_autofree gchar* path = g_build_filename(directory, "lib", "libvault_native.so", nullptr);
  // Borrow the same loaded Rust image and live host table as FRB.
  return dlopen(path, RTLD_NOW | RTLD_NOLOAD);
}

void attachment_output(FlMethodCall* call, GtkWindow* window, bool prepare) {
  auto* args = fl_method_call_get_args(call);
  const auto host = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
      ? output_argument(args, "host") : 0;
  void* library = host != 0 ? loaded_vault_library() : nullptr;
  if (library == nullptr) {
    fl_method_call_respond_error(call, "file_access", "无法取得附件导出授权。", nullptr, nullptr);
    return;
  }

  if (!prepare) {
    auto unregister = reinterpret_cast<decltype(&kl_output_scope_unregister)>(
        dlsym(library, "kl_output_scope_unregister"));
    const auto registration = output_argument(args, "registration");
    const bool released = unregister != nullptr && registration != 0 &&
        unregister(host, registration) == KL_OK;
    dlclose(library);
    g_autoptr(FlValue) value = fl_value_new_bool(released);
    fl_method_call_respond_success(call, value, nullptr);
    return;
  }

  auto register_scope = reinterpret_cast<decltype(&kl_output_scope_register)>(
      dlsym(library, "kl_output_scope_register"));
  auto revision = reinterpret_cast<decltype(&kl_session_revision)>(
      dlsym(library, "kl_session_revision"));
  const KlSessionToken token{output_argument(args, "handle"), output_argument(args, "epoch")};
  uint64_t observed_revision = 0;
  if (register_scope == nullptr || revision == nullptr ||
      revision(host, token, &observed_revision) != KL_OK) {
    dlclose(library);
    fl_method_call_respond_error(call, "stale", "操作已失效，请重新打开附件列表。", nullptr, nullptr);
    return;
  }

  g_autoptr(GtkFileChooserNative) chooser = gtk_file_chooser_native_new(
      "导出未加密附件", window, GTK_FILE_CHOOSER_ACTION_SAVE, "导出", "取消");
  gtk_file_chooser_set_local_only(GTK_FILE_CHOOSER(chooser), TRUE);
  auto* suggested = fl_value_lookup_string(args, "suggestedName");
  if (suggested != nullptr && fl_value_get_type(suggested) == FL_VALUE_TYPE_STRING) {
    g_autofree gchar* name = g_strdup(fl_value_get_string(suggested));
    for (auto* ch = name; *ch != '\0'; ++ch) {
      if (*ch == '/' || *ch == '\\' || g_ascii_iscntrl(*ch)) *ch = '_';
    }
    if (strlen(name) <= 255 && *name != '\0') {
      gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(chooser), name);
    }
  }
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser)) != GTK_RESPONSE_ACCEPT) {
    dlclose(library);
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
  g_autofree gchar* parent = path == nullptr ? nullptr : g_path_get_dirname(path);
  g_autofree gchar* basename = path == nullptr ? nullptr : g_path_get_basename(path);
  g_autofree gchar* utf8 = basename == nullptr ? nullptr :
      g_filename_to_utf8(basename, -1, nullptr, nullptr, nullptr);
  auto* output = utf8 != nullptr && g_strcmp0(basename, utf8) == 0
      ? DirectoryGrant::Open(parent) : nullptr;
  uint64_t registration = 0;
  uint32_t status = KL_STORAGE_UNAVAILABLE;
  if (output != nullptr) {
    status = register_scope(host, token, reinterpret_cast<const uint8_t*>(utf8),
        strlen(utf8), output->OutputPort(),
        &registration);
    DirectoryGrant::Release(output);
  }
  dlclose(library);
  if (status != KL_OK) {
    fl_method_call_respond_error(call, "file_access",
        "无法使用此位置导出附件，请重新选择。", nullptr, nullptr);
    return;
  }

  g_autoptr(FlValue) value = fl_value_new_map();
  fl_value_set_string_take(value, "host", fl_value_new_int(host));
  fl_value_set_string_take(value, "handle", fl_value_new_int(token.handle));
  fl_value_set_string_take(value, "epoch", fl_value_new_int(token.epoch));
  fl_value_set_string_take(value, "registration", fl_value_new_int(registration));
  fl_method_call_respond_success(call, value, nullptr);
}
constexpr char creation_key[] = "keelune-creation-destination";
constexpr char creation_picker_key[] = "keelune-creation-picker";

struct CreationDestination {
  uint64_t host;
  uint64_t registration;
  std::string attempt;
  std::string path;
  std::string basename;
  DirectoryGrant* directory;
};

void release_creation(gpointer raw) {
  auto* destination = static_cast<CreationDestination*>(raw);
  destination->directory->Revoke();
  if (void* library = loaded_vault_library()) {
    auto unregister = reinterpret_cast<decltype(&kl_creation_scope_unregister)>(
        dlsym(library, "kl_creation_scope_unregister"));
    if (unregister != nullptr) unregister(destination->host, destination->registration);
    dlclose(library);
  }
  DirectoryGrant::Release(destination->directory);
  delete destination;
}

const gchar* string_argument(FlValue* args, const char* key) {
  auto* value = fl_value_lookup_string(args, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
      ? fl_value_get_string(value) : nullptr;
}

bool is_private_directory(const char* path) {
  struct stat info {};
  return lstat(path, &info) == 0 && S_ISDIR(info.st_mode) &&
      info.st_uid == geteuid() && (info.st_mode & 0777) == 0700;
}

DirectoryGrant* open_backup_directory() {
  g_autofree gchar* path = g_build_filename(
      g_get_user_state_dir(), "keelune", "backups", nullptr);
  if (g_mkdir_with_parents(path, 0700) != 0 || !is_private_directory(path)) {
    return nullptr;
  }
  return DirectoryGrant::Open(path);
}

void source_identity(const char* canonical_path, uint8_t (&identity)[32]) {
  auto* hash = g_checksum_new(G_CHECKSUM_SHA256);
  g_checksum_update(hash, reinterpret_cast<const guchar*>(canonical_path), -1);
  gsize size = sizeof(identity);
  g_checksum_get_digest(hash, identity, &size);
  g_checksum_free(hash);
}

void document_backup_read(FlMethodCall* call, bool prepare) {
  auto* args = fl_method_call_get_args(call);
  const auto host = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
      ? output_argument(args, "host") : 0;
  void* library = host == 0 ? nullptr : loaded_vault_library();
  if (library == nullptr) {
    fl_method_call_respond_error(call, "backup", nullptr, nullptr, nullptr);
    return;
  }
  if (!prepare) {
    auto unregister = reinterpret_cast<decltype(&kl_backup_read_scope_unregister)>(
        dlsym(library, "kl_backup_read_scope_unregister"));
    const auto registration = output_argument(args, "registration");
    const bool closed = unregister != nullptr && registration != 0 &&
        unregister(host, registration) == KL_OK;
    dlclose(library);
    g_autoptr(FlValue) value = fl_value_new_bool(closed);
    fl_method_call_respond_success(call, value, nullptr);
    return;
  }

  auto register_scope = reinterpret_cast<decltype(&kl_backup_read_scope_register)>(
      dlsym(library, "kl_backup_read_scope_register"));
  const auto source = output_argument(args, "source");
  const KlSessionToken token{output_argument(args, "handle"), output_argument(args, "epoch")};
  const auto* selection = string_argument(args, "selection");
  g_autofree gchar* resolved = selection != nullptr && g_path_is_absolute(selection)
      ? realpath(selection, nullptr) : nullptr;
  g_autofree gchar* backup = g_build_filename(
      g_get_user_state_dir(), "keelune", "backups", nullptr);
  struct stat file {}, directory {};
  const bool valid = register_scope != nullptr && source != 0 &&
      token.handle != 0 && token.epoch != 0 && resolved != nullptr &&
      lstat(resolved, &file) == 0 && S_ISREG(file.st_mode);
  KlBackupReadIdentity result{};
  uint32_t status = KL_STORAGE_UNAVAILABLE;
  if (valid && lstat(backup, &directory) != 0 && errno == ENOENT) {
    status = KL_OK;
  } else if (valid && is_private_directory(backup)) {
    if (auto* grant = DirectoryGrant::Open(backup)) {
      uint8_t identity[32];
      source_identity(resolved, identity);
      const auto port = grant->OutputPort();
      status = register_scope(host, source, token, identity,
          {1, 0, port.context, port.retain, port.release, port.with_scope}, &result);
      DirectoryGrant::Release(grant);
    }
  }
  dlclose(library);
  if (status != KL_OK) {
    fl_method_call_respond_error(call, "backup",
        "无法访问备份位置，请检查磁盘与文件夹权限后重试。", nullptr, nullptr);
    return;
  }
  if (result.registration == 0) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_map();
  fl_value_set_string_take(value, "host", fl_value_new_int(host));
  fl_value_set_string_take(value, "source", fl_value_new_int(source));
  fl_value_set_string_take(value, "sourceEpoch", fl_value_new_int(result.source_epoch));
  fl_value_set_string_take(value, "registration", fl_value_new_int(result.registration));
  fl_method_call_respond_success(call, value, nullptr);
}

enum class DocumentScopeKind { Read, Restore, Save };

void document_scope(FlMethodCall* call, bool prepare, DocumentScopeKind kind) {
  const bool read_only = kind == DocumentScopeKind::Read;
  const bool save = kind == DocumentScopeKind::Save;
  auto* args = fl_method_call_get_args(call);
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    fl_method_call_respond_error(call, "file_access", nullptr, nullptr, nullptr);
    return;
  }
  const auto host = output_argument(args, "host");
  const auto writer = save ? output_argument(args, "writer") : 0;
  const KlSessionToken token{save ? output_argument(args, "handle") : 0,
                             save ? output_argument(args, "epoch") : 0};
  void* library = host == 0 ? nullptr : loaded_vault_library();
  uint64_t registration = 0;
  uint32_t status = KL_STORAGE_UNAVAILABLE;
  if (library != nullptr) {
    if (prepare) {
      auto register_scope = reinterpret_cast<decltype(&kl_restore_scope_register)>(
          dlsym(library, "kl_restore_scope_register"));
      auto register_read = reinterpret_cast<decltype(&kl_recovery_read_scope_register)>(
          dlsym(library, "kl_recovery_read_scope_register"));
      auto register_save = reinterpret_cast<decltype(&kl_local_save_port_register)>(
          dlsym(library, "kl_local_save_port_register"));
      const auto source = output_argument(args, "source");
      const auto* selection = string_argument(args, "selection");
      g_autofree gchar* resolved = read_only && selection != nullptr &&
          g_path_is_absolute(selection) ? realpath(selection, nullptr) : nullptr;
      const auto* path = read_only ? resolved : selection;
      struct stat selected {};
      const bool available = save ? register_save != nullptr && writer != 0 &&
          token.handle != 0 && token.epoch != 0
          : source != 0 && (read_only ? register_read != nullptr : register_scope != nullptr);
      if (available && path != nullptr &&
          g_path_is_absolute(path) && lstat(path, &selected) == 0 &&
          S_ISREG(selected.st_mode)) {
        g_autofree gchar* parent = g_path_get_dirname(path);
        g_autofree gchar* basename = g_path_get_basename(path);
        g_autofree gchar* canonical = realpath(parent, nullptr);
        g_autofree gchar* recovery = g_build_filename(
            g_get_user_state_dir(), "keelune", "recovery", nullptr);
        struct stat recovery_directory {};
        const bool absent = read_only && lstat(recovery, &recovery_directory) != 0 &&
            errno == ENOENT;
        if (absent) {
          status = KL_OK;
        } else if (g_strcmp0(parent, canonical) == 0 &&
            (read_only || g_mkdir_with_parents(recovery, 0700) == 0) &&
            is_private_directory(recovery)) {
          auto* store = DirectoryGrant::Open(recovery);
          if (store != nullptr && save) {
            if (auto* vault = DirectoryGrant::Open(canonical)) {
              auto* scopes = new DocumentDirectoryScopes{vault, store, open_backup_directory()};
              status = register_save(host, writer, token, scopes->SavePort(), &registration);
              DocumentDirectoryScopes::Release(scopes);
            } else {
              DirectoryGrant::Release(store);
            }
          } else if (store != nullptr) {
            g_autofree gchar* identity_path = g_build_filename(canonical, basename, nullptr);
            uint8_t identity[32];
            source_identity(identity_path, identity);
            if (read_only) {
              const auto port = store->OutputPort();
              status = register_read(host, source, identity,
                  {1, 0, port.context, port.retain, port.release, port.with_scope},
                  &registration);
              DirectoryGrant::Release(store);
            } else if (auto* vault = DirectoryGrant::Open(canonical)) {
              auto* scopes = new DocumentDirectoryScopes{vault, store};
              auto port = scopes->Port();
              status = register_scope(host, source, identity,
                  reinterpret_cast<const uint8_t*>(basename), strlen(basename),
                  port, &registration);
              port.release(port.context);
            } else {
              DirectoryGrant::Release(store);
            }
          }
        }
      }
    } else if (save) {
      auto unregister = reinterpret_cast<decltype(&kl_local_save_port_unregister)>(
          dlsym(library, "kl_local_save_port_unregister"));
      registration = output_argument(args, "registration");
      if (unregister != nullptr && registration != 0) {
        status = unregister(host, writer, token, registration);
      }
    } else {
      auto unregister = reinterpret_cast<decltype(&kl_restore_scope_unregister)>(
          dlsym(library, read_only ? "kl_recovery_read_scope_unregister"
                                   : "kl_restore_scope_unregister"));
      registration = output_argument(args, "registration");
      if (unregister != nullptr && registration != 0) status = unregister(host, registration);
    }
    dlclose(library);
  }
  if (status != KL_OK) {
    fl_method_call_respond_error(call, "file_access", "无法取得密码库恢复目录授权。", nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) value = prepare
      ? (registration == 0 ? fl_value_new_null() : fl_value_new_int(registration))
      : fl_value_new_bool(true);
  fl_method_call_respond_success(call, value, nullptr);
}

void claim_document_scope(FlMethodCall* call, bool editing) {
  auto* args = fl_method_call_get_args(call);
  bool claimed = false;
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    const auto host = output_argument(args, "host");
    const auto source = output_argument(args, "source");
    const auto registration = output_argument(args, "registration");
    const auto writer = output_argument(args, "writer");
    const auto authority = output_argument(args, "authority");
    const KlSessionToken token{output_argument(args, "handle"), output_argument(args, "epoch")};
    if (host != 0 && source != 0 && registration != 0 && writer != 0 &&
        authority != 0 && token.handle != 0 && token.epoch != 0) {
      if (void* library = loaded_vault_library()) {
        auto claim = reinterpret_cast<decltype(&kl_restore_scope_unlock_claim)>(
            dlsym(library, editing ? "kl_restore_scope_editing_claim"
                                   : "kl_restore_scope_unlock_claim"));
        claimed = claim != nullptr &&
            claim(host, source, registration, token, writer, authority) == KL_OK;
        dlclose(library);
      }
    }
  }
  g_autoptr(FlValue) value = fl_value_new_bool(claimed);
  fl_method_call_respond_success(call, value, nullptr);
}

// GTK grants a local file; Rust owns the session-bound staged bytes and token.
void attachment_input(FlMethodCall* call, GtkWindow* window, bool select) {
  auto* args = fl_method_call_get_args(call);
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    fl_method_call_respond_error(call, "attachment_unavailable", nullptr, nullptr, nullptr);
    return;
  }
  const auto host = output_argument(args, "host");
  const auto writer = output_argument(args, "writer");
  const auto handle = output_argument(args, "handle");
  const auto epoch = output_argument(args, "epoch");
  const auto registration = output_argument(args, "registration");
  void* library = host && writer && handle && epoch && registration
      ? loaded_vault_library() : nullptr;
  if (library == nullptr) {
    fl_method_call_respond_error(call, "stale", nullptr, nullptr, nullptr);
    return;
  }
  if (!select) {
    auto discard = reinterpret_cast<decltype(&kl_local_discard_staged_attachment)>(
        dlsym(library, "kl_local_discard_staged_attachment"));
    const auto* token = string_argument(args, "token");
    const bool removed = discard != nullptr && token != nullptr && strlen(token) == 64 &&
        discard(host, writer, handle, epoch, registration,
                reinterpret_cast<const uint8_t*>(token), 64) == KL_OK;
    dlclose(library);
    g_autoptr(FlValue) result = fl_value_new_bool(removed);
    fl_method_call_respond_success(call, result, nullptr);
    return;
  }

  auto stage = reinterpret_cast<decltype(&kl_local_stage_attachment)>(
      dlsym(library, "kl_local_stage_attachment"));
  g_autoptr(GtkFileChooserNative) chooser = gtk_file_chooser_native_new(
      "添加附件", window, GTK_FILE_CHOOSER_ACTION_OPEN, "添加", "取消");
  gtk_file_chooser_set_local_only(GTK_FILE_CHOOSER(chooser), TRUE);
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser)) != GTK_RESPONSE_ACCEPT) {
    dlclose(library);
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
  g_autofree gchar* basename = path == nullptr ? nullptr : g_path_get_basename(path);
  g_autofree gchar* name = basename == nullptr ? nullptr
      : g_filename_to_utf8(basename, -1, nullptr, nullptr, nullptr);
  const int fd = path == nullptr ? -1
      : open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
  constexpr size_t maximum = 32 * 1024 * 1024;
  struct stat before {};
  uint32_t status = KL_STORAGE_UNAVAILABLE;
  size_t size = 0;
  uint8_t token[65] = {};
  if (stage != nullptr && name != nullptr && strlen(name) <= 255 && fd >= 0 &&
      fstat(fd, &before) == 0 && S_ISREG(before.st_mode) && before.st_size >= 0 &&
      static_cast<uint64_t>(before.st_size) <= maximum) {
    size = static_cast<size_t>(before.st_size);
    std::vector<uint8_t> contents(size == 0 ? 1 : size);
    size_t offset = 0;
    while (offset < size) {
      const auto count = read(fd, contents.data() + offset, size - offset);
      if (count < 0 && errno == EINTR) continue;
      if (count <= 0) break;
      offset += static_cast<size_t>(count);
    }
    struct stat after {};
    if (offset == size && fstat(fd, &after) == 0 &&
        after.st_size == before.st_size &&
        after.st_mtim.tv_sec == before.st_mtim.tv_sec &&
        after.st_mtim.tv_nsec == before.st_mtim.tv_nsec &&
        after.st_ctim.tv_sec == before.st_ctim.tv_sec &&
        after.st_ctim.tv_nsec == before.st_ctim.tv_nsec) {
      status = stage(host, writer, handle, epoch, registration,
                     reinterpret_cast<const uint8_t*>(name), strlen(name),
                     contents.data(), size, token, sizeof(token));
    }
    explicit_bzero(contents.data(), contents.size());
  }
  if (fd >= 0) close(fd);
  dlclose(library);
  if (status != KL_OK) {
    fl_method_call_respond_error(call, "attachment_unavailable",
        "无法读取所选附件，请重新选择文件后重试。", nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) result = fl_value_new_map();
  fl_value_set_string_take(result, "token",
      fl_value_new_string(reinterpret_cast<const char*>(token)));
  fl_value_set_string_take(result, "name", fl_value_new_string(name));
  fl_value_set_string_take(result, "bytes", fl_value_new_int(size));
  fl_method_call_respond_success(call, result, nullptr);
}

void respond_creation_scope(FlMethodCall* call, const CreationDestination& target) {
  g_autoptr(FlValue) value = fl_value_new_map();
  fl_value_set_string_take(value, "host", fl_value_new_int(target.host));
  fl_value_set_string_take(value, "registration", fl_value_new_int(target.registration));
  fl_value_set_string_take(value, "basename", fl_value_new_string(target.basename.c_str()));
  fl_value_set_string_take(value, "selection", fl_value_new_null());
  fl_value_set_string_take(value, "ticket", fl_value_new_string(target.attempt.c_str()));
  fl_method_call_respond_success(call, value, nullptr);
}

void creation_output(FlMethodCall* call, GtkWindow* window, const gchar* method) {
  auto* args = fl_method_call_get_args(call);
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    fl_method_call_respond_error(call, "stale", nullptr, nullptr, nullptr);
    return;
  }
  const auto host = output_argument(args, "host");
  const auto request = output_argument(args, "request");
  const auto* attempt = string_argument(args, "attempt");
  auto* target = static_cast<CreationDestination*>(
      g_object_get_data(G_OBJECT(window), creation_key));
  const bool matches = target != nullptr && attempt != nullptr && target->attempt == attempt;
  if (g_strcmp0(method, "endCreationScope") == 0) {
    if (matches) g_object_set_data(G_OBJECT(window), creation_key, nullptr);
    g_autoptr(FlValue) value = fl_value_new_bool(matches);
    fl_method_call_respond_success(call, value, nullptr);
    return;
  }

  void* library = host == 0 ? nullptr : loaded_vault_library();
  if (library == nullptr) {
    fl_method_call_respond_error(call, "file_access", "无法取得保存位置授权。", nullptr, nullptr);
    return;
  }
  auto register_scope = reinterpret_cast<decltype(&kl_creation_scope_register)>(
      dlsym(library, "kl_creation_scope_register"));
  auto unregister = reinterpret_cast<decltype(&kl_creation_scope_unregister)>(
      dlsym(library, "kl_creation_scope_unregister"));
  const bool prepare = g_strcmp0(method, "prepareCreationScope") == 0;
  const auto* filename = string_argument(args, "filename");
  if (prepare && target == nullptr && attempt != nullptr && filename != nullptr &&
      register_scope != nullptr && unregister != nullptr &&
      g_object_get_data(G_OBJECT(window), creation_picker_key) == nullptr) {
    g_object_set_data(G_OBJECT(window), creation_picker_key, GINT_TO_POINTER(1));
    g_autoptr(GtkFileChooserNative) chooser = gtk_file_chooser_native_new(
        "新建密码库", window, GTK_FILE_CHOOSER_ACTION_SAVE, "创建", "取消");
    gtk_file_chooser_set_local_only(GTK_FILE_CHOOSER(chooser), TRUE);
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(chooser), filename);
    const auto response = gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser));
    g_object_set_data(G_OBJECT(window), creation_picker_key, nullptr);
    if (response != GTK_RESPONSE_ACCEPT) {
      dlclose(library);
      fl_method_call_respond_success(call, nullptr, nullptr);
      return;
    }

    g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
    g_autofree gchar* utf8 = path == nullptr ? nullptr :
        g_filename_to_utf8(path, -1, nullptr, nullptr, nullptr);
    if (utf8 != nullptr && g_strcmp0(path, utf8) == 0) {
      g_autofree gchar* parent = g_path_get_dirname(path);
      g_autofree gchar* basename = g_path_get_basename(path);
      if (auto* output = DirectoryGrant::Open(parent)) {
        uint64_t registration = 0;
        if (register_scope(host, 0, reinterpret_cast<const uint8_t*>(basename),
            strlen(basename), output->OutputPort(),
            &registration) == KL_OK) {
          target = new CreationDestination{host, registration, attempt, path, basename, output};
          g_object_set_data_full(G_OBJECT(window), creation_key, target, release_creation);
          dlclose(library);
          respond_creation_scope(call, *target);
          return;
        }
        DirectoryGrant::Release(output);
      }
    }
  } else if (!prepare && matches && host == target->host && request != 0) {
    if (g_strcmp0(method, "renewCreationScope") == 0 &&
        register_scope != nullptr && unregister != nullptr) {
      uint64_t registration = 0;
      if (register_scope(host, request,
          reinterpret_cast<const uint8_t*>(target->basename.data()), target->basename.size(),
          target->directory->OutputPort(),
          &registration) == KL_OK) {
        unregister(host, target->registration);
        target->registration = registration;
        dlclose(library);
        respond_creation_scope(call, *target);
        return;
      }
    } else if (g_strcmp0(method, "activateCreatedVault") == 0 &&
        output_argument(args, "registration") == target->registration) {
      auto created = reinterpret_cast<decltype(&kl_creation_scope_created)>(
          dlsym(library, "kl_creation_scope_created"));
      uint8_t verified = 0;
      if (created != nullptr && created(host, request, target->registration, &verified) == KL_OK &&
          verified == 1) {
        g_autoptr(FlValue) value = fl_value_new_map();
        fl_value_set_string_take(value, "selection", fl_value_new_string(target->path.c_str()));
        fl_value_set_string_take(value, "name", fl_value_new_string(target->basename.c_str()));
        dlclose(library);
        fl_method_call_respond_success(call, value, nullptr);
        return;
      }
    }
  }
  dlclose(library);
  fl_method_call_respond_error(call, "file_access",
      "无法确认密码库位置，请重新选择。", nullptr, nullptr);
}
constexpr char backup_key[] = "keelune-manual-backup-destination";
constexpr char backup_picker_key[] = "keelune-manual-backup-picker";

struct BackupDestination {
  uint64_t host;
  KlSessionToken token;
  uint64_t registration;
  uint64_t request = 0;
  std::string selection;
  std::string ticket;
  std::string basename;
  DirectoryGrant* directory;
};

void release_backup(gpointer raw) {
  auto* target = static_cast<BackupDestination*>(raw);
  target->directory->Revoke();
  if (void* library = loaded_vault_library()) {
    auto unregister = reinterpret_cast<decltype(&kl_output_scope_unregister)>(
        dlsym(library, "kl_output_scope_unregister"));
    if (unregister != nullptr) unregister(target->host, target->registration);
    dlclose(library);
  }
  DirectoryGrant::Release(target->directory);
  delete target;
}

void respond_backup_scope(FlMethodCall* call, const BackupDestination& target) {
  g_autoptr(FlValue) value = fl_value_new_map();
  fl_value_set_string_take(value, "host", fl_value_new_int(target.host));
  fl_value_set_string_take(value, "handle", fl_value_new_int(target.token.handle));
  fl_value_set_string_take(value, "epoch", fl_value_new_int(target.token.epoch));
  fl_value_set_string_take(value, "registration", fl_value_new_int(target.registration));
  fl_value_set_string_take(value, "selection", fl_value_new_string(target.selection.c_str()));
  fl_value_set_string_take(value, "ticket", fl_value_new_string(target.ticket.c_str()));
  fl_method_call_respond_success(call, value, nullptr);
}

void backup_output(FlMethodCall* call, GtkWindow* window, const gchar* method) {
  auto* args = fl_method_call_get_args(call);
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    fl_method_call_respond_error(call, "stale", nullptr, nullptr, nullptr);
    return;
  }
  auto* target = static_cast<BackupDestination*>(
      g_object_get_data(G_OBJECT(window), backup_key));
  const auto* ticket = string_argument(args, "ticket");
  const bool matches = target != nullptr && ticket != nullptr && target->ticket == ticket;
  if (g_strcmp0(method, "endManualBackupSelection") == 0) {
    if (matches) g_object_set_data(G_OBJECT(window), backup_key, nullptr);
    g_autoptr(FlValue) value = fl_value_new_bool(matches);
    fl_method_call_respond_success(call, value, nullptr);
    return;
  }

  const auto host = output_argument(args, "host");
  const auto request = output_argument(args, "request");
  const KlSessionToken token{output_argument(args, "handle"), output_argument(args, "epoch")};
  if (g_strcmp0(method, "adoptManualBackupRequest") == 0) {
    const bool accepted = matches && target->request == 0 && request != 0 &&
        target->host == host && target->token.handle == token.handle &&
        target->token.epoch == token.epoch &&
        target->registration == output_argument(args, "registration");
    if (accepted) target->request = request;
    g_autoptr(FlValue) value = fl_value_new_bool(accepted);
    fl_method_call_respond_success(call, value, nullptr);
    return;
  }

  const bool prepare = g_strcmp0(method, "prepareManualBackupScope") == 0;
  void* library = loaded_vault_library();
  if (library == nullptr) {
    fl_method_call_respond_error(call, "file_access", "无法取得备份位置授权。", nullptr, nullptr);
    return;
  }
  auto register_scope = reinterpret_cast<decltype(&kl_output_scope_register)>(
      dlsym(library, "kl_output_scope_register"));
  auto revision = reinterpret_cast<decltype(&kl_session_revision)>(
      dlsym(library, "kl_session_revision"));
  const auto* selection = string_argument(args, "selection");
  uint64_t observed = 0;
  if (prepare && target == nullptr && selection != nullptr && *selection != '\0' &&
      register_scope != nullptr && revision != nullptr &&
      revision(host, token, &observed) == KL_OK &&
      g_object_get_data(G_OBJECT(window), backup_picker_key) == nullptr) {
    g_object_set_data(G_OBJECT(window), backup_picker_key, GINT_TO_POINTER(1));
    g_autoptr(GtkFileChooserNative) chooser = gtk_file_chooser_native_new(
        "手动备份密码库", window, GTK_FILE_CHOOSER_ACTION_SAVE, "保存备份", "取消");
    gtk_file_chooser_set_local_only(GTK_FILE_CHOOSER(chooser), TRUE);
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(chooser), "密码库 备份.kdbx");
    const auto response = gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser));
    g_object_set_data(G_OBJECT(window), backup_picker_key, nullptr);
    if (response != GTK_RESPONSE_ACCEPT) {
      dlclose(library);
      fl_method_call_respond_success(call, nullptr, nullptr);
      return;
    }

    g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
    if (path != nullptr) {
      g_autofree gchar* parent = g_path_get_dirname(path);
      g_autofree gchar* basename = g_path_get_basename(path);
      g_autofree gchar* utf8 = g_filename_to_utf8(basename, -1, nullptr, nullptr, nullptr);
      auto* output = utf8 != nullptr && g_strcmp0(basename, utf8) == 0
          ? DirectoryGrant::Open(parent) : nullptr;
      if (output != nullptr) {
        uint64_t registration = 0;
        if (register_scope(host, token, reinterpret_cast<const uint8_t*>(utf8),
            strlen(utf8), output->OutputPort(),
            &registration) == KL_OK) {
          g_autofree gchar* new_ticket = g_uuid_string_random();
          target = new BackupDestination{
              host, token, registration, 0, selection, new_ticket, utf8, output};
          g_object_set_data_full(G_OBJECT(window), backup_key, target, release_backup);
          dlclose(library);
          respond_backup_scope(call, *target);
          return;
        }
        DirectoryGrant::Release(output);
      }
    }
  } else if (!prepare && matches && request != 0 && request == target->request &&
             register_scope != nullptr) {
    uint64_t registration = 0;
    if (register_scope(target->host, target->token,
        reinterpret_cast<const uint8_t*>(target->basename.data()), target->basename.size(),
        target->directory->OutputPort(),
        &registration) == KL_OK) {
      target->registration = registration;
      dlclose(library);
      respond_backup_scope(call, *target);
      return;
    }
  }
  dlclose(library);
  fl_method_call_respond_error(call, "file_access", "无法使用此位置保存备份。", nullptr, nullptr);
}
}  // namespace

static void on_document_call(FlMethodChannel*, FlMethodCall* call,
                             gpointer user_data) {
  const gchar* method = fl_method_call_get_name(call);
  const bool claim_editing = g_strcmp0(method, "claimDocumentEditing") == 0;
  if (claim_editing || g_strcmp0(method, "claimDocumentRecovery") == 0) {
    claim_document_scope(call, claim_editing);
    return;
  }
  const bool prepare_save = g_strcmp0(method, "prepareDocumentSaveScope") == 0;
  if (prepare_save || g_strcmp0(method, "closeDocumentSaveScope") == 0) {
    document_scope(call, prepare_save, DocumentScopeKind::Save);
    return;
  }
  const bool prepare_restore = g_strcmp0(method, "prepareDocumentRestoreScope") == 0;
  if (prepare_restore || g_strcmp0(method, "closeDocumentRestoreScope") == 0) {
    document_scope(call, prepare_restore, DocumentScopeKind::Restore);
    return;
  }
  const bool prepare_read = g_strcmp0(method, "prepareDocumentRecoveryReadScope") == 0;
  if (prepare_read || g_strcmp0(method, "closeDocumentRecoveryReadScope") == 0) {
    document_scope(call, prepare_read, DocumentScopeKind::Read);
    return;
  }
  if (g_strcmp0(method, "prepareCreationScope") == 0 ||
      g_strcmp0(method, "renewCreationScope") == 0 ||
      g_strcmp0(method, "activateCreatedVault") == 0 ||
      g_strcmp0(method, "endCreationScope") == 0) {
    creation_output(call, GTK_WINDOW(user_data), method);
    return;
  }
  if (g_strcmp0(method, "prepareManualBackupScope") == 0 ||
      g_strcmp0(method, "prepareManualBackupCheckScope") == 0 ||
      g_strcmp0(method, "adoptManualBackupRequest") == 0 ||
      g_strcmp0(method, "endManualBackupSelection") == 0) {
    backup_output(call, GTK_WINDOW(user_data), method);
    return;
  }
  const bool read_backups = g_strcmp0(method, "prepareDocumentBackupReadScope") == 0;
  if (read_backups || g_strcmp0(method, "closeDocumentBackupReadScope") == 0) {
    document_backup_read(call, read_backups);
    return;
  }
  const bool stage_attachment = g_strcmp0(method, "stageDocumentAttachment") == 0;
  if (stage_attachment || g_strcmp0(method, "discardDocumentAttachment") == 0) {
    attachment_input(call, GTK_WINDOW(user_data), stage_attachment);
    return;
  }
  const bool prepare_export = g_strcmp0(method, "prepareAttachmentExportScope") == 0;
  if (prepare_export || g_strcmp0(method, "closeAttachmentExportScope") == 0) {
    attachment_output(call, GTK_WINDOW(user_data), prepare_export);
    return;
  }
  if (g_strcmp0(method, "readRecent") == 0 || g_strcmp0(method, "writeRecent") == 0) {
    app_state(call, "recent.json", g_strcmp0(method, "writeRecent") == 0);
    return;
  }
  if (g_strcmp0(method, "readPreferences") == 0 ||
      g_strcmp0(method, "writePreferences") == 0) {
    app_state(call, "preferences.json", g_strcmp0(method, "writePreferences") == 0);
    return;
  }
  if (g_strcmp0(method, "entryMetadataDirectory") == 0) {
    g_autofree gchar* path = g_build_filename(
        g_get_user_state_dir(), "keelune", "entries", nullptr);
    if (g_mkdir_with_parents(path, 0700) != 0) {
      fl_method_call_respond_error(call, "metadata_unavailable", nullptr, nullptr, nullptr);
    } else {
      g_autoptr(FlValue) value = fl_value_new_string(path);
      fl_method_call_respond_success(call, value, nullptr);
    }
    return;
  }
  if (g_strcmp0(method, "choose") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }

  auto* window = GTK_WINDOW(user_data);
  g_autoptr(GtkFileChooserNative) chooser = gtk_file_chooser_native_new(
      "打开密码库", window, GTK_FILE_CHOOSER_ACTION_OPEN, "打开", "取消");
  gtk_file_chooser_set_local_only(GTK_FILE_CHOOSER(chooser), TRUE);
  auto* filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, "KeePass 密码库");
  gtk_file_filter_add_pattern(filter, "*.[kK][dD][bB][xX]");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(chooser), filter);

  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser)) != GTK_RESPONSE_ACCEPT) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
  g_autofree gchar* utf8 = path == nullptr
      ? nullptr : g_filename_to_utf8(path, -1, nullptr, nullptr, nullptr);
  if (utf8 == nullptr || g_strcmp0(path, utf8) != 0) {
    fl_method_call_respond_error(call, "file_access", nullptr, nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_string(utf8);
  fl_method_call_respond_success(call, value, nullptr);
}

static void set_window_icon(GtkWindow* window) {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) {
    return;
  }
  g_autofree gchar* directory = g_path_get_dirname(executable);
  g_autofree gchar* icon = g_build_filename(directory, "data", "keelune.png",
                                           nullptr);
  gtk_window_set_icon_from_file(window, icon, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Keelune");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Keelune");
  }

  gtk_window_set_default_size(window, 1120, 760);
  set_window_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  register_content_actions(view);
  register_session_events(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* documents = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.keeplune/linux-documents", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(documents, on_document_call,
                                            window, nullptr);
  g_object_set_data_full(G_OBJECT(window), "keelune-documents", documents,
                         g_object_unref);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
