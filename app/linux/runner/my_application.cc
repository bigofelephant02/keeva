#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include <algorithm>
#include <cmath>
#include <memory>
#include <string>
#include <vector>

#include "file_store.h"
#include "flutter/generated_plugin_registrant.h"
#include "platform_channel.h"
#include "system_events.h"
#include "theme_sync.h"
#include "tray_icon.h"
#include "utils.h"
#include "web_auth.h"
#include "window_chrome.h"
#include "window_manager.h"

namespace {

using keeva::linux_host::BeginWindowMoveDrag;
using keeva::linux_host::ComputeGtkWindowChromeInsets;
using keeva::linux_host::ConfigureFramelessWindow;
using keeva::linux_host::ExtractCallbackUriFromArgs;
using keeva::linux_host::FilterOutCallbackUriArgs;
using keeva::linux_host::FirstDroppedRegularFile;
using keeva::linux_host::LinuxThemeSync;
using keeva::linux_host::PlatformChannel;
using keeva::linux_host::PlatformWindowHost;
using keeva::linux_host::RegisterChromeWindow;
using keeva::linux_host::SecureWipe;
using keeva::linux_host::SystemEventMonitor;
using keeva::linux_host::TrayIconController;
using keeva::linux_host::TrayItemPresentation;
using keeva::linux_host::UnregisterChromeWindow;
using keeva::linux_host::WebAuthController;
using keeva::linux_host::WebAuthOutcome;
using keeva::linux_host::WindowChromeInsets;
using keeva::linux_host::WindowManager;

class LinuxMainHost final : public PlatformWindowHost {
 public:
  explicit LinuxMainHost(MyApplication* app) : app_(app) {}

  GtkWindow* GetWindow() const override { return window_; }
  FlEngine* GetEngine() const override { return engine_; }

  void SetHandles(GtkWindow* window, FlEngine* engine, FlView* view) {
    window_ = window;
    engine_ = engine;
    view_ = view;
  }

  void SetChannel(PlatformChannel* channel) { channel_ = channel; }
  void SetWindowManager(WindowManager* manager) { manager_ = manager; }

  void ActivateMainWindow() override {
    if (window_ != nullptr) {
      gtk_window_deiconify(window_);
      gtk_widget_show(GTK_WIDGET(window_));
      gtk_window_present(window_);
    }
  }

  void HideMainWindow() override {
    CancelActiveWebAuth();
    if (window_ != nullptr) {
      gtk_widget_hide(GTK_WIDGET(window_));
    }
  }

  void HideAllWindowsForCapture() override {
    if (window_ != nullptr) {
      main_was_visible_ = gtk_widget_get_visible(GTK_WIDGET(window_)) == TRUE;
      if (main_was_visible_) {
        gtk_widget_hide(GTK_WIDGET(window_));
      }
    }
    if (manager_ != nullptr) {
      manager_->HideAllSecondaryWindows();
    }
    if (GdkDisplay* display = gdk_display_get_default()) {
      gdk_display_flush(display);
    }
  }

  WindowChromeInsets GetWindowChromeInsets() const override {
    return ComputeGtkWindowChromeInsets(window_, GTK_WIDGET(view_));
  }

  void StartWindowDrag() override {
    BeginWindowMoveDrag(window_);
  }

  void PerformTitlebarDoubleClick() override {
    PerformWindowControl("maximize");
  }

