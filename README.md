<div align="center">
  <img src="design/keeplune-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>A local-first, cross-platform KeePass (KDBX 4.0 / 4.1) password manager powered by a shared Rust core.</strong></p>
  <p>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Rust-1.92-B7410E?style=flat-square" alt="Rust 1.92" />
    <img src="https://img.shields.io/badge/Flutter-3.50-02569B?style=flat-square" alt="Flutter 3.50" />
    <img src="https://img.shields.io/badge/Platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Android%20%C2%B7%20Chrome-1F7A6E?style=flat-square" alt="Platforms" />
  </p>
  <p>
    <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <a href="#features">Features</a> ·
    <a href="#security-design">Security</a> ·
    <a href="#platform-support">Platforms</a> ·
    <a href="#architecture">Architecture</a> ·
    <a href="#build-from-source">Build</a> ·
    <a href="#documentation">Docs</a>
  </p>
</div>

---

Keeva manages KeePass KDBX 4.0 and 4.1 vaults stored locally or on WebDAV / Dropbox, opening one vault at a time with zero proprietary cloud accounts or background sync locks. All cryptography, KDBX parsing, remote HTTPS transport, and session state machines live in a shared, zero-`unsafe` Rust core (`keelune_core`), leaving UI rendering and thin OS primitives to Flutter and native hosts.

## Features

### Standard KDBX 4.0 / 4.1 & Lossless Editing

- **Full vault organization**: Infinite nested groups, multi-tag filtering, local per-vault favorites, recycle bin restore, and undo/redo for both draft edits and persisted structural operations.
- **Templates & protected fields**: Built-in templates for Login, Secure Note, Bank Card, Identity, and Server/SSH, with 30-second auto-masking for revealed secrets.
- **Attachments & history**: In-memory preview for bounded text and static images (PNG, JPEG, simple WebP) without temporary disk files, plus per-entry version history viewing, attachment export, and single-version deletion.
- **Lossless round-trip**: Preserves unknown fields, custom icons, UUIDs, protection flags, and KDBX metadata; blocks writes if lossless round-trip cannot be guaranteed.

### Local & Remote Vaults (WebDAV / Dropbox)

- **Unified vault picker**: Open or create local `.kdbx` files or browse remote WebDAV and Dropbox directories from one panel, with a 5-item recent list and in-place re-authorization recovery.
- **Strict HTTPS & conditional writes**: WebDAV enforces HTTPS throughout (including LAN and redirects) and requires strong `ETag` + `If-Match`; Dropbox uses PKCE OAuth with `update(rev)` + `strict_conflict` and optional custom App Key override.
- **Offline read-only cache**: Verified remote vaults maintain an encrypted local read-only cache so you can unlock, search, copy, and read TOTP codes offline without risking blind overwrite.

### TOTP, Password Generator & Import/Export

- **TOTP (RFC 6238)**: Supports `otpauth://` URIs (SHA-1/256/512, 6 or 8 digits) and KeePassXC `otp` compatibility. Bind codes via manual input, image file drop, clipboard image, macOS 15+ single-frame screen capture, Android gallery/camera scan, or Chrome webpage QR scan.
- **CSPRNG generator**: Generate 8–128 character random passwords or memorable passphrases directly from the unlock screen, system tray/menu bar, or entry editor.
- **Import & export**: Import generic CSV, unencrypted Bitwarden JSON, and KDBX 4.0/4.1 into a dated top-level group; export encrypted KDBX 4.1 copies or plaintext CSV (with explicit warning and master-password re-verification).

### Hardware-Backed Quick Unlock & Autofill

- **Keyfiles & biometrics**: Supports KeePass XML v1.0/v2.0, 32-byte binary, 64-char hex, and SHA-256 keyfiles (including local `.keyx` generation), plus macOS Touch ID (`biometryCurrentSet`), Android Keystore biometric wrapping, and Windows TPM + Windows Hello (`windowsHello` policy).
- **Chrome extension (`extensions/chrome/`)**: Encrypted local pairing over Native Messaging using Rust/WASM Noise protocol, two-phase read-only credential release, same-origin multi-step form relay, and HTTPS downgrade protection.
- **Android system autofill**: Integrates `AutofillService` and `CredentialProviderService` for read-only password and TOTP suggestions across native apps (`androidapp://`) and verified browsers.

## Security Design

