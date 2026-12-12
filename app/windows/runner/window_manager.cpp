#include "window_manager.h"

#include <flutter/dart_project.h>
#include <windows.h>

#include <algorithm>
#include <cmath>
#include <utility>

#include "flutter_window.h"
#include "platform_channel.h"
#include "utils.h"

namespace keelune::win {

namespace {

constexpr double kDefaultSecondaryWidth = 880.0;
constexpr double kDefaultSecondaryHeight = 620.0;

unsigned int ClampWindowExtent(std::optional<double> value, double fallback) {
  const double raw = value.has_value() && *value > 0.0 ? *value : fallback;
  const long rounded = std::lround(raw);
  return static_cast<unsigned int>(std::max<long>(rounded, 1));
}

}  // namespace

WindowManager::WindowManager() = default;

WindowManager::~WindowManager() {
  for (auto& pair : pending_reopens_) {
    for (auto& pending : pair.second) {
      if (pending.reply) {
        pending.reply("closing");
      }
    }
  }
  pending_reopens_.clear();
  drain_waiters_.clear();
  while (!deferred_tasks_.empty()) {
    deferred_tasks_.pop();
  }
  termination_reply_ = nullptr;
  open_secondary_.clear();
  draining_secondary_.clear();
  retiring_secondary_.clear();
}

void WindowManager::SetMainWindow(FlutterWindow* main_window) {
  main_window_ = main_window;
}

void WindowManager::OnWindowDestroyed(const std::string& id, FlutterWindow* window) {
  if (window == nullptr) {
    return;
  }
  if (window == main_window_) {
    main_window_ = nullptr;
    return;
  }
  held_.Remove(id);
  close_prompt_in_flight_.erase(id);
  auto open_it = open_secondary_.find(id);
  if (open_it != open_secondary_.end() && open_it->second.get() == window) {
    retiring_secondary_.push_back(std::move(open_it->second));
    open_secondary_.erase(open_it);
  }
  PostRetireFlush();
}

void WindowManager::FlushRetiredWindows() {
  retiring_secondary_.erase(
      std::remove_if(
          retiring_secondary_.begin(), retiring_secondary_.end(),
          [](const std::unique_ptr<FlutterWindow>& win) {
            return !win || win->GetHandle() == nullptr;
          }),
      retiring_secondary_.end());
}

void WindowManager::FlushDeferredTasks() {
  std::queue<std::function<void()>> local;
  std::swap(local, deferred_tasks_);
  while (!local.empty()) {
    auto task = std::move(local.front());
    local.pop();
    if (task) {
      task();
    }
  }
}

void WindowManager::PostManagerTask(std::function<void()> task) {
  if (!task || main_window_ == nullptr) {
    return;
  }
  HWND main_hwnd = main_window_->GetHandle();
  if (main_hwnd == nullptr) {
    return;
  }
  deferred_tasks_.push(std::move(task));
  ::PostMessageW(main_hwnd, kWmManagerWork, 0, 0);
}

void WindowManager::PostRetireFlush() {
  if (main_window_ == nullptr) {
    return;
  }
  HWND main_hwnd = main_window_->GetHandle();
  if (main_hwnd != nullptr) {
    ::PostMessageW(main_hwnd, kWmRetireWindows, 0, 0);
  }
}

std::vector<std::string> WindowManager::OrderedSecondaryIds() const {
  std::vector<std::string> open_ids;
  open_ids.reserve(open_secondary_.size());
  std::unordered_map<HWND, std::string> hwnd_to_id;
  for (const auto& [id, win] : open_secondary_) {
    open_ids.push_back(id);
    if (win) {
      HWND hwnd = win->GetHandle();
      if (hwnd != nullptr) {
        hwnd_to_id.emplace(hwnd, id);
      }
    }
  }

  std::vector<std::string> z_ordered_ids;
  for (HWND hwnd = ::GetTopWindow(nullptr); hwnd != nullptr;
       hwnd = ::GetNextWindow(hwnd, GW_HWNDNEXT)) {
    auto found = hwnd_to_id.find(hwnd);
    if (found != hwnd_to_id.end()) {
      z_ordered_ids.push_back(found->second);
    }
  }
  return HeldSecondaryWindows::OrderedIds(open_ids, z_ordered_ids);
}

void WindowManager::BroadcastStateChanged(PlatformChannel* sender) {
  if (main_window_ != nullptr && main_window_->channel() != nullptr &&
      main_window_->channel() != sender) {
    main_window_->channel()->EmitPeerStateChanged();
  }
  for (const auto& [_, win] : open_secondary_) {
    if (win && win->channel() != nullptr && win->channel() != sender) {
      win->channel()->EmitPeerStateChanged();
    }
  }
}

void WindowManager::OpenSecondaryWindow(
    OpenWindowSpec spec,
    std::function<void(std::optional<std::string> error_code)> reply) {
  if (!reply) {
    return;
  }
  if (main_window_ == nullptr || main_window_->GetHandle() == nullptr) {
    reply("failed");
    return;
  }
  auto shared_reply =
      std::make_shared<std::function<void(std::optional<std::string>)>>(std::move(reply));
  PostManagerTask([this, spec = std::move(spec), shared_reply]() mutable {
    OpenSecondaryWindowNow(std::move(spec), *shared_reply);
  });
}

void WindowManager::OpenSecondaryWindowNow(
    OpenWindowSpec spec,
    std::function<void(std::optional<std::string> error_code)> reply) {
  if (!reply) {
    return;
  }
  if (termination_draining_) {
    reply("closing");
    return;
  }
  if (draining_secondary_.count(spec.id) != 0) {
    pending_reopens_[spec.id].push_back(PendingOpenRequest{std::move(spec), std::move(reply)});
    return;
  }
  auto existing = open_secondary_.find(spec.id);
  if (existing != open_secondary_.end() && existing->second) {
    FlutterWindow* win = existing->second.get();
    win->ApplyWindowPresentation(spec.title, spec.min_width, spec.min_height, spec.background_argb);
    if (spec.argument.has_value() && win->channel() != nullptr) {
      win->channel()->DeliverWindowArgument(*spec.argument);
    }
    win->ActivateWindow();
    reply(std::nullopt);
    return;
  }

  flutter::DartProject project(ExecutableDataDirectory());
  project.set_dart_entrypoint(spec.entrypoint);
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  auto window = std::make_unique<FlutterWindow>(project, spec.id, true, this);
  window->SetQuitOnClose(false);

  const unsigned int width = ClampWindowExtent(spec.initial_width, kDefaultSecondaryWidth);
  const unsigned int height = ClampWindowExtent(spec.initial_height, kDefaultSecondaryHeight);
  const std::wstring window_title = spec.title.value_or(L"Keelune");
  HMONITOR preferred_monitor = nullptr;
  if (main_window_ != nullptr && main_window_->GetHandle() != nullptr) {
    preferred_monitor = ::MonitorFromWindow(main_window_->GetHandle(), MONITOR_DEFAULTTONEAREST);
  }

  if (!window->Create(
          window_title, Win32Window::Point(10, 10), Win32Window::Size(width, height),
          preferred_monitor)) {
    reply("failed");
    return;
  }

  FlutterWindow* raw_window = window.get();
  open_secondary_.emplace(spec.id, std::move(window));
  raw_window->ApplyWindowPresentation(
      spec.title, spec.min_width, spec.min_height, spec.background_argb);
  if (spec.argument.has_value() && raw_window->channel() != nullptr) {
    raw_window->channel()->DeliverWindowArgument(*spec.argument);
  }
  reply(std::nullopt);
}

void WindowManager::RequestSecondaryClose(const std::string& id) {
  if (termination_draining_ || close_prompt_in_flight_.count(id) != 0) {
    return;
  }
  auto it = open_secondary_.find(id);
  if (it == open_secondary_.end() || !it->second || it->second->channel() == nullptr) {
    return;
  }
  PlatformChannel* channel = it->second->channel();
  if (channel->has_modal_dialog()) {
    return;
  }

  close_prompt_in_flight_.insert(id);
  const std::string request_id = "win-close-" + std::to_string(++close_request_counter_);
  channel->InvokeRequestClose(request_id, "window", [this, id](bool approved) {
    close_prompt_in_flight_.erase(id);
    if (!approved || termination_draining_) {
      return;
    }
    if (open_secondary_.count(id) != 0) {
      DrainAndCloseSecondary(id, nullptr);
    }
  });
}

void WindowManager::DrainAndCloseSecondary(const std::string& id, std::function<void()> on_done) {
  auto it = open_secondary_.find(id);
  if (it == open_secondary_.end() || !it->second) {
    if (on_done) {
      on_done();
    }
    return;
  }

  std::unique_ptr<FlutterWindow> win = std::move(it->second);
  open_secondary_.erase(it);
  held_.Remove(id);
  close_prompt_in_flight_.erase(id);

  win->SuppressNextFrameShow();
  win->HideWindow();

  PlatformChannel* channel = win->channel();
  if (on_done) {
    drain_waiters_[id].push_back(std::move(on_done));
  }
  draining_secondary_.emplace(id, std::move(win));

  auto finish_drain = [this, id]() {
    auto drain_it = draining_secondary_.find(id);
    std::unique_ptr<FlutterWindow> closing_win;
    if (drain_it != draining_secondary_.end()) {
      closing_win = std::move(drain_it->second);
      draining_secondary_.erase(drain_it);
    }

    if (closing_win) {
      BroadcastStateChanged(closing_win->channel());
      HWND hwnd = closing_win->GetHandle();
      retiring_secondary_.push_back(std::move(closing_win));
      if (hwnd != nullptr) {
        ::PostMessageW(hwnd, kWmApprovedClose, 0, 0);
      }
      PostRetireFlush();
    }

    std::vector<std::function<void()>> waiters;
    auto waiter_it = drain_waiters_.find(id);
    if (waiter_it != drain_waiters_.end()) {
      waiters.swap(waiter_it->second);
      drain_waiters_.erase(waiter_it);
    }

    std::vector<PendingOpenRequest> reopens;
    auto reopen_it = pending_reopens_.find(id);
    if (reopen_it != pending_reopens_.end()) {
      reopens.swap(reopen_it->second);
      pending_reopens_.erase(reopen_it);
    }

    for (auto& cb : waiters) {
      if (cb) {
        cb();
      }
    }
    for (auto& req : reopens) {
      OpenSecondaryWindowNow(std::move(req.spec), std::move(req.reply));
    }
  };

  if (channel == nullptr) {
    finish_drain();
    return;
  }
  channel->BeginWindowDrain("windowWillClose", finish_drain);
}

void WindowManager::BeginMainCloseCoordination(const std::string& kind) {
  if (termination_draining_ || main_window_ == nullptr || main_window_->channel() == nullptr) {
    return;
  }
  const std::vector<std::string> secondary_ids =
      kind == "termination" ? OrderedSecondaryIds() : std::vector<std::string>{};
  main_window_->channel()->BeginCloseCoordination(kind, secondary_ids);
}

void WindowManager::PromptWindowClose(
    const std::string& request_id,
    const std::string& window_id,
    const std::string& scope,
    std::function<void(std::optional<bool> approved, std::optional<std::string> error_code)> reply) {
  if (!reply) {
    return;
  }
  if (termination_draining_) {
    reply(std::nullopt, "failed");
    return;
  }
  if (window_id == "main") {
    if (main_window_ == nullptr || main_window_->channel() == nullptr) {
      reply(std::nullopt, "notFound");
      return;
    }
    if (scope != "window" && scope != "process") {
      reply(std::nullopt, "invalidArgument");
      return;
    }
    if (main_window_->IsVisible() || main_window_->IsMinimized()) {
      main_window_->ActivateWindow();
    }
    main_window_->channel()->InvokeRequestClose(request_id, scope, [reply](bool approved) {
      reply(approved, std::nullopt);
    });
    return;
  }

  auto it = open_secondary_.find(window_id);
  if (it == open_secondary_.end() || !it->second || it->second->channel() == nullptr) {
    reply(std::nullopt, "notFound");
    return;
  }
  if (scope != "window" && scope != "secondaryWindow") {
    reply(std::nullopt, "invalidArgument");
    return;
  }
  FlutterWindow* win = it->second.get();
  const uintptr_t handle_key = reinterpret_cast<uintptr_t>(win->GetHandle());
  held_.BeginPrompt(
      request_id, window_id, handle_key,
      SecondaryWindowVisibility{win->IsVisible(), win->IsMinimized()});
  win->ActivateWindow();
  win->channel()->InvokeRequestClose(
      request_id, scope, [this, request_id, window_id, reply](bool approved) {
        held_.FinishPrompt(request_id, window_id, approved);
        reply(approved, std::nullopt);
      });
}

std::optional<std::string> WindowManager::HideSecondaryWindow(const std::string& window_id) {
  if (termination_draining_) {
    return "failed";
  }
  auto it = open_secondary_.find(window_id);
  if (it == open_secondary_.end() || !it->second) {
    return "notFound";
  }
  FlutterWindow* win = it->second.get();
  const uintptr_t handle_key = reinterpret_cast<uintptr_t>(win->GetHandle());
  held_.MarkHidden(
      window_id, handle_key,
      SecondaryWindowVisibility{win->IsVisible(), win->IsMinimized()});
  win->SuppressNextFrameShow();
  win->HideWindow();
  return std::nullopt;
}

void WindowManager::RestoreSecondaryWindows(const std::vector<std::string>& window_ids) {
  if (termination_draining_) {
    return;
  }
  for (const auto& id : window_ids) {
    auto it = open_secondary_.find(id);
    if (it == open_secondary_.end() || !it->second) {
      continue;
    }
    FlutterWindow* win = it->second.get();
    const uintptr_t handle_key = reinterpret_cast<uintptr_t>(win->GetHandle());
    if (const auto state = held_.TakeRestoreState(id, handle_key)) {
      win->RestoreWindow(state->visible, state->minimized);
    }
  }
}

void WindowManager::FinishOneTerminationDrain() {
  if (pending_termination_drains_ > 0) {
    --pending_termination_drains_;
  }
  if (pending_termination_drains_ != 0) {
    return;
  }
  if (termination_reply_) {
    auto reply = std::move(termination_reply_);
    termination_reply_ = nullptr;
    reply(std::nullopt);
  }
  if (main_window_ != nullptr && main_window_->GetHandle() != nullptr) {
    ::PostMessageW(main_window_->GetHandle(), kWmApprovedClose, 0, 0);
  }
}

void WindowManager::CompleteTermination(
    const std::vector<std::string>& close_window_ids,
    std::function<void(std::optional<std::string> error_code)> reply) {
  if (!reply) {
    return;
  }
  if (termination_draining_) {
    reply("failed");
    return;
  }
  termination_draining_ = true;
  held_.RemoveAll();
  if (main_window_ != nullptr) {
    main_window_->ClearTrayIcon();
  }

  for (auto& pair : pending_reopens_) {
    for (auto& pending : pair.second) {
      if (pending.reply) {
        pending.reply("closing");
      }
    }
  }
  pending_reopens_.clear();

  std::vector<std::string> ids_to_close = close_window_ids;
  for (const auto& [open_id, _] : open_secondary_) {
    if (std::find(ids_to_close.begin(), ids_to_close.end(), open_id) == ids_to_close.end()) {
      ids_to_close.push_back(open_id);
    }
  }

  std::vector<std::string> already_draining_ids;
  for (const auto& [draining_id, _] : draining_secondary_) {
    already_draining_ids.push_back(draining_id);
  }

  termination_reply_ = std::move(reply);
  pending_termination_drains_ = 1;  // Count main window drain first so callbacks cannot finish early.

  for (const auto& id : ids_to_close) {
    if (open_secondary_.count(id) != 0) {
      ++pending_termination_drains_;
      DrainAndCloseSecondary(id, [this]() { FinishOneTerminationDrain(); });
    }
  }
  for (const auto& id : already_draining_ids) {
    if (draining_secondary_.count(id) != 0) {
      ++pending_termination_drains_;
      drain_waiters_[id].push_back([this]() { FinishOneTerminationDrain(); });
    }
  }

  if (main_window_ != nullptr && main_window_->channel() != nullptr) {
    main_window_->channel()->BeginWindowDrain(
        "applicationWillTerminate", [this]() { FinishOneTerminationDrain(); });
  } else {
    FinishOneTerminationDrain();
  }
}

}  // namespace keelune::win