  bool PerformWindowControl(std::string_view action) override {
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
        manager_->BeginMainCloseCoordination("window");
      }
      return true;
    }
    return false;
  }

  void RestoreWindowsAfterCapture() override {
    if (main_was_visible_ && window_ != nullptr) {
      gtk_widget_show(GTK_WIDGET(window_));
      gtk_window_present(window_);
    }
    main_was_visible_ = false;
    if (manager_ != nullptr) {
      manager_->RestoreAllSecondaryWindows();
    }
  }

  void ApplyWindowPresentation(
      const std::optional<std::string>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb) override {
    if (window_ != nullptr && title.has_value()) {
      gtk_window_set_title(window_, title->c_str());
    }
    if (window_ != nullptr && min_width.has_value() && min_height.has_value()) {
      GdkGeometry geom{};
      geom.min_width = std::max(1, static_cast<int>(std::lround(*min_width)));
      geom.min_height = std::max(1, static_cast<int>(std::lround(*min_height)));
      gtk_window_set_geometry_hints(window_, nullptr, &geom, GDK_HINT_MIN_SIZE);
    }
    if (view_ != nullptr && background_argb.has_value()) {
      constexpr GdkRGBA kTransparent{0.0, 0.0, 0.0, 0.0};
      fl_view_set_background_color(view_, &kTransparent);
    }
  }

  void CompleteApprovedClose() override {
    closing_approved_ = true;
    g_application_quit(G_APPLICATION(app_));
  }

  bool SetStatusItem(std::optional<TrayItemPresentation> presentation) override {
    return tray_.SetPresentation(std::move(presentation));
  }

  void AttachTrayAndTimers() {
    tray_.Attach(
        [this](const std::string& reference) {
          if (channel_ != nullptr) {
            channel_->EmitMenuSelected(reference);
          }
        },
        [this]() { return channel_ == nullptr || channel_->IsUiBlockedForTray(); });
    web_auth_.AttachTimers(
        [this](uint32_t timeout_ms) {
          StopWebAuthTimer();
          web_auth_timer_ = g_timeout_add(timeout_ms, OnWebAuthTimeout, this);
        },
        [this]() { StopWebAuthTimer(); });
  }

  void StartWebAuth(
      std::string_view auth_url,
      std::string_view callback_scheme,
      std::function<void(WebAuthOutcome)> completion) override {
    web_auth_.Start(auth_url, callback_scheme, std::move(completion));
  }

  void CancelActiveWebAuth() override {
    web_auth_.CancelActive();
    StopWebAuthTimer();
  }

  bool HandleWebAuthCallback(std::string uri) {
    return web_auth_.HandleCallbackUri(std::move(uri));
  }

  WindowManager* GetWindowManager() const override { return manager_; }

  bool closing_approved() const { return closing_approved_; }

  void Shutdown() {
    StopWebAuthTimer();
    web_auth_.CancelActive();
    tray_.Remove();
  }

 private:
  static gboolean OnWebAuthTimeout(gpointer user_data) {
    auto* self = static_cast<LinuxMainHost*>(user_data);
    if (self != nullptr) {
      self->web_auth_timer_ = 0;
      self->web_auth_.OnTimeout();
    }
    return G_SOURCE_REMOVE;
  }

  void StopWebAuthTimer() {
    if (web_auth_timer_ != 0) {
      g_source_remove(web_auth_timer_);
      web_auth_timer_ = 0;
    }
  }

  MyApplication* app_ = nullptr;
  GtkWindow* window_ = nullptr;
  FlEngine* engine_ = nullptr;
  FlView* view_ = nullptr;
  PlatformChannel* channel_ = nullptr;
  WindowManager* manager_ = nullptr;
  TrayIconController tray_;
  WebAuthController web_auth_;
  guint web_auth_timer_ = 0;
  bool main_was_visible_ = false;
  bool closing_approved_ = false;
};

}  // namespace

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  LinuxMainHost* host;
  WindowManager* window_manager;
  PlatformChannel* platform_channel;
  SystemEventMonitor* system_events;
  LinuxThemeSync* theme_sync;
  GtkWindow* main_window;
  WindowChromeInsets last_main_insets;
  gboolean has_last_main_insets;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static gboolean on_main_delete_event(GtkWidget*, GdkEvent*, gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  if (self->host != nullptr && self->host->closing_approved()) {
    return FALSE;
  }
  if (self->window_manager != nullptr) {
    self->window_manager->BeginMainCloseCoordination("window");
  }
  return TRUE;
}

static void on_main_active_changed(GObject* obj, GParamSpec*, gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  if (self->platform_channel == nullptr) {
    return;
  }
  const gboolean active = gtk_window_is_active(GTK_WINDOW(obj));
  if (active && !gtk_widget_get_visible(GTK_WIDGET(obj))) {
    return;
  }
  self->platform_channel->EmitSystemEvent(active ? "appActivated" : "appDeactivated");
}

static void emit_main_insets_if_changed(MyApplication* self) {
  if (self == nullptr || self->platform_channel == nullptr || self->main_window == nullptr) {
    return;
  }
  const WindowChromeInsets next = self->host != nullptr
      ? self->host->GetWindowChromeInsets()
      : ComputeGtkWindowChromeInsets(self->main_window);
  if (!self->has_last_main_insets || !(self->last_main_insets == next)) {
    self->last_main_insets = next;
    self->has_last_main_insets = TRUE;
    self->platform_channel->EmitWindowInsetsChanged("main", next);
  }
}

static gboolean on_main_window_state_event(
    GtkWidget*, GdkEventWindowState* event, gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  if (event != nullptr && (event->changed_mask & GDK_WINDOW_STATE_MAXIMIZED) != 0) {
    emit_main_insets_if_changed(self);
  }
  return FALSE;
}

static void on_main_view_size_allocate(GtkWidget*, GtkAllocation*, gpointer user_data) {
  emit_main_insets_if_changed(MY_APPLICATION(user_data));
}

