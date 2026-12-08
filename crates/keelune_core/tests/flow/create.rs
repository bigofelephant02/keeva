use super::*;
use keelune_core::{CreateDestination, CreatedKeyFileState, Effect, Outcome, Reply};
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
    f.platform.next_save = path.map(str::to_owned);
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
    assert_eq!(target.file_name, "New.kdbx");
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
        display_name: name.into(),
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
        f.platform.next_save = Some(KEY.into());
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
            f.platform.next_save = Some("/synthetic/nEW.KEYX".into());
            f.platform.pick_save_file("New.kdbx", &["keyx".into()])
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
    f.platform.write_uncertain = true;
    let write = selected(&mut f);
    let uncertain = advance(&mut f, write);
    failed(
        &mut f,
        uncertain,
        OpenError::OutcomeUncertain,
        Some(CreatedKeyFileState::Uncertain {
            display_name: "New.keyx".into(),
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
        file.display_name = "Actual.keyx".into();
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
    let receipt = keelune_platform::execute_effect(&mut f.platform, effect)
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
    let mut root_http = support::FakeHttp::default();
    root_http.push(Ok(remote_response(207, br#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#)));
    root_http.drive(&fixture.core, &mut fixture.platform, add, 100);
    let connection = fixture.core.list_connections()[0].id.clone();
    (fixture, support::FakeHttp::default(), connection)
}

fn remote_response(status: u16, bytes: &[u8]) -> keelune_platform::HttpResponse {
    keelune_platform::HttpResponse {
        status,
        headers: vec![keelune_platform::HttpHeader {
            name: "ETag".into(),
            value: Zeroizing::new("\"synthetic-created-version\"".into()),
        }],
        body: Zeroizing::new(bytes.to_vec()),
    }
}

#[test]
fn webdav_remote_create_without_key_skips_local_picker_and_verifies_wire_payload() {
    use keelune_platform::HttpMethod;
    use keepass::{Database, DatabaseKey};

    let (mut fixture, mut http, connection) = webdav_create_fixture();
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
        matches!(begin.effects.as_slice(), [Effect::KeychainGet { .. }]),
        "remote creation without a local key must not request a file picker"
    );
    let upload = advance(&mut fixture, begin);
    let [Effect::HttpRequest { request, .. }] = upload.effects.as_slice() else {
        panic!("remote creation must upload the encrypted candidate");
    };
    assert!(
        request.method == HttpMethod::Put && request.mutating,
        "remote creation must register a mutating PUT"
    );
    assert!(
        request
            .headers
            .iter()
            .any(|header| header.name.eq_ignore_ascii_case("If-None-Match")
                && header.value.as_str() == "*"),
        "remote creation must refuse overwriting an existing vault"
    );
    assert!(request.url.as_str() == "https://synthetic.example/dav/New.kdbx");
    let bytes = Zeroizing::new(request.body.to_vec());
    Database::open(
        &mut bytes.as_slice(),
        DatabaseKey::new().with_password(PASSWORD),
    )
    .expect("wire-payload KDBX round-trip must authenticate the synthetic password");
    http.push(Ok(remote_response(201, b"")));
    let receipt = http
        .execute(&fixture.core, upload.effects.into_iter().next().unwrap())
        .expect("remote create write must be claimable while locked");
    let read = fixture.core.report(receipt, 30);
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
    assert_eq!(http.count(HttpMethod::Put), 1);
    assert_eq!(http.count(HttpMethod::Get), 1);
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
        Effect::OpenWebAuth {
            token, auth_url, ..
        },
    ] = auth.effects.as_slice()
    else {
        panic!("Dropbox authorization must request the atomic web authorization capability");
    };
    let url = url::Url::parse(auth_url).unwrap();
    let state = url.query_pairs().find(|(key, _)| key == "state").unwrap().1;
    let mut callback = url::Url::parse("keelune://auth/dropbox").unwrap();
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
    let mut auth_http = support::FakeHttp::default();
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

fn prepared_remote_upload(fixture: &mut Fixture, connection: &str, with_key: bool) -> Reply {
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
    assert!(matches!(
        credential.effects.as_slice(),
        [Effect::KeychainGet { .. }]
    ));
    advance(fixture, credential)
}

fn upload_bytes(reply: &Reply) -> Zeroizing<Vec<u8>> {
    let [Effect::HttpRequest { request, .. }] = reply.effects.as_slice() else {
        panic!("prepared remote creation must have exactly one upload request");
    };
    Zeroizing::new(request.body.to_vec())
}

fn created_upload_response(dropbox: bool) -> keelune_platform::HttpResponse {
    if dropbox {
        remote_response(200, br#"{"id":"id:synthetic-created-file","path_display":"/New.kdbx","rev":"synthetic-created-rev"}"#)
    } else {
        remote_response(201, b"")
    }
}

fn created_download_response(dropbox: bool, bytes: &[u8]) -> keelune_platform::HttpResponse {
    let mut response = remote_response(200, bytes);
    if dropbox {
        response.headers = vec![keelune_platform::HttpHeader {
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
    http: &mut support::FakeHttp,
    upload: Reply,
    dropbox: bool,
) -> Reply {
    http.push(Ok(created_upload_response(dropbox)));
    let outcome = http
        .execute(&fixture.core, upload.effects.into_iter().next().unwrap())
        .expect("remote creation write must be claimable");
    let read = fixture.core.report(outcome, 200);
    assert!(!read.events.contains(&Event::Created));
    assert!(fixture.core.access_view().recent.is_empty());
    assert!(matches!(
        read.effects.as_slice(),
        [Effect::KeychainGet { .. }]
    ));
    advance(fixture, read)
}

fn assert_wire_payload(fixture: &Fixture, upload: &Reply, with_key: bool) {
    use keepass::{Database, DatabaseKey};
    let bytes = upload_bytes(upload);
    let mut key = DatabaseKey::new().with_password(PASSWORD);
    if with_key {
        let key_bytes = fixture
            .platform
            .file_bytes(KEY)
            .expect("created local key must be available");
        key = key.with_keyfile(&mut &key_bytes[..]).unwrap();
        assert!(
            Database::open(
                &mut bytes.as_slice(),
                DatabaseKey::new().with_password(PASSWORD)
            )
            .is_err(),
            "the actual upload must require the local key"
        );
    }
    Database::open(&mut bytes.as_slice(), key)
        .expect("wire-payload KDBX round-trip must authenticate the original synthetic factors");
}

#[test]
fn remote_creation_with_and_without_local_key_uploads_only_authenticated_kdbx() {
    use keelune_core::VaultSourceKind;
    use keelune_core::remote::cache::RemoteCacheStore;
    use keelune_platform::HttpMethod;
    for dropbox in [false, true] {
        for with_key in [false, true] {
            let (mut fixture, mut http, connection) = remote_create_fixture(dropbox);
            let upload = prepared_remote_upload(&mut fixture, &connection, with_key);
            assert_wire_payload(&fixture, &upload, with_key);
            let bytes = upload_bytes(&upload);
            let [Effect::HttpRequest { request, .. }] = upload.effects.as_slice() else {
                unreachable!()
            };
            assert!(request.mutating);
            if dropbox {
                assert!(
                    request.method == HttpMethod::Post
                        && request.url.as_str() == "https://content.dropboxapi.com/2/files/upload"
                );
                let args = request
                    .headers
                    .iter()
                    .find(|header| header.name == "Dropbox-API-Arg")
                    .unwrap();
                let args: serde_json::Value = serde_json::from_str(&args.value).unwrap();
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
                assert!(
                    request
                        .headers
                        .iter()
                        .any(|header| header.name.eq_ignore_ascii_case("If-None-Match")
                            && header.value.as_str() == "*")
                );
            }
            let read = wrote_remote(&mut fixture, &mut http, upload, dropbox);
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
                keelune_core::VaultSource::Dropbox {
                    connection_id: connection,
                    file_id: "id:synthetic-created-file".into(),
                    path_display: "/New.kdbx".into(),
                }
            } else {
                keelune_core::VaultSource::WebDav {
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
        let (mut fixture, mut http, connection) = remote_create_fixture(dropbox);
        let upload = prepared_remote_upload(&mut fixture, &connection, true);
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
            1,
            "a conflict must never retry the upload"
        );
    }
}

#[test]
fn remote_create_uncertain_upload_never_retries_or_publishes_a_recent() {
    use keelune_platform::HttpError;
    for dropbox in [false, true] {
        for timeout in [false, true] {
            let (mut fixture, mut http, connection) = remote_create_fixture(dropbox);
            let upload = prepared_remote_upload(&mut fixture, &connection, true);
            http.push(if timeout {
                Err(HttpError::Timeout)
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
                1,
                "an uncertain upload must not be replayed"
            );
        }
    }
}

#[test]
fn remote_create_bad_readback_keeps_local_key_and_does_not_publish() {
    for dropbox in [false, true] {
        let (mut fixture, mut http, connection) = remote_create_fixture(dropbox);
        let upload = prepared_remote_upload(&mut fixture, &connection, true);
        let read = wrote_remote(&mut fixture, &mut http, upload, dropbox);
        http.push(Ok(created_download_response(
            dropbox,
            b"synthetic-corrupt-ciphertext",
        )));
        let events = http.drive(&fixture.core, &mut fixture.platform, read, 201);
        assert!(events.contains(&Event::CreateFailed {
            error: OpenError::Read(ReadError::NotKdbx),
            key_file: saved("New.keyx")
        }));
        assert!(!events.contains(&Event::Created));
        unpublished(&fixture);
        assert!(fixture.platform.file_bytes(KEY).is_some());
    }
}

#[test]
fn dropbox_create_unauthorized_upload_refreshes_persisted_runtime_key_before_retry() {
    let (mut fixture, mut http, connection) = dropbox_create_fixture();
    let upload = prepared_remote_upload(&mut fixture, &connection, true);
    let bytes = upload_bytes(&upload);
    http.push(Ok(remote_response(401, b"")));
    let receipt = http
        .execute(&fixture.core, upload.effects.into_iter().next().unwrap())
        .unwrap();
    let refresh = fixture.core.report(receipt, 200);
    let [Effect::HttpRequest { request, .. }] = refresh.effects.as_slice() else {
        panic!("401 must request a refresh");
    };
    let form =
        url::form_urlencoded::parse(&request.body).collect::<std::collections::HashMap<_, _>>();
    assert!(
        form.get("client_id")
            .is_some_and(|key| key == "synthetic-client-id"),
        "refresh must use the persisted runtime application key"
    );
    http.push(Ok(remote_response(200, br#"{"access_token":"synthetic-new-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)));
    http.push(Ok(created_upload_response(true)));
    http.push(Ok(created_download_response(true, &bytes)));
    let events = http.drive(&fixture.core, &mut fixture.platform, refresh, 201);
    assert!(
        events.contains(&Event::Created),
        "only a durable refreshed credential may resume creation"
    );
    assert_eq!(
        http.requests().len(),
        4,
        "401 permits one authenticated retry and one readback"
    );
    assert!(
        http.requests()[2].body.as_slice() == bytes.as_slice(),
        "the retry must retain the encrypted candidate"
    );
}

#[test]
fn remote_creation_shutdown_or_epoch_change_revokes_unstarted_and_late_uploads() {
    for dropbox in [false, true] {
        for shutdown in [false, true] {
            for started in [false, true] {
                let (mut fixture, mut http, connection) = remote_create_fixture(dropbox);
                let upload = prepared_remote_upload(&mut fixture, &connection, true);
                let [Effect::HttpRequest { token, .. }] = upload.effects.as_slice() else {
                    unreachable!()
                };
                let token = *token;
                let outcome = if started {
                    http.push(Ok(created_upload_response(dropbox)));
                    Some(
                        http.execute(&fixture.core, upload.effects.into_iter().next().unwrap())
                            .unwrap(),
                    )
                } else {
                    None
                };
                let revoke = if shutdown {
                    fixture.core.shutdown()
                } else {
                    fixture.core.lock()
                };
                fixture.run(revoke);
                assert!(!fixture.core.claim_effect(token));
                assert!(!fixture.core.begin_http_task(token));
                if let Some(outcome) = outcome {
                    let late = fixture.core.report(outcome, 201);
                    assert!(
                        late.events.is_empty(),
                        "a revoked upload receipt cannot publish success"
                    );
                    assert!(
                        late.effects.is_empty(),
                        "a revoked upload receipt cannot start readback"
                    );
                }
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
        let (mut fixture, mut http, connection) = webdav_create_fixture();
        let upload = prepared_remote_upload(&mut fixture, &connection, true);
        let bytes = upload_bytes(&upload);
        let read = wrote_remote(&mut fixture, &mut http, upload, false);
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
        let (mut fixture, mut http, connection) = dropbox_create_fixture();
        let upload = prepared_remote_upload(&mut fixture, &connection, true);
        let bytes = upload_bytes(&upload);
        let read = wrote_remote(&mut fixture, &mut http, upload, true);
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
        let (mut fixture, mut http, connection) = dropbox_create_fixture();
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
                let upload = advance(&mut fixture, credential);
                if stage == 2 {
                    upload
                } else {
                    wrote_remote(&mut fixture, &mut http, upload, true)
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
    let (mut fixture, mut http, connection) = dropbox_create_fixture();
    let upload = prepared_remote_upload(&mut fixture, &connection, false);
    http.push(Ok(remote_response(401, b"")));
    let receipt = http
        .execute(&fixture.core, upload.effects.into_iter().next().unwrap())
        .unwrap();
    let refresh = fixture.core.report(receipt, 200);
    http.push(Ok(remote_response(200, br#"{"access_token":"synthetic-new-token","expires_in":14400,"token_type":"bearer","account_id":"synthetic-account"}"#)));
    let refreshed = http
        .execute(&fixture.core, refresh.effects.into_iter().next().unwrap())
        .unwrap();
    let store = fixture.core.report(refreshed, 201);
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
            Err(keelune_core::RemoteError::Busy)
        ),
        "a claimed credential store must prevent deletion until its receipt arrives"
    );
    let receipt = keelune_platform::execute_effect(
        &mut fixture.platform,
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
        late.effects.is_empty(),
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
    for dropbox in [false, true] {
        for shutdown in [false, true] {
            let (mut fixture, mut http, connection) = remote_create_fixture(dropbox);
            let upload = prepared_remote_upload(&mut fixture, &connection, true);
            let bytes = upload_bytes(&upload);
            let read = wrote_remote(&mut fixture, &mut http, upload, dropbox);
            http.push(Ok(created_download_response(dropbox, &bytes)));
            let receipt = http
                .execute(&fixture.core, read.effects.into_iter().next().unwrap())
                .unwrap();
            let revoke = if shutdown {
                fixture.core.shutdown()
            } else {
                fixture.core.lock()
            };
            fixture.run(revoke);
            let late = fixture.core.report(receipt, 202);
            assert!(
                late.events.is_empty(),
                "a revoked readback cannot publish a created vault"
            );
            assert!(
                late.effects.is_empty(),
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
