//! Exchange native-message frames with the production extension over anonymous pipes.
#[allow(dead_code, reason = "the shared fixture also serves other Core flows")]
#[path = "../../../../crates/keeva_core/tests/support/mod.rs"]
mod support;

use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
use keeva_core::{
    AccessIntent, AccessPhase, Core, Effect, PasskeyCreateConfirm, PasskeyCreateTarget, Reply,
    WebPasskeyCreatePhase, WebTotpBindConfirm, WebTotpBindPhase, WebTotpBindTarget, Zeroizing,
    workspace::Scope,
};
use keeva_platform::LocalIpcEvent;
use serde_json::{Value, json};
use std::{
    collections::VecDeque,
    io::{BufRead, BufReader, Write},
    path::Path,
    process::{Command, Stdio},
};
use support::{FakePlatform, Fixture, PASSWORD, SENTINEL, drive, entries, run_effect};

#[test]
fn extension_pairs_unlocks_and_releases_one_field_once() {
    let mut fixture = Fixture::new();
    let library = fixture.open("/syn/a.kdbx");
    fixture.run(fixture.core.autofill_set_enabled(true));
    assert!(fixture.core.autofill_view().listening);
    let connection = fixture.platform.connect("ipc.sock").unwrap();
    fixture.run(fixture.core.autofill_local_event(
        LocalIpcEvent::Connected {
            connection_id: connection.clone(),
            peer: "synthetic-helper".into(),
        },
        0,
    ));

    let client = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../crates/keeva_core/tests/chrome/extension.mjs");
    let mut child = Command::new("node")
        .arg(client)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("start Node extension test client");
    let mut input = child.stdin.take().unwrap();
    let mut completed = false;
    for line in BufReader::new(child.stdout.take().unwrap()).lines() {
        let message: Value = serde_json::from_str(&line.unwrap()).unwrap();
        let reply = match message["op"].as_str().unwrap() {
            "packet" => fixture.core.autofill_local_event(
                LocalIpcEvent::Message {
                    connection_id: connection.clone(),
                    bytes: Zeroizing::new(serde_json::to_vec(&message["frame"]).unwrap()),
                },
                0,
            ),
            "approve" => {
                let prompt = fixture.core.autofill_view().pairing.expect("native prompt");
                assert!(fixture.core.autofill_view().client_ids.is_empty());
                fixture
                    .core
                    .autofill_decide_pairing(&prompt.pairing_id, true)
            }
            "lock" => fixture.core.lock(),
            "done" => {
                completed = true;
                break;
            }
            _ => panic!("unknown fixture operation"),
        };
        let activate = reply
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::ActivateWindow));
        fixture.run(reply);
        if activate && fixture.core.autofill_view().pairing.is_none() {
            assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
            fixture.unlock(&library, PASSWORD);
            assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocked);
        }
        let frames: Vec<Value> = fixture
            .platform
            .sent_frames
            .drain(..)
            .map(|(id, bytes)| {
                assert_eq!(id, connection);
                serde_json::from_slice(&bytes).unwrap()
            })
            .collect();
        serde_json::to_writer(&mut input, &frames).unwrap();
        writeln!(input).unwrap();
        input.flush().unwrap();
    }
    drop(input);
    assert!(child.wait().unwrap().success(), "extension client failed");
    assert!(completed, "extension client stopped before its assertions");
    assert_eq!(fixture.core.autofill_view().client_ids.len(), 1);
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
}

// RFC 6238's counter-one vector uses Unix time 59 seconds.
const NOW: u64 = 59_000;
const WEB_TOTP_VAULT: &str = "/syn/web-totp-extension.kdbx";

