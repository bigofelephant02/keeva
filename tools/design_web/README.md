# Keelune dynamic-color study

> Historical color study. Since 2026-11-14 all page and component design reviews use the [unified H5](../../docs/design/reference/keelune-review.html). This experiment is not a current design source.

Internal H5 design preview, no vault connection. Edits exist only in page memory.

```sh
npm ci
npm run build
npm start
```

Open http://127.0.0.1:7357/. The local bundle is generated and ignored by Git.

Uses pinned Material Color Utilities 0.4.0 (Apache-2.0; bundled license comments preserved), HCT source colors, SchemeTonalSpot or SchemeFidelity, explicit 2021 scheme specification, light/dark and contrast levels 0 / 0.5 / 1. CSS receives computed paired semantic roles, not independent preset colors. Three swatches are source-color shortcuts only. Color picker does not read OS wallpaper colors. Tertiary emphasizes the entry identity; secondary containers style secondary actions and group tags; primary containers style selection. Error roles are shown in the role strip.

This quick study uses host fonts; non-Apple Harmony font integration remains in the Flutter workbench. Build success is not visual acceptance.

The workspace surfaces, reading text, and neutral boundaries use a fixed achromatic light/dark palette. Source color continues to generate action, selection, focus, identity, and status roles. This is an intentional product customization of the MD scheme; the neutral overrides do not change with the contrast selector.
