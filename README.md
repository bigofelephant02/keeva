<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>A local-first, cross-platform KeePass (KDBX 4.0 / 4.1) password manager powered by a shared Rust core.</strong></p>
  <p>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Core-Rust-B7410E?style=flat-square" alt="Rust Core" />
    <img src="https://img.shields.io/badge/UI-Flutter-02569B?style=flat-square" alt="Flutter UI" />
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
    <a href="#repository-layout">Layout</a>
  </p>
</div>

---

Keeva manages KeePass KDBX 4.0 and 4.1 vaults stored locally or on WebDAV / Dropbox. Business rules, KDBX parsing, and session state machines live in a shared, zero-`unsafe` Rust core (`keeva_core`), shared HTTPS transport lives in `keeva_facade`, and UI rendering and thin OS primitives stay in Flutter and native hosts.

## Features

### Standard KDBX 4.0 / 4.1 & Lossless Editing

- **Full vault organization**: Infinite nested groups, multi-tag filtering, local per-vault favorites, recycle bin restore, Chinese Pinyin search, and undo/redo for both draft edits and persisted structural operations.
- **Templates & protected fields**: Built-in entry templates with protected custom fields and timed auto-masking for revealed secrets.
- **Attachments & history**: In-memory preview for bounded text and static images (PNG, JPEG, simple WebP) without temporary disk files, plus per-entry version history viewing, attachment export, and single-version deletion.
- **Lossless round-trip**: Preserves unknown fields, custom icons, UUIDs, protection flags, and KDBX metadata; blocks writes if lossless round-trip cannot be guaranteed.

### Local & Remote Vaults (WebDAV / Dropbox)

- **Unified vault picker**: Open or create local `.kdbx` files or browse remote WebDAV and Dropbox directories from one panel, with recent vaults and in-place re-authorization recovery.
- **Strict HTTPS & conditional writes**: WebDAV enforces HTTPS throughout (including LAN and redirects) and requires strong `ETag` + `If-Match`; Dropbox uses PKCE OAuth with `update(rev)` + `strict_conflict` and optional custom App Key override.
- **Offline read-only cache**: Verified remote vaults maintain an encrypted local read-only cache so you can unlock, search, copy, and read TOTP codes offline without risking blind overwrite.

### TOTP, Password Generator & Import/Export

- **TOTP (RFC 6238)**: Supports `otpauth://` URIs (SHA-1/256/512, 6 or 8 digits) and KeePassXC `otp` compatibility. Bind codes via manual input, image file drop, clipboard image, macOS / Windows single-frame screen capture, Android gallery/camera scan, or Chrome webpage QR scan.
- **CSPRNG generator**: Generate random passwords or memorable passphrases directly from the unlock screen, system tray/menu bar, or entry editor.
- **Import & export**: Import generic CSV, unencrypted Bitwarden JSON, and KDBX 4.0/4.1 into a dated top-level group; export encrypted KDBX 4.1 copies or plaintext CSV (with explicit warning and master-password re-verification).

### Hardware-Backed Quick Unlock & Autofill

- **Keyfiles & biometrics**: Supports KeePass XML v1.0/v2.0, 32-byte binary, 64-char hex, and SHA-256 keyfiles (including local `.keyx` generation), plus macOS Touch ID (`biometryCurrentSet`), Android Keystore biometric wrapping, and Windows TPM + Windows Hello (`windowsHello` policy).
- **Chrome extension (`extensions/chrome/`)**: Encrypted local pairing over Native Messaging using Rust/WASM Noise protocol, two-phase read-only credential release, same-origin multi-step form relay, and HTTPS downgrade protection.
- **Android system autofill**: Integrates `AutofillService` and `CredentialProviderService` for read-only password and TOTP suggestions across native apps (`androidapp://`) and verified browsers.

## Security Design

