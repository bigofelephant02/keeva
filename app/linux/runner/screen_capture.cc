#include "screen_capture.h"

#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gio/gio.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <string>

#include "clipboard_store.h"
#include "file_store.h"

namespace keeva::linux_host {

namespace {

std::atomic<uint64_t> g_portal_token_counter{1};

struct PortalResponseState {
  GMainLoop* loop = nullptr;
  bool got_response = false;
  uint32_t response_code = 2;
  std::string uri;
};

void OnPortalResponse(
    GDBusConnection*,
    const gchar*,
    const gchar*,
    const gchar*,
    const gchar*,
    GVariant* parameters,
    gpointer user_data) {
  auto* state = static_cast<PortalResponseState*>(user_data);
  if (state == nullptr || parameters == nullptr) {
    return;
  }
  guint32 code = 2;
  GVariant* results = nullptr;
  g_variant_get(parameters, "(u@a{sv})", &code, &results);
  state->response_code = code;
  if (results != nullptr) {
    gchar* uri = nullptr;
    if (g_variant_lookup(results, "uri", "s", &uri) && uri != nullptr) {
      state->uri = uri;
      g_free(uri);
    }
    g_variant_unref(results);
  }
  state->got_response = true;
  if (state->loop != nullptr) {
    g_main_loop_quit(state->loop);
  }
}

gboolean OnPortalTimeout(gpointer user_data) {
  auto* loop = static_cast<GMainLoop*>(user_data);
  if (loop != nullptr) {
    g_main_loop_quit(loop);
  }
  return G_SOURCE_REMOVE;
}

std::string MakeHandleToken() {
  return "keeva_shot_" + std::to_string(::getpid()) + "_" +
         std::to_string(g_portal_token_counter.fetch_add(1));
}

std::string NormalizeSenderName(const gchar* unique_name) {
  if (unique_name == nullptr) {
    return "";
  }
  std::string out(unique_name);
  if (!out.empty() && out.front() == ':') {
    out.erase(out.begin());
  }
  std::replace(out.begin(), out.end(), '.', '_');
  return out;
}

struct WindowVisibilityGuard {
  std::function<void()> restore;
  ~WindowVisibilityGuard() {
    if (restore) {
      restore();
    }
  }
};

}  // namespace

std::optional<std::pair<int, int>> ComputeBoundedDimensions(
    int width, int height, int64_t max_edge_px) {
  if (width <= 0 || height <= 0 || max_edge_px <= 0) {
    return std::nullopt;
  }
  const int max_dim = std::max(width, height);
  if (max_dim <= max_edge_px) {
    return std::make_pair(width, height);
  }
  const double scale = static_cast<double>(max_edge_px) / static_cast<double>(max_dim);
  return std::make_pair(
      std::max(1, static_cast<int>(std::lround(width * scale))),
      std::max(1, static_cast<int>(std::lround(height * scale))));
}

FileResult<std::vector<uint8_t>> EncodeBoundedGrayscalePng(
    const uint8_t* rgba_or_rgb_pixels,
    int width,
    int height,
    int stride_bytes,
    bool has_alpha,
    int64_t max_edge_px,
    int64_t max_bytes) {
  return EncodeBoundedPng(
      rgba_or_rgb_pixels, width, height, stride_bytes, has_alpha, true, max_edge_px, max_bytes);
}

FileResult<std::vector<uint8_t>> CaptureScreenImagePortal(
    bool exclude_self,
    int64_t max_edge_px,
    int64_t max_bytes,
    std::function<void()> hide_windows,
    std::function<void()> restore_windows) {
  if (max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  GError* err = nullptr;
  GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
  if (err != nullptr) {
    g_error_free(err);
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }
  if (bus == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }

  WindowVisibilityGuard vis_guard{exclude_self ? std::move(restore_windows) : nullptr};
  if (exclude_self && hide_windows) {
    hide_windows();
  }

  const std::string token = MakeHandleToken();
  const std::string sender = NormalizeSenderName(g_dbus_connection_get_unique_name(bus));
  const std::string expected_path =
      "/org/freedesktop/portal/desktop/request/" + sender + "/" + token;

  GMainContext* ctx = g_main_context_new();
  g_main_context_push_thread_default(ctx);
  GMainLoop* loop = g_main_loop_new(ctx, FALSE);
  PortalResponseState state{loop, false, 2, ""};

  // Subscribe before issuing Screenshot so fast responses cannot race past the listener.
  const guint sub_id = g_dbus_connection_signal_subscribe(
      bus,
      "org.freedesktop.portal.Desktop",
      "org.freedesktop.portal.Request",
      "Response",
      expected_path.c_str(),
      nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE,
      OnPortalResponse,
      &state,
      nullptr);

  GVariantBuilder opts;
  g_variant_builder_init(&opts, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&opts, "{sv}", "handle_token", g_variant_new_string(token.c_str()));
  g_variant_builder_add(&opts, "{sv}", "interactive", g_variant_new_boolean(FALSE));

  GVariant* reply = g_dbus_connection_call_sync(
      bus,
      "org.freedesktop.portal.Desktop",
      "/org/freedesktop/portal/desktop",
      "org.freedesktop.portal.Screenshot",
      "Screenshot",
      g_variant_new("(sa{sv})", "", &opts),
      G_VARIANT_TYPE("(o)"),
      G_DBUS_CALL_FLAGS_NONE,
      5000,
      nullptr,
      &err);

  if (err != nullptr || reply == nullptr) {
    if (err != nullptr) {
      g_error_free(err);
    }
    if (reply != nullptr) {
      g_variant_unref(reply);
    }
    g_dbus_connection_signal_unsubscribe(bus, sub_id);
    g_main_loop_unref(loop);
    g_main_context_pop_thread_default(ctx);
    g_main_context_unref(ctx);
    g_object_unref(bus);
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }
  g_variant_unref(reply);

  GSource* timer = g_timeout_source_new_seconds(30);
  g_source_set_callback(timer, OnPortalTimeout, loop, nullptr);
  g_source_attach(timer, ctx);
  g_main_loop_run(loop);
  g_source_destroy(timer);
  g_source_unref(timer);

  g_dbus_connection_signal_unsubscribe(bus, sub_id);
  g_main_loop_unref(loop);
  g_main_context_pop_thread_default(ctx);
  g_main_context_unref(ctx);
  g_object_unref(bus);

  if (!state.got_response) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  if (state.response_code == 1) {
    return FileResult<std::vector<uint8_t>>::Err("cancelled");
  }
  if (state.response_code != 0) {
    return FileResult<std::vector<uint8_t>>::Err("permissionDenied");
  }
  if (state.uri.empty()) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }

  gchar* file_path = g_filename_from_uri(state.uri.c_str(), nullptr, &err);
  if (err != nullptr) {
    g_error_free(err);
  }
  if (file_path == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  std::string path(file_path);
  g_free(file_path);

  auto read_res = ReadBoundedFile(path, 64LL * 1024LL * 1024LL);
  ::unlink(path.c_str());
  if (!read_res.ok()) {
    return FileResult<std::vector<uint8_t>>{std::nullopt, read_res.error};
  }

  GdkPixbufLoader* loader = gdk_pixbuf_loader_new();
  if (loader == nullptr) {
    SecureWipe(read_res.value->bytes);
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  GError* img_err = nullptr;
  const gboolean wrote = gdk_pixbuf_loader_write(
      loader, read_res.value->bytes.data(), read_res.value->bytes.size(), &img_err);
  SecureWipe(read_res.value->bytes);
  if (img_err != nullptr) {
    g_error_free(img_err);
    img_err = nullptr;
  }
  const gboolean closed = gdk_pixbuf_loader_close(loader, &img_err);
  if (img_err != nullptr) {
    g_error_free(img_err);
  }
  if (wrote != TRUE || closed != TRUE) {
    g_object_unref(loader);
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  GdkPixbuf* pixbuf = gdk_pixbuf_loader_get_pixbuf(loader);
  if (pixbuf == nullptr) {
    g_object_unref(loader);
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const auto dims = ComputeBoundedDimensions(
      gdk_pixbuf_get_width(pixbuf), gdk_pixbuf_get_height(pixbuf), max_edge_px);
  if (!dims.has_value()) {
    g_object_unref(loader);
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  GdkPixbuf* working = pixbuf;
  bool unref_working = false;
  if (dims->first != gdk_pixbuf_get_width(pixbuf) ||
      dims->second != gdk_pixbuf_get_height(pixbuf)) {
    working = gdk_pixbuf_scale_simple(pixbuf, dims->first, dims->second, GDK_INTERP_BILINEAR);
    if (working == nullptr) {
      g_object_unref(loader);
      return FileResult<std::vector<uint8_t>>::Err("failed");
    }
    unref_working = true;
  }
  auto encoded = EncodeBoundedGrayscalePng(
      gdk_pixbuf_get_pixels(working),
      dims->first,
      dims->second,
      gdk_pixbuf_get_rowstride(working),
      gdk_pixbuf_get_has_alpha(working) == TRUE,
      max_edge_px,
      max_bytes);
  if (unref_working) {
    SecureWipeBytes(
        gdk_pixbuf_get_pixels(working),
        static_cast<size_t>(gdk_pixbuf_get_rowstride(working)) *
            static_cast<size_t>(dims->second));
    g_object_unref(working);
  }
  SecureWipeBytes(
      gdk_pixbuf_get_pixels(pixbuf),
      static_cast<size_t>(gdk_pixbuf_get_rowstride(pixbuf)) *
          static_cast<size_t>(gdk_pixbuf_get_height(pixbuf)));
  g_object_unref(loader);
  return encoded;
}

}  // namespace keeva::linux_host
