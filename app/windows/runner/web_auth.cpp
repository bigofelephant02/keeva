#include "web_auth.h"

#include <shellapi.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <cstring>
#include <utility>

#include "utils.h"

namespace keelune::win {

namespace {

bool IsAsciiAlpha(unsigned char ch) {
  return (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z');
}

bool IsAsciiDigit(unsigned char ch) {
  return ch >= '0' && ch <= '9';
}

char ToAsciiLower(unsigned char ch) {
  if (ch >= 'A' && ch <= 'Z') {
    return static_cast<char>(ch + ('a' - 'A'));
  }
  return static_cast<char>(ch);
}

std::string AsciiLower(std::string_view input) {
  std::string out;
  out.reserve(input.size());
  for (const unsigned char ch : input) {
    out.push_back(ToAsciiLower(ch));
  }
  return out;
}

bool HasControlOrWhitespace(std::string_view text) {
  for (const unsigned char ch : text) {
    if (ch <= 0x20 || ch == 0x7F) {
      return true;
    }
  }
  return false;
}

bool IsSchemeChar(unsigned char ch) {
  return IsAsciiAlpha(ch) || IsAsciiDigit(ch) || ch == '+' || ch == '-' || ch == '.';
}

bool IsBlockedCallbackScheme(std::string_view lower_scheme) {
  constexpr std::array<std::string_view, 7> kBlocked = {
      "http", "https", "file", "data", "javascript", "about", "blob",
  };
  for (const auto blocked : kBlocked) {
    if (lower_scheme == blocked) {
      return true;
    }
  }
  return false;
}

}  // namespace

bool IsValidCustomCallbackScheme(std::string_view scheme) {
  if (scheme.empty() || !IsAsciiAlpha(static_cast<unsigned char>(scheme.front()))) {
    return false;
  }
  for (size_t i = 1; i < scheme.size(); ++i) {
    if (!IsSchemeChar(static_cast<unsigned char>(scheme[i]))) {
      return false;
    }
  }
  return !IsBlockedCallbackScheme(AsciiLower(scheme));
}

bool IsValidHttpsAuthUrl(std::string_view url) {
  if (url.empty() || url.size() > kMaxWebAuthUrlBytes || HasControlOrWhitespace(url)) {
    return false;
  }
  constexpr std::string_view kPrefix = "https://";
  if (url.size() <= kPrefix.size()) {
    return false;
  }
  for (size_t i = 0; i < kPrefix.size(); ++i) {
    if (ToAsciiLower(static_cast<unsigned char>(url[i])) != kPrefix[i]) {
      return false;
    }
  }
  const std::string_view rest = url.substr(kPrefix.size());
  size_t host_end = rest.find_first_of("/?#");
  const std::string_view authority =
      host_end == std::string_view::npos ? rest : rest.substr(0, host_end);
  if (authority.empty()) {
    return false;
  }
  const size_t colon = authority.find(':');
  const std::string_view host =
      colon == std::string_view::npos ? authority : authority.substr(0, colon);
  return !host.empty();
}

std::optional<std::string> ExtractUriSchemeLower(std::string_view uri) {
  if (uri.empty() || uri.size() > kMaxWebAuthUrlBytes || HasControlOrWhitespace(uri)) {
    return std::nullopt;
  }
  const size_t colon = uri.find(':');
  if (colon == std::string_view::npos || colon == 0) {
    return std::nullopt;
  }
  const std::string_view scheme = uri.substr(0, colon);
  if (!IsAsciiAlpha(static_cast<unsigned char>(scheme.front()))) {
    return std::nullopt;
  }
  for (size_t i = 1; i < scheme.size(); ++i) {
    if (!IsSchemeChar(static_cast<unsigned char>(scheme[i]))) {
      return std::nullopt;
    }
  }
  return AsciiLower(scheme);
}

std::optional<std::string> ExtractCallbackUriFromArgs(const std::vector<std::string>& args) {
  for (const auto& arg : args) {
    auto scheme = ExtractUriSchemeLower(arg);
    if (scheme.has_value() && IsValidCustomCallbackScheme(*scheme)) {
      return arg;
    }
  }
  return std::nullopt;
}

std::vector<std::string> FilterOutCallbackUriArgs(const std::vector<std::string>& args) {
  std::vector<std::string> filtered;
  filtered.reserve(args.size());
  for (const auto& arg : args) {
    auto scheme = ExtractUriSchemeLower(arg);
    if (scheme.has_value() && IsValidCustomCallbackScheme(*scheme)) {
      continue;
    }
    filtered.push_back(arg);
  }
  return filtered;
}

bool ParseWebAuthCopyData(const COPYDATASTRUCT* cds, std::string* out_uri) {
  if (out_uri != nullptr) {
    SecureWipe(*out_uri);
  }
  if (cds == nullptr || cds->dwData != kCopyDataWebAuthCallbackMagic ||
      cds->lpData == nullptr || cds->cbData == 0 ||
      cds->cbData > kMaxWebAuthUrlBytes) {
    return false;
  }
  std::string candidate(static_cast<const char*>(cds->lpData), cds->cbData);
  const auto scheme = ExtractUriSchemeLower(candidate);
  if (!scheme.has_value() || !IsValidCustomCallbackScheme(*scheme)) {
    SecureWipe(candidate);
    return false;
  }
  if (out_uri != nullptr) {
    *out_uri = std::move(candidate);
  } else {
    SecureWipe(candidate);
  }
  return true;
}

bool LaunchHttpsInDefaultBrowser(std::string_view url) {
  if (!IsValidHttpsAuthUrl(url)) {
    return false;
  }
  auto wide = Utf16FromUtf8(url);
  if (!wide.has_value()) {
    return false;
  }
  const HINSTANCE result =
      ::ShellExecuteW(nullptr, L"open", wide->c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  SecureWipe(*wide);
  return reinterpret_cast<INT_PTR>(result) > 32;
}

WebAuthController::WebAuthController(Launcher launcher)
    : launcher_(launcher ? std::move(launcher) : Launcher(LaunchHttpsInDefaultBrowser)) {}

WebAuthController::~WebAuthController() {
  CancelActive();
}

void WebAuthController::AttachTimers(
    std::function<void(UINT)> start_timer, std::function<void()> stop_timer) {
  start_timer_ = std::move(start_timer);
  stop_timer_ = std::move(stop_timer);
}

void WebAuthController::Start(
    std::string_view auth_url,
    std::string_view callback_scheme,
    std::function<void(WebAuthOutcome)> completion) {
  if (!completion) {
    return;
  }
  if (!IsValidCustomCallbackScheme(callback_scheme) || !IsValidHttpsAuthUrl(auth_url)) {
    completion(WebAuthOutcome{false, "", "invalid_request"});
    return;
  }
  if (active_.has_value()) {
    completion(WebAuthOutcome{false, "", "failed"});
    return;
  }
  active_ = PendingRequest{AsciiLower(callback_scheme), std::move(completion)};
  if (start_timer_) {
    start_timer_(kWebAuthTimeoutMs);
  }
  const bool launched = launcher_ ? launcher_(auth_url) : false;
  if (!launched && active_.has_value()) {
    auto req = std::move(*active_);
    active_.reset();
    if (stop_timer_) {
      stop_timer_();
    }
    if (req.completion) {
      req.completion(WebAuthOutcome{false, "", "failed"});
    }
  }
}

bool WebAuthController::HandleCallbackUri(std::string uri) {
  if (!active_.has_value()) {
    SecureWipe(uri);
    return false;
  }
  const auto scheme = ExtractUriSchemeLower(uri);
  if (!scheme.has_value() || *scheme != active_->callback_scheme_lower) {
    SecureWipe(uri);
    return false;
  }
  auto req = std::move(*active_);
  active_.reset();
  if (stop_timer_) {
    stop_timer_();
  }
  if (req.completion) {
    req.completion(WebAuthOutcome{true, std::move(uri), ""});
  } else {
    SecureWipe(uri);
  }
  return true;
}

void WebAuthController::OnTimeout() {
  if (!active_.has_value()) {
    return;
  }
  auto req = std::move(*active_);
  active_.reset();
  if (stop_timer_) {
    stop_timer_();
  }
  if (req.completion) {
    req.completion(WebAuthOutcome{false, "", "failed"});
  }
}

void WebAuthController::CancelActive() {
  if (!active_.has_value()) {
    return;
  }
  auto req = std::move(*active_);
  active_.reset();
  if (stop_timer_) {
    stop_timer_();
  }
  if (req.completion) {
    req.completion(WebAuthOutcome{false, "", "cancelled"});
  }
}

}  // namespace keelune::win
