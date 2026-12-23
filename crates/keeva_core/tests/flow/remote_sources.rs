//! Connection flows use synthetic credentials and the public Core effect protocol.

use keeva_core::{
    Core, Effect, Event, KeychainError, KeychainPolicy, Outcome, RemoteError, Zeroizing,
};
use keeva_platform::Platform;

use super::support::Fixture;

#[test]
fn verified_remote_cache_unlocks_without_a_remote_read_or_write_permission() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessActionKind, VaultSource, workspace::WriteRestriction};

    let mut fixture = Fixture::new();
    let vault_id = "synthetic-offline-vault";
    let source = VaultSource::WebDav {
        connection_id: "synthetic-connection".into(),
        remote_path: "/synthetic.kdbx".into(),
    };
    write_access(
        &fixture,
        vec![remote_record(vault_id, "synthetic-connection")],
        vec![],
    );
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    cache
        .put(
            &CacheMetadata {
                vault_id: vault_id.into(),
                source,
                remote_version: None,
                updated_at_ms: 10,
            },
            &super::support::synthetic_vault(),
        )
        .expect("synthetic ciphertext must be cached");
    fixture.restart();
    let opened = fixture
        .core
        .open_offline_cache(vault_id, 20)
        .expect("verified remote cache must be selectable");
    assert!(
        !opened
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::ReadFile { .. }))
            && opened.http_tasks.is_empty(),
        "cache selection must not read the remote source or use a platform file grant"
    );
    fixture.run(opened);
    assert!(
        fixture.core.access_view().actions.iter().any(|action| {
            action.kind == AccessActionKind::UnlockWithPassword && action.enabled
        }),
        "verified cache must permit password unlock"
    );
    let (events, _) = fixture.unlock(vault_id, super::support::PASSWORD);
    assert!(
        events.contains(&Event::Unlocked),
        "cache must authenticate before opening"
    );
    let view = fixture
        .core
        .workspace_start(1)
        .expect("cache must publish a workspace");
    assert!(
        view.write_restriction == Some(WriteRestriction::OfflineCache),
        "offline cache must use its explicit write restriction"
    );
}

#[test]
fn offline_recovery_action_requires_a_verified_cache_for_the_remote_target() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessActionKind, VaultSource};

    for reason in ["auth_expired", "network_unavailable"] {
        for (has_cache, matching_source, corrupted) in [
            (false, true, false),
            (true, true, false),
            (true, false, false),
            (true, true, true),
        ] {
            let mut fixture = Fixture::new();
            let vault_id = "synthetic-recovery-vault";
            let mut record = remote_record(vault_id, "synthetic-connection");
            record["unavailable_reason"] = serde_json::json!(reason);
            write_access(&fixture, vec![record], vec![]);
            if has_cache {
                let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
                cache
                    .put(
                        &CacheMetadata {
                            vault_id: vault_id.into(),
                            source: VaultSource::WebDav {
                                connection_id: "synthetic-connection".into(),
                                remote_path: if matching_source {
                                    "/synthetic.kdbx"
                                } else {
                                    "/other.kdbx"
                                }
                                .into(),
                            },
                            remote_version: None,
                            updated_at_ms: 10,
                        },
                        &super::support::synthetic_vault(),
                    )
                    .unwrap();
                if corrupted {
                    let directory = fixture.dir.path().join("remote-cache");
                    let ciphertext = std::fs::read_dir(directory)
                        .unwrap()
                        .map(|entry| entry.unwrap().path())
                        .find(|path| path.extension().is_some_and(|ext| ext == "kdbx"))
                        .unwrap();
                    std::fs::write(ciphertext, b"synthetic-corruption").unwrap();
                }
            }
            fixture.restart();
            let offered = fixture.core.access_view().actions.iter().any(|action| {
                action.kind == AccessActionKind::OpenOfflineCache
                    && action.enabled
                    && action.id.as_deref() == Some(vault_id)
            });
            assert!(
                offered == (has_cache && matching_source && !corrupted),
                "recovery must require an intact cache belonging to the selected remote source"
            );
            if !offered {
                assert!(
                    fixture.core.open_offline_cache(vault_id, 20) == Err(RemoteError::NotFound),
                    "direct cache opening must also refuse missing or unverifiable ciphertext"
                );
            }
        }
    }
    let mut fixture = Fixture::new();
    let local_id = fixture.open("/syn/a.kdbx");
    assert!(
        !fixture.core.access_view().actions.iter().any(|action| {
            action.kind == AccessActionKind::OpenOfflineCache
                && action.id.as_deref() == Some(&local_id)
        }),
        "local sources must never offer remote cache recovery"
    );
    assert!(fixture.core.open_offline_cache(&local_id, 20) == Err(RemoteError::NotFound));
}

#[test]
fn offline_unlock_uses_the_callers_clock_for_idle_locking() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessIntent, AccessPhase, IdleTimeout, VaultSource};

    let mut fixture = Fixture::new();
    let vault_id = "synthetic-clock-vault";
    write_access(
        &fixture,
        vec![remote_record(vault_id, "synthetic-connection")],
        vec![],
    );
    RemoteCacheStore::load(fixture.dir.path().to_owned())
        .put(
            &CacheMetadata {
                vault_id: vault_id.into(),
                source: VaultSource::WebDav {
                    connection_id: "synthetic-connection".into(),
                    remote_path: "/synthetic.kdbx".into(),
                },
                remote_version: None,
                updated_at_ms: 10,
            },
            &super::support::synthetic_vault(),
        )
        .unwrap();
    fixture.restart();
    assert!(fixture.core.set_idle_timeout(IdleTimeout::OneMinute));
    fixture.run(fixture.core.open_offline_cache(vault_id, 100_000).unwrap());
    let reply = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: vault_id.into(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        100_000,
    );
    assert!(reply.events.contains(&Event::Unlocked));
    fixture.run(reply);
    fixture.run(fixture.core.activity(100_500));
    assert!(
        fixture.core.access_view().phase == AccessPhase::Unlocked,
        "nonzero unlock time must not be mistaken for an expired idle deadline"
    );
    fixture.run(fixture.core.report(Outcome::Woke, 160_500));
    assert!(
        fixture.core.access_view().phase == AccessPhase::Locked,
        "cache workspace must lock at the deadline measured from its last activity"
    );
}

#[test]
fn forgetting_a_remote_recent_removes_only_its_ciphertext_cache() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessIntent, VaultSource};

    let mut fixture = Fixture::new();
    let forgotten_id = "synthetic-forgotten-vault";
    let retained_id = "synthetic-retained-vault";
    write_access(
        &fixture,
        vec![
            remote_record(forgotten_id, "synthetic-connection"),
            remote_record(retained_id, "synthetic-connection"),
        ],
        vec![],
    );
    let source = VaultSource::WebDav {
        connection_id: "synthetic-connection".into(),
        remote_path: "/synthetic.kdbx".into(),
    };
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    for id in [forgotten_id, retained_id] {
        cache
            .put(
                &CacheMetadata {
                    vault_id: id.into(),
                    source: source.clone(),
                    remote_version: None,
                    updated_at_ms: 10,
                },
                &super::support::synthetic_vault(),
            )
            .unwrap();
    }
    fixture.restart();
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::ForgetRecent(forgotten_id.into()), 0),
    );
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    assert!(
        cache.read_verified(forgotten_id, &source).is_none(),
        "forgetting a remote recent must retire its device-local ciphertext"
    );
    assert!(
        cache.read_verified(retained_id, &source).is_some(),
        "forgetting one vault must preserve another cache on the same connection"
    );
    assert!(
        fixture.platform.file_bytes("/syn/a.kdbx").is_some(),
        "cache cleanup must not remove a local source file"
    );
}

#[test]
fn offline_cache_rejects_vault_mutations_and_old_write_claims() {
    use keepass::db::fields;
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{
        VaultSource, draft, save, structure,
        workspace::{Scope, WriteRestriction},
    };

    let mut fixture = Fixture::new();
    let vault_id = "synthetic-mutation-vault";
    write_access(
        &fixture,
        vec![remote_record(vault_id, "synthetic-connection")],
        vec![],
    );
    RemoteCacheStore::load(fixture.dir.path().to_owned())
        .put(
            &CacheMetadata {
                vault_id: vault_id.into(),
                source: VaultSource::WebDav {
                    connection_id: "synthetic-connection".into(),
                    remote_path: "/synthetic.kdbx".into(),
                },
                remote_version: None,
                updated_at_ms: 10,
            },
            &super::support::synthetic_vault(),
        )
        .unwrap();
    fixture.restart();
    let local_id = fixture.open("/syn/a.kdbx");
    fixture.unlock(&local_id, super::support::PASSWORD);
    let local = fixture.core.workspace_start(1).unwrap();
    let entry = super::support::entries(&fixture.core, &local.session, &Scope::All)
        .unwrap()
        .remove(0);
    let draft = fixture
        .core
        .begin_draft(&local.session, draft::Target::Existing(entry.id))
        .unwrap();
    fixture.platform.add_file("/syn/att.bin", &[1], false);
    fixture.platform.set_next_open(Some("/syn/att.bin"));
    let (pick_events, _) = fixture.run(
        fixture
            .core
            .pick_draft_attachment(&local.session, &draft.revision, 1)
            .unwrap(),
    );
    let accepted = pick_events
        .iter()
        .find_map(|event| match event {
            Event::AttachmentPicker(draft::AttachmentPickerStatus::Accepted(view)) => Some(view),
            _ => None,
        })
        .expect("online draft must accept picked attachment");
    fixture.platform.set_next_open(Some("/syn/att.bin"));
    let (confirm_events, _) = fixture.run(
        fixture
            .core
            .pick_draft_attachment(&local.session, &accepted.revision, 2)
            .unwrap(),
    );
    let replace_token = confirm_events
        .iter()
        .find_map(|event| match event {
            Event::AttachmentPicker(draft::AttachmentPickerStatus::ConfirmReplacement {
                token,
                ..
            }) => Some(*token),
            _ => None,
        })
        .expect("duplicate attachment name must request replacement confirmation");
    fixture.run(fixture.core.decide_draft_attachment(replace_token, false));
    let revision = fixture
        .core
        .update_draft(
            &local.session,
            &accepted.revision,
            3,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Synthetic edit".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;
    let read = fixture
        .core
        .request_draft_save(&local.session, &revision)
        .unwrap()
        .effects
        .pop()
        .unwrap();
    let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, read);
    let queued = fixture.core.report(outcome.unwrap(), 0);
    let write_token = queued
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::AtomicReplace { token, .. } => Some(*token),
            _ => None,
        })
        .expect("online fixture must queue an unclaimed vault write");
    fixture.run(fixture.core.lock());
    fixture.run(fixture.core.open_offline_cache(vault_id, 20).unwrap());
    fixture.unlock(vault_id, super::support::PASSWORD);
    let start = fixture.core.workspace_start(1).unwrap();
    let session = &start.session;
    let entry = super::support::entries(&fixture.core, session, &Scope::All)
        .unwrap()
        .remove(0);
    let revision = draft::Revision::from_reference(&format!(
        "{session}/00000000-0000-0000-0000-000000000001/0"
    ))
    .unwrap();
    assert!(
        !fixture.core.claim_effect(write_token),
        "offline selection must not revive an older write permit"
    );
    assert!(
        fixture
            .core
            .begin_draft(session, draft::Target::Existing(entry.id.clone()))
            == Err(draft::Error::Unavailable)
    );
    assert!(
        fixture.core.begin_draft(
            session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None
            }
        ) == Err(draft::Error::Unavailable)
    );
    assert!(
        fixture.core.update_draft(
            session,
            &revision,
            1,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Rejected edit".into()),
                edit_group: None,
            }
        ) == Err(draft::Error::Unavailable)
    );
    assert!(
        fixture.core.fill_draft_password(session, &revision, 2, 1)
            == Err(draft::Error::Unavailable)
    );
    let stale_decide = fixture.core.decide_draft_attachment(replace_token, true);
    assert!(
        stale_decide.effects.is_empty() && stale_decide.events.is_empty(),
        "offline cache must not accept an earlier attachment replacement decision"
    );
    assert!(
        fixture.core.pick_draft_attachment(session, &revision, 4) == Err(draft::Error::Unavailable)
    );
    assert!(
        fixture.core.preview_draft_totp_manual(
            session,
            Some(&revision),
            Zeroizing::new("JBSWY3DPEHPK3PXP".into()),
            0
        ) == Err(draft::TotpSetupError::ReadOnly)
    );
    assert!(
        fixture
            .core
            .begin_draft_totp_pick_image(session, Some(&revision))
            == Err(draft::TotpSetupError::ReadOnly)
    );
    assert!(
        fixture
            .core
            .begin_draft_totp_clipboard_image(session, Some(&revision))
            == Err(draft::TotpSetupError::ReadOnly)
    );
    assert!(
        fixture
            .core
            .begin_draft_totp_screen_capture(session, Some(&revision), None)
            == Err(draft::TotpSetupError::ReadOnly)
    );
    assert!(
        fixture
            .core
            .begin_draft_totp_photo_image(session, Some(&revision))
            == Err(draft::TotpSetupError::ReadOnly)
    );
    assert!(
        fixture
            .core
            .begin_draft_totp_camera_image(session, Some(&revision))
            == Err(draft::TotpSetupError::ReadOnly)
    );
    assert!(fixture.core.request_draft_save(session, &revision) == Err(save::Error::Unavailable));
    assert!(
        fixture
            .core
            .request_structure_save(session, 1, structure::Decision::default())
            == Err(save::Error::Unavailable)
    );
    for direction in [structure::Direction::Undo, structure::Direction::Redo] {
        assert!(
            fixture.core.request_structure_undo(session, 1, direction)
                == Err(save::Error::Unavailable)
        );
    }
    assert!(
        fixture
            .core
            .request_history_deletion(session, &entry.id, "synthetic-history", true)
            == Err(save::Error::Unavailable)
    );
    assert!(matches!(
        fixture.core.preview_library_settings(
            session,
            save::LibrarySettingsEdit {
                name: Some("Rejected name".into()),
                history_enabled: None,
                history_max_items: None,
                history_max_size: None,
                recycle_enabled: None,
            }
        ),
        Err(save::Error::Unavailable)
    ));
    assert!(
        fixture.core.request_library_settings_save(session, 1, true)
            == Err(save::Error::Unavailable)
    );
    assert!(matches!(
        fixture.core.request_credentials_save(
            session,
            save::CredentialChange {
                current_password: Zeroizing::new(super::support::PASSWORD.into()),
                new_password: Zeroizing::new("synthetic-replacement".into()),
                confirmation: Zeroizing::new("synthetic-replacement".into()),
                key_file: save::CredentialKeyFileChange::Keep,
            }
        ),
        Err(save::Error::Unavailable)
    ));
    assert!(fixture.core.pick_credential_key_file(session) == Err(save::Error::Unavailable));
    assert!(fixture.core.generate_credential_key_file(session) == Err(save::Error::Unavailable));
    assert!(fixture.core.retry_credentials_readback(session, 1) == Err(save::Error::Unavailable));
    assert!(
        fixture
            .core
            .retry_web_totp_readback(session, "synthetic-bind")
            == Err(save::Error::Unavailable)
    );
    for intent in [
        structure::Intent::CreateGroup {
            parent: "synthetic-group",
            name: "Rejected group",
        },
        structure::Intent::RenameGroup {
            group: "synthetic-group",
            name: "Rejected group",
        },
        structure::Intent::Move(structure::ObjectRef::Entry(&entry.id)),
        structure::Intent::Remove(structure::ObjectRef::Entry(&entry.id)),
        structure::Intent::Restore(structure::ObjectRef::Entry(&entry.id)),
        structure::Intent::EmptyRecycle,
    ] {
        assert!(matches!(
            fixture.core.preview_structure(session, intent),
            Err(structure::CommandError::WriteRestricted(
                WriteRestriction::OfflineCache
            ))
        ));
    }
    let no_draft = fixture.core.resume_draft(session).unwrap();
    assert!(
        no_draft.is_none(),
        "rejected mutations must not accumulate an offline draft"
    );
    assert!(
        fixture.core.save_block_kind().is_none(),
        "rejected mutations must not queue a save recovery"
    );
}

fn composite_cache_fixture() -> (Fixture, &'static str) {
    composite_cache_source_fixture(false)
}

fn composite_cache_source_fixture(dropbox: bool) -> (Fixture, &'static str) {
    use keepass::{Database, DatabaseKey, config::KdfConfig};
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{RemoteVersion, VaultSource};

    let mut fixture = Fixture::new();
    fixture.open("/syn/a.kdbx");
    let local_catalog: serde_json::Value =
        serde_json::from_slice(&std::fs::read(fixture.dir.path().join("access-v2.json")).unwrap())
            .unwrap();
    let vault_id = "synthetic-composite-cache-vault";
    let key = b"Synthetic 32 byte key component!";
    fixture.platform.add_file("/syn/cache.keyx", key, false);
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let credential = DatabaseKey::new()
        .with_password(super::support::PASSWORD)
        .with_keyfile(&mut &key[..])
        .unwrap();
    let mut bytes = Vec::new();
    database.save(&mut bytes, credential).unwrap();
    let mut record = remote_record(vault_id, "synthetic-connection");
    let source = if dropbox {
        let enabled = fixture
            .core
            .set_custom_dropbox_app_key(Some("synthetic-client-id"))
            .unwrap();
        fixture.run(enabled);
        VaultSource::Dropbox {
            connection_id: "synthetic-connection".into(),
            file_id: "id:synthetic-composite-file".into(),
            path_display: "/synthetic.kdbx".into(),
        }
    } else {
        VaultSource::WebDav {
            connection_id: "synthetic-connection".into(),
            remote_path: "/synthetic.kdbx".into(),
        }
    };
    record["source"] = serde_json::to_value(&source).unwrap();
    record["unavailable_reason"] = serde_json::json!("auth_expired");
    record["remote_version"] = serde_json::json!("synthetic-online-version");
    write_access(
        &fixture,
        vec![record, local_catalog["vaults"][0].clone()],
        vec![],
    );
    RemoteCacheStore::load(fixture.dir.path().to_owned())
        .put(
            &CacheMetadata {
                vault_id: vault_id.into(),
                source,
                remote_version: Some(RemoteVersion("synthetic-cache-version".into())),
                updated_at_ms: 10,
            },
            &bytes,
        )
        .unwrap();
    fixture.restart();
    fixture.run(fixture.core.open_offline_cache(vault_id, 20).unwrap());
    fixture.platform.set_next_open(Some("/syn/cache.keyx"));
    fixture.run(
        fixture
            .core
            .submit_access_at(keeva_core::AccessIntent::ChooseKeyFile(vault_id.into()), 20),
    );
    (fixture, vault_id)
}

#[test]
fn offline_local_key_unlock_preserves_durable_remote_unavailability() {
    use keeva_core::{AccessIntent, UnavailableReason};
    let (mut fixture, vault_id) = composite_cache_fixture();
    let unlock = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: vault_id.into(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        20,
    );
    assert!(
        matches!(unlock.effects.as_slice(), [Effect::ReadFile { .. }]),
        "cache composite unlock must read only its selected local key file"
    );
    let (events, _) = fixture.run(unlock);
    assert!(
        events.contains(&Event::Unlocked),
        "cache and local key must authenticate together"
    );
    fixture.restart();
    let target = fixture.core.access_view().target.unwrap();
    assert!(
        target.key_file_name.as_deref() == Some("cache.keyx"),
        "successful composite unlock must retain its local key file selection"
    );
    assert!(
        target.unavailable_reason == Some(UnavailableReason::AuthExpired),
        "cache authentication must not clear the durable remote authorization failure"
    );
    assert!(
        !target.read_only,
        "cache mode must not permanently make the remote source read-only"
    );
}

#[test]
fn deleting_a_connection_removes_only_its_ciphertext_caches() {
    use keeva_core::VaultSource;
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    let mut fixture = Fixture::new();
    fixture.open("/syn/a.kdbx");
    connect_fixture(&mut fixture);
    let first = fixture.core.list_connections()[0].id.clone();
    connect_fixture(&mut fixture);
    let second = fixture
        .core
        .list_connections()
        .into_iter()
        .find(|record| record.id != first)
        .unwrap()
        .id;
    let first_source = VaultSource::WebDav {
        connection_id: first.clone(),
        remote_path: "/synthetic.kdbx".into(),
    };
    let second_source = VaultSource::WebDav {
        connection_id: second.clone(),
        remote_path: "/synthetic.kdbx".into(),
    };
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    for (id, source) in [
        ("synthetic-first-cache", &first_source),
        ("synthetic-second-cache", &second_source),
    ] {
        cache
            .put(
                &CacheMetadata {
                    vault_id: id.into(),
                    source: source.clone(),
                    remote_version: None,
                    updated_at_ms: 10,
                },
                &super::support::synthetic_vault(),
            )
            .unwrap();
    }
    fixture.restart();
    fixture.run(fixture.core.delete_connection(&first).unwrap());
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    assert!(
        cache
            .read_verified("synthetic-first-cache", &first_source)
            .is_none(),
        "connection deletion must remove ciphertext associated with that connection"
    );
    assert!(
        cache
            .read_verified("synthetic-second-cache", &second_source)
            .is_some(),
        "connection deletion must preserve another connection's ciphertext"
    );
}

#[test]
fn late_cache_key_reads_cannot_unlock_after_lock_shutdown_or_target_switch() {
    use keeva_core::{AccessIntent, AccessPhase, VaultSourceKind};
    for revoke in ["lock", "shutdown", "switch"] {
        let (mut fixture, vault_id) = composite_cache_fixture();
        let local_id = fixture
            .core
            .access_view()
            .recent
            .into_iter()
            .find(|record| record.source_kind == VaultSourceKind::Local)
            .unwrap()
            .id;
        let pending = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: vault_id.into(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            20,
        );
        let [effect] = pending
            .effects
            .try_into()
            .expect("cache unlock must read one local key");
        let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, effect);
        let revoked = match revoke {
            "lock" => fixture.core.lock(),
            "shutdown" => fixture.core.shutdown(),
            "switch" => fixture
                .core
                .submit_access_at(AccessIntent::SelectRecent(local_id.clone()), 20),
            _ => unreachable!(),
        };
        fixture.run(revoked);
        let late = fixture.core.report(outcome.unwrap(), 30);
        assert!(
            !late.events.contains(&Event::Unlocked),
            "a revoked local key receipt must not publish an offline workspace"
        );
        fixture.run(late);
        assert!(fixture.core.access_view().phase != AccessPhase::Unlocked);
        if revoke == "switch" {
            let local_unlock = fixture.core.submit_access_at(
                AccessIntent::UnlockWithPassword {
                    id: local_id,
                    secret: Zeroizing::new(super::support::PASSWORD.into()),
                },
                40,
            );
            assert!(
                local_unlock
                    .effects
                    .iter()
                    .any(|effect| matches!(effect, Effect::ReadFile { .. })),
                "switching targets must return to the local online file-read chain"
            );
            let (events, _) = fixture.run(local_unlock);
            assert!(events.contains(&Event::Unlocked));
            assert!(
                fixture
                    .core
                    .workspace_start(1)
                    .unwrap()
                    .write_restriction
                    .is_none(),
                "offline mode must not remain attached to a different local target"
            );
        }
    }
}

#[test]
fn failed_ciphertext_file_cleanup_reports_storage_without_dropping_connection_effects() {
    use keeva_core::VaultSource;
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    let mut fixture = Fixture::new();
    fixture.open("/syn/a.kdbx");
    connect_fixture(&mut fixture);
    let connection = fixture.core.list_connections()[0].id.clone();
    let source = VaultSource::WebDav {
        connection_id: connection.clone(),
        remote_path: "/synthetic.kdbx".into(),
    };
    RemoteCacheStore::load(fixture.dir.path().to_owned())
        .put(
            &CacheMetadata {
                vault_id: "synthetic-failing-cleanup".into(),
                source,
                remote_version: None,
                updated_at_ms: 10,
            },
            &super::support::synthetic_vault(),
        )
        .unwrap();
    fixture.restart();
    let ciphertext = std::fs::read_dir(fixture.dir.path().join("remote-cache"))
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .find(|path| {
            path.extension()
                .is_some_and(|extension| extension == "kdbx")
        })
        .unwrap();
    std::fs::remove_file(&ciphertext).unwrap();
    std::fs::create_dir(&ciphertext).unwrap();
    let reply = fixture.core.delete_connection(&connection).unwrap();
    assert!(
        reply
            .events
            .contains(&Event::ConnectionFailed(RemoteError::Storage)),
        "failed ciphertext unlink must be reported even after the cache index was committed"
    );
    assert!(reply.events.contains(&Event::ConnectionsChanged));
    assert!(reply.effects.iter().any(|effect| matches!(effect, Effect::KeychainDelete { account, .. } if account == &format!("remote-connection-v1:{connection}"))),
        "failed file cleanup must retain the committed connection's credential cleanup");
    fixture.run(reply);
    assert!(fixture.core.list_connections().is_empty());
    assert!(
        !fixture
            .platform
            .keychain()
            .contains_key(&format!("remote-connection-v1:{connection}"))
    );
}

#[test]
fn failed_forget_cache_commit_reports_storage_and_keeps_the_recent_commit() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessIntent, AccessIssueKind, VaultSource};
    let mut fixture = Fixture::new();
    let vault_id = "synthetic-forget-failure";
    write_access(
        &fixture,
        vec![remote_record(vault_id, "synthetic-connection")],
        vec![],
    );
    RemoteCacheStore::load(fixture.dir.path().to_owned())
        .put(
            &CacheMetadata {
                vault_id: vault_id.into(),
                source: VaultSource::WebDav {
                    connection_id: "synthetic-connection".into(),
                    remote_path: "/synthetic.kdbx".into(),
                },
                remote_version: None,
                updated_at_ms: 10,
            },
            &super::support::synthetic_vault(),
        )
        .unwrap();
    fixture.restart();
    let index = fixture.dir.path().join("remote-cache/remote-cache-v1.json");
    std::fs::remove_file(&index).unwrap();
    std::fs::create_dir(&index).unwrap();
    let reply = fixture
        .core
        .submit_access_at(AccessIntent::ForgetRecent(vault_id.into()), 0);
    assert!(
        reply
            .events
            .contains(&Event::ConnectionFailed(RemoteError::Storage)),
        "failed cache index commit must return a typed storage error"
    );
    let view = fixture.core.access_view();
    assert!(
        view.issue
            .is_some_and(|issue| issue.kind == AccessIssueKind::SaveFailed),
        "failed cache retirement must remain visible in the access state"
    );
    assert!(
        view.recent.iter().all(|record| record.id != vault_id),
        "cache cleanup failure must not undo an already committed recent removal"
    );
}

#[test]
fn offline_key_choice_preserves_remote_failure_when_pausing_quick_unlock() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessIntent, UnavailableReason, VaultSource};
    let mut fixture = Fixture::new();
    let vault_id = "synthetic-offline-quick-pause";
    let mut record = remote_record(vault_id, "synthetic-connection");
    record["unavailable_reason"] = serde_json::json!("auth_expired");
    record["quick_unlock"] = serde_json::json!({ "requires_password": false,
        "account": "synthetic-offline-quick", "version": 1 });
    write_access(&fixture, vec![record], vec![]);
    RemoteCacheStore::load(fixture.dir.path().to_owned())
        .put(
            &CacheMetadata {
                vault_id: vault_id.into(),
                source: VaultSource::WebDav {
                    connection_id: "synthetic-connection".into(),
                    remote_path: "/synthetic.kdbx".into(),
                },
                remote_version: None,
                updated_at_ms: 10,
            },
            &super::support::synthetic_vault(),
        )
        .unwrap();
    fixture.platform.add_file(
        "/syn/new-cache.keyx",
        b"Synthetic 32 byte key component!",
        false,
    );
    fixture.restart();
    fixture.run(fixture.core.open_offline_cache(vault_id, 20).unwrap());
    fixture.platform.set_next_open(Some("/syn/new-cache.keyx"));
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::ChooseKeyFile(vault_id.into()), 20),
    );
    fixture.restart();
    assert!(
        fixture
            .core
            .access_view()
            .target
            .unwrap()
            .unavailable_reason
            == Some(UnavailableReason::AuthExpired),
        "pausing a quick-unlock registration must not publish cache selection as remote recovery"
    );
}

