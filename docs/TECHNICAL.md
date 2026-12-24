# Keeva technical documentation

**English** | [简体中文](TECHNICAL.zh-CN.md) · Back to [README](../README.md)

This document covers Keeva's layered architecture, security implementation details, platform target baselines, source build steps, and repository layout. For product overview and downloads, see [README.md](../README.md).

[![CI](https://github.com/iamdennisme/keeva/actions/workflows/ci.yml/badge.svg)](https://github.com/iamdennisme/keeva/actions/workflows/ci.yml)

## Architecture

Keeva separates UI presentation from business rules, host runtime logic, and OS calls. Replacing Flutter requires only a new UI consumer. Adding an operating system requires only stateless atomic platform handlers behind the shared contract.

```mermaid
flowchart TD
    UI["Flutter UI (app/lib/pages & app/lib/ui)"] -->|"Typed intents & projections (FRB)"| Facade["Rust Facade & HostRuntime (crates/keeva_facade)"]
    UI -.->|"UI-only window & menu channel"| Channel["Thin Platform Channel (app/lib/platform)"]
    Facade -->|"Business rules & state machine"| Core["Rust Core (crates/keeva_core)"]
    Facade -->|"Shared HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"Stateless atomic capabilities & opaque Tokens"| Platform["Platform Contract (crates/keeva_platform)"]
    Platform -->|"Thin C-ABI (desktop) / JNI (Android)"| Hosts["Native Hosts (Swift / Kotlin / C++)"]
    Hosts <-->|"Local IPC / Native Messaging (Noise WASM)"| Ext["Chrome Extension (extensions/chrome)"]
```

- Dependencies flow strictly in one direction: `keeva_facade` depends on `keeva_core`, and `keeva_core` depends on `keeva_platform`. `keeva_core` contains no `unsafe` code, no OS conditional compilation, and no FRB or HTTP client dependencies.
- `HostRuntime`, `LocalIpcServer`, and the auto quick-unlock state machine live in Rust behind thin C-ABI bridges on macOS, Windows, and Linux, and behind JNI on Android.
- All remote vault HTTPS requests run on `keeva_facade` background workers with OS certificate validation via `rustls-platform-verifier`. Native hosts and Dart do not issue vault HTTP requests. URLs, OAuth tokens, and secret buffers do not cross Dart FFI.
- Closing the main desktop window keeps the vault unlocked in the background while tearing down the main Flutter engine to reduce memory usage. Reopening from the tray or Dock restores the UI against the live Rust session.
- [`tools/check_arch.py`](../tools/check_arch.py), [`tools/check_ui.py`](../tools/check_ui.py), [`tools/gen_tokens.py`](../tools/gen_tokens.py) with `--check`, and [`crates/keeva_platform/tests/contract.rs`](../crates/keeva_platform/tests/contract.rs) check layer boundaries, design tokens, feedback primitives, zero skipped tests, and cross-platform capability parity.

## Security implementation details

### Atomic writes and conflict checks

- Before saving, Rust verifies source identity and content hash to block external overwrites while keeping your draft intact.
- Platform hosts perform atomic replace and flush using native primitives: `F_FULLFSYNC` on macOS, `fd.sync()` on Android SAF, `FlushFileBuffers` with `ReplaceFileW` on Windows, and `renameat` with `fsync` on Linux.
- After flushing, Rust reads the file back and decrypts it before reporting success.
- Uncertain IO or network outcomes (`OutcomeUncertain`) trigger read-back verification instead of blind retries.

### Remote transport and offline cache

- WebDAV requires HTTPS on every hop, including LAN addresses and redirects, and verifies strong or unquoted `ETag` values with `If-Match` before writing. Creating a new remote vault checks target existence first to prevent overwriting an existing file.
- Dropbox uses PKCE OAuth (`keeva://auth/dropbox`), enforces conflict checks with `update(rev)` and `strict_conflict`, and supports a custom App Key.
- Verified remote vaults store an encrypted local read-only cache so you can unlock, search, copy, and read TOTP codes offline without modifying the remote copy.

### Memory, KDF, and stale callback revocation

- Locking, switching vaults, idle timeout, screen lock, sleep, or shutdown zeroizes in-memory drafts and decoded secrets via `Zeroizing`.
- Rust increments `epoch` and `generation` on lifecycle transitions so late platform or network callbacks are dropped.
- Argon2id KDF buffers use OS-mapped memory blocks in the patched [`vendor/keepass/`](../vendor/keepass/) crate.

### Capture protection, clipboard, and Chrome pairing

- Sensitive clipboard writes attach ownership tokens so timed clearing removes only Keeva's entry. On Linux, clipboard writes also set `x-kde-passwordManagerHint`.
- macOS enables `EnableSecureEventInput` and sets `NSWindow.sharingType = .none`. Android release builds set `FLAG_SECURE` and `android:allowBackup="false"`. Windows sets `WDA_EXCLUDEFROMCAPTURE`.
- The Chrome extension in [`extensions/chrome/`](../extensions/chrome/) pairs locally over Native Messaging using Rust and WASM Noise encryption. It performs two-phase read-only credential release, relays multi-step forms on the same origin, and blocks HTTPS downgrades.
- Keeva sends no telemetry. Diagnostic logging stays off by default, writes only local files, and redacts every field outside an allowlist.

### Keyfiles and KDBX compatibility

- Supports KeePass XML v1.0 and v2.0, 32-byte binary, 64-character hex, and SHA-256 keyfiles, plus local `.keyx` generation.
- Preserves unknown fields, custom icons, UUIDs, protection flags, and KDBX metadata on save. Keeva blocks writes when it cannot guarantee a lossless round-trip.
- Parses any bounded KDBX 4 `EndOfHeader` marker on open and writes the standard marker on save.
- Built-in attachments preview bounded text and static PNG, JPEG, and simple WebP images in memory without writing temporary files.

## Platform targets and verification scope

| Platform | Target baseline | Scope |
| --- | --- | --- |
| macOS | 15.0+ on Apple Silicon `arm64` | Swift host, thin C-ABI bridge, Touch ID (`biometryCurrentSet`) and Keychain, single-frame screen QR scan, system menus and tray, Chrome local bridge, Distribution PKG installer |
| Android | 12 / API 31+ on `arm64-v8a` with 16 KB page alignment | Kotlin host, JNI bridge, SAF file IO, Keystore biometrics, gallery and camera QR scan, `AutofillService` for password and TOTP suggestions, `CredentialProviderService` for passkey creation and sign-in plus read-only password/TOTP suggestions for `androidapp://` apps and allowlisted browsers (Android 14 / API 34+) |
| Windows | 11 22H2+ on `x64` or `arm64` | Win32 C++ Runner, thin C-ABI bridge, TPM and Windows Hello envelopes, single-frame screen QR scan, frameless titlebar, tray, independent settings engine, Inno Setup 6.6+ installer, Named Pipe IPC and Chrome Native Messaging bridge |
| Linux | `x64` or `arm64` desktop | GTK3 C++ Runner, thin C-ABI bridge, Secret Service via `libsecret-1`, XDG Desktop Portal single-frame screen QR scan, frameless CSD titlebar, tray, independent settings engine, Unix Domain Socket IPC and Chrome Native Messaging bridge, `.deb` and `.tar.gz` packages |
| Chrome extension | Chrome Desktop in `extensions/chrome/` | Rust and WASM Noise pairing, two-phase read-only fill, same-origin relay, webpage QR scan, WebAuthn passkey creation and sign-in chooser |

> [!NOTE]
> Passing `make check`, `make test`, `make test-swift`, `make test-linux`, `make test-android`, or `make test-extension` does not certify real-device hardware, signed PKG or APK packages, or OS service acceptance. Track development status and manual acceptance checklists in GitHub Issues.

## Build from source

### Prerequisites

- Rust pinned in [`rust-toolchain.toml`](../rust-toolchain.toml), including `rustfmt` and `clippy`.
- Flutter pinned in [`.flutter-version`](../.flutter-version) via [fenv](https://github.com/gavinliu/fenv). Override with `FLUTTER=flutter DART=dart` if you manage Flutter directly.
- Python 3 (plus `Pillow` for installer packaging, showcase generation, website asset sync, and installer tests).
- Platform SDKs:
  - macOS: Xcode.
  - Windows: Visual Studio, CMake, and Inno Setup 6.6+.
  - Linux: `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `libsecret-1-dev`, `libayatana-appindicator3-dev`, `libgdk-pixbuf-2.0-dev`, `libpng-dev`, and `liblzma-dev`.
  - Android: Android SDK, NDK `28.2.13676358`, and the `aarch64-linux-android` Rust target.
  - Chrome extension: Node.js and the `wasm32-unknown-unknown` Rust target.
- Use only locally generated synthetic KDBX files from `test-vaults/` during development and testing. Never open real vaults.
- In Mainland China, export `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'` when needed.

### Local configuration

#### Dropbox OAuth App Key

The repository does not bundle a Dropbox App Key. You can inject one at build time or set a custom App Key at runtime in Settings, then Dropbox.

1. Copy [`.env.example`](../.env.example) to `.env`, which Git ignores:

   ```sh
   cp .env.example .env
   ```

2. Create a Scoped Access app in the [Dropbox App Console](https://www.dropbox.com/developers/apps):
   - Add Redirect URI `keeva://auth/dropbox`.
   - Enable `account_info.read`, `files.metadata.read`, `files.content.read`, and `files.content.write`, then click Submit.
3. Set `KEEVA_DROPBOX_CLIENT_ID` in `.env` to your public App key, not the App secret.

#### Release signing

Debug builds and automated tests do not need release signing. For signed macOS or Android release builds, copy [`.signing.env.example`](../.signing.env.example) to `.signing.env` and fill in your local signing identity or keystore:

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
- See [`Makefile`](../Makefile) for all build, check, test, code generation (`make tokens`, `make icons`, `make frb`), screenshot (`make shots`, `make showcase`), and packaging targets.
- After running `make showcase`, run `python3 -B tools/sync_website_assets.py` to optimize and sync WebP and OG images into `website/assets/`.

## Repository layout

| Path | Responsibility |
| --- | --- |
| [`app/`](../app/) | Shared Flutter UI and native platform hosts for macOS, Android, Windows, and Linux |
| [`crates/keeva_core/`](../crates/keeva_core/) | Business rules, KDBX 4.0 and 4.1 codec, protocol state machines, and epoch or generation revocation |
| [`crates/keeva_facade/`](../crates/keeva_facade/) | Single FRB UI facade, `HostRuntime`, `LocalIpcServer`, and shared HTTPS transport adapter |
| [`crates/keeva_platform/`](../crates/keeva_platform/) | Stateless platform atomic operations, request and outcome types, and cross-end contract tests |
| [`extensions/chrome/`](../extensions/chrome/) | Chrome autofill extension and shared Rust and WASM Noise encryption module |
| [`vendor/keepass/`](../vendor/keepass/) | Patched `keepass-rs` with bounded parsing limits and OS-mapped Argon2id memory blocks |
| [`design/`](../design/) | [Design tokens](../design/tokens.json), [icon glyph definitions](../design/glyphs.json), [master app icon](../design/keeva_icon.svg), and brand mark |
| [`CHANGELOG.md`](../CHANGELOG.md) | Release notes and version history |
| [`docs/`](./) | Technical documentation, [third-party notices](THIRD_PARTY_NOTICES.md), and promotional screenshots in [`screenshots/`](screenshots/) generated by `make showcase` |
| [`website/`](../website/) | Static bilingual official website and privacy policy |
| [`installer/`](../installer/) | Shared macOS, Windows, and Linux installer metadata and contract specification |
| [`tools/`](../tools/) | Token generator, architecture and UI static checks, showcase and website asset scripts, and signing or packaging scripts |
| [`AGENTS.md`](../AGENTS.md) | Repository rules and safety boundaries |
