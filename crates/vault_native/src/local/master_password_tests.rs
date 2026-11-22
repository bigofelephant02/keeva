//! Internal real-cipher credential acceptance and independently checked artifacts.
use super::structural_history_export_tests::Fixture;
use super::*;
use crate::api::*;
use std::{fs, io::Cursor, path::PathBuf};
use vault_application::VaultCodec;
use vault_application::save::CommitOutcome;
const OLD_PASSWORD: &str = "fixture-only";
const NEW_PASSWORD: &str = "changed-synthetic-only";
const MODES: [&str; 4] = ["password", "combo", "keyfile", "empty-combo"];

#[test]
fn credential_preparation_does_not_open_scope_after_cleanup_changes_revision() {
    use std::future::ready;
    use std::sync::Arc;

    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let (bytes, _) = input("password");
    let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &[]));
    let request = f.request();
    let writer = context(request.host_handle, request.writer).unwrap();
    let revision = writer.host.session_revision(writer.token).unwrap();
    let mut page = writer.host.page(writer.token, 0, 1).unwrap();
    let entry = page.entries.remove(0).id;
    let scope = BridgeAttachmentRetirementScope {
        host: request.host_handle,
        session: request.session_handle,
        epoch: request.epoch,
    };
    crate::attachment_handoff::defer_close(scope, Box::new(move || {
        writer.host
            .edit_title(writer.token, writer.binding, &entry, "synthetic revised")
            .unwrap();
        Box::pin(ready(true))
    }))
    .unwrap();
    let result = futures::executor::block_on(crate::save_handoff::credential_save_state(
        scope,
        revision,
        0,
        |_| -> std::future::Ready<BridgeSaveScopeReply> {
            panic!("a stale credential preparation must not open a writer")
        },
        Arc::new(|_| -> std::future::Ready<bool> {
            panic!("a stale credential preparation has no writer to close")
        }),
        || ready(true),
    ));
    assert!(matches!(
        result,
        Err(BridgeCredentialPreparationError::StateUnavailable)
    ));
}

