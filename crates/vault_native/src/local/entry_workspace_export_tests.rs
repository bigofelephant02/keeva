//! Internal encrypted artifacts for an independent complete KeePass comparison.
use super::entry_workspace_tests::commit_staged_attachment;
use super::structural_history_export_tests::Fixture;
use super::*;
use crate::api::*;
use serde::Deserialize;
use std::{
    fs,
    path::{Path, PathBuf},
};
#[derive(Deserialize)]
struct Targets {
    entry_id: String,
    group_id: String,
}
fn input() -> (Vec<u8>, Targets) {
    use keepass::db::Value;
    let mut db = keepass::db::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    let group_id = db.root().id().uuid().to_string();
    let nested = db.root_mut().add_group().id();
    let entry_id;
    {
        let mut group = db.group_mut(nested).unwrap();
        group.name = "Nested".into();
        let mut entry = group.add_entry();
        entry_id = entry.id().uuid().to_string();
        entry.set_unprotected("Title", "synthetic original");
        entry.set_protected("Password", "synthetic password");
        entry.add_attachment("shared.bin", Value::Unprotected(vec![7, 0, 255]));
        let previous = (*entry).clone();
        entry.history.get_or_insert_default().append_entry(previous);
    }
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        keepass::DatabaseKey::new().with_password("fixture-only"),
    )
    .unwrap();
    (bytes, Targets { entry_id, group_id })
}
fn root() -> Option<PathBuf> {
    let value = std::env::var_os("KEEPLUNE_SYNTHETIC_ENTRY_WORKSPACE_DIR")?;
    let repo = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .unwrap();
    let expected = repo.join("target/typed-entry-workspace-interop");
    assert!(
        !fs::symlink_metadata(&expected)
            .unwrap()
            .file_type()
            .is_symlink(),
        "synthetic workspace must not be a symlink"
    );
    let path = PathBuf::from(value).canonicalize().unwrap();
    assert!(
        path == expected.canonicalize().unwrap(),
        "synthetic workspace boundary mismatch"
    );
    assert!(
        fs::read(path.join(".marker")).unwrap() == b"KEEPLUNE_SYNTHETIC_TYPED_ENTRY_WORKSPACE_V1\n",
        "synthetic marker mismatch"
    );
    Some(path)
}
fn read(path: &Path) -> Vec<u8> {
    assert!(
        !fs::symlink_metadata(path).unwrap().file_type().is_symlink(),
        "synthetic input must not be a symlink"
    );
    let metadata = fs::metadata(path).unwrap();
    assert!(
        metadata.len() <= vault_kdbx::MAX_DATABASE_BYTES as u64,
        "synthetic input exceeds bound"
    );
    fs::read(path).unwrap()
}
fn output(path: &Path, bytes: &[u8]) {
    assert!(
        !fs::symlink_metadata(path).is_ok_and(|m| m.file_type().is_symlink()),
        "synthetic output must not be a symlink"
    );
    fs::write(path, bytes).unwrap();
}
fn stage(f: &Fixture, name: &str, bytes: &[u8]) -> String {
    let r = f.request();
    let mut token = [0u8; 65];
    let code = unsafe {
        attachment_staging::kl_local_stage_attachment(
            r.host_handle,
            r.writer,
            r.session_handle,
            r.epoch,
            r.registration,
            name.as_ptr(),
            name.len(),
            bytes.as_ptr(),
            bytes.len(),
            token.as_mut_ptr(),
            65,
        )
    };
    assert_eq!(code, 0, "synthetic export staging failed");
    String::from_utf8(token[..64].to_vec()).unwrap()
}
fn field(name: &str, value: &str, protected: bool) -> BridgeEntryFieldInput {
    BridgeEntryFieldInput {
        name: name.into(),
        value: value.into(),
        protected: Some(protected),
        remove: false,
    }
}
#[test]
fn real_typed_entry_workspace_independent_export() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let root = root();
    for case in ["edit", "create", "add"] {
        let directory = root.as_ref().map(|p| p.join(case));
        let (bytes, targets) = if let Some(directory) = &directory {
            assert!(
                !fs::symlink_metadata(directory)
                    .unwrap()
                    .file_type()
                    .is_symlink(),
                "synthetic case must not be a symlink"
            );
            assert!(
                read(&directory.join(".keeplune-interop-fixture")) == b"synthetic-only-v1\n",
                "synthetic case marker mismatch"
            );
            let targets: Targets =
                serde_json::from_slice(&read(&directory.join("targets.json"))).unwrap();
            (read(&directory.join("input.kdbx")), targets)
        } else {
            input()
        };
        let f = Fixture::new_with_credentials(
            &bytes,
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        );
        let before = crate::api::query_save_state(f.request()).unwrap();
        let (state, entry_id) = if case == "add" {
            let token = stage(&f, "added.bin", &[9, 0, 253, 44]);
            (
                commit_staged_attachment(
                    f.request(),
                    before.revision,
                    targets.entry_id.clone(),
                    token,
                )
                .unwrap(),
                targets.entry_id.clone(),
            )
        } else {
            let tokens = if case == "create" {
                vec![
                    stage(&f, "created.bin", &[9, 0, 253]),
                    stage(&f, "empty.bin", &[]),
                ]
            } else {
                vec![
                    stage(&f, "added.bin", &[9, 0, 253, 44]),
                    stage(&f, "empty.bin", &[]),
                ]
            };
            let workspace = if case == "create" {
                BridgeEntryWorkspace {
                    id: None,
                    group: Some(targets.group_id.clone()),
                    tags: Some(vec!["synthetic-new-tag".into()]),
                    fields: vec![
                        field("Title", "SYNTHETIC_CREATED_TITLE", false),
                        field("Keeplune.Type", "login", false),
                        field("Password", "SYNTHETIC_CREATED_PASSWORD", true),
                        field("Synthetic created custom", "SYNTHETIC_CREATED_CUSTOM", true),
                    ],
                    remove_attachments: Vec::new(),
                    attachment_tokens: tokens,
                }
            } else {
                BridgeEntryWorkspace {
                    id: Some(targets.entry_id.clone()),
                    group: None,
                    tags: Some(vec!["synthetic-atomic".into()]),
                    fields: vec![
                        field("Title", "SYNTHETIC_ATOMIC_EDIT", false),
                        field("Password", "SYNTHETIC_ATOMIC_PASSWORD", true),
                    ],
                    remove_attachments: vec!["shared.bin".into()],
                    attachment_tokens: tokens,
                }
            };
            let result =
                crate::api::commit_entry_workspace(f.request(), before.revision, workspace)
                    .unwrap();
            (result.state, result.entry_id)
        };
        assert_eq!(state.phase, BridgeSavePhase::Dirty);
        assert_eq!(state.revision, before.revision + 1);
        assert_eq!(state.saved_revision, before.saved_revision);
        assert!(
            f.bytes() == bytes,
            "workspace accepted candidate rewrote original prematurely"
        );
        if case == "create" {
            assert!(
                entry_id != targets.entry_id,
                "created identity reused source"
            );
        } else {
            assert!(
                entry_id == targets.entry_id,
                "workspace changed target identity"
            );
        }
        let saved = crate::api::safe_save(
            f.request(),
            BridgeSafeSavePolicy {
                automatic_enabled: false,
                retention_limit: 12,
            },
            state.revision,
        )
        .unwrap();
        assert_eq!(saved.phase, BridgeSavePhase::Clean);
        assert_eq!(saved.revision, state.revision);
        assert_eq!(saved.saved_revision, state.revision);
        if let Some(directory) = directory {
            output(&directory.join("result.kdbx"), &f.bytes());
            let mapping = serde_json::json!({"case":case,"entry_id":entry_id,"old_revision":before.revision,"changed_revision":state.revision,
                "saved_revision":saved.saved_revision,"phase":"clean"});
            output(
                &directory.join("mapping.json"),
                &serde_json::to_vec_pretty(&mapping).unwrap(),
            );
        }
    }
}