fn unlocked_web_totp_fixture() -> (Fixture, String, String) {
    let mut fixture = Fixture {
        config: keeva_core::CoreConfig::default(),
        core: Core::new(),
        platform: FakePlatform::default(),
        dir: tempfile::tempdir().unwrap(),
    };
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic login");
        entry.set_unprotected(fields::URL, "https://example.com/login");
        entry.set_unprotected(fields::USERNAME, "synthetic-user");
        entry.set_protected(fields::PASSWORD, SENTINEL);
    }
    let mut encrypted = Zeroizing::new(Vec::new());
    db.save(&mut *encrypted, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    fixture.platform.add_file(WEB_TOTP_VAULT, &encrypted, true);
    drive(
        &fixture.core,
        &mut fixture.platform,
        fixture.core.start(fixture.dir.path().into()),
        NOW,
    );
    fixture.platform.set_next_open(Some(WEB_TOTP_VAULT));
    drive(
        &fixture.core,
        &mut fixture.platform,
        fixture.core.submit_access_at(AccessIntent::OpenFile, NOW),
        NOW,
    );
    assert!(fixture.core.access_view().phase == AccessPhase::Locked);
    let library = fixture.core.access_view().target.unwrap().id;
    drive(
        &fixture.core,
        &mut fixture.platform,
        fixture.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: library,
                secret: Zeroizing::new(PASSWORD.to_owned()),
            },
            NOW,
        ),
        NOW,
    );
    assert!(fixture.core.access_view().phase == AccessPhase::Unlocked);
    let session = fixture.core.workspace_start(3).unwrap().session;
    let source_entry = entries(&fixture.core, &session, &Scope::All)
        .unwrap()
        .remove(0)
        .id;
    (fixture, session, source_entry)
}

struct AuthenticatedBindSave {
    effects: VecDeque<Effect>,
}

impl AuthenticatedBindSave {
    fn new(reply: Reply) -> Self {
        Self {
            effects: reply.effects.into(),
        }
    }

    fn next_file(&mut self, fixture: &mut Fixture) -> Effect {
        while let Some(effect) = self.effects.pop_front() {
            if matches!(
                effect,
                Effect::ReadFile { .. } | Effect::AtomicReplace { .. }
            ) {
                return effect;
            }
            self.execute(fixture, effect);
        }
        panic!("bind save did not request its next file capability");
    }

    fn execute(&mut self, fixture: &mut Fixture, effect: Effect) {
        if let Some(outcome) = run_effect(&fixture.core, &mut fixture.platform, effect).0 {
            self.effects
                .extend(fixture.core.report(outcome, NOW).effects);
        }
    }

    fn finish(mut self, fixture: &mut Fixture) {
        while let Some(effect) = self.effects.pop_front() {
            assert!(
                !matches!(
                    effect,
                    Effect::ReadFile { .. }
                        | Effect::AtomicReplace { .. }
                        | Effect::WriteNewFile { .. }
                ),
                "verified bind must not request another database publication"
            );
            self.execute(fixture, effect);
        }
    }
}

