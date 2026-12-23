---
name: verify-keeva
description: "Verify Keeva on macOS using make test-ui (real window + synthetic_vault), make shots (2x visual PNG evidence in target/shots or per-run evidence), and secondary suites (make test-swift, make test-extension, make test-interop). Use when driving Keeva end-to-end, capturing UI proof, or checking native/extension/interop surfaces with synthetic vaults only."
---

# Verify Keeva

Repo-local verification skill for Keeva's macOS desktop application and supporting surfaces. Strictly use synthetic vaults generated inside the repository's `target/` directory. Never open real vaults, never touch `.env`/`.signing.env`/keystores, and never log passwords, keyfile contents, or raw base64 vault payloads.

## Surfaces & Isolation

| Role | Entry | What it exercises |
| --- | --- | --- |
| Primary (real window) | `make test-ui` | Real macOS foreground window (`app/integration_test/macos_host_test.dart`) with freshly generated `synthetic.kdbx` (KDBX 4.1) and `with-key.kdbx` (KDBX 4.0) from `synthetic_vault` |
| Primary (visual evidence) | `make shots` | Headless 2x PNG renders via `app/test_shots/*.dart` using real macOS fonts (`SFNS.ttf` and `PingFang.ttc`) into `target/shots` (or per-run `target/verify-keeva/evidence/<run-id>/shots`) |
| Secondary (macOS host) | `make test-swift` | `PlatformContracts` Xcode scheme (`app/macos/RunnerTests/` and contract tests) |
| Secondary (Chrome ext) | `make test-extension` | WASM Noise crypto build, `extensions/chrome/test/*.test.mjs`, and `chrome_core` interop test |
| Secondary (KDBX interop) | `make test-interop` | Standalone KeePassXC CLI interoperability suite (`tools/test_interop.py`, `tests/interop/`) |

**Single-instance rule:** `app/macos/Runner/KeevaHostBridge.swift` reads `~/Library/Application Support/keeva` and `crates/keeva_facade/src/local_ipc/macos.rs` binds a fixed user-home IPC socket path. `make test-ui` opens a real foreground window and steals focus. Never run two `make test-ui` sessions concurrently, and never drive an active user Keeva window.

**Current harness boundary:** `app/integration_test/macos_host_test.dart` verifies the real macOS host boundary (`RustLib` load, `attachUi`/`takeUiBootstrap`/`detachUi`, `accessView().phase`, `probeWindowInsets`, `setSecureInputActive`, `setMenuItems`, and invalid window control argument errors (`invalidArgument`)). It does not yet drive full multi-page clicks inside the live macOS window. User-flow interactions and 2x visual proof come from `make shots` / `app/test_shots/*.dart`, `make test-desktop`, and `crates/keeva_core/tests/*.rs`. Report each surface honestly; do not claim a headless shot test proved live OS window behavior.

Set `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'` when Cargo needs the mirror config (see [Makefile](../../../Makefile)).

## Launch

Generate isolated synthetic fixtures for a run and write a checksummed manifest (plus macOS signing sync unless `--skip-signing-sync` is passed):

```sh
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py launch --run-id <run-id>
```

Ready means `launch` exits `0` and prints JSON with `"ok": true`, recording:

- Scratch (disposable, deleted by `cleanup`): `target/verify-keeva/runs/<run-id>/scratch/` containing `synthetic.kdbx`, `with-key.kdbx`, and `manifest.json`
- Evidence (durable, survives `cleanup`): `target/verify-keeva/evidence/<run-id>/launch.json`
- Source definition: [crates/keeva_platform/examples/synthetic_vault.rs](../../../crates/keeva_platform/examples/synthetic_vault.rs) (low-cost AES KDF fixture with `Synthetic mail`, `Synthetic VPN`, and nested `Work/运维/生产/华东/同步服务`)

If `--run-id` is omitted, `keeva_ctl.py` generates a UTC timestamp + random hex ID. Pass the returned `run_id` to `doctor`, `drive`, `shots`, `secondary`, and `cleanup`.

## Doctor

Read-only check confirming the environment and run artifacts are worth driving (run first whenever anything looks off):

```sh
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py doctor --run-id <run-id>
```

Checks:

- Host OS/arch (`Darwin arm64`)
- Toolchain availability (`fenv`, `flutter`, `dart`, `cargo`, `python3`, `node`, `xcodebuild`)
- `keepassxc-cli` availability (needed only for `make test-interop`)
- System font presence (`SFNS.ttf` and `PingFang.ttc`, override via `SHOT_FONT_LATIN` / `SHOT_FONT_HAN`)
- `manifest.json` existence and `git rev-parse HEAD` match
- Both synthetic fixtures exist, are non-empty, live inside repo `target/`, and match recorded SHA-256
- Zero stranded PIDs recorded in `manifest.json`
- Evidence directory exists
- Best-effort check for an active `Keeva.app` process (reports `unknown_in_sandbox` instead of failing if `pgrep` is blocked by sandbox permissions)