- **Safe-save contract**: Before saving, Rust verifies source identity and content hash to block external modifications without losing your draft. After replacing the file (macOS `F_FULLFSYNC` atomic replace, Android SAF `fd.sync()`, Windows `FlushFileBuffers` + `ReplaceFileW`), Rust reads back and decrypts the vault before reporting success. Uncertain network/IO outcomes (`OutcomeUncertain`) trigger read-back verification instead of blind retries.
- **Lock-time epoch revocation**: Locking, switching vaults, screen lock, sleep, or shutdown immediately zeroizes in-memory drafts and decoded secrets (`Zeroizing`) and bumps the Rust `epoch`/`generation` so any in-flight platform or network result is discarded.
- **Clipboard & capture protection**: Sensitive clipboard writes carry ownership tokens for timed auto-clear (default 30s). macOS enables `EnableSecureEventInput` and `NSWindow.sharingType = .none`; Android Release enables `FLAG_SECURE` and `android:allowBackup="false"`; Windows applies `WDA_EXCLUDEFROMCAPTURE`.
- **Zero telemetry & explicit non-goals**: Diagnostic logging is opt-in, strictly allowlist-redacted, and kept local. Keeva intentionally excludes proprietary cloud accounts, background silent sync, offline write queues, multi-vault simultaneous open, cross-vault search, HOTP, and automatic conflict merges.

## Platform Support

| Platform | Target Baseline | Current Status |
| --- | --- | --- |
| **macOS** | 15.0+ (Apple Silicon `arm64`) | Wired — Swift host, Touch ID / Keychain, single-frame screen QR scan, system menu & tray, Chrome local bridge (pending 15.0 & signed PKG manual acceptance) |
| **Android** | 14 / API 34+ (`arm64-v8a`, 16 KB page aligned) | Wired — Kotlin host, SAF file I/O, Keystore biometrics, gallery/camera QR scan, `AutofillService` & `CredentialProviderService` (pending device acceptance) |
| **Windows** | 11 22H2+ (`x64` / `arm64`) | Host source merged — Win32/C++ Runner, TPM + Windows Hello envelopes, Named Pipe IPC, Native Messaging host, frameless titlebar, tray, multi-view settings & C++ tests (pending Windows device acceptance & Inno Setup installer) |
| **Chrome Extension** | Chrome Desktop (`extensions/chrome/`) | Wired — Rust/WASM Noise pairing, two-phase read-only fill, same-origin relay, webpage QR scan (pending signed desktop bridge acceptance) |
| **iOS / iPadOS** | 17.0+ | Planned — host not yet created |
| **Linux** | Modern desktop (`xdg-desktop-portal` + Secret Service) | Planned — host not yet created |

> [!NOTE]
> Passing `make check`, `make test`, or native unit tests (`make test-swift`, `make test-android`, `make test-extension`) does not certify real-device hardware, signed PKG/APK distribution, or OS service acceptance. See [Testing Rules](docs/testing.md) and [AGENTS.md](AGENTS.md) for acceptance boundaries.

## Architecture

Keeva is built around one architectural rule: **UI is replaceable, platforms are extensible**. Replacing Flutter requires only a new UI consumer; adding an OS requires only implementing 32 stateless atomic platform capabilities.

```mermaid
flowchart TD
    UI["Flutter UI (app/lib/pages & app/lib/ui)"] -->|"Typed intents & projections (FRB)"| Facade["Rust Facade (crates/keelune_facade)"]
    UI -.->|"UI-only window & menu channel"| Channel["Thin Platform Channel (app/lib/platform)"]
    Facade -->|"Business rules & state machine"| Core["Rust Core (crates/keelune_core)"]
    Facade -->|"Shared HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"32 stateless atomic capabilities & opaque Tokens"| Platform["Platform Contract (crates/keelune_platform)"]
    Platform -->|"Native adapters (macOS / Android / Windows)"| Hosts["Native Hosts (Swift / Kotlin / C++)"]
    Hosts <-->|"Local IPC / Native Messaging (Noise WASM)"| Ext["Chrome Extension (extensions/chrome)"]
```

- **Strict dependency direction**: `keelune_facade` -> `keelune_core` -> `keelune_platform`. `keelune_core` contains zero `unsafe`, zero OS conditional compilation, and zero FRB or HTTP client dependencies.
- **Network isolation**: All remote vault HTTPS traffic executes in `keelune_facade` background workers with OS certificate verification (`rustls-platform-verifier`). Native hosts and Dart never issue vault HTTP requests, and URLs/tokens/secret buffers do not cross Dart FFI.
- **Mechanical enforcement**: `tools/check_arch.py`, `tools/check_ui.py`, `tools/gen_tokens.py --check`, and `crates/keelune_platform/tests/contract.rs` continuously enforce layer boundaries, design tokens, zero skipped tests across five targets, and 4-way capability parity.

## Build from Source

> [!NOTE]
> **Rename transition**: The product display name is **Keeva**, while internal package/crate identifiers (`crates/keelune_*`, `KEELUNE_*` env vars, bundle IDs) are still being migrated from `keelune` to `keeva` (tracked in [rename-keelune-to-keeva.md](handoff/rename-keelune-to-keeva.md)). Every path and command below matches the current repository and works as written.

