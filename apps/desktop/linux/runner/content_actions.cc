#include "content_actions.h"

#include <dlfcn.h>
#include <cstring>
#include <optional>
#include "keeplune.h"

namespace {
constexpr char clipboard_text[] = "keelune-clipboard-text";
constexpr char clipboard_deadline[] = "keelune-clipboard-deadline";

void erase_text(gpointer data) {
  auto* text = static_cast<char*>(data);
  const auto length = std::strlen(text);
  volatile char* bytes = text;
  for (size_t i = 0; i < length; ++i) bytes[i] = 0;
  g_free(text);
}

bool clipboard_cleared = false;
guint64 clipboard_generation = 1;

gchar* clipboard_context() {
  return g_strdup_printf("%" G_GUINT64_FORMAT, clipboard_generation);
}

void clear_text(GtkClipboard*, gpointer owner) {
  g_object_set_data(G_OBJECT(owner), clipboard_text, nullptr);
}

void provide_text(GtkClipboard* clipboard, GtkSelectionData* data, guint, gpointer owner) {
  const auto* deadline = static_cast<const gint64*>(
      g_object_get_data(G_OBJECT(owner), clipboard_deadline));
  if (deadline == nullptr || g_get_real_time() >= *deadline) {
    clear_text(clipboard, owner);
    return;
  }
  const auto* text = static_cast<const gchar*>(
      g_object_get_data(G_OBJECT(owner), clipboard_text));
  if (text != nullptr) {
    gtk_selection_data_set_text(data, text, -1);
  }
}

gboolean expire_clipboard(gpointer owner) {
  auto* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  // The timer owns a reference to this provider. Wipe its bytes even if the
  // clipboard is unavailable or GTK does not release the selection.
  clear_text(clipboard, owner);
  if (clipboard != nullptr && gtk_clipboard_get_owner(clipboard) == G_OBJECT(owner)) {
    gtk_clipboard_clear(clipboard);
    clipboard_cleared = gtk_clipboard_get_owner(clipboard) == nullptr;
  }
  return G_SOURCE_REMOVE;
}

bool copy_text(FlValue* args) {
  auto* context = fl_value_lookup_string(args, "context");
  g_autofree gchar* current = clipboard_context();
  if (context == nullptr || fl_value_get_type(context) != FL_VALUE_TYPE_STRING ||
      g_strcmp0(fl_value_get_string(context), current) != 0) return false;

  auto* value = fl_value_lookup_string(args, "text");
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return false;
  }
  auto* start = fl_value_lookup_string(args, "notBeforeUnixSeconds");
  auto* end = fl_value_lookup_string(args, "notAfterUnixSeconds");
  if (start == nullptr || end == nullptr ||
      fl_value_get_type(start) != FL_VALUE_TYPE_INT ||
      fl_value_get_type(end) != FL_VALUE_TYPE_INT) return false;
  const gint64 before = fl_value_get_int(start);
  const gint64 after = fl_value_get_int(end);
  const gint64 now = g_get_real_time();
  const gint64 now_seconds = now / G_USEC_PER_SEC;
  if (before < 0 || before > now_seconds || after <= now_seconds ||
      after > G_MAXINT64 / G_USEC_PER_SEC) return false;
  const gint64 remaining = after * G_USEC_PER_SEC - now;
  if (remaining / 1000 >= G_MAXUINT) return false;
  g_autoptr(GObject) owner = G_OBJECT(g_object_new(G_TYPE_OBJECT, nullptr));
  g_object_set_data_full(owner, clipboard_text,
                         g_strdup(fl_value_get_string(value)), erase_text);
  auto* deadline = g_new(gint64, 1);
  *deadline = now + remaining;
  g_object_set_data_full(owner, clipboard_deadline, deadline, g_free);
  GtkTargetEntry targets[] = {
      {const_cast<gchar*>("UTF8_STRING"), 0, 0},
      {const_cast<gchar*>("text/plain;charset=utf-8"), 0, 0},
  };
  auto* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr || g_get_real_time() >= *deadline ||
      !gtk_clipboard_set_with_owner(clipboard, targets, G_N_ELEMENTS(targets),
                                    provide_text, clear_text, owner)) {
    return false;
  }
  clipboard_cleared = false;
  const auto milliseconds = static_cast<guint>(MAX(1, (*deadline - g_get_real_time() + 999) / 1000));
  g_timeout_add_full(G_PRIORITY_DEFAULT, milliseconds, expire_clipboard,
                     g_object_ref(owner), g_object_unref);
  return true;
}

struct WebsiteLaunch {
  uint64_t host;
  KlSessionToken token;
  decltype(&kl_session_revision) revision;
};

uint32_t launch_uri(void* raw, const uint8_t* bytes, size_t length,
                    uint64_t revision) {
  auto* request = static_cast<WebsiteLaunch*>(raw);
  if (bytes == nullptr || length == 0 || length > KL_FIELD_VALUE_MAX_UTF8_BYTES ||
      std::memchr(bytes, '\0', length) != nullptr) return KL_INVALID_ARGUMENT;
  gchar* value = g_strndup(reinterpret_cast<const gchar*>(bytes), length);
  g_autoptr(GUri) uri = g_uri_parse(value, G_URI_FLAGS_NONE, nullptr);
  const gchar* scheme = uri == nullptr ? nullptr : g_uri_get_scheme(uri);
  const gchar* host = uri == nullptr ? nullptr : g_uri_get_host(uri);
  uint32_t status = KL_INVALID_ARGUMENT;
  if (host != nullptr && *host != '\0' &&
      (g_strcmp0(scheme, "http") == 0 || g_strcmp0(scheme, "https") == 0)) {
    uint64_t current = 0;
    status = request->revision(request->host, request->token, &current);
    if (status == KL_OK) {
      status = current != revision ? KL_CONFLICT
          : g_app_info_launch_default_for_uri(value, nullptr, nullptr)
              ? KL_OK : KL_STORAGE_UNAVAILABLE;
    }
  }
  erase_text(value);
  return status;
}