#[test]
fn locking_a_cache_workspace_requires_a_new_explicit_cache_selection() {
    use keeva_core::{AccessActionKind, AccessIntent, UnavailableReason};
    let (mut fixture, vault_id) = composite_cache_fixture();
    fixture.unlock(vault_id, super::support::PASSWORD);
    fixture.run(fixture.core.lock());
    let target = fixture.core.access_view().target.unwrap();
    assert!(
        target.unavailable_reason == Some(UnavailableReason::AuthExpired),
        "locking a cache workspace must restore the remote source's durable failure"
    );
    let retry = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: vault_id.into(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        30,
    );
    assert!(
        !retry.events.contains(&Event::Unlocked),
        "ordinary password unlock after lock must not silently reopen the offline cache"
    );
    assert!(
        fixture
            .core
            .access_view()
            .actions
            .iter()
            .any(|action| { action.kind == AccessActionKind::OpenOfflineCache && action.enabled }),
        "cache recovery must require another explicit cache selection"
    );
    fixture.run(fixture.core.open_offline_cache(vault_id, 40).unwrap());
    let (events, _) = fixture.unlock(vault_id, super::support::PASSWORD);
    assert!(
        events.contains(&Event::Unlocked),
        "explicit cache recovery must remain available after lock"
    );

    // No remote failure means password unlock is still offered after lock.
    // It must use the online source seam, not keep the previous cache mode.
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessIssueKind, OpenError, VaultSource};
    let mut fixture = Fixture::new();
    let vault_id = "synthetic-cache-without-remote-failure";
    write_access(
        &fixture,
        vec![remote_record(vault_id, "synthetic-connection")],
        vec![],
    );
    RemoteCacheStore::load(fixture.dir.path().to_owned())
        .put(
            &CacheMetadata {
                vault_id: vault_id.into(),
                source: VaultSource::WebDav {
                    connection_id: "synthetic-connection".into(),
                    remote_path: "/synthetic.kdbx".into(),
                },
                remote_version: None,
                updated_at_ms: 10,
            },
            &super::support::synthetic_vault(),
        )
        .unwrap();
    fixture.restart();
    fixture.run(fixture.core.open_offline_cache(vault_id, 20).unwrap());
    fixture.unlock(vault_id, super::support::PASSWORD);
    fixture.run(fixture.core.lock());
    let online = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: vault_id.into(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        30,
    );
    assert!(
        !online.events.contains(&Event::Unlocked),
        "ordinary unlock must not fall back to cached ciphertext"
    );
    assert!(
        fixture
            .core
            .access_view()
            .issue
            .is_some_and(|issue| { issue.kind == AccessIssueKind::Open(OpenError::NotFound) }),
        "missing online connection must fail instead of opening cached ciphertext"
    );
}

fn drive_webdav_root_fixture(fixture: &mut Fixture, reply: keeva_core::Reply) -> Vec<Event> {
    let http = super::support::FakeHttp::default();
    http.push(Ok(http_response(207, None, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)));
    http.drive(&fixture.core, &mut fixture.platform, reply, 0)
}

fn connect_fixture(fixture: &mut Fixture) {
    let reply = add(&fixture.core);
    drive_webdav_root_fixture(fixture, reply);
}

fn add(core: &Core) -> keeva_core::Reply {
    core.add_webdav_connection(
        "Synthetic WebDAV".into(),
        "https://synthetic.example/dav".into(),
        Zeroizing::new("synthetic-user".into()),
        Zeroizing::new("synthetic-password".into()),
    )
    .expect("valid synthetic connection must start")
}

#[test]
fn connection_publishes_only_after_claimed_keychain_store_and_survives_restart() {
    let mut fixture = Fixture::new();
    let reply = add(&fixture.core);
    assert!(
        fixture.core.list_connections().is_empty(),
        "pending credentials must not publish metadata"
    );
    let mut effects = reply.effects;
    assert!(
        effects.len() == 1,
        "connection creation must only request credential storage"
    );
    let effect = effects.pop().unwrap();
    let Effect::KeychainPut {
        token,
        account,
        policy,
        ..
    } = &effect
    else {
        panic!("connection creation must store credentials first");
    };
    assert!(
        *policy == KeychainPolicy::WhenUnlockedThisDeviceOnly,
        "remote credentials must use device-only unlocked policy"
    );
    assert!(
        account.starts_with("remote-connection-v1:"),
        "remote credentials must use the connection namespace"
    );
    let token = *token;
    assert!(
        fixture.core.claim_effect(token),
        "live credential store must be claimable once"
    );
    assert!(
        !fixture.core.claim_effect(token),
        "credential store must not be claimed twice"
    );
    let premature = fixture.core.report(
        Outcome::KeychainStored {
            token: token + 100,
            result: Ok(()),
        },
        0,
    );
    assert!(
        premature.events.is_empty(),
        "unowned store receipts must not publish metadata"
    );
    assert!(
        fixture.core.list_connections().is_empty(),
        "unowned store receipts must not add connections"
    );
    // Execute directly because this test has already claimed the write.
    let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, effect);
    let completed = fixture.core.report(outcome.unwrap(), 0);
    drive_webdav_root_fixture(&mut fixture, completed);
    let connections = fixture.core.list_connections();
    assert!(
        connections.len() == 1,
        "successful credential storage must publish the connection"
    );
    let id = connections[0].id.clone();
    assert!(
        connections[0].display_name == "Synthetic WebDAV",
        "connection summary must preserve its display name"
    );
    fixture.restart();
    assert!(
        fixture
            .core
            .list_connections()
            .iter()
            .any(|connection| connection.id == id),
        "restart must retain connection metadata"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .keys()
            .any(|account| account.starts_with("remote-connection-v1:")),
        "startup sweep must retain registered remote credentials"
    );
}

#[test]
fn deleting_connection_preserves_other_credentials_and_local_vaults() {
    let mut fixture = Fixture::new();
    let local_id = fixture.open("/syn/a.kdbx");
    connect_fixture(&mut fixture);
    let first = fixture.core.list_connections()[0].id.clone();
    connect_fixture(&mut fixture);
    let connections = fixture.core.list_connections();
    let second = connections
        .iter()
        .find(|connection| connection.id != first)
        .unwrap()
        .id
        .clone();
    let first_account = format!("remote-connection-v1:{first}");
    let second_account = format!("remote-connection-v1:{second}");
    let reply = fixture
        .core
        .delete_connection(&first)
        .expect("existing inactive connection must delete");
    assert!(
        fixture
            .core
            .list_connections()
            .iter()
            .all(|connection| connection.id != first),
        "metadata must disappear before credential deletion executes"
    );
    assert!(
        fixture.platform.keychain().contains_key(&first_account),
        "credential must remain until its deletion effect executes"
    );
    assert!(
        reply.effects.iter().all(|effect| matches!(
            effect,
            Effect::KeychainDelete { .. } | Effect::ReleaseReference { .. }
        )),
        "connection deletion must not write or delete remote vault files"
    );
    fixture.run(reply);
    assert!(
        !fixture.platform.keychain().contains_key(&first_account),
        "deleted connection must release its credential"
    );
    assert!(
        fixture.platform.keychain().contains_key(&second_account),
        "another connection must retain its credential"
    );
    assert!(
        fixture
            .core
            .access_view()
            .recent
            .iter()
            .any(|vault| vault.id == local_id),
        "connection deletion must preserve local recent vaults"
    );
    assert!(
        fixture.platform.file_bytes("/syn/a.kdbx").is_some(),
        "connection deletion must preserve local vault files"
    );
}

fn remote_record(id: &str, connection: &str) -> serde_json::Value {
    serde_json::json!({
        "id": id,
        "source": {"kind": "web_dav", "connection_id": connection, "remote_path": "/synthetic.kdbx"},
        "display_name": "Synthetic remote vault", "file_name": "synthetic.kdbx",
        "directory": "https://synthetic.example/dav/", "kdbx_minor": 1
    })
}

fn write_access(
    fixture: &Fixture,
    vaults: Vec<serde_json::Value>,
    registrations: Vec<serde_json::Value>,
) {
    let catalog = serde_json::json!({
        "registrations_complete": true, "vaults": vaults, "registrations": registrations
    });
    std::fs::write(
        fixture.dir.path().join("access-v2.json"),
        serde_json::to_vec(&catalog).unwrap(),
    )
    .unwrap();
}

#[test]
fn deleting_current_remote_target_is_busy_and_preserves_metadata() {
    let mut fixture = Fixture::new();
    connect_fixture(&mut fixture);
    let id = fixture.core.list_connections()[0].id.clone();
    write_access(
        &fixture,
        vec![remote_record("synthetic-active-remote", &id)],
        vec![],
    );
    fixture.restart();
    assert!(
        fixture.core.access_view().target.is_some(),
        "remote startup must retain its selected target"
    );
    assert!(
        fixture.core.delete_connection(&id) == Err(RemoteError::Busy),
        "selected remote connection must not be removed"
    );
    assert!(
        fixture.core.list_connections().len() == 1,
        "busy deletion must preserve connection metadata"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .contains_key(&format!("remote-connection-v1:{id}")),
        "busy deletion must preserve credentials"
    );
}

#[test]
fn deleting_remote_registrations_releases_only_exclusive_keys_and_quick_accounts() {
    let mut fixture = Fixture::new();
    fixture.open("/syn/a.kdbx");
    connect_fixture(&mut fixture);
    let id = fixture.core.list_connections()[0].id.clone();
    fixture
        .platform
        .add_file("/syn/shared.keyx", b"synthetic-shared-key", true);
    fixture
        .platform
        .add_file("/syn/exclusive.keyx", b"synthetic-exclusive-key", true);
    fixture.platform.set_next_open(Some("/syn/shared.keyx"));
    let shared = fixture.platform.pick_open_file(&[]).unwrap().unwrap();
    fixture.platform.set_next_open(Some("/syn/exclusive.keyx"));
    let exclusive = fixture.platform.pick_open_file(&[]).unwrap().unwrap();
    let catalog: serde_json::Value =
        serde_json::from_slice(&std::fs::read(fixture.dir.path().join("access-v2.json")).unwrap())
            .unwrap();
    let mut local = catalog["vaults"][0].clone();
    local["key_file"] = serde_json::to_value(&shared).unwrap();
    local["quick_unlock"] =
        serde_json::json!({"requires_password":true,"account":"synthetic-local-quick","version":1});
    let mut remote = remote_record("synthetic-remote-exclusive", &id);
    remote["key_file"] = serde_json::to_value(&exclusive).unwrap();
    remote["quick_unlock"] = serde_json::json!({"requires_password":true,"account":"synthetic-remote-quick","version":1});
    let mut shared_remote = remote_record("synthetic-remote-shared", &id);
    shared_remote["key_file"] = serde_json::to_value(&shared).unwrap();
    shared_remote["quick_unlock"] = serde_json::json!({"requires_password":true,"account":"synthetic-shared-remote-quick","version":1});
    for account in [
        "synthetic-local-quick",
        "synthetic-remote-quick",
        "synthetic-shared-remote-quick",
    ] {
        fixture
            .platform
            .keychain_put(
                account,
                b"synthetic-quick-fixture",
                KeychainPolicy::WhenUnlockedThisDeviceOnly,
                None,
            )
            .unwrap();
    }
    write_access(&fixture, vec![local], vec![remote, shared_remote]);
    fixture.restart();
    let reply = fixture
        .core
        .delete_connection(&id)
        .expect("inactive remote registrations must be removable");
    assert!(
        reply.events.contains(&Event::AccessChanged),
        "removing registrations must notify the access projection"
    );
    fixture.run(reply);
    assert!(
        !fixture
            .platform
            .references()
            .contains_key(&exclusive.reference),
        "removed remote registration must release its exclusive local key grant"
    );
    assert!(
        fixture
            .platform
            .references()
            .contains_key(&shared.reference),
        "local vault must retain a shared key grant"
    );
    assert!(
        !fixture
            .platform
            .keychain()
            .contains_key("synthetic-remote-quick"),
        "removed remote registration must delete its quick credential"
    );
    assert!(
        !fixture
            .platform
            .keychain()
            .contains_key("synthetic-shared-remote-quick"),
        "all removed remote registrations must delete their quick credentials"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .contains_key("synthetic-local-quick"),
        "local registration must retain its quick credential"
    );
    fixture.restart();
    assert!(
        fixture.core.access_view().recent.len() == 1,
        "restart must preserve the local recent vault"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .contains_key("synthetic-local-quick"),
        "startup sweep must retain unrelated credentials"
    );
}

#[test]
fn connection_catalog_damage_refuses_writes_and_keychain_sweep() {
    let mut fixture = Fixture::new();
    connect_fixture(&mut fixture);
    let account = fixture
        .platform
        .keychain()
        .keys()
        .find(|account| account.starts_with("remote-connection-v1:"))
        .unwrap()
        .clone();
    std::fs::write(
        fixture.dir.path().join("connections-v1.json"),
        b"synthetic-truncated",
    )
    .unwrap();
    fixture.core = Core::new();
    let reply = fixture.core.start(fixture.dir.path().to_owned());
    assert!(
        reply
            .events
            .contains(&Event::ConnectionFailed(RemoteError::Storage)),
        "catalog corruption must produce a typed startup failure"
    );
    assert!(
        !reply
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::KeychainList { .. })),
        "incomplete connection catalog must not authorize credential enumeration"
    );
    fixture.run(reply);
    assert!(
        fixture.platform.keychain().contains_key(&account),
        "damaged connection catalog must not authorize credential deletion"
    );
    let result = fixture.core.add_webdav_connection(
        "Synthetic".into(),
        "https://synthetic.example/dav/".into(),
        Zeroizing::new("synthetic-user".into()),
        Zeroizing::new("synthetic-password".into()),
    );
    assert!(
        result == Err(RemoteError::Storage),
        "damaged connection catalog must refuse connection writes"
    );
    assert!(
        fixture.core.delete_connection("synthetic-id") == Err(RemoteError::Storage),
        "damaged connection catalog must refuse deletion writes"
    );
}

#[test]
fn recent_catalog_damage_refuses_deletion_and_keychain_sweep() {
    let mut fixture = Fixture::new();
    connect_fixture(&mut fixture);
    let id = fixture.core.list_connections()[0].id.clone();
    std::fs::write(
        fixture.dir.path().join("access-v2.json"),
        b"synthetic-truncated",
    )
    .unwrap();
    fixture.core = Core::new();
    let reply = fixture.core.start(fixture.dir.path().to_owned());
    assert!(
        !reply
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::KeychainList { .. })),
        "incomplete recent catalog must not authorize credential enumeration"
    );
    fixture.run(reply);
    assert!(
        fixture.core.delete_connection(&id) == Err(RemoteError::Storage),
        "damaged recent catalog must refuse connection deletion"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .contains_key(&format!("remote-connection-v1:{id}")),
        "damaged recent catalog must retain connection credentials"
    );
}

#[test]
fn failed_connection_metadata_commit_cleans_new_secret_and_preserves_previous_connection() {
    let mut fixture = Fixture::new();
    connect_fixture(&mut fixture);
    let previous = fixture.core.list_connections()[0].id.clone();
    let pending = add(&fixture.core);
    std::fs::remove_file(fixture.dir.path().join("connections-v1.json")).unwrap();
    std::fs::create_dir(fixture.dir.path().join("connections-v1.json")).unwrap();
    let (events, _) = fixture.run(pending);
    assert!(
        events.contains(&Event::ConnectionFailed(RemoteError::Storage)),
        "metadata persistence failure must report a typed storage failure"
    );
    assert!(
        fixture.core.list_connections().len() == 1
            && fixture.core.list_connections()[0].id == previous,
        "failed metadata commit must preserve only the previous connection"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .keys()
            .filter(|account| account.starts_with("remote-connection-v1:"))
            .count()
            == 1,
        "failed metadata commit must clean only the newly written credential"
    );
}

#[test]
fn failed_connection_deletion_commit_preserves_metadata_and_secret() {
    let mut fixture = Fixture::new();
    connect_fixture(&mut fixture);
    let id = fixture.core.list_connections()[0].id.clone();
    std::fs::remove_file(fixture.dir.path().join("connections-v1.json")).unwrap();
    std::fs::create_dir(fixture.dir.path().join("connections-v1.json")).unwrap();
    assert!(
        fixture.core.delete_connection(&id) == Err(RemoteError::Storage),
        "failed connection deletion commit must return before emitting cleanup effects"
    );
    assert!(
        fixture
            .core
            .list_connections()
            .iter()
            .any(|connection| connection.id == id),
        "failed connection deletion commit must preserve live metadata"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .contains_key(&format!("remote-connection-v1:{id}")),
        "failed connection deletion commit must preserve credentials"
    );
}

#[test]
fn failed_recent_deletion_commit_keeps_connection_cleanup_effects() {
    let mut fixture = Fixture::new();
    fixture.open("/syn/a.kdbx");
    connect_fixture(&mut fixture);
    let id = fixture.core.list_connections()[0].id.clone();
    std::fs::remove_file(fixture.dir.path().join("access-v2.json")).unwrap();
    std::fs::create_dir(fixture.dir.path().join("access-v2.json")).unwrap();
    let reply = fixture
        .core
        .delete_connection(&id)
        .expect("committed connection removal must retain its cleanup reply");
    assert!(
        reply.events.contains(&Event::ConnectionsChanged),
        "committed connection removal must remain visible"
    );
    assert!(
        reply.events.contains(&Event::RecentSaveFailed),
        "failed recent cleanup must report its persistence failure"
    );
    assert!(reply.effects.iter().any(|effect| matches!(effect, Effect::KeychainDelete { account, .. } if account == &format!("remote-connection-v1:{id}"))), "failed recent cleanup must not drop committed connection credential cleanup");
    fixture.run(reply);
    assert!(
        fixture.core.list_connections().is_empty(),
        "committed connection removal must not roll back"
    );
    assert!(
        !fixture
            .platform
            .keychain()
            .contains_key(&format!("remote-connection-v1:{id}")),
        "failed recent cleanup must still remove the disconnected credential"
    );
}

#[test]
fn failed_secret_deletion_is_typed_and_next_start_sweeps_it() {
    let mut fixture = Fixture::new();
    connect_fixture(&mut fixture);
    let id = fixture.core.list_connections()[0].id.clone();
    let reply = fixture.core.delete_connection(&id).unwrap();
    let (events, _) =
        super::support::drive_with(&fixture.core, &mut fixture.platform, reply, 0, |effect| {
            if let Effect::KeychainDelete { token, .. } = effect {
                Some(Outcome::KeychainDeleted {
                    token: *token,
                    result: Err(KeychainError::Failed),
                })
            } else {
                None
            }
        });
    assert!(
        events.contains(&Event::ConnectionFailed(RemoteError::Keychain)),
        "failed connection secret deletion must use its remote owner error"
    );
    assert!(
        fixture
            .platform
            .keychain()
            .contains_key(&format!("remote-connection-v1:{id}")),
        "failed deletion must leave the orphan available for retry"
    );
    fixture.restart();
    assert!(
        !fixture
            .platform
            .keychain()
            .contains_key(&format!("remote-connection-v1:{id}")),
        "next startup must sweep the disconnected credential"
    );
}

#[test]
fn lock_and_shutdown_revoke_unclaimed_stores_and_clean_late_claimed_stores() {
    for shutdown in [false, true] {
        for claimed in [false, true] {
            let mut fixture = Fixture::new();
            let mut effects = add(&fixture.core).effects;
            let effect = effects.pop().unwrap();
            let Effect::KeychainPut { token, account, .. } = &effect else {
                panic!("connection must store credentials");
            };
            let token = *token;
            let account = account.clone();
            if claimed {
                assert!(
                    fixture.core.claim_effect(token),
                    "live store must be claimed before revocation"
                );
            }
            let reply = if shutdown {
                fixture.core.shutdown()
            } else {
                fixture.core.lock()
            };
            fixture.run(reply);
            assert!(
                !fixture.core.claim_effect(token),
                "revoked store must not become claimable"
            );
            if claimed {
                let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, effect);
                let late = fixture.core.report(outcome.unwrap(), 0);
                assert!(
                    !late.events.contains(&Event::ConnectionsChanged),
                    "late store receipt must not publish revoked metadata"
                );
                fixture.run(late);
                assert!(
                    !fixture.platform.keychain().contains_key(&account),
                    "late claimed store must clean its newly written credential"
                );
            } else {
                let (outcome, _) =
                    super::support::run_effect(&fixture.core, &mut fixture.platform, effect);
                assert!(
                    outcome.is_none(),
                    "unclaimed revoked store must not execute"
                );
            }
            assert!(
                fixture.core.list_connections().is_empty(),
                "revocation must not publish a connection"
            );
        }
    }
}

#[test]
fn delayed_startup_sweep_retains_pending_and_retired_connection_stores() {
    for revoked in [false, true] {
        let mut fixture = Fixture::new();
        fixture.core = Core::new();
        let mut startup = fixture.core.start(fixture.dir.path().to_owned());
        let sweep_token = startup
            .effects
            .iter()
            .find_map(|effect| {
                if let Effect::KeychainList { token } = effect {
                    Some(*token)
                } else {
                    None
                }
            })
            .expect("complete catalogs must authorize startup enumeration");
        startup
            .effects
            .retain(|effect| !matches!(effect, Effect::KeychainList { .. }));
        fixture.run(startup);
        let effect = add(&fixture.core).effects.pop().unwrap();
        let Effect::KeychainPut { token, account, .. } = &effect else {
            panic!("connection must store credentials");
        };
        let token = *token;
        let account = account.clone();
        assert!(
            fixture.core.claim_effect(token),
            "live store must be claimable before delayed sweep"
        );
        let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, effect);
        if revoked {
            fixture.run(fixture.core.lock());
        }
        let accounts = fixture.platform.keychain_list().unwrap();
        let sweep = fixture.core.report(
            Outcome::KeychainListed {
                token: sweep_token,
                result: Ok(accounts),
            },
            0,
        );
        assert!(!sweep.effects.iter().any(|effect| matches!(effect, Effect::KeychainDelete { account: deleted, .. } if deleted == &account)), "delayed sweep must retain every pending or retired store account");
        fixture.run(sweep);
        let completed = fixture.core.report(outcome.unwrap(), 0);
        drive_webdav_root_fixture(&mut fixture, completed);
        if revoked {
            assert!(
                fixture.core.list_connections().is_empty(),
                "retired store must not publish a connection"
            );
            assert!(
                !fixture.platform.keychain().contains_key(&account),
                "retired store receipt must clean its credential"
            );
        } else {
            assert!(
                fixture.core.list_connections().len() == 1,
                "current store receipt must publish the connection"
            );
            assert!(
                fixture.platform.keychain().contains_key(&account),
                "current store receipt must retain its credential"
            );
        }
    }
}

fn http_response(status: u16, etag: Option<&str>, bytes: &[u8]) -> keeva_core::HttpResponse {
    keeva_core::HttpResponse {
        status,
        headers: etag
            .into_iter()
            .map(|value| keeva_core::HttpHeader {
                name: "ETag".into(),
                value: Zeroizing::new(value.into()),
            })
            .collect(),
        body: Zeroizing::new(bytes.to_vec()),
    }
}

fn online_fixture() -> (Fixture, super::support::FakeHttp, String) {
    let mut fixture = Fixture::new();
    connect_fixture(&mut fixture);
    let connection = fixture.core.list_connections().remove(0).id;
    (fixture, super::support::FakeHttp::default(), connection)
}

fn remote_selection(connection: &str) -> keeva_core::remote::SourceSelection {
    keeva_core::remote::SourceSelection {
        source: keeva_core::VaultSource::WebDav {
            connection_id: connection.into(),
            remote_path: "/dav/synthetic.kdbx".into(),
        },
        display_name: Some("synthetic.kdbx".into()),
        directory: None,
        writable: None,
    }
}

#[test]
fn remote_entry_open_accepts_only_the_current_browse_vault_identity() {
    use keeva_core::VaultSourceKind;

    for dropbox in [false, true] {
        let (mut fixture, http, connection) = if dropbox {
            dropbox_online_fixture()
        } else {
            online_fixture()
        };
        let path = if dropbox {
            "/synthetic.kdbx"
        } else {
            "/dav/synthetic.kdbx"
        };
        let folder = if dropbox { "/nested" } else { "/dav/nested/" };
        let file_id = dropbox.then_some("id:synthetic-file");
        assert!(
            fixture
                .core
                .open_remote_entry(&connection, path, file_id, 101)
                == Err(RemoteError::NotFound),
            "a selection without a current browse must not start an open"
        );
        if dropbox {
            http.push(Ok(dropbox_list(serde_json::json!([
                {".tag":"folder","name":"nested","path_display":"/nested","id":"id:folder"},
                {".tag":"file","name":"synthetic.kdbx","path_display":"/synthetic.kdbx","id":"id:synthetic-file","rev":"synthetic-rev1"}
            ]), false)));
        } else {
            http.push(Ok(http_response(207, None, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/dav/nested/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/dav/synthetic.kdbx</d:href><d:propstat><d:prop><d:resourcetype/><d:getetag>"v1"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)));
        }
        let root = if dropbox { "" } else { "/" };
        let browse = fixture
            .core
            .browse_remote_folder(&connection, root)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, browse, 101);
        assert!(events.contains(&Event::RemoteBrowseChanged));
        let requests_before = http.requests().len();
        for (selected_connection, selected_path, selected_id) in [
            ("synthetic-other-connection", path, file_id),
            (connection.as_str(), "/synthetic-missing.kdbx", file_id),
            (connection.as_str(), path, Some("id:synthetic-other-file")),
            (
                connection.as_str(),
                folder,
                if dropbox { Some("id:folder") } else { None },
            ),
        ] {
            assert!(
                fixture.core.open_remote_entry(
                    selected_connection,
                    selected_path,
                    selected_id,
                    102
                ) == Err(RemoteError::NotFound),
                "mismatched connection, path, file identity or folder must not start an open"
            );
            assert!(fixture.core.access_view().target.is_none());
            assert_eq!(http.requests().len(), requests_before);
        }
        if dropbox {
            assert!(
                fixture.core.open_remote_entry(&connection, path, None, 102)
                    == Err(RemoteError::NotFound),
                "Dropbox selection must include the published stable file identity"
            );
        }
        let bytes = super::support::synthetic_vault();
        http.push(Ok(if dropbox {
            dropbox_download("synthetic-rev1", &bytes)
        } else {
            http_response(200, Some("\"v1\""), &bytes)
        }));
        let opened = fixture
            .core
            .open_remote_entry(&connection, path, file_id, 103)
            .expect("the exact published vault identity must start an open");
        http.drive(&fixture.core, &mut fixture.platform, opened, 103);
        let target = fixture.core.access_view().target.unwrap();
        assert_eq!(target.file_name.as_deref(), Some("synthetic.kdbx"));
        assert!(
            target.source_kind
                == if dropbox {
                    VaultSourceKind::Dropbox
                } else {
                    VaultSourceKind::WebDav
                }
        );
    }
}

#[test]
fn webdav_core_browse_uses_keychain_and_publishes_checked_entries() {
    use keeva_core::HttpMethod;
    use keeva_core::remote::RemoteEntryKind;
    let (mut fixture, http, connection) = online_fixture();
    http.push(Ok(http_response(207, None, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/dav/synthetic.kdbx</d:href><d:propstat><d:prop><d:resourcetype/><d:getetag>"v1"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)));
    let reply = fixture
        .core
        .browse_remote_folder(&connection, "/")
        .expect("valid remote browse must start");
    assert!(
        matches!(
            reply.effects.as_slice(),
            [Effect::KeychainGet {
                interactive: false,
                ..
            }]
        ),
        "browse must load a device credential first"
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 50);
    assert!(events.contains(&Event::RemoteBrowseChanged));
    let browse = fixture
        .core
        .remote_browse()
        .expect("checked browse must be published");
    assert_eq!(browse.entries.len(), 1);
    assert_eq!(browse.entries[0].kind, RemoteEntryKind::Vault);
    assert_eq!(browse.entries[0].path, "/dav/synthetic.kdbx");
    assert_eq!(http.count(HttpMethod::Propfind), 1);
    assert_eq!(
        http.requests()[0].header("depth"),
        Some("1"),
        "browse must request exactly one directory level"
    );
}

#[test]
fn webdav_core_online_password_unlock_caches_only_authenticated_ciphertext() {
    use keeva_core::remote::cache::RemoteCacheStore;
    use keeva_core::{AccessIntent, AccessPhase};
    let (mut fixture, http, connection) = online_fixture();
    let bytes = super::support::synthetic_vault();
    http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
    let selection = remote_selection(&connection);
    let reply = fixture
        .core
        .open_remote_vault(selection.clone(), 77)
        .expect("checked remote open must start");
    http.drive(&fixture.core, &mut fixture.platform, reply, 77);
    let id = fixture.core.access_view().target.unwrap().id;
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    assert!(
        cache.read_verified(&id, &selection.source).is_none(),
        "header inspection must not authenticate cache bytes"
    );
    let reply = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        91,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 91);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(http.count(keeva_core::HttpMethod::Get), 1);
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocked);
    assert!(
        fixture
            .core
            .workspace_start(91)
            .unwrap()
            .write_restriction
            .is_none(),
        "strong ETag enables authenticated safe save"
    );
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    let cached = cache
        .read_verified(&id, &selection.source)
        .expect("authenticated online unlock must cache ciphertext");
    assert_eq!(&*cached.bytes, &bytes);
    assert_eq!(cached.updated_at_ms, 91);
}

#[test]
fn webdav_core_missing_or_weak_etag_unlocks_read_only() {
    use keeva_core::AccessIntent;
    for etag in [None, Some("W/\"v1\""), Some("w/v1")] {
        let (mut fixture, http, connection) = online_fixture();
        let bytes = super::support::synthetic_vault();
        http.push(Ok(http_response(200, etag, &bytes)));
        let reply = fixture
            .core
            .open_remote_vault(remote_selection(&connection), 100)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, reply, 100);
        let id = fixture.core.access_view().target.unwrap().id;
        let reply = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            101,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, reply, 101);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(http.count(keeva_core::HttpMethod::Get), 1);
        assert_eq!(
            fixture.core.workspace_start(101).unwrap().write_restriction,
            Some(keeva_core::workspace::WriteRestriction::SafePublicationUnavailable),
            "missing or weak ETag must report SafePublicationUnavailable"
        );
    }
}

