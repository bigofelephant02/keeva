#include "window_manager.h"

#include <algorithm>
#include <cmath>
#include <utility>

#include "flutter_window.h"
#include "platform_channel.h"
#include "rust_host.h"
#include "secondary_window.h"

namespace keeva::win {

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
  Shutdown();
}

void WindowManager::Initialize(std::wstring data_dir, HWND host_hwnd, AppHost* app_host) {
  data_dir_ = std::move(data_dir);
  host_hwnd_ = host_hwnd;
  app_host_ = app_host;
}

void WindowManager::Shutdown() {
  auto pending = std::move(pending_reopens_);
  pending_reopens_.clear();
  drain_waiters_.clear();
  close_prompt_in_flight_.clear();
  held_.RemoveAll();
  while (!deferred_tasks_.empty()) {
    deferred_tasks_.pop();
  }
  termination_reply_ = nullptr;
  auto open = std::move(open_secondary_);
  auto draining = std::move(draining_secondary_);
  auto retiring = std::move(retiring_secondary_);
  open_secondary_.clear();
  draining_secondary_.clear();
  retiring_secondary_.clear();
  for (auto& [_, win] : open) {
    win->Destroy();
  }
  for (auto& [_, win] : draining) {
    win->Destroy();
  }
  for (auto& win : retiring) {
    win->Destroy();
  }
  for (auto& [_, requests] : pending) {
    for (auto& request : requests) {
      if (request.reply) {
        request.reply("closing");
      }
    }
  }
  host_hwnd_ = nullptr;
  app_host_ = nullptr;
  main_window_ = nullptr;
}

void WindowManager::SetMainWindow(FlutterWindow* main_window) {
  main_window_ = main_window;
}

void WindowManager::OnMainWindowDestroyed(FlutterWindow* window) {
  if (main_window_ == window) {
    main_window_ = nullptr;
  }
}

void WindowManager::OnSecondaryWindowDestroyed(
    const std::string& id, SecondaryFlutterWindow* window) {
  held_.Remove(id);
  close_prompt_in_flight_.erase(id);
  auto open = open_secondary_.find(id);
  if (open != open_secondary_.end() && open->second.get() == window) {
    retiring_secondary_.push_back(std::move(open->second));
    open_secondary_.erase(open);
  }
  auto draining = draining_secondary_.find(id);
  if (draining != draining_secondary_.end() && draining->second.get() == window) {
    retiring_secondary_.push_back(std::move(draining->second));
    draining_secondary_.erase(draining);
  }
  auto waiters = drain_waiters_.extract(id);
  auto reopens = pending_reopens_.extract(id);
  PostRetireFlush();
  if (!waiters.empty()) {
    for (auto& waiter : waiters.mapped()) {
      waiter();
    }
  }
  if (!reopens.empty()) {
    for (auto& request : reopens.mapped()) {
      OpenSecondaryWindow(std::move(request.spec), std::move(request.reply));
    }
  }
}

