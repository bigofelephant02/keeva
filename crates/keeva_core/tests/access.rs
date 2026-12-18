use keeva_core::{AccessIntent, AccessPhase, Core, Effect};

#[test]
fn legacy_local_history_restores_and_unlocks_through_the_typed_source() {
    let fixture = Fixture::new();
    fixture.vault("synthetic.kdbx", PASSWORD);
    let state = fixture.dir.join("state");
    fs::create_dir_all(&state).unwrap();
    let legacy = br#"{"registrations_complete":true,"vaults":[{"id":"synthetic-vault","reference":"synthetic-grant","display_name":null,"file_name":"synthetic.kdbx","directory":"/synthetic","kdbx_minor":1}],"registrations":[]}"#;
    fs::write(state.join("access-v2.json"), legacy).unwrap();
    let core = Core::new();
    let restore = core.start(state);
    assert!(restore.effects.iter().any(|effect| matches!(effect, Effect::ReadFile { reference, .. } if reference == "synthetic-grant")));
    let target = core.access_view().target.unwrap();
    assert!(target.source_kind == keeva_core::VaultSourceKind::Local);
    assert!(target.source_label.is_none());
    fixture.read(&core, restore, "synthetic.kdbx", "synthetic-identity");
    assert!(core.access_view().phase == AccessPhase::Locked);
    let unlock = fixture.unlock(&core, "synthetic-vault", PASSWORD);
    fixture.read(&core, unlock, "synthetic.kdbx", "synthetic-identity");
    assert!(core.access_view().phase == AccessPhase::Unlocked);
}

#[test]
fn opening_from_welcome_requests_one_picker_and_never_selects_a_target_in_advance() {
    let core = Core::new();
    assert_eq!(core.access_view().phase, AccessPhase::Welcome);
    let reply = core.submit_access_at(AccessIntent::OpenFile, 0);
    assert!(matches!(
        reply.effects.as_slice(),
        [Effect::PickOpenFile { .. }]
    ));
    assert_eq!(core.access_view().phase, AccessPhase::Checking);
    assert!(core.access_view().target.is_none());
    assert!(
        core.submit_access_at(AccessIntent::OpenFile, 0)
            .effects
            .is_empty()
    );
}

use keepass::{Database, DatabaseKey, config::KdfConfig};
use keeva_core::{
    AccessActionKind, AccessIssueKind, CreatedFile, FileIdentity, FileRead, FileSelection, Outcome,
    Reply, SaveGrant, Zeroizing,
};
use std::{fs, path::PathBuf};

const PASSWORD: &str = "Synthetic input only";
struct Fixture {
    dir: PathBuf,
}
impl Fixture {
    fn new() -> Self {
        let dir = std::env::temp_dir().join(format!("keeva-access-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        Self { dir }
    }
    fn vault(&self, name: &str, password: &str) {
        let mut db = Database::new();
        db.config.kdf_config = KdfConfig::Aes { rounds: 8 };
        db.save(
            &mut fs::File::create(self.dir.join(name)).unwrap(),
            DatabaseKey::new().with_password(password),
        )
        .unwrap();
    }
    fn start(&self) -> Core {
        let c = Core::new();
        answer_capability(&c, &c.start(self.dir.join("state")));
        c
    }
    fn selected(&self, c: &Core, reply: Reply, reference: &str) -> Reply {
        let token = access_token(&reply);
        let file = FileSelection {
            reference: reference.into(),
            display_name: Some("Vault.kdbx".into()),
            directory: None,
            writable: None,
        };
        let outcome = if reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::CreateReference { .. }))
        {
            Outcome::ReferenceCreated {
                token,
                result: Ok(file),
            }
        } else {
            Outcome::OpenFilePicked {
                token,
                result: Ok(Some(file)),
            }
        };
        c.report(outcome, 10)
    }
    fn read(&self, c: &Core, reply: Reply, name: &str, identity: &str) -> Reply {
        c.report(
            Outcome::FileRead {
                token: access_token(&reply),
                result: Ok(FileRead {
                    bytes: Zeroizing::new(fs::read(self.dir.join(name)).unwrap()),
                    identity: Some(FileIdentity {
                        scope: "test".into(),
                        value: identity.into(),
                    }),
                    writable: Some(true),
                }),
            },
            12,
        )
    }
    fn open(&self, c: &Core, file: &str, reference: &str, identity: &str) -> String {
        let r = self.selected(c, c.submit_access_at(AccessIntent::OpenFile, 0), reference);
        self.read(c, r, file, identity);
        c.access_view().target.unwrap().id
    }
    fn enable_and_lock(&self, c: &Core, id: &str) -> Zeroizing<Vec<u8>> {
        let put = c.set_quick_unlock(id, true, 20);
        let (material, token) = put
            .effects
            .into_iter()
            .find_map(|e| match e {
                Effect::KeychainPut {
                    bytes,
                    token,
                    policy,
                    ..
                } => {
                    // 访问策略由 Rust 指定，平台不自行选定（architecture.md 安全存储）。
                    assert_eq!(policy, keeva_core::KeychainPolicy::BiometryCurrentSet);
                    Some((bytes, token))
                }
                _ => None,
            })
            .unwrap();
        assert!(c.claim_effect(token));
        c.report(
            Outcome::KeychainStored {
                token,
                result: Ok(()),
            },
            21,
        );
        c.lock();
        material
    }

    fn authenticate(&self, c: &Core, id: &str, material: Zeroizing<Vec<u8>>) -> Reply {
        let r = c.submit_access_at(AccessIntent::QuickUnlock(id.to_owned()), 0);
        let token = r
            .effects
            .into_iter()
            .find_map(|e| match e {
                Effect::KeychainGet {
                    token, interactive, ..
                } => {
                    assert!(interactive);
                    Some(token)
                }
                _ => None,
            })
            .unwrap();
        c.report(
            Outcome::KeychainRead {
                token,
                result: Ok(material),
            },
            22,
        )
    }