#[test]
fn webdav_unquoted_strong_etag_supports_conditional_get_and_safe_save() {
    use keeva_core::{AccessIntent, HttpMethod, save};

    let v1 = "vFB2XpS-Rb6gyRaG-w9Fjw";
    let v2 = "hvGFJEyj-7WVtkaOACdLiw";
    let (mut fixture, http, connection) = online_fixture();
    let original = super::support::synthetic_vault();
    http.push(Ok(http_response(200, Some(v1), &original)));
    let reply = fixture
        .core
        .open_remote_vault(remote_selection(&connection), 100)
        .unwrap();
    http.drive(&fixture.core, &mut fixture.platform, reply, 100);
    let id = fixture.core.access_view().target.unwrap().id;
    let reply = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        101,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 101);
    assert!(events.contains(&Event::Unlocked));
    assert!(
        fixture
            .core
            .workspace_start(101)
            .unwrap()
            .write_restriction
            .is_none()
    );

    // Restart and confirm conditional GET echoes verbatim unquoted ETag.
    fixture.run(fixture.core.shutdown());
    fixture.core = Core::with_config(fixture.config.clone());
    http.push(Ok(http_response(304, Some(v1), b"")));
    let started = fixture.core.start(fixture.dir.path().to_owned());
    http.drive(&fixture.core, &mut fixture.platform, started, 110);
    let req = http.last_request().unwrap();
    assert_eq!(req.method, HttpMethod::Get);
    assert_eq!(req.header("If-None-Match"), Some(v1));
    let unlock = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        111,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 111);
    assert!(events.contains(&Event::Unlocked));
    let start = fixture.core.workspace_start(111).unwrap();
    assert!(start.write_restriction.is_none());

    // Edit and save: PUT must echo verbatim unquoted If-Match, never quoted.
    let revision = remote_edit(&fixture.core, &start.session);
    http.push(Ok(http_response(200, Some(v1), &original)));
    let save_reply = fixture
        .core
        .request_draft_save(&start.session, &revision)
        .unwrap();
    let get = next_http(&mut fixture, save_reply);
    let after_get = http.run_task(&fixture.core, get, 112).unwrap();
    let put = next_http(&mut fixture, after_get);
    assert!(put.mutating);
    http.push(Ok(http_response(204, None, b"")));
    let after_put = http.run_task(&fixture.core, put, 113).unwrap();
    let put_req = http.last_request().unwrap();
    assert_eq!(put_req.method, HttpMethod::Put);
    assert_eq!(put_req.header("If-Match"), Some(v1));
    let candidate = put_req.body;
    http.push(Ok(http_response(200, Some(v2), &candidate)));
    let events = http.drive(&fixture.core, &mut fixture.platform, after_put, 114);
    assert!(
        events
            .iter()
            .any(|event| matches!(event, Event::Save(save::Event::Saved { .. })))
    );
    assert!(
        fixture
            .core
            .workspace_start(114)
            .unwrap()
            .write_restriction
            .is_none()
    );

    // Stale unquoted If-Match returning 412 surfaces conflict cleanly.
    let revision2 = {
        use keeva_core::{draft, workspace::Scope};
        let row = super::support::entries(&fixture.core, &start.session, &Scope::All)
            .unwrap()
            .remove(0);
        let draft = fixture
            .core
            .begin_draft(&start.session, draft::Target::Existing(row.id))
            .unwrap();
        fixture
            .core
            .update_draft(
                &start.session,
                &draft.revision,
                1,
                draft::Change::SetValue {
                    field: keepass::db::fields::TITLE.into(),
                    value: Zeroizing::new("Synthetic conflict title".into()),
                    edit_group: None,
                },
            )
            .unwrap()
            .revision
    };
    http.push(Ok(http_response(200, Some(v2), &candidate)));
    let save2 = fixture
        .core
        .request_draft_save(&start.session, &revision2)
        .unwrap();
    let get2 = next_http(&mut fixture, save2);
    let after_get2 = http.run_task(&fixture.core, get2, 115).unwrap();
    let put2 = next_http(&mut fixture, after_get2);
    http.push(Ok(http_response(412, None, b"")));
    let after_put2 = http.run_task(&fixture.core, put2, 116).unwrap();
    let put2_req = http.last_request().unwrap();
    assert_eq!(put2_req.header("If-Match"), Some(v2));
    assert!(after_put2.events.iter().any(|event| matches!(
        event,
        Event::Save(save::Event::Failed(save::Error::ExternalModification))
    )));
}

fn next_http(fixture: &mut Fixture, mut reply: keeva_core::Reply) -> keeva_core::HttpTaskSpec {
    loop {
        if !reply.effects.is_empty() {
            let effect = reply.effects.remove(0);
            let outcome = super::support::run_effect(&fixture.core, &mut fixture.platform, effect)
                .0
                .unwrap();
            let next = fixture.core.report(outcome, 200);
            reply.effects.extend(next.effects);
            reply.http_tasks.extend(next.http_tasks);
            continue;
        }
        return reply.http_tasks.remove(0);
    }
}

fn remote_unlocked() -> (Fixture, super::support::FakeHttp, String, Vec<u8>) {
    use keeva_core::AccessIntent;
    let (mut fixture, http, connection) = online_fixture();
    let bytes = super::support::synthetic_vault();
    http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
    let reply = fixture
        .core
        .open_remote_vault(remote_selection(&connection), 200)
        .unwrap();
    http.drive(&fixture.core, &mut fixture.platform, reply, 200);
    let id = fixture.core.access_view().target.unwrap().id;
    let reply = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        201,
    );
    http.drive(&fixture.core, &mut fixture.platform, reply, 201);
    let session = fixture.core.workspace_start(201).unwrap().session;
    (fixture, http, session, bytes)
}

fn corrupt_cached_ciphertext_same_length(fixture: &Fixture) {
    let ciphertext = std::fs::read_dir(fixture.dir.path().join("remote-cache"))
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .find(|path| {
            path.extension()
                .is_some_and(|extension| extension == "kdbx")
        })
        .expect("authenticated remote fixture must have a ciphertext cache");
    let mut bytes = std::fs::read(&ciphertext).unwrap();
    let middle = bytes.len() / 2;
    bytes[middle] ^= 0x80;
    std::fs::write(ciphertext, bytes).unwrap();
}

#[test]
fn webdav_conditional_get_304_reuses_verified_cache_and_falls_back_on_corruption() {
    use keeva_core::remote::cache::RemoteCacheStore;
    use keeva_core::{AccessIntent, HttpMethod};

    let (mut fixture, http, _, original) = remote_unlocked();
    let id = fixture.core.access_view().target.unwrap().id;
    let source = remote_selection(&fixture.core.list_connections()[0].id).source;
    let not_modified = || {
        let mut response = http_response(304, Some("\"v1\""), b"");
        response.headers.push(keeva_core::HttpHeader {
            name: "Content-Length".into(),
            value: Zeroizing::new(original.len().to_string()),
        });
        response
    };

    fixture.run(fixture.core.shutdown());
    fixture.core = Core::with_config(fixture.config.clone());
    http.push(Ok(not_modified()));
    let started = fixture.core.start(fixture.dir.path().to_owned());
    http.drive(&fixture.core, &mut fixture.platform, started, 300);
    let request = http.last_request().unwrap();
    assert_eq!(request.method, HttpMethod::Get);
    assert_eq!(request.header("If-None-Match"), Some("\"v1\""));
    assert_eq!(http.count(HttpMethod::Get), 2);
    let unlock = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        301,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 301);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(http.count(HttpMethod::Get), 2);
    let start = fixture.core.workspace_start(1).unwrap();
    assert!(
        start.write_restriction.is_none(),
        "304 reuse is online, not offline recovery"
    );

    // Cache validation never replaces the authenticated original read used by saves.
    let revision = remote_edit(&fixture.core, &start.session);
    let save = fixture
        .core
        .request_draft_save(&start.session, &revision)
        .unwrap();
    let get = next_http(&mut fixture, save);
    http.push(Ok(http_response(200, Some("\"v1\""), &original)));
    let after_get = http.run_task(&fixture.core, get, 302).unwrap();
    let request = http.last_request().unwrap();
    assert_eq!(request.method, HttpMethod::Get);
    assert_eq!(request.header("If-None-Match"), None);
    let put = next_http(&mut fixture, after_get);
    assert!(put.mutating);
    http.push(Ok(http_response(412, None, b"")));
    let _ = http.run_task(&fixture.core, put, 303).unwrap();
    let request = http.last_request().unwrap();
    assert_eq!(request.method, HttpMethod::Put);
    assert_eq!(request.header("If-Match"), Some("\"v1\""));

    fixture.run(fixture.core.shutdown());
    corrupt_cached_ciphertext_same_length(&fixture);
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    assert!(cache.cached_version_meta(&id, &source).is_some());
    assert!(cache.read_verified(&id, &source).is_none());
    fixture.core = Core::with_config(fixture.config.clone());
    let before = http.requests().len();
    http.push(Ok(not_modified()));
    http.push(Ok(http_response(200, Some("\"v1\""), &original)));
    let started = fixture.core.start(fixture.dir.path().to_owned());
    http.drive(&fixture.core, &mut fixture.platform, started, 310);
    let requests = http.requests();
    let reads = &requests[before..];
    assert_eq!(
        reads.len(),
        2,
        "unverifiable cache requires exactly one full GET fallback"
    );
    assert_eq!(reads[0].header("If-None-Match"), Some("\"v1\""));
    assert_eq!(reads[1].method, HttpMethod::Get);
    assert_eq!(reads[1].header("If-None-Match"), None);
    let unlock = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        311,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 311);
    assert!(events.contains(&Event::Unlocked));
    assert!(
        fixture
            .core
            .workspace_start(1)
            .unwrap()
            .write_restriction
            .is_none()
    );
    let cached = RemoteCacheStore::load(fixture.dir.path().to_owned())
        .read_verified(&id, &source)
        .expect("fallback unlock must replace the corrupt cache with verified ciphertext");
    assert_eq!(cached.bytes.as_slice(), original.as_slice());
}

fn remote_edit(core: &Core, session: &str) -> keeva_core::draft::Revision {
    use keeva_core::{draft, workspace::Scope};
    let row = super::support::entries(core, session, &Scope::All)
        .unwrap()
        .remove(0);
    let draft = core
        .begin_draft(session, draft::Target::Existing(row.id))
        .unwrap();
    core.update_draft(
        session,
        &draft.revision,
        1,
        draft::Change::SetValue {
            field: keepass::db::fields::TITLE.into(),
            value: Zeroizing::new("Synthetic changed title".into()),
            edit_group: None,
        },
    )
    .unwrap()
    .revision
}

fn remote_put(
    fixture: &mut Fixture,
    http: &super::support::FakeHttp,
    session: &str,
    revision: &keeva_core::draft::Revision,
    original: &[u8],
) -> keeva_core::HttpTaskSpec {
    http.push(Ok(http_response(200, Some("\"v1\""), original)));
    let reply = fixture
        .core
        .request_draft_save(session, revision)
        .expect("authenticated WebDAV save must start original GET");
    let get = next_http(fixture, reply);
    let reply = http.run_task(&fixture.core, get, 202).unwrap();
    next_http(fixture, reply)
}

#[test]
fn webdav_core_cycle2_conditional_save_conflict_and_uncertain_readback_keep_contracts() {
    use keeva_core::http::{HttpError, HttpMethod, HttpWireFailure};
    use keeva_core::{remote::cache::RemoteCacheStore, save};
    for outcome_kind in [
        "success",
        "conflict",
        "uncertain-candidate",
        "uncertain-original",
        "uncertain-other",
    ] {
        let (mut fixture, http, session, original) = remote_unlocked();
        let revision = remote_edit(&fixture.core, &session);
        let put = remote_put(&mut fixture, &http, &session, &revision, &original);
        assert!(put.mutating);
        if outcome_kind == "conflict" {
            http.push(Ok(http_response(412, None, b"")));
        } else if outcome_kind == "success" {
            http.push(Ok(http_response(204, None, b"")));
        } else {
            http.push(Err(HttpWireFailure::AfterSend {
                kind: HttpError::Timeout,
                detail: None,
            }));
        }
        let after_put = http
            .run_task(&fixture.core, put, 203)
            .expect("PUT must be claimable");
        let put_request = http.last_request().expect("PUT request must be recorded");
        assert_eq!(put_request.method, HttpMethod::Put);
        assert_eq!(
            put_request.header("if-match"),
            Some("\"v1\""),
            "PUT must use authenticated original strong ETag"
        );
        let candidate = put_request.body;
        if outcome_kind != "conflict" {
            let published = match outcome_kind {
                "uncertain-original" => original.as_slice(),
                "uncertain-other" => b"invalid-synthetic-ciphertext",
                _ => candidate.as_slice(),
            };
            http.push(Ok(http_response(200, Some("\"v2\""), published)));
        }
        let events = http.drive(&fixture.core, &mut fixture.platform, after_put, 203);
        let saved = events
            .iter()
            .any(|event| matches!(event, Event::Save(save::Event::Saved { .. })));
        let should_save = matches!(outcome_kind, "success" | "uncertain-candidate");
        assert_eq!(
            saved, should_save,
            "only authenticated intended remote ciphertext confirms a save"
        );
        assert_eq!(
            http.count(HttpMethod::Put),
            1,
            "uncertain PUT must never be retransmitted"
        );
        if should_save {
            assert!(
                fixture.core.resume_draft(&session).unwrap().is_none(),
                "confirmed save must complete draft"
            );
            let target = fixture.core.access_view().target.unwrap();
            let source = remote_selection(&fixture.core.list_connections()[0].id).source;
            let cached = RemoteCacheStore::load(fixture.dir.path().to_owned())
                .read_verified(&target.id, &source)
                .unwrap();
            assert_eq!(cached.remote_version.unwrap().0, "\"v2\"");
            assert_eq!(&*cached.bytes, &*candidate);
            let catalog: serde_json::Value = serde_json::from_slice(
                &std::fs::read(fixture.dir.path().join("access-v2.json")).unwrap(),
            )
            .unwrap();
            let persisted = catalog["vaults"]
                .as_array()
                .unwrap()
                .iter()
                .find(|record| record["id"] == target.id)
                .unwrap();
            assert_eq!(persisted["remote_version"], "\"v2\"");
        } else {
            assert!(
                fixture.core.resume_draft(&session).unwrap().is_some(),
                "conflict or failed readback must retain draft"
            );
            if outcome_kind == "conflict" {
                assert!(
                    events.contains(&Event::Save(save::Event::Failed(
                        save::Error::ExternalModification
                    ))),
                    "412 must report version conflict"
                );
            }
        }
    }
}

#[test]
fn webdav_core_cycle2_local_key_unlock_and_network_recovery_use_valid_cache_only() {
    use keepass::{Database, DatabaseKey, config::KdfConfig};
    use keeva_core::http::{HttpError, HttpWireFailure};
    use keeva_core::{AccessActionKind, AccessIntent, UnavailableReason};
    let (mut fixture, http, connection) = online_fixture();
    let key = [7u8; 32];
    fixture.platform.add_file("/syn/online.key", &key, false);
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut bytes = Vec::new();
    database
        .save(
            &mut bytes,
            DatabaseKey::new()
                .with_password(super::support::PASSWORD)
                .with_keyfile(&mut &key[..])
                .unwrap(),
        )
        .unwrap();
    http.push(Ok(http_response(200, Some("\"key-v1\""), &bytes)));
    let reply = fixture
        .core
        .open_remote_vault(remote_selection(&connection), 210)
        .unwrap();
    http.drive(&fixture.core, &mut fixture.platform, reply, 210);
    let id = fixture.core.access_view().target.unwrap().id;
    fixture.platform.set_next_open(Some("/syn/online.key"));
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::ChooseKeyFile(id.clone()), 210),
    );
    let reply = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        211,
    );
    assert!(
        reply.http_tasks.is_empty(),
        "same-epoch key-file unlock must reuse inspected ciphertext without another GET"
    );
    assert!(
        matches!(reply.effects.as_slice(), [Effect::ReadFile { .. }]),
        "remote unlock must read the key with local file capability"
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 211);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(http.count(keeva_core::HttpMethod::Get), 1);
    for (label, failure) in [
        ("401", Ok(http_response(401, None, b""))),
        ("403", Ok(http_response(403, None, b""))),
        (
            "network",
            Err(HttpWireFailure::BeforeSend {
                kind: HttpError::Network,
                detail: None,
            }),
        ),
        (
            "tls",
            Err(HttpWireFailure::BeforeSend {
                kind: HttpError::Tls,
                detail: None,
            }),
        ),
    ] {
        fixture.run(fixture.core.lock());
        let reply = fixture
            .core
            .open_remote_vault(remote_selection(&connection), 212)
            .unwrap();
        http.push(failure);
        http.drive(&fixture.core, &mut fixture.platform, reply, 212);
        let view = fixture.core.access_view();
        let expected = match label {
            "401" | "403" => UnavailableReason::AuthExpired,
            "tls" => UnavailableReason::Unreadable,
            _ => UnavailableReason::NetworkUnavailable,
        };
        assert_eq!(view.target.unwrap().unavailable_reason, Some(expected));
        let offline = view
            .actions
            .iter()
            .any(|action| action.kind == AccessActionKind::OpenOfflineCache && action.enabled);
        assert_eq!(
            offline,
            expected != UnavailableReason::Unreadable,
            "TLS failure must not downgrade into offline recovery"
        );
    }
    let (mut no_cache, no_cache_http, connection) = online_fixture();
    no_cache_http.push(Ok(http_response(
        200,
        Some("\"v1\""),
        &super::support::synthetic_vault(),
    )));
    let reply = no_cache
        .core
        .open_remote_vault(remote_selection(&connection), 220)
        .unwrap();
    no_cache_http.drive(&no_cache.core, &mut no_cache.platform, reply, 220);
    no_cache_http.push_before_send(HttpError::Network);
    let reply = no_cache
        .core
        .open_remote_vault(remote_selection(&connection), 221)
        .unwrap();
    no_cache_http.drive(&no_cache.core, &mut no_cache.platform, reply, 221);
    assert!(
        !no_cache
            .core
            .access_view()
            .actions
            .iter()
            .any(|action| action.kind == AccessActionKind::OpenOfflineCache && action.enabled),
        "header-only read cannot authorize offline cache recovery"
    );
}

#[test]
fn webdav_core_cycle2_unstarted_receipt_keeps_owner_and_epoch_revokes_late_reads() {
    use keeva_core::HttpMethod;
    use std::sync::Mutex;
    let (mut fixture, http, connection) = online_fixture();
    let reply = fixture
        .core
        .open_remote_vault(remote_selection(&connection), 230)
        .unwrap();
    let task = next_http(&mut fixture, reply);
    assert!(!task.mutating);
    let unknown = fixture.core.run_http_task(task.token + 100, &http, 230);
    assert!(
        unknown.events.is_empty() && unknown.effects.is_empty() && unknown.http_tasks.is_empty(),
        "unknown HTTP task token must not invoke transport or publish state"
    );
    assert!(
        http.requests().is_empty(),
        "unknown HTTP task token must not execute transport"
    );
    http.push(Ok(http_response(
        200,
        Some("\"v1\""),
        &super::support::synthetic_vault(),
    )));
    let reply = http.run_task(&fixture.core, task, 231).unwrap();
    assert_eq!(http.last_request().unwrap().method, HttpMethod::Get);
    http.drive(&fixture.core, &mut fixture.platform, reply, 231);
    assert!(
        fixture.core.access_view().target.is_some(),
        "real live task must inspect the remote vault"
    );
    for revoke in ["lock", "switch", "shutdown"] {
        for in_flight in [false, true] {
            let (mut fixture, http, connection) = online_fixture();
            fixture
                .platform
                .add_file("/syn/b.kdbx", &super::support::synthetic_vault(), true);
            let local_id = fixture.open("/syn/b.kdbx");
            let a_id = fixture.open("/syn/a.kdbx");
            let reply = fixture
                .core
                .open_remote_vault(remote_selection(&connection), 232)
                .unwrap();
            let task = next_http(&mut fixture, reply);
            if in_flight {
                let revoke_reply = Mutex::new(None);
                let transport = http.hook(|_| {
                    let reply = match revoke {
                        "lock" => fixture.core.lock(),
                        "switch" => fixture.core.submit_access_at(
                            keeva_core::AccessIntent::SelectRecent(local_id.clone()),
                            233,
                        ),
                        _ => fixture.core.shutdown(),
                    };
                    *revoke_reply.lock().unwrap() = Some(reply);
                    Ok(super::support::FakeHttp::into_wire(http_response(
                        200,
                        Some("\"v1\""),
                        &super::support::synthetic_vault(),
                    )))
                });
                let late = fixture.core.run_http_task(task.token, &transport, 233);
                fixture.run(revoke_reply.into_inner().unwrap().unwrap());
                assert!(
                    late.effects.is_empty() && late.http_tasks.is_empty() && late.events.is_empty(),
                    "revoked remote receipt cannot publish old source state"
                );
            } else {
                match revoke {
                    "lock" => {
                        fixture.run(fixture.core.lock());
                    }
                    "switch" => {
                        fixture.run(fixture.core.submit_access_at(
                            keeva_core::AccessIntent::SelectRecent(local_id.clone()),
                            233,
                        ));
                    }
                    _ => {
                        fixture.run(fixture.core.shutdown());
                    }
                }
                let late = fixture.core.run_http_task(task.token, &http, 233);
                assert!(
                    late.effects.is_empty() && late.http_tasks.is_empty() && late.events.is_empty(),
                    "revoked unstarted remote task cannot publish old source state"
                );
                assert!(
                    http.requests().is_empty(),
                    "revoked unstarted remote task must not reach transport"
                );
            }
            let expected_target = match revoke {
                "switch" => Some(local_id),
                "lock" => Some(a_id),
                _ => None,
            };
            assert_eq!(
                fixture.core.access_view().target.map(|t| t.id),
                expected_target
            );
        }
    }
}

#[test]
fn webdav_core_contract_credentials_save_reads_local_key_before_remote_original() {
    use keeva_core::save;
    let (mut fixture, http, session, original) = remote_unlocked();
    let key = [9u8; 32];
    fixture
        .platform
        .add_file("/syn/replacement.key", &key, false);
    fixture.platform.set_next_open(Some("/syn/replacement.key"));
    let pick = fixture.core.pick_credential_key_file(&session).unwrap();
    let reference = fixture
        .run(pick)
        .0
        .into_iter()
        .find_map(|event| match event {
            Event::Save(save::Event::CredentialKeyFilePicked(key)) => Some(key.reference),
            _ => None,
        })
        .unwrap();
    let request = fixture
        .core
        .request_credentials_save(
            &session,
            save::CredentialChange {
                current_password: Zeroizing::new(super::support::PASSWORD.into()),
                new_password: Zeroizing::new("synthetic-replacement-password".into()),
                confirmation: Zeroizing::new("synthetic-replacement-password".into()),
                key_file: save::CredentialKeyFileChange::Replace { reference },
            },
        )
        .unwrap();
    assert!(
        matches!(request.reply.effects.as_slice(), [Effect::ReadFile { .. }]),
        "credential save must validate the local key before remote original read"
    );
    let mut effects = request.reply.effects;
    let outcome =
        super::support::run_effect(&fixture.core, &mut fixture.platform, effects.remove(0))
            .0
            .unwrap();
    let reply = fixture.core.report(outcome, 300);
    let get = next_http(&mut fixture, reply);
    http.push(Ok(http_response(200, Some("\"v1\""), &original)));
    let reply = http.run_task(&fixture.core, get, 301).unwrap();
    let put = next_http(&mut fixture, reply);
    assert!(put.mutating);
    http.push(Ok(http_response(204, None, b"")));
    let after_put = http.run_task(&fixture.core, put, 302).unwrap();
    let candidate = http.last_request().unwrap().body;
    assert_ne!(
        candidate.as_slice(),
        key.as_slice(),
        "HTTP must receive encrypted vault, not key-file bytes"
    );
    http.push(Ok(http_response(
        200,
        Some("\"credentials-v2\""),
        &candidate,
    )));
    let events = http.drive(&fixture.core, &mut fixture.platform, after_put, 302);
    assert!(events.contains(&Event::Save(save::Event::CredentialsSaved {
        reference: request.reference
    })));
    assert_eq!(
        fixture
            .core
            .access_view()
            .target
            .unwrap()
            .key_file_name
            .as_deref(),
        Some("replacement.key")
    );
}

#[test]
fn webdav_core_contract_original_version_or_ciphertext_change_never_sends_put() {
    use keeva_core::HttpMethod;
    use keeva_core::save;
    for changed_version in [false, true] {
        let (mut fixture, http, session, original) = remote_unlocked();
        let revision = remote_edit(&fixture.core, &session);
        let bytes = if changed_version {
            original
        } else {
            super::support::synthetic_vault()
        };
        let etag = if changed_version { "\"v2\"" } else { "\"v1\"" };
        http.push(Ok(http_response(200, Some(etag), &bytes)));
        let reply = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, reply, 310);
        assert!(
            events.contains(&Event::Save(save::Event::Failed(
                save::Error::ExternalModification
            ))),
            "version and authenticated ciphertext both belong to the original save contract"
        );
        assert_eq!(
            http.count(HttpMethod::Put),
            0,
            "prewrite conflict must never emit a PUT"
        );
        assert!(fixture.core.resume_draft(&session).unwrap().is_some());
    }
}

#[test]
fn webdav_core_contract_uncertain_failed_readback_retries_get_without_put() {
    use keeva_core::http::{HttpError, HttpMethod, HttpWireFailure};
    use keeva_core::save;
    let (mut fixture, http, session, original) = remote_unlocked();
    let revision = remote_edit(&fixture.core, &session);
    let put = remote_put(&mut fixture, &http, &session, &revision, &original);
    assert!(put.mutating);
    http.push(Err(HttpWireFailure::AfterSend {
        kind: HttpError::OutcomeUncertain,
        detail: None,
    }));
    let after_put = http.run_task(&fixture.core, put, 320).unwrap();
    let candidate = http.last_request().unwrap().body;
    http.push_before_send(HttpError::Network);
    let events = http.drive(&fixture.core, &mut fixture.platform, after_put, 320);
    assert!(events.contains(&Event::Save(save::Event::Failed(
        save::Error::ReadbackUnavailable
    ))));
    assert!(
        fixture.core.resume_draft(&session).unwrap().is_some(),
        "failed uncertain readback must retain draft"
    );
    let retry = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    http.push(Ok(http_response(200, Some("\"v2\""), &candidate)));
    let events = http.drive(&fixture.core, &mut fixture.platform, retry, 321);
    assert!(
        events
            .iter()
            .any(|event| matches!(event, Event::Save(save::Event::Saved { .. })))
    );
    assert_eq!(
        http.count(HttpMethod::Put),
        1,
        "retry must inspect remote state, not retransmit uncertain candidate"
    );
    assert!(fixture.core.resume_draft(&session).unwrap().is_none());
}

