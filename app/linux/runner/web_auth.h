#ifndef RUNNER_WEB_AUTH_H_
#define RUNNER_WEB_AUTH_H_

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace keeva::linux_host {

inline constexpr size_t kMaxWebAuthUrlBytes = 16 * 1024;
inline constexpr uint32_t kWebAuthTimeoutMs = 180000;

struct WebAuthOutcome {
  bool ok = false;
  std::string callback_uri;
  std::string error_code;
};

bool IsValidCustomCallbackScheme(std::string_view scheme);
bool IsValidHttpsAuthUrl(std::string_view url);
std::optional<std::string> ExtractUriSchemeLower(std::string_view uri);
std::optional<std::string> ExtractCallbackUriFromArgs(const std::vector<std::string>& args);
std::vector<std::string> FilterOutCallbackUriArgs(const std::vector<std::string>& args);

bool LaunchHttpsInDefaultBrowser(std::string_view url);

class WebAuthController {
 public:
  using Launcher = std::function<bool(std::string_view auth_url)>;

  explicit WebAuthController(Launcher launcher = nullptr);
  ~WebAuthController();

  WebAuthController(const WebAuthController&) = delete;
  WebAuthController& operator=(const WebAuthController&) = delete;

  void AttachTimers(
      std::function<void(uint32_t timeout_ms)> start_timer,
      std::function<void()> stop_timer);

  void Start(
      std::string_view auth_url,
      std::string_view callback_scheme,
      std::function<void(WebAuthOutcome)> completion);

  bool HandleCallbackUri(std::string uri);
  void OnTimeout();
  void CancelActive();

  bool has_active() const { return active_.has_value(); }

 private:
  struct PendingRequest {
    std::string callback_scheme_lower;
    std::function<void(WebAuthOutcome)> completion;
  };

  Launcher launcher_;
  std::function<void(uint32_t)> start_timer_;
  std::function<void()> stop_timer_;
  std::optional<PendingRequest> active_;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_WEB_AUTH_H_
