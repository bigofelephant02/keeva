<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>A local-first, cross-platform KeePass KDBX 4.0 and 4.1 password manager with a shared Rust core.</strong></p>
  <p>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Core-Rust-B7410E?style=flat-square" alt="Rust Core" />
    <img src="https://img.shields.io/badge/UI-Flutter-02569B?style=flat-square" alt="Flutter UI" />
    <img src="https://img.shields.io/badge/Platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux%20%C2%B7%20Android%20%C2%B7%20Chrome-1F7A6E?style=flat-square" alt="Platforms" />
  </p>
  <p>
    <a href="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml"><img src="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <a href="https://github.com/iamdennisme/keeva/releases"><img src="https://img.shields.io/github/v/release/iamdennisme/keeva?style=flat-square" alt="Latest release" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache--2.0-4C1?style=flat-square" alt="Apache-2.0" /></a>
  </p>
  <p>
    <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <a href="#screenshots">Screenshots</a> ·
    <a href="#features">Features</a> ·
    <a href="#security-design">Security</a> ·
    <a href="#platform-support">Platforms</a> ·
    <a href="#architecture">Architecture</a> ·
    <a href="#download">Download</a> ·
    <a href="#build-from-source">Build</a> ·
    <a href="#license">License</a> ·
    <a href="#repository-layout">Layout</a> ·
    <a href="CHANGELOG.md">Changelog</a>
  </p>
</div>

---

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
    <img src="docs/screenshots/hero-light.png" alt="Keeva desktop and Android workspace" width="100%" />
  </picture>
</p>

Keeva manages KeePass KDBX 4.0 and 4.1 vaults stored on disk, WebDAV, or Dropbox. `keeva_core` holds all business rules, KDBX parsing, and session state machines in safe Rust with zero `unsafe` blocks. `keeva_facade` runs shared HTTPS transport. Flutter renders the UI, and native hosts run thin OS calls.

## Screenshots

<p align="center">
  <img src="docs/screenshots/themes-showcase.png" alt="Keeva Liquid Glass themes" width="100%" />
  <br />
  <sub>Six Liquid Glass color palettes across light and dark modes, with selectable standard material and four icon packs.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/features-workflow.png" alt="Quick unlock, remote vaults, and password generator" width="100%" />
  <br />
  <sub>Hardware quick unlock with keyfiles, unified local, WebDAV, and Dropbox vault browsing, and the built-in CSPRNG password generator.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/mobile-showcase.png" alt="Keeva Android interface" width="100%" />
  <br />
  <sub>Responsive Android interface with biometric quick unlock, TOTP codes, and passkey summaries.</sub>
</p>

## Features

### KDBX 4.0 and 4.1 lossless editing

- Organize entries with nested groups, multi-tag filters, local per-vault favorites, recycle bin restore, and Chinese Pinyin search. Both draft edits and saved structural changes support undo and redo.
- Create entries from built-in templates with protected custom fields. Revealed secrets re-mask automatically after a timeout.
- Preview bounded text and static images in PNG, JPEG, and simple WebP in memory without writing temporary files. Browse per-entry version history, export historical attachments, and delete single versions.
- Preserve unknown fields, custom icons, UUIDs, protection flags, and KDBX metadata on save. Keeva blocks writes when it cannot guarantee a lossless round-trip.

### Local and remote vaults

- Open or create local `.kdbx` files and browse remote WebDAV or Dropbox directories from one picker. Keeva tracks recent vaults and supports in-place re-authorization when access expires.
- WebDAV requires HTTPS on every hop, including LAN addresses and redirects, and verifies strong `ETag` values with `If-Match` before writing. Dropbox uses PKCE OAuth, enforces conflict checks with `update(rev)` and `strict_conflict`, and allows a custom App Key.
- Verified remote vaults keep an encrypted local read-only cache. You can unlock, search, copy, and read TOTP codes offline without overwriting the remote copy.

### TOTP, password generator, and import or export