uint64_t positive_integer(FlValue* args, const char* name) {
  auto* value = fl_value_lookup_string(args, name);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_INT) return 0;
  const auto number = fl_value_get_int(value);
  return number > 0 ? static_cast<uint64_t>(number) : 0;
}

std::optional<uint32_t> open_website(FlValue* args) {
  const auto host = positive_integer(args, "host");
  const KlSessionToken token{positive_integer(args, "handle"),
                             positive_integer(args, "epoch")};
  const auto ticket = positive_integer(args, "ticket");
  if (host == 0 || token.handle == 0 || token.epoch == 0 || ticket == 0)
    return KL_INVALID_ARGUMENT;
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) return std::nullopt;
  g_autofree gchar* directory = g_path_get_dirname(executable);
  g_autofree gchar* path = g_build_filename(directory, "lib", "libvault_native.so", nullptr);
  // Only reuse the Rust image already loaded by FRB, including its live host table.
  void* library = dlopen(path, RTLD_NOW | RTLD_NOLOAD);
  if (library == nullptr) return std::nullopt;
  auto consume = reinterpret_cast<decltype(&kl_website_consume)>(
      dlsym(library, "kl_website_consume"));
  auto revision = reinterpret_cast<decltype(&kl_session_revision)>(
      dlsym(library, "kl_session_revision"));
  if (consume == nullptr || revision == nullptr) {
    dlclose(library);
    return std::nullopt;
  }
  WebsiteLaunch request{host, token, revision};
  const auto status = consume(host, token, ticket, launch_uri, &request);
  dlclose(library);
  return status;
}

void on_content_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "clipboardContext") == 0) {
    g_autofree gchar* context = clipboard_context();
    g_autoptr(FlValue) value = fl_value_new_string(context);
    fl_method_call_respond_success(call, value, nullptr);
    return;
  }
  if (g_strcmp0(method, "clipboardNoticeSeconds") == 0) {
    auto* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    auto* owner = clipboard == nullptr ? nullptr : gtk_clipboard_get_owner(clipboard);
    const auto* deadline = owner == nullptr ? nullptr : static_cast<const gint64*>(
        g_object_get_data(owner, clipboard_deadline));
    const gint64 remaining = deadline == nullptr ? 0 : *deadline - g_get_real_time();
    g_autoptr(FlValue) seconds = nullptr;
    if (remaining > 0 && g_object_get_data(owner, clipboard_text) != nullptr) {
      seconds = fl_value_new_int(remaining / G_USEC_PER_SEC +
                                 (remaining % G_USEC_PER_SEC != 0));
    } else if (clipboard != nullptr && owner == nullptr && clipboard_cleared) {
      seconds = fl_value_new_int(0);
    } else {
      seconds = fl_value_new_null();
    }
    fl_method_call_respond_success(call, seconds, nullptr);
    return;
  }
  if (g_strcmp0(method, "clearSensitiveClipboard") == 0) {
    g_autoptr(FlValue) cleared = fl_value_new_bool(revoke_sensitive_clipboard());
    fl_method_call_respond_success(call, cleared, nullptr);
    return;
  }
  const bool copy = g_strcmp0(method, "copyText") == 0;
  if (!copy && g_strcmp0(method, "openPreparedWebsite") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  auto* args = fl_method_call_get_args(call);
  const bool valid = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
  bool completed = valid && copy && copy_text(args);
  if (!copy) {
    const auto status = valid ? open_website(args) : std::optional<uint32_t>(KL_INVALID_ARGUMENT);
    if (!status.has_value()) {
      fl_method_call_respond_not_implemented(call, nullptr);
      return;
    }
    if (*status == KL_INVALID_HANDLE || *status == KL_LOCKED ||
        *status == KL_STALE_EPOCH || *status == KL_CONFLICT || *status == KL_NOT_FOUND) {
      fl_method_call_respond_error(call, "website_stale", nullptr, nullptr, nullptr);
      return;
    }
    completed = *status == KL_OK;
  }
  g_autoptr(FlValue) result = fl_value_new_bool(completed);
  fl_method_call_respond_success(call, result, nullptr);
}
}  // namespace

bool revoke_sensitive_clipboard() {
  ++clipboard_generation;
  clipboard_cleared = false;
  auto* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) return false;
  auto* owner = gtk_clipboard_get_owner(clipboard);
  if (owner == nullptr || g_object_get_data(owner, clipboard_deadline) == nullptr) return true;
  // Withdraw the provider's bytes even if GTK cannot release the selection.
  g_object_ref(owner);
  clear_text(clipboard, owner);
  gtk_clipboard_clear(clipboard);
  const bool released = gtk_clipboard_get_owner(clipboard) != owner;
  g_object_unref(owner);
  return released;
}

void register_content_actions(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.keeplune/content", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, on_content_call, nullptr, nullptr);
  g_object_set_data_full(G_OBJECT(view), "keelune-content-actions", channel, g_object_unref);
}
