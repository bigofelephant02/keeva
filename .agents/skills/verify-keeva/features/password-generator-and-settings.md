# Password generator and settings

Password generator and settings lets a user generate CSPRNG random passwords or memorable passphrases from standalone or draft entry points, copy or fill candidates, and configure appearance, security timers, browser autofill, diagnostics, and vault-specific credentials/history retention.

## Sub-features

- `generator-modes` switches between random password and passphrase modes with configurable length, word count, separator, and character exclusions.
- `generator-actions` regenerates candidates, copies via owned clipboard, or fills directly into an active draft (`generator-use`).
- `settings-categories` navigates Appearance, Security, Autofill (desktop), Advanced/Diagnostics, General (vault), and Credentials categories.
- `settings-appearance` switches color palettes, light/dark/high-contrast modes, surface material, and icon packs.
- `settings-security-diagnostics` configures idle lock, screen-sleep lock, clipboard timeout, quick unlock toggle, and diagnostic log clear/export confirmations.

## How to get to it (user POV)

- Open the password generator from the unlock screen (`app-generator`), workspace navigation (`workspace-generator`), or draft editor password field (`draft-generate-password`).
- Open settings from the app shell (`app-settings`) or workspace navigation.

## Driving it with keeva_ctl

Preconditions:

- `keeva_ctl.py launch --run-id <run-id>` and `keeva_ctl.py doctor --run-id <run-id>` both passed.
- System fonts (`SFNS.ttf`, `PingFang.ttc`) are present for `test_shots`.

- **Visual + test drive.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py drive --run-id <run-id> --feature password-generator-and-settings --with-shots --with-tests`. Exit code `0` writes `password-generator-and-settings-proof.json` and PNGs for desktop settings categories plus random/phrase generator views.
- **Optional real host check.** Add `--with-ui` to run `make test-ui` on macOS as well.
- **Stable handles.** Generator uses `app-generator`, `workspace-generator`, `draft-generate-password`, `password-generator`, `generator-candidate`, `generator-regenerate`, `generator-copy`, `generator-use`, `generator-length`, `generator-words`, `generator-separator`, `generator-exclude-similar`, `generator-excluded`, and `generator-close`. Settings uses `app-settings`, `settings-category-appearance`, `settings-category-security`, `settings-category-autofill`, `settings-category-advanced`, `settings-category-general`, `settings-category-credentials`, `library-settings-history-count`, `library-credentials-save`, `settings-idle`, `settings-clipboard-time`, and `diagnostics-clear`.
- **Behavioral tests.** The `--with-tests` leg runs `flutter test test/generator_test.dart test/app_settings_test.dart`.
- **Optional Chrome extension check.** When verifying browser autofill settings end-to-end with the extension contract, run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py secondary --run-id <run-id> --surface extension`.

## Gotchas

- `generator-use` is only rendered when the generator is opened from a draft editor; standalone mode hides the footer fill button.
- Desktop includes the `autofill` settings category; mobile layouts omit it.
- Diagnostic logging defaults to off and must never log unredacted fields or credentials.
- Settings shots cover `desktop`, `minimum-text130`, and `phone` variants; narrow or high-contrast regressions require running `shots --file test_shots/settings_shots_test.dart` without `--name`.