fn confirm_web_totp_create(fixture: &mut Fixture, session: &str, source_entry: &str) -> Value {
    let view = fixture
        .core
        .web_totp_bind_view(NOW as i64)
        .expect("native bind confirmation is pending");
    assert!(matches!(view.phase, WebTotpBindPhase::PendingConfirm));
    assert!(view.session == session);
    assert!(
        fixture
            .core
            .workspace_read_totp(session, source_entry, NOW as i64)
            .unwrap()
            .is_none(),
        "upload must not change committed TOTP"
    );
    let original = Zeroizing::new(
        fixture
            .platform
            .file_bytes(WEB_TOTP_VAULT)
            .unwrap()
            .to_vec(),
    );
    let mut save =
        AuthenticatedBindSave::new(fixture.core.confirm_web_totp_bind(WebTotpBindConfirm {
            bind_id: view.bind_id.clone(),
            target: WebTotpBindTarget::NewLogin {
                title: view.prefill_title,
                username: view.prefill_username,
                url: view.prefill_url,
            },
            overwrite_confirmed: false,
            cross_site_confirmed: false,
        }));
    let read = save.next_file(fixture);
    assert!(matches!(read, Effect::ReadFile { .. }));
    assert!(
        fixture.platform.sent_frames.is_empty(),
        "confirmation must not release before source authentication"
    );
    save.execute(fixture, read);
    let replace = save.next_file(fixture);
    assert!(matches!(replace, Effect::AtomicReplace { .. }));
    assert!(
        fixture.platform.sent_frames.is_empty(),
        "source authentication must not release before publication"
    );
    assert!(
        fixture.platform.file_bytes(WEB_TOTP_VAULT).as_deref() == Some(original.as_slice()),
        "source authentication must not write the database"
    );
    save.execute(fixture, replace);
    let readback = save.next_file(fixture);
    assert!(matches!(readback, Effect::ReadFile { .. }));
    assert!(
        fixture.platform.sent_frames.is_empty(),
        "publication must not release before authenticated readback"
    );
    assert!(
        entries(&fixture.core, session, &Scope::All).unwrap().len() == 1,
        "unverified publication must not commit the new login"
    );
    save.execute(fixture, readback);
    save.finish(fixture);
    let completed = fixture
        .core
        .web_totp_bind_view(NOW as i64)
        .expect("authenticated save exposes bind completion");
    assert!(completed.bind_id == view.bind_id);
    let WebTotpBindPhase::Completed {
        entry,
        filled: None,
        ..
    } = completed.phase
    else {
        panic!("authenticated readback must complete before browser fill");
    };
    let committed = entries(&fixture.core, session, &Scope::All).unwrap();
    assert!(committed.len() == 2 && committed.iter().any(|row| row.id == entry));
    let readback_verified =
        fixture.platform.file_bytes(WEB_TOTP_VAULT).as_deref() != Some(original.as_slice());
    assert!(
        readback_verified,
        "authenticated save must publish the new login"
    );
    let code = fixture
        .core
        .workspace_read_totp(session, &entry, NOW as i64)
        .unwrap()
        .expect("authenticated save commits new login TOTP");
    let vector_matches = code.code.as_str() == "94287082";
    assert!(
        vector_matches,
        "committed code must match the independent RFC vector"
    );
    assert!(
        fixture
            .core
            .workspace_read_totp(session, source_entry, NOW as i64)
            .unwrap()
            .is_none(),
        "Create must not change the source login TOTP"
    );
    json!({
        "saveStages": true,
        "readbackVerified": readback_verified,
        "vectorMatches": vector_matches,
    })
}

#[test]
fn extension_binds_web_totp_through_authenticated_save_and_unique_continuation() {
    let (mut fixture, session, source_entry) = unlocked_web_totp_fixture();
    drive(
        &fixture.core,
        &mut fixture.platform,
        fixture.core.autofill_set_enabled(true),
        NOW,
    );
    assert!(fixture.core.autofill_view().listening);
    let connection = fixture.platform.connect("ipc.sock").unwrap();
    drive(
        &fixture.core,
        &mut fixture.platform,
        fixture.core.autofill_local_event(
            LocalIpcEvent::Connected {
                connection_id: connection.clone(),
                peer: "synthetic-helper".into(),
            },
            NOW,
        ),
        NOW,
    );
    let client = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../crates/keeva_core/tests/chrome/web_totp_extension.mjs");
    let mut child = Command::new("node")
        .arg(client)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("start Node web TOTP extension test client");
    let mut input = child.stdin.take().unwrap();
    let mut completed = false;
    let mut confirmed = false;
    let mut filled_receipt = false;
    for line in BufReader::new(child.stdout.take().unwrap()).lines() {
        let message: Value = serde_json::from_str(&line.unwrap()).unwrap();
        let mut checks = json!({});
        let reply = match message["op"].as_str().unwrap() {
            "packet" => Some(fixture.core.autofill_local_event(
                LocalIpcEvent::Message {
                    connection_id: connection.clone(),
                    bytes: Zeroizing::new(serde_json::to_vec(&message["frame"]).unwrap()),
                },
                NOW,
            )),
            "approve" => {
                let prompt = fixture.core.autofill_view().pairing.expect("native prompt");
                assert!(fixture.core.autofill_view().client_ids.is_empty());
                Some(
                    fixture
                        .core
                        .autofill_decide_pairing(&prompt.pairing_id, true),
                )
            }
            "confirm_bind" => {
                assert!(!confirmed, "native Create intent must occur exactly once");
                checks = confirm_web_totp_create(&mut fixture, &session, &source_entry);
                confirmed = true;
                None
            }
            "lock" => {
                assert!(
                    filled_receipt,
                    "Core must accept the first browser fill receipt"
                );
                let pending = fixture
                    .core
                    .web_totp_bind_view(NOW as i64)
                    .expect("second capture must await native confirmation");
                assert!(matches!(pending.phase, WebTotpBindPhase::PendingConfirm));
                Some(fixture.core.lock())
            }
            "done" => {
                completed = true;
                break;
            }
            _ => panic!("unknown fixture operation"),
        };
        if let Some(reply) = reply {
            drive(&fixture.core, &mut fixture.platform, reply, NOW);
            if message["op"] == "packet"
                && fixture
                    .core
                    .web_totp_bind_view(NOW as i64)
                    .is_some_and(|view| {
                        matches!(
                            view.phase,
                            WebTotpBindPhase::Completed {
                                filled: Some(true),
                                ..
                            }
                        )
                    })
            {
                filled_receipt = true;
            }
        }
        let frames: Vec<Value> = fixture
            .platform
            .sent_frames
            .drain(..)
            .map(|(id, bytes)| {
                assert!(id == connection, "frame must target the paired extension");
                serde_json::from_slice(&bytes).unwrap()
            })
            .collect();
        serde_json::to_writer(&mut input, &json!({ "frames": frames, "checks": checks })).unwrap();
        writeln!(input).unwrap();
        input.flush().unwrap();
    }
    drop(input);
    assert!(child.wait().unwrap().success(), "extension client failed");
    assert!(completed, "extension client stopped before its assertions");
    assert!(confirmed, "extension flow must request native Create");
    assert!(
        filled_receipt,
        "Core must accept the verified browser fill receipt"
    );
    assert!(fixture.core.autofill_view().client_ids.len() == 1);
    assert!(fixture.core.access_view().phase == AccessPhase::Locked);
    assert!(fixture.core.web_totp_bind_view(NOW as i64).is_none());
}

