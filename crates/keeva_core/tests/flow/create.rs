use super::*;
use keeva_core::{CreateDestination, CreatedKeyFileState, Effect, Outcome, Reply};
use support::run_effect;

const KEY: &str = "/synthetic/New.keyx";
const VAULT: &str = "/synthetic/New.kdbx";

fn pick(f: &mut Fixture, reply: Reply, path: Option<&str>, extension: &str) -> Reply {
    let mut effects = reply.effects.into_iter();
    let effect = effects.next().expect("save picker");
    assert!(matches!(
        &effect,
        Effect::PickSaveFile { suggested_name, extensions, .. }
            if suggested_name == &format!("New.{extension}") && extensions == &[extension]
    ));
    assert!(effects.next().is_none());
    f.platform.set_next_save(path);
    let (outcome, _) = run_effect(&f.core, &mut f.platform, effect);
    f.core.report(outcome.expect("picker callback"), 0)
}

#[test]
fn create_with_key_binds_both_new_files_and_unlocks_after_restart() {
    let mut f = Fixture::new();
    let key_picker = f.core.create_vault("New", PASSWORD, true);
    let busy = f.core.create_vault("Other", PASSWORD, true);
    assert!(busy.effects.is_empty());
    assert!(busy.events.contains(&Event::CreateFailed {
        error: OpenError::Busy,
        key_file: None,
    }));
    let vault_picker = pick(&mut f, key_picker, Some(KEY), "keyx");
    assert!(f.platform.file_bytes(KEY).is_none());
    let write = pick(&mut f, vault_picker, Some(VAULT), "kdbx");
    let (events, _) = f.run(write);
    assert!(events.contains(&Event::Created));
    assert!(f.platform.file_bytes(KEY).is_some());
    assert!(f.platform.file_bytes(VAULT).is_some());
    let view = f.core.access_view();
    assert_eq!(view.phase, AccessPhase::Locked);
    let target = view.target.unwrap();
    assert_eq!(target.key_file_name.as_deref(), Some("New.keyx"));
    assert_eq!(target.file_name.as_deref(), Some("New.kdbx"));
    assert_eq!(target.kdbx_minor, Some(1));
    assert_eq!(view.recent.len(), 1);
    assert_eq!(f.platform.references().len(), 2);
    f.restart();
    assert_eq!(
        f.core
            .access_view()
            .target
            .unwrap()
            .key_file_name
            .as_deref(),
        Some("New.keyx")
    );
    f.unlock(&target.id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn created_local_bytes_open_cold_with_original_factors_and_reject_wrong_ones() {
    use keepass::{Database, DatabaseKey};
    for with_key in [false, true] {
        let mut f = Fixture::new();
        let first = f.core.create_vault("New", PASSWORD, with_key);
        let write = if with_key {
            let vault_picker = pick(&mut f, first, Some(KEY), "keyx");
            pick(&mut f, vault_picker, Some(VAULT), "kdbx")
        } else {
            pick(&mut f, first, Some(VAULT), "kdbx")
        };
        let (events, _) = f.run(write);
        assert!(events.contains(&Event::Created));
        let bytes = f.platform.file_bytes(VAULT).expect("created vault");
        let password = || DatabaseKey::new().with_password(PASSWORD);
        let mut key = password();
        if with_key {
            let key_bytes = f.platform.file_bytes(KEY).expect("created key");
            key = key.with_keyfile(&mut &key_bytes[..]).unwrap();
            assert!(Database::open(&mut &bytes[..], password()).is_err());
        }
        assert!(
            Database::open(
                &mut &bytes[..],
                DatabaseKey::new().with_password("synthetic-wrong-password")
            )
            .is_err()
        );
        Database::open(&mut &bytes[..], key).expect("cold open with the original factors");
        assert_eq!(keeva_core::inspect_header(&bytes).ok(), Some(1));
    }
}

fn selected(f: &mut Fixture) -> Reply {
    let key_picker = f.core.create_vault("New", PASSWORD, true);
    let vault_picker = pick(f, key_picker, Some(KEY), "keyx");
    pick(f, vault_picker, Some(VAULT), "kdbx")
}

fn step(f: &mut Fixture, reply: Reply) -> Outcome {
    assert_eq!(reply.effects.len(), 1);
    run_effect(
        &f.core,
        &mut f.platform,
        reply.effects.into_iter().next().unwrap(),
    )
    .0
    .expect("step callback")
}

fn advance(f: &mut Fixture, reply: Reply) -> Reply {
    let outcome = step(f, reply);
    f.core.report(outcome, 0)
}

fn unpublished(f: &Fixture) {
    assert_eq!(f.core.access_view().phase, AccessPhase::Welcome);
    assert!(f.core.access_view().recent.is_empty());
    assert!(f.platform.references().is_empty());
    assert!(f.platform.save_grants_are_empty());
}

fn failed(f: &mut Fixture, reply: Reply, error: OpenError, key_file: Option<CreatedKeyFileState>) {
    let (events, _) = f.run(reply);
    assert!(events.contains(&Event::CreateFailed { error, key_file }));
    assert!(!events.contains(&Event::Created));
    unpublished(f);
}

fn saved(name: &str) -> Option<CreatedKeyFileState> {
    Some(CreatedKeyFileState::Saved {
        display_name: Some(name.into()),
    })
}

#[test]
fn cancelling_either_picker_does_not_write_and_discards_the_unused_grant() {
    let mut f = Fixture::new();
    let start = f.core.create_vault("New", PASSWORD, true);
    let cancelled_key = pick(&mut f, start, None, "keyx");
    assert!(cancelled_key.effects.is_empty());
    assert!(
        cancelled_key
            .events
            .iter()
            .all(|event| *event == Event::AccessChanged)
    );
    unpublished(&f);

    let start = f.core.create_vault("New", PASSWORD, true);
    let next = pick(&mut f, start, Some(KEY), "keyx");
    let cancelled_vault = pick(&mut f, next, None, "kdbx");
    assert!(matches!(
        cancelled_vault.effects.as_slice(),
        [Effect::DiscardSaveGrant { .. }]
    ));
    assert!(
        f.run(cancelled_vault)
            .0
            .iter()
            .all(|event| *event == Event::AccessChanged)
    );
    assert!(f.platform.file_bytes(KEY).is_none());
    assert!(f.platform.file_bytes(VAULT).is_none());
    unpublished(&f);
}

#[test]
fn same_destination_or_reused_grant_is_rejected_before_either_write() {
    for same_token in [false, true] {
        let mut f = Fixture::new();
        let start = f.core.create_vault("New", PASSWORD, true);
        f.platform.set_next_save(Some(KEY));
        let Outcome::SaveFilePicked {
            token,
            result: Ok(Some(key_grant)),
        } = step(&mut f, start)
        else {
            panic!("expected key grant");
        };
        let next = f.core.report(
            Outcome::SaveFilePicked {
                token,
                result: Ok(Some(key_grant.clone())),
            },
            0,
        );
        let [
            Effect::PickSaveFile {
                token: vault_token, ..
            },
        ] = next.effects.as_slice()
        else {
            panic!("expected vault picker");
        };
        assert_ne!(token, *vault_token);
        let duplicate = f.core.report(
            Outcome::SaveFilePicked {
                token,
                result: Ok(Some(key_grant.clone())),
            },
            0,
        );
        assert!(duplicate.effects.is_empty());
        assert!(duplicate.events.is_empty());
        let result = if same_token {
            Ok(Some(key_grant))
        } else {
            f.platform.set_next_save(Some("/synthetic/nEW.KEYX"));
            f.platform
                .pick_save_file("New.kdbx", &["keyx".into()])
                .map_err(|failure| failure.error)
        };
        let conflict = f.core.report(
            Outcome::SaveFilePicked {
                token: *vault_token,
                result,
            },
            0,
        );
        assert_eq!(conflict.effects.len(), if same_token { 1 } else { 2 });
        assert!(
            conflict
                .effects
                .iter()
                .all(|effect| matches!(effect, Effect::DiscardSaveGrant { .. }))
        );
        failed(&mut f, conflict, OpenError::AlreadyExists, None);
        assert!(f.platform.file_bytes(KEY).is_none());
        assert!(f.platform.file_bytes(VAULT).is_none());
    }
}

#[test]
fn same_opaque_destination_identity_with_different_names_and_dirs_is_rejected_before_writes() {
    let mut f = Fixture::new();
    let start = f.core.create_vault("New", PASSWORD, true);
    f.platform
        .set_next_save(Some("/synthetic/dir-one/Alpha.keyx"));
    let Outcome::SaveFilePicked {
        token,
        result: Ok(Some(mut key_grant)),
    } = step(&mut f, start)
    else {
        panic!("expected key grant");
    };
    let shared_identity = keeva_core::FileIdentity {
        scope: "synthetic-scope".into(),
        value: "opaque-target-1".into(),
    };
    key_grant.destination_identity = Some(shared_identity.clone());
    let next = f.core.report(
        Outcome::SaveFilePicked {
            token,
            result: Ok(Some(key_grant)),
        },
        0,
    );
    let [
        Effect::PickSaveFile {
            token: vault_token, ..
        },
    ] = next.effects.as_slice()
    else {
        panic!("expected vault picker");
    };
    f.platform
        .set_next_save(Some("/synthetic/dir-two/Beta.kdbx"));
    let Ok(Some(mut vault_grant)) = f.platform.pick_save_file("New.kdbx", &["kdbx".into()]) else {
        panic!("expected vault grant");
    };
    vault_grant.destination_identity = Some(shared_identity);
    let conflict = f.core.report(
        Outcome::SaveFilePicked {
            token: *vault_token,
            result: Ok(Some(vault_grant)),
        },
        0,
    );
    assert_eq!(conflict.effects.len(), 2);
    assert!(
        conflict
            .effects
            .iter()
            .all(|effect| matches!(effect, Effect::DiscardSaveGrant { .. }))
    );
    failed(&mut f, conflict, OpenError::AlreadyExists, None);
    assert!(
        f.platform
            .file_bytes("/synthetic/dir-one/Alpha.keyx")
            .is_none()
    );
    assert!(
        f.platform
            .file_bytes("/synthetic/dir-two/Beta.kdbx")
            .is_none()
    );
}

#[test]
fn distinct_opaque_destination_identities_with_matching_labels_complete_creation() {
    let mut f = Fixture::new();
    let start = f.core.create_vault("New", PASSWORD, true);
    f.platform
        .set_next_save(Some("/synthetic/shared-one/Vault.keyx"));
    let Outcome::SaveFilePicked {
        token,
        result: Ok(Some(mut key_grant)),
    } = step(&mut f, start)
    else {
        panic!("expected key grant");
    };
    key_grant.display_name = Some("Shared.kdbx".into());
    key_grant.directory = Some("/synthetic/shared".into());
    key_grant.destination_identity = Some(keeva_core::FileIdentity {
        scope: "synthetic-scope".into(),
        value: "opaque-target-1".into(),
    });
    let next = f.core.report(
        Outcome::SaveFilePicked {
            token,
            result: Ok(Some(key_grant)),
        },
        0,
    );
    let [
        Effect::PickSaveFile {
            token: vault_token, ..
        },
    ] = next.effects.as_slice()
    else {
        panic!("expected vault picker");
    };
    f.platform
        .set_next_save(Some("/synthetic/shared-two/Vault.kdbx"));
    let Ok(Some(mut vault_grant)) = f.platform.pick_save_file("New.kdbx", &["kdbx".into()]) else {
        panic!("expected vault grant");
    };
    vault_grant.display_name = Some("shared.kdbx".into());
    vault_grant.directory = Some("/synthetic/shared".into());
    vault_grant.destination_identity = Some(keeva_core::FileIdentity {
        scope: "synthetic-scope".into(),
        value: "opaque-target-2".into(),
    });
    let write = f.core.report(
        Outcome::SaveFilePicked {
            token: *vault_token,
            result: Ok(Some(vault_grant)),
        },
        0,
    );
    let (events, _) = f.run(write);
    assert!(events.contains(&Event::Created));
    assert!(
        f.platform
            .file_bytes("/synthetic/shared-one/Vault.keyx")
            .is_some()
    );
    assert!(
        f.platform
            .file_bytes("/synthetic/shared-two/Vault.kdbx")
            .is_some()
    );
}

#[test]
fn only_uncertain_key_creation_reports_that_the_key_might_exist() {
    let mut f = Fixture::new();
    f.platform.add_file(KEY, b"existing synthetic key", true);
    let write = selected(&mut f);
    let existing = advance(&mut f, write);
    failed(&mut f, existing, OpenError::AlreadyExists, None);
    assert!(
        f.platform
            .file_bytes(KEY)
            .is_some_and(|bytes| bytes == b"existing synthetic key")
    );
    assert!(f.platform.file_bytes(VAULT).is_none());

    let mut f = Fixture::new();
    f.platform.set_write_uncertain(true);
    let write = selected(&mut f);
    let uncertain = advance(&mut f, write);
    failed(
        &mut f,
        uncertain,
        OpenError::OutcomeUncertain,
        Some(CreatedKeyFileState::Uncertain {
            display_name: Some("New.keyx".into()),
        }),
    );
    assert!(f.platform.file_bytes(KEY).is_some());
    assert!(f.platform.file_bytes(VAULT).is_none());
}

#[test]
fn bad_key_readback_stops_vault_write_and_reports_actual_key_name() {
    for expected_error in [
        OpenError::Read(ReadError::InvalidKeyFile),
        OpenError::OutcomeUncertain,
        OpenError::OutcomeUncertain,
    ]
    .into_iter()
    .enumerate()
    {
        let mut f = Fixture::new();
        let write = selected(&mut f);
        let mut outcome = step(&mut f, write);
        let Outcome::NewFileWritten {
            result: Ok(file), ..
        } = &mut outcome
        else {
            panic!("expected written key");
        };
        file.display_name = Some("Actual.keyx".into());
        let read = f.core.report(outcome, 0);
        assert!(matches!(
            read.effects.as_slice(),
            [Effect::ReadFile {
                max_bytes: 1_048_576,
                ..
            }]
        ));
        let mut outcome = step(&mut f, read);
        let Outcome::FileRead {
            result: Ok(read), ..
        } = &mut outcome
        else {
            panic!("expected key readback");
        };
        let (fault, error) = expected_error;
        match fault {
            0 => read.bytes = Zeroizing::new(b"<KeyFile/>".to_vec()),
            1 => read.identity = None,
            _ => read.bytes = Zeroizing::new(vec![0; 32]),
        }
        let rejected = f.core.report(outcome, 0);
        failed(&mut f, rejected, error, saved("Actual.keyx"));
        assert!(f.platform.file_bytes(KEY).is_some());
        assert!(f.platform.file_bytes(VAULT).is_none());
    }
}

#[test]
fn vault_write_or_verification_failure_keeps_the_published_key() {
    for existing in [true, false] {
        let mut f = Fixture::new();
        if existing {
            f.platform.add_file(VAULT, b"existing fixture", true);
        }
        let write_key = selected(&mut f);
        let read_key = advance(&mut f, write_key);
        let write_vault = advance(&mut f, read_key);
        let result = advance(&mut f, write_vault);
        if existing {
            failed(&mut f, result, OpenError::AlreadyExists, saved("New.keyx"));
            assert!(
                f.platform
                    .file_bytes(VAULT)
                    .is_some_and(|bytes| bytes == b"existing fixture")
            );
        } else {
            f.platform.rewrite(VAULT, b"corrupted fixture");
            let rejected = advance(&mut f, result);
            failed(
                &mut f,
                rejected,
                OpenError::Read(ReadError::NotKdbx),
                saved("New.keyx"),
            );
        }
        assert!(f.platform.file_bytes(KEY).is_some());
    }
}

#[test]
fn readback_can_verify_both_factors_without_platform_identity() {
    let mut f = Fixture::new();
    let mut reply = selected(&mut f);
    for _ in 0..4 {
        let mut outcome = step(&mut f, reply);
        match &mut outcome {
            Outcome::NewFileWritten {
                result: Ok(file), ..
            } => file.identity = None,
            Outcome::FileRead {
                result: Ok(read), ..
            } => read.identity = None,
            _ => panic!("expected successful write or readback"),
        }
        reply = f.core.report(outcome, 0);
    }
    assert!(f.run(reply).0.contains(&Event::Created));
    let target = f.core.access_view().target.unwrap();
    assert_eq!(target.key_file_name.as_deref(), Some("New.keyx"));
    f.unlock(&target.id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn lock_before_claim_releases_key_reference_and_discards_vault_grant() {
    let mut f = Fixture::new();
    let write_key = selected(&mut f);
    let read_key = advance(&mut f, write_key);
    let write_vault = advance(&mut f, read_key);
    let [Effect::WriteNewFile { token, .. }] = write_vault.effects.as_slice() else {
        panic!("expected vault write");
    };
    let lock = f.core.lock();
    assert!(!f.core.claim_effect(*token));
    assert!(
        lock.effects
            .iter()
            .any(|effect| matches!(effect, Effect::DiscardSaveGrant { .. }))
    );
    assert!(
        lock.effects
            .iter()
            .any(|effect| matches!(effect, Effect::ReleaseReference { .. }))
    );
    f.run(lock);
    f.run(write_vault);
    assert!(f.platform.file_bytes(KEY).is_some());
    assert!(f.platform.file_bytes(VAULT).is_none());
    unpublished(&f);
}

#[test]
fn lock_during_claimed_write_ignores_late_success_and_preserves_both_files() {
    let mut f = Fixture::new();
    let write_key = selected(&mut f);
    let read_key = advance(&mut f, write_key);
    let write_vault = advance(&mut f, read_key);
    let [Effect::WriteNewFile { token, .. }] = write_vault.effects.as_slice() else {
        panic!("expected vault write");
    };
    assert!(f.core.claim_effect(*token));
    assert!(!f.core.claim_effect(*token));
    let lock = f.core.lock();
    assert!(
        !lock
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::DiscardSaveGrant { .. }))
    );
    f.run(lock);
    let effect = write_vault.effects.into_iter().next().unwrap();
    let receipt = keeva_platform::execute_effect(&f.platform, effect)
        .0
        .unwrap();
    let late = f.core.report(receipt, 0);
    assert!(late.events.is_empty());
    assert!(matches!(
        late.effects.as_slice(),
        [Effect::ReleaseReference { .. }]
    ));
    f.run(late);
    assert!(f.platform.file_bytes(KEY).is_some());
    assert!(f.platform.file_bytes(VAULT).is_some());
    unpublished(&f);
}

fn webdav_create_fixture() -> (Fixture, support::FakeHttp, String) {
    let mut fixture = Fixture::new();
    let add = fixture
        .core
        .add_webdav_connection(
            "Synthetic WebDAV".into(),
            "https://synthetic.example/dav".into(),
            Zeroizing::new("synthetic-user".into()),
            Zeroizing::new("synthetic-password".into()),
        )
        .expect("synthetic WebDAV connection must start");
    let root_http = support::FakeHttp::default();
    root_http.push(Ok(remote_response(207, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)));
    root_http.drive(&fixture.core, &mut fixture.platform, add, 100);
    let connection = fixture.core.list_connections()[0].id.clone();
    (fixture, support::FakeHttp::default(), connection)
}

fn remote_response(status: u16, bytes: &[u8]) -> keeva_core::HttpResponse {
    keeva_core::HttpResponse {
        status,
        headers: vec![keeva_core::HttpHeader {
            name: "ETag".into(),
            value: Zeroizing::new("\"synthetic-created-version\"".into()),
        }],
        body: Zeroizing::new(bytes.to_vec()),
    }
}

#[test]
fn webdav_remote_create_without_key_skips_local_picker_and_verifies_wire_payload() {
    use keepass::{Database, DatabaseKey};
    use keeva_core::HttpMethod;

    let (mut fixture, http, connection) = webdav_create_fixture();
    let begin = fixture.core.create_vault_at(
        "New",
        PASSWORD,
        false,
        CreateDestination::Remote {
            connection_id: connection,
            folder_path: "/".into(),
        },
    );
    assert!(
        matches!(
            begin.effects.as_slice(),
            [Effect::KeychainGet {
                interactive: false,
                ..
            }]
        ),
        "remote creation without a local key must not request a file picker"
    );
    let check = advance(&mut fixture, begin);
    assert!(check.effects.is_empty());
    let [check_task] = check.http_tasks.as_slice() else {
        panic!("WebDAV creation must run PROPFIND existence check first");
    };
    assert!(!check_task.mutating);
    http.push(Ok(remote_response(404, b"")));
    let credential = http
        .run_task(&fixture.core, *check_task, 29)
        .expect("WebDAV existence check must complete");
    let check_request = http.last_request().expect("PROPFIND must be recorded");
    assert_eq!(check_request.method, HttpMethod::Propfind);
    assert_eq!(check_request.header("Depth"), Some("0"));
    assert_eq!(
        check_request.url.as_str(),
        "https://synthetic.example/dav/New.kdbx"
    );
    let upload = advance(&mut fixture, credential);
    assert!(upload.effects.is_empty());
    let [task] = upload.http_tasks.as_slice() else {
        panic!("remote creation must upload the encrypted candidate");
    };
    assert!(
        task.mutating,
        "remote creation must register a mutating PUT"
    );
    http.push(Ok(remote_response(201, b"")));
    let read = http
        .run_task(&fixture.core, *task, 30)
        .expect("remote create write must be claimable while locked");
    let request = http
        .last_request()
        .expect("remote create upload request must be recorded");
    assert_eq!(request.method, HttpMethod::Put);
    assert_eq!(
        request.header("If-None-Match"),
        Some("*"),
        "remote creation must refuse overwriting an existing vault"
    );
    assert_eq!(
        request.url.as_str(),
        "https://synthetic.example/dav/New.kdbx"
    );
    let bytes = request.body;
    Database::open(
        &mut bytes.as_slice(),
        DatabaseKey::new().with_password(PASSWORD),
    )
    .expect("wire-payload KDBX round-trip must authenticate the synthetic password");
    assert!(
        !read.events.contains(&Event::Created),
        "upload alone must not publish creation"
    );
    assert!(
        fixture.core.access_view().recent.is_empty(),
        "upload alone must not publish a recent"
    );
    http.push(Ok(remote_response(200, &bytes)));
    let events = http.drive(&fixture.core, &mut fixture.platform, read, 31);
    assert!(
        events.contains(&Event::Created),
        "authenticated remote readback must publish creation"
    );
    let view = fixture.core.access_view();
    assert_eq!(view.phase, AccessPhase::Locked);
    assert_eq!(view.recent.len(), 1);
    assert!(
        fixture.platform.references().is_empty(),
        "remote vaults must not acquire local references"
    );
    assert_eq!(http.count(HttpMethod::Propfind), 1);
    assert_eq!(http.count(HttpMethod::Put), 1);
    assert_eq!(http.count(HttpMethod::Get), 1);
}

#[test]
fn create_vault_validated_normalizes_whitespace_folder_and_rejects_invalid_inputs() {
    use keeva_core::HttpMethod;

    let (mut fixture, http, connection) = webdav_create_fixture();
    assert!(
        fixture
            .core
            .create_vault_validated(
                "   ",
                PASSWORD,
                PASSWORD,
                false,
                CreateDestination::Remote {
                    connection_id: connection.clone(),
                    folder_path: "   ".into(),
                },
            )
            .is_err()
    );
    assert!(fixture.core.access_view().recent.is_empty());

    let begin = fixture
        .core
        .create_vault_validated(
            "New",
            PASSWORD,
            PASSWORD,
            false,
            CreateDestination::Remote {
                connection_id: connection,
                folder_path: "   \t ".into(),
            },
        )
        .expect("valid input with whitespace folder must start remote creation");
    let check = advance(&mut fixture, begin);
    let [check_task] = check.http_tasks.as_slice() else {
        panic!("expected PROPFIND task");
    };
    http.push(Ok(remote_response(404, b"")));
    let credential = http.run_task(&fixture.core, *check_task, 29).unwrap();
    let upload = advance(&mut fixture, credential);
    let [task] = upload.http_tasks.as_slice() else {
        panic!("expected upload task");
    };
    http.push(Ok(remote_response(201, b"")));
    let read = http.run_task(&fixture.core, *task, 30).unwrap();
    let request = http.last_request().unwrap();
    assert_eq!(request.method, HttpMethod::Put);
    assert_eq!(
        request.url.as_str(),
        "https://synthetic.example/dav/New.kdbx"
    );
    http.push(Ok(remote_response(200, &request.body)));
    let events = http.drive(&fixture.core, &mut fixture.platform, read, 31);
    assert!(events.contains(&Event::Created));
}

fn dropbox_create_fixture() -> (Fixture, support::FakeHttp, String) {
    let mut fixture = Fixture::new();
    let settings = fixture
        .core
        .set_custom_dropbox_app_key(Some("synthetic-client-id"))
        .unwrap();
    fixture.run(settings);
    let auth = fixture.core.begin_dropbox_auth().unwrap();
    let [
        Effect::WakeAt { .. },
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = auth.effects.as_slice()
    else {
        panic!("Dropbox authorization must schedule wake timer before OpenWebAuth");
    };
    let url = url::Url::parse(auth_url).unwrap();
    let state = url.query_pairs().find(|(key, _)| key == "state").unwrap().1;
    let mut callback = url::Url::parse("keeva://auth/dropbox").unwrap();
    callback
        .query_pairs_mut()
        .append_pair("code", "synthetic-code")
        .append_pair("state", &state);
    let exchange = fixture.core.report(
        Outcome::WebAuthOpened {
            token: *token,
            result: Ok(Zeroizing::new(callback.into())),
        },
        100,
    );
    let auth_http = support::FakeHttp::default();
    auth_http.push(Ok(remote_response(200, br#"{"access_token":"synthetic-access-token","refresh_token":"synthetic-refresh-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)));
    auth_http.push(Ok(remote_response(
        200,
        br#"{"account_id":"synthetic-account","name":{"display_name":"Synthetic Dropbox"}}"#,
    )));
    auth_http.push(Ok(remote_response(
        200,
        br#"{"entries":[],"cursor":"synthetic-root-cursor","has_more":false}"#,
    )));
    let events = auth_http.drive(&fixture.core, &mut fixture.platform, exchange, 100);
    assert!(events.contains(&Event::ConnectionsChanged));
    let connection = fixture.core.list_connections()[0].id.clone();
    (fixture, support::FakeHttp::default(), connection)
}

fn remote_create_fixture(dropbox: bool) -> (Fixture, support::FakeHttp, String) {
    if dropbox {
        dropbox_create_fixture()
    } else {
        webdav_create_fixture()
    }
}

fn prepared_remote_upload(
    fixture: &mut Fixture,
    http: &support::FakeHttp,
    connection: &str,
    with_key: bool,
) -> Reply {
    let begin = fixture.core.create_vault_at(
        "New",
        PASSWORD,
        with_key,
        CreateDestination::Remote {
            connection_id: connection.into(),
            folder_path: "/".into(),
        },
    );
    let credential = if with_key {
        let write = pick(fixture, begin, Some(KEY), "keyx");
        assert!(
            matches!(write.effects.as_slice(), [Effect::WriteNewFile { .. }]),
            "remote creation must write the key without asking for a local vault destination"
        );
        let key_read = advance(fixture, write);
        let credential = advance(fixture, key_read);
        assert!(fixture.platform.file_bytes(KEY).is_some());
        credential
    } else {
        begin
    };
    // A live Dropbox credential skips the Keychain read and starts the upload at once.
    if credential.effects.is_empty() && !credential.http_tasks.is_empty() {
        return credential;
    }
    assert!(matches!(
        credential.effects.as_slice(),
        [Effect::KeychainGet {
            interactive: false,
            ..
        }]
    ));
    let first = advance(fixture, credential);
    let is_webdav =
        fixture.core.list_connections().iter().any(|c| {
            c.id == connection && c.kind == keeva_core::connections::ConnectionKind::WebDav
        });
    if !is_webdav {
        return first;
    }
    let [check_task] = first.http_tasks.as_slice() else {
        panic!("WebDAV creation must queue PROPFIND existence check first");
    };
    assert!(!check_task.mutating);
    http.push(Ok(remote_response(404, b"")));
    let next_credential = http
        .run_task(&fixture.core, *check_task, 199)
        .expect("WebDAV existence check must succeed");
    assert_eq!(
        http.last_request().unwrap().method,
        keeva_core::HttpMethod::Propfind
    );
    assert_eq!(http.last_request().unwrap().header("Depth"), Some("0"));
    advance(fixture, next_credential)
}

fn created_upload_response(dropbox: bool) -> keeva_core::HttpResponse {
    if dropbox {
        remote_response(200, br#"{"id":"id:synthetic-created-file","path_display":"/New.kdbx","rev":"synthetic-created-rev"}"#)
    } else {
        remote_response(201, b"")
    }
}

fn created_download_response(dropbox: bool, bytes: &[u8]) -> keeva_core::HttpResponse {
    let mut response = remote_response(200, bytes);
    if dropbox {
        response.headers = vec![keeva_core::HttpHeader {
            name: "Dropbox-API-Result".into(),
            value: Zeroizing::new(
                r#"{"id":"id:synthetic-created-file","rev":"synthetic-created-rev"}"#.into(),
            ),
        }];
    }
    response
}

fn wrote_remote(
    fixture: &mut Fixture,
    http: &support::FakeHttp,
    upload: Reply,
    dropbox: bool,
) -> Reply {
    assert!(upload.effects.is_empty());
    let [task] = upload.http_tasks.as_slice() else {
        panic!("prepared remote creation must have exactly one upload task");
    };
    assert!(task.mutating);
    http.push(Ok(created_upload_response(dropbox)));
    let read = http
        .run_task(&fixture.core, *task, 200)
        .expect("remote creation write must be claimable");
    assert!(!read.events.contains(&Event::Created));
    assert!(fixture.core.access_view().recent.is_empty());
    // A live Dropbox credential skips the Keychain read and starts the readback at once.
    if read.effects.is_empty() && !read.http_tasks.is_empty() {
        return read;
    }
    assert!(matches!(
        read.effects.as_slice(),
        [Effect::KeychainGet {
            interactive: false,
            ..
        }]
    ));
    advance(fixture, read)
}

fn assert_wire_payload_bytes(fixture: &Fixture, bytes: &[u8], with_key: bool) {
    use keepass::{Database, DatabaseKey};
    let mut key = DatabaseKey::new().with_password(PASSWORD);
    if with_key {
        let key_bytes = fixture
            .platform
            .file_bytes(KEY)
            .expect("created local key must be available");
        key = key.with_keyfile(&mut &key_bytes[..]).unwrap();
        assert!(
            Database::open(&mut &*bytes, DatabaseKey::new().with_password(PASSWORD)).is_err(),
            "the actual upload must require the local key"
        );
    }
    assert!(
        Database::open(
            &mut &*bytes,
            DatabaseKey::new().with_password("synthetic-wrong-password")
        )
        .is_err(),
        "the actual upload must reject a wrong password"
    );
    Database::open(&mut &*bytes, key)
        .expect("wire-payload KDBX round-trip must authenticate the original synthetic factors");
}

#[test]
fn remote_creation_with_and_without_local_key_uploads_only_authenticated_kdbx() {
    use keeva_core::HttpMethod;
    use keeva_core::VaultSourceKind;
    use keeva_core::remote::cache::RemoteCacheStore;
    for dropbox in [false, true] {
        for with_key in [false, true] {
            let (mut fixture, http, connection) = remote_create_fixture(dropbox);
            let upload = prepared_remote_upload(&mut fixture, &http, &connection, with_key);
            assert!(upload.effects.is_empty());
            let [task] = upload.http_tasks.as_slice() else {
                unreachable!()
            };
            assert!(task.mutating);
            let read = wrote_remote(&mut fixture, &http, upload, dropbox);
            let request = http
                .last_request()
                .expect("remote upload request must be recorded");
            assert_wire_payload_bytes(&fixture, &request.body, with_key);
            let bytes = request.body.clone();
            if dropbox {
                assert!(
                    request.method == HttpMethod::Post
                        && request.url.as_str() == "https://content.dropboxapi.com/2/files/upload"
                );
                let args = request.header("Dropbox-API-Arg").unwrap();
                let args: serde_json::Value = serde_json::from_str(args).unwrap();
                assert!(
                    args["mode"] == "add"
                        && args["autorename"] == false
                        && args["strict_conflict"] == true,
                    "Dropbox creation must refuse overwriting and renaming"
                );
                assert!(
                    args["path"] == "/New.kdbx",
                    "only the vault destination may enter HTTP metadata"
                );
            } else {
                assert!(request.method == HttpMethod::Put);
                assert_eq!(request.header("If-None-Match"), Some("*"));
            }
            http.push(Ok(created_download_response(dropbox, &bytes)));
            let events = http.drive(&fixture.core, &mut fixture.platform, read, 201);
            assert!(events.contains(&Event::Created));
            let view = fixture.core.access_view();
            assert_eq!(view.phase, AccessPhase::Locked);
            assert_eq!(view.recent.len(), 1);
            let target = view.target.unwrap();
            assert_eq!(
                target.key_file_name.as_deref(),
                with_key.then_some("New.keyx")
            );
            assert_eq!(
                target.source_kind,
                if dropbox {
                    VaultSourceKind::Dropbox
                } else {
                    VaultSourceKind::WebDav
                }
            );
            assert_eq!(fixture.platform.references().len(), usize::from(with_key));
            let source = if dropbox {
                keeva_core::VaultSource::Dropbox {
                    connection_id: connection,
                    file_id: "id:synthetic-created-file".into(),
                    path_display: "/New.kdbx".into(),
                }
            } else {
                keeva_core::VaultSource::WebDav {
                    connection_id: connection,
                    remote_path: "/dav/New.kdbx".into(),
                }
            };
            assert!(
                RemoteCacheStore::load(fixture.dir.path().to_owned())
                    .read_verified(&target.id, &source)
                    .is_some(),
                "creation must persist the authenticated ciphertext cache before publishing success"
            );
        }
    }
}

#[test]
fn remote_create_conflict_keeps_the_written_local_key_without_recent_pollution() {
    for dropbox in [false, true] {
        let (mut fixture, http, connection) = remote_create_fixture(dropbox);
        let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
        let response = if dropbox {
            remote_response(
                409,
                br#"{"error":{".tag":"path","reason":{".tag":"conflict"}}}"#,
            )
        } else {
            remote_response(412, b"")
        };
        http.push(Ok(response));
        let events = http.drive(&fixture.core, &mut fixture.platform, upload, 200);
        assert!(events.contains(&Event::CreateFailed {
            error: OpenError::AlreadyExists,
            key_file: saved("New.keyx")
        }));
        assert!(!events.contains(&Event::Created));
        unpublished(&fixture);
        assert!(
            fixture.platform.file_bytes(KEY).is_some(),
            "a remote conflict must not delete the already written key"
        );
        assert_eq!(
            http.requests().len(),
            if dropbox { 1 } else { 2 },
            "a conflict must never retry the upload"
        );
    }
}

#[test]
fn remote_create_uncertain_upload_never_retries_or_publishes_a_recent() {
    use keeva_core::http::{HttpError, HttpWireFailure};
    for dropbox in [false, true] {
        for timeout in [false, true] {
            let (mut fixture, http, connection) = remote_create_fixture(dropbox);
            let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
            http.push(if timeout {
                Err(HttpWireFailure::AfterSend {
                    kind: HttpError::Timeout,
                    detail: None,
                })
            } else {
                Ok(remote_response(500, b""))
            });
            let events = http.drive(&fixture.core, &mut fixture.platform, upload, 200);
            assert!(events.contains(&Event::CreateFailed {
                error: OpenError::OutcomeUncertain,
                key_file: saved("New.keyx")
            }));
            assert!(!events.contains(&Event::Created));
            unpublished(&fixture);
            assert!(fixture.platform.file_bytes(KEY).is_some());
            assert_eq!(
                http.requests().len(),
                if dropbox { 1 } else { 2 },
                "an uncertain upload must not be replayed"
            );
        }
    }
}

#[test]
fn remote_create_bad_readback_keeps_local_key_and_does_not_publish() {
    for dropbox in [false, true] {
        let (mut fixture, http, connection) = remote_create_fixture(dropbox);
        let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
        let read = wrote_remote(&mut fixture, &http, upload, dropbox);
        http.push(Ok(created_download_response(
            dropbox,
            b"synthetic-corrupt-ciphertext",
        )));
        let events = http.drive(&fixture.core, &mut fixture.platform, read, 201);
        assert!(events.contains(&Event::CreateFailed {
            error: OpenError::OutcomeUncertain,
            key_file: saved("New.keyx")
        }));
        assert!(!events.contains(&Event::Created));
        unpublished(&fixture);
        assert!(fixture.platform.file_bytes(KEY).is_some());
    }
}

#[test]
fn dropbox_create_unauthorized_upload_refreshes_persisted_runtime_key_before_retry() {
    let (mut fixture, http, connection) = dropbox_create_fixture();
    let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
    let [task] = upload.http_tasks.as_slice() else {
        unreachable!()
    };
    http.push(Ok(remote_response(401, b"")));
    let refresh = http.run_task(&fixture.core, *task, 200).unwrap();
    let bytes = http.requests()[0].body.clone();
    assert!(refresh.effects.is_empty());
    let [refresh_task] = refresh.http_tasks.as_slice() else {
        panic!("401 must request a refresh");
    };
    assert!(!refresh_task.mutating);
    http.push(Ok(remote_response(200, br#"{"access_token":"synthetic-new-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)));
    http.push(Ok(created_upload_response(true)));
    http.push(Ok(created_download_response(true, &bytes)));
    let events = http.drive(&fixture.core, &mut fixture.platform, refresh, 201);
    assert!(
        events.contains(&Event::Created),
        "only a durable refreshed credential may resume creation"
    );
    let recorded = http.requests();
    assert_eq!(
        recorded.len(),
        4,
        "401 permits one authenticated retry and one readback"
    );
    let form =
        url::form_urlencoded::parse(&recorded[1].body).collect::<std::collections::HashMap<_, _>>();
    assert!(
        form.get("client_id")
            .is_some_and(|key| key == "synthetic-client-id"),
        "refresh must use the persisted runtime application key"
    );
    assert!(
        recorded[2].body.as_slice() == bytes.as_slice(),
        "the retry must retain the encrypted candidate"
    );
}

#[test]
fn remote_creation_shutdown_or_epoch_change_revokes_unstarted_and_late_uploads() {
    use std::sync::Mutex;
    for dropbox in [false, true] {
        for shutdown in [false, true] {
            for started in [false, true] {
                let (mut fixture, http, connection) = remote_create_fixture(dropbox);
                let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
                let [task] = upload.http_tasks.as_slice() else {
                    unreachable!()
                };
                let task = *task;
                if started {
                    assert!(fixture.core.claim_effect(task.token));
                    assert!(!fixture.core.claim_effect(task.token));
                    let revoke_reply = Mutex::new(None);
                    let transport = http.hook(|_| {
                        *revoke_reply.lock().unwrap() = Some(if shutdown {
                            fixture.core.shutdown()
                        } else {
                            fixture.core.lock()
                        });
                        Ok(support::FakeHttp::into_wire(created_upload_response(
                            dropbox,
                        )))
                    });
                    let late = fixture.core.run_http_task(task.token, &transport, 201);
                    fixture.run(
                        revoke_reply
                            .into_inner()
                            .unwrap()
                            .expect("in-flight hook must revoke"),
                    );
                    assert!(
                        late.events.is_empty(),
                        "a revoked upload receipt cannot publish success"
                    );
                    assert!(
                        late.effects.is_empty() && late.http_tasks.is_empty(),
                        "a revoked upload receipt cannot start readback"
                    );
                    assert_eq!(http.requests().len(), if dropbox { 1 } else { 2 });
                } else {
                    let revoke = if shutdown {
                        fixture.core.shutdown()
                    } else {
                        fixture.core.lock()
                    };
                    fixture.run(revoke);
                    assert!(!fixture.core.claim_effect(task.token));
                    let unstarted = fixture.core.run_http_task(task.token, &http, 201);
                    assert!(
                        unstarted.events.is_empty()
                            && unstarted.effects.is_empty()
                            && unstarted.http_tasks.is_empty(),
                        "a revoked unstarted task must do nothing"
                    );
                    assert_eq!(
                        http.count(keeva_core::HttpMethod::Put),
                        0,
                        "a revoked unstarted task must not reach PUT transport"
                    );
                    assert_eq!(http.requests().len(), usize::from(!dropbox));
                }
                assert!(!fixture.core.claim_effect(task.token));
                assert!(fixture.core.access_view().recent.is_empty());
                assert!(fixture.platform.references().is_empty());
                assert!(fixture.platform.file_bytes(KEY).is_some());
            }
        }
    }
}

#[test]
fn remote_create_persistence_failure_cannot_report_created_or_retain_a_recent() {
    for cache_failure in [false, true] {
        let (mut fixture, http, connection) = webdav_create_fixture();
        let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
        let read = wrote_remote(&mut fixture, &http, upload, false);
        let bytes = http
            .last_request()
            .expect("upload request must be recorded")
            .body;
        let target = fixture.dir.path().join(if cache_failure {
            "remote-cache/remote-cache-v1.json"
        } else {
            "access-v2.json"
        });
        std::fs::create_dir(&target).expect("synthetic destination obstruction must be created");
        http.push(Ok(created_download_response(false, &bytes)));
        let events = http.drive(&fixture.core, &mut fixture.platform, read, 201);
        assert!(
            events.contains(&Event::CreateFailed {
                error: OpenError::Io,
                key_file: saved("New.keyx")
            }),
            "cache and recent persistence are both required for successful creation"
        );
        assert!(!events.contains(&Event::Created));
        unpublished(&fixture);
        assert!(fixture.platform.file_bytes(KEY).is_some());
    }
}

#[test]
fn dropbox_create_readback_requires_the_uploaded_file_identity_and_revision() {
    for wrong_identity in [false, true] {
        let (mut fixture, http, connection) = dropbox_create_fixture();
        let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
        let read = wrote_remote(&mut fixture, &http, upload, true);
        let bytes = http
            .last_request()
            .expect("upload request must be recorded")
            .body;
        let mut response = created_download_response(true, &bytes);
        response.headers[0].value = Zeroizing::new(
            if wrong_identity {
                r#"{"id":"id:other-synthetic-file","rev":"synthetic-created-rev"}"#
            } else {
                r#"{"id":"id:synthetic-created-file","rev":"other-synthetic-rev"}"#
            }
            .into(),
        );
        http.push(Ok(response));
        let events = http.drive(&fixture.core, &mut fixture.platform, read, 201);
        assert!(
            events.contains(&Event::CreateFailed {
                error: if wrong_identity {
                    OpenError::Io
                } else {
                    OpenError::OutcomeUncertain
                },
                key_file: saved("New.keyx"),
            }),
            "mismatched readback identity or revision must fail with the saved local key"
        );
        assert!(!events.contains(&Event::Created));
        unpublished(&fixture);
    }
}

#[test]
fn disabling_dropbox_revokes_creation_at_local_key_and_remote_http_stages() {
    for stage in 0..4 {
        let (mut fixture, http, connection) = dropbox_create_fixture();
        let begin = fixture.core.create_vault_at(
            "New",
            PASSWORD,
            true,
            CreateDestination::Remote {
                connection_id: connection,
                folder_path: "/".into(),
            },
        );
        let pending = if stage == 0 {
            begin
        } else {
            let write = pick(&mut fixture, begin, Some(KEY), "keyx");
            if stage == 1 {
                write
            } else {
                let key_read = advance(&mut fixture, write);
                let credential = advance(&mut fixture, key_read);
                // The cached Dropbox credential may already have queued the upload.
                let upload = if credential.effects.is_empty() && !credential.http_tasks.is_empty() {
                    credential
                } else {
                    advance(&mut fixture, credential)
                };
                if stage == 2 {
                    upload
                } else {
                    wrote_remote(&mut fixture, &http, upload, true)
                }
            }
        };
        let disabled = fixture.core.set_custom_dropbox_app_key(None).unwrap();
        fixture.run(disabled);
        let events = http.drive(&fixture.core, &mut fixture.platform, pending, 300);
        assert!(
            !events.contains(&Event::Created),
            "disabled Dropbox creation cannot publish success"
        );
        assert!(fixture.core.access_view().recent.is_empty());
        assert!(fixture.platform.references().is_empty());
        assert!(fixture.platform.save_grants_are_empty());
        assert_eq!(
            http.requests().len(),
            usize::from(stage == 3),
            "disabled creation cannot begin an unstarted upload or readback"
        );
    }
}

#[test]
fn claimed_dropbox_refresh_remains_owned_after_disable_and_lock_until_its_late_store() {
    let (mut fixture, http, connection) = dropbox_create_fixture();
    let upload = prepared_remote_upload(&mut fixture, &http, &connection, false);
    let [upload_task] = upload.http_tasks.as_slice() else {
        unreachable!()
    };
    http.push(Ok(remote_response(401, b"")));
    let refresh = http.run_task(&fixture.core, *upload_task, 200).unwrap();
    let [refresh_task] = refresh.http_tasks.as_slice() else {
        unreachable!()
    };
    http.push(Ok(remote_response(200, br#"{"access_token":"synthetic-new-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)));
    let store = http.run_task(&fixture.core, *refresh_task, 201).unwrap();
    let [Effect::KeychainPut { token, .. }] = store.effects.as_slice() else {
        panic!("refresh must persist before retrying the upload");
    };
    assert!(fixture.core.claim_effect(*token));
    let disabled = fixture.core.set_custom_dropbox_app_key(None).unwrap();
    fixture.run(disabled);
    fixture.run(fixture.core.lock());
    assert!(
        matches!(
            fixture.core.delete_connection(&connection),
            Err(keeva_core::RemoteError::Busy)
        ),
        "a claimed credential store must prevent deletion until its receipt arrives"
    );
    let receipt = keeva_platform::execute_effect(
        &fixture.platform,
        store.effects.into_iter().next().unwrap(),
    )
    .0
    .unwrap();
    let late = fixture.core.report(receipt, 202);
    assert!(
        late.events.is_empty(),
        "cancelled refresh persistence cannot publish or retry"
    );
    assert!(
        late.effects.is_empty() && late.http_tasks.is_empty(),
        "cancelled refresh persistence cannot issue another request"
    );
    let removed = fixture
        .core
        .delete_connection(&connection)
        .expect("late receipt must release credential ownership");
    fixture.run(removed);
    assert!(
        fixture.platform.keychain().is_empty(),
        "removed credentials cannot be recreated by an owned late store"
    );
    assert!(fixture.core.access_view().recent.is_empty());
}

#[test]
fn remote_creation_late_readback_after_shutdown_or_epoch_change_never_publishes() {
    use std::sync::Mutex;
    for dropbox in [false, true] {
        for shutdown in [false, true] {
            let (mut fixture, http, connection) = remote_create_fixture(dropbox);
            let upload = prepared_remote_upload(&mut fixture, &http, &connection, true);
            let read = wrote_remote(&mut fixture, &http, upload, dropbox);
            let bytes = http
                .last_request()
                .expect("upload request must be recorded")
                .body;
            let [read_task] = read.http_tasks.as_slice() else {
                unreachable!()
            };
            let revoke_reply = Mutex::new(None);
            let transport = http.hook(|_| {
                *revoke_reply.lock().unwrap() = Some(if shutdown {
                    fixture.core.shutdown()
                } else {
                    fixture.core.lock()
                });
                Ok(support::FakeHttp::into_wire(created_download_response(
                    dropbox, &bytes,
                )))
            });
            let late = fixture.core.run_http_task(read_task.token, &transport, 202);
            fixture.run(
                revoke_reply
                    .into_inner()
                    .unwrap()
                    .expect("in-flight hook must revoke"),
            );
            assert!(
                late.events.is_empty(),
                "a revoked readback cannot publish a created vault"
            );
            assert!(
                late.effects.is_empty() && late.http_tasks.is_empty(),
                "a revoked readback cannot start another effect"
            );
            assert!(fixture.core.access_view().recent.is_empty());
            assert!(fixture.platform.references().is_empty());
            assert!(fixture.platform.file_bytes(KEY).is_some());
        }
    }
}

#[test]
fn create_destination_debug_omits_remote_metadata() {
    let destination = CreateDestination::Remote {
        connection_id: "synthetic-sensitive-connection".into(),
        folder_path: "/synthetic-sensitive-folder".into(),
    };
    let debug = format!("{destination:?}");
    assert!(
        !debug.contains("synthetic-sensitive-connection"),
        "destination debug must not disclose the connection identity"
    );
    assert!(
        !debug.contains("synthetic-sensitive-folder"),
        "destination debug must not disclose the remote path"
    );
    assert!(
        debug.contains("Remote"),
        "destination debug may retain only its source kind"
    );
}

#[test]
fn create_vault_new_file_written_unexpected_promotes_to_outcome_uncertain() {
    // 1. Key NewFileWritten -> Unexpected promotes to OpenError::OutcomeUncertain + Uncertain key state.
    let mut f = Fixture::new();
    let key_picker = f.core.create_vault("New", PASSWORD, true);
    let vault_picker = pick(&mut f, key_picker, Some(KEY), "keyx");
    let write_key = pick(&mut f, vault_picker, Some(VAULT), "kdbx");
    let key_token = match write_key.effects.as_slice() {
        [Effect::WriteNewFile { token, .. }] => *token,
        other => panic!("expected WriteNewFile for key, got {} effects", other.len()),
    };
    assert!(f.core.claim_effect(key_token));
    let key_fail = f.core.report(
        Outcome::NewFileWritten {
            token: key_token,
            result: Err(keeva_core::FileError::Unexpected),
        },
        1,
    );
    assert!(matches!(
        key_fail.events.as_slice(),
        [Event::CreateFailed {
            error: OpenError::OutcomeUncertain,
            key_file: Some(CreatedKeyFileState::Uncertain { display_name }),
        }] if display_name.as_deref() == Some("New.keyx")
    ));

    // 2. Vault NewFileWritten -> Unexpected promotes to OpenError::OutcomeUncertain.
    let mut f = Fixture::new();
    let vault_picker = f.core.create_vault("New", PASSWORD, false);
    let write_vault = pick(&mut f, vault_picker, Some(VAULT), "kdbx");
    let vault_token = match write_vault.effects.as_slice() {
        [Effect::WriteNewFile { token, .. }] => *token,
        other => panic!(
            "expected WriteNewFile for vault, got {} effects",
            other.len()
        ),
    };
    assert!(f.core.claim_effect(vault_token));
    let vault_fail = f.core.report(
        Outcome::NewFileWritten {
            token: vault_token,
            result: Err(keeva_core::FileError::Unexpected),
        },
        2,
    );
    assert!(matches!(
        vault_fail.events.as_slice(),
        [Event::CreateFailed {
            error: OpenError::OutcomeUncertain,
            key_file: None,
        }]
    ));

    // 3. Post-create ReadVault FileRead -> Unexpected maps to OpenError::Io (read error, not OutcomeUncertain).
    let mut f = Fixture::new();
    let vault_picker = f.core.create_vault("New", PASSWORD, false);
    let write_vault = pick(&mut f, vault_picker, Some(VAULT), "kdbx");
    let [effect] = write_vault.effects.try_into().unwrap();
    let (written, _) = run_effect(&f.core, &mut f.platform, effect);
    let read_back = f.core.report(written.unwrap(), 3);
    let read_token = match read_back.effects.as_slice() {
        [Effect::ReadFile { token, .. }] => *token,
        other => panic!("expected ReadFile readback, got {} effects", other.len()),
    };
    let read_fail = f.core.report(
        Outcome::FileRead {
            token: read_token,
            result: Err(keeva_core::FileError::Unexpected),
        },
        4,
    );
    assert!(matches!(
        read_fail.events.as_slice(),
        [Event::CreateFailed {
            error: OpenError::Io,
            key_file: None,
        }]
    ));
}

#[test]
fn create_with_missing_os_display_name_completes_readback_and_preserves_none_on_key_file_failure() {
    let mut f = Fixture::new();
    f.platform.set_omit_display_name(true);
    f.platform.set_next_save(Some("/syn/MissingKey.keyx"));
    let pick_key = f.core.create_vault("CreatedWithoutMeta", PASSWORD, true);
    let key_pick_token = match &pick_key.effects[0] {
        Effect::PickSaveFile { token, .. } => *token,
        _ => panic!("expected key save picker"),
    };
    let key_grant = match step(&mut f, pick_key) {
        Outcome::SaveFilePicked {
            result: Ok(Some(grant)),
            ..
        } => grant,
        other => panic!("expected key grant, got {other:?}"),
    };
    assert_eq!(key_grant.display_name, None);

    f.platform
        .set_next_save(Some("/syn/CreatedWithoutMeta.kdbx"));
    let pick_vault = f.core.report(
        Outcome::SaveFilePicked {
            token: key_pick_token,
            result: Ok(Some(key_grant)),
        },
        0,
    );
    let vault_pick_token = match &pick_vault.effects[0] {
        Effect::PickSaveFile { token, .. } => *token,
        _ => panic!("expected vault save picker"),
    };
    let vault_grant = match step(&mut f, pick_vault) {
        Outcome::SaveFilePicked {
            result: Ok(Some(grant)),
            ..
        } => grant,
        other => panic!("expected vault grant, got {other:?}"),
    };
    assert_eq!(vault_grant.display_name, None);

    let write_reply = f.core.report(
        Outcome::SaveFilePicked {
            token: vault_pick_token,
            result: Ok(Some(vault_grant)),
        },
        0,
    );
    let (events, _) = f.run(write_reply);
    assert!(events.contains(&Event::Created));
    let target = f.core.access_view().target.unwrap();
    assert_eq!(target.display_name.as_deref(), Some("CreatedWithoutMeta"));
    assert_eq!(target.file_name, None);
    assert_eq!(target.key_file_name, None);

    f.unlock(&target.id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);

    // Key file uncertain failure preserves None display_name without fabricating a localized placeholder.
    let mut f2 = Fixture::new();
    f2.platform.set_omit_display_name(true);
    f2.platform.set_next_save(Some("/syn/UncertainKey.keyx"));
    let pick1 = f2.core.create_vault("UncertainVault", PASSWORD, true);
    let picked1 = advance(&mut f2, pick1);
    f2.platform.set_next_save(Some("/syn/UncertainVault.kdbx"));
    f2.platform.set_write_uncertain(true);
    let picked2 = advance(&mut f2, picked1);
    let (fail_events, _) = f2.run(picked2);
    assert!(fail_events.contains(&Event::CreateFailed {
        error: OpenError::OutcomeUncertain,
        key_file: Some(CreatedKeyFileState::Uncertain { display_name: None }),
    }));
}

#[test]
fn webdav_create_existing_target_aborts_before_put_when_propfind_sees_existing_file() {
    use keeva_core::HttpMethod;
    let (mut fixture, http, connection) = webdav_create_fixture();
    let begin = fixture.core.create_vault_at(
        "New",
        PASSWORD,
        true,
        CreateDestination::Remote {
            connection_id: connection,
            folder_path: "/".into(),
        },
    );
    let write_key = pick(&mut fixture, begin, Some(KEY), "keyx");
    let key_read = advance(&mut fixture, write_key);
    let credential = advance(&mut fixture, key_read);
    let check = advance(&mut fixture, credential);
    assert_eq!(check.http_tasks.len(), 1);
    http.push(Ok(remote_response(207, b"")));
    let events = http.drive(&fixture.core, &mut fixture.platform, check, 200);
    assert!(events.contains(&Event::CreateFailed {
        error: OpenError::AlreadyExists,
        key_file: saved("New.keyx"),
    }));
    assert!(!events.contains(&Event::Created));
    assert_eq!(http.count(HttpMethod::Propfind), 1);
    assert_eq!(http.count(HttpMethod::Put), 0);
    unpublished(&fixture);
    assert!(fixture.platform.file_bytes(KEY).is_some());
}

#[test]
fn webdav_create_unquoted_etag_readback_records_writable_vault() {
    use keeva_core::HttpMethod;
    let (mut fixture, http, connection) = webdav_create_fixture();
    let upload = prepared_remote_upload(&mut fixture, &http, &connection, false);
    let read = wrote_remote(&mut fixture, &http, upload, false);
    let bytes = http
        .last_request()
        .expect("upload request must be recorded")
        .body;
    http.push(Ok(keeva_core::HttpResponse {
        status: 200,
        headers: vec![keeva_core::HttpHeader {
            name: "ETag".into(),
            value: Zeroizing::new("vFB2XpS-Rb6gyRaG-w9Fjw".into()),
        }],
        body: bytes,
    }));
    let events = http.drive(&fixture.core, &mut fixture.platform, read, 201);
    assert!(events.contains(&Event::Created));
    let target = fixture.core.access_view().target.unwrap();
    assert!(!target.read_only);
    assert_eq!(http.count(HttpMethod::Propfind), 1);
    assert_eq!(http.count(HttpMethod::Put), 1);
    assert_eq!(http.count(HttpMethod::Get), 1);
}
