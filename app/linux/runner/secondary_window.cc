#include "secondary_window.h"

#include <algorithm>
#include <cmath>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "window_chrome.h"
#include "window_manager.h"

namespace keeva::linux_host {

namespace {

int ClampPx(double value) {
  return std::max(1, static_cast<int>(std::lround(value)));
}

void ApplyTransparentBg(FlView* view) {
  if (view == nullptr) {
    return;
  }
  constexpr GdkRGBA kTransparent{0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(view, &kTransparent);
}

}  // namespace

SecondaryFlutterWindow::SecondaryFlutterWindow(
    std::string window_id,
    WindowManager* manager,
    PlatformWindowHost* main_host,
    PlatformChannel::UiAttachedCallback on_ui_attached)
    : window_id_(std::move(window_id)),
      manager_(manager),
      main_host_(main_host),
      on_ui_attached_(std::move(on_ui_attached)) {}

SecondaryFlutterWindow::~SecondaryFlutterWindow() {
  Destroy();
}

bool SecondaryFlutterWindow::Create(
    const std::optional<std::string>& title,
    double width,
    double height,
    std::optional<double> min_width,
    std::optional<double> min_height,
    std::optional<uint32_t> background_argb) {
  if (window_ != nullptr) {
    return false;
  }
  GtkWidget* widget = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  if (widget == nullptr) {
    return false;
  }
  window_ = GTK_WINDOW(widget);
  gtk_window_set_default_size(window_, ClampPx(width), ClampPx(height));
  ConfigureFramelessWindow(window_);
  gtk_window_set_icon_name(window_, "tech.taicheng.keeva");
  if (title.has_value()) {
    gtk_window_set_title(window_, title->c_str());
  }
  if (min_width.has_value() && min_height.has_value()) {
    GdkGeometry geom{};
    geom.min_width = ClampPx(*min_width);
    geom.min_height = ClampPx(*min_height);
    gtk_window_set_geometry_hints(window_, nullptr, &geom, GDK_HINT_MIN_SIZE);
  }

  // Flutter Linux GTK has no fl_dart_project_set_dart_entrypoint API; pass the
  // requested entrypoint via dart_entrypoint_arguments for main(List<String> args).
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  char* entrypoint_args[] = {const_cast<char*>("--entrypoint=settingsMain"), nullptr};
  fl_dart_project_set_dart_entrypoint_arguments(project, entrypoint_args);
  fl_dart_project_set_enable_impeller(project, FALSE);

  view_ = fl_view_new(project);
  if (view_ == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(window_));
    window_ = nullptr;
    return false;
  }
  (void)background_argb;
  ApplyTransparentBg(view_);
  engine_ = fl_view_get_engine(view_);
  fl_register_plugins(FL_PLUGIN_REGISTRY(view_));

  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine_);
  channel_ = std::make_unique<PlatformChannel>(
      messenger, main_host_, window_id_, on_ui_attached_);
  theme_sync_ = std::make_unique<LinuxThemeSync>();
  theme_sync_->Start(messenger, view_);

  gtk_widget_show(GTK_WIDGET(view_));
  gtk_container_add(GTK_CONTAINER(window_), GTK_WIDGET(view_));
  view_id_ = fl_view_get_id(view_);
  RegisterChromeWindow(window_, GTK_WIDGET(view_));

  g_signal_connect(window_, "delete-event", G_CALLBACK(OnDeleteEvent), this);
  g_signal_connect(window_, "window-state-event", G_CALLBACK(OnWindowStateEvent), this);
  g_signal_connect(GTK_WIDGET(view_), "size-allocate", G_CALLBACK(OnSizeAllocate), this);
  g_signal_connect(window_, "destroy", G_CALLBACK(OnDestroy), this);
  last_insets_ = ComputeChromeInsets();
  ShowIfAllowed();
  return view_id_ >= 0;
}

void SecondaryFlutterWindow::ApplyPresentation(
    const std::optional<std::string>& title,
    std::optional<double> min_width,
    std::optional<double> min_height,
    std::optional<uint32_t> background_argb) {
  if (window_ == nullptr) {
    return;
  }
  if (title.has_value()) {
    gtk_window_set_title(window_, title->c_str());
  }
  if (min_width.has_value() && min_height.has_value()) {
    GdkGeometry geom{};
    geom.min_width = ClampPx(*min_width);
    geom.min_height = ClampPx(*min_height);
    gtk_window_set_geometry_hints(window_, nullptr, &geom, GDK_HINT_MIN_SIZE);
  }
  if (background_argb.has_value()) {
    ApplyTransparentBg(view_);
  }
}

WindowChromeInsets SecondaryFlutterWindow::ComputeChromeInsets() const {
  return ComputeGtkWindowChromeInsets(window_, GTK_WIDGET(view_));
}

void SecondaryFlutterWindow::StartWindowDrag() {
  BeginWindowMoveDrag(window_);
}