    fn unlock(&self, c: &Core, id: &str, pw: &str) -> Reply {
        c.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.into(),
                secret: Zeroizing::new(pw.into()),
            },
            0,
        )
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}
fn answer_capability(c: &Core, r: &Reply) {
    for effect in &r.effects {
        if let Effect::BiometricCapability { token } = effect {
            c.report(
                Outcome::BiometricCapability {
                    token: *token,
                    method: Some(keeva_core::BiometricMethod::TouchId),
                },
                1,
            );
        }
    }
}
fn access_token(r: &Reply) -> u64 {
    r.effects
        .iter()
        .find_map(|e| match e {
            Effect::PickOpenFile { token, .. }
            | Effect::CreateReference { token, .. }
            | Effect::ReadFile { token, .. }
            | Effect::PickSaveFile { token, .. } => Some(*token),
            _ => None,
        })
        .expect("missing file operation")
}
#[test]
fn forgetting_last_vault_clears_recovery_and_rejects_the_old_target() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "a", "grant-a", "identity-a");
    let read = f.unlock(&c, &a, PASSWORD);
    f.read(&c, read, "a", "replacement");
    assert!(c.access_view().recovery.is_some());
    let reply = c.submit_access_at(AccessIntent::ForgetRecent(a.clone()), 0);
    assert!(reply.changed());
    let view = c.access_view();
    assert!(view.recent.is_empty());
    assert_eq!(view.phase, AccessPhase::Welcome);
    assert!(view.target.is_none() && view.recovery.is_none() && view.issue.is_none());
    assert!(reply.effects.contains(&Effect::ReleaseReference {
        reference: "grant-a".into()
    }));
    assert!(f.unlock(&c, &a, PASSWORD).effects.is_empty());
    assert!(
        c.submit_access_at(AccessIntent::Retry(a), 0)
            .effects
            .is_empty()
    );
    assert_eq!(f.start().access_view().phase, AccessPhase::Welcome);
}

#[test]
fn forgetting_current_vault_selects_next_and_revokes_pending_unlock() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "a", "grant-a", "identity-a");
    let b = f.open(&c, "a", "grant-b", "identity-b");
    let read = f.unlock(&c, &b, PASSWORD);
    c.submit_access_at(AccessIntent::ForgetRecent(b), 0);
    assert_eq!(c.access_view().phase, AccessPhase::Locked);
    assert_eq!(c.access_view().target.unwrap().id, a);
    let late = f.read(&c, read, "a", "identity-b");
    assert!(late.effects.contains(&Effect::ReleaseReference {
        reference: "grant-b".into()
    }));
    assert_eq!(c.access_view().phase, AccessPhase::Locked);
    assert_eq!(c.access_view().target.unwrap().id, a);
}
#[test]
fn reauthorization_keeps_the_original_binding_until_identity_and_disk_commit_succeed() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "a", "old", "same");
    let r = f.unlock(&c, &a, PASSWORD);
    c.report(
        Outcome::FileRead {
            token: access_token(&r),
            result: Err(keeva_core::FileError::PermissionDenied),
        },
        13,
    );
    let r = f.selected(
        &c,
        c.submit_access_at(AccessIntent::Reauthorize(a.clone()), 0),
        "other",
    );
    let result = f.read(&c, r, "a", "different");
    assert_eq!(
        c.access_view().issue.unwrap().kind,
        AccessIssueKind::DifferentFile
    );
    assert!(result.effects.contains(&Effect::ReleaseReference {
        reference: "other".into()
    }));
    let r = f.selected(
        &c,
        c.submit_access_at(AccessIntent::Reauthorize(a.clone()), 0),
        "new",
    );
    let result = f.read(&c, r, "a", "same");
    assert_eq!(c.access_view().target.unwrap().id, a);
    assert!(result.effects.contains(&Effect::ReleaseReference {
        reference: "old".into()
    }));
    assert!(c.access_view().target.unwrap().unavailable_reason.is_none());
}
#[test]
fn quick_failure_is_per_vault_durable_and_repaired_only_after_valid_material_is_stored() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "a", "r", "same");
    f.read(&c, f.unlock(&c, &a, PASSWORD), "a", "same");
    let material = f.enable_and_lock(&c, &a);
    f.vault("a", "changed synthetic");
    let r = f.authenticate(&c, &a, material);
    f.read(&c, r, "a", "same");
    assert_eq!(
        c.access_view().issue.unwrap().kind,
        AccessIssueKind::RequiresPassword
    );
    let restarted = Core::new();
    let r = restarted.start(f.dir.join("state"));
    answer_capability(&restarted, &r);
    f.read(&restarted, r, "a", "same");
    let paused = |c: &Core| {
        c.access_view()
            .actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock && !a.enabled)
    };
    assert!(paused(&restarted));
    f.read(&restarted, f.unlock(&restarted, &a, PASSWORD), "a", "same");
    assert!(paused(&restarted));
    let r = f.read(
        &restarted,
        f.unlock(&restarted, &a, "changed synthetic"),
        "a",
        "same",
    );
    let token = r
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::KeychainPut { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    assert!(restarted.claim_effect(token));
    restarted.report(
        Outcome::KeychainStored {
            token,
            result: Ok(()),
        },
        23,
    );
    restarted.lock();
    assert!(
        restarted
            .access_view()
            .actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock && a.enabled)
    );
}
#[test]
fn lock_during_a_file_operation_discards_late_data_and_releases_owned_grants() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let r = f.selected(&c, c.submit_access_at(AccessIntent::OpenFile, 0), "stale");

    c.lock();
    let r = c.report(
        Outcome::FileRead {
            token: access_token(&r),
            result: Ok(FileRead {
                bytes: Zeroizing::new(fs::read(f.dir.join("a")).unwrap()),
                identity: None,
                writable: Some(true),
            }),
        },
        1,
    );
    assert!(matches!(&r.effects[..], [Effect::ReleaseReference { .. }]));
    assert!(c.access_view().target.is_none());
}
#[test]
fn losing_the_directory_during_reauthorization_retains_the_old_target_and_grant() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "a", "old", "same");
    let r = f.unlock(&c, &a, PASSWORD);
    c.report(
        Outcome::FileRead {
            token: access_token(&r),
            result: Err(keeva_core::FileError::PermissionDenied),
        },
        11,
    );
    let r = f.selected(
        &c,
        c.submit_access_at(AccessIntent::Reauthorize(a.clone()), 0),
        "candidate",
    );
    fs::rename(f.dir.join("state"), f.dir.join("saved")).unwrap();
    fs::write(f.dir.join("state"), b"synthetic").unwrap();
    let reply = f.read(&c, r, "a", "same");
    assert_eq!(
        c.access_view().issue.unwrap().kind,
        AccessIssueKind::SaveFailed
    );
    assert!(reply.effects.contains(&Effect::ReleaseReference {
        reference: "candidate".into()
    }));
    assert_eq!(c.access_view().target.unwrap().id, a);
    assert!(!reply.effects.contains(&Effect::ReleaseReference {
        reference: "old".into()
    }));
    fs::remove_file(f.dir.join("state")).unwrap();
    fs::rename(f.dir.join("saved"), f.dir.join("state")).unwrap();
    let restarted = Core::new();
    let restore = restarted.start(f.dir.join("state"));
    assert!(
        restore
            .effects
            .iter()
            .any(|effect| matches!(effect,Effect::ReadFile{reference,..} if reference=="old"))
    );
}