#[test]
fn webdav_core_contract_remote_save_receipts_revoke_at_each_write_stage() {
    use keeva_core::{AccessIntent, remote::cache::RemoteCacheStore};
    use std::sync::Mutex;
    for stage in [
        "queued-put",
        "started-put",
        "queued-readback",
        "started-readback",
    ] {
        for revoke in ["lock", "lock-then-switch", "shutdown"] {
            let (mut fixture, http, session, original) = remote_unlocked();
            let target_id = fixture.core.access_view().target.unwrap().id;
            let source = remote_selection(&fixture.core.list_connections()[0].id).source;
            let revision = remote_edit(&fixture.core, &session);
            let put = remote_put(&mut fixture, &http, &session, &revision, &original);
            let put_token = put.token;
            let revoke_now = |fixture: &mut Fixture| match revoke {
                "lock" => {
                    fixture.run(fixture.core.lock());
                }
                "lock-then-switch" => {
                    fixture.run(fixture.core.lock());
                    fixture.platform.set_next_open(Some("/syn/a.kdbx"));
                    fixture.run(fixture.core.submit_access_at(AccessIntent::OpenFile, 331));
                }
                _ => {
                    fixture.run(fixture.core.shutdown());
                }
            };
            let run_inflight_revoke =
                |fixture: &mut Fixture, task_token: u64, response: keeva_core::HttpResponse| {
                    let platform = Mutex::new(&mut fixture.platform);
                    let transport = http.hook(|_| {
                        let mut plat = platform.lock().unwrap();
                        let revoke_reply = match revoke {
                            "lock" => fixture.core.lock(),
                            "lock-then-switch" => {
                                let lock = fixture.core.lock();
                                super::support::drive(&fixture.core, &mut plat, lock, 331);
                                plat.set_next_open(Some("/syn/a.kdbx"));
                                fixture.core.submit_access_at(AccessIntent::OpenFile, 331)
                            }
                            _ => fixture.core.shutdown(),
                        };
                        super::support::drive(&fixture.core, &mut plat, revoke_reply, 331);
                        Ok(super::support::FakeHttp::into_wire(response.clone()))
                    });
                    let late = fixture.core.run_http_task(task_token, &transport, 331);
                    assert!(
                        late.events.is_empty()
                            && late.effects.is_empty()
                            && late.http_tasks.is_empty(),
                        "late save receipt must not publish an old session"
                    );
                    assert!(!fixture.core.claim_effect(put_token));
                };
            match stage {
                "queued-put" => {
                    let before = http.requests().len();
                    revoke_now(&mut fixture);
                    assert!(
                        !fixture.core.claim_effect(put_token),
                        "revoked write cannot be claimed again"
                    );
                    let reply = fixture.core.run_http_task(put_token, &http, 331);
                    assert!(
                        reply.events.is_empty()
                            && reply.effects.is_empty()
                            && reply.http_tasks.is_empty()
                    );
                    assert_eq!(
                        http.requests().len(),
                        before,
                        "revoked queued HTTP must not execute"
                    );
                }
                "started-put" => {
                    assert!(fixture.core.claim_effect(put_token));
                    assert!(!fixture.core.claim_effect(put_token));
                    run_inflight_revoke(&mut fixture, put_token, http_response(204, None, b""));
                }
                "queued-readback" => {
                    http.push(Ok(http_response(204, None, b"")));
                    let reply = http.run_task(&fixture.core, put, 330).unwrap();
                    let get = next_http(&mut fixture, reply);
                    let before = http.requests().len();
                    revoke_now(&mut fixture);
                    assert!(!fixture.core.claim_effect(put_token));
                    let reply = fixture.core.run_http_task(get.token, &http, 331);
                    assert!(
                        reply.events.is_empty()
                            && reply.effects.is_empty()
                            && reply.http_tasks.is_empty()
                    );
                    assert_eq!(
                        http.requests().len(),
                        before,
                        "revoked queued readback must not execute"
                    );
                }
                _ => {
                    http.push(Ok(http_response(204, None, b"")));
                    let reply = http.run_task(&fixture.core, put, 330).unwrap();
                    let candidate = http.last_request().unwrap().body;
                    let get = next_http(&mut fixture, reply);
                    run_inflight_revoke(
                        &mut fixture,
                        get.token,
                        http_response(200, Some("\"v2\""), &candidate),
                    );
                }
            }
            let cache = RemoteCacheStore::load(fixture.dir.path().to_owned())
                .read_verified(&target_id, &source)
                .unwrap();
            assert_eq!(
                &*cache.bytes, &original,
                "late save result cannot replace authenticated original cache"
            );
            assert_eq!(cache.remote_version.unwrap().0, "\"v1\"");
        }
    }
}

#[test]
fn webdav_core_contract_restart_reopens_online_through_device_credential_and_get() {
    use keeva_core::HttpMethod;
    use keeva_core::{AccessIntent, AccessIssueKind, AccessPhase};
    let (mut fixture, http, _, original) = remote_unlocked();
    let old_id = fixture.core.access_view().target.unwrap().id;
    fixture.run(fixture.core.shutdown());
    fixture.core = Core::new();
    http.push(Ok(http_response(200, Some("\"v2\""), &original)));
    let reply = fixture.core.start(fixture.dir.path().to_owned());
    assert!(
        reply.effects.iter().any(|effect| matches!(
            effect,
            Effect::KeychainGet {
                interactive: false,
                ..
            }
        )),
        "recent startup must use the same remote credential read seam"
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 340);
    let view = fixture.core.access_view();
    assert_eq!(view.phase, AccessPhase::Locked);
    assert_eq!(view.target.unwrap().id, old_id);
    assert!(
        !events
            .iter()
            .any(|event| matches!(event, Event::ConnectionFailed(_)))
    );
    assert!(
        view.issue
            .is_none_or(|issue| issue.kind != AccessIssueKind::DifferentFile),
        "new remote version must not become a different file identity"
    );
    let reply = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: old_id,
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        341,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 341);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(http.count(HttpMethod::Get), 2);
    assert_eq!(
        http.count(HttpMethod::Put),
        0,
        "online reopen must never write to the source"
    );
}

fn dropbox_fixture() -> Fixture {
    let mut fixture = Fixture::new();
    fixture.restart();
    let reply = fixture
        .core
        .set_custom_dropbox_app_key(Some("synthetic-client-id"))
        .unwrap();
    fixture.run(reply);
    fixture
}

fn restart_auth_expired_target(
    fixture: &mut Fixture,
    http: &super::support::FakeHttp,
    dropbox: bool,
) {
    fixture.core = Core::with_config(fixture.config.clone());
    http.push(Ok(http_response(401, None, b"")));
    if dropbox {
        http.push(Ok(http_response(
            400,
            None,
            br#"{"error":"invalid_grant"}"#,
        )));
    }
    let start = fixture.core.start(fixture.dir.path().into());
    http.drive(&fixture.core, &mut fixture.platform, start, 100);
    let view = fixture.core.access_view();
    assert_eq!(view.phase, keeva_core::AccessPhase::Locked);
    assert_eq!(
        view.target.unwrap().unavailable_reason,
        Some(keeva_core::UnavailableReason::AuthExpired)
    );
}

fn dropbox_authorization(fixture: &Fixture) -> (keeva_platform::Token, url::Url) {
    let reply = fixture.core.begin_dropbox_auth().unwrap();
    assert!(reply.events.is_empty());
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token,
            auth_url,
            callback_scheme,
        },
    ] = reply.effects.as_slice()
    else {
        panic!("Dropbox authorization must schedule wake timer before OpenWebAuth");
    };
    assert_eq!(callback_scheme, "keeva");
    let url = url::Url::parse(auth_url).unwrap();
    assert_eq!(
        url.origin().ascii_serialization(),
        "https://www.dropbox.com"
    );
    assert_eq!(url.path(), "/oauth2/authorize");
    let fields: std::collections::HashMap<_, _> = url.query_pairs().collect();
    assert_eq!(fields.get("client_id").unwrap(), "synthetic-client-id");
    assert_eq!(fields.get("response_type").unwrap(), "code");
    assert_eq!(fields.get("redirect_uri").unwrap(), "keeva://auth/dropbox");
    assert_eq!(fields.get("code_challenge_method").unwrap(), "S256");
    assert_eq!(fields.get("token_access_type").unwrap(), "offline");
    assert!(
        !fields.contains_key("code_verifier"),
        "private PKCE material must remain in Rust"
    );
    assert!(fixture.core.list_connections().is_empty());
    (*token, url)
}

fn dropbox_callback(url: &url::Url) -> String {
    let state = url.query_pairs().find(|(key, _)| key == "state").unwrap().1;
    let mut callback = url::Url::parse("keeva://auth/dropbox").unwrap();
    callback
        .query_pairs_mut()
        .append_pair("state", &state)
        .append_pair("code", "synthetic-code");
    callback.into()
}

#[test]
fn dropbox_core_cycle1_authorization_is_bound_and_publishes_only_durable_credentials() {
    use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
    use keeva_core::HttpMethod;
    use keeva_platform::WebAuthError;
    use sha2::{Digest as _, Sha256};
    use std::sync::Mutex;

    let fixture = Fixture::new();
    assert!(fixture.core.begin_dropbox_auth() == Err(RemoteError::DropboxNotConfigured));
    for scenario in [
        "success",
        "wrong-state",
        "wrong-host",
        "wrong-path",
        "wrong-scheme",
        "duplicate-code",
        "duplicate-state",
        "cancel",
        "late-callback",
        "late-exchange",
        "late-store",
        "store-fails",
        "catalog-fails",
        "oversized",
    ] {
        let mut fixture = dropbox_fixture();
        let (token, authorize) = dropbox_authorization(&fixture);
        let mut callback = dropbox_callback(&authorize);
        match scenario {
            "wrong-state" => {
                callback = "keeva://auth/dropbox?state=wrong&code=synthetic-code".into()
            }
            "wrong-host" => callback = callback.replace("//auth/", "//other/"),
            "wrong-path" => callback = callback.replace("/dropbox?", "/other?"),
            "wrong-scheme" => callback = callback.replace("keeva:", "other:"),
            "duplicate-code" => callback.push_str("&code=other-code"),
            "duplicate-state" => callback.push_str("&state=other-state"),
            "late-callback" => {
                fixture.run(fixture.core.lock());
            }
            _ => {}
        }
        let exchanged = fixture.core.report(
            Outcome::WebAuthOpened {
                token,
                result: if scenario == "cancel" {
                    Err(WebAuthError::Cancelled)
                } else {
                    Ok(Zeroizing::new(callback))
                },
            },
            100,
        );
        if matches!(
            scenario,
            "wrong-state"
                | "wrong-host"
                | "wrong-path"
                | "wrong-scheme"
                | "duplicate-code"
                | "duplicate-state"
                | "cancel"
                | "late-callback"
        ) {
            assert!(
                exchanged.effects.is_empty() && exchanged.http_tasks.is_empty(),
                "rejected or revoked callbacks must never exchange authorization codes"
            );
            assert!(fixture.core.list_connections().is_empty());
            continue;
        }
        assert!(exchanged.effects.is_empty());
        let [exchange_task] = exchanged.http_tasks.as_slice() else {
            panic!("valid callback must exchange code in Rust");
        };
        assert!(!exchange_task.mutating);
        let http = super::support::FakeHttp::default();
        let body = if scenario == "oversized" {
            vec![b' '; 4 * 1024 * 1024 + 1]
        } else {
            br#"{"access_token":"synthetic-access-token","refresh_token":"synthetic-refresh-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#.to_vec()
        };
        let account_request = if scenario == "late-exchange" {
            let revoke_reply = Mutex::new(None);
            let transport = http.hook(|_| {
                *revoke_reply.lock().unwrap() = Some(fixture.core.shutdown());
                Ok(super::support::FakeHttp::into_wire(http_response(
                    200, None, &body,
                )))
            });
            let reply = fixture
                .core
                .run_http_task(exchange_task.token, &transport, 200);
            fixture.run(revoke_reply.into_inner().unwrap().unwrap());
            reply
        } else {
            http.push(Ok(http_response(200, None, &body)));
            http.run_task(&fixture.core, *exchange_task, 200).unwrap()
        };
        let request = http
            .last_request()
            .expect("exchange HTTP request must be recorded");
        assert_eq!(request.method, HttpMethod::Post);
        assert_eq!(
            request.url.as_str(),
            "https://api.dropboxapi.com/oauth2/token"
        );
        assert_eq!(request.max_response_bytes, 4 * 1024 * 1024);
        let form: std::collections::HashMap<_, _> =
            url::form_urlencoded::parse(&request.body).collect();
        assert_eq!(form.get("client_id").unwrap(), "synthetic-client-id");
        assert_eq!(form.get("code").unwrap(), "synthetic-code");
        assert_eq!(form.get("grant_type").unwrap(), "authorization_code");
        assert_eq!(form.get("redirect_uri").unwrap(), "keeva://auth/dropbox");
        assert!(!form.contains_key("client_secret"));
        let verifier = form.get("code_verifier").unwrap();
        assert_eq!(
            verifier.len(),
            43,
            "PKCE verifier must encode 32 CSPRNG bytes"
        );
        let challenge = authorize
            .query_pairs()
            .find(|(key, _)| key == "code_challenge")
            .unwrap()
            .1;
        assert!(
            URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes())) == challenge,
            "S256 challenge must prove the private verifier"
        );
        if matches!(scenario, "late-exchange" | "oversized") {
            assert!(account_request.effects.is_empty() && account_request.http_tasks.is_empty());
            assert!(fixture.core.list_connections().is_empty());
            continue;
        }
        let [account_task] = account_request.http_tasks.as_slice() else {
            panic!("token exchange must confirm current account in Rust");
        };
        http.push(Ok(http_response(
            200,
            None,
            br#"{"account_id":"synthetic-account","name":{"display_name":"Synthetic Dropbox"}}"#,
        )));
        let stored = http.run_task(&fixture.core, *account_task, 200).unwrap();
        let account_req = http.last_request().unwrap();
        assert_eq!(
            account_req.url.as_str(),
            "https://api.dropboxapi.com/2/users/get_current_account"
        );
        assert!(
            fixture.core.list_connections().is_empty(),
            "token exchange must not publish a connection before durable storage"
        );
        let effect = stored.effects.into_iter().next().unwrap();
        let Effect::KeychainPut {
            token,
            account,
            bytes,
            policy,
        } = &effect
        else {
            panic!("token exchange must first persist device-only credentials");
        };
        assert_eq!(*policy, KeychainPolicy::WhenUnlockedThisDeviceOnly);
        let secret: keeva_core::remote::DropboxSecret = serde_json::from_slice(bytes).unwrap();
        assert_eq!(secret.expires_at_ms, 14_400_200);
        let token = *token;
        let account = account.clone();
        assert!(fixture.core.claim_effect(token));
        assert!(!fixture.core.claim_effect(token));
        if scenario == "late-store" {
            fixture.run(fixture.core.lock());
        }
        if scenario == "catalog-fails" {
            std::fs::create_dir(fixture.dir.path().join("connections-v1.json")).unwrap();
        }
        let finished = if scenario == "store-fails" {
            fixture.core.report(
                Outcome::KeychainStored {
                    token,
                    result: Err(KeychainError::Failed),
                },
                300,
            )
        } else {
            let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, effect);
            fixture.core.report(outcome.unwrap(), 300)
        };
        if matches!(scenario, "late-store" | "store-fails" | "catalog-fails") {
            assert!(fixture.core.list_connections().is_empty());
            if scenario != "store-fails" {
                assert!(finished.effects.iter().any(|effect| matches!(effect, Effect::KeychainDelete { account: removed, .. } if removed == &account)), "revoked or failed catalog commits must clean newly stored credentials");
            }
        } else {
            assert!(finished.events.contains(&Event::ConnectionsChanged));
            assert_eq!(fixture.core.list_connections().len(), 1);
            fixture.restart();
            assert_eq!(
                fixture.core.list_connections().len(),
                1,
                "authorized catalog must survive restart"
            );
        }
    }
}

fn dropbox_online_fixture() -> (Fixture, super::support::FakeHttp, String) {
    let mut fixture = dropbox_fixture();
    let (token, authorization) = dropbox_authorization(&fixture);
    let reply = fixture.core.report(
        Outcome::WebAuthOpened {
            token,
            result: Ok(Zeroizing::new(dropbox_callback(&authorization))),
        },
        100,
    );
    let http = super::support::FakeHttp::default();
    http.push(Ok(http_response(200, None, br#"{"access_token":"synthetic-access-token","refresh_token":"synthetic-refresh-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)));
    http.push(Ok(http_response(
        200,
        None,
        br#"{"account_id":"synthetic-account","name":{"display_name":"Synthetic Dropbox"}}"#,
    )));
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 100);
    assert!(events.contains(&Event::ConnectionsChanged));
    let connection = fixture.core.list_connections()[0].id.clone();
    (fixture, http, connection)
}
fn dropbox_selection(connection: &str) -> keeva_core::remote::SourceSelection {
    keeva_core::remote::SourceSelection {
        source: keeva_core::VaultSource::Dropbox {
            connection_id: connection.into(),
            file_id: "id:synthetic-file".into(),
            path_display: "/synthetic.kdbx".into(),
        },
        display_name: Some("synthetic.kdbx".into()),
        directory: None,
        writable: None,
    }
}
fn dropbox_download(rev: &str, bytes: &[u8]) -> keeva_core::HttpResponse {
    let mut response = http_response(200, None, bytes);
    response.headers.push(keeva_core::HttpHeader { name: "Dropbox-API-Result".into(), value: Zeroizing::new(serde_json::json!({"id":"id:synthetic-file", "rev":rev, "name":"renamed.kdbx", "path_display":"/renamed.kdbx"}).to_string()) });
    response
}
fn dropbox_list(entries: serde_json::Value, has_more: bool) -> keeva_core::HttpResponse {
    http_response(200, None, &serde_json::to_vec(&serde_json::json!({"entries":entries, "cursor":"synthetic-cursor", "has_more":has_more})).unwrap())
}
fn dropbox_unlocked() -> (Fixture, super::support::FakeHttp, String, Vec<u8>) {
    let (mut fixture, http, connection) = dropbox_online_fixture();
    let original = super::support::synthetic_vault();
    http.push(Ok(dropbox_download("synthetic-rev1", &original)));
    let opened = fixture
        .core
        .open_remote_vault(dropbox_selection(&connection), 100)
        .unwrap();
    http.drive(&fixture.core, &mut fixture.platform, opened, 100);
    let target = fixture.core.access_view().target.unwrap();
    let unlock = fixture.core.submit_access_at(
        keeva_core::AccessIntent::UnlockWithPassword {
            id: target.id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        101,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 101);
    assert!(
        events.contains(&Event::Unlocked),
        "remote password unlock must reuse the same-epoch download"
    );
    assert_eq!(
        http.requests()
            .iter()
            .filter(|request| request.url.as_str().ends_with("/2/files/download"))
            .count(),
        1
    );
    let catalog: serde_json::Value =
        serde_json::from_slice(&std::fs::read(fixture.dir.path().join("access-v2.json")).unwrap())
            .unwrap();
    let record = catalog["vaults"]
        .as_array()
        .unwrap()
        .iter()
        .find(|record| record["id"] == target.id)
        .unwrap();
    assert_eq!(
        record["identity"]["value"], "id:synthetic-file",
        "Dropbox file identity must use stable file ID, not rev or display path"
    );
    let session = fixture.core.workspace_start(1).unwrap().session;
    (fixture, http, session, original)
}

fn synthetic_large_remote_vault(title: &str) -> Vec<u8> {
    use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};

    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut state = 0x6d2b_79f5u32;
    let alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let padding: String = (0..384 * 1024)
        .map(|_| {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            alphabet[(state & 63) as usize] as char
        })
        .collect();
    {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, title);
        entry.set_protected(fields::PASSWORD, super::support::SENTINEL);
        entry.set_protected("Synthetic incompressible padding", &padding);
    }
    let mut bytes = Vec::new();
    database
        .save(
            &mut bytes,
            DatabaseKey::new().with_password(super::support::PASSWORD),
        )
        .unwrap();
    assert!(bytes.len() as u64 >= keeva_core::remote::dropbox::METADATA_CHECK_MIN_BYTES);
    bytes
}

fn dropbox_metadata(revision: &str) -> keeva_core::HttpResponse {
    http_response(
        200,
        None,
        &serde_json::to_vec(&serde_json::json!({
            ".tag": "file", "id": "id:synthetic-file", "rev": revision,
            "name": "renamed.kdbx", "path_display": "/renamed.kdbx"
        }))
        .unwrap(),
    )
}

#[test]
fn dropbox_large_cached_vault_uses_metadata_check_and_skips_unchanged_download() {
    use keeva_core::AccessIntent;
    use keeva_core::remote::cache::RemoteCacheStore;

    let (mut fixture, http, connection) = dropbox_online_fixture();
    let original = synthetic_large_remote_vault("Synthetic large v1");
    let updated = synthetic_large_remote_vault("Synthetic large v2");
    let metadata_count = |http: &super::support::FakeHttp| {
        http.requests()
            .iter()
            .filter(|request| request.url.as_str().ends_with("/2/files/get_metadata"))
            .count()
    };
    http.push(Ok(dropbox_download("synthetic-rev1", &original)));
    let opened = fixture
        .core
        .open_remote_vault(dropbox_selection(&connection), 100)
        .unwrap();
    http.drive(&fixture.core, &mut fixture.platform, opened, 100);
    let id = fixture.core.access_view().target.unwrap().id;
    let unlock = |fixture: &Fixture, now| {
        fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            now,
        )
    };
    let reply = unlock(&fixture, 101);
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 101);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(remote_download_count(&http, true), 1);
    assert_eq!(metadata_count(&http), 0, "uncached reads download directly");

    fixture.run(fixture.core.shutdown());
    fixture.core = Core::with_config(fixture.config.clone());
    http.push(Ok(dropbox_metadata("synthetic-rev1")));
    let started = fixture.core.start(fixture.dir.path().to_owned());
    http.drive(&fixture.core, &mut fixture.platform, started, 110);
    let request = http.last_request().unwrap();
    assert_eq!(
        request.url.as_str(),
        "https://api.dropboxapi.com/2/files/get_metadata"
    );
    assert_eq!(request.method, keeva_core::HttpMethod::Post);
    let argument: serde_json::Value = serde_json::from_slice(&request.body).unwrap();
    assert_eq!(argument["path"], "id:synthetic-file");
    assert_eq!(metadata_count(&http), 1);
    assert_eq!(remote_download_count(&http, true), 1);
    let reply = unlock(&fixture, 111);
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 111);
    assert!(events.contains(&Event::Unlocked));
    let start = fixture.core.workspace_start(1).unwrap();
    assert!(
        start.write_restriction.is_none(),
        "metadata reuse remains online and writable"
    );
    assert_eq!(
        remote_entry_title(&fixture.core, &start.session).as_deref(),
        Some("Synthetic large v1")
    );
    assert_eq!(remote_download_count(&http, true), 1);

    // A metadata 401 retries that operation only after durable credential storage.
    fixture.run(fixture.core.shutdown());
    fixture.core = Core::with_config(fixture.config.clone());
    let started = fixture.core.start(fixture.dir.path().to_owned());
    let metadata = next_http(&mut fixture, started);
    let metadata_token = metadata.token;
    assert!(!metadata.mutating);
    http.push(Ok(http_response(401, None, b"")));
    let refresh = http.run_task(&fixture.core, metadata, 120).unwrap();
    assert!(
        http.last_request()
            .unwrap()
            .url
            .as_str()
            .ends_with("/2/files/get_metadata")
    );
    let refresh_task = next_http(&mut fixture, refresh);
    http.push(Ok(http_response(
        200,
        None,
        br#"{"access_token":"synthetic-new-access","expires_in":14400,"token_type":"bearer"}"#,
    )));
    let refreshed = http.run_task(&fixture.core, refresh_task, 121).unwrap();
    assert!(
        http.last_request()
            .unwrap()
            .url
            .as_str()
            .ends_with("/oauth2/token")
    );
    assert!(
        refreshed.http_tasks.is_empty(),
        "refresh cannot retry before KeychainPut succeeds"
    );
    let [put]: [Effect; 1] = refreshed
        .effects
        .try_into()
        .expect("refresh must store exactly one credential");
    assert!(matches!(
        &put,
        Effect::KeychainPut {
            policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
            ..
        }
    ));
    let outcome = super::support::run_effect(&fixture.core, &mut fixture.platform, put)
        .0
        .unwrap();
    let persisted = fixture.core.report(outcome, 122);
    let retry = next_http(&mut fixture, persisted);
    assert_ne!(retry.token, metadata_token);
    assert!(!retry.mutating);
    http.push(Ok(dropbox_metadata("synthetic-rev2")));
    let changed = http.run_task(&fixture.core, retry, 123).unwrap();
    let request = http.last_request().unwrap();
    assert!(request.url.as_str().ends_with("/2/files/get_metadata"));
    assert_eq!(
        request.header("Authorization"),
        Some("Bearer synthetic-new-access")
    );
    assert_eq!(remote_download_count(&http, true), 1);
    http.push(Ok(dropbox_download("synthetic-rev2", &updated)));
    http.drive(&fixture.core, &mut fixture.platform, changed, 123);
    let reply = unlock(&fixture, 124);
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 124);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(metadata_count(&http), 3);
    assert_eq!(remote_download_count(&http, true), 2);
    let start = fixture.core.workspace_start(1).unwrap();
    assert!(start.write_restriction.is_none());
    assert_eq!(
        remote_entry_title(&fixture.core, &start.session).as_deref(),
        Some("Synthetic large v2")
    );

    fixture.run(fixture.core.shutdown());
    corrupt_cached_ciphertext_same_length(&fixture);
    let source = dropbox_selection(&connection).source;
    let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
    assert!(cache.cached_version_meta(&id, &source).is_some());
    assert!(cache.read_verified(&id, &source).is_none());
    fixture.core = Core::with_config(fixture.config.clone());
    let before = http.requests().len();
    http.push(Ok(dropbox_metadata("synthetic-rev2")));
    http.push(Ok(dropbox_download("synthetic-rev2", &updated)));
    let started = fixture.core.start(fixture.dir.path().to_owned());
    http.drive(&fixture.core, &mut fixture.platform, started, 130);
    let requests = http.requests();
    let reads = &requests[before..];
    assert_eq!(
        reads.len(),
        2,
        "matching rev cannot reuse corrupt ciphertext"
    );
    assert!(reads[0].url.as_str().ends_with("/2/files/get_metadata"));
    assert!(reads[1].url.as_str().ends_with("/2/files/download"));
    let reply = unlock(&fixture, 131);
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 131);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(metadata_count(&http), 4);
    assert_eq!(remote_download_count(&http, true), 3);
    let start = fixture.core.workspace_start(1).unwrap();
    assert!(start.write_restriction.is_none());
    assert_eq!(
        remote_entry_title(&fixture.core, &start.session).as_deref(),
        Some("Synthetic large v2")
    );
    let cached = RemoteCacheStore::load(fixture.dir.path().to_owned())
        .read_verified(&id, &source)
        .unwrap();
    assert_eq!(cached.bytes.as_slice(), updated.as_slice());

    let (mut small, small_http, _, bytes) = dropbox_unlocked();
    assert!((bytes.len() as u64) < keeva_core::remote::dropbox::METADATA_CHECK_MIN_BYTES);
    small.run(small.core.shutdown());
    small.core = Core::with_config(small.config.clone());
    small_http.push(Ok(dropbox_download("synthetic-rev1", &bytes)));
    let started = small.core.start(small.dir.path().to_owned());
    small_http.drive(&small.core, &mut small.platform, started, 140);
    assert_eq!(
        metadata_count(&small_http),
        0,
        "small cached vaults must skip the metadata round trip"
    );
    assert_eq!(remote_download_count(&small_http, true), 2);
    assert!(
        small_http
            .last_request()
            .unwrap()
            .url
            .as_str()
            .ends_with("/2/files/download")
    );
}

#[test]
fn forgetting_dropbox_then_opening_identical_local_bytes_uses_a_distinct_vault() {
    use keeva_core::{AccessActionKind, AccessIntent, AccessPhase, VaultSourceKind};
    let (mut fixture, _, _, original) = dropbox_unlocked();
    let remote = fixture.core.access_view().target.unwrap();
    fixture.run(fixture.core.set_quick_unlock(&remote.id, true, 102));
    fixture.run(fixture.core.lock());
    assert!(
        fixture
            .core
            .access_view()
            .actions
            .iter()
            .any(|action| { action.kind == AccessActionKind::QuickUnlock && action.enabled })
    );
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::ForgetRecent(remote.id.clone()), 103),
    );
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Welcome);
    fixture
        .platform
        .add_file("/syn/synthetic.kdbx", &original, true);
    let local = fixture.open("/syn/synthetic.kdbx");
    let view = fixture.core.access_view();
    assert_ne!(local, remote.id);
    assert_eq!(view.recent.len(), 1);
    assert_eq!(view.target.unwrap().source_kind, VaultSourceKind::Local);
    assert!(
        !view
            .actions
            .iter()
            .any(|action| action.kind == AccessActionKind::QuickUnlock)
    );
}