- Parse `otpauth://` URIs using SHA-1, SHA-256, or SHA-512 with 6 or 8 digits, and read KeePassXC `otp` fields. Bind codes by typing, dropping an image, reading the clipboard, capturing a single screen frame on macOS, Windows, or Linux, scanning from the Android gallery or camera, or scanning a webpage QR code in Chrome.
- Browse all TOTP entries from the dedicated sidebar authenticator view with live batch codes, urgent expiry warnings, pre-editor quick setup, and a configurable unlock landing page.
- Generate CSPRNG random passwords or passphrases from the unlock screen, system tray or menu bar, or entry editor.
- Import generic CSV, unencrypted Bitwarden JSON, and KDBX 4.0 or 4.1 vaults into a dated top-level group. Export encrypted KDBX 4.1 copies or plaintext CSV after an explicit warning and master-password check.

### Hardware quick unlock and autofill

- Support KeePass XML v1.0 and v2.0, 32-byte binary, 64-character hex, and SHA-256 keyfiles, plus local `.keyx` generation. Quick unlock wraps vault keys with macOS Touch ID via `biometryCurrentSet`, Android Keystore biometrics, or Windows TPM and Windows Hello. The unlock screen runs live credential preflight validation, and closing the main desktop window keeps the vault unlocked in the background while tearing down the main Flutter engine to save memory.
- The Chrome extension in `extensions/chrome/` pairs locally over Native Messaging with Rust and WASM Noise encryption. It performs two-phase read-only credential release, relays multi-step forms on the same origin, and blocks HTTPS downgrades.
- Android integrates `AutofillService` for password and TOTP suggestions. On Android 14+, its `CredentialProviderService` supports passkey creation and sign-in, alongside read-only password and TOTP suggestions for `androidapp://` apps and allowlisted browsers.
- The Chrome extension intercepts WebAuthn passkey creation and sign-in requests with a credential chooser. Desktop UI shows passkey summaries, creation confirmation, and draft management.

## Security design

- Before saving, Rust checks source identity and content hash to block external overwrites while keeping your draft intact. After an atomic replace and flush (`F_FULLFSYNC` on macOS, `fd.sync()` on Android SAF, `FlushFileBuffers` with `ReplaceFileW` on Windows, and `renameat` with `fsync` on Linux), Rust reads the file back and decrypts it before reporting success. Uncertain IO or network outcomes (`OutcomeUncertain`) trigger read-back verification instead of blind retries.
- Locking, switching vaults, screen lock, sleep, or shutdown zeroizes in-memory drafts and decoded secrets via `Zeroizing`. Rust increments `epoch` and `generation` so late platform or network callbacks are dropped.
- Sensitive clipboard writes attach ownership tokens so timed clearing removes only Keeva's entry (and mark `x-kde-passwordManagerHint` on Linux). macOS enables `EnableSecureEventInput` and sets `NSWindow.sharingType = .none`, Android Release sets `FLAG_SECURE` and `android:allowBackup="false"`, and Windows sets `WDA_EXCLUDEFROMCAPTURE`.
- Keeva sends no telemetry. Diagnostic logging stays off by default, writes only local files, and redacts every field outside an allowlist.

## Platform support

| Platform | Target baseline | Scope |
| --- | --- | --- |
| macOS | 15.0+ on Apple Silicon `arm64` | Swift host, Touch ID and Keychain, single-frame screen QR scan, system menus and tray, Chrome local bridge, Distribution PKG installer |
| Android | 12 / API 31+ on `arm64-v8a` with 16 KB page alignment | Kotlin host, SAF file IO, Keystore biometrics, gallery and camera QR scan, password and TOTP autofill, passkey creation and sign-in through `CredentialProviderService` (Android 14 / API 34+) |
| Windows | 11 22H2+ on `x64` or `arm64` | Win32 C++ Runner, TPM and Windows Hello envelopes, single-frame screen QR scan, frameless titlebar, tray, multi-view settings, Inno Setup 6.6+ installer, Named Pipe IPC and Chrome Native Messaging bridge |
| Linux | `x64` or `arm64` desktop | GTK3 C++ Runner, Secret Service via `libsecret-1`, XDG Desktop Portal single-frame screen QR scan, frameless CSD titlebar, tray, multi-view settings, Unix Domain Socket IPC and Chrome Native Messaging bridge, `.deb` and `.tar.gz` packages |
| Chrome extension | Chrome Desktop in `extensions/chrome/` | Rust and WASM Noise pairing, two-phase read-only fill, same-origin relay, webpage QR scan, WebAuthn passkey creation and sign-in chooser |

