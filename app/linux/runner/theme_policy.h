#ifndef RUNNER_THEME_POLICY_H_
#define RUNNER_THEME_POLICY_H_

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

namespace keeva::linux_host {

bool ResolveLinuxDarkPreference(
    std::optional<uint32_t> portal_color_scheme,
    std::optional<std::string_view> gsettings_color_scheme,
    std::optional<bool> gtk_prefer_dark,
    std::optional<std::string_view> gtk_theme_name);

std::string BuildFlutterSettingsJson(
    double text_scale_factor,
    bool always_use_24_hour_format,
    bool is_dark);

}  // namespace keeva::linux_host

#endif  // RUNNER_THEME_POLICY_H_
