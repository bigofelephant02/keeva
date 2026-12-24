<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>A cross-platform, local-first KeePass password manager with offline cache and modern design.</strong></p>
  <p>
    <a href="https://keeva.taicheng.tech/"><img src="https://img.shields.io/badge/Website-keeva.taicheng.tech-18181B?style=flat-square" alt="Website" /></a>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux%20%C2%B7%20Android%20%C2%B7%20Chrome-1F7A6E?style=flat-square" alt="Platforms" />
    <a href="https://github.com/iamdennisme/keeva/releases"><img src="https://img.shields.io/github/v/release/iamdennisme/keeva?style=flat-square" alt="Latest release" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache--2.0-4C1?style=flat-square" alt="Apache-2.0" /></a>
  </p>
  <p>
    <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <a href="#screenshots">Screenshots</a> ·
    <a href="#features">Features</a> ·
    <a href="#privacy-and-safety">Privacy</a> ·
    <a href="#platform-support">Platforms</a> ·
    <a href="#download">Download</a> ·
    <a href="CHANGELOG.md">Changelog</a> ·
    <a href="docs/TECHNICAL.md">Technical docs</a>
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

Keeva keeps your passwords, two-factor codes, and passkeys inside standard KeePass KDBX 4.0 and 4.1 vaults that you own. Open the same vault across macOS, Windows, Linux, Android, and Chrome. Keep your files local or connect WebDAV and Dropbox directly, with encrypted offline access when the network is gone.

| Pillar | What you get |
| --- | --- |
| Cross-platform | Consistent experience on macOS, Windows, Linux, Android, and Chrome Desktop. |
| Local cache | Local files and remote vaults backed by an encrypted read-only offline cache. |
| Personal ownership | No accounts, no subscriptions, no developer servers, and lossless KDBX 4.0 / 4.1 files you can move anywhere. |
| Modern design | Six light and dark Liquid Glass themes, standard material mode, four icon packs, and a monochrome app icon. |

## Screenshots

<p align="center">
  <img src="docs/screenshots/themes-showcase.png" alt="Keeva Liquid Glass themes" width="100%" />
  <br />
  <sub>Six Liquid Glass color palettes across light and dark modes, with selectable standard material and four icon packs.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/totp-showcase.png" alt="Keeva dedicated TOTP authenticator view" width="100%" />
  <br />
  <sub>New in v1.1.0: dedicated TOTP authenticator view with live batch codes, pinned favorites, expiry warnings, and mobile support.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/features-workflow.png" alt="Quick unlock, remote vaults, and password generator" width="100%" />
  <br />
  <sub>Quick unlock with keyfiles, unified local, WebDAV, and Dropbox browsing, and the built-in password generator.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/mobile-showcase.png" alt="Keeva Android interface" width="100%" />
  <br />
  <sub>Responsive Android interface with biometric quick unlock, TOTP codes, and passkey summaries.</sub>
</p>

## Features

### Personal vault management with lossless compatibility

- Organize credentials with nested groups, multi-tag filters, local per-vault favorites, recycle bin restore, and Chinese Pinyin search. Both draft edits and saved structural changes support undo and redo.
- Create entries from built-in templates with protected custom fields. Revealed secrets re-mask automatically after a timeout.
- Preview text and static image attachments (PNG, JPEG, simple WebP) in memory without writing temporary files. Browse entry version history, export historical attachments, and delete single versions.
- Open and save standard KDBX 4.0 and 4.1 files while preserving unknown fields, custom icons, UUIDs, protection flags, and metadata. Keeva blocks saves when a lossless round-trip cannot be guaranteed.

### Local-first storage with encrypted offline cache

- Open or create local `.kdbx` files and browse WebDAV or Dropbox directories from one picker. Recent vaults stay handy, and expired authorizations can be renewed in place.
- HTTPS is required on every WebDAV connection, and conflict checks stop accidental overwrites across devices. Dropbox connects directly with OAuth and supports a custom App Key.
- Remote vaults that pass verification keep an encrypted local read-only cache. When offline or on a flight, you can still unlock, search, copy passwords, and read TOTP codes without touching the remote file.

### Dedicated TOTP authenticator view and password generator

- New in v1.1.0: browse all two-factor entries from a dedicated sidebar authenticator view. Read live batch codes at a glance, pin frequently used codes, spot expiring codes with red warnings, and store standalone TOTP-only entries.
- Add codes by typing, dropping an image, reading the clipboard, capturing the screen on macOS, Windows, or Linux, scanning from the Android camera or gallery, or scanning a webpage QR code in Chrome. Set up TOTP before opening the full editor, and optionally choose the authenticator view as your default landing screen after unlock.
- Generate strong random passwords or memorable passphrases from the unlock screen, menu bar or tray, or entry editor.
- Import generic CSV, unencrypted Bitwarden JSON, and KDBX 4.0 or 4.1 vaults into a dated top-level group. Export encrypted KDBX 4.1 copies, or plaintext CSV after an explicit warning and master-password check.