#[test]
fn dropbox_core_cycle2_files_refresh_and_conditional_save_preserve_source_contracts() {
    use keeva_core::http::{HttpError, HttpMethod, HttpWireFailure};
    use keeva_core::{remote::cache::RemoteCacheStore, save};
    use std::sync::Mutex;
    let (mut fixture, http, connection) = dropbox_online_fixture();
    http.push(Ok(dropbox_list(serde_json::json!([{".tag":"folder","name":"nested","path_display":"/nested","id":"id:folder"}]), true)));
    http.push(Ok(dropbox_list(serde_json::json!([{".tag":"file","name":"synthetic.kdbx","path_display":"/synthetic.kdbx","id":"id:synthetic-file","rev":"synthetic-rev1"}]), false)));
    let reply = fixture.core.browse_remote_folder(&connection, "").unwrap();
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 101);
    assert!(events.contains(&Event::RemoteBrowseChanged));
    assert_eq!(fixture.core.remote_browse().unwrap().entries.len(), 2);
    assert!(http.requests().iter().any(|request| {
        request
            .url
            .as_str()
            .ends_with("/2/files/list_folder/continue")
            && request.body.as_slice() == br#"{"cursor":"synthetic-cursor"}"#
    }));
    for over_limit in ["pages", "entries"] {
        let (mut fixture, http, connection) = dropbox_online_fixture();
        let previous = fixture.core.remote_browse().unwrap();
        assert!(
            previous.entries.is_empty(),
            "the automatic root fixture must be a complete empty listing"
        );
        if over_limit == "pages" {
            for _ in 0..20 {
                http.push(Ok(dropbox_list(serde_json::json!([]), true)));
            }
        } else {
            let entries: Vec<_> = (0..5001).map(|index| serde_json::json!({".tag":"folder","name":format!("folder{index}"),"path_display":format!("/folder{index}"),"id":format!("id:{index}")})).collect();
            http.push(Ok(dropbox_list(serde_json::json!(entries), false)));
        }
        let reply = fixture.core.browse_remote_folder(&connection, "").unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, reply, 102);
        assert!(
            events.contains(&Event::RemoteBrowseFailed(RemoteError::TooLarge)),
            "Dropbox listing budgets must reject excess entries or pages without publishing partial results"
        );
        assert!(
            fixture.core.remote_browse() == Some(previous),
            "a rejected listing must retain the previous complete root projection, not publish partial pages"
        );
    }
    for scenario in [
        "success",
        "conflict",
        "other-409",
        "timeout",
        "disconnect",
        "server-error",
        "uncertain-original",
        "refresh",
        "refresh-store-fails",
        "refresh-invalid",
        "second-401",
        "lock-before-write",
        "lock-after-write",
    ] {
        let (mut fixture, http, session, original) = dropbox_unlocked();
        let revision = remote_edit(&fixture.core, &session);
        let reply = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        let read = next_http(&mut fixture, reply);
        http.push(Ok(dropbox_download("synthetic-rev1", &original)));
        let reply = http.run_task(&fixture.core, read, 201).unwrap();
        let read_req = http.last_request().unwrap();
        assert_eq!(
            read_req.url.as_str(),
            "https://content.dropboxapi.com/2/files/download"
        );
        assert_eq!(read_req.method, HttpMethod::Post);
        assert_eq!(
            read_req.header("Dropbox-API-Arg"),
            Some(r#"{"path":"id:synthetic-file"}"#)
        );
        let upload = next_http(&mut fixture, reply);
        assert!(upload.mutating);
        let upload_token = upload.token;
        if scenario == "lock-before-write" {
            fixture.run(fixture.core.lock());
            assert!(!fixture.core.claim_effect(upload_token));
            let empty = fixture.core.run_http_task(upload_token, &http, 202);
            assert!(
                empty.events.is_empty() && empty.effects.is_empty() && empty.http_tasks.is_empty()
            );
            continue;
        }
        if scenario == "lock-after-write" {
            assert!(fixture.core.claim_effect(upload_token));
            let revoke_reply = Mutex::new(None);
            let transport = http.hook(|_| {
                *revoke_reply.lock().unwrap() = Some(fixture.core.lock());
                Ok(super::support::FakeHttp::into_wire(http_response(
                    200,
                    None,
                    br#"{"id":"id:synthetic-file","rev":"synthetic-rev2"}"#,
                )))
            });
            let late = fixture.core.run_http_task(upload_token, &transport, 202);
            fixture.run(revoke_reply.into_inner().unwrap().unwrap());
            assert!(
                late.events.is_empty() && late.effects.is_empty() && late.http_tasks.is_empty()
            );
            continue;
        }
        if scenario == "conflict" {
            http.push(Ok(http_response(409, None, br#"{"error":{".tag":"path","reason":{".tag":"conflict","conflict":{".tag":"file"}}}}"#)));
        } else if scenario == "other-409" {
            http.push(Ok(http_response(
                409,
                None,
                br#"{"error":{".tag":"path","reason":{".tag":"insufficient_space"}}}"#,
            )));
        } else if matches!(
            scenario,
            "refresh" | "refresh-store-fails" | "refresh-invalid" | "second-401"
        ) {
            http.push(Ok(http_response(401, None, b"")));
        } else if scenario == "server-error" {
            http.push(Ok(http_response(503, None, b"")));
        } else if scenario == "disconnect" {
            http.push(Err(HttpWireFailure::AfterSend {
                kind: HttpError::Network,
                detail: None,
            }));
        } else if matches!(scenario, "timeout" | "uncertain-original") {
            http.push(Err(HttpWireFailure::AfterSend {
                kind: HttpError::Timeout,
                detail: None,
            }));
        } else {
            http.push(Ok(http_response(
                200,
                None,
                br#"{"id":"id:synthetic-file","rev":"synthetic-rev2"}"#,
            )));
        }
        let mut reply = http.run_task(&fixture.core, upload, 202).unwrap();
        let upload_req = http.last_request().unwrap();
        assert_eq!(
            upload_req.url.as_str(),
            "https://content.dropboxapi.com/2/files/upload"
        );
        let arg = upload_req.header("Dropbox-API-Arg").unwrap();
        let arg: serde_json::Value = serde_json::from_str(arg).unwrap();
        assert_eq!(arg["path"], "id:synthetic-file");
        assert_eq!(
            arg["mode"],
            serde_json::json!({".tag":"update","update":"synthetic-rev1"})
        );
        assert_eq!(arg["autorename"], false);
        assert_eq!(arg["strict_conflict"], true);
        let candidate = upload_req.body;
        if matches!(
            scenario,
            "refresh" | "refresh-store-fails" | "refresh-invalid" | "second-401"
        ) {
            let refresh = next_http(&mut fixture, reply);
            assert!(!refresh.mutating);
            http.push(Ok(if scenario == "refresh-invalid" { http_response(400, None, br#"{"error":"invalid_grant"}"#) } else { http_response(200, None, br#"{"access_token":"synthetic-new-access","expires_in":14400,"token_type":"bearer"}"#) }));
            reply = http.run_task(&fixture.core, refresh, 203).unwrap();
            let refresh_req = http.last_request().unwrap();
            assert_eq!(
                refresh_req.url.as_str(),
                "https://api.dropboxapi.com/oauth2/token"
            );
            let form: std::collections::HashMap<_, _> =
                url::form_urlencoded::parse(&refresh_req.body).collect();
            assert_eq!(form.get("grant_type").unwrap(), "refresh_token");
            assert_eq!(form.get("client_id").unwrap(), "synthetic-client-id");
            assert_eq!(
                form.get("refresh_token").unwrap(),
                "synthetic-refresh-token"
            );
            assert!(!form.contains_key("client_secret"));
            if scenario != "refresh-invalid" {
                assert!(
                    reply.http_tasks.is_empty(),
                    "fresh access tokens cannot be used before durable credential storage"
                );
                let put = reply.effects.into_iter().next().unwrap();
                let Effect::KeychainPut { token, policy, .. } = &put else {
                    panic!("refresh must persist before retry");
                };
                assert_eq!(*policy, KeychainPolicy::WhenUnlockedThisDeviceOnly);
                let token = *token;
                assert!(fixture.core.claim_effect(token));
                assert!(!fixture.core.claim_effect(token));
                let outcome = if scenario == "refresh-store-fails" {
                    Outcome::KeychainStored {
                        token,
                        result: Err(KeychainError::Failed),
                    }
                } else {
                    keeva_platform::execute_effect(&fixture.platform, put)
                        .0
                        .unwrap()
                };
                reply = fixture.core.report(outcome, 204);
                if scenario != "refresh-store-fails" {
                    let retry = next_http(&mut fixture, reply);
                    assert_ne!(retry.token, upload_token);
                    assert!(!fixture.core.claim_effect(upload_token));
                    assert!(retry.mutating);
                    assert!(
                        fixture.core.claim_effect(retry.token),
                        "retry write must obtain a fresh Core write permit"
                    );
                    assert!(!fixture.core.claim_effect(retry.token));
                    http.push(Ok(http_response(
                        if scenario == "second-401" { 401 } else { 200 },
                        None,
                        br#"{"id":"id:synthetic-file","rev":"synthetic-rev2"}"#,
                    )));
                    reply = fixture.core.run_http_task(retry.token, &http, 205);
                    let retry_req = http.last_request().unwrap();
                    assert_eq!(
                        retry_req.header("Authorization"),
                        Some("Bearer synthetic-new-access")
                    );
                }
            }
        }
        let should_save = matches!(
            scenario,
            "success" | "timeout" | "disconnect" | "server-error" | "refresh"
        );
        if should_save || scenario == "uncertain-original" {
            http.push(Ok(dropbox_download(
                "synthetic-rev2",
                if scenario == "uncertain-original" {
                    &original
                } else {
                    &candidate
                },
            )));
        }
        let events = http.drive(&fixture.core, &mut fixture.platform, reply, 206);
        assert_eq!(
            events
                .iter()
                .any(|event| matches!(event, Event::Save(save::Event::Saved { .. }))),
            should_save,
            "only verified intended ciphertext may confirm a Dropbox upload"
        );
        if scenario == "conflict" {
            assert!(events.contains(&Event::Save(save::Event::Failed(
                save::Error::ExternalModification
            ))));
        }
        if scenario == "other-409" {
            assert!(
                !events.contains(&Event::Save(save::Event::Failed(
                    save::Error::ExternalModification
                ))),
                "nonconflict endpoint errors must not be misclassified"
            );
        }
        if !should_save {
            assert!(
                fixture.core.resume_draft(&session).unwrap().is_some(),
                "failed or uncertain uploads must retain draft"
            );
        }
        if should_save {
            let target = fixture.core.access_view().target.unwrap();
            let connection = fixture.core.list_connections()[0].id.clone();
            let cached = RemoteCacheStore::load(fixture.dir.path().into())
                .read_verified(&target.id, &dropbox_selection(&connection).source)
                .unwrap();
            assert!(cached.bytes.as_slice() == candidate.as_slice());
            assert_eq!(cached.remote_version.unwrap().0, "synthetic-rev2");
        }
        let upload_limit = if matches!(scenario, "refresh" | "second-401") {
            2
        } else {
            1
        };
        assert!(
            http.requests()
                .iter()
                .filter(|request| request.url.as_str().ends_with("/files/upload"))
                .count()
                <= upload_limit,
            "uncertain uploads must never be automatically retransmitted"
        );
    }
    // Two in-flight requests on one connection must share one refresh operation.
    let (mut fixture, http, connection) = dropbox_online_fixture();
    let reply1 = fixture.core.browse_remote_folder(&connection, "").unwrap();
    let task1 = next_http(&mut fixture, reply1);
    let reply2 = fixture
        .core
        .browse_remote_folder(&connection, "/nested")
        .unwrap();
    let task2 = next_http(&mut fixture, reply2);
    http.push(Ok(http_response(401, None, b"")));
    http.push(Ok(http_response(401, None, b"")));
    let refresh = http.run_task(&fixture.core, task1, 300).unwrap();
    let waiting = http.run_task(&fixture.core, task2, 300).unwrap();
    assert!(
        waiting.effects.is_empty() && waiting.http_tasks.is_empty() && waiting.events.is_empty(),
        "same-connection requests must coalesce refresh"
    );
    http.push(Ok(http_response(
        200,
        None,
        br#"{"access_token":"synthetic-new-access","expires_in":14400,"token_type":"bearer"}"#,
    )));
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    let events = http.drive(&fixture.core, &mut fixture.platform, refresh, 301);
    assert_eq!(
        events
            .iter()
            .filter(|event| **event == Event::RemoteBrowseChanged)
            .count(),
        2
    );
    assert_eq!(
        http.requests()
            .iter()
            .filter(|request| request.url.as_str().ends_with("/oauth2/token"))
            .count(),
        2,
        "two pending requests must perform only one refresh beyond the initial exchange"
    );
}

#[test]
fn dropbox_late_unauthorized_receipt_reuses_only_persisted_current_credential_generation() {
    use std::sync::Mutex;
    for locked in [false, true] {
        let (mut fixture, http, connection) = dropbox_online_fixture();
        let reply = fixture.core.browse_remote_folder(&connection, "").unwrap();
        let first = next_http(&mut fixture, reply);
        let reply = fixture
            .core
            .browse_remote_folder(&connection, "/nested")
            .unwrap();
        let second = next_http(&mut fixture, reply);
        let platform = Mutex::new(&mut fixture.platform);
        let revoke_reply = Mutex::new(None);
        let transport = http.hook(|_| {
            http.push(Ok(http_response(401, None, b"")));
            http.push(Ok(http_response(
                200,
                None,
                br#"{"access_token":"synthetic-new-access","expires_in":14400,"token_type":"bearer"}"#,
            )));
            http.push(Ok(dropbox_list(serde_json::json!([]), false)));
            let refresh = http.run_task(&fixture.core, first, 400).unwrap();
            let mut plat = platform.lock().unwrap();
            let events = http.drive(&fixture.core, &mut plat, refresh, 401);
            assert_eq!(
                events
                    .iter()
                    .filter(|event| **event == Event::RemoteBrowseChanged)
                    .count(),
                1
            );
            if locked {
                *revoke_reply.lock().unwrap() = Some(fixture.core.lock());
            }
            Ok(super::support::FakeHttp::into_wire(http_response(
                401, None, b"",
            )))
        });
        let retry = fixture.core.run_http_task(second.token, &transport, 402);
        if let Some(reply) = revoke_reply.into_inner().unwrap() {
            fixture.run(reply);
        }
        if locked {
            assert!(
                retry.effects.is_empty() && retry.http_tasks.is_empty() && retry.events.is_empty(),
                "lock must revoke the old receipt and persisted in-memory generation"
            );
            continue;
        }
        assert!(retry.effects.is_empty());
        assert_eq!(retry.http_tasks.len(), 1);
        http.push(Ok(dropbox_list(serde_json::json!([]), false)));
        let events = http.drive(&fixture.core, &mut fixture.platform, retry, 403);
        let retry_req = http.last_request().unwrap();
        assert!(
            retry_req.url.as_str().ends_with("/2/files/list_folder"),
            "late old-generation 401 must not start a second refresh"
        );
        assert_eq!(
            retry_req.header("Authorization"),
            Some("Bearer synthetic-new-access")
        );
        assert!(events.contains(&Event::RemoteBrowseChanged));
        assert_eq!(
            http.requests()
                .iter()
                .filter(|request| request.url.as_str().ends_with("/oauth2/token"))
                .count(),
            2,
            "concurrent old-generation requests share one durable refresh beyond the initial exchange"
        );
    }
}

#[test]
fn dropbox_refresh_rejects_a_contradictory_account_before_persistence_or_retry() {
    let (mut fixture, http, connection) = dropbox_online_fixture();
    let reply = fixture.core.browse_remote_folder(&connection, "").unwrap();
    let browse = next_http(&mut fixture, reply);
    http.push(Ok(http_response(401, None, b"")));
    let refresh = http.run_task(&fixture.core, browse, 500).unwrap();
    let refresh_task = next_http(&mut fixture, refresh);
    http.push(Ok(http_response(200, None, br#"{"access_token":"synthetic-wrong-account-access","expires_in":14400,"token_type":"bearer","account_id":"synthetic-other-account"}"#)));
    let rejected = http.run_task(&fixture.core, refresh_task, 501).unwrap();
    assert!(
        rejected.effects.is_empty() && rejected.http_tasks.is_empty(),
        "contradictory account credentials must not reach Keychain or a retry"
    );
    assert!(
        rejected
            .events
            .contains(&Event::RemoteBrowseFailed(RemoteError::AuthExpired))
    );
    assert_eq!(
        fixture.core.list_connections().len(),
        1,
        "failed refresh must not replace the existing bound connection"
    );
}

#[test]
fn dropbox_authorization_keeps_one_active_operation_through_every_public_transition() {
    let mut fixture = dropbox_fixture();
    let (token, authorization) = dropbox_authorization(&fixture);
    assert!(fixture.core.begin_dropbox_auth() == Err(RemoteError::Busy));
    let exchange = fixture.core.report(
        Outcome::WebAuthOpened {
            token,
            result: Ok(Zeroizing::new(dropbox_callback(&authorization))),
        },
        600,
    );
    assert!(fixture.core.begin_dropbox_auth() == Err(RemoteError::Busy));
    let [exchange_task] = exchange.http_tasks.as_slice() else {
        unreachable!()
    };
    let http = super::support::FakeHttp::default();
    let exchange_transport = http.hook(|_| {
        assert!(fixture.core.begin_dropbox_auth() == Err(RemoteError::Busy));
        Ok(super::support::FakeHttp::into_wire(http_response(200, None, br#"{"access_token":"synthetic-access-token","refresh_token":"synthetic-refresh-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)))
    });
    let account = fixture
        .core
        .run_http_task(exchange_task.token, &exchange_transport, 601);
    assert!(fixture.core.begin_dropbox_auth() == Err(RemoteError::Busy));
    let [account_task] = account.http_tasks.as_slice() else {
        unreachable!()
    };
    let account_transport = http.hook(|_| {
        assert!(fixture.core.begin_dropbox_auth() == Err(RemoteError::Busy));
        Ok(super::support::FakeHttp::into_wire(http_response(
            200,
            None,
            br#"{"account_id":"synthetic-account","name":{"display_name":"Synthetic Dropbox"}}"#,
        )))
    });
    let store = fixture
        .core
        .run_http_task(account_task.token, &account_transport, 602);
    assert!(fixture.core.begin_dropbox_auth() == Err(RemoteError::Busy));
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    http.drive(&fixture.core, &mut fixture.platform, store, 603);
    assert!(
        fixture.core.begin_dropbox_auth().is_ok(),
        "completed durable operation must release its authorization reservation"
    );
}

#[test]
fn remote_connection_reauthorization_webdav_keeps_identity_and_never_deletes_existing_credentials()
{
    use keeva_core::UnavailableReason;

    for completion in ["stored", "failed", "late-lock", "late-shutdown"] {
        let (mut fixture, http, connection) = online_fixture();
        let mut record = remote_record("synthetic-reauthorize-vault", &connection);
        record["source"]["remote_path"] = serde_json::json!("/dav/synthetic.kdbx");
        record["unavailable_reason"] = serde_json::json!("auth_expired");
        write_access(&fixture, vec![record], vec![]);
        restart_auth_expired_target(&mut fixture, &http, false);
        let account = format!("remote-connection-v1:{connection}");
        let original_secret = fixture.platform.keychain()[&account].clone();
        let original_catalog =
            std::fs::read(fixture.dir.path().join("connections-v1.json")).unwrap();
        for (username, password) in [
            ("synthetic:invalid-user", "synthetic-password"),
            ("synthetic\ninvalid-user", "synthetic-password"),
            ("synthetic-user", "synthetic\rinvalid-password"),
        ] {
            assert!(
                fixture.core.update_webdav_credentials(
                    &connection,
                    Zeroizing::new(username.into()),
                    Zeroizing::new(password.into())
                ) == Err(RemoteError::InvalidConnection),
                "invalid Basic credentials must not be queued for secure storage"
            );
        }
        let mut reply = fixture
            .core
            .update_webdav_credentials(
                &connection,
                Zeroizing::new("synthetic-updated-user".into()),
                Zeroizing::new("synthetic-updated-password".into()),
            )
            .expect("existing WebDAV credentials must be replaceable without a new connection");
        let effect = reply.effects.pop().unwrap();
        let Effect::KeychainPut {
            token,
            account: destination,
            policy,
            ..
        } = &effect
        else {
            panic!("credential replacement must use secure storage");
        };
        let token = *token;
        assert!(destination == &account);
        assert_eq!(*policy, KeychainPolicy::WhenUnlockedThisDeviceOnly);
        assert!(reply.effects.is_empty());
        assert!(reply.events.is_empty());
        assert!(
            fixture.core.update_webdav_credentials(
                &connection,
                Zeroizing::new("synthetic-user".into()),
                Zeroizing::new("synthetic-password".into())
            ) == Err(RemoteError::Busy)
        );
        assert!(fixture.core.claim_effect(token));
        if completion == "late-lock" {
            fixture.run(fixture.core.lock());
        } else if completion == "late-shutdown" {
            fixture.run(fixture.core.shutdown());
        }
        let receipt = if completion == "failed" {
            Outcome::KeychainStored {
                token,
                result: Err(KeychainError::Failed),
            }
        } else {
            keeva_platform::execute_effect(&fixture.platform, effect)
                .0
                .unwrap()
        };
        let completed = fixture.core.report(receipt, 105);
        assert!(
            !completed.effects.iter().any(|effect| matches!(effect, Effect::KeychainDelete { account: deleted, .. } if deleted == &account)),
            "failure or revocation of an update must never delete an existing connection credential"
        );
        assert!(completed.events.contains(&Event::ConnectionsChanged) == (completion == "stored"));
        if completion == "failed" {
            assert!(
                completed
                    .events
                    .contains(&Event::ConnectionFailed(RemoteError::Keychain))
            );
        }
        if completion == "stored" {
            assert!(
                fixture
                    .core
                    .access_view()
                    .target
                    .unwrap()
                    .unavailable_reason
                    == Some(UnavailableReason::AuthExpired),
                "credential storage must not clear remote unavailability before a verified retry"
            );
            http.push(Ok(http_response(401, None, b"")));
            http.drive(&fixture.core, &mut fixture.platform, completed, 105);
        } else {
            fixture.run(completed);
        }
        assert!(fixture.platform.keychain().contains_key(&account));
        assert!(
            std::fs::read(fixture.dir.path().join("connections-v1.json")).unwrap()
                == original_catalog
        );
        assert!(
            fixture
                .core
                .list_connections()
                .iter()
                .any(|row| row.id == connection)
        );
        if completion == "failed" {
            assert!(fixture.platform.keychain()[&account] == original_secret);
        }
        if completion == "stored" {
            assert!(fixture.platform.keychain()[&account] != original_secret);
            assert!(
                fixture
                    .core
                    .access_view()
                    .target
                    .unwrap()
                    .unavailable_reason
                    == Some(UnavailableReason::AuthExpired),
                "credential storage must not clear remote unavailability before a verified retry"
            );
        }
    }
}

fn dropbox_reauthorization_store(
    fixture: &mut Fixture,
    connection: &str,
    account_id: &str,
) -> keeva_core::Reply {
    let reply = fixture
        .core
        .reauthorize_dropbox_connection(connection)
        .unwrap();
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = reply.effects.as_slice()
    else {
        panic!("reauthorization must schedule wake timer before system web authentication");
    };
    let token = *token;
    let authorization = url::Url::parse(auth_url).unwrap();
    let exchange = fixture.core.report(
        Outcome::WebAuthOpened {
            token,
            result: Ok(Zeroizing::new(dropbox_callback(&authorization))),
        },
        110,
    );
    let [exchange_task] = exchange.http_tasks.as_slice() else {
        panic!("a valid new callback must exchange its code in Rust");
    };
    let http = super::support::FakeHttp::default();
    http.push(Ok(http_response(
        200,
        None,
        &serde_json::to_vec(&serde_json::json!({
            "access_token":"synthetic-updated-access-token",
            "refresh_token":"synthetic-updated-refresh-token",
            "expires_in":14400,"token_type":"bearer","account_id":account_id
        }))
        .unwrap(),
    )));
    let account = http.run_task(&fixture.core, *exchange_task, 111).unwrap();
    if account.effects.is_empty() && account.http_tasks.is_empty() {
        return account;
    }
    let [account_task] = account.http_tasks.as_slice() else {
        panic!("new tokens must confirm the actual account before secure storage");
    };
    http.push(Ok(http_response(
        200,
        None,
        &serde_json::to_vec(&serde_json::json!({
            "account_id":account_id,"name":{"display_name":"Updated display name"}
        }))
        .unwrap(),
    )));
    http.run_task(&fixture.core, *account_task, 112).unwrap()
}

#[test]
fn remote_connection_reauthorization_dropbox_rejects_other_accounts_and_preserves_existing_identity()
 {
    for completion in ["stored", "other-account", "late-lock", "late-shutdown"] {
        let (mut fixture, _, connection) = dropbox_online_fixture();
        let account = format!("remote-connection-v1:{connection}");
        let original_secret = fixture.platform.keychain()[&account].clone();
        let original_catalog =
            std::fs::read(fixture.dir.path().join("connections-v1.json")).unwrap();
        let mut store = dropbox_reauthorization_store(
            &mut fixture,
            &connection,
            if completion == "other-account" {
                "synthetic-other-account"
            } else {
                "synthetic-account"
            },
        );
        if completion == "other-account" {
            assert!(
                store.effects.is_empty(),
                "a different Dropbox account must not overwrite an existing connection"
            );
            assert!(
                store
                    .events
                    .contains(&Event::ConnectionFailed(RemoteError::AuthExpired))
            );
            assert!(fixture.platform.keychain()[&account] == original_secret);
        } else {
            let effect = store.effects.pop().unwrap();
            let Effect::KeychainPut {
                token,
                account: destination,
                policy,
                ..
            } = &effect
            else {
                panic!("matched account must replace the existing secure credential");
            };
            let token = *token;
            assert!(destination == &account);
            assert_eq!(*policy, KeychainPolicy::WhenUnlockedThisDeviceOnly);
            assert!(fixture.core.claim_effect(token));
            if completion == "late-lock" {
                fixture.run(fixture.core.lock());
            } else if completion == "late-shutdown" {
                fixture.run(fixture.core.shutdown());
            }
            let receipt = keeva_platform::execute_effect(&fixture.platform, effect)
                .0
                .unwrap();
            let completed = fixture.core.report(receipt, 113);
            assert!(!completed.effects.iter().any(|effect| matches!(effect, Effect::KeychainDelete { account: deleted, .. } if deleted == &account)));
            assert!(
                completed.events.contains(&Event::ConnectionsChanged) == (completion == "stored")
            );
            fixture.run(completed);
            assert!(fixture.platform.keychain().contains_key(&account));
        }
        assert!(
            std::fs::read(fixture.dir.path().join("connections-v1.json")).unwrap()
                == original_catalog
        );
        assert_eq!(fixture.core.list_connections().len(), 1);
        assert!(fixture.core.list_connections()[0].id == connection);
    }
}

#[test]
fn remote_connection_reauthorization_excludes_open_browse_and_refresh() {
    for dropbox in [false, true] {
        let (mut fixture, http, connection) = if dropbox {
            dropbox_online_fixture()
        } else {
            online_fixture()
        };
        fixture.open("/syn/a.kdbx");
        let target = fixture.core.access_view().target;
        let root = if dropbox { "" } else { "/" };
        let path = if dropbox {
            "/synthetic.kdbx"
        } else {
            "/dav/synthetic.kdbx"
        };
        let file_id = dropbox.then_some("id:synthetic-file");
        http.push(Ok(if dropbox {
            dropbox_list(serde_json::json!([
                {".tag":"file","name":"synthetic.kdbx","path_display":"/synthetic.kdbx","id":"id:synthetic-file","rev":"synthetic-rev1"}
            ]), false)
        } else {
            http_response(207, None, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/dav/synthetic.kdbx</d:href><d:propstat><d:prop><d:resourcetype/><d:getetag>"v1"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)
        }));
        let browse = fixture
            .core
            .browse_remote_folder(&connection, root)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, browse, 150);
        let _pending = if dropbox {
            fixture
                .core
                .reauthorize_dropbox_connection(&connection)
                .unwrap()
        } else {
            fixture
                .core
                .update_webdav_credentials(
                    &connection,
                    Zeroizing::new("synthetic-user".into()),
                    Zeroizing::new("synthetic-password".into()),
                )
                .unwrap()
        };
        let selection = if dropbox {
            dropbox_selection(&connection)
        } else {
            remote_selection(&connection)
        };
        assert!(
            fixture.core.open_remote_vault(selection, 151) == Err(RemoteError::Busy),
            "credential replacement must refuse open before changing the selected vault"
        );
        assert!(
            fixture
                .core
                .open_remote_entry(&connection, path, file_id, 151)
                == Err(RemoteError::Busy)
        );
        assert!(fixture.core.browse_remote_folder(&connection, root) == Err(RemoteError::Busy));
        assert_eq!(fixture.core.access_view().target, target);
    }
    let (mut fixture, http, connection) = dropbox_online_fixture();
    let browse = fixture.core.browse_remote_folder(&connection, "").unwrap();
    let request = next_http(&mut fixture, browse);
    http.push(Ok(http_response(401, None, b"")));
    let _refresh = http.run_task(&fixture.core, request, 152).unwrap();
    assert!(
        fixture.core.reauthorize_dropbox_connection(&connection) == Err(RemoteError::Busy),
        "reauthorization must not overwrite a refresh in flight"
    );
}

#[test]
fn remote_connection_reauthorization_automatically_verifies_updated_credentials() {
    use keeva_core::{AccessPhase, UnavailableReason, VaultSource};
    for dropbox in [false, true] {
        for success in [false, true] {
            let (mut fixture, http, connection) = if dropbox {
                dropbox_online_fixture()
            } else {
                online_fixture()
            };
            let vault = "synthetic-reauth-retry-target";
            let mut record = remote_record(vault, &connection);
            record["source"]["remote_path"] = serde_json::json!("/dav/synthetic.kdbx");
            if dropbox {
                record["source"] = serde_json::to_value(VaultSource::Dropbox {
                    connection_id: connection.clone(),
                    file_id: "id:synthetic-file".into(),
                    path_display: "/synthetic.kdbx".into(),
                })
                .unwrap();
            }
            record["unavailable_reason"] = serde_json::json!("auth_expired");
            write_access(&fixture, vec![record], vec![]);
            restart_auth_expired_target(&mut fixture, &http, dropbox);
            let mut store = if dropbox {
                dropbox_reauthorization_store(&mut fixture, &connection, "synthetic-account")
            } else {
                fixture
                    .core
                    .update_webdav_credentials(
                        &connection,
                        Zeroizing::new("synthetic-updated-user".into()),
                        Zeroizing::new("synthetic-updated-password".into()),
                    )
                    .unwrap()
            };
            let effect = store.effects.pop().unwrap();
            let Effect::KeychainPut { token, .. } = &effect else {
                unreachable!()
            };
            assert!(fixture.core.claim_effect(*token));
            let receipt = keeva_platform::execute_effect(&fixture.platform, effect)
                .0
                .unwrap();
            let completed = fixture.core.report(receipt, 120);
            assert!(
                matches!(
                    completed.effects.as_slice(),
                    [Effect::KeychainGet {
                        interactive: false,
                        ..
                    }]
                ),
                "credential replacement must automatically verify the unavailable target"
            );
            let checking = fixture.core.access_view();
            assert_eq!(checking.phase, AccessPhase::Checking);
            assert_eq!(
                checking.target.unwrap().unavailable_reason,
                Some(UnavailableReason::AuthExpired)
            );
            let original = super::support::synthetic_vault();
            http.push(Ok(if success {
                if dropbox {
                    dropbox_download("synthetic-rev2", &original)
                } else {
                    http_response(200, Some("\"v2\""), &original)
                }
            } else {
                http_response(401, None, b"")
            }));
            // Dropbox allows exactly one refresh after a 401. A rejected refresh keeps auth expired.
            if dropbox && !success {
                http.push(Ok(http_response(
                    400,
                    None,
                    br#"{"error":"invalid_grant"}"#,
                )));
            }
            http.drive(&fixture.core, &mut fixture.platform, completed, 121);
            let verified = fixture.core.access_view();
            assert_eq!(verified.phase, AccessPhase::Locked);
            assert_eq!(
                verified.target.unwrap().unavailable_reason,
                if success {
                    None
                } else {
                    Some(UnavailableReason::AuthExpired)
                }
            );
        }
    }
}

#[test]
fn remote_connection_reauthorization_access_intent_does_not_open_a_local_file_for_remote_sources() {
    use keeva_core::{AccessIntent, UnavailableReason, VaultSource};

    for dropbox in [false, true] {
        let (mut fixture, http, connection) = if dropbox {
            dropbox_online_fixture()
        } else {
            online_fixture()
        };
        let vault = "synthetic-reauthorization-target";
        let mut record = remote_record(vault, &connection);
        record["source"]["remote_path"] = serde_json::json!("/dav/synthetic.kdbx");
        if dropbox {
            record["source"] = serde_json::to_value(VaultSource::Dropbox {
                connection_id: connection.clone(),
                file_id: "id:synthetic-file".into(),
                path_display: "/synthetic.kdbx".into(),
            })
            .unwrap();
        }
        record["unavailable_reason"] = serde_json::json!("auth_expired");
        write_access(&fixture, vec![record], vec![]);
        restart_auth_expired_target(&mut fixture, &http, dropbox);
        assert!(
            fixture
                .core
                .access_view()
                .target
                .as_ref()
                .unwrap()
                .unavailable_reason
                == Some(UnavailableReason::AuthExpired)
        );
        let reply = fixture
            .core
            .submit_access_at(AccessIntent::Reauthorize(vault.into()), 115);
        assert!(
            !reply
                .effects
                .iter()
                .any(|effect| matches!(effect, Effect::PickOpenFile { .. })),
            "remote reauthorization must never replace its source with a local picker"
        );
        if dropbox {
            assert!(matches!(
                reply.effects.as_slice(),
                [Effect::WakeAt { .. }, Effect::OpenWebAuth { .. }]
            ));
        } else {
            assert!(reply.effects.is_empty());
            assert!(
                reply
                    .events
                    .contains(&Event::ConnectionFailed(RemoteError::Unsupported))
            );
        }
    }
    let mut fixture = Fixture::new();
    let vault = fixture.open("/syn/a.kdbx");
    let catalog: serde_json::Value =
        serde_json::from_slice(&std::fs::read(fixture.dir.path().join("access-v2.json")).unwrap())
            .unwrap();
    let mut record = catalog["vaults"][0].clone();
    record["unavailable_reason"] = serde_json::json!("permission_denied");
    write_access(&fixture, vec![record], vec![]);
    fixture.core = Core::new();
    let start = fixture.core.start(fixture.dir.path().into());
    super::support::drive_with(&fixture.core, &mut fixture.platform, start, 114, |effect| {
        match effect {
            Effect::ReadFile { token, .. } => Some(Outcome::FileRead {
                token: *token,
                result: Err(keeva_platform::FileError::PermissionDenied),
            }),
            _ => None,
        }
    });
    assert_eq!(
        fixture
            .core
            .access_view()
            .target
            .unwrap()
            .unavailable_reason,
        Some(UnavailableReason::PermissionDenied)
    );
    let reply = fixture
        .core
        .submit_access_at(AccessIntent::Reauthorize(vault), 115);
    assert!(
        matches!(reply.effects.as_slice(), [Effect::PickOpenFile { .. }]),
        "local source reauthorization must retain its existing file grant flow"
    );
}

#[test]
fn dropbox_target_reauthorize_tracks_checking_phase_through_failure_and_retry() {
    use keeva_core::{AccessIntent, AccessPhase, HttpError, UnavailableReason, VaultSource};

    let (mut fixture, http, connection) = dropbox_online_fixture();
    let vault = "synthetic-dropbox-reauth-phase-target";
    let mut record = remote_record(vault, &connection);
    record["source"] = serde_json::to_value(VaultSource::Dropbox {
        connection_id: connection.clone(),
        file_id: "id:synthetic-file".into(),
        path_display: "/synthetic.kdbx".into(),
    })
    .unwrap();
    record["unavailable_reason"] = serde_json::json!("auth_expired");
    write_access(&fixture, vec![record], vec![]);
    restart_auth_expired_target(&mut fixture, &http, true);

    let initial = fixture.core.access_view();
    assert_eq!(initial.phase, AccessPhase::Locked);
    assert!(initial.recovery.is_some());

    // 1. Failing token exchange transitions Locked -> Checking on Reauthorize, then returns Locked.
    let reauth_fail = fixture
        .core
        .submit_access_at(AccessIntent::Reauthorize(vault.into()), 115);
    assert!(
        reauth_fail.events.contains(&Event::AccessChanged),
        "starting Dropbox target reauthorization must emit AccessChanged"
    );
    let checking_web = fixture.core.access_view();
    assert_eq!(checking_web.phase, AccessPhase::Checking);
    assert!(
        checking_web
            .recovery
            .as_ref()
            .unwrap()
            .actions
            .iter()
            .all(|action| !action.enabled),
        "recovery actions must be disabled while Checking"
    );
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = reauth_fail.effects.as_slice()
    else {
        panic!("Dropbox target reauthorization must schedule wake timer before OpenWebAuth");
    };
    let callback = dropbox_callback(&url::Url::parse(auth_url).unwrap());
    let exchange_fail = fixture.core.report(
        Outcome::WebAuthOpened {
            token: *token,
            result: Ok(Zeroizing::new(callback)),
        },
        116,
    );
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Checking);
    let [exchange_task] = exchange_fail.http_tasks.as_slice() else {
        panic!("valid OAuth callback must queue token exchange");
    };
    http.push_before_send(HttpError::Network);
    let exchange_failed = http
        .run_task(&fixture.core, *exchange_task, 117)
        .expect("non-mutating exchange task must run");
    assert!(
        exchange_failed
            .events
            .contains(&Event::ConnectionFailed(RemoteError::NetworkUnavailable)),
        "network failure during token exchange must emit ConnectionFailed(NetworkUnavailable)"
    );
    let after_fail = fixture.core.access_view();
    assert_eq!(after_fail.phase, AccessPhase::Locked);
    assert_eq!(
        after_fail.target.as_ref().unwrap().unavailable_reason,
        Some(UnavailableReason::AuthExpired)
    );
    assert!(after_fail.recovery.is_some());

    // 2. Full success WebAuth -> Exchange -> Account -> KeychainPut -> Retry keeps Checking until Retry completes.
    let reauth_ok = fixture
        .core
        .submit_access_at(AccessIntent::Reauthorize(vault.into()), 120);
    assert!(reauth_ok.events.contains(&Event::AccessChanged));
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Checking);
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = reauth_ok.effects.as_slice()
    else {
        panic!("Dropbox target reauthorization must schedule wake timer before OpenWebAuth");
    };
    let callback = dropbox_callback(&url::Url::parse(auth_url).unwrap());
    let exchange = fixture.core.report(
        Outcome::WebAuthOpened {
            token: *token,
            result: Ok(Zeroizing::new(callback)),
        },
        121,
    );
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Checking);
    let [exchange_task] = exchange.http_tasks.as_slice() else {
        panic!("valid OAuth callback must queue token exchange");
    };
    http.push(Ok(http_response(
        200,
        None,
        br#"{"access_token":"synthetic-updated-access-token","refresh_token":"synthetic-updated-refresh-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#,
    )));
    let account = http
        .run_task(&fixture.core, *exchange_task, 122)
        .expect("token exchange task must run");
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Checking);
    let [account_task] = account.http_tasks.as_slice() else {
        panic!("token exchange must queue current account verification");
    };
    http.push(Ok(http_response(
        200,
        None,
        br#"{"account_id":"synthetic-account","name":{"display_name":"Updated display name"}}"#,
    )));
    let mut store = http
        .run_task(&fixture.core, *account_task, 123)
        .expect("account verification task must run");
    assert_eq!(
        fixture.core.access_view().phase,
        AccessPhase::Checking,
        "phase must stay Checking while credential KeychainPut is pending"
    );
    assert_eq!(store.effects.len(), 1);
    let effect = store.effects.pop().unwrap();
    let Effect::KeychainPut { token, .. } = &effect else {
        panic!("account verification must persist credentials with KeychainPut");
    };
    assert!(fixture.core.claim_effect(*token));
    let receipt = keeva_platform::execute_effect(&fixture.platform, effect)
        .0
        .unwrap();
    let retry = fixture.core.report(receipt, 124);
    assert!(
        matches!(
            retry.effects.as_slice(),
            [Effect::KeychainGet {
                interactive: false,
                ..
            }]
        ),
        "finish_connection_update must see Locked after pending is taken and trigger Retry"
    );
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Checking);
    let original = super::support::synthetic_vault();
    http.push(Ok(dropbox_download("synthetic-rev2", &original)));
    let retry_events = http.drive(&fixture.core, &mut fixture.platform, retry, 125);
    assert!(retry_events.contains(&Event::RemoteReauthorized { id: connection }));
    let final_view = fixture.core.access_view();
    assert_eq!(final_view.phase, AccessPhase::Locked);
    assert_eq!(final_view.target.as_ref().unwrap().unavailable_reason, None);
    assert_eq!(final_view.recovery, None);
}

#[test]
fn connection_creation_automatically_requests_root_browse_after_durable_store() {
    let fixture = Fixture::new();
    let begin = add(&fixture.core);
    let effect = begin.effects.into_iter().next().unwrap();
    let Effect::KeychainPut { token, .. } = &effect else {
        panic!("a new connection must persist its credential first");
    };
    assert!(fixture.core.claim_effect(*token));
    let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, effect);
    let completed = fixture.core.report(outcome.unwrap(), 10);
    assert!(completed.events.contains(&Event::ConnectionsChanged));
    assert_eq!(fixture.core.list_connections().len(), 1);
    assert!(
        completed.effects.iter().any(|effect| matches!(
            effect,
            Effect::KeychainGet {
                interactive: false,
                ..
            }
        )),
        "a durable new connection must automatically begin its root browse credential read"
    );
}

#[test]
fn automatic_root_discovery_failure_keeps_the_durable_connection_and_credential() {
    use keeva_core::HttpError;
    for dropbox in [false, true] {
        let mut fixture = if dropbox {
            dropbox_fixture()
        } else {
            Fixture::new()
        };
        let http = super::support::FakeHttp::default();
        let begin = if dropbox {
            let (token, authorization) = dropbox_authorization(&fixture);
            http.push(Ok(http_response(200, None, br#"{"access_token":"synthetic-access-token","refresh_token":"synthetic-refresh-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)));
            http.push(Ok(http_response(200, None, br#"{"account_id":"synthetic-account","name":{"display_name":"Synthetic Dropbox"}}"#)));
            fixture.core.report(
                Outcome::WebAuthOpened {
                    token,
                    result: Ok(Zeroizing::new(dropbox_callback(&authorization))),
                },
                10,
            )
        } else {
            add(&fixture.core)
        };
        http.push_before_send(HttpError::Network);
        let events = http.drive(&fixture.core, &mut fixture.platform, begin, 10);
        assert!(events.contains(&Event::ConnectionsChanged));
        assert!(
            events.contains(&Event::RemoteBrowseFailed(RemoteError::NetworkUnavailable)),
            "root discovery failure must be reported separately from connection persistence"
        );
        assert_eq!(fixture.core.list_connections().len(), 1);
        let id = fixture.core.list_connections()[0].id.clone();
        let account = format!("remote-connection-v1:{id}");
        assert!(fixture.platform.keychain().contains_key(&account));
        fixture.restart();
        assert!(
            fixture
                .core
                .list_connections()
                .iter()
                .any(|record| record.id == id)
        );
        assert!(
            fixture.platform.keychain().contains_key(&account),
            "restart sweep must retain credentials after discovery fails"
        );
    }
}

#[test]
fn disabled_dropbox_hides_access_and_connection_records_without_deleting_them() {
    use keeva_core::{CreateDestination, VaultSourceKind};
    let (mut fixture, http, _, _) = dropbox_unlocked();
    let vault_id = fixture.core.access_view().target.unwrap().id;
    let connection = fixture.core.list_connections()[0].id.clone();
    let account = format!("remote-connection-v1:{connection}");
    fixture.run(fixture.core.lock());
    http.push(Ok(dropbox_list(serde_json::json!([
        {".tag":"folder","name":"Nested","path_display":"/Nested","id":"id:folder"},
        {".tag":"file","name":"synthetic.kdbx","path_display":"/synthetic.kdbx","id":"id:synthetic-file","rev":"synthetic-rev1"}
    ]), false)));
    let browse = fixture.core.browse_remote_folder(&connection, "").unwrap();
    http.drive(&fixture.core, &mut fixture.platform, browse, 102);
    let entries = fixture.core.remote_browse().unwrap().entries;
    assert_eq!(entries[0].kind, keeva_core::remote::RemoteEntryKind::Vault);
    assert_eq!(entries[1].kind, keeva_core::remote::RemoteEntryKind::Folder);
    let pending = fixture.core.begin_dropbox_auth().unwrap();
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = pending.effects.as_slice()
    else {
        panic!("Dropbox authorization must schedule wake timer before a web session");
    };
    let old_token = *token;
    let callback = dropbox_callback(&url::Url::parse(auth_url).unwrap());
    let disabled = fixture.core.set_custom_dropbox_app_key(None).unwrap();
    fixture.run(disabled);
    assert!(!fixture.core.is_dropbox_enabled());
    assert!(fixture.core.list_connections().is_empty());
    assert!(fixture.core.remote_browse().is_none());
    let view = fixture.core.access_view();
    assert!(view.target.is_none());
    assert!(
        view.recent
            .iter()
            .all(|vault| vault.source_kind != VaultSourceKind::Dropbox)
    );
    assert!(matches!(
        fixture.core.begin_dropbox_auth(),
        Err(RemoteError::DropboxNotConfigured)
    ));
    assert!(matches!(
        fixture.core.reauthorize_dropbox_connection(&connection),
        Err(RemoteError::DropboxNotConfigured)
    ));
    assert!(matches!(
        fixture.core.browse_remote_folder(&connection, ""),
        Err(RemoteError::DropboxNotConfigured)
    ));
    assert!(matches!(
        fixture
            .core
            .open_remote_vault(dropbox_selection(&connection), 103),
        Err(RemoteError::DropboxNotConfigured)
    ));
    assert!(matches!(
        fixture.core.open_offline_cache(&vault_id, 103),
        Err(RemoteError::DropboxNotConfigured)
    ));
    let create = fixture.core.create_vault_at(
        "Synthetic new",
        super::support::PASSWORD,
        false,
        CreateDestination::Remote {
            connection_id: connection.clone(),
            folder_path: "/".into(),
        },
    );
    assert!(create.effects.is_empty());
    assert!(
        create
            .events
            .iter()
            .any(|event| matches!(event, Event::CreateFailed { .. }))
    );
    let late = fixture.core.report(
        Outcome::WebAuthOpened {
            token: old_token,
            result: Ok(Zeroizing::new(callback)),
        },
        103,
    );
    assert!(
        late.effects.is_empty(),
        "disabled authorization must not exchange its late callback"
    );
    fixture.restart();
    assert!(fixture.core.list_connections().is_empty());
    assert!(
        fixture
            .core
            .access_view()
            .recent
            .iter()
            .all(|vault| vault.source_kind != VaultSourceKind::Dropbox)
    );
    assert!(
        fixture.platform.keychain().contains_key(&account),
        "OFF startup sweep must retain stored Dropbox credentials"
    );
    let enabled = fixture
        .core
        .set_custom_dropbox_app_key(Some("synthetic-client-id"))
        .unwrap();
    fixture.run(enabled);
    assert!(
        fixture
            .core
            .list_connections()
            .iter()
            .any(|record| record.id == connection)
    );
    assert!(
        fixture
            .core
            .access_view()
            .recent
            .iter()
            .any(|record| record.id == vault_id),
        "reenabling Dropbox must restore the same durable recent record"
    );
}

#[test]
fn unlocked_dropbox_vault_rejects_changing_effective_key_without_losing_its_draft() {
    use keepass::db::fields;
    use keeva_core::{DropboxSupportError, draft, workspace::Scope};
    let (mut fixture, _, session, _) = dropbox_unlocked();
    let entry = super::support::entries(&fixture.core, &session, &Scope::All)
        .unwrap()
        .remove(0);
    let draft = fixture
        .core
        .begin_draft(&session, draft::Target::Existing(entry.id))
        .unwrap();
    let edited = fixture
        .core
        .update_draft(
            &session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Synthetic preserved draft".into()),
                edit_group: None,
            },
        )
        .unwrap();
    assert!(edited.dirty);
    assert!(fixture.core.has_unlocked_dropbox_vault());
    for change in [None, Some("synthetic-different-client-id")] {
        assert!(matches!(
            fixture.core.set_custom_dropbox_app_key(change),
            Err(DropboxSupportError::ActiveDropboxVault)
        ));
    }
    let noop = fixture
        .core
        .set_custom_dropbox_app_key(Some("  synthetic-client-id  "))
        .unwrap();
    fixture.run(noop);
    assert!(fixture.core.is_dropbox_enabled());
    assert!(fixture.core.has_unlocked_dropbox_vault());
    let retained = fixture.core.resume_draft(&session).unwrap().unwrap();
    assert!(
        retained == edited,
        "a rejected key change or no-op key save must preserve the same unsaved draft"
    );
}

#[test]
fn changing_effective_dropbox_app_key_clears_cached_tokens_and_revokes_inflight_auth() {
    use keeva_platform::{KeychainPolicy, Platform as _};

    fn begin_web_auth(
        fixture: &Fixture,
        expected_client_id: &str,
    ) -> (keeva_platform::Token, url::Url) {
        let reply = fixture.core.begin_dropbox_auth().unwrap();
        let [
            Effect::WakeAt { .. },
            Effect::OpenWebAuth {
                token, auth_url, ..
            },
        ] = reply.effects.as_slice()
        else {
            panic!("Dropbox authorization must schedule wake timer before OpenWebAuth");
        };
        let parsed = url::Url::parse(auth_url).unwrap();
        assert_eq!(
            parsed
                .query_pairs()
                .find(|(k, _)| k == "client_id")
                .map(|(_, v)| v.into_owned())
                .as_deref(),
            Some(expected_client_id)
        );
        (*token, parsed)
    }

    let mut fixture = Fixture::with_config(keeva_core::CoreConfig {
        dropbox_client_id: Some("synthetic-builtin-id".into()),
    });
    let initial_proj = fixture.core.settings_projection();
    assert!(initial_proj.has_builtin_dropbox_app_key);
    assert!(initial_proj.dropbox_enabled);
    assert!(initial_proj.custom_dropbox_app_key.is_none());
    assert!(initial_proj.can_change_dropbox_app_key);
    assert!(!initial_proj.can_reset_dropbox_app_key);
    assert!(fixture.core.has_builtin_dropbox_app_key());
    assert!(fixture.core.is_dropbox_enabled());
    assert!(fixture.core.custom_dropbox_app_key().is_none());

    let (token, authorization) = begin_web_auth(&fixture, "synthetic-builtin-id");
    let reply = fixture.core.report(
        Outcome::WebAuthOpened {
            token,
            result: Ok(Zeroizing::new(dropbox_callback(&authorization))),
        },
        100,
    );
    let http = super::support::FakeHttp::default();
    http.push(Ok(http_response(
        200,
        None,
        br#"{"access_token":"synthetic-builtin-token","refresh_token":"synthetic-refresh-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#,
    )));
    http.push(Ok(http_response(
        200,
        None,
        br#"{"account_id":"synthetic-account","name":{"display_name":"Synthetic Dropbox"}}"#,
    )));
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    let events = http.drive(&fixture.core, &mut fixture.platform, reply, 100);
    assert!(events.contains(&Event::ConnectionsChanged));
    assert!(fixture.core.remote_browse().is_some());
    let connection = fixture.core.list_connections()[0].id.clone();
    let account = format!("remote-connection-v1:{connection}");

    // Update Keychain secret behind the cache. No-op key save (effective key unchanged) keeps cache.
    fixture
        .platform
        .keychain_put(
            &account,
            br#"{"access_token":"synthetic-keychain-token","refresh_token":"synthetic-refresh-token","expires_at_ms":14500000}"#,
            KeychainPolicy::WhenUnlockedThisDeviceOnly,
            None,
        )
        .unwrap();
    let noop = fixture.core.set_custom_dropbox_app_key(None).unwrap();
    fixture.run(noop);
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    let cached_browse = fixture.core.browse_remote_folder(&connection, "").unwrap();
    http.drive(&fixture.core, &mut fixture.platform, cached_browse, 102);
    let last_auth = http
        .last_request()
        .unwrap()
        .header("authorization")
        .unwrap()
        .to_owned();
    assert_eq!(last_auth, "Bearer synthetic-builtin-token");

    // Start an in-flight auth under built-in key, then override with a custom key.
    let (stale_auth_token, stale_auth_url) = begin_web_auth(&fixture, "synthetic-builtin-id");
    let stale_callback = dropbox_callback(&stale_auth_url);
    let switched = fixture
        .core
        .set_custom_dropbox_app_key(Some("  synthetic-custom-id  "))
        .unwrap();
    fixture.run(switched);
    let switched_proj = fixture.core.settings_projection();
    assert!(switched_proj.dropbox_enabled);
    assert!(switched_proj.has_builtin_dropbox_app_key);
    assert_eq!(
        switched_proj.custom_dropbox_app_key.as_deref(),
        Some("synthetic-custom-id")
    );
    assert!(switched_proj.can_change_dropbox_app_key);
    assert!(switched_proj.can_reset_dropbox_app_key);
    assert_eq!(
        fixture.core.custom_dropbox_app_key().as_deref(),
        Some("synthetic-custom-id")
    );
    assert!(
        fixture.core.remote_browse().is_none(),
        "changing effective key must clear active browse state"
    );
    let late = fixture.core.report(
        Outcome::WebAuthOpened {
            token: stale_auth_token,
            result: Ok(Zeroizing::new(stale_callback)),
        },
        103,
    );
    assert!(
        late.effects.is_empty() && late.http_tasks.is_empty(),
        "in-flight auth bound to old client_id must be revoked when effective key changes"
    );
    let (custom_auth_token, _) = begin_web_auth(&fixture, "synthetic-custom-id");
    let cancelled = fixture.core.report(
        Outcome::WebAuthOpened {
            token: custom_auth_token,
            result: Err(keeva_core::WebAuthError::Cancelled),
        },
        103,
    );
    assert!(cancelled.events.contains(&Event::DropboxAuthCancelled));

    // Next browse must have evicted the cached built-in token, reload Keychain, and refresh with custom client_id.
    http.push(Ok(http_response(401, None, b"")));
    http.push(Ok(http_response(
        200,
        None,
        br#"{"access_token":"synthetic-refreshed-custom-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#,
    )));
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    let after_switch = fixture.core.browse_remote_folder(&connection, "").unwrap();
    http.drive(&fixture.core, &mut fixture.platform, after_switch, 104);
    let recorded = http.requests();
    let len = recorded.len();
    let initial_try_auth = recorded[len - 3].header("authorization").unwrap();
    assert_eq!(
        initial_try_auth, "Bearer synthetic-keychain-token",
        "effective key change must clear state.remote.credentials cache"
    );
    let refresh_body = std::str::from_utf8(&recorded[len - 2].body).unwrap();
    assert!(
        refresh_body.contains("client_id=synthetic-custom-id"),
        "token refresh must use the new custom client_id"
    );

    // Clearing custom override falls back to built-in key and clears the custom-refreshed cache entry too.
    fixture
        .platform
        .keychain_put(
            &account,
            br#"{"access_token":"synthetic-fallback-keychain-token","refresh_token":"synthetic-refresh-token","expires_at_ms":14500000}"#,
            KeychainPolicy::WhenUnlockedThisDeviceOnly,
            None,
        )
        .unwrap();
    let cleared = fixture
        .core
        .set_custom_dropbox_app_key(Some("   "))
        .unwrap();
    fixture.run(cleared);
    let cleared_proj = fixture.core.settings_projection();
    assert!(cleared_proj.dropbox_enabled);
    assert!(cleared_proj.has_builtin_dropbox_app_key);
    assert!(cleared_proj.custom_dropbox_app_key.is_none());
    assert!(cleared_proj.can_change_dropbox_app_key);
    assert!(!cleared_proj.can_reset_dropbox_app_key);
    assert!(fixture.core.custom_dropbox_app_key().is_none());
    let (fallback_auth_token, _) = begin_web_auth(&fixture, "synthetic-builtin-id");
    let cancelled = fixture.core.report(
        Outcome::WebAuthOpened {
            token: fallback_auth_token,
            result: Err(keeva_core::WebAuthError::Cancelled),
        },
        104,
    );
    assert!(cancelled.events.contains(&Event::DropboxAuthCancelled));
    http.push(Ok(dropbox_list(serde_json::json!([]), false)));
    let after_clear = fixture.core.browse_remote_folder(&connection, "").unwrap();
    http.drive(&fixture.core, &mut fixture.platform, after_clear, 105);
    let fallback_auth = http
        .last_request()
        .unwrap()
        .header("authorization")
        .unwrap()
        .to_owned();
    assert_eq!(fallback_auth, "Bearer synthetic-fallback-keychain-token");
}

#[test]
fn disabled_dropbox_revokes_late_local_key_reads_even_after_reenabling() {
    use keeva_core::{AccessIntent, AccessPhase};
    for reenable in [false, true] {
        let (mut fixture, vault_id) = composite_cache_source_fixture(true);
        let temporary_key = fixture
            .platform
            .references()
            .iter()
            .find(|(_, path)| path.as_str() == "/syn/cache.keyx")
            .map(|(reference, _)| reference.clone())
            .unwrap();
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: vault_id.into(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            20,
        );
        let effect = unlock
            .effects
            .into_iter()
            .find(|effect| matches!(effect, Effect::ReadFile { .. }))
            .expect("Dropbox cache composite unlock must read its local key");
        let (outcome, _) = keeva_platform::execute_effect(&fixture.platform, effect);
        let disabled = fixture.core.set_custom_dropbox_app_key(None).unwrap();
        fixture.run(disabled);
        if reenable {
            let enabled = fixture
                .core
                .set_custom_dropbox_app_key(Some("synthetic-client-id"))
                .unwrap();
            fixture.run(enabled);
        }
        let late = fixture.core.report(outcome.unwrap(), 30);
        assert!(
            !late.events.contains(&Event::Unlocked),
            "disabled local key read must not publish an old Dropbox workspace"
        );
        assert!(late.effects.iter().any(|effect| matches!(effect, Effect::ReleaseReference { reference } if reference == &temporary_key)),
            "the late revoked key receipt must release its unpublished local reference");
        fixture.run(late);
        assert!(fixture.core.access_view().phase != AccessPhase::Unlocked);
        assert!(!fixture.platform.references().contains_key(&temporary_key));
    }
}

/// A live in-memory Dropbox credential replaces the Keychain read. Lock evicts it.
#[test]
fn dropbox_browse_reads_keychain_only_when_no_live_credential_is_cached() {
    let (mut fixture, http, connection) = dropbox_online_fixture();
    let browse = |fixture: &mut Fixture, http: &super::support::FakeHttp| {
        http.push(Ok(dropbox_list(serde_json::json!([]), false)));
        let reply = fixture.core.browse_remote_folder(&connection, "").unwrap();
        let first = matches!(
            reply.effects.as_slice(),
            [Effect::KeychainGet {
                interactive: false,
                ..
            }]
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, reply, 200);
        assert!(
            events
                .iter()
                .any(|event| matches!(event, Event::RemoteBrowseChanged)),
            "browse must publish"
        );
        first
    };
    // The first browse after the connection flow may or may not hold a credential.
    let _ = browse(&mut fixture, &http);
    assert!(
        !browse(&mut fixture, &http),
        "a cached credential must skip the Keychain read"
    );
    fixture.run(fixture.core.lock());
    assert!(
        browse(&mut fixture, &http),
        "lock must evict the cached credential"
    );
    assert!(
        !browse(&mut fixture, &http),
        "the credential is cached again after the Keychain read"
    );
}

#[test]
fn slice12c_remote_open_and_unlock_executes_single_remote_get() {
    use keeva_core::HttpMethod;
    let (_fixture, http, _session, _original) = remote_unlocked();
    assert_eq!(
        http.count(HttpMethod::Get),
        1,
        "remote inspect followed by password unlock must execute only one GET"
    );
}

fn synthetic_vault_with_title(title: &str, key: Option<&[u8]>) -> Vec<u8> {
    use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, title);
        entry.set_protected(fields::PASSWORD, super::support::SENTINEL);
    }
    let mut credential = DatabaseKey::new().with_password(super::support::PASSWORD);
    if let Some(key_bytes) = key {
        credential = credential.with_keyfile(&mut &*key_bytes).unwrap();
    }
    let mut bytes = Vec::new();
    db.save(&mut bytes, credential).unwrap();
    bytes
}

fn remote_download_count(http: &super::support::FakeHttp, dropbox: bool) -> usize {
    if dropbox {
        http.requests()
            .into_iter()
            .filter(|request| request.url.as_str().ends_with("/2/files/download"))
            .count()
    } else {
        http.count(keeva_core::HttpMethod::Get)
    }
}

fn remote_upload_count(http: &super::support::FakeHttp, dropbox: bool) -> usize {
    if dropbox {
        http.requests()
            .into_iter()
            .filter(|request| request.url.as_str().ends_with("/2/files/upload"))
            .count()
    } else {
        http.count(keeva_core::HttpMethod::Put)
    }
}

fn remote_download_response(
    dropbox: bool,
    version: &str,
    bytes: &[u8],
) -> keeva_core::HttpResponse {
    if dropbox {
        dropbox_download(version, bytes)
    } else {
        http_response(200, Some(version), bytes)
    }
}

fn remote_version_label(dropbox: bool, tag: &str) -> String {
    if dropbox {
        format!("synthetic-rev-{tag}")
    } else {
        format!("\"{tag}\"")
    }
}

fn remote_entry_title(core: &Core, session: &str) -> Option<String> {
    super::support::entries(core, session, &keeva_core::workspace::Scope::All)
        .unwrap()
        .remove(0)
        .title
}

fn online_source_fixture(
    dropbox: bool,
) -> (
    Fixture,
    super::support::FakeHttp,
    String,
    keeva_core::remote::SourceSelection,
) {
    if dropbox {
        let (fixture, http, connection) = dropbox_online_fixture();
        let selection = dropbox_selection(&connection);
        (fixture, http, connection, selection)
    } else {
        let (fixture, http, connection) = online_fixture();
        let selection = remote_selection(&connection);
        (fixture, http, connection, selection)
    }
}

#[test]
fn slice12c_open_entry_restart_and_retry_unlock_with_single_download() {
    use keeva_core::http::HttpError;
    use keeva_core::{AccessIntent, AccessPhase, UnavailableReason};

    for dropbox in [false, true] {
        let (mut fixture, http, connection, selection) = online_source_fixture(dropbox);

        // 1. open_remote_vault -> UnlockWithPassword uses 1 download.
        let v1 = synthetic_vault_with_title("Synthetic v1", None);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 100).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 100);
        let id = fixture.core.access_view().target.unwrap().id;
        assert_eq!(remote_download_count(&http, dropbox), 1);

        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            101,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 101);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), 1);
        let start = fixture.core.workspace_start(1).unwrap();
        assert!(start.write_restriction.is_none());
        assert_eq!(
            remote_entry_title(&fixture.core, &start.session).as_deref(),
            Some("Synthetic v1")
        );

        // 2. open_remote_entry -> UnlockWithPassword uses 1 download.
        fixture.run(fixture.core.lock());
        let root = if dropbox { "" } else { "/" };
        let path = if dropbox {
            "/synthetic.kdbx"
        } else {
            "/dav/synthetic.kdbx"
        };
        let file_id = dropbox.then_some("id:synthetic-file");
        http.push(Ok(if dropbox {
            dropbox_list(
                serde_json::json!([
                    {".tag":"file","name":"synthetic.kdbx","path_display":"/synthetic.kdbx","id":"id:synthetic-file","rev":"synthetic-rev-v2"}
                ]),
                false,
            )
        } else {
            http_response(207, None, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/dav/synthetic.kdbx</d:href><d:propstat><d:prop><d:resourcetype/><d:getetag>"v2"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)
        }));
        let browse = fixture
            .core
            .browse_remote_folder(&connection, root)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, browse, 105);

        let before = remote_download_count(&http, dropbox);
        let v2 = synthetic_vault_with_title("Synthetic v2", None);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let open_entry = fixture
            .core
            .open_remote_entry(&connection, path, file_id, 106)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open_entry, 106);
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            107,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 107);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v2")
        );

        // 3. Restart (Core::start) -> UnlockWithPassword uses 1 download.
        fixture.run(fixture.core.shutdown());
        fixture.core = Core::with_config(fixture.config.clone());
        let before = remote_download_count(&http, dropbox);
        let v3 = synthetic_vault_with_title("Synthetic v3", None);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v3"),
            &v3,
        )));
        let started = fixture.core.start(fixture.dir.path().to_owned());
        http.drive(&fixture.core, &mut fixture.platform, started, 120);
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            121,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 121);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v3")
        );

        // 4. Retry -> UnlockWithPassword uses 1 download.
        fixture.run(fixture.core.shutdown());
        fixture.core = Core::with_config(fixture.config.clone());
        http.push_before_send(HttpError::Network);
        let started = fixture.core.start(fixture.dir.path().to_owned());
        http.drive(&fixture.core, &mut fixture.platform, started, 130);
        assert_eq!(
            fixture
                .core
                .access_view()
                .target
                .unwrap()
                .unavailable_reason,
            Some(UnavailableReason::NetworkUnavailable)
        );
        let before = remote_download_count(&http, dropbox);
        let v4 = synthetic_vault_with_title("Synthetic v4", None);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v4"),
            &v4,
        )));
        let retry = fixture
            .core
            .submit_access_at(AccessIntent::Retry(id.clone()), 131);
        http.drive(&fixture.core, &mut fixture.platform, retry, 131);
        assert!(
            fixture
                .core
                .access_view()
                .target
                .unwrap()
                .unavailable_reason
                .is_none()
        );
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            132,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 132);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v4")
        );
    }
}

