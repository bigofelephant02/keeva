#ifndef RUNNER_PLATFORM_CHANNEL_H_
#define RUNNER_PLATFORM_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

#include "window_chrome_geometry.h"

namespace keeva::linux_host {

class WindowManager;

class PlatformWindowHost {
 public:
  virtual ~PlatformWindowHost() = default;
  virtual GtkWindow* GetWindow() const = 0;
  virtual FlEngine* GetEngine() const = 0;
  virtual void ActivateMainWindow() = 0;
  virtual void HideMainWindow() = 0;
  virtual void HideAllWindowsForCapture() = 0;
  virtual void RestoreWindowsAfterCapture() = 0;
  virtual WindowChromeInsets GetWindowChromeInsets() const = 0;
  virtual void StartWindowDrag() = 0;
  virtual void PerformTitlebarDoubleClick() = 0;
  virtual bool PerformWindowControl(std::string_view action) = 0;
  virtual void ApplyWindowPresentation(
      const std::optional<std::string>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb) = 0;
  virtual void CompleteApprovedClose() = 0;
  virtual WindowManager* GetWindowManager() const = 0;
};

struct ChannelCallbackState {
  std::mutex mutex;
  bool alive = true;
};

class PlatformChannel {
 public:
  using UiAttachedCallback = std::function<void(const std::string& window_id, bool attached)>;

  PlatformChannel(
      FlBinaryMessenger* messenger,
      PlatformWindowHost* host,
      std::string default_window_id = "main",
      UiAttachedCallback on_ui_attached = nullptr);
  ~PlatformChannel();

  PlatformChannel(const PlatformChannel&) = delete;
  PlatformChannel& operator=(const PlatformChannel&) = delete;

  void Shutdown();

  bool IsEventListening() const { return event_listening_; }
  const std::string& default_window_id() const { return default_window_id_; }

  void EmitWindowInsetsChanged(const std::string& window_id, const WindowChromeInsets& insets);
  void DeliverWindowArgument(std::string window_id, std::string argument);
  void EmitFileDropped(const std::string& handle);

  void InvokeRequestClose(
      const std::string& request_id,
      const std::string& scope,
      std::function<void(bool)> on_reply,
      std::optional<std::string> window_id = std::nullopt);
  void BeginSecondaryWindowDrain(const std::string& window_id, std::function<void()> finish);
  void CancelSecondaryWindowDrain(const std::string& window_id);

  void DispatchMethod(const std::string& method, FlValue* args, FlMethodCall* call);

 private:
  static void OnMethodCall(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data);
  static FlMethodErrorResponse* OnEventListen(
      FlEventChannel* channel, FlValue* args, gpointer user_data);
  static FlMethodErrorResponse* OnEventCancel(
      FlEventChannel* channel, FlValue* args, gpointer user_data);

  void NotifyUiAttached(bool attached);
  bool EmitEventMap(const char* event_name, FlValue* map);
  bool EmitRawEvent(FlValue* value);

  PlatformWindowHost* host_ = nullptr;
  std::string default_window_id_;
  UiAttachedCallback on_ui_attached_;
  FlMethodChannel* methods_ = nullptr;
  FlEventChannel* events_ = nullptr;
  bool event_listening_ = false;
  bool ui_attached_reported_ = false;
  std::vector<std::pair<std::string, std::string>> pending_window_arguments_;
  std::shared_ptr<ChannelCallbackState> callback_state_;

  struct SecondaryDrain {
    guint timer_id = 0;
    std::shared_ptr<bool> settled;
    std::function<void()> complete;
  };
  std::unordered_map<std::string, SecondaryDrain> secondary_drains_;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_PLATFORM_CHANNEL_H_