- **Safe-save contract**: Before saving, Rust verifies source identity and content hash to block external modifications without losing your draft. After replacing the file (macOS `F_FULLFSYNC` atomic replace, Android SAF `fd.sync()`, Windows `FlushFileBuffers` + `ReplaceFileW`), Rust reads back and decrypts the vault before reporting success. Uncertain network/IO outcomes (`OutcomeUncertain`) trigger read-back verification instead of blind retries.
- **Lock-time epoch revocation**: Locking, switching vaults, screen lock, sleep, or shutdown immediately zeroizes in-memory drafts and decoded secrets (`Zeroizing`) and bumps the Rust `epoch`/`generation` so any in-flight platform or network result is discarded.
- **Clipboard & capture protection**: Sensitive clipboard writes carry ownership tokens for timed auto-clear. macOS enables `EnableSecureEventInput` and `NSWindow.sharingType = .none`; Android Release enables `FLAG_SECURE` and `android:allowBackup="false"`; Windows applies `WDA_EXCLUDEFROMCAPTURE`.
- **Zero telemetry & local diagnostics**: Diagnostic logging is opt-in, strictly allowlist-redacted, and kept local.

## Platform Support

| Platform | Target Baseline | Scope |
| --- | --- | --- |
| **macOS** | 15.0+ (Apple Silicon `arm64`) | Swift host, Touch ID / Keychain, single-frame screen QR scan, system menus & tray, Chrome local bridge, Distribution PKG installer |
| **Android** | 14 / API 34+ (`arm64-v8a`, 16 KB page aligned) | Kotlin host, SAF file I/O, Keystore biometrics, gallery/camera QR scan, `AutofillService` & `CredentialProviderService` |
| **Windows** | 11 22H2+ (`x64` / `arm64`) | Win32/C++ Runner, TPM + Windows Hello envelopes, single-frame screen QR scan, frameless titlebar, tray, multi-view settings, Inno Setup 6.6+ installer, Named Pipe IPC & Native Messaging host (in-app autofill entry not yet enabled) |
| **Chrome Extension** | Chrome Desktop (`extensions/chrome/`) | Rust/WASM Noise pairing, two-phase read-only fill, same-origin relay, webpage QR scan |

> [!NOTE]
> Passing `make check`, `make test`, or native unit tests (`make test-swift`, `make test-android`, `make test-extension`) does not certify real-device hardware, signed PKG/APK distribution, or OS service acceptance. Development progress and manual acceptance checklists are tracked in GitHub Issues.

## Architecture

Keeva is built around one architectural rule: **UI is replaceable, platforms are extensible**. Replacing Flutter requires only a new UI consumer; adding an OS requires only implementing stateless atomic platform capabilities.

```mermaid
flowchart TD
    UI["Flutter UI (app/lib/pages & app/lib/ui)"] -->|"Typed intents & projections (FRB)"| Facade["Rust Facade (crates/keeva_facade)"]
    UI -.->|"UI-only window & menu channel"| Channel["Thin Platform Channel (app/lib/platform)"]
    Facade -->|"Business rules & state machine"| Core["Rust Core (crates/keeva_core)"]
    Facade -->|"Shared HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"Stateless atomic capabilities & opaque Tokens"| Platform["Platform Contract (crates/keeva_platform)"]
    Platform -->|"Native adapters (macOS / Android / Windows)"| Hosts["Native Hosts (Swift / Kotlin / C++)"]
    Hosts <-->|"Local IPC / Native Messaging (Noise WASM)"| Ext["Chrome Extension (extensions/chrome)"]
```

- **Strict dependency direction**: `keeva_facade` -> `keeva_core` -> `keeva_platform`. `keeva_core` contains zero `unsafe`, zero OS conditional compilation, and zero FRB or HTTP client dependencies.
- **Network isolation**: All remote vault HTTPS traffic executes in `keeva_facade` background workers with OS certificate verification (`rustls-platform-verifier`). Native hosts and Dart never issue vault HTTP requests, and URLs/tokens/secret buffers do not cross Dart FFI.
- **Mechanical enforcement**: [`tools/check_arch.py`](tools/check_arch.py), [`tools/check_ui.py`](tools/check_ui.py), [`tools/gen_tokens.py`](tools/gen_tokens.py) (`--check`), and [`crates/keeva_platform/tests/contract.rs`](crates/keeva_platform/tests/contract.rs) continuously enforce layer boundaries, design tokens, zero skipped tests, and cross-platform capability parity.

## Build from Source

### Prerequisites