#[test]
fn create_selects_exactly_the_new_verified_file_and_returns_to_locked() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let original = f.open(&c, "a", "old-ref", "a");
    let picker = c.create_vault("Created", PASSWORD, false);
    assert!(
        picker.changed(),
        "other windows must see the new checking phase"
    );
    let r = c.report(
        Outcome::SaveFilePicked {
            token: access_token(&picker),
            result: Ok(Some(SaveGrant {
                token: "grant".into(),
                display_name: Some("New.kdbx".into()),
                directory: None,
                destination_identity: None,
            })),
        },
        10,
    );
    let [Effect::WriteNewFile { token, bytes, .. }] = r.effects.as_slice() else {
        panic!("expected exclusive file write");
    };
    assert!(c.claim_effect(*token));
    fs::write(f.dir.join("new"), bytes.as_slice()).unwrap();
    let r = c.report(
        Outcome::NewFileWritten {
            token: *token,
            result: Ok(CreatedFile {
                reference: "created-ref".into(),
                display_name: Some("New.kdbx".into()),
                directory: None,
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "new-identity".into(),
                }),
            }),
        },
        11,
    );
    let result = f.read(&c, r, "new", "new-identity");
    assert!(result.events.contains(&keeva_core::Event::Created));
    let view = c.access_view();
    assert_eq!(view.phase, AccessPhase::Locked);
    let target = view.target.unwrap();
    assert_ne!(target.id, original);
    assert_eq!(target.display_name.as_deref(), Some("Created"));
    assert_eq!(target.file_name.as_deref(), Some("New.kdbx"));
}

#[test]
fn enrollment_write_finishing_after_lock_only_releases_the_orphan() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "a", "a", "identity-a");
    f.read(&c, f.unlock(&c, &a, PASSWORD), "a", "identity-a");
    let put = c.set_quick_unlock(&a, true, 9);
    let (token, account) = put
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::KeychainPut { token, account, .. } => Some((token, account)),
            _ => None,
        })
        .unwrap();
    assert!(c.claim_effect(token));
    c.lock();
    let reply = c.report(
        Outcome::KeychainStored {
            token,
            result: Ok(()),
        },
        10,
    );
    assert!(
        matches!(reply.effects.as_slice(), [Effect::KeychainDelete { account: actual, .. }] if actual == &account)
    );
    assert!(
        !c.access_view()
            .actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock)
    );
}

#[test]
fn compound_credentials_remember_only_the_last_successful_key_file() {
    let f = Fixture::new();
    let key = b"Synthetic 32 byte key component!";
    assert_eq!(key.len(), 32);
    fs::write(f.dir.join("key"), key).unwrap();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 8 };
    let credential = DatabaseKey::new()
        .with_password(PASSWORD)
        .with_keyfile(&mut &key[..])
        .unwrap();
    db.save(&mut fs::File::create(f.dir.join("a")).unwrap(), credential)
        .unwrap();
    let c = f.start();
    let a = f.open(&c, "a", "a", "a");
    let choose = c.submit_access_at(AccessIntent::ChooseKeyFile(a.clone()), 0);
    c.report(
        Outcome::OpenFilePicked {
            token: access_token(&choose),
            result: Ok(Some(FileSelection {
                reference: "key".into(),
                display_name: Some("Synthetic.keyx".into()),
                directory: None,
                writable: Some(false),
            })),
        },
        0,
    );
    let pending = f.read(&c, f.unlock(&c, &a, PASSWORD), "a", "a");
    f.read(&c, pending, "key", "key");
    assert_eq!(c.access_view().phase, AccessPhase::Unlocked);
    let c = Core::new();
    let restore = c.start(f.dir.join("state"));
    f.read(&c, restore, "a", "a");
    assert_eq!(
        c.access_view().target.unwrap().key_file_name.as_deref(),
        Some("Synthetic.keyx")
    );
    let pending = f.read(&c, f.unlock(&c, &a, PASSWORD), "a", "a");
    c.report(
        Outcome::FileRead {
            token: access_token(&pending),
            result: Err(keeva_core::FileError::NotFound),
        },
        0,
    );
    assert_eq!(
        c.access_view().issue.unwrap().kind,
        AccessIssueKind::KeyFile
    );
    let cancel = c.submit_access_at(AccessIntent::ChooseKeyFile(a.clone()), 0);
    c.report(
        Outcome::OpenFilePicked {
            token: access_token(&cancel),
            result: Ok(None),
        },
        0,
    );
    assert_eq!(
        c.access_view().target.unwrap().key_file_name.as_deref(),
        Some("Synthetic.keyx")
    );
    let r = c.submit_access_at(AccessIntent::ClearKeyFile(a), 0);
    assert!(r.effects.contains(&Effect::ReleaseReference {
        reference: "key".into()
    }));
    let c = Core::new();
    let restore = c.start(f.dir.join("state"));
    f.read(&c, restore, "a", "a");
    assert!(c.access_view().target.unwrap().key_file_name.is_none());
}

