#include "window_chrome.h"

#include <cmath>
#include <unordered_map>
#include <utility>

namespace keeva::linux_host {

namespace {

struct LastPressState {
  bool valid = false;
  guint button = 1;
  double x_root = 0.0;
  double y_root = 0.0;
  guint32 time = GDK_CURRENT_TIME;
};

struct ChromeWindowState {
  GtkWidget* content_view = nullptr;
  LastPressState last_press;
  const char* last_cursor = nullptr;
};

std::unordered_map<GtkWindow*, ChromeWindowState> g_chrome_windows;
bool g_event_hook_installed = false;

GdkWindowEdge ToGdkEdge(ResizeEdge edge) {
  switch (edge) {
    case ResizeEdge::kNorthWest:
      return GDK_WINDOW_EDGE_NORTH_WEST;
    case ResizeEdge::kNorth:
      return GDK_WINDOW_EDGE_NORTH;
    case ResizeEdge::kNorthEast:
      return GDK_WINDOW_EDGE_NORTH_EAST;
    case ResizeEdge::kWest:
      return GDK_WINDOW_EDGE_WEST;
    case ResizeEdge::kEast:
      return GDK_WINDOW_EDGE_EAST;
    case ResizeEdge::kSouthWest:
      return GDK_WINDOW_EDGE_SOUTH_WEST;
    case ResizeEdge::kSouth:
      return GDK_WINDOW_EDGE_SOUTH;
    case ResizeEdge::kSouthEast:
      return GDK_WINDOW_EDGE_SOUTH_EAST;
  }
  return GDK_WINDOW_EDGE_SOUTH_EAST;
}

const char* CursorNameForEdge(ResizeEdge edge) {
  switch (edge) {
    case ResizeEdge::kNorthWest:
      return "nw-resize";
    case ResizeEdge::kNorth:
      return "n-resize";
    case ResizeEdge::kNorthEast:
      return "ne-resize";
    case ResizeEdge::kWest:
      return "w-resize";
    case ResizeEdge::kEast:
      return "e-resize";
    case ResizeEdge::kSouthWest:
      return "sw-resize";
    case ResizeEdge::kSouth:
      return "s-resize";
    case ResizeEdge::kSouthEast:
      return "se-resize";
  }
  return nullptr;
}

std::pair<GtkWindow*, ChromeWindowState*> FindRegisteredToplevel(GdkWindow* event_win) {
  if (event_win == nullptr || g_chrome_windows.empty()) {
    return {nullptr, nullptr};
  }
  GdkWindow* top_gdk = gdk_window_get_toplevel(event_win);
  if (top_gdk == nullptr) {
    return {nullptr, nullptr};
  }
  for (auto& [window, state] : g_chrome_windows) {
    if (window != nullptr && gtk_widget_get_window(GTK_WIDGET(window)) == top_gdk) {
      return {window, &state};
    }
  }
  return {nullptr, nullptr};
}

bool HasCsdMargins(const ChromeWindowState* state) {
  if (state == nullptr || state->content_view == nullptr) {
    return false;
  }
  GtkAllocation alloc{};
  gtk_widget_get_allocation(state->content_view, &alloc);
  return alloc.x > 0 || alloc.y > 0;
}

bool ComputeToplevelCoords(
    GtkWindow* toplevel, GdkWindow* event_win, double ex, double ey, double* out_x, double* out_y) {
  if (toplevel == nullptr || event_win == nullptr) {
    return false;
  }
  GdkWindow* top_gdk = gtk_widget_get_window(GTK_WIDGET(toplevel));
  if (top_gdk == nullptr) {
    return false;
  }
  double x = ex;
  double y = ey;
  GdkWindow* cur = event_win;
  while (cur != nullptr && cur != top_gdk) {
    gint px = 0;
    gint py = 0;
    gdk_window_get_position(cur, &px, &py);
    x += static_cast<double>(px);
    y += static_cast<double>(py);
    cur = gdk_window_get_parent(cur);
  }
  if (cur != top_gdk) {
    return false;
  }
  *out_x = x;
  *out_y = y;
  return true;
}

void GetContentLogicalSize(
    GtkWindow* window, GtkWidget* content_view, double* out_w, double* out_h) {
  if (content_view != nullptr) {
    const gint cw = gtk_widget_get_allocated_width(content_view);
    const gint ch = gtk_widget_get_allocated_height(content_view);
    if (cw > 1 && ch > 1) {
      *out_w = static_cast<double>(cw);
      *out_h = static_cast<double>(ch);
      return;
    }
  }
  gint w = 0;
  gint h = 0;
  gtk_window_get_size(window, &w, &h);
  *out_w = static_cast<double>(w > 0 ? w : 0);
  *out_h = static_cast<double>(h > 0 ? h : 0);
}

void UpdateResizeCursor(GtkWindow* window, ChromeWindowState* state, const char* cursor_name) {
  if (state->last_cursor == cursor_name) {
    return;
  }
  state->last_cursor = cursor_name;
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window));
  if (gdk_win == nullptr) {
    return;
  }
  if (cursor_name == nullptr) {
    gdk_window_set_cursor(gdk_win, nullptr);
    return;
  }
  GdkDisplay* display = gdk_window_get_display(gdk_win);
  if (display == nullptr) {
    return;
  }
  g_autoptr(GdkCursor) cursor = gdk_cursor_new_from_name(display, cursor_name);
  gdk_window_set_cursor(gdk_win, cursor);
}