fn confirm_web_passkey_create(fixture: &mut Fixture, session: &str) -> Value {
    let view = fixture
        .core
        .web_passkey_create_view()
        .expect("pending passkey confirmation");
    assert!(matches!(view.phase, WebPasskeyCreatePhase::PendingConfirm));
    assert_eq!(view.session, session);
    let original = Zeroizing::new(
        fixture
            .platform
            .file_bytes(WEB_TOTP_VAULT)
            .unwrap()
            .to_vec(),
    );
    let mut save = AuthenticatedBindSave::new(fixture.core.confirm_web_passkey_create(
        PasskeyCreateConfirm {
            session_id: view.session_id.clone(),
            target: PasskeyCreateTarget::NewLogin {
                title: "Synthetic passkey login".into(),
                username: view.prefill_username,
                url: view.prefill_url,
            },
            overwrite_confirmed: false,
        },
    ));
    let read = save.next_file(fixture);
    assert!(matches!(read, Effect::ReadFile { .. }));
    assert!(
        fixture.platform.sent_frames.is_empty(),
        "no registration before source authentication"
    );
    save.execute(fixture, read);
    let replace = save.next_file(fixture);
    assert!(matches!(replace, Effect::AtomicReplace { .. }));
    assert!(
        fixture.platform.sent_frames.is_empty(),
        "no registration before publication"
    );
    assert_eq!(
        fixture.platform.file_bytes(WEB_TOTP_VAULT).as_deref(),
        Some(original.as_slice())
    );
    save.execute(fixture, replace);
    let readback = save.next_file(fixture);
    assert!(matches!(readback, Effect::ReadFile { .. }));
    assert!(
        fixture.platform.sent_frames.is_empty(),
        "no registration before authenticated readback"
    );
    assert_eq!(
        entries(&fixture.core, session, &Scope::All).unwrap().len(),
        1
    );
    save.execute(fixture, readback);
    save.finish(fixture);
    let completed = fixture.core.web_passkey_create_view().unwrap();
    assert_eq!(completed.session_id, view.session_id);
    let WebPasskeyCreatePhase::Completed { entry, .. } = completed.phase else {
        panic!("authenticated readback must complete registration");
    };
    let detail = fixture.core.workspace_entry(session, &entry).unwrap();
    assert_eq!(detail.passkey.as_ref().unwrap().rp_id, "example.com");
    assert_eq!(
        entries(&fixture.core, session, &Scope::All).unwrap().len(),
        2
    );
    let published = fixture.platform.file_bytes(WEB_TOTP_VAULT).unwrap();
    assert_ne!(published, original.as_slice());
    let database = Database::open(
        &mut published.as_slice(),
        DatabaseKey::new().with_password(PASSWORD),
    )
    .unwrap();
    let root = database.root();
    assert!(root.entries().any(|entry| {
        keeva_core::passkey::read_summary(&entry)
            .is_some_and(|summary| summary.rp_id == "example.com")
    }));
    json!({ "saveStages": true, "readbackVerified": true, "persistedPasskey": true })
}

