#include "session_events.h"

#include <unistd.h>
#include <initializer_list>

namespace {
constexpr char service[] = "org.freedesktop.login1";
constexpr char manager[] = "org.freedesktop.login1.Manager";
constexpr char manager_path[] = "/org/freedesktop/login1";
constexpr char session[] = "org.freedesktop.login1.Session";

struct SessionEvents {
  FlEventChannel* channel;
  GDBusConnection* bus = nullptr;
  guint sleep = 0;
  guint lock = 0;
  guint hint = 0;
};

void stop(SessionEvents* events) {
  if (events->bus == nullptr) return;
  for (const auto id : {events->sleep, events->lock, events->hint}) {
    if (id != 0) g_dbus_connection_signal_unsubscribe(events->bus, id);
  }
  events->sleep = events->lock = events->hint = 0;
  g_clear_object(&events->bus);
}

void on_signal(GDBusConnection*, const gchar*, const gchar*, const gchar*,
               const gchar* signal, GVariant* parameters, gpointer data) {
  auto* events = static_cast<SessionEvents*>(data);
  if (g_strcmp0(signal, "PropertiesChanged") == 0) {
    g_autoptr(GVariant) changed = g_variant_get_child_value(parameters, 1);
    gboolean locked = FALSE;
    if (!g_variant_lookup(changed, "LockedHint", "b", &locked) || !locked) return;
  }
  // Also revoke on resume if the main loop was suspended before delivery.
  g_autoptr(FlValue) event = fl_value_new_null();
  fl_event_channel_send(events->channel, event, nullptr, nullptr);
}

FlMethodErrorResponse* listen(FlEventChannel*, FlValue*, gpointer data) {
  auto* events = static_cast<SessionEvents*>(data);
  stop(events);
  events->bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
  if (events->bus == nullptr) {
    return fl_method_error_response_new("session_lock_unavailable", nullptr, nullptr);
  }
  events->sleep = g_dbus_connection_signal_subscribe(
      events->bus, service, manager, "PrepareForSleep", manager_path, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, on_signal, events, nullptr);

  const gchar* id = g_getenv("XDG_SESSION_ID");
  g_autoptr(GVariant) resolved = g_dbus_connection_call_sync(
      events->bus, service, manager_path, manager,
      id == nullptr || *id == '\0' ? "GetSessionByPID" : "GetSession",
      id == nullptr || *id == '\0'
          ? g_variant_new("(u)", static_cast<guint32>(getpid()))
          : g_variant_new("(s)", id),
      G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 750, nullptr, nullptr);
  if (resolved == nullptr) {
    stop(events);
    return fl_method_error_response_new("session_lock_unavailable", nullptr, nullptr);
  }
  const gchar* path = nullptr;
  g_variant_get(resolved, "(&o)", &path);
  events->lock = g_dbus_connection_signal_subscribe(
      events->bus, service, session, "Lock", path, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, on_signal, events, nullptr);
  events->hint = g_dbus_connection_signal_subscribe(
      events->bus, service, "org.freedesktop.DBus.Properties",
      "PropertiesChanged", path, session, G_DBUS_SIGNAL_FLAGS_NONE,
      on_signal, events, nullptr);
  return nullptr;
}

FlMethodErrorResponse* cancel(FlEventChannel*, FlValue*, gpointer data) {
  stop(static_cast<SessionEvents*>(data));
  return nullptr;
}

void dispose(gpointer data) {
  auto* events = static_cast<SessionEvents*>(data);
  stop(events);
  delete events;
}
}  // namespace

void register_session_events(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* channel = fl_event_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.keeplune/session-lock", FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(
      channel, listen, cancel, new SessionEvents{channel}, dispose);
  g_object_set_data_full(G_OBJECT(view), "keelune-session-events", channel, g_object_unref);
}