void OnGdkEvent(GdkEvent* event, gpointer) {
  if (event == nullptr) {
    return;
  }

  if (event->type == GDK_BUTTON_PRESS) {
    auto* btn = reinterpret_cast<GdkEventButton*>(event);
    auto [window, state] = FindRegisteredToplevel(btn->window);
    if (window != nullptr && state != nullptr && btn->button == 1) {
      const bool native_csd = HasCsdMargins(state);
      if (!native_csd) {
        double lx = 0.0;
        double ly = 0.0;
        double win_w = 0.0;
        double win_h = 0.0;
        if (ComputeToplevelCoords(window, btn->window, btn->x, btn->y, &lx, &ly)) {
          GetContentLogicalSize(window, state->content_view, &win_w, &win_h);
          const bool maximized = gtk_window_is_maximized(window) == TRUE;
          const auto insets = ComputeImmersiveInsets(win_w, maximized);
          if (auto edge = HitTestResizeEdge(lx, ly, win_w, win_h, maximized, insets)) {
            state->last_press.valid = false;
            gtk_window_begin_resize_drag(
                window,
                ToGdkEdge(*edge),
                static_cast<gint>(btn->button),
                static_cast<gint>(std::lround(btn->x_root)),
                static_cast<gint>(std::lround(btn->y_root)),
                btn->time);
            return;
          }
        }
      }
      state->last_press.valid = true;
      state->last_press.button = btn->button;
      state->last_press.x_root = btn->x_root;
      state->last_press.y_root = btn->y_root;
      state->last_press.time = btn->time;
    }
  } else if (event->type == GDK_MOTION_NOTIFY) {
    auto* motion = reinterpret_cast<GdkEventMotion*>(event);
    auto [window, state] = FindRegisteredToplevel(motion->window);
    if (window != nullptr && state != nullptr) {
      if (HasCsdMargins(state)) {
        UpdateResizeCursor(window, state, nullptr);
      } else {
        double lx = 0.0;
        double ly = 0.0;
        double win_w = 0.0;
        double win_h = 0.0;
        const char* next_cursor = nullptr;
        if (ComputeToplevelCoords(window, motion->window, motion->x, motion->y, &lx, &ly)) {
          GetContentLogicalSize(window, state->content_view, &win_w, &win_h);
          const bool maximized = gtk_window_is_maximized(window) == TRUE;
          const auto insets = ComputeImmersiveInsets(win_w, maximized);
          if (auto edge = HitTestResizeEdge(lx, ly, win_w, win_h, maximized, insets)) {
            next_cursor = CursorNameForEdge(*edge);
          }
        }
        UpdateResizeCursor(window, state, next_cursor);
      }
    }
  } else if (event->type == GDK_LEAVE_NOTIFY) {
    auto* crossing = reinterpret_cast<GdkEventCrossing*>(event);
    auto [window, state] = FindRegisteredToplevel(crossing->window);
    if (window != nullptr && state != nullptr &&
        crossing->window == gtk_widget_get_window(GTK_WIDGET(window))) {
      UpdateResizeCursor(window, state, nullptr);
    }
  }

  gtk_main_do_event(event);
}