#[test]
fn different_file_reusing_a_reference_never_inherits_the_old_identity_or_registration() {
    let f = Fixture::new();
    f.vault("a", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "a", "same-grant", "inode-a");
    f.read(&c, f.unlock(&c, &a, PASSWORD), "a", "inode-a");
    let put = c.set_quick_unlock(&a, true, 2);
    let token = put
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::KeychainPut { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    assert!(c.claim_effect(token));
    c.report(
        Outcome::KeychainStored {
            token,
            result: Ok(()),
        },
        3,
    );
    c.lock();
    let b = f.open(&c, "a", "same-grant", "inode-b");
    assert_ne!(a, b);
    assert_eq!(c.access_view().recent[0].id, b);
    assert!(
        !c.access_view()
            .actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock)
    );
    c.submit_access_at(AccessIntent::ForgetRecent(a), 0);
    assert_eq!(c.access_view().recent.len(), 1);
    assert_eq!(c.access_view().recent[0].id, b);
}

#[test]
fn corrupt_registry_or_failed_enumeration_never_deletes_secure_storage() {
    let f = Fixture::new();
    let state = f.dir.join("state");
    fs::create_dir_all(&state).unwrap();
    fs::write(state.join("access-v2.json"), b"broken fixture").unwrap();
    let c = Core::new();
    let reply = c.start(state.clone());
    assert!(!reply.effects.iter().any(|e| matches!(
        e,
        Effect::KeychainList { .. } | Effect::KeychainDelete { .. }
    )));
    fs::remove_file(state.join("access-v2.json")).unwrap();
    let c = Core::new();
    let reply = c.start(state);
    let token = reply
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::KeychainList { token } => Some(token),
            _ => None,
        })
        .unwrap();
    let r = c.report(
        Outcome::KeychainListed {
            token,
            result: Err(keeva_core::KeychainError::Failed),
        },
        0,
    );
    assert!(r.effects.is_empty());
    assert!(
        c.report(
            Outcome::KeychainListed {
                token,
                result: Ok(vec!["unverified".into()])
            },
            0
        )
        .effects
        .is_empty()
    );
}

#[test]
fn failed_keychain_delete_is_reported_without_retry_or_state_change() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    f.open(&c, "v", "v", "v");
    let before = c.access_view();
    let r = c.report(
        Outcome::KeychainDeleted {
            token: 0,
            result: Err(keeva_core::KeychainError::Failed),
        },
        0,
    );
    // 持续失败时不得再发删除或清扫，否则会循环。
    assert!(r.effects.is_empty());
    assert!(r.events.is_empty());
    assert_eq!(before.recent, c.access_view().recent);
}

#[test]
fn failed_sixth_open_and_failed_forget_preserve_every_durable_reference() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    for i in 0..5 {
        let id = format!("r{i}");
        f.open(&c, "v", &id, &id);
    }
    let before = c.access_view();
    fs::rename(f.dir.join("state"), f.dir.join("saved")).unwrap();
    fs::write(f.dir.join("state"), b"blocked").unwrap();
    let r = c.submit_access_at(AccessIntent::OpenFile, 0);
    let r = f.selected(&c, r, "sixth");
    let r = f.read(&c, r, "v", "sixth");
    assert!(r.effects.contains(&Effect::ReleaseReference {
        reference: "sixth".into()
    }));
    assert!(!r.effects.contains(&Effect::ReleaseReference {
        reference: "r0".into()
    }));
    assert_eq!(before.recent, c.access_view().recent);
    let r = c.submit_access_at(AccessIntent::ForgetRecent(before.recent[4].id.clone()), 0);
    assert!(r.effects.is_empty());
    assert_eq!(before.recent, c.access_view().recent);
    assert_eq!(before.target, c.access_view().target);
}

#[test]
fn candidate_error_and_cancel_keep_the_old_target_and_same_names_remain_distinct() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let a = f.open(&c, "v", "a", "a");
    let picked = f.selected(&c, c.submit_access_at(AccessIntent::OpenFile, 0), "bad");
    fs::write(f.dir.join("bad"), b"invalid").unwrap();
    f.read(&c, picked, "bad", "bad");
    assert_eq!(c.access_view().target.unwrap().id, a);
    assert_eq!(c.access_view().recent.len(), 1);
    let r = c.submit_access_at(AccessIntent::OpenFile, 0);
    c.report(
        Outcome::OpenFilePicked {
            token: access_token(&r),
            result: Ok(None),
        },
        1,
    );
    assert_eq!(c.access_view().target.unwrap().id, a);
    let b = f.open(&c, "v", "b", "b");
    assert_ne!(a, b);
    c.submit_access_at(AccessIntent::SelectRecent(a.clone()), 0);
    assert_eq!(c.access_view().target.unwrap().id, a);
    assert_eq!(c.access_view().recent[0].id, b);
}

