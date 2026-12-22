#include "theme_sync.h"

#include <cstring>
#include <string>

#include "theme_policy.h"

namespace keeva::linux_host {

namespace {

constexpr const char* kPortalBusName = "org.freedesktop.portal.Desktop";
constexpr const char* kPortalObjectPath = "/org/freedesktop/portal/desktop";
constexpr const char* kPortalSettingsInterface = "org.freedesktop.portal.Settings";
constexpr const char* kAppearanceNamespace = "org.freedesktop.appearance";
constexpr const char* kColorSchemeKey = "color-scheme";
constexpr const char* kInterfaceSchema = "org.gnome.desktop.interface";
constexpr int kPortalTimeoutMs = 500;
constexpr guint kStartupResyncDelayMs = 150;

std::optional<uint32_t> UnwrapColorSchemeVariant(GVariant* outer) {
  if (outer == nullptr) {
    return std::nullopt;
  }
  GVariant* current = outer;
  g_autoptr(GVariant) owned_v1 = nullptr;
  g_autoptr(GVariant) owned_v2 = nullptr;

  if (g_variant_is_of_type(current, G_VARIANT_TYPE_TUPLE) &&
      g_variant_n_children(current) >= 1) {
    owned_v1 = g_variant_get_child_value(current, 0);
    current = owned_v1;
  }
  while (current != nullptr && g_variant_is_of_type(current, G_VARIANT_TYPE_VARIANT)) {
    GVariant* next = g_variant_get_variant(current);
    g_clear_pointer(&owned_v2, g_variant_unref);
    owned_v2 = next;
    current = next;
  }
  if (current != nullptr && g_variant_is_of_type(current, G_VARIANT_TYPE_UINT32)) {
    return g_variant_get_uint32(current);
  }
  return std::nullopt;
}

}  // namespace

LinuxThemeSync::~LinuxThemeSync() {
  Stop();
}

void LinuxThemeSync::Start(FlBinaryMessenger* messenger, FlView* view) {
  Stop();
  messenger_ = messenger;
  view_ = view;
  if (messenger_ == nullptr) {
    return;
  }

  g_autoptr(GError) bus_err = nullptr;
  bus_ = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &bus_err);
  if (bus_ != nullptr) {
    portal_color_scheme_ = ReadPortalColorScheme();
    dbus_sub_id_ = g_dbus_connection_signal_subscribe(
        bus_,
        kPortalBusName,
        kPortalSettingsInterface,
        "SettingChanged",
        kPortalObjectPath,
        kAppearanceNamespace,
        G_DBUS_SIGNAL_FLAGS_NONE,
        OnPortalSettingChanged,
        this,
        nullptr);
  }

  if (GSettingsSchemaSource* source = g_settings_schema_source_get_default()) {
    GSettingsSchema* schema = g_settings_schema_source_lookup(source, kInterfaceSchema, TRUE);
    if (schema != nullptr) {
      interface_settings_ = g_settings_new_full(schema, nullptr, nullptr);
      g_settings_schema_unref(schema);
      if (interface_settings_ != nullptr) {
        gsettings_handler_id_ = g_signal_connect(
            interface_settings_, "changed", G_CALLBACK(OnGSettingsChanged), this);
      }
    }
  }

  gtk_settings_ = gtk_settings_get_default();
  if (gtk_settings_ != nullptr) {
    gtk_notify_handler_id_ = g_signal_connect(
        gtk_settings_,
        "notify::gtk-application-prefer-dark-theme",
        G_CALLBACK(OnGtkPreferDarkChanged),
        this);
  }

  if (view_ != nullptr && g_signal_lookup("first-frame", G_OBJECT_TYPE(view_)) != 0) {
    first_frame_handler_id_ =
        g_signal_connect(view_, "first-frame", G_CALLBACK(OnFirstFrame), this);
  }

  idle_id_ = g_idle_add(OnIdleSync, this);
  retry_timer_id_ = g_timeout_add(kStartupResyncDelayMs, OnRetryTimer, this);
}

void LinuxThemeSync::Stop() {
  if (idle_id_ != 0) {
    g_source_remove(idle_id_);
    idle_id_ = 0;
  }
  if (retry_timer_id_ != 0) {
    g_source_remove(retry_timer_id_);
    retry_timer_id_ = 0;
  }
  if (dbus_sub_id_ != 0 && bus_ != nullptr) {
    g_dbus_connection_signal_unsubscribe(bus_, dbus_sub_id_);
    dbus_sub_id_ = 0;
  }
  if (first_frame_handler_id_ != 0 && view_ != nullptr) {
    g_signal_handler_disconnect(view_, first_frame_handler_id_);
    first_frame_handler_id_ = 0;
  }
  if (gtk_notify_handler_id_ != 0 && gtk_settings_ != nullptr) {
    g_signal_handler_disconnect(gtk_settings_, gtk_notify_handler_id_);
    gtk_notify_handler_id_ = 0;
  }
  if (gsettings_handler_id_ != 0 && interface_settings_ != nullptr) {
    g_signal_handler_disconnect(interface_settings_, gsettings_handler_id_);
    gsettings_handler_id_ = 0;
  }
  if (interface_settings_ != nullptr) {
    g_object_unref(interface_settings_);
    interface_settings_ = nullptr;
  }
  if (bus_ != nullptr) {
    g_object_unref(bus_);
    bus_ = nullptr;
  }
  gtk_settings_ = nullptr;
  view_ = nullptr;
  messenger_ = nullptr;
}

