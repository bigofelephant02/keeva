<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="80" height="80" />
  <h1>Keeva</h1>
  <p>Cross-platform, local-first KeePass password manager.</p>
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
    <a href="docs/CUSTOM_RELEASE_MAINTENANCE.zh-CN.md">Custom fork maintenance</a>
  </p>
  <p><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
  <img src="docs/screenshots/hero-light.png" alt="Keeva macOS immersive workspace and Android mobile interface" width="100%" />
</picture>

<p align="center"><sub>macOS immersive workspace &amp; Android · Liquid Glass</sub></p>

## Overview

| Pillar | What you get |
| --- | --- |
| **Cross-platform** | One consistent workspace across macOS, Windows, Linux, Android, and Chrome Desktop. |
| **Local cache** | Verified remote vaults stay encrypted locally for offline lookup, search, copy, and TOTP codes. |
| **Personal ownership** | No accounts, no subscriptions, no developer servers. Standard KDBX files move anywhere. |
| **Liquid Glass UI** | Six light and dark themes, standard material switch, four icon packs, and a monochrome app icon. |

## Dedicated TOTP view (v1.1.0)

Live batch codes, pinned favorites, expiry warnings, standalone TOTP-only entries, quick QR setup, and optional unlock landing.

![Keeva dedicated TOTP authenticator view across macOS and Android](docs/screenshots/totp-showcase.png)

## Six Liquid Glass themes across macOS &amp; Windows 11

Native immersive titlebars on macOS and Windows 11, paired with six light and dark Liquid Glass palettes, standard material mode, and four icon packs.

![Keeva six Liquid Glass themes across macOS and Windows 11](docs/screenshots/themes-showcase.png)

<details>
<summary>More screenshots: macOS &amp; Windows 11 workflows and Android</summary>

![Quick unlock on macOS, remote vault browser on Windows 11, and password generator on macOS](docs/screenshots/features-workflow.png)

![Keeva Android interface: biometric unlock, TOTP and passkeys, and Emerald light list](docs/screenshots/mobile-showcase.png)

</details>

## Everyday capabilities

- **Lossless KDBX 4.0 / 4.1.** Nested groups, multi-tag filters, Chinese Pinyin search, favorites, recycle bin, version history, in-memory previews, undo and redo, and write guards that preserve unknown fields.
- **Local, WebDAV, and Dropbox.** Manage every source in one picker with strict HTTPS, conflict checks, and an encrypted local read-only cache for offline use.
- **Quick unlock and autofill.** Biometrics, system keyrings, and KeePass keyfiles (plus local `.keyx` creation). Closing the desktop window keeps the vault unlocked with low memory and restores immediately from the tray or Dock. Chrome and Android autofill support passwords, TOTP codes, and passkeys.
- **Generator and migration.** Built-in random password and passphrase generator on the unlock screen, tray, and editor. Import CSV, unencrypted Bitwarden JSON, or KDBX; export encrypted KDBX 4.1 or master-password-confirmed CSV.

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

## Star History

<a href="https://www.star-history.com/#iamdennisme/keeva&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=iamdennisme/keeva&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=iamdennisme/keeva&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=iamdennisme/keeva&type=Date" width="100%" />
  </picture>
</a>

## Community and license

Report bugs or request features in [GitHub Issues](https://github.com/iamdennisme/keeva/issues). Report security vulnerabilities privately via [SECURITY.md](.github/SECURITY.md) without real vaults or credentials.

Source code is licensed under [Apache-2.0](LICENSE). See [NOTICE](NOTICE) and [third-party notices](docs/THIRD_PARTY_NOTICES.md) for bundled assets and vendored code. MiSans fonts retain Xiaomi's font license.

Friend link: [LINUX DO](https://linux.do/)