#[test]
fn shutdown_during_picker_releases_the_returned_candidate_and_never_restarts() {
    let f = Fixture::new();
    let c = f.start();
    let r = c.submit_access_at(AccessIntent::OpenFile, 0);
    c.shutdown();
    let late = f.selected(&c, r, "dropped");
    assert!(matches!(
        late.effects.as_slice(),
        [Effect::ReleaseReference { .. }]
    ));
    assert!(c.access_view().target.is_none());
    assert!(c.start(f.dir.join("state")).effects.is_empty());
    assert!(
        c.submit_access_at(AccessIntent::OpenFile, 0)
            .effects
            .is_empty()
    );
}

#[test]
fn damaged_kdf_header_is_not_admitted_to_history() {
    let f = Fixture::new();
    f.vault("original", PASSWORD);
    let bytes = fs::read(f.dir.join("original")).unwrap();
    fs::write(f.dir.join("truncated"), &bytes[..12]).unwrap();
    let c = f.start();
    let a = f.open(&c, "original", "a", "a");
    let choose = f.selected(&c, c.submit_access_at(AccessIntent::OpenFile, 0), "bad");
    f.read(&c, choose, "truncated", "bad");
    assert_eq!(c.access_view().target.unwrap().id, a);
    assert_eq!(c.access_view().recent.len(), 1);
    assert_eq!(
        c.access_view().issue.unwrap().kind,
        AccessIssueKind::Open(keeva_core::OpenError::Read(
            keeva_core::ReadError::Corrupted
        ))
    );
}

#[test]
fn startup_refuses_replaced_file_and_retry_remains_bound_to_the_original_grant() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let id = f.open(&c, "v", "original", "inode-a");
    let restarted = Core::new();
    let restoring = restarted.start(f.dir.join("state"));
    f.read(&restarted, restoring, "v", "inode-b");
    let target = restarted.access_view().target.unwrap();
    assert_eq!(target.id, id);
    assert!(target.unavailable_reason.is_some());
    assert!(f.unlock(&restarted, &id, PASSWORD).effects.is_empty());
    let retry = restarted.submit_access_at(AccessIntent::Retry(id.clone()), 0);
    assert!(
        retry
            .effects
            .iter()
            .any(|e| matches!(e, Effect::ReadFile {reference, ..} if reference=="original"))
    );
    f.read(&restarted, retry, "v", "inode-a");
    assert!(
        restarted
            .access_view()
            .target
            .unwrap()
            .unavailable_reason
            .is_none()
    );
}

#[test]
fn unavailable_target_rejects_password_and_key_file_actions() {
    use AccessActionKind as A;
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let id = f.open(&c, "v", "vault-grant", "inode");
    let choose = c.submit_access_at(AccessIntent::ChooseKeyFile(id.clone()), 0);
    c.report(
        Outcome::OpenFilePicked {
            token: access_token(&choose),
            result: Ok(Some(FileSelection {
                reference: "key-grant".into(),
                display_name: Some("Synthetic.keyx".into()),
                directory: None,
                writable: None,
            })),
        },
        0,
    );
    let unlock = f.unlock(&c, &id, PASSWORD);
    c.report(
        Outcome::FileRead {
            token: access_token(&unlock),
            result: Err(keeva_core::FileError::PermissionDenied),
        },
        0,
    );

    let unavailable = c.access_view();
    assert_eq!(unavailable.phase, AccessPhase::Locked);
    let target = unavailable.target.as_ref().unwrap();
    assert_eq!(
        target.unavailable_reason,
        Some(keeva_core::UnavailableReason::PermissionDenied)
    );
    assert_eq!(target.key_file_name.as_deref(), Some("Synthetic.keyx"));
    for kind in [A::UnlockWithPassword, A::ChooseKeyFile, A::ClearKeyFile] {
        assert_eq!(
            unavailable
                .actions
                .iter()
                .find(|a| a.kind == kind && a.id.as_deref() == Some(id.as_str()))
                .map(|a| a.enabled),
            Some(false),
            "{kind:?} must be disabled for an unavailable target"
        );
    }
    for reply in [
        f.unlock(&c, &id, PASSWORD),
        c.submit_access_at(AccessIntent::ChooseKeyFile(id.clone()), 0),
        c.submit_access_at(AccessIntent::ClearKeyFile(id), 0),
    ] {
        assert!(reply.effects.is_empty());
        assert!(!reply.changed());
    }
    let after = c.access_view();
    assert!(after.target == unavailable.target);
    assert_eq!(after.issue, unavailable.issue);
}

#[test]
fn reauthorization_rejects_missing_identity_and_other_identity_namespaces() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let id = f.open(&c, "v", "original", "a");
    let r = f.unlock(&c, &id, PASSWORD);
    c.report(
        Outcome::FileRead {
            token: access_token(&r),
            result: Err(keeva_core::FileError::PermissionDenied),
        },
        0,
    );
    for identity in [
        None,
        Some(FileIdentity {
            scope: "another platform".into(),
            value: "a".into(),
        }),
    ] {
        let chosen = f.selected(
            &c,
            c.submit_access_at(AccessIntent::Reauthorize(id.clone()), 0),
            "candidate",
        );
        let open = chosen;
        let reply = c.report(
            Outcome::FileRead {
                token: access_token(&open),
                result: Ok(FileRead {
                    bytes: Zeroizing::new(fs::read(f.dir.join("v")).unwrap()),
                    identity,
                    writable: Some(true),
                }),
            },
            0,
        );
        assert_eq!(
            reply.effects,
            vec![Effect::ReleaseReference {
                reference: "candidate".into()
            }]
        );
        assert_eq!(
            c.access_view().issue.unwrap().kind,
            AccessIssueKind::DifferentFile
        );
        assert_eq!(c.access_view().target.unwrap().id, id);
    }
}