void EnsureCsdCssInstalled(GdkScreen* screen) {
  if (screen == nullptr) {
    return;
  }
  static constexpr const char* kCssInstalledKey = "keeva-csd-css-installed";
  if (g_object_get_data(G_OBJECT(screen), kCssInstalledKey) != nullptr) {
    return;
  }
  static constexpr const char* kCsdCss = R"css(
window.keeva-csd,
window.keeva-csd.background,
window.keeva-csd:backdrop,
window.keeva-csd.background:backdrop {
  border-radius: 16px;
  border: none;
  outline: none;
  padding: 0;
  background-color: transparent;
  background-image: none;
}
window.keeva-csd decoration {
  border-radius: 16px;
  border: none;
  outline: none;
  padding: 0;
  background-color: transparent;
  background-image: none;
  box-shadow: 0 18px 42px rgba(0, 0, 0, 0.24), 0 4px 12px rgba(0, 0, 0, 0.10);
  margin: 12px;
}
window.keeva-csd:backdrop decoration {
  box-shadow: 0 10px 24px rgba(0, 0, 0, 0.12), 0 2px 6px rgba(0, 0, 0, 0.06);
}
window.keeva-csd.maximized,
window.keeva-csd.fullscreen,
window.keeva-csd.tiled,
window.keeva-csd.maximized decoration,
window.keeva-csd.fullscreen decoration,
window.keeva-csd.tiled decoration {
  border-radius: 0;
  box-shadow: none;
  margin: 0;
}
)css";
  g_autoptr(GtkCssProvider) provider = gtk_css_provider_new();
  gtk_css_provider_load_from_data(provider, kCsdCss, -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      screen, GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_set_data(G_OBJECT(screen), kCssInstalledKey, GINT_TO_POINTER(1));
}

void EnsureEventHookInstalled() {
  if (!g_event_hook_installed) {
    gdk_event_handler_set(OnGdkEvent, nullptr, nullptr);
    g_event_hook_installed = true;
  }
}

}  // namespace

void ConfigureFramelessWindow(GtkWindow* window) {
  if (window == nullptr) {
    return;
  }
  GdkScreen* screen = gtk_window_get_screen(window);
  if (screen != nullptr) {
    if (GdkVisual* visual = gdk_screen_get_rgba_visual(screen)) {
      gtk_widget_set_visual(GTK_WIDGET(window), visual);
    }
  }
  EnsureCsdCssInstalled(screen);
  gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(window)), "keeva-csd");
  gtk_window_set_resizable(window, TRUE);
  // Keep decorated=TRUE and set a hidden 0x0 titlebar so KWin/Wayland
  // negotiates client-side decoration (mode 1) instead of forcing SSD.
  GtkWidget* titlebar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_widget_set_size_request(titlebar, 0, 0);
  gtk_window_set_titlebar(window, titlebar);
  gtk_widget_hide(titlebar);
}

WindowChromeInsets ComputeGtkWindowChromeInsets(GtkWindow* window, GtkWidget* content_view) {
  if (window == nullptr) {
    return ComputeImmersiveInsets(0.0, false);
  }
  double w = 0.0;
  double h = 0.0;
  GetContentLogicalSize(window, content_view, &w, &h);
  const bool maximized = gtk_window_is_maximized(window) == TRUE;
  return ComputeImmersiveInsets(w, maximized);
}

void RegisterChromeWindow(GtkWindow* window, GtkWidget* content_view) {
  if (window == nullptr) {
    return;
  }
  EnsureEventHookInstalled();
  ChromeWindowState state;
  state.content_view = content_view;
  g_chrome_windows[window] = state;
}

void UnregisterChromeWindow(GtkWindow* window) {
  if (window == nullptr) {
    return;
  }
  g_chrome_windows.erase(window);
}

void BeginWindowMoveDrag(GtkWindow* window) {
  if (window == nullptr) {
    return;
  }
  auto it = g_chrome_windows.find(window);
  if (it == g_chrome_windows.end() || !it->second.last_press.valid) {
    return;
  }
  const LastPressState press = it->second.last_press;
  it->second.last_press.valid = false;
  if (gtk_window_is_maximized(window) == TRUE) {
    return;
  }
  gtk_window_begin_move_drag(
      window,
      static_cast<gint>(press.button),
      static_cast<gint>(std::lround(press.x_root)),
      static_cast<gint>(std::lround(press.y_root)),
      press.time);
}

}  // namespace keeva::linux_host