### Prerequisites

- **Rust** `1.92.0` (`rust-toolchain.toml` includes `rustfmt` and `clippy`)
- **Flutter** `3.50.1` managed via [fenv](https://github.com/gavinliu/fenv) (`.flutter-version`)
- **Python 3** (for architecture checks, UI lints, token generation, and packaging scripts)
- **Platform SDKs**: Xcode (for macOS), Android SDK/NDK API 34+ (for Android), Node.js + `wasm32-unknown-unknown` target (for Chrome extension)
- **Synthetic vaults only**: Always use synthetic KDBX fixtures (such as `test-vaults/`) during development and testing—never open real vaults.
- **Mirror config (Mainland China)**: Export `KEELUNE_CARGO_ARGS='--config config/cargo-china.toml'` if needed.

### Quick Start & Gates

```sh
fenv install
make check    # Design tokens, UI lints, arch boundaries, rustfmt/clippy, dart format/analyze
make test     # Rust workspace + fake-platform flow tests and Flutter widget/unit tests
```

### Platform Builds & Native Tests

```sh
# macOS (Apple Silicon)
make build-macos
make build-macos-release
make test-swift

# Android (arm64-v8a, 16 KB page aligned)
make build-android
make build-android-release
make test-android

# Chrome Extension (load extensions/chrome/ in chrome://extensions after building)
make build-extension
make test-extension
```

- **Windows 11 (`x64` / `arm64`)**: Host runner, Facade DLL wiring, and C++/WinRT CTest suite (`app/windows/tests/CMakeLists.txt`) are documented in [Windows 11 Host Design](docs/features/windows-host.md).
- **Full command reference**: See [Testing Rules](docs/testing.md#4-门禁) for all 30 Makefile targets (including `make tokens`, `make frb`, `make shots`, `make package-macos`, and Chrome dev host registration), and [User Guide (zh-CN)](docs/user-guide.zh-CN.md) for daily usage, upgrade, and uninstall instructions.

## Repository Layout

| Path | Responsibility |
| --- | --- |
| [`app/`](app/) | Shared Flutter UI ([`app/lib/`](app/lib/)), macOS Swift host ([`app/macos/Runner/`](app/macos/Runner/)), Android Kotlin host & autofill services ([`app/android/`](app/android/)), and Windows C++/WinRT host ([`app/windows/`](app/windows/)) |
| [`crates/keelune_core/`](crates/keelune_core/) | Pure business rules, KDBX 4.0/4.1 codec, protocol state machines, and epoch/generation revocation |
| [`crates/keelune_facade/`](crates/keelune_facade/) | Single FRB UI facade and shared HTTPS transport adapter |
| [`crates/keelune_platform/`](crates/keelune_platform/) | 32 stateless platform atomic capabilities, request/outcome types, and cross-end contract tests |
| [`extensions/chrome/`](extensions/chrome/) | Chrome autofill extension and shared Rust/WASM Noise encryption module |
| [`vendor/keepass/`](vendor/keepass/) | Patched `keepass-rs` with bounded resource parsing limits |
| [`design/`](design/) | [Unified H5 interactive spec](design/keelune-review.html), [design tokens](design/tokens.json), and brand mark |
| [`tools/`](tools/) | Token generator, architecture & UI static gates, and macOS/Android signing & packaging scripts |
| [`docs/`](docs/) | Long-term specifications, feature designs, and user guide |
| [`handoff/`](handoff/) | Manual acceptance checklists and cross-session handoff records |
| [`test-vaults/`](test-vaults/) | Synthetic KDBX 4.0/4.1 fixtures for development and testing |

## Documentation

| Document | Topic |
| --- | --- |
| [User Guide (zh-CN)](docs/user-guide.zh-CN.md) | Daily usage, Chrome/Android autofill setup, PKG upgrade & uninstall |
| [Product Inventory](docs/product.md) | Product scope, platform status, feature rules & safety invariants |
| [Architecture Boundaries](docs/architecture.md) | First-principle layering, 32 atomic capabilities & transport contracts |
| [UI Standard](docs/ui.md) · [H5 Spec](design/keelune-review.html) | Design tokens, shared components, responsive layout & menus |
| [Testing Rules](docs/testing.md) | Allowed test suites, all 30 Makefile gates & local release signing |
| [Docs Index](docs/README.md) | Navigation hub and per-area review checklists |
| [AGENTS.md](AGENTS.md) | Contributor rules, safety boundaries & verification disclaimers |
| [Rename Handoff](handoff/rename-keelune-to-keeva.md) | Full-repository migration checklist from `keelune` to `keeva` |