#[test]
fn slice12c_keyfile_and_quick_unlock_reuse_same_epoch_inspect_with_single_download() {
    use keeva_core::{AccessActionKind, AccessIntent, AccessPhase};

    for dropbox in [false, true] {
        // Part A: local key file chosen after inspect + persisted across restart.
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        let key = [11u8; 32];
        fixture.platform.add_file("/syn/slice12c.key", &key, false);
        let key_vault = synthetic_vault_with_title("Synthetic key vault", Some(&key));
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "key-v1"),
            &key_vault,
        )));
        let open = fixture.core.open_remote_vault(selection, 200).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 200);
        let id = fixture.core.access_view().target.unwrap().id;
        fixture.platform.set_next_open(Some("/syn/slice12c.key"));
        fixture.run(
            fixture
                .core
                .submit_access_at(AccessIntent::ChooseKeyFile(id.clone()), 200),
        );
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            201,
        );
        assert!(unlock.http_tasks.is_empty());
        assert!(matches!(
            unlock.effects.as_slice(),
            [Effect::ReadFile { .. }]
        ));
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 201);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), 1);

        fixture.run(fixture.core.shutdown());
        fixture.core = Core::with_config(fixture.config.clone());
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "key-v2"),
            &key_vault,
        )));
        let started = fixture.core.start(fixture.dir.path().to_owned());
        http.drive(&fixture.core, &mut fixture.platform, started, 202);
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            203,
        );
        assert!(unlock.http_tasks.is_empty());
        assert!(matches!(
            unlock.effects.as_slice(),
            [Effect::ReadFile { .. }]
        ));
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 203);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);

        // Part B: QuickUnlock out-of-lock KDF reuse and cancelled QuickUnlock password fallback.
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        let quick_vault = synthetic_vault_with_title("Synthetic quick vault", None);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "q1"),
            &quick_vault,
        )));
        let open = fixture
            .core
            .open_remote_vault(selection.clone(), 210)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 210);
        let id = fixture.core.access_view().target.unwrap().id;
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            211,
        );
        http.drive(&fixture.core, &mut fixture.platform, unlock, 211);
        fixture.run(fixture.core.set_quick_unlock(&id, true, 211));
        fixture.run(fixture.core.lock());

        // Cancelled QuickUnlock must preserve inspect buffer for single-GET password fallback.
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "q2"),
            &quick_vault,
        )));
        let open = fixture
            .core
            .open_remote_vault(selection.clone(), 212)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 212);
        assert!(
            fixture
                .core
                .access_view()
                .actions
                .iter()
                .any(|action| action.kind == AccessActionKind::QuickUnlock && action.enabled)
        );
        let quick = fixture
            .core
            .submit_access_at(AccessIntent::QuickUnlock(id.clone()), 213);
        super::support::drive_with(&fixture.core, &mut fixture.platform, quick, 213, |effect| {
            match effect {
                Effect::KeychainGet {
                    token,
                    interactive: true,
                    ..
                } => Some(Outcome::KeychainRead {
                    token: *token,
                    result: Err(KeychainError::Cancelled),
                }),
                _ => None,
            }
        });
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
        let fallback = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            214,
        );
        assert!(fallback.http_tasks.is_empty());
        let events = http.drive(&fixture.core, &mut fixture.platform, fallback, 214);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);

        // QuickUnlock completion reuses same-epoch inspect with 0 extra downloads.
        fixture.run(fixture.core.lock());
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "q3"),
            &quick_vault,
        )));
        let open = fixture.core.open_remote_vault(selection, 215).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 215);
        let quick = fixture
            .core
            .submit_access_at(AccessIntent::QuickUnlock(id), 216);
        assert!(quick.http_tasks.is_empty());
        assert!(matches!(
            quick.effects.as_slice(),
            [Effect::KeychainGet {
                interactive: true,
                ..
            }]
        ));
        let events = http.drive(&fixture.core, &mut fixture.platform, quick, 216);
        assert_eq!(fixture.platform.last_interactive(), Some(true));
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic quick vault")
        );
    }
}

