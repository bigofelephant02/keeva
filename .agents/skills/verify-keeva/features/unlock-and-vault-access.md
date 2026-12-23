# Unlock and vault access

Unlock and vault access lets a user open a local or recent KDBX vault from the welcome screen, unlock with a master password, optional keyfile, or biometric quick unlock, switch vaults, and recover from unavailable files or expired permissions.

## Sub-features

- `access-host-boundary` starts the real macOS host window, loads FRB, attaches UI bootstrap, reads window insets, and enforces unsupported control errors.
- `access-welcome` displays open and create actions when no recent vault is selected.
- `access-picker` switches between recent vaults and exposes read-only or unavailable badges.
- `access-password-keyfile` unlocks with master password and optional keyfile (`choose-key-file` / `clear-key-file`), surfacing inline errors on failure.
- `access-quick-unlock` displays biometric quick unlock when enrolled and falls back cleanly on cancel or failure without layout shift.
- `access-recovery` presents recovery actions (`reauthorize`, `retry`, `offline-cache`, `reselect`) when a vault is unreadable or permission is denied.

## How to get to it (user POV)

- Launch Keeva with no saved vaults to reach the welcome screen (`打开密码库…` / `新建密码库`).
- Launch Keeva with recent vaults to land on the unlock page for the startup target.
- Open the vault picker button at the top of the unlock card to switch vaults, open another file, or create a vault.

## Driving it with keeva_ctl

Preconditions:

- `keeva_ctl.py launch --run-id <run-id>` succeeded with fresh `synthetic.kdbx` (KDBX 4.1) and `with-key.kdbx` (KDBX 4.0) under `target/verify-keeva/runs/<run-id>/scratch/`.
- `keeva_ctl.py doctor --run-id <run-id>` returned `"ok": true`.
- No active user Keeva window is being driven concurrently.

- **Full mapped drive.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py drive --run-id <run-id> --feature unlock-and-vault-access --with-ui --with-shots --with-tests`. Exit code `0` confirms all three legs passed and writes `target/verify-keeva/evidence/<run-id>/unlock-and-vault-access-proof.json`.
- **Real macOS host window.** The `--with-ui` leg runs `make test-ui` against `app/integration_test/macos_host_test.dart`, verifying FRB attach/bootstrap, `accessView().phase`, `probeWindowInsets`, `setSecureInputActive(false)`, `setMenuItems({})`, and invalid window control argument errors (`invalidArgument`). Sanitized log lands in `unlock-and-vault-access-test-ui.log`.
- **Visual state proof.** The `--with-shots` leg renders `unlock-quick` and `unlock-current-read-only` via `app/test_shots/access_shots_test.dart` using `SFNS.ttf` and `PingFang.ttc`, saving 2x PNGs under `target/verify-keeva/evidence/<run-id>/shots/`.
- **Widget & core state machine proof.** The `--with-tests` leg runs `flutter test test/access_interaction_test.dart test/unlock_page_test.dart` and `cargo test --locked -p keeva_core --test access`. Stable UI handles exercised include `open`, `create`, `vault-trigger`, `password`, `toggle-password-visibility`, `unlock`, `choose-key-file`, `clear-key-file`, `quick-unlock`, `reauthorize`, `retry`, `offline-cache`, and `reselect`.
- **Optional full access shot set.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py shots --run-id <run-id> --file test_shots/access_shots_test.dart` to capture recovery, keyfile, long-path picker, narrow, and high-contrast variants.

## Gotchas

- `make test-ui` opens a real macOS foreground window and steals focus; inside a restricted sandbox it may fail to access `~/.fenv` (`Operation not permitted`), WindowServer, or Xcode signing and must be run outside the sandbox.
- `make test-ui` echoes expanded `--dart-define=SYNTHETIC_VAULT_B64=...` arguments; always inspect logs written by `keeva_ctl.py` (redacted) rather than dumping raw stdout.
- On macOS, `app/integration_test/macos_host_test.dart` currently covers the real host boundary only, not interactive password typing inside the live window.
- On macOS, `MainFlutterWindow` attaches `FlutterViewController` after `engine.run()`, so `macos_host_test.dart` includes a brief `setUpAll` settle delay so host attachment completes before `testWidgets` records baseline semantics handles.
- Never run `unlock-and-vault-access` with `--with-ui` in parallel with another `make test-ui` invocation because Keeva uses `~/Library/Application Support/keeva` and a fixed local IPC socket path.
- For `Keeva`'s password field (`Key('password')`), disabled state swaps its `ValueKey(acceptsPassword)` intentionally to avoid stale native accessibility identity; wait for the unlocked or idle state before re-querying it.
