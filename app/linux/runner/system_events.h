#ifndef RUNNER_SYSTEM_EVENTS_H_
#define RUNNER_SYSTEM_EVENTS_H_

#include <functional>
#include <string_view>
#include <vector>

typedef struct _GDBusConnection GDBusConnection;

namespace keeva::linux_host {

class SystemEventMonitor {
 public:
  using Callback = std::function<void(std::string_view event_name)>;

  SystemEventMonitor() = default;
  ~SystemEventMonitor();

  SystemEventMonitor(const SystemEventMonitor&) = delete;
  SystemEventMonitor& operator=(const SystemEventMonitor&) = delete;

  void Start(Callback on_event);
  void Stop();

 private:
  Callback on_event_;
  GDBusConnection* system_bus_ = nullptr;
  GDBusConnection* session_bus_ = nullptr;
  std::vector<unsigned int> system_subs_;
  std::vector<unsigned int> session_subs_;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_SYSTEM_EVENTS_H_
