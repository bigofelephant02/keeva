# Entry draft and structure

Entry draft and structure lets a user create entries from built-in templates, edit fields/groups/tags/TOTP/attachments in a transactional draft, cancel dirty drafts with discard confirmation, manage groups, move or recycle entries, restore from the recycle bin, and permanently delete versions or recycled entries.

## Sub-features

- `draft-templates` creates entries from Login, Secure Note, Bank Card, Identity, and Server/SSH templates.
- `draft-edit-discard` edits fields, triggers save or discard confirmation on cancel, and guards unsubmitted input.
- `draft-attachments` adds and replaces attachments with explicit overwrite confirmation.
- `structure-groups-move` creates/renames groups and moves entries after previewing the target location.
- `structure-recycle-history` moves entries to the recycle bin (with undo), restores to a chosen group, and confirms permanent deletion.

## How to get to it (user POV)

- Click `新建` (`workspace-new-entry`) in the workspace header or list empty state to open a template draft.
- Select an entry and click edit (`workspace-edit-entry`) to open the draft editor.
- Open the sidebar/header actions to create a group (`workspace-new-group`), rename/move/remove items, or restore/delete inside the recycle bin.

## Driving it with keeva_ctl

Preconditions:

- `keeva_ctl.py launch --run-id <run-id>` and `keeva_ctl.py doctor --run-id <run-id>` both passed.
- Vault is writable (not read-only and safe publication is available).

- **Visual + test drive.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py drive --run-id <run-id> --feature entry-draft-and-structure --with-shots --with-tests`. Exit code `0` writes `entry-draft-and-structure-proof.json` and 2x template/group/restore PNGs under `target/verify-keeva/evidence/<run-id>/shots/`.
- **Optional real host check.** Add `--with-ui` to run `make test-ui` on macOS as well.
- **Stable handles.** Drive via `workspace-new-entry`, `workspace-edit-entry`, `workspace-draft-editor`, `workspace-draft-title`, `workspace-draft-group`, `workspace-draft-template`, `workspace-draft-save`, `workspace-draft-cancel`, `workspace-draft-add-attachment`, `workspace-new-group`, `workspace-entry-actions`, `workspace-entry-move`, `workspace-entry-remove`, `workspace-entry-restore`, `workspace-structure-name`, `workspace-structure-select`, and `workspace-structure-cancel`.
- **Behavioral tests.** The `--with-tests` leg runs `flutter test test/phase1_draft_settings_test.dart` and `cargo test --locked -p keeva_core --test flow save`.
- **Extended shot capture.** Run `python3 -B .agents/skills/verify-keeva/scripts/keeva_ctl.py shots --run-id <run-id> --file test_shots/workspace_shots_test.dart --name "正式工作区草稿桌面和手机 / light"` to inspect draft edit and discard confirmation dialogs.

## Gotchas

- Save requires lossless KDBX round-trip and source-hash verification; read-only vaults disable write actions instead of dropping fields.
- Attachment replacement requires explicit confirmation (`workspace-draft-add-attachment` -> confirm `替换`) and stays pending until draft save completes.
- Selecting a destination inside move/restore dialogs must not commit until `workspace-structure-select` is pressed.
- Draft tests in `test_shots` use synthetic projections; persistent atomic write + read-back verification lives in `crates/keeva_core/tests/flow/save.rs`.
