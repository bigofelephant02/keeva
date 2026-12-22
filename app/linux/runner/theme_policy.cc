#include "theme_policy.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <locale>
#include <sstream>

namespace keeva::linux_host {

namespace {

bool EndsWithCaseInsensitive(std::string_view value, std::string_view suffix) {
  if (value.size() < suffix.size()) {
    return false;
  }
  const size_t offset = value.size() - suffix.size();
  for (size_t i = 0; i < suffix.size(); ++i) {
    const unsigned char a = static_cast<unsigned char>(value[offset + i]);
    const unsigned char b = static_cast<unsigned char>(suffix[i]);
    if (std::tolower(a) != std::tolower(b)) {
      return false;
    }
  }
  return true;
}

}  // namespace

bool ResolveLinuxDarkPreference(
    std::optional<uint32_t> portal_color_scheme,
    std::optional<std::string_view> gsettings_color_scheme,
    std::optional<bool> gtk_prefer_dark,
    std::optional<std::string_view> gtk_theme_name) {
  if (portal_color_scheme.has_value()) {
    if (*portal_color_scheme == 1u) {
      return true;
    }
    if (*portal_color_scheme == 2u) {
      return false;
    }
  }
  if (gsettings_color_scheme.has_value()) {
    if (*gsettings_color_scheme == "prefer-dark") {
      return true;
    }
    if (*gsettings_color_scheme == "prefer-light") {
      return false;
    }
  }
  if (gtk_prefer_dark.has_value()) {
    return *gtk_prefer_dark;
  }
  if (gtk_theme_name.has_value() && EndsWithCaseInsensitive(*gtk_theme_name, "-dark")) {
    return true;
  }
  return false;
}

std::string BuildFlutterSettingsJson(
    double text_scale_factor,
    bool always_use_24_hour_format,
    bool is_dark) {
  const double clamped_scale =
      std::isfinite(text_scale_factor) ? std::clamp(text_scale_factor, 0.5, 4.0) : 1.0;
  std::ostringstream out;
  out.imbue(std::locale::classic());
  out << "{\"textScaleFactor\":" << clamped_scale
      << ",\"alwaysUse24HourFormat\":" << (always_use_24_hour_format ? "true" : "false")
      << ",\"platformBrightness\":\"" << (is_dark ? "dark" : "light") << "\"}";
  return out.str();
}

}  // namespace keeva::linux_host
