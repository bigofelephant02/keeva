#ifndef RUNNER_PLATFORM_CHANNEL_H_
#define RUNNER_PLATFORM_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <condition_variable>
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

#include "clipboard_store.h"
#include "file_store.h"
#include "local_ipc.h"
#include "secure_store.h"
#include "tray_icon.h"
#include "web_auth.h"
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
  virtual bool SetStatusItem(std::optional<TrayItemPresentation> presentation) = 0;
  virtual void StartWebAuth(
      std::string_view auth_url,
      std::string_view callback_scheme,
      std::function<void(WebAuthOutcome)> completion) = 0;
  virtual void CancelActiveWebAuth() = 0;
  virtual WindowManager* GetWindowManager() const = 0;
};

struct ChannelCallbackState {
  std::mutex mutex;
  std::condition_variable workers_cv;
  bool alive = true;
  int active_workers = 0;
};

class PlatformChannel {
 public:
  PlatformChannel(FlBinaryMessenger* messenger, PlatformWindowHost* host);
  ~PlatformChannel();

  PlatformChannel(const PlatformChannel&) = delete;
  PlatformChannel& operator=(const PlatformChannel&) = delete;

  void Shutdown();

  bool IsUiBlockedForTray() const { return modal_dialog_depth_ > 0 || termination_draining_; }

  bool EmitSystemEvent(std::string_view event_name);
  void EmitPeerStateChanged();
  void EmitMenuSelected(const std::string& reference);
  void EmitLocalIpcEvent(LocalIpcEventPayload payload);
  void EmitWindowInsetsChanged(const std::string& window_id, const WindowChromeInsets& insets);
  void DeliverWindowArgument(std::string window_id, std::string argument);
  void ReceiveFileDrop(std::string path);

  void BeginCloseCoordination(
      std::string_view kind, const std::vector<std::string>& secondary_window_ids);
  void InvokeRequestClose(
      const std::string& request_id,
      const std::string& scope,
      std::function<void(bool)> on_reply,
      std::optional<std::string> window_id = std::nullopt);
  void BeginWindowDrain(const char* method_name, std::function<void()> on_done);
  void BeginSecondaryWindowDrain(
      const std::string& window_id, int64_t view_id, std::function<void()> finish);
  void CancelSecondaryWindowDrain(const std::string& window_id);

  void DispatchMethod(
      const std::string& method,
      FlValue* args,
      FlMethodCall* call);

 private:
  static void OnMethodCall(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data);
  static FlMethodErrorResponse* OnEventListen(
      FlEventChannel* channel, FlValue* args, gpointer user_data);
  static FlMethodErrorResponse* OnEventCancel(
      FlEventChannel* channel, FlValue* args, gpointer user_data);

  bool EmitEventMap(const char* event_name, FlValue* map);
  bool EmitRawEvent(FlValue* value);
  void PostToMain(std::function<void()> fn);
  bool PostToMainAndWait(std::function<void()> fn);
  void RunAsync(std::function<void(std::function<void(std::function<void()>)>)> task);
  void RespondError(FlMethodCall* call, const FileOpError& error);
  void FinishModalDialog();

  PlatformWindowHost* host_ = nullptr;
  FlMethodChannel* methods_ = nullptr;
  FlEventChannel* events_ = nullptr;
  bool event_listening_ = false;
  std::vector<std::pair<std::string, std::string>> pending_window_arguments_;

  std::shared_ptr<DroppedFileHandles> drops_;
  std::shared_ptr<SaveGrantStore> grants_;
  std::shared_ptr<LinuxSecureStore> secure_store_;
  std::unique_ptr<LinuxClipboardStore> clipboard_;
  std::shared_ptr<LocalIpcServer> local_ipc_;
  std::shared_ptr<ChannelCallbackState> callback_state_;

  struct SecondaryDrain {
    guint timer_id = 0;
    std::shared_ptr<bool> settled;
    std::function<void()> complete;
  };
  std::unordered_map<std::string, SecondaryDrain> secondary_drains_;
  guint termination_timer_id_ = 0;
  std::shared_ptr<bool> termination_settled_;
  bool termination_draining_ = false;
  int modal_dialog_depth_ = 0;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_PLATFORM_CHANNEL_H_