void WindowManager::FlushRetiredWindows() {
  retiring_secondary_.erase(
      std::remove_if(
          retiring_secondary_.begin(), retiring_secondary_.end(),
          [](const std::unique_ptr<SecondaryFlutterWindow>& win) {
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
  if (!task || host_hwnd_ == nullptr) {
    return;
  }
  deferred_tasks_.push(std::move(task));
  ::PostMessageW(host_hwnd_, kWmManagerWork, 0, 0);
}

void WindowManager::PostRetireFlush() {
  if (host_hwnd_ != nullptr) {
    ::PostMessageW(host_hwnd_, kWmRetireWindows, 0, 0);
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

std::vector<HWND> WindowManager::OpenSecondaryHandles() const {
  std::vector<HWND> handles;
  handles.reserve(open_secondary_.size());
  for (const auto& [_, win] : open_secondary_) {
    if (win) {
      HWND hwnd = win->GetHandle();
      if (hwnd != nullptr) {
        handles.push_back(hwnd);
      }
    }
  }
  return handles;
}

void WindowManager::OpenSecondaryWindow(
    OpenWindowSpec spec,
    std::function<void(std::optional<std::string>)> reply) {
  if (host_hwnd_ == nullptr) {
    if (reply) {
      reply("failed");
    }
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
    std::function<void(std::optional<std::string>)> reply) {
  if (termination_draining_) {
    if (reply) {
      reply("closing");
    }
    return;
  }
  const bool retiring = std::any_of(
      retiring_secondary_.begin(), retiring_secondary_.end(),
      [&spec](const auto& window) { return window->window_id() == spec.id; });
  if (draining_secondary_.count(spec.id) != 0 || retiring) {
    pending_reopens_[spec.id].push_back(PendingOpenRequest{std::move(spec), std::move(reply)});
    return;
  }
  auto existing = open_secondary_.find(spec.id);
  if (existing != open_secondary_.end() && existing->second) {
    SecondaryFlutterWindow* win = existing->second.get();
    win->ApplyPresentation(spec.title, spec.min_width, spec.min_height, spec.background_argb);
    if (spec.argument.has_value()) {
      win->DeliverArgument(*spec.argument);
    }
    win->ActivateWindow();
    if (reply) {
      reply(std::nullopt);
    }
    return;
  }

  auto window = std::make_unique<SecondaryFlutterWindow>(
      data_dir_, spec.id, spec.entrypoint, spec.argument, this, app_host_);
  window->SetQuitOnClose(false);
  window->SetPersistenceKey(spec.id);

  const unsigned int width = ClampWindowExtent(spec.initial_width, kDefaultSecondaryWidth);
  const unsigned int height = ClampWindowExtent(spec.initial_height, kDefaultSecondaryHeight);
  const std::wstring window_title = spec.title.value_or(L"Keeva");
  HMONITOR preferred_monitor = nullptr;
  if (main_window_ != nullptr && main_window_->GetHandle() != nullptr) {
    preferred_monitor = ::MonitorFromWindow(main_window_->GetHandle(), MONITOR_DEFAULTTONEAREST);
  }

  if (!window->Create(
          window_title, Win32Window::Point(10, 10), Win32Window::Size(width, height),
          preferred_monitor)) {
    if (reply) {
      reply("failed");
    }
    return;
  }

  SecondaryFlutterWindow* raw_window = window.get();
  open_secondary_.emplace(spec.id, std::move(window));
  raw_window->ApplyPresentation(
      spec.title, spec.min_width, spec.min_height, spec.background_argb);
  if (reply) {
    reply(std::nullopt);
  }
}

void WindowManager::RequestSecondaryClose(const std::string& id) {
  if (termination_draining_ || close_prompt_in_flight_.count(id) != 0) {
    return;
  }
  if (app_host_ != nullptr && app_host_->has_modal_dialog()) {
    return;
  }
  auto it = open_secondary_.find(id);
  if (it == open_secondary_.end() || !it->second) {
    return;
  }
  PlatformChannel* channel = it->second->channel();
  if (channel == nullptr) {
    DrainAndCloseSecondary(id, nullptr);
    return;
  }

  const std::string request_id = "win-close-" + std::to_string(++close_request_counter_);
  close_prompt_in_flight_.emplace(id, request_id);
  channel->InvokeRequestClose(request_id, "secondaryWindow", [this, id, request_id](bool approved) {
    auto prompt = close_prompt_in_flight_.find(id);
    if (prompt == close_prompt_in_flight_.end() || prompt->second != request_id) {
      return;
    }
    close_prompt_in_flight_.erase(prompt);
    if (!approved || termination_draining_) {
      return;
    }
    if (open_secondary_.count(id) != 0) {
      DrainAndCloseSecondary(id, nullptr);
    }
  });
}

void WindowManager::CloseAllSecondaryWindows() {
  PostManagerTask([this]() {
    auto pending = std::move(pending_reopens_);
    pending_reopens_.clear();
    close_prompt_in_flight_.clear();
    held_.RemoveAll();
    const auto ids = OrderedSecondaryIds();
    for (auto& [_, requests] : pending) {
      for (auto& request : requests) {
        if (request.reply) {
          request.reply("closing");
        }
      }
    }
    for (const auto& id : ids) {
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

  std::unique_ptr<SecondaryFlutterWindow> win = std::move(it->second);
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
    std::unique_ptr<SecondaryFlutterWindow> closing_win;
    if (drain_it != draining_secondary_.end()) {
      closing_win = std::move(drain_it->second);
      draining_secondary_.erase(drain_it);
    }

    if (closing_win) {
      HWND hwnd = closing_win->GetHandle();
      retiring_secondary_.push_back(std::move(closing_win));
      if (hwnd != nullptr) {
        ::PostMessageW(hwnd, kWmApprovedClose, 0, 0);
      }
      PostRetireFlush();
    }
  };

  if (channel == nullptr) {
    finish_drain();
    return;
  }
  channel->BeginWindowWillCloseDrain(finish_drain);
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
  SecondaryFlutterWindow* win = it->second.get();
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
  SecondaryFlutterWindow* win = it->second.get();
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
    SecondaryFlutterWindow* win = it->second.get();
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
  if (main_window_ != nullptr && main_window_->channel() != nullptr) {
    main_window_->channel()->BeginWindowWillCloseDrain([this]() { FinishTermination(); });
  } else {
    FinishTermination();
  }
}

void WindowManager::FinishTermination() {
  if (termination_reply_) {
    auto reply = std::move(termination_reply_);
    reply(std::nullopt);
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
  pending_termination_drains_ = 1;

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

  for (const auto& win : retiring_secondary_) {
    if (win && win->GetHandle() != nullptr) {
      ++pending_termination_drains_;
      drain_waiters_[win->window_id()].push_back([this]() { FinishOneTerminationDrain(); });
    }
  }

  FinishOneTerminationDrain();
}

}  // namespace keeva::win