static void on_drag_data_received(
    GtkWidget*,
    GdkDragContext* context,
    gint,
    gint,
    GtkSelectionData* selection_data,
    guint,
    guint time,
    gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  gchar** uris = gtk_selection_data_get_uris(selection_data);
  bool accepted = false;
  if (uris != nullptr) {
    std::vector<std::string> paths;
    for (gchar** it = uris; *it != nullptr; ++it) {
      gchar* filename = g_filename_from_uri(*it, nullptr, nullptr);
      if (filename != nullptr) {
        paths.emplace_back(filename);
        g_free(filename);
      }
    }
    g_strfreev(uris);
    if (auto dropped = FirstDroppedRegularFile(paths)) {
      if (self->platform_channel != nullptr) {
        self->platform_channel->ReceiveFileDrop(std::move(*dropped));
        accepted = true;
      }
    }
  }
  gtk_drag_finish(context, accepted ? TRUE : FALSE, FALSE, time);
}

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->main_window != nullptr) {
    self->host->ActivateMainWindow();
    return;
  }

  GtkWindow* window = GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_title(window, "Keeva");
  gtk_window_set_default_size(window, 1120, 760);
  ConfigureFramelessWindow(window);
  gtk_window_set_icon_name(window, "tech.taicheng.keeva");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);
  fl_dart_project_set_enable_impeller(project, FALSE);

  FlView* view = fl_view_new(project);
  constexpr GdkRGBA kTransparent{0.0, 0.0, 0.0, 0.0};
  fl_view_set_background_color(view, &kTransparent);
  FlEngine* engine = fl_view_get_engine(view);
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  self->host = new LinuxMainHost(self);
  self->window_manager = new WindowManager();
  self->platform_channel = new PlatformChannel(fl_engine_get_binary_messenger(engine), self->host);
  self->host->SetHandles(window, engine, view);
  self->host->SetChannel(self->platform_channel);
  self->host->SetWindowManager(self->window_manager);
  self->host->AttachTrayAndTimers();
  self->window_manager->SetMainHost(self->host, self->platform_channel);

  self->system_events = new SystemEventMonitor();
  self->system_events->Start([self](std::string_view event_name) {
    if (self->platform_channel != nullptr) {
      self->platform_channel->EmitSystemEvent(event_name);
    }
  });

  GtkTargetEntry drop_targets[] = {{const_cast<gchar*>("text/uri-list"), 0, 0}};
  gtk_drag_dest_set(GTK_WIDGET(window), GTK_DEST_DEFAULT_ALL, drop_targets, 1, GDK_ACTION_COPY);
  g_signal_connect(window, "drag-data-received", G_CALLBACK(on_drag_data_received), self);
  g_signal_connect(window, "delete-event", G_CALLBACK(on_main_delete_event), self);
  g_signal_connect(window, "notify::is-active", G_CALLBACK(on_main_active_changed), self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_main_window_state_event), self);
  g_signal_connect(GTK_WIDGET(view), "size-allocate", G_CALLBACK(on_main_view_size_allocate), self);
  RegisterChromeWindow(window, GTK_WIDGET(view));

  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show(GTK_WIDGET(window));
  gtk_widget_grab_focus(GTK_WIDGET(view));

  self->last_main_insets = ComputeGtkWindowChromeInsets(window, GTK_WIDGET(view));
  self->has_last_main_insets = TRUE;
  self->theme_sync = new LinuxThemeSync();
  self->theme_sync->Start(fl_engine_get_binary_messenger(engine), view);

  self->main_window = window;
}

static gint my_application_command_line(
    GApplication* application, GApplicationCommandLine* command_line) {
  MyApplication* self = MY_APPLICATION(application);
  gint argc = 0;
  gchar** argv = g_application_command_line_get_arguments(command_line, &argc);
  std::vector<std::string> raw_args;
  if (argv != nullptr) {
    for (gint i = 1; i < argc; ++i) {
      if (argv[i] != nullptr) {
        raw_args.emplace_back(argv[i]);
      }
    }
    g_strfreev(argv);
  }

  auto callback_uri = ExtractCallbackUriFromArgs(raw_args);
  auto filtered = FilterOutCallbackUriArgs(raw_args);
  for (auto& arg : raw_args) {
    SecureWipe(arg);
  }
  raw_args.clear();

  if (self->main_window != nullptr) {
    if (callback_uri.has_value()) {
      self->host->HandleWebAuthCallback(std::move(*callback_uri));
    }
    self->host->ActivateMainWindow();
    return 0;
  }

  if (callback_uri.has_value()) {
    SecureWipe(*callback_uri);
  }
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  self->dart_entrypoint_arguments = g_new0(char*, filtered.size() + 1);
  for (size_t i = 0; i < filtered.size(); ++i) {
    self->dart_entrypoint_arguments[i] = g_strdup(filtered[i].c_str());
  }
  g_application_activate(application);
  return 0;
}

static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->theme_sync != nullptr) {
    self->theme_sync->Stop();
    delete self->theme_sync;
    self->theme_sync = nullptr;
  }
  if (self->main_window != nullptr) {
    UnregisterChromeWindow(self->main_window);
  }
  if (self->system_events != nullptr) {
    self->system_events->Stop();
    delete self->system_events;
    self->system_events = nullptr;
  }
  if (self->host != nullptr) {
    self->host->Shutdown();
  }
  if (self->window_manager != nullptr) {
    self->window_manager->OnMainWindowDestroyed();
  }
  if (self->platform_channel != nullptr) {
    self->platform_channel->Shutdown();
    delete self->platform_channel;
    self->platform_channel = nullptr;
  }
  delete self->window_manager;
  self->window_manager = nullptr;
  delete self->host;
  self->host = nullptr;
  self->main_window = nullptr;
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication*) {}

MyApplication* my_application_new() {
  return MY_APPLICATION(g_object_new(
      my_application_get_type(),
      "application-id", "tech.taicheng.keeva",
      "flags", G_APPLICATION_HANDLES_COMMAND_LINE,
      nullptr));
}