### Cross-platform quick unlock, instant resume, and autofill

- Unlock with standard KeePass keyfiles (XML v1.0/v2.0, binary, hex, SHA-256) and create `.keyx` keyfiles locally. Use macOS Touch ID, Windows Hello or TPM, Linux keyring, or Android biometrics for quick unlock.
- Live credential checks on the unlock screen give faster feedback. On desktop, closing the main window keeps your vault unlocked in the background with lower memory usage, and reopening from the tray or Dock restores your workspace right away.
- Pair the Chrome extension locally for password fill, multi-step form relay, webpage QR scanning, and WebAuthn passkey creation and sign-in.
- On Android, fill passwords and TOTP codes through system autofill, and create or use passkeys through Credential Provider on Android 14+.

### Modern, customizable interface

- Choose from six Liquid Glass color palettes in light and dark modes, switch to a standard material look, and pick from four icon packs.
- Desktop and Android share one clear visual system, paired with a monochrome sculptural `K` app icon.

## Privacy and safety

- **No silent overwrites**: Before saving, Keeva checks whether the vault changed externally. After saving, Keeva reads and decrypts the file back to confirm the write succeeded.
- **Automatic cleanup**: Locking, switching vaults, screen lock, sleep, or quitting clears drafts and decoded secrets from memory and cancels stale background work.
- **Clipboard and screen defense**: Sensitive clipboard entries clear on a timer without touching content you copied elsewhere. Supported platforms also block screen capture during sensitive viewing.
- **Zero telemetry and no backend**: Keeva has no user accounts, no developer servers, and no tracking. Optional diagnostic logs stay off by default and remain local.

For architecture, cryptography, atomic write mechanisms, and source build details, see [docs/TECHNICAL.md](docs/TECHNICAL.md).

## Platform support

| Platform | Minimum version | Highlights |
| --- | --- | --- |
| macOS | 15.0+ (Apple Silicon `arm64`) | Touch ID and Keychain, screen QR scan, menu bar and tray, Chrome local bridge |
| Windows | 11 22H2+ (`x64` or `arm64`) | Windows Hello and TPM, screen QR scan, tray, Chrome local bridge |
| Linux | `x64` or `arm64` desktop | System keyring, screen QR scan, tray, Chrome local bridge, `.deb` and `.tar.gz` |
| Android | 12 / API 31+ (`arm64-v8a`) | Biometric unlock, camera and gallery QR scan, autofill, passkeys on Android 14+ |
| Chrome | Desktop Chrome | Encrypted local pairing, password fill, webpage QR scan, WebAuthn passkeys |

## Download

Download installers from [GitHub Releases](https://github.com/iamdennisme/keeva/releases). Replace `<version>` with the release version:

| Platform | Package |
| --- | --- |
| macOS arm64 | `Keeva-<version>-macos-arm64.dmg` |
| Windows x64 | `Keeva-<version>-x64-setup.exe` |
| Linux x64 | `Keeva-<version>-linux-x64.deb`, `Keeva-<version>-linux-x64.tar.gz` |
| Android arm64 | `Keeva-<version>-android-arm64.apk` |
| Chrome Desktop | `Keeva-<version>-chrome-extension.zip` |

Verify downloads against `SHA256SUMS.txt` on the release page. To install the Chrome extension, extract the ZIP, open `chrome://extensions`, turn on Developer mode, and select **Load unpacked**. Keep Keeva desktop installed on the same computer for local pairing.

## Technical docs and building from source

Architecture diagrams, security internals, platform build baselines, Dropbox App Key configuration, release signing, and repository layout live in [docs/TECHNICAL.md](docs/TECHNICAL.md).

Release history is documented in [CHANGELOG.md](CHANGELOG.md).

## Community

Use [GitHub Issues](https://github.com/iamdennisme/keeva/issues) for bug reports and feature requests.

**Friend Links** · [LINUX DO](https://linux.do/)

## License

Keeva source code is licensed under [Apache-2.0](LICENSE). See [NOTICE](NOTICE) and [third-party notices](docs/THIRD_PARTY_NOTICES.md) for attribution and separate terms for bundled assets and vendored code. MiSans fonts retain Xiaomi's font license and are not covered by Apache-2.0.

Report security vulnerabilities privately as described in [SECURITY.md](.github/SECURITY.md). Do not include real vaults or credentials in reports.