> [!NOTE]
> Passing `make check`, `make test`, `make test-swift`, `make test-linux`, `make test-android`, or `make test-extension` does not certify real-device hardware, signed PKG or APK packages, or OS service acceptance. Track development status and manual acceptance checklists in GitHub Issues.

## Architecture

Keeva separates UI from core logic and OS calls. Replacing Flutter requires only a new UI consumer, and adding an OS requires only stateless atomic platform handlers.

```mermaid
flowchart TD
    UI["Flutter UI (app/lib/pages & app/lib/ui)"] -->|"Typed intents & projections (FRB)"| Facade["Rust Facade (crates/keeva_facade)"]
    UI -.->|"UI-only window & menu channel"| Channel["Thin Platform Channel (app/lib/platform)"]
    Facade -->|"Business rules & state machine"| Core["Rust Core (crates/keeva_core)"]
    Facade -->|"Shared HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"Stateless atomic capabilities & opaque Tokens"| Platform["Platform Contract (crates/keeva_platform)"]
    Platform -->|"Native adapters (macOS / Android / Windows / Linux)"| Hosts["Native Hosts (Swift / Kotlin / C++)"]
    Hosts <-->|"Local IPC / Native Messaging (Noise WASM)"| Ext["Chrome Extension (extensions/chrome)"]
```

- `keeva_facade` depends on `keeva_core`, which depends on `keeva_platform`. `keeva_core` contains no `unsafe` code, no OS conditional compilation, and no FRB or HTTP client dependencies.
- All remote vault HTTPS requests run on `keeva_facade` background workers with OS certificate validation via `rustls-platform-verifier`. Native hosts and Dart never issue vault HTTP requests, and URLs, OAuth tokens, and secret buffers do not cross Dart FFI.
- [`tools/check_arch.py`](tools/check_arch.py), [`tools/check_ui.py`](tools/check_ui.py), [`tools/gen_tokens.py`](tools/gen_tokens.py) with `--check`, and [`crates/keeva_platform/tests/contract.rs`](crates/keeva_platform/tests/contract.rs) check layer boundaries, design tokens, zero skipped tests, and cross-platform capability parity.

## Download

