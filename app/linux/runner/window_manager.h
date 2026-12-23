#ifndef RUNNER_WINDOW_MANAGER_H_
#define RUNNER_WINDOW_MANAGER_H_

#include <gtk/gtk.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

#include "held_windows.h"
#include "platform_channel.h"

namespace keeva::linux_host {

class RustHost;
class SecondaryFlutterWindow;

struct OpenWindowSpec {
  std::string id;
  std::optional<std::string> title;
  std::optional<std::string> argument;
  std::optional<double> initial_width;
  std::optional<double> initial_height;
  std::optional<double> min_width;
  std::optional<double> min_height;
  std::optional<uint32_t> background_argb;
};

class WindowManager {
 public:
  WindowManager();
  ~WindowManager();

  WindowManager(const WindowManager&) = delete;
  WindowManager& operator=(const WindowManager&) = delete;

  void SetMainHost(PlatformWindowHost* host, PlatformChannel* channel, RustHost* rust_host);
  void OnMainWindowDestroyed();
  void OnSecondaryWindowDestroyed(const std::string& id, SecondaryFlutterWindow* window);

  bool IsTerminationDraining() const { return termination_draining_; }

  std::optional<WindowChromeInsets> GetSecondaryChromeInsets(const std::string& id) const;
  void NotifySecondaryInsetsChanged(const std::string& id);
  bool StartSecondaryWindowDrag(const std::string& id);
  bool PerformSecondaryWindowControl(const std::string& id, std::string_view action);
  bool PerformSecondaryTitlebarDoubleClick(const std::string& id);
  bool ApplySecondaryPresentation(
      const std::string& id,
      const std::optional<std::string>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb);

  void OpenSecondaryWindow(
      OpenWindowSpec spec,
      std::function<void(std::optional<int64_t> view_id, std::optional<std::string> error_code)> reply);
  void OpenSettingsWindow(std::optional<std::string> argument);
  void RequestSecondaryClose(const std::string& id);
  void CloseAllSecondaryWindows();
  void HideAllSecondaryWindows();
  void RestoreAllSecondaryWindows();

  void BeginMainCloseCoordination(uint32_t kind);
  std::vector<std::string> OrderedSecondaryIds() const;

  void PromptWindowClose(
      const std::string& request_id,
      const std::string& window_id,
      uint32_t scope_code);
  void HideSecondaryWindow(const std::string& window_id);
  void RestoreSecondaryWindows(const std::vector<std::string>& window_ids);
  void CompleteTermination(const std::vector<std::string>& close_window_ids);

 private:
  struct PendingOpenRequest {
    OpenWindowSpec spec;
    std::function<void(std::optional<int64_t> view_id, std::optional<std::string> error_code)> reply;
  };

  void DrainAndCloseSecondary(const std::string& id, std::function<void()> on_done);
  void OpenSecondaryWindowNow(
      OpenWindowSpec spec,
      std::function<void(std::optional<int64_t> view_id, std::optional<std::string> error_code)> reply);
  void FinishOneTerminationDrain();
  void FinishTermination();

  PlatformWindowHost* main_host_ = nullptr;
  PlatformChannel* main_channel_ = nullptr;
  RustHost* rust_host_ = nullptr;
  std::unordered_map<std::string, std::unique_ptr<SecondaryFlutterWindow>> open_secondary_;
  std::unordered_map<std::string, std::unique_ptr<SecondaryFlutterWindow>> draining_secondary_;
  std::unordered_map<std::string, std::vector<PendingOpenRequest>> pending_reopens_;
  std::unordered_map<std::string, std::vector<std::function<void()>>> drain_waiters_;
  std::unordered_map<std::string, std::string> close_prompt_in_flight_;
  std::vector<std::string> capture_hidden_ids_;
  HeldSecondaryWindows held_;
  bool termination_draining_ = false;
  int pending_termination_drains_ = 0;
  uint64_t close_request_counter_ = 0;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_WINDOW_MANAGER_H_
