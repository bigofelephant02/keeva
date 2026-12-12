#ifndef RUNNER_WEB_AUTH_H_
#define RUNNER_WEB_AUTH_H_

#include <windows.h>

#include <cstddef>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace keelune::win {

inline constexpr size_t kMaxWebAuthUrlBytes = 8192;
inline constexpr UINT kWebAuthTimeoutMs = 10 * 60 * 1000;
inline constexpr ULONG_PTR kCopyDataWebAuthCallbackMagic = 0x4B454C31u;

struct WebAuthOutcome {
  bool ok = false;
  std::string callback_url;
  std::string error_code;
};

bool IsValidCustomCallbackScheme(std::string_view scheme);
bool IsValidHttpsAuthUrl(std::string_view url);
std::optional<std::string> ExtractUriSchemeLower(std::string_view uri);
std::optional<std::string> ExtractCallbackUriFromArgs(const std::vector<std::string>& args);
std::vector<std::string> FilterOutCallbackUriArgs(const std::vector<std::string>& args);
bool ParseWebAuthCopyData(const COPYDATASTRUCT* cds, std::string* out_uri);
bool LaunchHttpsInDefaultBrowser(std::string_view url);

class WebAuthController {
 public:
  using Launcher = std::function<bool(std::string_view)>;

  explicit WebAuthController(Launcher launcher = nullptr);
  ~WebAuthController();

  WebAuthController(const WebAuthController&) = delete;
  WebAuthController& operator=(const WebAuthController&) = delete;

  void AttachTimers(std::function<void(UINT)> start_timer, std::function<void()> stop_timer);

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
  std::function<void(UINT)> start_timer_;
  std::function<void()> stop_timer_;
  std::optional<PendingRequest> active_;
};

}  // namespace keelune::win

#endif  // RUNNER_WEB_AUTH_H_