#[test]
fn extension_creates_verifies_and_asserts_passkey() {
    let (mut fixture, session, _) = unlocked_web_totp_fixture();
    drive(
        &fixture.core,
        &mut fixture.platform,
        fixture.core.autofill_set_enabled(true),
        NOW,
    );
    let connection = fixture.platform.connect("ipc.sock").unwrap();
    drive(
        &fixture.core,
        &mut fixture.platform,
        fixture.core.autofill_local_event(
            LocalIpcEvent::Connected {
                connection_id: connection.clone(),
                peer: "synthetic-helper".into(),
            },
            NOW,
        ),
        NOW,
    );
    let client = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../crates/keeva_core/tests/chrome/passkey_extension.mjs");
    let mut child = Command::new("node")
        .arg(client)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("start Node passkey extension test client");
    let mut input = child.stdin.take().unwrap();
    let mut completed = false;
    let mut confirmed = false;
    for line in BufReader::new(child.stdout.take().unwrap()).lines() {
        let message: Value = serde_json::from_str(&line.unwrap()).unwrap();
        let mut checks = json!({});
        let reply = match message["op"].as_str().unwrap() {
            "packet" => Some(fixture.core.autofill_local_event(
                LocalIpcEvent::Message {
                    connection_id: connection.clone(),
                    bytes: Zeroizing::new(serde_json::to_vec(&message["frame"]).unwrap()),
                },
                NOW,
            )),
            "approve" => {
                let prompt = fixture
                    .core
                    .autofill_view()
                    .pairing
                    .expect("native pairing prompt");
                Some(
                    fixture
                        .core
                        .autofill_decide_pairing(&prompt.pairing_id, true),
                )
            }
            "confirm_create" => {
                assert!(!confirmed, "registration may save only once");
                checks = confirm_web_passkey_create(&mut fixture, &session);
                confirmed = true;
                None
            }
            "lock" => {
                assert!(confirmed);
                assert!(matches!(
                    fixture.core.web_passkey_create_view().unwrap().phase,
                    WebPasskeyCreatePhase::PendingConfirm
                ));
                Some(fixture.core.lock())
            }
            "done" => {
                completed = true;
                break;
            }
            _ => panic!("unknown passkey fixture operation"),
        };
        if let Some(reply) = reply {
            drive(&fixture.core, &mut fixture.platform, reply, NOW);
        }
        let frames: Vec<Value> = fixture
            .platform
            .sent_frames
            .drain(..)
            .map(|(id, bytes)| {
                assert_eq!(id, connection);
                serde_json::from_slice(&bytes).unwrap()
            })
            .collect();
        serde_json::to_writer(&mut input, &json!({ "frames": frames, "checks": checks })).unwrap();
        writeln!(input).unwrap();
        input.flush().unwrap();
    }
    drop(input);
    assert!(
        child.wait().unwrap().success(),
        "passkey extension client failed"
    );
    assert!(
        completed && confirmed,
        "passkey assertions did not complete"
    );
    assert_eq!(fixture.core.autofill_view().client_ids.len(), 1);
    assert!(fixture.core.access_view().phase == AccessPhase::Locked);
    assert!(fixture.core.web_passkey_create_view().is_none());
}