fn policy() -> BridgeSafeSavePolicy {
    BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: 12,
    }
}
fn old_credentials<'a>(mode: &str, keyfile: &'a [u8]) -> UnlockCredentials<'a> {
    UnlockCredentials {
        password: match mode {
            "password" | "combo" => Some(OLD_PASSWORD),
            "keyfile" => None,
            "empty-combo" => Some(""),
            _ => panic!("unknown synthetic credential mode"),
        },
        keyfile: (mode != "password").then_some(keyfile),
    }
}
fn input(mode: &str) -> (Vec<u8>, Vec<u8>) {
    use keepass::{
        DatabaseKey,
        db::{Database, Value},
    };
    let keyfile = vec![7; 32];
    let credentials = old_credentials(mode, &keyfile);
    let mut key = DatabaseKey::new();
    if let Some(password) = credentials.password {
        key = key.with_password(password);
    }
    if let Some(bytes) = credentials.keyfile {
        key = key.with_keyfile(&mut Cursor::new(bytes)).unwrap();
    }
    let mut db = Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    let source = db.root_mut().add_group().id();
    db.group_mut(source).unwrap().name = "Source".into();
    let destination = db.root_mut().add_group().id();
    db.group_mut(destination).unwrap().name = "Destination".into();
    {
        let mut group = db.group_mut(source).unwrap();
        let mut entry = group.add_entry();
        entry.set_protected("Password", "synthetic protected payload");
        entry.tags.push("preserve".into());
        entry.add_attachment("synthetic.bin", Value::Unprotected(vec![1, 0, 255]));
        let previous = (*entry).clone();
        entry.history.get_or_insert_default().append_entry(previous);
    }
    let mut bytes = Vec::new();
    db.save(&mut bytes, key).unwrap();
    (bytes, keyfile)
}
fn stage(f: &Fixture, expected_revision: u64) -> Result<BridgeSaveState, BridgeSaveError> {
    crate::api::change_master_password(
        f.request(),
        expected_revision,
        NEW_PASSWORD.into(),
        policy(),
    )
}
fn query(f: &Fixture) -> BridgeSaveState {
    crate::api::query_save_state(f.request()).unwrap()
}
fn authenticates(bytes: &[u8], credentials: UnlockCredentials<'_>) -> bool {
    vault_kdbx::KdbxCodec
        .unlock_with_credentials(bytes, credentials)
        .is_ok()
}
fn new_credentials() -> UnlockCredentials<'static> {
    UnlockCredentials {
        password: Some(NEW_PASSWORD),
        keyfile: None,
    }
}
fn marked_root() -> Option<PathBuf> {
    let value = std::env::var_os("KEEPLUNE_SYNTHETIC_MASTER_PASSWORD_DIR")?;
    let repo = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .unwrap();
    let allowed = repo.join("target/typed-master-password-interop");
    assert!(
        !fs::symlink_metadata(&allowed)
            .unwrap()
            .file_type()
            .is_symlink(),
        "synthetic workspace may not be a symlink"
    );
    let directory = PathBuf::from(value).canonicalize().unwrap();
    assert!(
        directory == allowed.canonicalize().unwrap(),
        "synthetic workspace boundary mismatch"
    );
    assert!(
        fs::read(directory.join(".marker")).unwrap()
            == b"KEEPLUNE_SYNTHETIC_TYPED_MASTER_PASSWORD_V1\n",
        "synthetic marker mismatch"
    );
    Some(directory)
}
fn write_owned(path: &std::path::Path, bytes: &[u8]) {
    assert!(
        !fs::symlink_metadata(path).is_ok_and(|m| m.file_type().is_symlink()),
        "synthetic output may not be a symlink"
    );
    fs::write(path, bytes).unwrap();
}
#[test]
fn real_typed_master_password_four_current_modes_recovery_save_and_independent_export() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let root = marked_root();
    for mode in MODES {
        let directory = root.as_ref().map(|root| root.join(mode));
        let (bytes, keyfile) = if let Some(directory) = &directory {
            assert!(
                !fs::symlink_metadata(directory)
                    .unwrap()
                    .file_type()
                    .is_symlink(),
                "synthetic case may not be a symlink"
            );
            assert!(
                fs::read(directory.join(".keeplune-interop-fixture")).unwrap()
                    == b"synthetic-only-v1\n",
                "synthetic case marker mismatch"
            );
            let path = directory.join("input.kdbx");
            assert!(
                !fs::symlink_metadata(&path)
                    .unwrap()
                    .file_type()
                    .is_symlink(),
                "synthetic input may not be a symlink"
            );
            let bytes = fs::read(path).unwrap();
            assert!(bytes.len() <= vault_kdbx::MAX_DATABASE_BYTES);
            let keyfile = if mode == "password" {
                Vec::new()
            } else {
                let path = directory.join("synthetic.keyx");
                assert!(
                    !fs::symlink_metadata(&path)
                        .unwrap()
                        .file_type()
                        .is_symlink(),
                    "synthetic key may not be a symlink"
                );
                let key = fs::read(path).unwrap();
                assert!(key.len() <= MAX_KEYFILE_BYTES);
                key
            };
            (bytes, keyfile)
        } else {
            input(mode)
        };
        let f = Fixture::new_with_credentials(&bytes, old_credentials(mode, &keyfile));
        let before = query(&f);
        f.reset_mask();
        let accepted = stage(&f, before.revision)
            .unwrap_or_else(|error| panic!("fixed synthetic mode={mode} stage error={error:?}"));
        assert_eq!(f.requested_mask(), 7);
        assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
        assert_eq!(accepted.revision, before.revision + 1);
        assert_eq!(accepted.saved_revision, before.saved_revision);
        assert!(f.bytes() == bytes, "credential staging rewrote original");
        let backups = f.backup_ciphers();
        assert_eq!(backups.len(), 1);
        assert!(
            backups[0] == bytes,
            "mandatory snapshot differs from original"
        );
        let blob = f.recovery_blob().unwrap();
        assert!(
            authenticates(blob.encrypted(), new_credentials()),
            "durable credential recovery rejects new pure password"
        );
        assert!(
            !authenticates(blob.encrypted(), old_credentials(mode, &keyfile)),
            "durable credential recovery accepts old credential"
        );
        let saved = crate::api::safe_save(f.request(), policy(), accepted.revision).unwrap();
        assert_eq!(saved.phase, BridgeSavePhase::Clean);
        assert_eq!(saved.revision, accepted.revision);
        assert_eq!(saved.saved_revision, accepted.revision);
        let changed = f.bytes();
        assert!(authenticates(&changed, new_credentials()));
        assert!(
            !authenticates(&changed, old_credentials(mode, &keyfile)),
            "saved candidate accepts old credential"
        );
        let saved_cursor = crate::api::query_structural_history(f.request())
            .unwrap()
            .cursor;
        crate::api::safe_save(f.request(), policy(), accepted.revision).unwrap();
        assert!(
            f.bytes() == changed,
            "same-revision credential save retry rewrote original"
        );
        assert_eq!(
            crate::api::query_structural_history(f.request())
                .unwrap()
                .cursor,
            saved_cursor
        );
        if let Some(directory) = &directory {
            write_owned(&directory.join("changed.kdbx"), &changed);
            write_owned(&directory.join("backup.kdbx"), &backups[0]);
            write_owned(&directory.join("mapping.json"), &serde_json::to_vec_pretty(&serde_json::json!({
                "phase":"clean", "old_revision":before.revision, "changed_revision":saved.revision,
                "saved_revision":saved.saved_revision, "backup_file":"backup.kdbx", "old_key_rejected":true })).unwrap());
        }
    }
}
#[test]
fn typed_master_password_backup_failure_external_rewrite_and_stale_revision_never_accept() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for failure in ["backup", "external", "revision"] {
        let (bytes, key) = input("password");
        let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &key));
        let before = query(&f);
        let mut expected = before.revision;
        match failure {
            "backup" => f.deny_backup(true),
            "external" => {
                let mut changed = bytes.clone();
                changed[0] ^= 1;
                f.replace_original(&changed);
            }
            "revision" => expected += 1,
            _ => (),
        }
        let original = f.bytes();
        let result = stage(&f, expected);
        if failure == "backup" {
            assert!(matches!(result, Err(BridgeSaveError::BackupFailed)));
        } else if failure == "external" {
            assert!(matches!(result, Err(BridgeSaveError::ExternalModification)));
        } else {
            assert!(matches!(result, Err(BridgeSaveError::Conflict)));
        }
        assert!(
            f.bytes() == original,
            "refused credential operation overwrote original"
        );
        let after = query(&f);
        assert_eq!(after.revision, before.revision);
        assert_eq!(after.phase, BridgeSavePhase::Clean);
        assert!(matches!(f.recovery_blob(), Err(StorageError::NotFound)));
        assert!(f.backup_ciphers().is_empty());
    }
}
#[test]
fn typed_master_password_rejects_lifecycle_revocation_and_metadata_query_late_results() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for action in ["lock", "revoke", "close", "shutdown"] {
        let (bytes, key) = input("password");
        let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &key));
        let c = f.owner();
        let state = query(&f);
        let request = f.request();
        let authority = c.host.save_status(c.binding).unwrap().authority;
        f.reset_mask();
        super::master_password::AFTER_SAVE_STATE_READ.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || match action {
                "lock" => {
                    c.host.lock(c.token.handle).unwrap();
                }
                "revoke" => assert_eq!(
                    kl_local_revoke(request.host_handle, request.writer, authority),
                    0
                ),
                "close" => assert_eq!(kl_local_close(request.host_handle, request.writer), 0),
                "shutdown" => c.host.shutdown(),
                _ => unreachable!(),
            }))
        });
        assert!(
            crate::api::query_save_state(f.request()).is_err(),
            "late save metadata escaped lifecycle revocation"
        );
        assert!(stage(&f, state.revision).is_err());
        assert_eq!(f.requested_mask(), 0);
        assert!(f.bytes() == bytes);
        assert!(f.backup_ciphers().is_empty());
    }
}
#[test]
fn accepted_master_password_outer_failure_is_recoverable_and_truly_uncertain_blocks_restage() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for fault in [1, 2] {
        let (bytes, key) = input("password");
        let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &key));
        let before = query(&f);
        f.set_fault(fault);
        assert!(matches!(
            stage(&f, before.revision),
            Err(BridgeSaveError::CommitUncertain)
        ));
        let accepted = query(&f);
        assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
        assert_eq!(accepted.revision, before.revision + 1);
        assert!(authenticates(
            f.recovery_blob().unwrap().encrypted(),
            new_credentials()
        ));
        assert!(f.bytes() == bytes);
        f.set_fault(0);
        assert!(matches!(
            stage(&f, accepted.revision),
            Err(BridgeSaveError::Conflict)
        ));
        crate::api::safe_save(f.request(), policy(), accepted.revision).unwrap();
        assert!(authenticates(&f.bytes(), new_credentials()));
        assert_eq!(f.backup_ciphers().len(), 1);
    }
    let (bytes, key) = input("password");
    let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &key));
    let accepted = stage(&f, query(&f).revision).unwrap();
    let c = f.owner();
    let blob = f.recovery_blob().unwrap();
    let plan = c
        .host
        .save_prepare_recovery_revision(c.token, c.binding, &blob, accepted.revision)
        .unwrap();
    c.host.save_begin(plan.ticket).unwrap();
    c.host
        .save_complete(
            plan.ticket,
            CommitOutcome::Failed(StorageError::CommitUncertain),
        )
        .unwrap();
    assert_eq!(query(&f).phase, BridgeSavePhase::Uncertain);
    assert!(matches!(
        stage(&f, accepted.revision),
        Err(BridgeSaveError::Conflict)
    ));
    let attempt = c.host.save_status(c.binding).unwrap().attempt.unwrap();
    assert_eq!(
        c.host
            .save_reconcile(c.binding, attempt, &f.original_snapshot())
            .unwrap(),
        vault_application::save::SaveResolution::OriginalPresent
    );
    crate::api::safe_save(f.request(), policy(), accepted.revision).unwrap();
    assert!(authenticates(&f.bytes(), new_credentials()));
}
#[test]
fn master_password_input_limits_and_candidate_revision_race_are_fail_closed() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, key) = input("password");
    let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &key));
    let before = query(&f);
    f.reset_mask();
    assert!(matches!(
        crate::api::change_master_password(f.request(), before.revision, String::new(), policy()),
        Err(BridgeSaveError::InvalidArgument)
    ));
    assert!(matches!(
        crate::api::change_master_password(
            f.request(),
            before.revision,
            "x".repeat(MAX_PASSWORD_BYTES + 1),
            policy()
        ),
        Err(BridgeSaveError::ResourceLimit)
    ));
    assert_eq!(f.requested_mask(), 0);
    let c = f.owner();
    let entry = c.host.page(c.token, 0, 100).unwrap().entries[0].id.clone();
    let request = f.request();
    BEFORE_PREPARE.with(|hook| {
        *hook.borrow_mut() = Some(Box::new(move || {
            crate::api::mutate_entries(
                request,
                before.revision,
                vec![BridgeEntryMutation {
                    kind: BridgeEntryMutationKind::AddTags,
                    id: entry,
                    target_group: None,
                    tags: vec!["candidate".into()],
                }],
                policy(),
            )
            .unwrap();
        }));
    });
    assert!(matches!(
        stage(&f, before.revision),
        Err(BridgeSaveError::Conflict)
    ));
    let newer = query(&f);
    assert_eq!(newer.revision, before.revision + 1);
    assert_eq!(newer.phase, BridgeSavePhase::Dirty);
    assert!(f.bytes() == bytes, "candidate race must not write original");
    assert_eq!(f.backup_ciphers().len(), 1);
    let recovery = f.recovery_blob().unwrap();
    assert!(authenticates(
        recovery.encrypted(),
        old_credentials("password", &key)
    ));
    assert!(!authenticates(recovery.encrypted(), new_credentials()));
    crate::api::safe_save(f.request(), policy(), newer.revision).unwrap();
    assert!(authenticates(&f.bytes(), old_credentials("password", &key)));
    assert!(!authenticates(&f.bytes(), new_credentials()));
}

