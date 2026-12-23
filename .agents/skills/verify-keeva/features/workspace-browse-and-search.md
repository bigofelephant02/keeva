# Workspace browse and search

Workspace browse and search lets a user navigate groups, tags, favorites, and the recycle bin, filter entries with keyword or Chinese Pinyin search, sort results, inspect entry details and fixed-width TOTP codes, preview bounded attachments in memory, and browse entry version history.

## Sub-features

- `workspace-scopes` switches between All, Favorites, nested Groups, Tags, and Recycle Bin with accurate counts.
- `workspace-search-sort` filters entries by title/notes/keywords with debounce, clears queries, and changes sort order.
- `workspace-reader` displays entry details, read-only vault identity, and library info card even when the sidebar is collapsed.
- `workspace-totp` renders live countdown TOTP codes (`workspace-copy-totp`) with fixed-width spacing.
- `workspace-media-history` previews bounded text/image attachments in memory and browses per-entry version history without writing temp files.

## How to get to it (user POV)

- Unlock any vault to land on the workspace list/reader shell (`AppShell`).
- Choose `All`, `Favorites`, a nested group, a tag filter, or `Recycle Bin` from the sidebar (or drawer on compact width).
- Type in the workspace search box, open the sort menu, select an entry row, or open its attachment preview / version history panel.

## Driving it with keeva_ctl

Preconditions:

- `keeva_ctl.py launch --run-id <run-id>` and `keeva_ctl.py doctor --run-id <run-id>` both passed.
- Synthetic fixtures exist inside `target/verify-keeva/runs/<run-id>/scratch/`.

- **Visual + test drive.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py drive --run-id <run-id> --feature workspace-browse-and-search --with-shots --with-tests`. Exit code `0` writes `workspace-browse-and-search-proof.json`, `workspace-browse-and-search-shots.log`, `workspace-browse-and-search-tests.log`, and PNGs under `target/verify-keeva/evidence/<run-id>/shots/`.
- **Optional real host check.** Add `--with-ui` when verifying macOS window insets/FRB alongside workspace changes.
- **Stable handles.** Drive via `workspace-search`, `workspace-search-clear`, `workspace-sort`, `workspace-favorites`, `workspace-tags`, `workspace-library-info`, `workspace-copy-totp`, `workspace-attachment-preview`, `workspace-attachment-image`, `workspace-history`, `history-version-0`, and `workspace-media-close`.
- **Behavioral tests.** The `--with-tests` leg runs `flutter test test/phase1_workspace_test.dart test/reader_media_test.dart` and `cargo test --locked -p keeva_core --test flow`.
- **Targeted shot proof.** The `--with-shots` leg renders empty, read error, search, sort, note search, read-only, and tag filter states across desktop (`1280x800`) and phone (`390x844`) layouts.

## Gotchas

- Workspace search is debounced (`KDurations.searchDebounce`); wait for the debounce window plus settle before asserting filtered results.
- Group views intentionally omit A/B section headers (`workspace-section-A`, `workspace-section-B`).
- Screenshots must never request revealed secret values; keep verification strictly on masked projections and synthetic data.
- `app/integration_test/macos_host_test.dart` does not yet click through workspace entries in the live macOS window; pair `--with-shots` and `--with-tests` with `--with-ui` and report the boundary accurately.