std::optional<uint32_t> LinuxThemeSync::ReadPortalColorScheme() {
  if (bus_ == nullptr) {
    return std::nullopt;
  }
  g_autoptr(GError) err = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus_,
      kPortalBusName,
      kPortalObjectPath,
      kPortalSettingsInterface,
      "Read",
      g_variant_new("(ss)", kAppearanceNamespace, kColorSchemeKey),
      G_VARIANT_TYPE("(v)"),
      G_DBUS_CALL_FLAGS_NONE,
      kPortalTimeoutMs,
      nullptr,
      &err);
  if (reply == nullptr || err != nullptr) {
    return std::nullopt;
  }
  return UnwrapColorSchemeVariant(reply);
}

void LinuxThemeSync::SyncNow() {
  if (messenger_ == nullptr) {
    return;
  }

  std::optional<std::string> gsettings_scheme;
  std::optional<std::string> gtk_theme;
  double text_scale = 1.0;
  bool use_24h = true;

  if (interface_settings_ != nullptr) {
    g_autofree gchar* scheme = g_settings_get_string(interface_settings_, kColorSchemeKey);
    if (scheme != nullptr && scheme[0] != '\0') {
      gsettings_scheme = scheme;
    }
    g_autofree gchar* theme = g_settings_get_string(interface_settings_, "gtk-theme");
    if (theme != nullptr && theme[0] != '\0') {
      gtk_theme = theme;
    }
    text_scale = g_settings_get_double(interface_settings_, "text-scaling-factor");
    g_autofree gchar* clock_format = g_settings_get_string(interface_settings_, "clock-format");
    if (clock_format != nullptr && std::strcmp(clock_format, "12h") == 0) {
      use_24h = false;
    }
  }

  std::optional<bool> gtk_prefer_dark;
  if (gtk_settings_ != nullptr) {
    gboolean prefer_dark = FALSE;
    g_autofree gchar* theme_name = nullptr;
    g_object_get(
        gtk_settings_,
        "gtk-application-prefer-dark-theme",
        &prefer_dark,
        "gtk-theme-name",
        &theme_name,
        nullptr);
    gtk_prefer_dark = (prefer_dark == TRUE);
    if (!gtk_theme.has_value() && theme_name != nullptr && theme_name[0] != '\0') {
      gtk_theme = theme_name;
    }
  }

  const bool is_dark = ResolveLinuxDarkPreference(
      portal_color_scheme_,
      gsettings_scheme.has_value() ? std::optional<std::string_view>(*gsettings_scheme)
                                   : std::nullopt,
      gtk_prefer_dark,
      gtk_theme.has_value() ? std::optional<std::string_view>(*gtk_theme) : std::nullopt);

  const std::string json = BuildFlutterSettingsJson(text_scale, use_24h, is_dark);
  g_autoptr(GBytes) bytes = g_bytes_new(json.data(), json.size());
  fl_binary_messenger_send_on_channel(
      messenger_, "flutter/settings", bytes, nullptr, nullptr, nullptr);
}

gboolean LinuxThemeSync::OnIdleSync(gpointer user_data) {
  auto* self = static_cast<LinuxThemeSync*>(user_data);
  if (self != nullptr) {
    self->idle_id_ = 0;
    self->SyncNow();
  }
  return G_SOURCE_REMOVE;
}

gboolean LinuxThemeSync::OnRetryTimer(gpointer user_data) {
  auto* self = static_cast<LinuxThemeSync*>(user_data);
  if (self != nullptr) {
    self->retry_timer_id_ = 0;
    self->SyncNow();
  }
  return G_SOURCE_REMOVE;
}

void LinuxThemeSync::OnFirstFrame(FlView*, gpointer user_data) {
  auto* self = static_cast<LinuxThemeSync*>(user_data);
  if (self != nullptr) {
    self->SyncNow();
  }
}

void LinuxThemeSync::OnPortalSettingChanged(
    GDBusConnection*,
    const gchar*,
    const gchar*,
    const gchar*,
    const gchar*,
    GVariant* parameters,
    gpointer user_data) {
  auto* self = static_cast<LinuxThemeSync*>(user_data);
  if (self == nullptr || parameters == nullptr) {
    return;
  }
  const gchar* ns = nullptr;
  const gchar* key = nullptr;
  g_autoptr(GVariant) value = nullptr;
  g_variant_get(parameters, "(&s&sv)", &ns, &key, &value);
  if (ns == nullptr || key == nullptr) {
    return;
  }
  if (std::strcmp(ns, kAppearanceNamespace) == 0 && std::strcmp(key, kColorSchemeKey) == 0) {
    self->portal_color_scheme_ = UnwrapColorSchemeVariant(value);
    self->SyncNow();
  }
}

void LinuxThemeSync::OnGtkPreferDarkChanged(GObject*, GParamSpec*, gpointer user_data) {
  auto* self = static_cast<LinuxThemeSync*>(user_data);
  if (self != nullptr) {
    self->SyncNow();
  }
}

void LinuxThemeSync::OnGSettingsChanged(GSettings*, const gchar* key, gpointer user_data) {
  auto* self = static_cast<LinuxThemeSync*>(user_data);
  if (self == nullptr || key == nullptr) {
    return;
  }
  if (std::strcmp(key, kColorSchemeKey) == 0 ||
      std::strcmp(key, "gtk-theme") == 0 ||
      std::strcmp(key, "text-scaling-factor") == 0 ||
      std::strcmp(key, "clock-format") == 0) {
    self->SyncNow();
  }
}

}  // namespace keeva::linux_host
