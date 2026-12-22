#include "system_events.h"

#include <gio/gio.h>

#include <utility>

namespace keeva::linux_host {

namespace {

void SleepSignalAdapter(
    GDBusConnection*,
    const gchar*,
    const gchar*,
    const gchar*,
    const gchar*,
    GVariant* parameters,
    gpointer user_data) {
  auto* cb = static_cast<SystemEventMonitor::Callback*>(user_data);
  if (cb == nullptr || !(*cb) || parameters == nullptr) {
    return;
  }
  gboolean going_to_sleep = FALSE;
  g_variant_get(parameters, "(b)", &going_to_sleep);
  (*cb)(going_to_sleep ? "willSleep" : "didWake");
}

void LockSignalAdapter(
    GDBusConnection*,
    const gchar*,
    const gchar*,
    const gchar*,
    const gchar*,
    GVariant*,
    gpointer user_data) {
  auto* cb = static_cast<SystemEventMonitor::Callback*>(user_data);
  if (cb == nullptr || !(*cb)) {
    return;
  }
  (*cb)("screenLocked");
}

void ScreenSaverSignalAdapter(
    GDBusConnection*,
    const gchar*,
    const gchar*,
    const gchar*,
    const gchar*,
    GVariant* parameters,
    gpointer user_data) {
  auto* cb = static_cast<SystemEventMonitor::Callback*>(user_data);
  if (cb == nullptr || !(*cb) || parameters == nullptr) {
    return;
  }
  gboolean active = FALSE;
  g_variant_get(parameters, "(b)", &active);
  if (active) {
    (*cb)("screenLocked");
  }
}

}  // namespace

SystemEventMonitor::~SystemEventMonitor() {
  Stop();
}

void SystemEventMonitor::Start(Callback on_event) {
  Stop();
  on_event_ = std::move(on_event);
  if (!on_event_) {
    return;
  }

  GError* err = nullptr;
  system_bus_ = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, &err);
  if (err != nullptr) {
    g_error_free(err);
    err = nullptr;
  }
  if (system_bus_ != nullptr) {
    system_subs_.push_back(g_dbus_connection_signal_subscribe(
        system_bus_,
        "org.freedesktop.login1",
        "org.freedesktop.login1.Manager",
        "PrepareForSleep",
        "/org/freedesktop/login1",
        nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE,
        SleepSignalAdapter,
        &on_event_,
        nullptr));
    system_subs_.push_back(g_dbus_connection_signal_subscribe(
        system_bus_,
        "org.freedesktop.login1",
        "org.freedesktop.login1.Session",
        "Lock",
        nullptr,
        nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE,
        LockSignalAdapter,
        &on_event_,
        nullptr));
  }

  session_bus_ = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
  if (err != nullptr) {
    g_error_free(err);
    err = nullptr;
  }
  if (session_bus_ != nullptr) {
    session_subs_.push_back(g_dbus_connection_signal_subscribe(
        session_bus_,
        "org.freedesktop.ScreenSaver",
        "org.freedesktop.ScreenSaver",
        "ActiveChanged",
        "/ScreenSaver",
        nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE,
        ScreenSaverSignalAdapter,
        &on_event_,
        nullptr));
    session_subs_.push_back(g_dbus_connection_signal_subscribe(
        session_bus_,
        "org.gnome.ScreenSaver",
        "org.gnome.ScreenSaver",
        "ActiveChanged",
        "/org/gnome/ScreenSaver",
        nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE,
        ScreenSaverSignalAdapter,
        &on_event_,
        nullptr));
  }
}

void SystemEventMonitor::Stop() {
  if (system_bus_ != nullptr) {
    for (unsigned int id : system_subs_) {
      if (id != 0) {
        g_dbus_connection_signal_unsubscribe(system_bus_, id);
      }
    }
    system_subs_.clear();
    g_object_unref(system_bus_);
    system_bus_ = nullptr;
  }
  if (session_bus_ != nullptr) {
    for (unsigned int id : session_subs_) {
      if (id != 0) {
        g_dbus_connection_signal_unsubscribe(session_bus_, id);
      }
    }
    session_subs_.clear();
    g_object_unref(session_bus_);
    session_bus_ = nullptr;
  }
  on_event_ = nullptr;
}

}  // namespace keeva::linux_host
