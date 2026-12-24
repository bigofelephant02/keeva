<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="76" height="76" />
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

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
    <img src="docs/screenshots/hero-light.png" alt="Keeva desktop and Android workspace" width="100%" />
  </picture>
</p>

Keeva manages standard KeePass KDBX 4.0 and 4.1 vaults across macOS, Windows, Linux, Android, and Chrome. Open files locally or connect WebDAV and Dropbox directly, with an encrypted offline cache when you lose connectivity.

## Why Keeva

- **Cross-platform.** One consistent workspace across macOS, Windows, Linux, Android, and Chrome Desktop.
- **Local cache.** Remote vaults stay encrypted locally for read-only offline lookup, search, copy, and TOTP codes.
- **Personal ownership.** No accounts, no subscriptions, no developer servers, and standard KDBX files you can move anywhere.
- **Modern design.** Six light and dark Liquid Glass themes, standard material mode, four icon packs, and a monochrome app icon.

## Highlights

- **Lossless KDBX 4.0 and 4.1.** Nested groups, multi-tag filters, Chinese Pinyin search, favorites, recycle bin, version history, in-memory text and image previews, undo and redo, and write guards that preserve unknown fields and metadata.
- **Local, WebDAV, and Dropbox.** Browse local and remote vaults in one picker. Strict HTTPS and conflict checks prevent silent overwrites across devices, and verified remote vaults stay readable offline.
- **Dedicated TOTP view (v1.1.0).** Live batch codes, pinned favorites, expiry red warnings, standalone TOTP-only entries, screen/camera/webpage QR scanning before opening the editor, and an optional unlock landing page.
- **Fast unlock and autofill.** Biometrics, system keyrings, and KeePass keyfiles (plus local `.keyx` creation). Closing the desktop window keeps the vault unlocked with low memory and restores immediately from the tray or Dock. Chrome and Android autofill support passwords, TOTP codes, and passkeys.
- **Generator and import/export.** Generate random passwords or passphrases from the unlock screen, tray, or editor. Import CSV, unencrypted Bitwarden JSON, or KDBX; export encrypted KDBX 4.1 or master-password-confirmed CSV.

## Screenshots

<p align="center">
  <img src="docs/screenshots/themes-showcase.png" alt="Keeva Liquid Glass themes" width="100%" />
  <br />
  <sub>Six light and dark Liquid Glass themes with standard material and four icon packs.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/totp-showcase.png" alt="Keeva dedicated TOTP authenticator view" width="100%" />
  <br />
  <sub>Dedicated TOTP authenticator view (v1.1.0) with live batch codes, pins, and expiry warnings.</sub>
</p>

<details>
<summary>More screenshots: quick unlock, remote vaults, generator, and Android</summary>

<p align="center">
  <img src="docs/screenshots/features-workflow.png" alt="Quick unlock, remote vault browser, and password generator" width="100%" />
  <br />
  <sub>Quick unlock with keyfiles, unified remote vault browsing, and the built-in password generator.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/mobile-showcase.png" alt="Keeva Android interface" width="100%" />
  <br />
  <sub>Android biometric unlock, entry details with passkey and TOTP, and vault list.</sub>
</p>

</details>

## Download

Download releases from [GitHub Releases](https://github.com/iamdennisme/keeva/releases). Replace `<version>` with the release number.

| Platform | Requirement | Package |
| --- | --- | --- |
| macOS | 15.0+ (Apple Silicon `arm64`) | `Keeva-<version>-macos-arm64.dmg` |
| Windows | 11 22H2+ (`x64`) | `Keeva-<version>-x64-setup.exe` |
| Linux | `x64` desktop | `Keeva-<version>-linux-x64.deb`, `Keeva-<version>-linux-x64.tar.gz` |
| Android | 12 / API 31+ (`arm64-v8a`) | `Keeva-<version>-android-arm64.apk` |
| Chrome | Desktop Chrome | `Keeva-<version>-chrome-extension.zip` |

<details>
<summary>Verify checksums and install the Chrome extension</summary>

1. Verify every downloaded archive against `SHA256SUMS.txt` on the release page.
2. Extract `Keeva-<version>-chrome-extension.zip`, open `chrome://extensions`, turn on Developer mode, and select **Load unpacked**.
3. Keep Keeva desktop installed on the same computer for encrypted local pairing.

</details>

## Privacy and security

- **Verified saves.** Checks for external changes before saving and decrypts the vault back to confirm success.
- **Clean locks.** Locking, switching vaults, screen lock, sleep, or quitting clears sensitive data from memory and drops stale callbacks.
- **Clipboard and capture defense.** Timed clipboard clears remove only Keeva's copy, and supported platforms block screen capture.
- **Zero telemetry.** No accounts, no tracking, and no developer servers. Optional diagnostic logs stay off and local.

Details live in [Architecture and security model](docs/ARCHITECTURE.md).

## Documentation and community

- [Architecture and building from source](docs/ARCHITECTURE.md) covers layer boundaries, security internals, SDK setup, and build commands.
- [CHANGELOG.md](CHANGELOG.md) records release history.
- [GitHub Issues](https://github.com/iamdennisme/keeva/issues) tracks bugs and feature requests.
- Friend link: [LINUX DO](https://linux.do/).

## License

Source code is licensed under [Apache-2.0](LICENSE). See [NOTICE](NOTICE) and [third-party notices](docs/THIRD_PARTY_NOTICES.md) for bundled assets and vendored code. MiSans fonts retain Xiaomi's font license.

Report security vulnerabilities privately via [SECURITY.md](.github/SECURITY.md). Do not attach real vaults or credentials.
