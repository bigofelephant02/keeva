# Remote sources and offline cache

Remote sources and offline cache lets a user open the unified vault picker, add or manage WebDAV and Dropbox connections, browse remote directories, create a vault on a remote folder, re-authorize expired connections, and unlock an encrypted read-only offline cache when network access fails.

## Sub-features

- `remote-picker` opens the unified local + remote connection picker from welcome or unlock pages.
- `remote-webdav-form` enters connection name, HTTPS URL, username, and password with loading and error states.
- `remote-dropbox-entry` exposes Dropbox OAuth connection entry (including custom App Key fallback when built-in key is disabled).
- `remote-browse-create` navigates remote folders, selects a vault or empty-folder target, and picks storage location during vault creation.
- `remote-recovery-offline` handles expired authorization (`reauthorize`), network failure (`retry`), and encrypted read-only offline cache (`offline-cache`).

## How to get to it (user POV)

- Click `打开密码库…` (`open`) on welcome or choose open from the vault picker (`vault-trigger`).
- Choose WebDAV (`add-webdav`) or Dropbox (`add-dropbox`) in the unified picker, or pick a storage location (`create-location-trigger`) inside the create-vault flow.
- On an expired or offline remote recent vault, trigger `reauthorize`, `retry`, or `offline-cache` from the recovery card.

## Driving it with keeva_ctl

Preconditions:

- `keeva_ctl.py launch --run-id <run-id>` and `keeva_ctl.py doctor --run-id <run-id>` both passed.
- Never use real WebDAV URLs, real Dropbox OAuth tokens, or `.env` App Keys during verification; use synthetic fixtures and `https://dav.example.test/vaults/`.

- **Visual + test drive.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py drive --run-id <run-id> --feature remote-sources-and-offline-cache --with-shots --with-tests`. Exit code `0` writes `remote-sources-and-offline-cache-proof.json` and picker/chooser/welcome PNGs under `target/verify-keeva/evidence/<run-id>/shots/`.
- **Optional real host check.** Add `--with-ui` to verify macOS host boundary alongside remote tests.
- **Stable handles.** Drive via `open`, `add-webdav`, `add-dropbox`, `webdav-name`, `webdav-url`, `webdav-username`, `webdav-password`, `webdav-submit`, `webdav-cancel`, `remote-back`, `remote-close`, `remote-use-folder`, `reauthorize`, `retry`, `offline-cache`, and `create-location-trigger`.
- **Behavioral tests.** The `--with-tests` leg runs `flutter test test/remote_sources_test.dart` and `cargo test --locked -p keeva_core --test flow remote_sources`.
- **Extended shot capture.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py shots --run-id <run-id> --file test_shots/remote_sources_shots_test.dart --name "远端授权与网络恢复 / desktop-ocean-light"` to inspect auth-expired and network-unavailable recovery screens.

## Gotchas

- `remote_sources_shots_test.dart` renders every color style, mode, and surface when run unfiltered and can produce hundreds of PNGs; pass `--name` when iterating on one flow.
- All remote HTTPS traffic belongs to `keeva_facade`; tests must never hit live external servers or disable TLS certificate checks in production code.
- Offline cache opens strictly read-only (`WriteRestrictionView.offlineCache`); verify write actions remain blocked in offline views.
- Dropbox built-in App Key comes from local `.env` (gitignored and forbidden to read in verification runs). Test the unconfigured fallback using synthetic state or fixtures.
