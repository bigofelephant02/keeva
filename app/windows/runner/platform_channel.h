#ifndef RUNNER_PLATFORM_CHANNEL_H_
#define RUNNER_PLATFORM_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <queue>
#include <string>
#include <string_view>
#include <utility>

#include "win32_window.h"

namespace keeva::win {

class WindowManager;

inline constexpr UINT kWmChannelCallback = WM_APP + 101;
inline constexpr UINT kWmApprovedClose = WM_APP + 102;
inline constexpr UINT_PTR kWindowDrainTimerId = 1001;

class PlatformWindowHost {
 public:
  virtual ~PlatformWindowHost() = default;
  virtual HWND GetWindowHandle() const = 0;
  virtual void ActivateWindow() = 0;
  virtual void StartWindowDrag() = 0;
  virtual void PerformTitlebarDoubleClick() = 0;
  virtual bool PerformWindowControl(std::string_view action) = 0;
  virtual WindowChromeInsets GetWindowChromeInsets() const = 0;
  virtual void ApplyWindowPresentation(
      const std::optional<std::wstring>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb) = 0;
  virtual void RequestClose() = 0;
  virtual WindowManager* GetWindowManager() const = 0;
  virtual void NotifyUiAttached(const std::string& window_id, bool attached) = 0;
};

struct ChannelCallbackState {
  std::mutex mutex;
  HWND hwnd = nullptr;
  bool alive = true;
  std::queue<std::function<void()>> queue;
};

// Thin UI channel bound to one Flutter engine (`keeva/ui` + `keeva/ui/events`).
class PlatformChannel {
 public:
  PlatformChannel(flutter::BinaryMessenger* messenger, std::string window_id,
                  PlatformWindowHost* host);
  ~PlatformChannel();

  PlatformChannel(const PlatformChannel&) = delete;
  PlatformChannel& operator=(const PlatformChannel&) = delete;

  const std::string& window_id() const { return window_id_; }

  void DrainPostedCallbacks();
  void Shutdown();

  void EmitWindowInsetsIfChanged();
  void DeliverWindowArgument(std::string argument);
  bool EmitFileDrop(const std::string& handle);

  void InvokeRequestClose(
      const std::string& request_id,
      const std::string& scope,
      std::function<void(bool)> on_reply);
  void BeginWindowWillCloseDrain(std::function<void()> on_done);
  void CancelWindowWillCloseDrain();
  void OnDrainTimeout();

 private:
  void DispatchMethod(
      const std::string& method,
      const flutter::EncodableValue* arguments,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool EmitEventMap(flutter::EncodableMap payload);
  bool MatchesThisWindow(const flutter::EncodableMap* args) const;

  std::string window_id_;
  PlatformWindowHost* host_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> methods_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> events_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;
  std::mutex sink_mutex_;
  std::optional<std::string> pending_argument_;
  std::shared_ptr<ChannelCallbackState> callback_state_;
  std::optional<WindowChromeInsets> last_insets_;
  bool ui_attached_notified_ = false;
  bool drain_active_ = false;
  std::shared_ptr<bool> drain_settled_;
  std::function<void()> drain_complete_;
};

}  // namespace keeva::win

#endif  // RUNNER_PLATFORM_CHANNEL_H_
