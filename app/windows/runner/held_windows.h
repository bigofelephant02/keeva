#ifndef RUNNER_HELD_WINDOWS_H_
#define RUNNER_HELD_WINDOWS_H_

#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace keelune::win {

struct SecondaryWindowVisibility {
  bool visible = false;
  bool minimized = false;

  bool operator==(const SecondaryWindowVisibility& other) const {
    return visible == other.visible && minimized == other.minimized;
  }
};

// Tracks secondary-window pre-prompt and held visibility snapshots for multi-window quit coordination.
class HeldSecondaryWindows {
 public:
  static std::vector<std::string> OrderedIds(
      const std::vector<std::string>& open_ids,
      const std::vector<std::string>& z_ordered_ids);

  void BeginPrompt(
      const std::string& request_id,
      const std::string& id,
      uintptr_t handle_key,
      SecondaryWindowVisibility current_state);

  void FinishPrompt(
      const std::string& request_id,
      const std::string& id,
      bool approved);

  void MarkHidden(
      const std::string& id,
      uintptr_t handle_key,
      SecondaryWindowVisibility current_state);

  std::optional<SecondaryWindowVisibility> TakeRestoreState(
      const std::string& id,
      uintptr_t handle_key);

  void Remove(const std::string& id);
  void RemoveAll();

 private:
  struct PromptSnapshot {
    std::string request_id;
    uintptr_t handle_key = 0;
    SecondaryWindowVisibility state;
  };

  struct HeldEntry {
    uintptr_t handle_key = 0;
    SecondaryWindowVisibility state;
  };

  std::unordered_map<std::string, PromptSnapshot> pre_prompt_;
  std::unordered_map<std::string, HeldEntry> held_;
};

}  // namespace keelune::win

#endif  // RUNNER_HELD_WINDOWS_H_
