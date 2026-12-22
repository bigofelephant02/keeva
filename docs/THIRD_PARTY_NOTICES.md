# Third-party notices

Keeva source code is licensed under [Apache-2.0](../LICENSE). Third-party code, data, and assets retain the licenses listed below. The Keeva license does not replace these terms.

This file covers bundled assets and vendored code. Rust, Flutter, and native package dependencies also retain their upstream licenses.

## Solar icons

- Author: 480 Design.
- Source: [Solar](https://www.figma.com/community/file/1166831539721848736).
- License: [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/).
- Package: `@iconify-json/solar@1.2.18`, `solar-duotone`.
- Use: selected SVG glyphs in [glyphs.json](../design/glyphs.json), converted to Flutter rendering data.
- Changes: subset selection and conversion for Keeva rendering.

## EFF 2016 large wordlist

- Author: Electronic Frontier Foundation.
- Source: [New wordlists for random passphrases](https://www.eff.org/deeplinks/2016/07/new-wordlists-random-passphrases).
- License: [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/).
- Use: [eff_large_wordlist_2016.txt](../crates/keeva_core/resources/eff_large_wordlist_2016.txt) for passphrase generation.
- Changes: none.

## MingCute icons

- Author: MingCute Design.
- Source: [MingCute](https://github.com/Richard9394/MingCute).
- License: [Apache-2.0](https://github.com/Richard9394/MingCute/blob/main/LICENSE).
- Package: `@iconify-json/mingcute@1.2.10`, `mingcute-fill`.
- Use: selected SVG glyphs in [glyphs.json](../design/glyphs.json).
- Changes: subset selection and conversion for Keeva rendering.

## Phosphor icons

- Author: Phosphor Icons.
- Source: [Phosphor core](https://github.com/phosphor-icons/core).
- License: [MIT](https://github.com/phosphor-icons/core/blob/main/LICENSE).
- Package: `@iconify-json/ph@1.2.2`, `phosphor-duotone`.
- Use: selected SVG glyphs in [glyphs.json](../design/glyphs.json).
- Changes: subset selection and conversion for Keeva rendering.

## Huge icons

- Author: Hugeicons.
- Source: [Hugeicons on Iconify](https://icon-sets.iconify.design/icon-sets/hugeicons/).
- License: MIT, as recorded in [glyphs.json](../design/glyphs.json).
- Package: `@iconify-json/hugeicons@1.2.36`.
- Use: selected SVG glyphs in [glyphs.json](../design/glyphs.json).
- Changes: subset selection and conversion for Keeva rendering.

## keepass-rs

- Author: Stefan Seemayer. Copyright (c) 2019 Stefan Seemayer.
- Source: [keepass-rs](https://github.com/sseemayer/keepass-rs).
- License: [MIT](../vendor/keepass/LICENSE).
- Use: [vendor/keepass](../vendor/keepass/) for KDBX parsing and writing.
- Changes: bounded parsing and Keeva integration patches. See [UPSTREAM.json](../vendor/keepass/UPSTREAM.json) and [keeva.patch](../vendor/keepass/keeva.patch).

## MiSans fonts

Copyright (c) Xiaomi Inc. All rights reserved.

MiSans 10k and MiSans Latin use the Xiaomi MiSans Font Intellectual Property License Agreement. This is a separate font license, not an OSI open-source license. The bundled notices describe free personal and commercial use; Apache-2.0 does not apply to these font files.

- MiSans 10k: [font notice](../app/assets/fonts/misans_10k/LICENSE.txt) and [source metadata](../app/assets/fonts/misans_10k/SOURCE.json).
- MiSans Latin: [font notice](../app/assets/fonts/misans_latin/LICENSE.txt) and [source metadata](../app/assets/fonts/misans_latin/SOURCE.json).
- Changes: MiSans 10k is character-subsetted. Both families have OS/2 `usWeightClass` normalized to 400, 500, and 600. Glyph outlines and metrics are unchanged.

The bundled font notices are summaries, not the full Xiaomi agreement. Before redistributing or modifying these fonts, obtain and review the complete agreement from Xiaomi. These notices do not grant additional font rights.