- **Rust** pinned in [`rust-toolchain.toml`](rust-toolchain.toml) (includes `rustfmt` and `clippy`)
- **Flutter** pinned in [`.flutter-version`](.flutter-version) via [fenv](https://github.com/gavinliu/fenv) (override with `FLUTTER=flutter DART=dart` if managed directly)
- **Python 3** (for architecture checks, UI lints, token generation, and packaging scripts)
- **Platform SDKs**: Xcode (macOS), Visual Studio / CMake / Inno Setup 6.6+ (Windows), Android SDK/NDK `28.2.13676358` + `aarch64-linux-android` target (Android), Node.js + `wasm32-unknown-unknown` target (Chrome extension)
- **Synthetic vaults only**: Always use locally generated synthetic KDBX fixtures (see [`test-vaults/`](test-vaults/)) during development and testing; never open real vaults.
- **Mirror config (Mainland China)**: Export `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'` if needed.

### Local Configuration (Optional)

#### Dropbox OAuth App Key

Source control does not bundle a hardcoded Dropbox App Key. You can either embed one at build time or set a custom App Key at runtime in **Settings -> Dropbox**.

1. Copy [`.env.example`](.env.example) to `.env` (git-ignored):

   ```sh
   cp .env.example .env
   ```

2. Create a Scoped Access app in the [Dropbox App Console](https://www.dropbox.com/developers/apps):
   - Add Redirect URI: `keeva://auth/dropbox`
   - Enable permissions and click **Submit**: `account_info.read`, `files.metadata.read`, `files.content.read`, `files.content.write`
3. Set `KEEVA_DROPBOX_CLIENT_ID` in `.env` to your public **App key** (never the App secret).

#### Release Signing

Debug builds and automated tests do not require release signing. For signed macOS or Android release builds, copy [`.signing.env.example`](.signing.env.example) to `.signing.env` (git-ignored) and configure your local signing identity or keystore:

```sh
cp .signing.env.example .signing.env
chmod 600 .signing.env
```

### Quick Start & Gates

```sh
fenv install
make check    # Design tokens, UI lints, arch boundaries, rustfmt/clippy, dart format/analyze
make test     # Rust workspace + fake-platform flow tests and Flutter widget/unit tests
```

### Platform Builds & Native Tests

```sh
# macOS (Apple Silicon)
make build-rust
make build-macos
make build-macos-release
make test-swift

# Android (arm64-v8a, 16 KB page aligned)
make build-rust-android
make build-android
make build-android-release
make test-android

# Chrome Extension (load extensions/chrome/ in chrome://extensions after building)
make build-extension
make test-extension

# Cross-tool KDBX interoperability tests
make test-interop
```

- **Windows 11 (`x64` / `arm64`)**: Run C++/WinRT native contract tests via `ctest --test-dir <build-dir> -C Release`, and package installers with `make package-windows`.
- **Full command reference**: See [`Makefile`](Makefile) for all build, check, test, codegen (`make tokens`, `make frb`), screenshot (`make shots`), and packaging targets.

## Repository Layout

| Path | Responsibility |
| --- | --- |
| [`app/`](app/) | Shared Flutter UI and native platform hosts (macOS, Android, Windows) |
| [`crates/keeva_core/`](crates/keeva_core/) | Pure business rules, KDBX 4.0/4.1 codec, protocol state machines, and epoch/generation revocation |
| [`crates/keeva_facade/`](crates/keeva_facade/) | Single FRB UI facade and shared HTTPS transport adapter |
| [`crates/keeva_platform/`](crates/keeva_platform/) | Stateless platform atomic capabilities, request/outcome types, and cross-end contract tests |
| [`extensions/chrome/`](extensions/chrome/) | Chrome autofill extension and shared Rust/WASM Noise encryption module |
| [`vendor/keepass/`](vendor/keepass/) | Patched `keepass-rs` with bounded resource parsing limits |
| [`design/`](design/) | [Design tokens](design/tokens.json), [icon glyph definitions](design/glyphs.json), and brand mark |
| [`installer/`](installer/) | Shared macOS & Windows installer metadata and contract specification |
| [`tools/`](tools/) | Token generator, architecture & UI static gates, and macOS/Windows/Android signing & packaging scripts |
| [`AGENTS.md`](AGENTS.md) | Concise repository rules and safety boundaries |