#[test]
fn slice12c_wrong_password_consumes_inspect_once_and_forces_fresh_download() {
    use keeva_core::{AccessIntent, AccessIssueKind, AccessPhase, OpenError, ReadError};

    for dropbox in [false, true] {
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        let v1 = synthetic_vault_with_title("Synthetic auth", None);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 300).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 300);
        let id = fixture.core.access_view().target.unwrap().id;
        assert_eq!(remote_download_count(&http, dropbox), 1);

        let wrong = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.clone(),
                secret: Zeroizing::new("synthetic-wrong-password".into()),
            },
            301,
        );
        assert!(wrong.http_tasks.is_empty());
        http.drive(&fixture.core, &mut fixture.platform, wrong, 301);
        let view = fixture.core.access_view();
        assert_eq!(view.phase, AccessPhase::Locked);
        assert_eq!(
            view.issue.unwrap().kind,
            AccessIssueKind::Password(OpenError::Read(ReadError::WrongPassword))
        );
        assert_eq!(
            remote_download_count(&http, dropbox),
            1,
            "first unlock attempt must consume the single-use inspect buffer"
        );

        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let retry = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            302,
        );
        assert!(
            !retry.http_tasks.is_empty() || !retry.effects.is_empty(),
            "after failed unlock consumed inspect bytes, next unlock must fetch fresh"
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, retry, 302);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), 2);
    }
}

#[test]
fn slice12c_inspect_invalidation_on_lock_switch_offline_reload_disable_and_shutdown() {
    use keeva_core::http::HttpError;
    use keeva_core::workspace::WriteRestriction;
    use keeva_core::{AccessIntent, save};

    let v1 = synthetic_vault_with_title("Synthetic v1", None);
    let v2 = synthetic_vault_with_title("Synthetic v2", None);

    for dropbox in [false, true] {
        // 1. lock invalidation
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture
            .core
            .open_remote_vault(selection.clone(), 400)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 400);
        let id = fixture.core.access_view().target.unwrap().id;
        fixture.run(fixture.core.lock());
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            401,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 401);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), 2);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v2")
        );

        // 2. switch invalidation
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        let local_id = fixture.open("/syn/a.kdbx");
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 410).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 410);
        let remote_id = fixture.core.access_view().target.unwrap().id;
        fixture.run(
            fixture
                .core
                .submit_access_at(AccessIntent::SelectRecent(local_id), 410),
        );
        fixture.run(
            fixture
                .core
                .submit_access_at(AccessIntent::SelectRecent(remote_id.clone()), 410),
        );
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            411,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 411);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), 2);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v2")
        );

        // 3. open_offline_cache invalidation
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture
            .core
            .open_remote_vault(selection.clone(), 420)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 420);
        let remote_id = fixture.core.access_view().target.unwrap().id;
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            421,
        );
        http.drive(&fixture.core, &mut fixture.platform, unlock, 421);
        fixture.run(fixture.core.lock());
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let open = fixture.core.open_remote_vault(selection, 422).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 422);
        fixture.run(fixture.core.open_offline_cache(&remote_id, 423).unwrap());
        let offline_unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            424,
        );
        assert!(offline_unlock.http_tasks.is_empty());
        let events = http.drive(&fixture.core, &mut fixture.platform, offline_unlock, 424);
        assert!(events.contains(&Event::Unlocked));
        let view = fixture.core.workspace_start(1).unwrap();
        assert_eq!(view.write_restriction, Some(WriteRestriction::OfflineCache));
        assert_eq!(
            remote_entry_title(&fixture.core, &view.session).as_deref(),
            Some("Synthetic v1")
        );
        fixture.run(fixture.core.lock());
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let online_unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            425,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, online_unlock, 425);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let view = fixture.core.workspace_start(1).unwrap();
        assert!(view.write_restriction.is_none());
        assert_eq!(
            remote_entry_title(&fixture.core, &view.session).as_deref(),
            Some("Synthetic v2")
        );

        // 4. reload_after_save_block (success reuses 1 GET; failure invalidates prior inspect)
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 430).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 430);
        let remote_id = fixture.core.access_view().target.unwrap().id;
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            431,
        );
        http.drive(&fixture.core, &mut fixture.platform, unlock, 431);
        let session = fixture.core.workspace_start(1).unwrap().session;
        let revision = remote_edit(&fixture.core, &session);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        http.push(Ok(if dropbox {
            http_response(
                409,
                None,
                br#"{"error":{".tag":"path","reason":{".tag":"conflict","conflict":{".tag":"file"}}}}"#,
            )
        } else {
            http_response(412, None, b"")
        }));
        let save_reply = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, save_reply, 432);
        assert!(events.contains(&Event::Save(save::Event::Failed(
            save::Error::ExternalModification
        ))));
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let reload = fixture.core.reload_after_save_block(&session).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, reload, 433);
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            434,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 434);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v2")
        );

        let revision = remote_edit(&fixture.core, &session);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        http.push(Ok(if dropbox {
            http_response(
                409,
                None,
                br#"{"error":{".tag":"path","reason":{".tag":"conflict","conflict":{".tag":"file"}}}}"#,
            )
        } else {
            http_response(412, None, b"")
        }));
        let save_reply = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        http.drive(&fixture.core, &mut fixture.platform, save_reply, 435);
        http.push_before_send(HttpError::Network);
        let failed_reload = fixture.core.reload_after_save_block(&session).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, failed_reload, 436);
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let retry = fixture
            .core
            .submit_access_at(AccessIntent::Retry(remote_id.clone()), 437);
        http.drive(&fixture.core, &mut fixture.platform, retry, 437);
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            438,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 438);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v1")
        );

        // 5. shutdown invalidation + restart single-GET
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 440).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 440);
        let remote_id = fixture.core.access_view().target.unwrap().id;
        fixture.run(fixture.core.shutdown());
        fixture.core = Core::with_config(fixture.config.clone());
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let started = fixture.core.start(fixture.dir.path().to_owned());
        http.drive(&fixture.core, &mut fixture.platform, started, 441);
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            442,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 442);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v2")
        );

        // 6. in-flight FakeHttp::hook revocation never installs stale inspect bytes
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 450).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 450);
        let remote_id = fixture.core.access_view().target.unwrap().id;
        fixture.run(fixture.core.lock());
        fixture.run(fixture.core.shutdown());
        fixture.core = Core::with_config(fixture.config.clone());
        http.push_before_send(HttpError::Network);
        let started = fixture.core.start(fixture.dir.path().to_owned());
        http.drive(&fixture.core, &mut fixture.platform, started, 451);
        let retry = fixture
            .core
            .submit_access_at(AccessIntent::Retry(remote_id.clone()), 452);
        let retry_task = next_http(&mut fixture, retry);
        let revoke_reply = std::sync::Mutex::new(None);
        let transport = http.hook(|_| {
            *revoke_reply.lock().unwrap() = Some(fixture.core.lock());
            Ok(super::support::FakeHttp::into_wire(
                remote_download_response(dropbox, &remote_version_label(dropbox, "v1"), &v1),
            ))
        });
        let late = fixture
            .core
            .run_http_task(retry_task.token, &transport, 453);
        fixture.run(revoke_reply.into_inner().unwrap().unwrap());
        assert!(late.effects.is_empty() && late.http_tasks.is_empty() && late.events.is_empty());
        let before = remote_download_count(&http, dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let retry2 = fixture
            .core
            .submit_access_at(AccessIntent::Retry(remote_id.clone()), 454);
        http.drive(&fixture.core, &mut fixture.platform, retry2, 454);
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            455,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 455);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), before + 1);
        let session = fixture.core.workspace_start(1).unwrap().session;
        assert_eq!(
            remote_entry_title(&fixture.core, &session).as_deref(),
            Some("Synthetic v2")
        );
    }

    // 7. Dropbox disable invalidation
    let (mut fixture, http, _, selection) = online_source_fixture(true);
    http.push(Ok(remote_download_response(
        true,
        &remote_version_label(true, "v1"),
        &v1,
    )));
    let open = fixture.core.open_remote_vault(selection, 460).unwrap();
    http.drive(&fixture.core, &mut fixture.platform, open, 460);
    let remote_id = fixture.core.access_view().target.unwrap().id;
    fixture.run(fixture.core.set_custom_dropbox_app_key(None).unwrap());
    fixture.run(
        fixture
            .core
            .set_custom_dropbox_app_key(Some("synthetic-client-id"))
            .unwrap(),
    );
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::SelectRecent(remote_id.clone()), 460),
    );
    http.push(Ok(remote_download_response(
        true,
        &remote_version_label(true, "v2"),
        &v2,
    )));
    let unlock = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: remote_id,
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        461,
    );
    let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 461);
    assert!(events.contains(&Event::Unlocked));
    assert_eq!(remote_download_count(&http, true), 2);
    let session = fixture.core.workspace_start(1).unwrap().session;
    assert_eq!(
        remote_entry_title(&fixture.core, &session).as_deref(),
        Some("Synthetic v2")
    );
}

#[test]
fn slice12c_save_conflict_after_single_download_unlock_blocks_when_remote_moved_to_v2() {
    use keeva_core::{AccessIntent, save};

    let v1 = synthetic_vault_with_title("Synthetic v1", None);
    let v2 = synthetic_vault_with_title("Synthetic v2", None);

    for dropbox in [false, true] {
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 500).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 500);
        let id = fixture.core.access_view().target.unwrap().id;
        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            501,
        );
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock, 501);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(remote_download_count(&http, dropbox), 1);

        let session = fixture.core.workspace_start(1).unwrap().session;
        let revision = remote_edit(&fixture.core, &session);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v2"),
            &v2,
        )));
        let save_reply = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, save_reply, 502);
        assert!(events.contains(&Event::Save(save::Event::Failed(
            save::Error::ExternalModification
        ))));
        assert_eq!(remote_upload_count(&http, dropbox), 0);
        assert!(fixture.core.resume_draft(&session).unwrap().is_some());
    }
}

#[test]
fn vault_summary_can_reveal_in_file_manager_tracks_valid_local_references_only() {
    use keeva_core::{AccessIntent, UnavailableReason};

    // 1. Local valid reference -> true; local unavailable -> false.
    let mut local = Fixture::new();
    let local_id = local.open("/syn/a.kdbx");
    let view = local.core.access_view();
    assert!(view.target.as_ref().unwrap().can_reveal_in_file_manager);
    assert!(view.recent[0].can_reveal_in_file_manager);

    local.platform.move_file("/syn/a.kdbx", "/syn/moved.kdbx");
    local.run(local.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: local_id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        0,
    ));
    let unavailable = local.core.access_view();
    assert!(matches!(
        unavailable.target.as_ref().unwrap().unavailable_reason,
        Some(UnavailableReason::NotFound)
    ));
    assert!(
        !unavailable
            .target
            .as_ref()
            .unwrap()
            .can_reveal_in_file_manager
    );
    assert!(!unavailable.recent[0].can_reveal_in_file_manager);

    // 2. Remote (WebDAV + Dropbox) online and offline cache -> false.
    let v1 = synthetic_vault_with_title("Synthetic v1", None);
    for dropbox in [false, true] {
        let (mut fixture, http, _, selection) = online_source_fixture(dropbox);
        http.push(Ok(remote_download_response(
            dropbox,
            &remote_version_label(dropbox, "v1"),
            &v1,
        )));
        let open = fixture.core.open_remote_vault(selection, 100).unwrap();
        http.drive(&fixture.core, &mut fixture.platform, open, 100);
        let online = fixture.core.access_view();
        let remote_id = online.target.as_ref().unwrap().id.clone();
        assert!(!online.target.as_ref().unwrap().can_reveal_in_file_manager);
        assert!(!online.recent[0].can_reveal_in_file_manager);

        let unlock = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: remote_id.clone(),
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            101,
        );
        http.drive(&fixture.core, &mut fixture.platform, unlock, 101);
        fixture.run(fixture.core.lock());

        fixture.run(fixture.core.open_offline_cache(&remote_id, 102).unwrap());
        let offline = fixture.core.access_view();
        assert!(!offline.target.as_ref().unwrap().can_reveal_in_file_manager);
        assert!(!offline.recent[0].can_reveal_in_file_manager);
    }
}

#[test]
fn copy_dropbox_redirect_uri_uses_clipboard_token_flow() {
    use keeva_core::{
        ClipboardClearResult, ClipboardField, ClipboardSource, DEFAULT_CLIPBOARD_MS,
        DROPBOX_REDIRECT_URI, Outcome,
    };

    let f = Fixture::new();
    let copy1 = f.core.copy_dropbox_redirect_uri();
    let [Effect::ClipboardWrite { token, text, .. }] = copy1.effects.as_slice() else {
        panic!("expected single ClipboardWrite effect");
    };
    let token = *token;
    assert!(text.as_str() == DROPBOX_REDIRECT_URI);

    // Unclaimed receipt must not publish ClipboardCopied.
    let unclaimed = f.core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("ignored".into()),
        },
        10,
    );
    assert!(unclaimed.events.is_empty());

    assert!(f.core.claim_effect(token));
    assert!(!f.core.claim_effect(token));
    let written = f.core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("clip-redirect-1".into()),
        },
        100,
    );
    assert!(matches!(
        written.events.as_slice(),
        [Event::ClipboardCopied(info)]
            if info.source == ClipboardSource::Entry
                && matches!(&info.field, ClipboardField::Custom(name) if name == "Redirect URI")
                && info.clear_after_ms == DEFAULT_CLIPBOARD_MS
    ));
    assert!(matches!(
        written.effects.as_slice(),
        [Effect::WakeAt { at_ms }] if *at_ms == 100 + DEFAULT_CLIPBOARD_MS
    ));

    // Superseding with a second copy requests token-scoped cleanup for the first.
    let copy2 = f.core.copy_dropbox_redirect_uri();
    assert!(matches!(
        copy2.effects.as_slice(),
        [
            Effect::ClipboardClearIfToken {
                clipboard_token,
                ..
            },
            Effect::ClipboardWrite { text, .. }
        ] if clipboard_token == "clip-redirect-1" && text.as_str() == DROPBOX_REDIRECT_URI
    ));

    let Some(Effect::ClipboardWrite {
        token: second_token,
        ..
    }) = copy2.effects.last()
    else {
        panic!("expected second ClipboardWrite effect");
    };
    let second_token = *second_token;
    assert!(f.core.claim_effect(second_token));
    let written2 = f.core.report(
        Outcome::ClipboardWritten {
            token: second_token,
            clipboard_token: Some("clip-redirect-2".into()),
        },
        200,
    );
    assert!(matches!(
        written2.effects.as_slice(),
        [Effect::WakeAt { at_ms }] if *at_ms == 200 + DEFAULT_CLIPBOARD_MS
    ));

    let woke = f.core.report(Outcome::Woke, 200 + DEFAULT_CLIPBOARD_MS);
    let [
        Effect::ClipboardClearIfToken {
            token: clear_token,
            clipboard_token,
        },
    ] = woke.effects.as_slice()
    else {
        panic!("expected ClipboardClearIfToken effect");
    };
    assert!(clipboard_token == "clip-redirect-2");
    let cleared = f.core.report(
        Outcome::ClipboardCleared {
            token: *clear_token,
            result: ClipboardClearResult::Cleared,
        },
        200 + DEFAULT_CLIPBOARD_MS,
    );
    assert!(matches!(
        cleared.events.as_slice(),
        [Event::ClipboardCleared]
    ));

    let _ = f.core.shutdown();
    let stopped = f.core.copy_dropbox_redirect_uri();
    assert!(stopped.effects.is_empty());
    assert!(stopped.events.is_empty());
}

#[test]
fn settings_projection_blocks_dropbox_app_key_changes_while_dropbox_vault_unlocked() {
    use keeva_core::AccessIntent;

    let (mut fixture, http, _, selection) = online_source_fixture(true);
    let v1 = synthetic_vault_with_title("Synthetic v1", None);
    http.push(Ok(remote_download_response(
        true,
        &remote_version_label(true, "v1"),
        &v1,
    )));
    fixture
        .core
        .set_custom_dropbox_app_key(Some("synthetic-override"))
        .unwrap();
    let open = fixture.core.open_remote_vault(selection, 100).unwrap();
    http.drive(&fixture.core, &mut fixture.platform, open, 100);
    let id = fixture.core.access_view().target.unwrap().id;
    let locked = fixture.core.settings_projection();
    assert!(locked.can_change_dropbox_app_key);
    assert_eq!(locked.dropbox_app_key_block_reason, None);
    assert!(locked.can_reset_dropbox_app_key);

    let unlock = fixture.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        101,
    );
    http.drive(&fixture.core, &mut fixture.platform, unlock, 101);
    let unlocked = fixture.core.settings_projection();
    assert!(!unlocked.can_change_dropbox_app_key);
    assert_eq!(
        unlocked.dropbox_app_key_block_reason,
        Some(keeva_core::DropboxAppKeyBlockReason::ActiveDropboxVault)
    );
    assert!(!unlocked.can_reset_dropbox_app_key);

    fixture.run(fixture.core.lock());
    let relocked = fixture.core.settings_projection();
    assert!(relocked.can_change_dropbox_app_key);
    assert_eq!(relocked.dropbox_app_key_block_reason, None);
    assert!(relocked.can_reset_dropbox_app_key);
}

