# Keeva verification map

This directory is the maintained source for verifying user-facing behavior in Keeva. Read this index before driving the app, then follow the matching feature file.

## Baseline preconditions

- Run on macOS (`Darwin arm64`) with `fenv` / `flutter` / `dart` / `cargo` / `python3` / `xcodebuild` installed.
- Generate fresh synthetic KDBX fixtures into `target/verify-keeva/runs/<run-id>/scratch/` via `keeva_ctl.py launch --run-id <run-id>`.
- Pass `keeva_ctl.py doctor --run-id <run-id>` with `"ok": true` before driving.
- Never open real vaults, never read `.env` / `.signing.env` / keystores, and never run two `make test-ui` sessions concurrently.
- Set `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'` when Cargo needs the mirror config.

## Driving conventions

- Start from the baseline synthetic fixtures (`synthetic.kdbx` KDBX 4.1 and `with-key.kdbx` KDBX 4.0).
- Prefer stable Flutter keys (`const Key(...)` / `ValueKey(...)`) listed in each feature file over coordinates or tab order.
- Treat `keeva_ctl.py` commands as literal invocations.
- Keep disposable scratch fixtures under `target/verify-keeva/runs/<run-id>/scratch/`.
- Keep durable proof artifacts under `target/verify-keeva/evidence/<run-id>/` (or `target/shots/` for full `make shots`).
- Run `keeva_ctl.py cleanup --run-id <run-id>` after both passing and failed runs; never delete evidence during cleanup.

## Proof and skip reporting

- Capture both the action and the resulting state (2x PNGs plus sanitized logs and JSON proof manifest).
- Redact `--dart-define=SYNTHETIC_VAULT_B64=...` and `--dart-define=COMPOUND_FIXTURE_B64=...` before writing logs.
- Report honestly what `make test-ui` covers (real macOS host window boundary) versus what `make shots` / `flutter test` / `cargo test` cover (headless UI and Rust core state machines).
- Never claim a skipped or unimplemented live-window path was verified via a headless screenshot.
- Record unmet preconditions (for example, missing `keepassxc-cli` for `make test-interop`, or sandbox WindowServer denial for `make test-ui`) verbatim in the report.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior, followed by exactly four H2 sections in order:

1. `Sub-features` lists short IDs with one line per behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with keeva_ctl` starts with `Preconditions:` and pairs each user action with an exact command or widget key and observable result.
4. `Gotchas` lists traps that can invalidate or waste a verification run.

## Features

- [Unlock and vault access](./unlock-and-vault-access.md) covers welcome, recent vault switching, password + keyfile unlock, quick unlock, recovery, and real macOS host startup.
- [Workspace browse and search](./workspace-browse-and-search.md) covers entry list, Pinyin/keyword search, sort, groups, tags, favorites, recycle bin, TOTP, attachments, and history.
- [Entry draft and structure](./entry-draft-and-structure.md) covers creating/editing entries from templates, attachments, group operations, move, recycle/restore, undo, and discard guards.
- [Password generator and settings](./password-generator-and-settings.md) covers standalone/draft CSPRNG generation, appearance/security/autofill/diagnostics settings, and library credentials.
- [Remote sources and offline cache](./remote-sources-and-offline-cache.md) covers unified local/remote picker, WebDAV connection form, Dropbox entry, directory browsing, re-authorization, and offline read-only cache.
