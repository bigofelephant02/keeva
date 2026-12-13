#ifndef RUNNER_WINDOW_MANAGER_H_
#define RUNNER_WINDOW_MANAGER_H_

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <queue>
#include <string>
#include <unordered_map>
#include <vector>

#include "held_windows.h"
#include "win32_window.h"

class FlutterWindow;
class SecondaryFlutterWindow;

namespace keelune::win {

class PlatformChannel;

struct OpenWindowSpec {
  std::string id;
  std::optional<std::wstring> title;
  std::optional<std::string> argument;
  std::optional<double> initial_width;
  std::optional<double> initial_height;
  std::optional<double> min_width;
  std::optional<double> min_height;
  std::optional<uint32_t> background_argb;
};

// Owns native secondary window instances and their resource drain callbacks.
class WindowManager {
 public:
  WindowManager();
  ~WindowManager();

  WindowManager(const WindowManager&) = delete;
  WindowManager& operator=(const WindowManager&) = delete;

  void SetMainWindow(FlutterWindow* main_window);
  void OnMainWindowDestroyed(FlutterWindow* window);
  void OnSecondaryWindowDestroyed(const std::string& id, SecondaryFlutterWindow* window);

  std::optional<WindowChromeInsets> GetSecondaryChromeInsets(const std::string& id) const;
  void NotifySecondaryInsetsChanged(const std::string& id);
  bool StartSecondaryWindowDrag(const std::string& id);
  bool PerformSecondaryTitlebarDoubleClick(const std::string& id);
  bool PerformSecondaryWindowControl(const std::string& id, std::string_view action);
  bool ApplySecondaryPresentation(
      const std::string& id, const std::optional<std::wstring>& title,
      std::optional<double> min_width, std::optional<double> min_height,
      std::optional<uint32_t> background_argb);
  void FlushRetiredWindows();
  void FlushDeferredTasks();

  void OpenSecondaryWindow(
      OpenWindowSpec spec,
      std::function<void(std::optional<int64_t> view_id, std::optional<std::string> error_code)> reply);
  void RequestSecondaryClose(const std::string& id);
  void CloseAllSecondaryWindows();

  void BeginMainCloseCoordination(const std::string& kind);
  void BroadcastStateChanged(PlatformChannel* sender);
  std::vector<std::string> OrderedSecondaryIds() const;

  void PromptWindowClose(
      const std::string& request_id,
      const std::string& window_id,
      const std::string& scope,
      std::function<void(std::optional<bool> approved, std::optional<std::string> error_code)> reply);
  std::optional<std::string> HideSecondaryWindow(const std::string& window_id);
  void RestoreSecondaryWindows(const std::vector<std::string>& window_ids);
  void CompleteTermination(
      const std::vector<std::string>& close_window_ids,
      std::function<void(std::optional<std::string> error_code)> reply);

 private:
  struct PendingOpenRequest {
    OpenWindowSpec spec;
    std::function<void(std::optional<int64_t> view_id, std::optional<std::string> error_code)> reply;
  };

  void DrainAndCloseSecondary(const std::string& id, std::function<void()> on_done);
  void OpenSecondaryWindowNow(
      OpenWindowSpec spec,
      std::function<void(std::optional<int64_t> view_id, std::optional<std::string> error_code)> reply);
  void PostManagerTask(std::function<void()> task);
  void PostRetireFlush();
  void FinishOneTerminationDrain();
  void FinishTermination();
  PlatformChannel* MainChannel() const;

  FlutterWindow* main_window_ = nullptr;
  std::unordered_map<std::string, std::unique_ptr<SecondaryFlutterWindow>> open_secondary_;
  std::unordered_map<std::string, std::unique_ptr<SecondaryFlutterWindow>> draining_secondary_;
  std::vector<std::unique_ptr<SecondaryFlutterWindow>> retiring_secondary_;
  std::unordered_map<std::string, std::vector<PendingOpenRequest>> pending_reopens_;
  std::unordered_map<std::string, std::vector<std::function<void()>>> drain_waiters_;
  std::queue<std::function<void()>> deferred_tasks_;
  std::unordered_map<std::string, std::string> close_prompt_in_flight_;
  HeldSecondaryWindows held_;
  bool termination_draining_ = false;
  int pending_termination_drains_ = 0;
  std::function<void(std::optional<std::string> error_code)> termination_reply_;
  uint64_t close_request_counter_ = 0;
};

}  // namespace keelune::win

#endif  // RUNNER_WINDOW_MANAGER_H_