#[test]
fn master_password_acceptance_is_a_structural_history_barrier_and_query_is_metadata_only() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, key) = input("password");
    let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &key));
    let c = f.owner();
    let entry = c.host.page(c.token, 0, 100).unwrap().entries[0].id.clone();
    let state = query(&f);
    let staged = crate::api::mutate_entries(
        f.request(),
        state.revision,
        vec![BridgeEntryMutation {
            kind: BridgeEntryMutationKind::AddTags,
            id: entry,
            target_group: None,
            tags: vec!["barrier".into()],
        }],
        policy(),
    )
    .unwrap();
    crate::api::safe_save(f.request(), policy(), staged.revision).unwrap();
    assert!(
        crate::api::query_structural_history(f.request())
            .unwrap()
            .can_undo
    );
    f.reset_mask();
    let clean = query(&f);
    assert_eq!(f.requested_mask(), 0);
    let accepted = stage(&f, clean.revision).unwrap();
    let history = crate::api::query_structural_history(f.request()).unwrap();
    assert!(!history.can_undo && !history.can_redo);
    crate::api::safe_save(f.request(), policy(), accepted.revision).unwrap();
    let history = crate::api::query_structural_history(f.request()).unwrap();
    assert!(!history.can_undo && !history.can_redo);
}

#[test]
fn master_password_after_snapshot_revocation_never_accepts_new_key() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for action in ["lock", "revoke", "close", "shutdown"] {
        let (bytes, key) = input("password");
        let f = Fixture::new_with_credentials(&bytes, old_credentials("password", &key));
        let state = query(&f);
        let c = f.owner();
        let request = f.request();
        let authority = c.host.save_status(c.binding).unwrap().authority;
        BEFORE_PREPARE.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || match action {
                "lock" => {
                    c.host.lock(c.token.handle).unwrap();
                }
                "revoke" => assert_eq!(
                    kl_local_revoke(request.host_handle, request.writer, authority),
                    0
                ),
                "close" => assert_eq!(kl_local_close(request.host_handle, request.writer), 0),
                "shutdown" => c.host.shutdown(),
                _ => unreachable!(),
            }));
        });
        assert!(
            stage(&f, state.revision).is_err(),
            "late credential acceptance escaped revocation"
        );
        assert!(
            f.bytes() == bytes,
            "revoked credential action changed original"
        );
        assert_eq!(f.backup_ciphers().len(), 1);
        assert!(!authenticates(&f.bytes(), new_credentials()));
    }
}
