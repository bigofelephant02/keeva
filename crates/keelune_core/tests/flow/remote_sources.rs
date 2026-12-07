//! Connection flows use synthetic credentials and the public Core effect protocol.

use keelune_core::{
    Core, Effect, Event, KeychainError, KeychainPolicy, Outcome, RemoteError, Zeroizing,
};
use keelune_platform::Platform;

use super::support::Fixture;

fn add(core: &Core) -> keelune_core::Reply {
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
    let (outcome, _) = keelune_platform::execute_effect(&mut fixture.platform, effect);
    fixture.run(fixture.core.report(outcome.unwrap(), 0));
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
    fixture.run(add(&fixture.core));
    let first = fixture.core.list_connections()[0].id.clone();
    fixture.run(add(&fixture.core));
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
    fixture.run(add(&fixture.core));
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
    fixture.run(add(&fixture.core));
    let id = fixture.core.list_connections()[0].id.clone();
    fixture
        .platform
        .add_file("/syn/shared.keyx", b"synthetic-shared-key", true);
    fixture
        .platform
        .add_file("/syn/exclusive.keyx", b"synthetic-exclusive-key", true);
    fixture.platform.next_open = Some("/syn/shared.keyx".into());
    let shared = fixture.platform.pick_open_file(&[]).unwrap().unwrap();
    fixture.platform.next_open = Some("/syn/exclusive.keyx".into());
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
    fixture.run(add(&fixture.core));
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
    fixture.run(add(&fixture.core));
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
    fixture.run(add(&fixture.core));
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
    fixture.run(add(&fixture.core));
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
    fixture.run(add(&fixture.core));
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
    fixture.run(add(&fixture.core));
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
                let (outcome, _) = keelune_platform::execute_effect(&mut fixture.platform, effect);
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
        let (outcome, _) = keelune_platform::execute_effect(&mut fixture.platform, effect);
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
        fixture.run(fixture.core.report(outcome.unwrap(), 0));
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
