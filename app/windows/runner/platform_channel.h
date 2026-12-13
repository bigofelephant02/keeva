#ifndef RUNNER_PLATFORM_CHANNEL_H_
#define RUNNER_PLATFORM_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <condition_variable>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <queue>
#include <string>
#include <string_view>
#include <vector>
#include <unordered_map>
#include <utility>

#include "file_store.h"
#include "local_ipc.h"
#include "secure_store.h"
#include "tray_icon.h"
#include "web_auth.h"
#include "win32_window.h"
#include "window_manager.h"

namespace keelune::win {

constexpr UINT kWmChannelCallback = WM_APP + 101;
constexpr UINT kWmApprovedClose = WM_APP + 102;
constexpr UINT kWmRetireWindows = WM_APP + 103;
constexpr UINT kWmManagerWork = WM_APP + 104;
constexpr UINT kWmTrayIcon = WM_APP + 105;
constexpr UINT_PTR kTerminationDrainTimerId = 1001;
constexpr UINT_PTR kWebAuthTimeoutTimerId = 1002;

class PlatformWindowHost {
 public:
  virtual ~PlatformWindowHost() = default;
  virtual HWND GetWindowHandle() const = 0;
  virtual bool IsSecondaryWindow() const = 0;
  virtual void ActivateMainWindow() = 0;
  virtual void HideMainWindow() = 0;
  virtual void StartWindowDrag() = 0;
  virtual void PerformTitlebarDoubleClick() = 0;
  virtual bool PerformWindowControl(std::string_view action) = 0;
  virtual WindowChromeInsets GetWindowChromeInsets() const = 0;
  virtual void ApplyWindowPresentation(
      const std::optional<std::wstring>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb) = 0;
  virtual void CompleteApprovedClose() = 0;
  virtual void RequestSecondaryClose() = 0;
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
  HWND hwnd = nullptr;
  bool alive = true;
  int active_workers = 0;
  std::queue<std::function<void()>> queue;
};

class PlatformChannel {
 public:
  PlatformChannel(flutter::BinaryMessenger* messenger, PlatformWindowHost* host);
  ~PlatformChannel();

  PlatformChannel(const PlatformChannel&) = delete;
  PlatformChannel& operator=(const PlatformChannel&) = delete;

  void DrainPostedCallbacks();
  void Shutdown();

  bool has_modal_dialog() const { return modal_dialog_depth_ > 0; }
  bool IsUiBlockedForTray() const { return modal_dialog_depth_ > 0 || termination_draining_; }

  bool EmitSystemEvent(std::string_view event_name);
  void EmitPeerStateChanged();
  void EmitMenuSelected(const std::string& reference);
  void EmitLocalIpcEvent(LocalIpcEventPayload payload);
  void EmitWindowInsetsIfChanged();
  void DeliverWindowArgument(std::string window_id, std::string argument);
  void EmitSecondaryWindowInsets(const std::string& window_id, const WindowChromeInsets& insets);
  void BeginSecondaryWindowDrain(const std::string& window_id, int64_t view_id, std::function<void()> finish);
  void CancelSecondaryWindowDrain(const std::string& window_id);
  bool OnSecondaryWindowDrainTimeout(UINT_PTR timer);
  void ReceiveFileDrop(std::wstring path);
  void BeginCloseCoordination(
      std::string_view kind, const std::vector<std::string>& secondary_window_ids);
  void InvokeRequestClose(
      const std::string& request_id,
      const std::string& scope,
      std::function<void(bool)> on_reply, std::optional<std::string> window_id = std::nullopt);
  void BeginWindowDrain(const char* method_name, std::function<void()> on_done);
  void OnTerminationDrainTimeout();
  void OnApprovedCloseMessage();

 private:
  void DispatchMethod(
      const std::string& method,
      const flutter::EncodableValue* arguments,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool EmitEventMap(flutter::EncodableMap payload);
  bool EmitRawEvent(flutter::EncodableValue value);
  void RunAsync(std::function<void(std::function<void(std::function<void()>)>)> task);
  void FinishModalDialog();

  PlatformWindowHost* host_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> methods_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> events_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;
  std::mutex sink_mutex_;
  std::vector<std::pair<std::string, std::string>> pending_window_arguments_;

  std::shared_ptr<DroppedFileHandles> drops_;
  std::shared_ptr<SaveGrantStore> grants_;
  std::shared_ptr<WindowsSecureStore> secure_store_;
  std::shared_ptr<LocalIpcServer> local_ipc_;
  std::shared_ptr<ChannelCallbackState> callback_state_;
  struct SecondaryDrain {
    UINT_PTR timer;
    std::shared_ptr<bool> settled;
    std::function<void()> complete;
  };
  std::unordered_map<std::string, SecondaryDrain> secondary_drains_;
  UINT_PTR next_secondary_timer_ = 1002;
  bool termination_draining_ = false;
  std::function<void()> drain_timeout_callback_;
  std::optional<WindowChromeInsets> last_insets_;
  int modal_dialog_depth_ = 0;
  bool pending_approved_close_ = false;
};

}  // namespace keelune::win

#endif  // RUNNER_PLATFORM_CHANNEL_H_
