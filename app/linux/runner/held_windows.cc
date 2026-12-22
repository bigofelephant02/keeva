#include "held_windows.h"

#include <algorithm>
#include <unordered_set>

namespace keeva::linux_host {

std::vector<std::string> HeldSecondaryWindows::OrderedIds(
    const std::vector<std::string>& open_ids,
    const std::vector<std::string>& z_ordered_ids) {
  const std::unordered_set<std::string> open_set(open_ids.begin(), open_ids.end());
  std::vector<std::string> ordered;
  std::unordered_set<std::string> seen;

  for (const auto& id : z_ordered_ids) {
    if (open_set.count(id) != 0 && seen.insert(id).second) {
      ordered.push_back(id);
    }
  }

  std::vector<std::string> remaining;
  for (const auto& id : open_ids) {
    if (seen.insert(id).second) {
      remaining.push_back(id);
    }
  }
  std::sort(remaining.begin(), remaining.end());
  ordered.insert(ordered.end(), remaining.begin(), remaining.end());
  return ordered;
}

void HeldSecondaryWindows::BeginPrompt(
    const std::string& request_id,
    const std::string& id,
    uintptr_t handle_key,
    SecondaryWindowVisibility current_state) {
  auto it = pre_prompt_.find(id);
  if (it != pre_prompt_.end() &&
      it->second.request_id == request_id &&
      it->second.handle_key == handle_key) {
    return;
  }
  pre_prompt_[id] = PromptSnapshot{request_id, handle_key, current_state};
}

void HeldSecondaryWindows::FinishPrompt(
    const std::string& request_id,
    const std::string& id,
    bool approved) {
  if (approved) {
    return;
  }
  auto it = pre_prompt_.find(id);
  if (it != pre_prompt_.end() && it->second.request_id == request_id) {
    pre_prompt_.erase(it);
  }
}

void HeldSecondaryWindows::MarkHidden(
    const std::string& id,
    uintptr_t handle_key,
    SecondaryWindowVisibility current_state) {
  std::optional<PromptSnapshot> pending;
  auto prompt_it = pre_prompt_.find(id);
  if (prompt_it != pre_prompt_.end()) {
    pending = prompt_it->second;
    pre_prompt_.erase(prompt_it);
  }

  auto held_it = held_.find(id);
  if (held_it != held_.end() && held_it->second.handle_key == handle_key) {
    return;
  }

  SecondaryWindowVisibility chosen = current_state;
  if (pending.has_value() && pending->handle_key == handle_key) {
    chosen = pending->state;
  }
  held_[id] = HeldEntry{handle_key, chosen};
}

std::optional<SecondaryWindowVisibility> HeldSecondaryWindows::TakeRestoreState(
    const std::string& id,
    uintptr_t handle_key) {
  pre_prompt_.erase(id);
  auto it = held_.find(id);
  if (it == held_.end()) {
    return std::nullopt;
  }
  const HeldEntry entry = it->second;
  held_.erase(it);
  if (entry.handle_key != handle_key) {
    return std::nullopt;
  }
  return entry.state;
}

void HeldSecondaryWindows::Remove(const std::string& id) {
  pre_prompt_.erase(id);
  held_.erase(id);
}

void HeldSecondaryWindows::RemoveAll() {
  pre_prompt_.clear();
  held_.clear();
}

}  // namespace keeva::linux_host
