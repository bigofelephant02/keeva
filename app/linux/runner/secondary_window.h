#ifndef RUNNER_SECONDARY_WINDOW_H_
#define RUNNER_SECONDARY_WINDOW_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>

#include "platform_channel.h"
#include "theme_sync.h"

namespace keeva::linux_host {

class WindowManager;

class SecondaryFlutterWindow {
 public:
  SecondaryFlutterWindow(
      std::string window_id,
      WindowManager* manager,
      PlatformWindowHost* main_host,
      PlatformChannel::UiAttachedCallback on_ui_attached);
  ~SecondaryFlutterWindow();

  SecondaryFlutterWindow(const SecondaryFlutterWindow&) = delete;
  SecondaryFlutterWindow& operator=(const SecondaryFlutterWindow&) = delete;

  bool Create(
      const std::optional<std::string>& title,
      double width,
      double height,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb);

  void ApplyPresentation(
      const std::optional<std::string>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb);

  WindowChromeInsets ComputeChromeInsets() const;
  void StartWindowDrag();
  bool PerformWindowControl(std::string_view action);
  void PerformTitlebarDoubleClick();
  GtkWindow* window() const { return window_; }
  FlEngine* engine() const { return engine_; }
  PlatformChannel* channel() const { return channel_.get(); }
  int64_t view_id() const { return view_id_; }
  bool is_visible() const;
  bool is_minimized() const;
  void ShowIfAllowed();
  void Activate();
  void Hide();
  void CompleteApprovedClose();
  void Destroy();

 private:
  static gboolean OnDeleteEvent(GtkWidget* widget, GdkEvent* event, gpointer user_data);
  static gboolean OnWindowStateEvent(
      GtkWidget* widget, GdkEventWindowState* event, gpointer user_data);
  static void OnSizeAllocate(
      GtkWidget* widget, GtkAllocation* allocation, gpointer user_data);
  static void OnDestroy(GtkWidget* widget, gpointer user_data);

  std::string window_id_;
  WindowManager* manager_ = nullptr;
  PlatformWindowHost* main_host_ = nullptr;
  PlatformChannel::UiAttachedCallback on_ui_attached_;
  GtkWindow* window_ = nullptr;
  FlView* view_ = nullptr;
  FlEngine* engine_ = nullptr;
  std::unique_ptr<PlatformChannel> channel_;
  std::unique_ptr<LinuxThemeSync> theme_sync_;
  int64_t view_id_ = -1;
  bool closing_approved_ = false;
  bool suppress_show_ = false;
  std::optional<WindowChromeInsets> last_insets_;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_SECONDARY_WINDOW_H_