#[test]
fn connection_and_remote_lifecycle_events_track_add_update_reauthorize_and_open() {
    use keeva_core::UnavailableReason;

    // 1. add_webdav_connection -> ConnectionAdded + ConnectionsChanged.
    let mut fixture = Fixture::new();
    let http = super::support::FakeHttp::default();
    let add = fixture
        .core
        .add_webdav_connection(
            "Synthetic WebDAV".into(),
            "https://webdav.example.invalid/dav".into(),
            Zeroizing::new("synthetic-user".into()),
            Zeroizing::new("synthetic-pass".into()),
        )
        .unwrap();
    http.push(Ok(http_response(207, None, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)));
    let add_events = http.drive(&fixture.core, &mut fixture.platform, add, 100);
    let conn_id = fixture.core.list_connections()[0].id.clone();
    assert!(
        add_events
            .iter()
            .any(|e| matches!(e, Event::ConnectionAdded { id } if id == &conn_id))
    );
    assert!(add_events.contains(&Event::ConnectionsChanged));
    assert!(!add_events.iter().any(|e| matches!(
        e,
        Event::ConnectionUpdated { .. } | Event::RemoteReauthorized { .. }
    )));

    // 2. Failed open_remote_vault does NOT emit RemoteVaultOpened; succeeded open emits RemoteVaultOpened { id: vault_id }.
    let selection = remote_selection(&conn_id);
    http.push(Ok(http_response(401, None, b"")));
    let failed_open = fixture
        .core
        .open_remote_vault(selection.clone(), 101)
        .unwrap();
    let failed_events = http.drive(&fixture.core, &mut fixture.platform, failed_open, 101);
    assert!(
        !failed_events
            .iter()
            .any(|e| matches!(e, Event::RemoteVaultOpened { .. }))
    );

    let v1 = synthetic_vault_with_title("Synthetic v1", None);
    http.push(Ok(http_response(200, Some("\"v1\""), &v1)));
    let open = fixture.core.open_remote_vault(selection, 102).unwrap();
    let open_events = http.drive(&fixture.core, &mut fixture.platform, open, 102);
    let vault_id = fixture.core.access_view().target.unwrap().id;
    assert!(
        open_events
            .iter()
            .any(|e| matches!(e, Event::RemoteVaultOpened { id } if id == &vault_id))
    );

    // 3. Reauthorize when target is AuthExpired: failed retry emits ConnectionUpdated only; successful retry emits RemoteReauthorized too.
    fixture.run(fixture.core.lock());
    http.push(Ok(http_response(401, None, b"")));
    let unlock_401 = fixture.core.submit_access_at(
        keeva_core::AccessIntent::UnlockWithPassword {
            id: vault_id.clone(),
            secret: Zeroizing::new(super::support::PASSWORD.into()),
        },
        103,
    );
    http.drive(&fixture.core, &mut fixture.platform, unlock_401, 103);
    assert!(matches!(
        fixture
            .core
            .access_view()
            .target
            .unwrap()
            .unavailable_reason,
        Some(UnavailableReason::AuthExpired)
    ));

    let still_401 = fixture
        .core
        .update_webdav_credentials(
            &conn_id,
            Zeroizing::new("synthetic-user".into()),
            Zeroizing::new("synthetic-wrong".into()),
        )
        .unwrap();
    http.push(Ok(http_response(401, None, b"")));
    let still_401_events = http.drive(&fixture.core, &mut fixture.platform, still_401, 104);
    assert!(
        still_401_events
            .iter()
            .any(|e| matches!(e, Event::ConnectionUpdated { id } if id == &conn_id))
    );
    assert!(
        !still_401_events
            .iter()
            .any(|e| matches!(e, Event::RemoteReauthorized { .. }))
    );

    let fixed_auth = fixture
        .core
        .update_webdav_credentials(
            &conn_id,
            Zeroizing::new("synthetic-user".into()),
            Zeroizing::new("synthetic-fixed".into()),
        )
        .unwrap();
    http.push(Ok(http_response(200, Some("\"v1\""), &v1)));
    let fixed_events = http.drive(&fixture.core, &mut fixture.platform, fixed_auth, 105);
    assert!(
        fixed_events
            .iter()
            .any(|e| matches!(e, Event::ConnectionUpdated { id } if id == &conn_id))
    );
    assert!(
        fixed_events
            .iter()
            .any(|e| matches!(e, Event::RemoteReauthorized { id } if id == &conn_id))
    );

    // 4. Dropbox reauthorize without locked AuthExpired target emits ConnectionUpdated + RemoteReauthorized directly.
    let (mut db_fixture, db_http, db_conn) = dropbox_online_fixture();
    let reauth = db_fixture
        .core
        .reauthorize_dropbox_connection(&db_conn)
        .unwrap();
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = reauth.effects.as_slice()
    else {
        panic!("expected WakeAt then OpenWebAuth");
    };
    let parsed_auth = url::Url::parse(auth_url).unwrap();
    db_http.push(Ok(http_response(
        200,
        None,
        br#"{"access_token":"synthetic-access-2","token_type":"bearer","expires_in":14400,"refresh_token":"synthetic-refresh-2","account_id":"synthetic-account"}"#,
    )));
    db_http.push(Ok(http_response(
        200,
        None,
        br#"{"account_id":"synthetic-account","name":{"display_name":"Synthetic Dropbox"}}"#,
    )));
    let reauth_reply = db_fixture.core.report(
        Outcome::WebAuthOpened {
            token: *token,
            result: Ok(Zeroizing::new(dropbox_callback(&parsed_auth))),
        },
        200,
    );
    let db_events = db_http.drive(
        &db_fixture.core,
        &mut db_fixture.platform,
        reauth_reply,
        200,
    );
    assert!(
        db_events
            .iter()
            .any(|e| matches!(e, Event::ConnectionUpdated { id } if id == &db_conn))
    );
    assert!(
        db_events
            .iter()
            .any(|e| matches!(e, Event::RemoteReauthorized { id } if id == &db_conn))
    );
}

#[test]
fn remote_keychain_get_disables_interactive_prompt_for_silent_read() {
    for dropbox in [false, true] {
        let (mut fixture, _http, connection, _selection) = online_source_fixture(dropbox);
        if dropbox {
            fixture.restart();
        }
        let folder = if dropbox { "" } else { "/" };
        let mut browse = fixture
            .core
            .browse_remote_folder(&connection, folder)
            .expect("remote browse must start");
        assert!(
            matches!(
                browse.effects.as_slice(),
                [Effect::KeychainGet {
                    interactive: false,
                    ..
                }]
            ),
            "remote browse keychain read must forbid interactive authentication UI"
        );
        let effect = browse.effects.pop().unwrap();
        let _ = super::support::run_effect(&fixture.core, &mut fixture.platform, effect);
        assert_eq!(fixture.platform.last_interactive(), Some(false));

        let (mut fixture, _http, _connection, selection) = online_source_fixture(dropbox);
        if dropbox {
            fixture.restart();
        }
        let mut open = fixture
            .core
            .open_remote_vault(selection, 100)
            .expect("remote open must start");
        assert!(
            matches!(
                open.effects.as_slice(),
                [Effect::KeychainGet {
                    interactive: false,
                    ..
                }]
            ),
            "remote open keychain read must forbid interactive authentication UI"
        );
        let effect = open.effects.pop().unwrap();
        let _ = super::support::run_effect(&fixture.core, &mut fixture.platform, effect);
        assert_eq!(fixture.platform.last_interactive(), Some(false));
    }
}

#[test]
fn dropbox_authorization_times_out_via_wake_and_revokes_late_callback() {
    let fixture = dropbox_fixture();
    let reply = fixture.core.begin_dropbox_auth().unwrap();
    let [
        Effect::WakeAt { at_ms },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = reply.effects.as_slice()
    else {
        panic!("Dropbox authorization must schedule WakeAt before OpenWebAuth");
    };
    let at_ms = *at_ms;
    assert_eq!(at_ms, keeva_core::DROPBOX_WEB_AUTH_TIMEOUT_MS);
    let callback = dropbox_callback(&url::Url::parse(auth_url).unwrap());

    let before_deadline = fixture.core.report(Outcome::Woke, at_ms - 1);
    assert!(before_deadline.events.is_empty());
    assert!(matches!(
        fixture.core.begin_dropbox_auth(),
        Err(RemoteError::Busy)
    ));

    let timed_out = fixture.core.report(Outcome::Woke, at_ms);
    assert_eq!(
        timed_out.events,
        vec![Event::ConnectionFailed(RemoteError::AuthExpired)]
    );

    let late = fixture.core.report(
        Outcome::WebAuthOpened {
            token: *token,
            result: Ok(Zeroizing::new(callback)),
        },
        at_ms + 1,
    );
    assert!(late.effects.is_empty() && late.http_tasks.is_empty() && late.events.is_empty());
    assert!(fixture.core.begin_dropbox_auth().is_ok());
}

#[test]
fn dropbox_authorization_explicit_cancel_revokes_pending_and_ignores_late_callback() {
    let fixture = dropbox_fixture();
    let reply = fixture.core.begin_dropbox_auth().unwrap();
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = reply.effects.as_slice()
    else {
        panic!("Dropbox authorization must schedule WakeAt before OpenWebAuth");
    };
    let callback = dropbox_callback(&url::Url::parse(auth_url).unwrap());

    let cancelled = fixture.core.cancel_dropbox_auth();
    assert_eq!(cancelled.events, vec![Event::DropboxAuthCancelled]);

    let second = fixture.core.cancel_dropbox_auth();
    assert!(second.events.is_empty() && second.effects.is_empty());

    let late = fixture.core.report(
        Outcome::WebAuthOpened {
            token: *token,
            result: Ok(Zeroizing::new(callback)),
        },
        10,
    );
    assert!(late.effects.is_empty() && late.http_tasks.is_empty() && late.events.is_empty());
    assert!(fixture.core.begin_dropbox_auth().is_ok());
}

#[test]
fn dropbox_authorization_rejects_callback_arriving_at_or_after_deadline() {
    let fixture = dropbox_fixture();
    let reply = fixture.core.begin_dropbox_auth().unwrap();
    let [
        Effect::WakeAt { at_ms },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = reply.effects.as_slice()
    else {
        panic!("Dropbox authorization must schedule WakeAt before OpenWebAuth");
    };
    let callback = dropbox_callback(&url::Url::parse(auth_url).unwrap());

    let expired = fixture.core.report(
        Outcome::WebAuthOpened {
            token: *token,
            result: Ok(Zeroizing::new(callback)),
        },
        *at_ms,
    );
    assert_eq!(
        expired.events,
        vec![Event::ConnectionFailed(RemoteError::AuthExpired)]
    );
    assert!(expired.effects.is_empty() && expired.http_tasks.is_empty());
    assert!(fixture.core.begin_dropbox_auth().is_ok());
}

#[test]
fn healthy_remote_startup_restore_is_non_blocking_and_coalesces_unlocks() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{
        AccessActionKind, AccessIntent, AccessPhase, HttpMethod, UnavailableReason, VaultSource,
    };

    fn drain_effects_collecting_http(
        fixture: &mut Fixture,
        reply: keeva_core::Reply,
        now_ms: u64,
    ) -> Vec<keeva_core::HttpTaskSpec> {
        let mut effects = std::collections::VecDeque::from(reply.effects);
        let mut http_tasks = reply.http_tasks;
        while let Some(effect) = effects.pop_front() {
            if let (Some(outcome), _) =
                super::support::run_effect(&fixture.core, &mut fixture.platform, effect)
            {
                let next = fixture.core.report(outcome, now_ms);
                effects.extend(next.effects);
                http_tasks.extend(next.http_tasks);
            }
        }
        http_tasks
    }

    fn restart_with_webdav_vault(
        enroll_quick: bool,
    ) -> (Fixture, super::support::FakeHttp, String, String, Vec<u8>) {
        let (mut fixture, http, connection) = online_fixture();
        let bytes = super::support::synthetic_vault();
        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let opened = fixture
            .core
            .open_remote_vault(remote_selection(&connection), 100)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, opened, 100);
        assert!(
            events
                .iter()
                .any(|e| matches!(e, Event::RemoteVaultOpened { .. }))
        );
        let vault_id = fixture.core.access_view().target.unwrap().id;
        let (unlocked_events, _) = fixture.unlock(&vault_id, super::support::PASSWORD);
        assert!(unlocked_events.contains(&Event::Unlocked));
        if enroll_quick {
            fixture.run(fixture.core.set_quick_unlock(&vault_id, true, 101));
        }
        let locked = fixture.core.lock();
        fixture.run(locked);
        fixture.core = Core::with_config(fixture.config.clone());
        (
            fixture,
            super::support::FakeHttp::default(),
            connection,
            vault_id,
            bytes,
        )
    }

    // 1. Password unlock while background restore is in flight coalesces onto the single GET.
    {
        let (mut fixture, http, _, vault_id, bytes) = restart_with_webdav_vault(false);
        let start = fixture.core.start(fixture.dir.path().into());
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
        assert!(
            fixture
                .core
                .access_view()
                .actions
                .iter()
                .any(|a| a.kind == AccessActionKind::UnlockWithPassword && a.enabled)
        );
        let pending_http = drain_effects_collecting_http(&mut fixture, start, 200);
        assert_eq!(pending_http.len(), 1);
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);

        let unlock_reply = fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: vault_id,
                secret: Zeroizing::new(super::support::PASSWORD.into()),
            },
            201,
        );
        assert!(
            unlock_reply.effects.is_empty() && unlock_reply.http_tasks.is_empty(),
            "password unlock must coalesce onto the in-flight background restore"
        );
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocking);

        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let next = http
            .run_task(&fixture.core, pending_http.into_iter().next().unwrap(), 202)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, next, 202);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(http.count(HttpMethod::Get), 1);
    }

    // 2. Quick unlock while background restore is in flight coalesces onto the single GET.
    {
        let (mut fixture, http, _, vault_id, bytes) = restart_with_webdav_vault(true);
        let start = fixture.core.start(fixture.dir.path().into());
        let pending_http = drain_effects_collecting_http(&mut fixture, start, 300);
        assert_eq!(pending_http.len(), 1);
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
        assert!(
            fixture
                .core
                .access_view()
                .actions
                .iter()
                .any(|a| a.kind == AccessActionKind::QuickUnlock && a.enabled)
        );

        let quick_reply = fixture
            .core
            .submit_access_at(AccessIntent::QuickUnlock(vault_id), 301);
        let extra_http = drain_effects_collecting_http(&mut fixture, quick_reply, 302);
        assert!(
            extra_http.is_empty(),
            "quick unlock must coalesce onto the in-flight background restore"
        );
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocking);

        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let next = http
            .run_task(&fixture.core, pending_http.into_iter().next().unwrap(), 303)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, next, 303);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(http.count(HttpMethod::Get), 1);
    }

    // 3. Background restore finishing before unlock populates inspected_remote for single-GET unlock.
    {
        let (mut fixture, http, _, vault_id, bytes) = restart_with_webdav_vault(false);
        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let start = fixture.core.start(fixture.dir.path().into());
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
        let _ = http.drive(&fixture.core, &mut fixture.platform, start, 400);
        let (events, _) = fixture.unlock(&vault_id, super::support::PASSWORD);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(http.count(HttpMethod::Get), 1);
    }

    // 4. Failing background restore updates unavailable_reason and offers offline cache recovery.
    {
        let (mut fixture, http, connection, vault_id, bytes) = restart_with_webdav_vault(false);
        let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
        let remote_source = VaultSource::WebDav {
            connection_id: connection,
            remote_path: "/dav/synthetic.kdbx".into(),
        };
        cache
            .put(
                &CacheMetadata {
                    vault_id: vault_id.clone(),
                    source: remote_source,
                    remote_version: None,
                    updated_at_ms: 499,
                },
                &bytes,
            )
            .unwrap();
        http.push(Err(keeva_core::http::HttpWireFailure::BeforeSend {
            kind: keeva_core::http::HttpError::Network,
            detail: None,
        }));
        let start = fixture.core.start(fixture.dir.path().into());
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
        assert_eq!(
            fixture
                .core
                .access_view()
                .target
                .unwrap()
                .unavailable_reason,
            None
        );
        let _ = http.drive(&fixture.core, &mut fixture.platform, start, 500);
        let after = fixture.core.access_view();
        assert_eq!(after.phase, AccessPhase::Locked);
        assert_eq!(
            after.target.unwrap().unavailable_reason,
            Some(UnavailableReason::NetworkUnavailable)
        );
        assert!(after.actions.iter().any(|a| {
            a.kind == AccessActionKind::OpenOfflineCache
                && a.enabled
                && a.id.as_deref() == Some(vault_id.as_str())
        }));
    }
}

#[test]
fn quick_unlock_on_remote_vault_prefetches_in_parallel_and_coalesces() {
    use keeva_core::{AccessIntent, AccessPhase, HttpMethod};

    fn setup_locked_remote_quick() -> (Fixture, super::support::FakeHttp, String, Vec<u8>) {
        let (mut fixture, http, connection) = online_fixture();
        let bytes = super::support::synthetic_vault();
        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let opened = fixture
            .core
            .open_remote_vault(remote_selection(&connection), 100)
            .unwrap();
        let _ = http.drive(&fixture.core, &mut fixture.platform, opened, 100);
        let vault_id = fixture.core.access_view().target.unwrap().id;
        let (events, _) = fixture.unlock(&vault_id, super::support::PASSWORD);
        assert!(events.contains(&Event::Unlocked));
        fixture.run(fixture.core.set_quick_unlock(&vault_id, true, 101));
        fixture.run(fixture.core.lock());
        (fixture, http, vault_id, bytes)
    }

    // (a) Prefetch finishes while biometric prompt is still pending: inspected_remote is reused (single GET).
    {
        let (mut fixture, http, vault_id, bytes) = setup_locked_remote_quick();
        let quick = fixture
            .core
            .submit_access_at(AccessIntent::QuickUnlock(vault_id), 200);
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocking);
        assert!(
            matches!(
                quick.effects.as_slice(),
                [
                    Effect::KeychainGet {
                        interactive: true,
                        ..
                    },
                    Effect::KeychainGet {
                        interactive: false,
                        ..
                    }
                ]
            ),
            "QuickUnlock on locked remote vault must launch interactive bio read and silent remote prefetch together"
        );
        let mut effects = quick.effects.into_iter();
        let bio_effect = effects.next().unwrap();
        let remote_cred_effect = effects.next().unwrap();

        // Finish remote GET before biometric prompt completes.
        let (cred_outcome, _) =
            super::support::run_effect(&fixture.core, &mut fixture.platform, remote_cred_effect);
        let http_reply = fixture.core.report(cred_outcome.unwrap(), 201);
        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let _ = http.drive(&fixture.core, &mut fixture.platform, http_reply, 202);
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocking);

        // Now complete biometric prompt: must unlock immediately without another GET.
        let (bio_outcome, _) =
            super::support::run_effect(&fixture.core, &mut fixture.platform, bio_effect);
        let unlock_reply = fixture.core.report(bio_outcome.unwrap(), 203);
        assert!(unlock_reply.http_tasks.is_empty());
        let events = http.drive(&fixture.core, &mut fixture.platform, unlock_reply, 203);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(http.count(HttpMethod::Get), 2); // 1 from initial open + 1 from QuickUnlock prefetch
    }

    // (b) Biometric finishes while prefetch HTTP is still in flight: coalesces onto single GET.
    {
        let (mut fixture, http, vault_id, bytes) = setup_locked_remote_quick();
        let quick = fixture
            .core
            .submit_access_at(AccessIntent::QuickUnlock(vault_id), 300);
        let mut effects = quick.effects.into_iter();
        let bio_effect = effects.next().unwrap();
        let remote_cred_effect = effects.next().unwrap();

        let (cred_outcome, _) =
            super::support::run_effect(&fixture.core, &mut fixture.platform, remote_cred_effect);
        let http_reply = fixture.core.report(cred_outcome.unwrap(), 301);
        assert_eq!(http_reply.http_tasks.len(), 1);
        let pending_http = http_reply.http_tasks.into_iter().next().unwrap();

        // Complete biometric prompt while GET is still in flight: must coalesce onto pending GET.
        let (bio_outcome, _) =
            super::support::run_effect(&fixture.core, &mut fixture.platform, bio_effect);
        let bio_reply = fixture.core.report(bio_outcome.unwrap(), 302);
        assert!(bio_reply.effects.is_empty() && bio_reply.http_tasks.is_empty());
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocking);

        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let next = http.run_task(&fixture.core, pending_http, 303).unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, next, 303);
        assert!(events.contains(&Event::Unlocked));
        assert_eq!(http.count(HttpMethod::Get), 2); // 1 from initial open + 1 coalesced GET
    }
}

#[test]
fn unavailable_remote_startup_restore_is_non_blocking_and_allows_recovery_actions() {
    use keeva_core::remote::cache::{CacheMetadata, RemoteCacheStore};
    use keeva_core::{AccessActionKind, AccessPhase, HttpMethod, UnavailableReason, VaultSource};

    fn drain_effects_collecting_http(
        fixture: &mut Fixture,
        reply: keeva_core::Reply,
        now_ms: u64,
    ) -> Vec<keeva_core::HttpTaskSpec> {
        let mut effects = std::collections::VecDeque::from(reply.effects);
        let mut http_tasks = reply.http_tasks;
        while let Some(effect) = effects.pop_front() {
            if let (Some(outcome), _) =
                super::support::run_effect(&fixture.core, &mut fixture.platform, effect)
            {
                let next = fixture.core.report(outcome, now_ms);
                effects.extend(next.effects);
                http_tasks.extend(next.http_tasks);
            }
        }
        http_tasks
    }

    fn restart_unavailable_webdav(
        reason: &str,
        with_cache: bool,
    ) -> (Fixture, super::support::FakeHttp, String, String, Vec<u8>) {
        let (mut fixture, http, connection) = online_fixture();
        let bytes = super::support::synthetic_vault();
        http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
        let opened = fixture
            .core
            .open_remote_vault(remote_selection(&connection), 100)
            .unwrap();
        let events = http.drive(&fixture.core, &mut fixture.platform, opened, 100);
        assert!(
            events
                .iter()
                .any(|e| matches!(e, Event::RemoteVaultOpened { .. }))
        );
        let vault_id = fixture.core.access_view().target.unwrap().id;
        let path = fixture.dir.path().join("access-v2.json");
        let mut catalog: serde_json::Value =
            serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
        catalog["vaults"][0]["unavailable_reason"] = serde_json::json!(reason);
        std::fs::write(&path, serde_json::to_vec(&catalog).unwrap()).unwrap();
        if with_cache {
            let cache = RemoteCacheStore::load(fixture.dir.path().to_owned());
            cache
                .put(
                    &CacheMetadata {
                        vault_id: vault_id.clone(),
                        source: VaultSource::WebDav {
                            connection_id: connection.clone(),
                            remote_path: "/dav/synthetic.kdbx".into(),
                        },
                        remote_version: None,
                        updated_at_ms: 101,
                    },
                    &bytes,
                )
                .unwrap();
        }
        fixture.core = Core::with_config(fixture.config.clone());
        (
            fixture,
            super::support::FakeHttp::default(),
            connection,
            vault_id,
            bytes,
        )
    }

    // 1. NetworkUnavailable vault starts in Locked with recovery and offline cache enabled.
    {
        let (mut fixture, http, _connection, vault_id, _bytes) =
            restart_unavailable_webdav("network_unavailable", true);
        let start = fixture.core.start(fixture.dir.path().into());
        let view = fixture.core.access_view();
        assert_eq!(view.phase, AccessPhase::Locked);
        assert_eq!(
            view.recovery.as_ref().map(|r| r.reason),
            Some(UnavailableReason::NetworkUnavailable)
        );
        assert!(view.actions.iter().any(|a| {
            a.kind == AccessActionKind::OpenOfflineCache
                && a.enabled
                && a.id.as_deref() == Some(vault_id.as_str())
        }));

        // Silent background restore failing with the same reason does not emit a duplicate issue.
        let pending_http = drain_effects_collecting_http(&mut fixture, start, 200);
        assert_eq!(pending_http.len(), 1);
        http.push(Err(keeva_core::http::HttpWireFailure::BeforeSend {
            kind: keeva_core::http::HttpError::Timeout,
            detail: None,
        }));
        let next = http
            .run_task(&fixture.core, pending_http.into_iter().next().unwrap(), 201)
            .unwrap();
        let _ = http.drive(&fixture.core, &mut fixture.platform, next, 201);
        let after = fixture.core.access_view();
        assert_eq!(after.phase, AccessPhase::Locked);
        assert_eq!(
            after.target.unwrap().unavailable_reason,
            Some(UnavailableReason::NetworkUnavailable)
        );
        assert_eq!(after.issue, None);
    }

    // 2. browse_remote_folder succeeds while startup restore is pending and revokes it.
    {
        let (mut fixture, http, connection, _vault_id, _bytes) =
            restart_unavailable_webdav("network_unavailable", false);
        let start = fixture.core.start(fixture.dir.path().into());
        let pending_http = drain_effects_collecting_http(&mut fixture, start, 300);
        assert_eq!(pending_http.len(), 1);

        let browse = fixture
            .core
            .browse_remote_folder(&connection, "/")
            .expect("browse must not fail with Busy during background startup restore");
        assert!(!browse.effects.is_empty());

        let stale = http
            .run_task(&fixture.core, pending_http.into_iter().next().unwrap(), 301)
            .unwrap();
        assert!(
            stale.effects.is_empty() && stale.events.is_empty() && stale.http_tasks.is_empty(),
            "revoked background restore must not emit follow-up work"
        );
        assert_eq!(
            http.count(HttpMethod::Get),
            0,
            "revoked background restore must not send HTTP"
        );
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
    }

    // 3. update_webdav_credentials succeeds while AuthExpired startup restore is pending.
    {
        let (mut fixture, http, connection, _vault_id, _bytes) =
            restart_unavailable_webdav("auth_expired", false);
        let start = fixture.core.start(fixture.dir.path().into());
        let pending_http = drain_effects_collecting_http(&mut fixture, start, 400);
        assert_eq!(pending_http.len(), 1);

        let update = fixture
            .core
            .update_webdav_credentials(
                &connection,
                Zeroizing::new("synthetic-updated-user".into()),
                Zeroizing::new("synthetic-updated-password".into()),
            )
            .expect("credential update must not fail with Busy during background restore");
        assert!(!update.effects.is_empty());

        let stale = http
            .run_task(&fixture.core, pending_http.into_iter().next().unwrap(), 401)
            .unwrap();
        assert!(
            stale.effects.is_empty() && stale.events.is_empty() && stale.http_tasks.is_empty(),
            "revoked background restore must not emit follow-up work"
        );
        assert_eq!(
            http.count(HttpMethod::Get),
            0,
            "revoked background restore must not send HTTP"
        );
    }

    // 4. open_offline_cache succeeds while startup restore is pending; late failure does not clobber it.
    {
        let (mut fixture, http, _connection, vault_id, _bytes) =
            restart_unavailable_webdav("network_unavailable", true);
        let start = fixture.core.start(fixture.dir.path().into());
        let pending_http = drain_effects_collecting_http(&mut fixture, start, 500);
        assert_eq!(pending_http.len(), 1);

        let offline = fixture
            .core
            .open_offline_cache(&vault_id, 501)
            .expect("offline cache must open during pending background restore");
        let _ = http.drive(&fixture.core, &mut fixture.platform, offline, 501);
        assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
        assert_eq!(
            fixture
                .core
                .access_view()
                .target
                .unwrap()
                .unavailable_reason,
            None
        );

        http.push(Err(keeva_core::http::HttpWireFailure::BeforeSend {
            kind: keeva_core::http::HttpError::Network,
            detail: None,
        }));
        let late = http
            .run_task(&fixture.core, pending_http.into_iter().next().unwrap(), 502)
            .unwrap();
        let _ = http.drive(&fixture.core, &mut fixture.platform, late, 502);
        let after = fixture.core.access_view();
        assert_eq!(after.target.unwrap().unavailable_reason, None);
        assert_eq!(after.issue, None);
    }

    // 5. Background restore succeeding after recovery clears unavailable_reason and enables unlock.
    {
        let (mut fixture, http, _connection, vault_id, bytes) =
            restart_unavailable_webdav("network_unavailable", false);
        let start = fixture.core.start(fixture.dir.path().into());
        let pending_http = drain_effects_collecting_http(&mut fixture, start, 600);
        assert_eq!(pending_http.len(), 1);

        http.push(Ok(http_response(200, Some("\"v2\""), &bytes)));
        let next = http
            .run_task(&fixture.core, pending_http.into_iter().next().unwrap(), 601)
            .unwrap();
        let _ = http.drive(&fixture.core, &mut fixture.platform, next, 601);
        let after = fixture.core.access_view();
        assert_eq!(after.phase, AccessPhase::Locked);
        assert_eq!(after.target.unwrap().unavailable_reason, None);
        assert!(after.actions.iter().any(|a| {
            a.kind == AccessActionKind::UnlockWithPassword
                && a.enabled
                && a.id.as_deref() == Some(vault_id.as_str())
        }));
    }
}

#[test]
fn cancelled_quick_unlock_revokes_remote_prefetch_without_running_http() {
    use keeva_core::{AccessIntent, AccessPhase};
    use keeva_platform::{KeychainError, Outcome};

    let (mut fixture, http, connection) = online_fixture();
    let bytes = super::support::synthetic_vault();
    http.push(Ok(http_response(200, Some("\"v1\""), &bytes)));
    let opened = fixture
        .core
        .open_remote_vault(remote_selection(&connection), 100)
        .unwrap();
    let _ = http.drive(&fixture.core, &mut fixture.platform, opened, 100);
    let vault_id = fixture.core.access_view().target.unwrap().id;
    let (events, _) = fixture.unlock(&vault_id, super::support::PASSWORD);
    assert!(events.contains(&Event::Unlocked));
    fixture.run(fixture.core.set_quick_unlock(&vault_id, true, 101));
    fixture.run(fixture.core.lock());

    let quick = fixture
        .core
        .submit_access_at(AccessIntent::QuickUnlock(vault_id), 200);
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocking);
    let mut effects = quick.effects.into_iter();
    let bio_effect = effects.next().unwrap();
    let remote_cred_effect = effects.next().unwrap();
    let Effect::KeychainGet {
        token: bio_token,
        interactive: true,
        ..
    } = bio_effect
    else {
        panic!("expected interactive biometric KeychainGet");
    };
    assert!(matches!(
        remote_cred_effect,
        Effect::KeychainGet {
            interactive: false,
            ..
        }
    ));

    // User cancels biometric prompt before remote credential read completes.
    let cancel_reply = fixture.core.report(
        Outcome::KeychainRead {
            token: bio_token,
            result: Err(KeychainError::Cancelled),
        },
        201,
    );
    assert!(cancel_reply.http_tasks.is_empty());
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);

    // Executing the already-queued silent KeychainGet must not emit any HTTP task.
    let (cred_outcome, _) =
        super::support::run_effect(&fixture.core, &mut fixture.platform, remote_cred_effect);
    let cred_reply = fixture.core.report(cred_outcome.unwrap(), 202);
    assert!(
        cred_reply.http_tasks.is_empty(),
        "cancelled quick unlock must revoke its remote prefetch before HTTP runs"
    );
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
}