Download packages from [GitHub Releases](https://github.com/iamdennisme/keeva/releases). Replace `<version>` below with the release version:

| Platform | Package |
| --- | --- |
| macOS arm64 | `Keeva-<version>-macos-arm64.dmg` |
| Windows x64 | `Keeva-<version>-x64-setup.exe` |
| Linux x64 | `Keeva-<version>-linux-x64.deb`, `Keeva-<version>-linux-x64.tar.gz` |
| Android arm64 | `Keeva-<version>-android-arm64.apk` |
| Chrome Desktop | `Keeva-<version>-chrome-extension.zip` |

Verify downloads against the release's `SHA256SUMS.txt`. Extract the Chrome extension ZIP and load the extracted directory through **Load unpacked** in `chrome://extensions` with Developer mode enabled. Install Keeva on the same desktop for the local bridge.

## Build from source

### Prerequisites

- Rust pinned in [`rust-toolchain.toml`](rust-toolchain.toml), including `rustfmt` and `clippy`.
- Flutter pinned in [`.flutter-version`](.flutter-version) via [fenv](https://github.com/gavinliu/fenv). Override with `FLUTTER=flutter DART=dart` if you manage Flutter directly.
- Python 3 (plus `Pillow` for installer packaging and installer tests) for architecture checks, UI lints, token generation, and packaging scripts.
- Platform SDKs: Xcode on macOS, Visual Studio, CMake, and Inno Setup 6.6+ on Windows, Linux desktop build deps (`clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `libsecret-1-dev`, `libayatana-appindicator3-dev`, `libgdk-pixbuf-2.0-dev`, `libpng-dev`, `liblzma-dev`), Android SDK and NDK `28.2.13676358` with the `aarch64-linux-android` Rust target on Android, and Node.js with the `wasm32-unknown-unknown` target for the Chrome extension.
- Use only locally generated synthetic KDBX files from `test-vaults/` during development and testing. Never open real vaults.
- In Mainland China, export `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'` when needed.

### Local configuration

#### Dropbox OAuth App Key

The repository does not bundle a Dropbox App Key. You can inject one at build time or set a custom App Key at runtime in Settings, then Dropbox.

1. Copy [`.env.example`](.env.example) to `.env`, which Git ignores:

   ```sh
   cp .env.example .env
   ```

2. Create a Scoped Access app in the [Dropbox App Console](https://www.dropbox.com/developers/apps):
   - Add Redirect URI `keeva://auth/dropbox`.
   - Enable `account_info.read`, `files.metadata.read`, `files.content.read`, and `files.content.write`, then click Submit.
3. Set `KEEVA_DROPBOX_CLIENT_ID` in `.env` to your public App key, not the App secret.

#### Release signing

Debug builds and automated tests do not need release signing. For signed macOS or Android release builds, copy [`.signing.env.example`](.signing.env.example) to `.signing.env` and fill in your local signing identity or keystore:

```sh
cp .signing.env.example .signing.env
chmod 600 .signing.env
```

### Quick start and checks

```sh
fenv install
make check    # Design tokens, UI lints, arch boundaries, rustfmt/clippy, dart format/analyze
make test     # Rust workspace + fake-platform flow tests and Flutter widget/unit tests
```

### Platform builds and native tests

```sh
# macOS (Apple Silicon)
make build-rust
make build-macos
make build-macos-release
make test-swift

# Linux (x64 or arm64)
make build-rust-linux
make build-linux
make build-linux-release
make test-linux
make package-linux
make test-package-linux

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

- On Windows 11 `x64` or `arm64`, run C++/WinRT native contract tests with `ctest --test-dir <build-dir> -C Release` and build installers with `make package-windows`.
- See [`Makefile`](Makefile) for all build, check, test, code generation (`make tokens`, `make icons`, `make frb`), screenshot (`make shots`, `make showcase`), and packaging targets.

## Repository layout

| Path | Responsibility |
| --- | --- |
| [`app/`](app/) | Shared Flutter UI and native platform hosts for macOS, Android, Windows, and Linux |
| [`crates/keeva_core/`](crates/keeva_core/) | Business rules, KDBX 4.0 and 4.1 codec, protocol state machines, and epoch or generation revocation |
| [`crates/keeva_facade/`](crates/keeva_facade/) | Single FRB UI facade and shared HTTPS transport adapter |
| [`crates/keeva_platform/`](crates/keeva_platform/) | Stateless platform atomic operations, request and outcome types, and cross-end contract tests |
| [`extensions/chrome/`](extensions/chrome/) | Chrome autofill extension and shared Rust and WASM Noise encryption module |
| [`vendor/keepass/`](vendor/keepass/) | Patched `keepass-rs` with bounded parsing limits |
| [`design/`](design/) | [Design tokens](design/tokens.json), [icon glyph definitions](design/glyphs.json), [master app icon](design/keeva_icon.svg), and brand mark |
| [`CHANGELOG.md`](CHANGELOG.md) | Release notes and version history |
| [`docs/`](docs/) | [Third-party notices](docs/THIRD_PARTY_NOTICES.md) and promotional screenshots in [`docs/screenshots/`](docs/screenshots/) generated by `make showcase` |
| [`installer/`](installer/) | Shared macOS, Windows, and Linux installer metadata and contract specification |
| [`tools/`](tools/) | Token generator, architecture and UI static checks, and macOS, Windows, and Linux signing or packaging scripts |
| [`AGENTS.md`](AGENTS.md) | Repository rules and safety boundaries |

## Community

Use [GitHub Issues](https://github.com/iamdennisme/keeva/issues) for bug reports and feature requests.

**Friend Links** · [LINUX DO](https://linux.do/)

## License

Keeva source code is licensed under [Apache-2.0](LICENSE). See [NOTICE](NOTICE) and [third-party notices](docs/THIRD_PARTY_NOTICES.md) for attribution and separate terms for bundled assets and vendored code. MiSans fonts retain Xiaomi's font license and are not covered by Apache-2.0.

Report security vulnerabilities privately as described in [SECURITY.md](.github/SECURITY.md). Do not include real vaults or credentials in reports.
