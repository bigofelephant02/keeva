#include "window_manager.h"

#include <algorithm>
#include <utility>

#include "secondary_window.h"

namespace keeva::linux_host {

namespace {

constexpr double kDefaultSecondaryWidth = 880.0;
constexpr double kDefaultSecondaryHeight = 620.0;

}  // namespace

WindowManager::WindowManager() = default;

WindowManager::~WindowManager() {
  OnMainWindowDestroyed();
}

void WindowManager::SetMainHost(PlatformWindowHost* host, PlatformChannel* channel) {
  main_host_ = host;
  main_channel_ = channel;
}

void WindowManager::OnMainWindowDestroyed() {
  auto pending = std::move(pending_reopens_);
  pending_reopens_.clear();
  drain_waiters_.clear();
  close_prompt_in_flight_.clear();
  held_.RemoveAll();
  termination_reply_ = nullptr;

  auto open = std::move(open_secondary_);
  auto draining = std::move(draining_secondary_);
  open_secondary_.clear();
  draining_secondary_.clear();
  main_host_ = nullptr;
  main_channel_ = nullptr;

  for (auto& [_, win] : open) {
    win->Destroy();
  }
  for (auto& [_, win] : draining) {
    win->Destroy();
  }
  for (auto& [_, requests] : pending) {
    for (auto& req : requests) {
      if (req.reply) req.reply(std::nullopt, "closing");
    }
  }
}

void WindowManager::OnSecondaryWindowDestroyed(
    const std::string& id, SecondaryFlutterWindow* window) {
  held_.Remove(id);
  close_prompt_in_flight_.erase(id);
  if (main_channel_ != nullptr) {
    main_channel_->CancelSecondaryWindowDrain(id);
  }
  auto open = open_secondary_.find(id);
  if (open != open_secondary_.end() && open->second.get() == window) {
    open_secondary_.erase(open);
  }
  auto draining = draining_secondary_.find(id);
  if (draining != draining_secondary_.end() && draining->second.get() == window) {
    draining_secondary_.erase(draining);
  }
  auto waiters = drain_waiters_.extract(id);
  auto reopens = pending_reopens_.extract(id);
  if (!waiters.empty()) {
    for (auto& w : waiters.mapped()) {
      if (w) w();
    }
  }
  if (!reopens.empty()) {
    for (auto& req : reopens.mapped()) {
      OpenSecondaryWindow(std::move(req.spec), std::move(req.reply));
    }
  }
}

std::optional<WindowChromeInsets> WindowManager::GetSecondaryChromeInsets(
    const std::string& id) const {
  auto found = open_secondary_.find(id);
  if (found == open_secondary_.end()) {
    return std::nullopt;
  }
  return found->second->ComputeChromeInsets();
}

void WindowManager::NotifySecondaryInsetsChanged(const std::string& id) {
  if (auto insets = GetSecondaryChromeInsets(id)) {
    if (main_channel_ != nullptr) {
      main_channel_->EmitWindowInsetsChanged(id, *insets);
    }
  }
}

bool WindowManager::StartSecondaryWindowDrag(const std::string& id) {
  auto found = open_secondary_.find(id);
  if (found == open_secondary_.end()) {
    return false;
  }
  found->second->StartWindowDrag();
  return true;
}

bool WindowManager::PerformSecondaryWindowControl(
    const std::string& id, std::string_view action) {
  auto found = open_secondary_.find(id);
  return found != open_secondary_.end() && found->second->PerformWindowControl(action);
}

bool WindowManager::PerformSecondaryTitlebarDoubleClick(const std::string& id) {
  auto found = open_secondary_.find(id);
  if (found == open_secondary_.end()) {
    return false;
  }
  found->second->PerformTitlebarDoubleClick();
  return true;
}

bool WindowManager::ApplySecondaryPresentation(
    const std::string& id,
    const std::optional<std::string>& title,
    std::optional<double> min_width,
    std::optional<double> min_height,
    std::optional<uint32_t> background_argb) {
  auto found = open_secondary_.find(id);
  if (found == open_secondary_.end()) {
    return false;
  }
  found->second->ApplyPresentation(title, min_width, min_height, background_argb);
  return true;
}

void WindowManager::OpenSecondaryWindow(
    OpenWindowSpec spec,
    std::function<void(std::optional<int64_t>, std::optional<std::string>)> reply) {
  if (!reply) {
    return;
  }
  if (main_host_ == nullptr || main_host_->GetEngine() == nullptr || termination_draining_) {
    reply(std::nullopt, "failed");
    return;
  }
  if (draining_secondary_.count(spec.id) != 0) {
    pending_reopens_[spec.id].push_back(PendingOpenRequest{std::move(spec), std::move(reply)});
    return;
  }
  auto existing = open_secondary_.find(spec.id);
  if (existing != open_secondary_.end()) {
    existing->second->Activate();
    if (spec.argument.has_value() && main_channel_ != nullptr) {
      main_channel_->DeliverWindowArgument(spec.id, *spec.argument);
    }
    reply(existing->second->view_id(), std::nullopt);
    return;
  }
  OpenSecondaryWindowNow(std::move(spec), std::move(reply));
}

void WindowManager::OpenSecondaryWindowNow(
    OpenWindowSpec spec,
    std::function<void(std::optional<int64_t>, std::optional<std::string>)> reply) {
  auto win = std::make_unique<SecondaryFlutterWindow>(main_host_->GetEngine(), spec.id, this);
  const double width = spec.initial_width.value_or(kDefaultSecondaryWidth);
  const double height = spec.initial_height.value_or(kDefaultSecondaryHeight);
  if (!win->Create(spec.title, width, height, spec.min_width, spec.min_height, spec.background_argb)) {
    reply(std::nullopt, "failed");
    return;
  }
  const int64_t view_id = win->view_id();
  const std::string id = spec.id;
  open_secondary_.emplace(id, std::move(win));
  if (spec.argument.has_value() && main_channel_ != nullptr) {
    main_channel_->DeliverWindowArgument(id, *spec.argument);
  }
  reply(view_id, std::nullopt);
}

void WindowManager::RequestSecondaryClose(const std::string& id) {
  if (main_channel_ == nullptr || open_secondary_.count(id) == 0 ||
      close_prompt_in_flight_.count(id) != 0) {
    return;
  }
  const std::string req_id = "sec-close-" + std::to_string(++close_request_counter_);
  close_prompt_in_flight_.emplace(id, req_id);
  main_channel_->InvokeRequestClose(
      req_id, "secondaryWindow",
      [this, id, req_id](bool approved) {
        auto it = close_prompt_in_flight_.find(id);
        if (it != close_prompt_in_flight_.end() && it->second == req_id) {
          close_prompt_in_flight_.erase(it);
        }
        if (approved) {
          DrainAndCloseSecondary(id, nullptr);
        }
      },
      id);
}

void WindowManager::DrainAndCloseSecondary(const std::string& id, std::function<void()> on_done) {
  if (on_done) {
    drain_waiters_[id].push_back(std::move(on_done));
  }
  auto draining = draining_secondary_.find(id);
  if (draining != draining_secondary_.end()) {
    return;
  }
  auto open = open_secondary_.find(id);
  if (open == open_secondary_.end()) {
    auto waiters = drain_waiters_.extract(id);
    if (!waiters.empty()) {
      for (auto& w : waiters.mapped()) {
        if (w) w();
      }
    }
    return;
  }
  auto win = std::move(open->second);
  open_secondary_.erase(open);
  const int64_t view_id = win->view_id();
  win->Hide();
  draining_secondary_.emplace(id, std::move(win));

  if (main_channel_ == nullptr) {
    auto it = draining_secondary_.find(id);
    if (it != draining_secondary_.end()) {
      it->second->CompleteApprovedClose();
    }
    return;
  }
  main_channel_->BeginSecondaryWindowDrain(id, view_id, [this, id]() {
    auto it = draining_secondary_.find(id);
    if (it != draining_secondary_.end()) {
      it->second->CompleteApprovedClose();
    }
  });
}

void WindowManager::CloseAllSecondaryWindows() {
  std::vector<std::string> ids;
  ids.reserve(open_secondary_.size());
  for (const auto& [id, _] : open_secondary_) {
    ids.push_back(id);
  }
  for (const auto& id : ids) {
    DrainAndCloseSecondary(id, nullptr);
  }
}

void WindowManager::HideAllSecondaryWindows() {
  capture_hidden_ids_.clear();
  for (auto& [id, win] : open_secondary_) {
    if (win && win->is_visible()) {
      capture_hidden_ids_.push_back(id);
      win->Hide();
    }
  }
}

void WindowManager::RestoreAllSecondaryWindows() {
  for (const auto& id : capture_hidden_ids_) {
    auto it = open_secondary_.find(id);
    if (it != open_secondary_.end() && it->second) {
      it->second->ShowIfAllowed();
    }
  }
  capture_hidden_ids_.clear();
}

void WindowManager::BeginMainCloseCoordination(const std::string& kind) {
  if (main_channel_ == nullptr || termination_draining_) {
    return;
  }
  main_channel_->BeginCloseCoordination(kind, OrderedSecondaryIds());
}

std::vector<std::string> WindowManager::OrderedSecondaryIds() const {
  std::vector<std::string> open_ids;
  open_ids.reserve(open_secondary_.size());
  for (const auto& [id, _] : open_secondary_) {
    open_ids.push_back(id);
  }
  return HeldSecondaryWindows::OrderedIds(open_ids, {});
}

void WindowManager::PromptWindowClose(
    const std::string& request_id,
    const std::string& window_id,
    const std::string& scope,
    std::function<void(std::optional<bool>, std::optional<std::string>)> reply) {
  if (!reply || main_channel_ == nullptr) {
    if (reply) reply(std::nullopt, "failed");
    return;
  }
  if (window_id == "main") {
    main_channel_->InvokeRequestClose(
        request_id, scope,
        [reply = std::move(reply)](bool approved) { reply(approved, std::nullopt); });
    return;
  }
  auto it = open_secondary_.find(window_id);
  if (it == open_secondary_.end()) {
    reply(true, std::nullopt);
    return;
  }
  const uintptr_t handle_key = reinterpret_cast<uintptr_t>(it->second.get());
  held_.BeginPrompt(
      request_id, window_id, handle_key,
      SecondaryWindowVisibility{it->second->is_visible(), it->second->is_minimized()});
  it->second->Activate();
  main_channel_->InvokeRequestClose(
      request_id, scope,
      [this, request_id, window_id, reply = std::move(reply)](bool approved) {
        held_.FinishPrompt(request_id, window_id, approved);
        reply(approved, std::nullopt);
      },
      window_id);
}

std::optional<std::string> WindowManager::HideSecondaryWindow(const std::string& window_id) {
  auto it = open_secondary_.find(window_id);
  if (it == open_secondary_.end()) {
    return std::nullopt;
  }
  const uintptr_t handle_key = reinterpret_cast<uintptr_t>(it->second.get());
  held_.MarkHidden(
      window_id, handle_key,
      SecondaryWindowVisibility{it->second->is_visible(), it->second->is_minimized()});
  it->second->Hide();
  return std::nullopt;
}

void WindowManager::RestoreSecondaryWindows(const std::vector<std::string>& window_ids) {
  for (const auto& id : window_ids) {
    auto it = open_secondary_.find(id);
    if (it == open_secondary_.end()) {
      continue;
    }
    const uintptr_t handle_key = reinterpret_cast<uintptr_t>(it->second.get());
    if (auto state = held_.TakeRestoreState(id, handle_key)) {
      if (state->visible && !state->minimized) {
        it->second->Activate();
      } else if (state->visible) {
        it->second->ShowIfAllowed();
      }
    }
  }
}

void WindowManager::CompleteTermination(
    const std::vector<std::string>& close_window_ids,
    std::function<void(std::optional<std::string>)> reply) {
  if (termination_draining_) {
    if (reply) reply("failed");
    return;
  }
  termination_draining_ = true;
  termination_reply_ = std::move(reply);
  pending_termination_drains_ = 0;

  std::vector<std::string> targets;
  for (const auto& id : close_window_ids) {
    if (open_secondary_.count(id) != 0 || draining_secondary_.count(id) != 0) {
      targets.push_back(id);
    }
  }
  if (targets.empty()) {
    FinishTermination();
    return;
  }
  pending_termination_drains_ = static_cast<int>(targets.size());
  for (const auto& id : targets) {
    DrainAndCloseSecondary(id, [this]() { FinishOneTerminationDrain(); });
  }
}

void WindowManager::FinishOneTerminationDrain() {
  if (pending_termination_drains_ > 0) {
    --pending_termination_drains_;
  }
  if (pending_termination_drains_ == 0) {
    FinishTermination();
  }
}

void WindowManager::FinishTermination() {
  auto reply = std::move(termination_reply_);
  termination_reply_ = nullptr;
  if (main_channel_ == nullptr) {
    if (reply) reply(std::nullopt);
    if (main_host_ != nullptr) {
      main_host_->CompleteApprovedClose();
    }
    return;
  }
  main_channel_->BeginWindowDrain("applicationWillTerminate", [this, reply = std::move(reply)]() {
    if (reply) reply(std::nullopt);
    if (main_host_ != nullptr) {
      main_host_->CompleteApprovedClose();
    }
  });
}

}  // namespace keeva::linux_host