#[test]
fn same_target_selection_does_not_interrupt_its_pending_password_request() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let id = f.open(&c, "v", "v", "a");
    let pending = f.unlock(&c, &id, PASSWORD);
    let same = c.submit_access_at(AccessIntent::SelectRecent(id), 0);
    assert!(same.effects.is_empty());
    assert_eq!(c.access_view().phase, AccessPhase::Unlocking);
    f.read(&c, pending, "v", "a");
    assert_eq!(c.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn history_written_after_registry_damage_cannot_authorize_cleanup_after_restart() {
    let f = Fixture::new();
    let dir = f.dir.join("state");
    fs::create_dir_all(&dir).unwrap();
    fs::write(dir.join("access-v2.json"), b"{").unwrap();
    f.vault("v", PASSWORD);
    let c = f.start();
    f.open(&c, "v", "v", "v");
    let restarted = Core::new();
    let r = restarted.start(dir);
    assert!(
        !r.effects
            .iter()
            .any(|e| matches!(e, Effect::KeychainList { .. }))
    );
    assert_eq!(restarted.access_view().recent.len(), 1);
}

#[test]
fn actual_screen_lock_notifies_the_locked_form_but_deactivation_keeps_its_draft() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    f.open(&c, "v", "v", "v");
    assert!(
        !c.system_event(keeva_core::SystemEvent::AppDeactivated)
            .changed()
    );
    let r = c.system_event(keeva_core::SystemEvent::ScreenLocked);
    assert!(r.events.contains(&keeva_core::Event::Locked(
        keeva_core::LockReason::ScreenLocked
    )));
    assert_eq!(c.access_view().phase, AccessPhase::Locked);
}

#[cfg(unix)]
#[test]
fn late_read_finishes_without_broadcasting_another_windows_lock() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let id = f.open(&c, "v", "v", "v");
    let pending = f.unlock(&c, &id, PASSWORD);
    assert!(c.lock().changed());
    let late = f.read(&c, pending, "v", "v");
    assert!(late.effects.is_empty());
    assert!(!late.changed());
    assert_eq!(c.access_view().phase, AccessPhase::Locked);
}

#[test]
fn disabling_quick_unlock_while_the_authenticated_file_is_opening_revokes_it() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let id = f.open(&c, "v", "v", "v");
    f.read(&c, f.unlock(&c, &id, PASSWORD), "v", "v");
    let secret = f.enable_and_lock(&c, &id);
    let file = f.authenticate(&c, &id, secret);
    let open = file;
    c.set_quick_unlock(&id, false, 1);
    let late = c.report(
        Outcome::FileRead {
            token: access_token(&open),
            result: Ok(FileRead {
                bytes: Zeroizing::new(fs::read(f.dir.join("v")).unwrap()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "v".into(),
                }),
                writable: Some(true),
            }),
        },
        2,
    );
    assert_eq!(c.access_view().phase, AccessPhase::Locked);
    assert!(!late.changed());
    assert!(late.effects.is_empty());
}

