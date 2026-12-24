<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="80" height="80" />
  <h1>Keeva</h1>
  <p>Local-first, cross-platform KeePass password manager.</p>
  <p>
    <a href="https://github.com/iamdennisme/keeva/releases"><img src="https://img.shields.io/github/v/release/iamdennisme/keeva?style=flat-square&color=18181B" alt="Latest release" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-52525B?style=flat-square" alt="Apache-2.0" /></a>
    <a href="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml"><img src="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  </p>
  <p>
    <a href="https://keeva.taicheng.tech/">Website</a> ·
    <a href="#download">Download</a> ·
    <a href="CHANGELOG.md">Changelog</a> ·
    <a href="docs/ARCHITECTURE.md">Architecture</a> ·
    <a href="README.zh-CN.md">简体中文</a>
  </p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
  <img src="docs/screenshots/hero-light.png" alt="Keeva desktop and Android workspace" width="100%" />
</picture>

Keeva manages standard KeePass KDBX 4.0 and 4.1 vaults across macOS, Windows, Linux, Android, and Chrome. Keep your vault local or connect WebDAV and Dropbox directly, with an encrypted offline cache when you lose connectivity.

## Overview

| Pillar | What you get |
| --- | --- |
| **Cross-platform** | One workspace across macOS, Windows, Linux, Android, and Chrome Desktop. |
| **Local cache** | Remote vaults stay encrypted locally for offline lookup, search, copy, and TOTP codes. |
| **Personal ownership** | No accounts, no subscriptions, no developer servers. Standard KDBX files move anywhere. |
| **Liquid Glass UI** | Six light and dark themes, standard material mode, four icon packs, and a monochrome app icon. |

> [!TIP]
> **New in v1.1.0:** Dedicated TOTP authenticator view with live batch codes, pinned favorites, expiry warnings, standalone TOTP-only entries, quick QR setup, and optional unlock landing.

- **Lossless KDBX 4.0 / 4.1.** Nested groups, multi-tag filters, Chinese Pinyin search, favorites, recycle bin, version history, in-memory text and image previews, undo and redo, and write guards that preserve unknown fields.
- **Local, WebDAV, and Dropbox.** Manage every source in one picker with strict HTTPS and conflict checks to prevent silent overwrites.
- **Quick unlock and autofill.** Biometrics, system keyrings, and KeePass keyfiles (plus local `.keyx` creation). Closing the desktop window keeps the vault unlocked with low memory and restores immediately from the tray or Dock. Chrome and Android autofill support passwords, TOTP codes, and passkeys.
- **Generator and migration.** Built-in random password and passphrase generator on the unlock screen, tray, and editor. Import CSV, unencrypted Bitwarden JSON, or KDBX; export encrypted KDBX 4.1 or master-password-confirmed CSV.

## Screenshots

### Liquid Glass themes

![Keeva Liquid Glass themes](docs/screenshots/themes-showcase.png)

### Dedicated TOTP view (v1.1.0)

![Keeva dedicated TOTP authenticator view](docs/screenshots/totp-showcase.png)

<details>
<summary>More screenshots: quick unlock, remote vaults, generator, and Android</summary>

![Quick unlock, remote vault browser, and password generator](docs/screenshots/features-workflow.png)

![Keeva Android interface](docs/screenshots/mobile-showcase.png)

</details>

## Download

Get the latest installers from [GitHub Releases](https://github.com/iamdennisme/keeva/releases). Replace `<version>` with the release number.

| Platform | Requirement | Package |
| --- | --- | --- |
| macOS | 15.0+ (`arm64`) | `Keeva-<version>-macos-arm64.dmg` |
| Windows | 11 22H2+ (`x64`) | `Keeva-<version>-x64-setup.exe` |
| Linux | `x64` desktop | `Keeva-<version>-linux-x64.deb`, `Keeva-<version>-linux-x64.tar.gz` |
| Android | 12 / API 31+ (`arm64-v8a`) | `Keeva-<version>-android-arm64.apk` |
| Chrome | Desktop Chrome | `Keeva-<version>-chrome-extension.zip` |

<details>
<summary>Verify checksums and install the Chrome extension</summary>

1. Verify every downloaded archive against `SHA256SUMS.txt` on the release page.
2. Extract `Keeva-<version>-chrome-extension.zip`, open `chrome://extensions`, enable **Developer mode**, and select **Load unpacked**.
3. Keep Keeva desktop installed on the same computer for encrypted local pairing.

</details>

## Privacy and security

- **Verified saves.** Checks for external changes before writing and decrypts the vault back to confirm success.
- **Clean locks.** Locking, switching vaults, sleep, or quitting clears sensitive memory and drops stale callbacks.
- **Clipboard and screen defense.** Timed clipboard clears remove only Keeva's copy; supported platforms block screen capture.
- **Zero telemetry.** No accounts, no tracking, and no developer servers. Diagnostic logs stay off and local.

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for layer boundaries, security internals, and source build instructions.

## Community and license

Report bugs or request features in [GitHub Issues](https://github.com/iamdennisme/keeva/issues). Report security vulnerabilities privately via [SECURITY.md](.github/SECURITY.md) without real vaults or credentials.

Source code is licensed under [Apache-2.0](LICENSE). See [NOTICE](NOTICE) and [third-party notices](docs/THIRD_PARTY_NOTICES.md) for bundled assets and vendored code. MiSans fonts retain Xiaomi's font license.

Friend link: [LINUX DO](https://linux.do/)