bool SecondaryFlutterWindow::PerformWindowControl(std::string_view action) {
  if (window_ == nullptr) {
    return false;
  }
  if (action == "minimize") {
    gtk_window_iconify(window_);
    return true;
  }
  if (action == "maximize") {
    if (gtk_window_is_maximized(window_) == TRUE) {
      gtk_window_unmaximize(window_);
    } else {
      gtk_window_maximize(window_);
    }
    return true;
  }
  if (action == "close") {
    if (manager_ != nullptr) {
      manager_->RequestSecondaryClose(window_id_);
    }
    return true;
  }
  return false;
}

void SecondaryFlutterWindow::PerformTitlebarDoubleClick() {
  PerformWindowControl("maximize");
}

bool SecondaryFlutterWindow::is_visible() const {
  return window_ != nullptr && gtk_widget_get_visible(GTK_WIDGET(window_)) == TRUE;
}

bool SecondaryFlutterWindow::is_minimized() const {
  if (window_ == nullptr) return false;
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
  if (gdk_win == nullptr) return false;
  return (gdk_window_get_state(gdk_win) & GDK_WINDOW_STATE_ICONIFIED) != 0;
}

void SecondaryFlutterWindow::ShowIfAllowed() {
  if (!suppress_show_ && !closing_approved_ && window_ != nullptr) {
    gtk_widget_show(GTK_WIDGET(window_));
    gtk_window_present(window_);
  }
}

void SecondaryFlutterWindow::Activate() {
  if (window_ != nullptr) {
    gtk_window_deiconify(window_);
    gtk_widget_show(GTK_WIDGET(window_));
    gtk_window_present(window_);
  }
}

void SecondaryFlutterWindow::Hide() {
  if (window_ != nullptr) {
    gtk_widget_hide(GTK_WIDGET(window_));
  }
}

void SecondaryFlutterWindow::CompleteApprovedClose() {
  closing_approved_ = true;
  suppress_show_ = true;
  Destroy();
}

void SecondaryFlutterWindow::Destroy() {
  suppress_show_ = true;
  if (theme_sync_) {
    theme_sync_->Stop();
    theme_sync_.reset();
  }
  if (channel_) {
    channel_->Shutdown();
    channel_.reset();
  }
  if (window_ != nullptr) {
    GtkWindow* to_destroy = window_;
    window_ = nullptr;
    view_ = nullptr;
    engine_ = nullptr;
    UnregisterChromeWindow(to_destroy);
    g_signal_handlers_disconnect_by_data(to_destroy, this);
    gtk_widget_destroy(GTK_WIDGET(to_destroy));
    if (manager_ != nullptr) {
      manager_->OnSecondaryWindowDestroyed(window_id_, this);
    }
  }
}

gboolean SecondaryFlutterWindow::OnDeleteEvent(GtkWidget*, GdkEvent*, gpointer user_data) {
  auto* self = static_cast<SecondaryFlutterWindow*>(user_data);
  if (self == nullptr || self->closing_approved_) {
    return FALSE;
  }
  if (self->manager_ != nullptr) {
    self->manager_->RequestSecondaryClose(self->window_id_);
  }
  return TRUE;
}

gboolean SecondaryFlutterWindow::OnWindowStateEvent(
    GtkWidget*, GdkEventWindowState* event, gpointer user_data) {
  auto* self = static_cast<SecondaryFlutterWindow*>(user_data);
  if (self != nullptr && self->manager_ != nullptr && event != nullptr &&
      (event->changed_mask & GDK_WINDOW_STATE_MAXIMIZED) != 0) {
    const WindowChromeInsets next = self->ComputeChromeInsets();
    if (!self->last_insets_.has_value() || !(*self->last_insets_ == next)) {
      self->last_insets_ = next;
      self->manager_->NotifySecondaryInsetsChanged(self->window_id_);
    }
  }
  return FALSE;
}

void SecondaryFlutterWindow::OnSizeAllocate(GtkWidget*, GtkAllocation*, gpointer user_data) {
  auto* self = static_cast<SecondaryFlutterWindow*>(user_data);
  if (self == nullptr || self->manager_ == nullptr || self->window_ == nullptr) {
    return;
  }
  const WindowChromeInsets next = self->ComputeChromeInsets();
  if (!self->last_insets_.has_value() || !(*self->last_insets_ == next)) {
    self->last_insets_ = next;
    self->manager_->NotifySecondaryInsetsChanged(self->window_id_);
  }
}

void SecondaryFlutterWindow::OnDestroy(GtkWidget*, gpointer user_data) {
  auto* self = static_cast<SecondaryFlutterWindow*>(user_data);
  if (self == nullptr) {
    return;
  }
  if (self->theme_sync_) {
    self->theme_sync_->Stop();
    self->theme_sync_.reset();
  }
  if (self->channel_) {
    self->channel_->Shutdown();
    self->channel_.reset();
  }
  if (self->window_ != nullptr) {
    UnregisterChromeWindow(self->window_);
    self->window_ = nullptr;
    self->view_ = nullptr;
    self->engine_ = nullptr;
  }
  if (self->manager_ != nullptr) {
    self->manager_->OnSecondaryWindowDestroyed(self->window_id_, self);
  }
}

}  // namespace keeva::linux_host