Exits `0` only when all primary checks pass (`"ok": true`). Pass `--out <path>` only if you intentionally want to persist the JSON report.

## Drive

Read the feature map index at [features/README.md](features/README.md) first, then drive the matching feature ID:

```sh
# Full mapped flow: real macOS window (make test-ui) + targeted 2x shots + Flutter/Rust tests
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py drive \
  --run-id <run-id> \
  --feature unlock-and-vault-access \
  --with-ui --with-shots --with-tests

# Full visual suite (same target as make shots)
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py shots --run-id <run-id> --default-shots-dir

# Targeted shot file into per-run evidence dir
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py shots \
  --run-id <run-id> \
  --file test_shots/workspace_shots_test.dart \
  --name "正式工作区空库、读取失败、搜索、只读"

# Secondary surfaces
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py secondary --run-id <run-id> --surface swift
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py secondary --run-id <run-id> --surface extension
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py secondary --run-id <run-id> --surface interop
```

Mapped feature IDs:

- `unlock-and-vault-access`
- `workspace-browse-and-search`
- `entry-draft-and-structure`
- `password-generator-and-settings`
- `remote-sources-and-offline-cache`

Prefer stable Flutter widget keys (`const Key(...)` / `ValueKey(...)`) listed in each feature file over coordinates or tab order.

## Evidence

Per-run proof lives under `target/verify-keeva/evidence/<run-id>/` (gitignored under `target/`):

- `launch.json`: git HEAD, fixture byte sizes, and SHA-256 hashes
- `<feature>-test-ui.log`: sanitized `make test-ui` output (raw `SYNTHETIC_VAULT_B64` / `COMPOUND_FIXTURE_B64` replaced with `<REDACTED_SYNTHETIC_B64>`)
- `<feature>-shots.log`: shot runner log
- `<feature>-tests.log`: Flutter widget and Rust core test log
- `<feature>-proof.json`: commands, exit codes, elapsed times, and captured PNG paths/sizes/SHA-256
- `shots/*.png`: 2x visual proof PNGs (full `make shots` writes to `target/shots/`)
- `secondary-<surface>.log`: output from `make test-swift`, `make test-extension`, or `make test-interop`

Proof standards:

- Exercise the real user path or production facade/widget tree, not internal setters or debug bypasses.
- Capture both the action and resulting state (and second-view read-back for mutations).
- Never print or persist passwords, keyfile contents, `.env`, `.signing.env`, or raw base64 vault payloads.
- Always state clearly what `make test-ui` verified (real macOS host window boundary) versus what `make shots` / `flutter test` / `cargo test` verified (headless UI and Rust core state machines).
- Note that `make test-ui` uses [app/integration_test/macos_host_test.dart](../../../app/integration_test/macos_host_test.dart) and requires access to macOS WindowServer; run outside restrictive sandboxes only if WindowServer/Xcode blocks it.

## Cleanup

Tear down tracked PIDs and delete scratch state only:

```sh
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py cleanup --run-id <run-id>
```

Cleanup rules:

- Never kill by process name (`pkill` / `killall`). `cleanup` terminates only PIDs recorded in `target/verify-keeva/runs/<run-id>/scratch/manifest.json`.
- Removes `target/verify-keeva/runs/<run-id>/` (synthetic `.kdbx` scratch fixtures and manifest).
- Never removes `target/verify-keeva/evidence/<run-id>/` or `target/shots/`.
- Run `cleanup` after failed iterations too so scratch fixtures and child processes are not stranded.

Confirm cleanup succeeded and evidence survived:

```sh
test ! -e target/verify-keeva/runs/<run-id> && ls -la target/verify-keeva/evidence/<run-id>
```

## Helpers

Executable Python 3 stdlib helper: [scripts/keeva_ctl.py](scripts/keeva_ctl.py)

```sh
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py launch [--run-id ID] [--skip-signing-sync]
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py doctor --run-id ID [--out PATH]
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py drive --run-id ID --feature FEATURE [--with-ui] [--with-shots] [--full-shots] [--with-tests]
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py shots --run-id ID [--file APP_REL_PATH] [--name PLAIN_NAME] [--default-shots-dir]
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py secondary --run-id ID --surface swift|extension|interop
python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py cleanup --run-id ID
```

Note: Do not rename helpers to `verify_*.py`; `tools/check_arch.py` blocks throwaway `verify_*` scripts outside `target/`/`build/`.