#[test]
fn valid_drop_selects_the_checked_file_and_a_busy_drop_returns_only_its_handle() {
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();

    let drop = c.file_dropped("first".into());
    assert!(
        matches!(drop.effects.as_slice(), [Effect::CreateReference {handle, ..}] if handle == "first")
    );
    assert!(c.access_view().target.is_none());
    let extra = c.file_dropped("second".into());
    assert_eq!(
        extra.effects,
        vec![Effect::DiscardHandle {
            handle: "second".into()
        }]
    );
    assert!(!extra.changed());

    let read = f.selected(&c, drop, "dropped-file");
    assert!(c.access_view().recent.is_empty());
    f.read(&c, read, "v", "object");
    let view = c.access_view();
    let id = view.target.unwrap().id;
    assert_eq!(view.phase, AccessPhase::Locked);
    assert_eq!(view.recent.len(), 1);
    assert_eq!(view.recent[0].id, id);
    f.read(&c, f.unlock(&c, &id, PASSWORD), "v", "object");
    let extra = c.file_dropped("workspace".into());
    assert_eq!(
        extra.effects,
        vec![Effect::DiscardHandle {
            handle: "workspace".into()
        }]
    );
    assert_eq!(c.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn protected_storage_update_failure_preserves_the_unlocked_session_and_durable_pause() {
    use keeva_core::{Event, KeychainError, QuickUnlockError};
    let f = Fixture::new();
    f.vault("v", PASSWORD);
    let c = f.start();
    let id = f.open(&c, "v", "v", "v");
    f.read(&c, f.unlock(&c, &id, PASSWORD), "v", "v");
    let material = f.enable_and_lock(&c, &id);

    f.vault("v", "Synthetic replacement");
    let get = f.authenticate(&c, &id, material);
    f.read(&c, get, "v", "v");
    assert_eq!(
        c.access_view().issue.unwrap().kind,
        AccessIssueKind::RequiresPassword
    );
    let refresh = f.read(&c, f.unlock(&c, &id, "Synthetic replacement"), "v", "v");
    assert_eq!(c.access_view().phase, AccessPhase::Unlocked);
    let token = refresh
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::KeychainPut { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    assert!(c.claim_effect(token));
    let failed = c.report(
        Outcome::KeychainStored {
            token,
            result: Err(KeychainError::Failed),
        },
        23,
    );
    assert!(
        failed
            .events
            .contains(&Event::QuickUnlockEnableFailed(QuickUnlockError::Keychain(
                KeychainError::Failed
            )))
    );
    assert!(
        !failed
            .effects
            .iter()
            .any(|e| matches!(e, Effect::KeychainDelete { .. }))
    );
    assert_eq!(c.access_view().phase, AccessPhase::Unlocked);
    c.lock();
    assert!(
        c.submit_access_at(AccessIntent::QuickUnlock(id.clone()), 0)
            .effects
            .is_empty()
    );

    let restarted = Core::new();
    let restore = restarted.start(f.dir.join("state"));
    answer_capability(&restarted, &restore);
    f.read(&restarted, restore, "v", "v");
    assert!(
        restarted
            .access_view()
            .actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock
                && a.id.as_ref() == Some(&id)
                && !a.enabled)
    );
    assert!(
        restarted
            .submit_access_at(AccessIntent::QuickUnlock(id), 0)
            .effects
            .is_empty()
    );
}

#[test]
fn local_open_admits_mainstream_client_calibrated_kdf_headers() {
    use keeva_core::KdfKind;

    const KDBX41_PREFIX: [u8; 12] = [
        0x03, 0xd9, 0xa2, 0x9a, 0x67, 0xfb, 0x4b, 0xb5, 0x01, 0x00, 0x04, 0x00,
    ];
    const AES4: [u8; 16] = [
        0x7c, 0x02, 0xbb, 0x82, 0x79, 0xa7, 0x4a, 0xc0, 0x92, 0x7d, 0x11, 0x4a, 0x00, 0x64, 0x82,
        0x38,
    ];
    const ARGON2D: [u8; 16] = [
        0xef, 0x63, 0x6d, 0xdf, 0x8c, 0x29, 0x44, 0x4b, 0x91, 0xf7, 0xa9, 0xa4, 0x03, 0xe3, 0x0a,
        0x0c,
    ];
    const ARGON2ID: [u8; 16] = [
        0x9e, 0x29, 0x8b, 0x19, 0x56, 0xdb, 0x47, 0x73, 0xb2, 0x3d, 0xfc, 0x3e, 0xc6, 0xf0, 0xa1,
        0xe6,
    ];
    const MIB: u64 = 1024 * 1024;

    fn dict_item(out: &mut Vec<u8>, kind: u8, key: &str, value: &[u8]) {
        out.push(kind);
        out.extend_from_slice(&(key.len() as u32).to_le_bytes());
        out.extend_from_slice(key.as_bytes());
        out.extend_from_slice(&(value.len() as u32).to_le_bytes());
        out.extend_from_slice(value);
    }

    fn header_field(out: &mut Vec<u8>, kind: u8, value: &[u8]) {
        out.push(kind);
        out.extend_from_slice(&(value.len() as u32).to_le_bytes());
        out.extend_from_slice(value);
    }

    fn synthetic_header_only_vault(
        uuid: &[u8; 16],
        memory: u64,
        iterations: u64,
        lanes: u32,
    ) -> Vec<u8> {
        let mut kdf = vec![0, 1];
        dict_item(&mut kdf, 0x42, "$UUID", uuid);
        dict_item(&mut kdf, 0x42, "S", &[0; 32]);
        if uuid == &AES4 {
            dict_item(&mut kdf, 0x05, "R", &iterations.to_le_bytes());
        } else {
            dict_item(&mut kdf, 0x05, "M", &memory.to_le_bytes());
            dict_item(&mut kdf, 0x05, "I", &iterations.to_le_bytes());
            dict_item(&mut kdf, 0x04, "P", &lanes.to_le_bytes());
            dict_item(&mut kdf, 0x04, "V", &0x13u32.to_le_bytes());
        }
        kdf.push(0);

        let mut out = KDBX41_PREFIX.to_vec();
        header_field(&mut out, 2, &[0; 16]);
        header_field(&mut out, 3, &[0; 4]);
        header_field(&mut out, 4, &[0; 32]);
        header_field(&mut out, 7, &[0; 16]);
        header_field(&mut out, 11, &kdf);
        header_field(&mut out, 0, &[13, 10, 13, 10]);
        out.extend_from_slice(&[0; 64]);
        out
    }

    let f = Fixture::new();
    let c = f.start();
    for (idx, (uuid, memory, iterations, lanes, expected_kdf)) in [
        (&ARGON2ID, 64 * MIB, 150, 12, KdfKind::Argon2id),
        (&ARGON2ID, 16 * MIB, 350, 4, KdfKind::Argon2id),
        (&ARGON2D, MIB, 2500, 2, KdfKind::Argon2d),
        (&ARGON2ID, 1024 * MIB, 16, 16, KdfKind::Argon2id),
        (&AES4, 0, 150_000_000, 0, KdfKind::AesKdf),
    ]
    .into_iter()
    .enumerate()
    {
        let name = format!("calibrated-{idx}.kdbx");
        fs::write(
            f.dir.join(&name),
            synthetic_header_only_vault(uuid, memory, iterations, lanes),
        )
        .unwrap();
        let reply = f.selected(&c, c.submit_access_at(AccessIntent::OpenFile, 0), &name);
        f.read(&c, reply, &name, &format!("id-{idx}"));
        let view = c.access_view();
        assert_eq!(
            view.issue, None,
            "preset {idx} must not fail preflight with ResourceLimit"
        );
        assert_eq!(view.phase, AccessPhase::Locked);
        assert_eq!(view.target.unwrap().kdf, Some(expected_kdf));
    }
}

#[test]
fn open_unlock_reauthorize_and_keyfile_succeed_when_os_omits_display_name() {
    let f = Fixture::new();
    let key = b"Synthetic 32 byte key component!";
    fs::write(f.dir.join("key-missing"), key).unwrap();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 8 };
    let credential = DatabaseKey::new()
        .with_password(PASSWORD)
        .with_keyfile(&mut &key[..])
        .unwrap();
    db.save(
        &mut fs::File::create(f.dir.join("missing-name")).unwrap(),
        credential,
    )
    .unwrap();

    let c = f.start();
    let open = c.submit_access_at(AccessIntent::OpenFile, 0);
    let picked = c.report(
        Outcome::OpenFilePicked {
            token: access_token(&open),
            result: Ok(Some(FileSelection {
                reference: "vault-missing-name".into(),
                display_name: None,
                directory: None,
                writable: Some(true),
            })),
        },
        1,
    );
    f.read(&c, picked, "missing-name", "id-missing");
    let target = c.access_view().target.unwrap();
    assert_eq!(target.display_name, None);
    assert_eq!(target.file_name, None);
    let snapshot = c.menu_snapshot(keeva_core::menu::Context {
        window: "main".into(),
        ..Default::default()
    });
    assert_eq!(snapshot.status.as_ref().unwrap().vault_name, None);

    let choose = c.submit_access_at(AccessIntent::ChooseKeyFile(target.id.clone()), 2);
    c.report(
        Outcome::OpenFilePicked {
            token: access_token(&choose),
            result: Ok(Some(FileSelection {
                reference: "key-missing-name".into(),
                display_name: None,
                directory: None,
                writable: Some(false),
            })),
        },
        3,
    );
    assert_eq!(c.access_view().target.unwrap().key_file_name, None);
    let pending = f.read(
        &c,
        f.unlock(&c, &target.id, PASSWORD),
        "missing-name",
        "id-missing",
    );
    f.read(&c, pending, "key-missing", "id-key-missing");
    assert_eq!(c.access_view().phase, AccessPhase::Unlocked);

    // Reload from disk and verify missing names persist cleanly as None.
    let reloaded = Core::new();
    let restore = reloaded.start(f.dir.join("state"));
    f.read(&reloaded, restore, "missing-name", "id-missing");
    let restored = reloaded.access_view().target.unwrap();
    assert_eq!(restored.file_name, None);
    assert_eq!(restored.key_file_name, None);

    // Trigger PermissionDenied so Reauthorize becomes available, then reauthorize with missing display_name.
    let denied = f.unlock(&reloaded, &restored.id, PASSWORD);
    reloaded.report(
        Outcome::FileRead {
            token: access_token(&denied),
            result: Err(keeva_core::FileError::PermissionDenied),
        },
        4,
    );
    let reauth = reloaded.submit_access_at(AccessIntent::Reauthorize(restored.id), 5);
    let reauth_picked = reloaded.report(
        Outcome::OpenFilePicked {
            token: access_token(&reauth),
            result: Ok(Some(FileSelection {
                reference: "vault-reauth-missing".into(),
                display_name: None,
                directory: None,
                writable: Some(true),
            })),
        },
        6,
    );
    f.read(&reloaded, reauth_picked, "missing-name", "id-missing");
    assert_eq!(reloaded.access_view().phase, AccessPhase::Locked);
    assert_eq!(reloaded.access_view().target.unwrap().file_name, None);
}

#[test]
fn unlock_syncs_database_name_to_recent_and_clears_when_blank() {
    let f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 8 };
    db.meta.database_name = Some("  Synthetic Personal Vault  ".into());
    db.save(
        &mut fs::File::create(f.dir.join("named.kdbx")).unwrap(),
        DatabaseKey::new().with_password(PASSWORD),
    )
    .unwrap();

    let c = f.start();
    let open = c.submit_access_at(AccessIntent::OpenFile, 0);
    let picked = c.report(
        Outcome::OpenFilePicked {
            token: access_token(&open),
            result: Ok(Some(FileSelection {
                reference: "vault-named".into(),
                display_name: Some("named.kdbx".into()),
                directory: Some("/synthetic".into()),
                writable: Some(true),
            })),
        },
        1,
    );
    f.read(&c, picked, "named.kdbx", "id-named");
    let before = c.access_view().target.unwrap();
    assert_eq!(before.display_name, None);
    assert_eq!(before.file_name.as_deref(), Some("named.kdbx"));

    f.read(
        &c,
        f.unlock(&c, &before.id, PASSWORD),
        "named.kdbx",
        "id-named",
    );
    let unlocked = c.access_view();
    assert_eq!(unlocked.phase, AccessPhase::Unlocked);
    assert_eq!(
        unlocked
            .target
            .as_ref()
            .and_then(|v| v.display_name.as_deref()),
        Some("Synthetic Personal Vault")
    );
    assert_eq!(
        unlocked
            .target
            .as_ref()
            .and_then(|v| v.file_name.as_deref()),
        Some("named.kdbx")
    );
    let snapshot = c.menu_snapshot(keeva_core::menu::Context {
        window: "main".into(),
        ..Default::default()
    });
    assert_eq!(
        snapshot
            .status
            .as_ref()
            .and_then(|s| s.vault_name.as_deref()),
        Some("Synthetic Personal Vault")
    );

    // Reload from disk and confirm the synced database name persists outside the workspace.
    let reloaded = Core::new();
    let restore = reloaded.start(f.dir.join("state"));
    f.read(&reloaded, restore, "named.kdbx", "id-named");
    let restored_view = reloaded.access_view();
    assert_eq!(restored_view.phase, AccessPhase::Locked);
    assert_eq!(
        restored_view
            .target
            .as_ref()
            .and_then(|v| v.display_name.as_deref()),
        Some("Synthetic Personal Vault")
    );
    assert_eq!(
        restored_view.recent[0].display_name.as_deref(),
        Some("Synthetic Personal Vault")
    );

    // If an external client clears DatabaseName, the next unlock clears display_name cleanly.
    let mut cleared = Database::new();
    cleared.config.kdf_config = KdfConfig::Aes { rounds: 8 };
    cleared.meta.database_name = Some("   ".into());
    cleared
        .save(
            &mut fs::File::create(f.dir.join("named.kdbx")).unwrap(),
            DatabaseKey::new().with_password(PASSWORD),
        )
        .unwrap();
    let vault_id = restored_view.target.unwrap().id;
    f.read(
        &reloaded,
        f.unlock(&reloaded, &vault_id, PASSWORD),
        "named.kdbx",
        "id-named",
    );
    let after_clear = reloaded.access_view();
    assert_eq!(after_clear.phase, AccessPhase::Unlocked);
    assert_eq!(
        after_clear
            .target
            .as_ref()
            .and_then(|v| v.display_name.as_deref()),
        None
    );
    assert_eq!(after_clear.recent[0].display_name, None);
}
