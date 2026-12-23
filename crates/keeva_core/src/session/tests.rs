use super::*;
use keepass::{DatabaseKey, config::KdfConfig};

#[derive(Default)]
struct CountingHttp(std::sync::atomic::AtomicUsize);

impl crate::http::HttpTransport for CountingHttp {
    fn send_once(
        &self,
        _request: &crate::http::HttpWireRequest<'_>,
    ) -> Result<crate::http::HttpWireResponse, crate::http::HttpWireFailure> {
        self.0.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        Ok(crate::http::HttpWireResponse {
            status: 200,
            headers: Vec::new(),
            body: Box::new(crate::http::SliceWireBody::new(Zeroizing::new(Vec::new()))),
        })
    }
}

impl CountingHttp {
    fn count(&self) -> usize {
        self.0.load(std::sync::atomic::Ordering::SeqCst)
    }
}

fn register_test_http(state: &mut State, mutating: bool) -> Token {
    let token = state.tokens.issue(TokenOwner::Remote);
    state.register_http_task(
        token,
        crate::HttpRequest {
            method: if mutating {
                crate::HttpMethod::Put
            } else {
                crate::HttpMethod::Get
            },
            url: Zeroizing::new("https://synthetic.invalid/task".into()),
            headers: Vec::new(),
            body: Zeroizing::new(Vec::new()),
            max_response_bytes: 4096,
            connect_timeout_ms: 1000,
            total_timeout_ms: 2000,
            mutating,
        },
    );
    token
}

#[test]
fn http_read_begins_once_without_claiming_an_irreversible_effect() {
    let core = Core::new();
    let transport = CountingHttp::default();
    let token = core.with(|state| register_test_http(state, false));
    assert!(!core.claim_effect(token));
    core.run_http_task(token, &transport, 0);
    core.run_http_task(token, &transport, 0);
    assert_eq!(transport.count(), 1);
}

#[test]
fn http_write_requires_claim_and_current_writable_session() {
    let core = unlocked(0);
    let transport = CountingHttp::default();
    let token = core.with(|state| register_test_http(state, true));
    core.run_http_task(token, &transport, 0);
    assert_eq!(transport.count(), 0);
    assert!(
        core.claim_effect(token),
        "unclaimed task must remain available"
    );
    assert!(!core.claim_effect(token));
    core.run_http_task(token, &transport, 0);
    core.run_http_task(token, &transport, 0);
    assert_eq!(transport.count(), 1);
}

#[test]
fn http_tasks_cannot_start_after_lock_shutdown_or_epoch_change() {
    for stopped in [false, true] {
        let core = unlocked(0);
        let transport = CountingHttp::default();
        let tokens = core.with(|state| {
            (
                register_test_http(state, false),
                register_test_http(state, true),
            )
        });
        assert!(core.claim_effect(tokens.1));
        if stopped {
            core.shutdown();
        } else {
            core.lock();
        }
        assert!(core.with(|state| state.connections.active_http_tasks.is_empty()));
        for token in [tokens.0, tokens.1] {
            assert!(!core.claim_effect(token));
            core.run_http_task(token, &transport, 0);
        }
        assert_eq!(transport.count(), 0);
    }
    let core = Core::new();
    let transport = CountingHttp::default();
    let token = core.with(|state| {
        let token = register_test_http(state, false);
        state.epoch += 1;
        token
    });
    core.run_http_task(token, &transport, 0);
    assert_eq!(transport.count(), 0);
}

#[test]
fn http_write_claim_is_denied_without_writable_authenticated_vault() {
    let core = Core::new();
    let transport = CountingHttp::default();
    let token = core.with(|state| register_test_http(state, true));
    assert!(!core.claim_effect(token));
    core.run_http_task(token, &transport, 0);
    assert_eq!(transport.count(), 0);
    let core = unlocked(0);
    let token = core.with(|state| {
        state.access.target.as_mut().unwrap().read_only = true;
        register_test_http(state, true)
    });
    assert!(!core.claim_effect(token));
    core.run_http_task(token, &transport, 0);
    assert_eq!(transport.count(), 0);
}

#[test]
fn unowned_web_auth_receipts_and_http_tasks_produce_no_effects_or_events() {
    let core = Core::new();
    for outcome in [
        Outcome::WebAuthOpened {
            token: u64::MAX,
            result: Ok(Zeroizing::new("keeva-test://synthetic-callback".into())),
        },
        Outcome::WebAuthOpened {
            token: 0,
            result: Err(WebAuthError::Cancelled),
        },
    ] {
        let reply = core.report(outcome, 0);
        assert!(reply.effects.is_empty());
        assert!(reply.http_tasks.is_empty());
        assert!(reply.events.is_empty());
    }
    let transport = CountingHttp::default();
    for token in [0, u64::MAX] {
        let reply = core.run_http_task(token, &transport, 0);
        assert!(reply.effects.is_empty());
        assert!(reply.http_tasks.is_empty());
        assert!(reply.events.is_empty());
    }
    assert_eq!(transport.count(), 0);
}

pub(crate) const PASSWORD: &str = "synthetic-fixture-only";

pub(crate) fn fixture() -> Vec<u8> {
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(keepass::db::fields::TITLE, "Synthetic mail");
        entry.set_protected(keepass::db::fields::PASSWORD, "SYNTHETIC_SENTINEL");
    }
    let mut out = vec![];
    database
        .save(&mut out, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    out
}

fn copy_for_test(core: &Core) -> Result<Reply, OpenError> {
    let reply = core.with(|s| {
        s.copy_text(
            Zeroizing::new("s".into()),
            ClipboardSource::Entry,
            ClipboardField::Password,
        )
    })?;
    if let Some(Effect::ClipboardWrite { token, .. }) = reply.effects.last() {
        assert!(core.claim_effect(*token));
        assert!(!core.claim_effect(*token));
    }
    Ok(reply)
}

fn write_token(reply: Reply) -> Token {
    match reply.effects.into_iter().last() {
        Some(Effect::ClipboardWrite { token, .. }) => token,
        other => panic!("expected ClipboardWrite, got {other:?}"),
    }
}

pub(crate) fn unlock_fixture(
    core: &Core,
    dir: &Path,
    bytes: &[u8],
    password: &str,
    now: u64,
) -> Reply {
    let file = dir.join("fixture.kdbx");
    std::fs::write(&file, bytes).unwrap();
    let read = |reply: Reply| {
        let token = reply
            .effects
            .into_iter()
            .find_map(|e| match e {
                Effect::ReadFile { token, .. } => Some(token),
                _ => None,
            })
            .unwrap();
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(std::fs::read(&file).unwrap()),
                    identity: Some(FileIdentity {
                        scope: "test".into(),
                        value: "fixture".into(),
                    }),
                    writable: Some(true),
                }),
            },
            now,
        )
    };
    let opened = core.submit_access_at(AccessIntent::OpenFile, 0);
    let token = opened
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::PickOpenFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    let picked = core.report(
        Outcome::OpenFilePicked {
            token,
            result: Ok(Some(FileSelection {
                reference: "test-ref".into(),
                display_name: Some("fixture.kdbx".into()),
                directory: None,
                writable: Some(true),
            })),
        },
        now,
    );
    read(picked);
    let id = core.access_view().target.unwrap().id;
    read(core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(password.into()),
        },
        0,
    ))
}

pub(crate) fn unlocked(now: u64) -> Core {
    let dir = crate::recent::tests::temp_dir();
    let core = Core::new();
    core.start(dir.clone());
    unlock_fixture(&core, &dir, &fixture(), PASSWORD, now);
    std::fs::remove_dir_all(dir).unwrap();
    core
}

#[test]
fn idle_deadline_locks_and_activity_extends_it() {
    let core = unlocked(0);
    core.activity(1000);
    let r = core.report(Outcome::Woke, DEFAULT_IDLE_MS);
    assert!(r.events.is_empty());
    let r = core.report(Outcome::Woke, 1000 + DEFAULT_IDLE_MS);
    assert_eq!(r.events, vec![Event::Locked(LockReason::Idle)]);
    assert_eq!(core.workspace_start(3).err(), Some(OpenError::StaleSession));
}

#[test]
fn activity_at_or_after_idle_deadline_locks_once() {
    for now in [DEFAULT_IDLE_MS, DEFAULT_IDLE_MS + 1] {
        let core = unlocked(0);
        let reply = core.activity(now);
        assert!(reply.events.contains(&Event::Locked(LockReason::Idle)));
        assert_eq!(core.workspace_start(3).err(), Some(OpenError::StaleSession));
        assert!(core.report(Outcome::Woke, now).events.is_empty());
    }
}

#[test]
fn stored_policies_apply_to_new_sessions() {
    let dir = crate::recent::tests::temp_dir();
    let core = Core::new();
    core.start(dir.clone());
    assert!(core.set_idle_timeout(crate::IdleTimeout::OneMinute));
    assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::FifteenSeconds));
    assert!(core.set_lock_on_screen_sleep(false));

    let reloaded = Core::new();
    reloaded.start(dir.clone());
    let unlocked = unlock_fixture(&reloaded, &dir, &fixture(), PASSWORD, 1000);
    assert!(unlocked.effects.contains(&Effect::WakeAt { at_ms: 61_000 }));
    assert!(
        reloaded
            .system_event(SystemEvent::ScreenLocked)
            .events
            .is_empty()
    );
    assert_eq!(reloaded.access_view().phase, AccessPhase::Unlocked);

    let token = write_token(copy_for_test(&reloaded).unwrap());
    let reply = reloaded.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("copy".into()),
        },
        4000,
    );
    assert_eq!(reply.effects, vec![Effect::WakeAt { at_ms: 19_000 }]);
    assert!(reloaded.set_lock_on_screen_sleep(true));
    assert_eq!(
        reloaded.system_event(SystemEvent::WillSleep).events,
        vec![Event::Locked(LockReason::Sleep)]
    );
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn failed_settings_write_does_not_change_runtime_policy() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().into());
    unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 0);
    std::fs::create_dir(dir.path().join("settings.json")).unwrap();

    assert!(!core.set_idle_timeout(crate::IdleTimeout::OneMinute));
    assert!(!core.set_clipboard_timeout(crate::ClipboardTimeout::FifteenSeconds));
    assert!(!core.set_lock_on_screen_sleep(false));

    let idle = core.activity(1);
    assert_eq!(idle.effects, vec![Effect::WakeAt { at_ms: 300_001 }]);
    let token = write_token(copy_for_test(&core).unwrap());
    let copied = core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("synthetic-copy".into()),
        },
        1000,
    );
    assert_eq!(copied.effects, vec![Effect::WakeAt { at_ms: 31_000 }]);
    assert!(
        core.system_event(SystemEvent::WillSleep)
            .events
            .contains(&Event::Locked(LockReason::Sleep))
    );
}

#[test]
fn settings_shorten_existing_deadlines_without_resetting_their_anchors() {
    let dir = crate::recent::tests::temp_dir();
    let core = unlocked(0);
    core.start(dir.clone());
    let token = write_token(copy_for_test(&core).unwrap());
    core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("copy".into()),
        },
        1000,
    );
    core.activity(9000);
    assert!(core.set_idle_timeout(crate::IdleTimeout::OneMinute));
    assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::FifteenSeconds));
    assert!(core.set_idle_timeout(crate::IdleTimeout::ThirtyMinutes));
    assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::OneMinute));
    assert_eq!(
        core.reschedule_settings_timers().effects,
        vec![Effect::WakeAt { at_ms: 16_000 }]
    );
    let reply = core.report(Outcome::Woke, 16_000);
    assert!(reply.events.is_empty());
    assert_eq!(
        reply.effects,
        vec![
            Effect::ClipboardClearIfToken {
                token,
                clipboard_token: "copy".into()
            },
            Effect::WakeAt { at_ms: 69_000 },
        ]
    );
    assert_eq!(
        core.activity(17_000).effects,
        vec![Effect::WakeAt { at_ms: 1_817_000 }]
    );
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn clipboard_clears_only_own_copy_on_deadline_and_on_lock() {
    let core = unlocked(0);
    let token = write_token(copy_for_test(&core).unwrap());
    core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("c1".into()),
        },
        0,
    );
    let r = core.report(Outcome::Woke, DEFAULT_CLIPBOARD_MS);
    assert!(r.effects.contains(&Effect::ClipboardClearIfToken {
        token,
        clipboard_token: "c1".into()
    }));
    assert!(r.events.is_empty());
    let confirmed = core.report(
        Outcome::ClipboardCleared {
            token,
            result: ClipboardClearResult::Cleared,
        },
        DEFAULT_CLIPBOARD_MS,
    );
    assert_eq!(confirmed.events, vec![Event::ClipboardCleared]);

    let token = write_token(copy_for_test(&core).unwrap());
    core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("c2".into()),
        },
        0,
    );
    let r = core.lock();
    assert_eq!(
        r.effects,
        vec![Effect::ClipboardClearIfToken {
            token,
            clipboard_token: "c2".into()
        }]
    );
}

#[test]
fn clipboard_write_returning_after_lock_is_cleared_immediately() {
    let core = unlocked(0);
    let token = write_token(copy_for_test(&core).unwrap());
    core.lock();
    let r = core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("c3".into()),
        },
        0,
    );
    assert_eq!(
        r.effects,
        vec![Effect::ClipboardClearIfToken {
            token,
            clipboard_token: "c3".into()
        }]
    );
    assert!(r.events.is_empty());
    assert!(copy_for_test(&core).is_err());
}

#[test]
fn token_registry_routes_and_releases_late_open_and_drop_references() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    let opened = core.submit_access_at(AccessIntent::OpenFile, 0);
    let open_token = opened
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::PickOpenFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    core.lock();
    let late_open = core.report(
        Outcome::OpenFilePicked {
            token: open_token,
            result: Ok(Some(FileSelection {
                reference: "late-open-ref".into(),
                display_name: Some("late.kdbx".into()),
                directory: None,
                writable: Some(true),
            })),
        },
        10,
    );
    assert!(late_open.effects.contains(&Effect::ReleaseReference {
        reference: "late-open-ref".into(),
    }));
    assert_eq!(core.access_view().phase, AccessPhase::Welcome);
    assert!(core.with(|state| state.tokens.owner(open_token).is_none()));

    let dropped = core.file_dropped("synthetic-drop-handle".into());
    let drop_token = dropped
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::CreateReference { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    core.shutdown();
    let late_drop = core.report(
        Outcome::ReferenceCreated {
            token: drop_token,
            result: Ok(FileSelection {
                reference: "late-drop-ref".into(),
                display_name: Some("drop.kdbx".into()),
                directory: None,
                writable: Some(true),
            }),
        },
        20,
    );
    assert!(late_drop.effects.contains(&Effect::ReleaseReference {
        reference: "late-drop-ref".into(),
    }));
    assert!(core.with(|state| state.tokens.owner(drop_token).is_none()));

    for (token, outcome) in [
        (
            u64::MAX - 1,
            Outcome::OpenFilePicked {
                token: u64::MAX - 1,
                result: Ok(Some(FileSelection {
                    reference: "unowned-open-ref".into(),
                    display_name: Some("unowned.kdbx".into()),
                    directory: None,
                    writable: Some(false),
                })),
            },
        ),
        (
            u64::MAX - 2,
            Outcome::ReferenceCreated {
                token: u64::MAX - 2,
                result: Ok(FileSelection {
                    reference: "unowned-drop-ref".into(),
                    display_name: Some("unowned-drop.kdbx".into()),
                    directory: None,
                    writable: Some(false),
                }),
            },
        ),
    ] {
        let reply = core.report(outcome, 30);
        assert!(
            reply
                .effects
                .iter()
                .any(|effect| matches!(effect, Effect::ReleaseReference { .. })),
            "unowned selection token {token} must still release reference"
        );
    }
}

#[test]
fn late_retired_creation_and_key_write_discard_grants_and_release_references() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    let creating = core.create_vault("SyntheticVault", PASSWORD, true);
    let create_token = creating
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::PickSaveFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    core.lock();
    let late_pick = core.report(
        Outcome::SaveFilePicked {
            token: create_token,
            result: Ok(Some(SaveGrant {
                token: "retired-create-grant".into(),
                display_name: Some("key.keyx".into()),
                directory: None,
                destination_identity: None,
            })),
        },
        10,
    );
    assert!(late_pick.effects.contains(&Effect::DiscardSaveGrant {
        grant: "retired-create-grant".into(),
    }));
    assert!(core.with(|state| state.tokens.owner(create_token).is_none()));

    unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 20);
    let session = core.workspace_start(20).unwrap().session;
    let pick_reply = core.generate_credential_key_file(&session).unwrap();
    let pick_token = pick_reply
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::PickSaveFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    let write_reply = core.report(
        Outcome::SaveFilePicked {
            token: pick_token,
            result: Ok(Some(SaveGrant {
                token: "cred-key-grant".into(),
                display_name: Some("cred.keyx".into()),
                directory: None,
                destination_identity: None,
            })),
        },
        30,
    );
    let write_token = write_reply
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::WriteNewFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    assert!(core.claim_effect(write_token));
    core.lock();
    let late_write = core.report(
        Outcome::NewFileWritten {
            token: write_token,
            result: Ok(CreatedFile {
                reference: "late-cred-key-ref".into(),
                display_name: Some("cred.keyx".into()),
                directory: None,
                identity: None,
            }),
        },
        40,
    );
    assert!(late_write.effects.contains(&Effect::ReleaseReference {
        reference: "late-cred-key-ref".into(),
    }));
    assert!(core.with(|state| {
        state.tokens.owner(pick_token).is_none()
            && state.tokens.owner(write_token).is_none()
            && !state.files.retired_new_writes.contains_key(&write_token)
    }));
}

#[test]
fn diagnostic_export_survives_lock_and_retires_only_on_shutdown() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    assert!(core.set_diagnostic_logging_enabled(true));
    unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 0);

    let started = core.export_diagnostic_logs().unwrap();
    let pick_token = started
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::PickSaveFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    core.lock();

    let picked = core.report(
        Outcome::SaveFilePicked {
            token: pick_token,
            result: Ok(Some(SaveGrant {
                token: "diag-export-grant".into(),
                display_name: Some("keeva-diagnostics.jsonl".into()),
                directory: None,
                destination_identity: None,
            })),
        },
        10,
    );
    let write_token = picked
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::WriteNewFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    assert!(core.claim_effect(write_token));
    core.shutdown();

    let late_write = core.report(
        Outcome::NewFileWritten {
            token: write_token,
            result: Ok(CreatedFile {
                reference: "late-diag-ref".into(),
                display_name: Some("keeva-diagnostics.jsonl".into()),
                directory: None,
                identity: None,
            }),
        },
        20,
    );
    assert!(late_write.effects.contains(&Effect::ReleaseReference {
        reference: "late-diag-ref".into(),
    }));
    assert!(core.with(|state| {
        state.tokens.owner(pick_token).is_none()
            && state.tokens.owner(write_token).is_none()
            && !state.files.retired_new_writes.contains_key(&write_token)
    }));
}

#[test]
fn diagnostic_export_unclaimed_grant_discards_on_shutdown_and_rejects_duplicate_claim() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    assert!(core.set_diagnostic_logging_enabled(true));

    let started = core.export_diagnostic_logs().unwrap();
    let pick_token = started
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::PickSaveFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    assert!(!core.claim_effect(pick_token));

    let picked = core.report(
        Outcome::SaveFilePicked {
            token: pick_token,
            result: Ok(Some(SaveGrant {
                token: "diag-unclaimed-grant".into(),
                display_name: Some("keeva-diagnostics.jsonl".into()),
                directory: None,
                destination_identity: None,
            })),
        },
        10,
    );
    let write_token = picked
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::WriteNewFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    assert!(core.with(|state| state.grant_is_owned("diag-unclaimed-grant")));

    let shutdown = core.shutdown();
    assert!(shutdown.effects.contains(&Effect::DiscardSaveGrant {
        grant: "diag-unclaimed-grant".into(),
    }));
    assert!(!core.claim_effect(write_token));
    assert!(core.with(|state| {
        state.exports.pending_diagnostic.is_none()
            && !state.grant_is_owned("diag-unclaimed-grant")
            && state.tokens.owner(write_token).is_none()
    }));
}

#[test]
fn unowned_clipboard_write_clears_and_website_open_cleans_up_owner() {
    let core = Core::new();
    let unowned = core.report(
        Outcome::ClipboardWritten {
            token: u64::MAX - 3,
            clipboard_token: Some("unowned-clip".into()),
        },
        0,
    );
    assert!(unowned.effects.iter().any(|effect| matches!(
        effect,
        Effect::ClipboardClearIfToken {
            clipboard_token,
            ..
        } if clipboard_token == "unowned-clip"
    )));

    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(keepass::db::fields::TITLE, "Web Entry");
        entry.set_unprotected(
            keepass::db::fields::URL,
            "https://synthetic.example.invalid/login",
        );
    }
    let mut bytes = Vec::new();
    database
        .save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();

    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    unlock_fixture(&core, dir.path(), &bytes, PASSWORD, 0);
    let start = core.workspace_start(0).unwrap();
    let entry = core
        .workspace_browse(
            &start.session,
            workspace::Query {
                scope: &workspace::Scope::All,
                text: "",
                order: workspace::Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap()
        .entries
        .remove(0);
    let open_url = core
        .workspace_open_website(&start.session, &entry.id)
        .unwrap();
    let url_token = open_url
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::OpenUrl { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    assert!(core.claim_effect(url_token));
    assert!(!core.claim_effect(url_token));
    let failed = core.report(
        Outcome::UrlOpened {
            token: url_token,
            opened: false,
        },
        10,
    );
    assert_eq!(failed.events, vec![Event::WebsiteOpenFailed]);
    assert!(core.with(|state| state.tokens.owner(url_token).is_none()));
}

#[test]
fn kept_claimed_connection_store_and_sweep_survive_lock() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    let started = core.start(dir.path().to_owned());
    let sweep_token = started
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::KeychainList { token } => Some(*token),
            _ => None,
        })
        .unwrap();

    let conn_reply = core
        .add_webdav_connection(
            "Synthetic WebDAV".into(),
            "https://webdav.example.invalid/vaults".into(),
            Zeroizing::new("synthetic-user".into()),
            Zeroizing::new("synthetic-pass".into()),
        )
        .unwrap();
    let (conn_token, account) = conn_reply
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::KeychainPut { token, account, .. } => Some((*token, account.clone())),
            _ => None,
        })
        .unwrap();
    assert!(core.claim_effect(conn_token));

    core.lock();
    assert!(!core.claim_effect(conn_token));

    let late_store = core.report(
        Outcome::KeychainStored {
            token: conn_token,
            result: Ok(()),
        },
        10,
    );
    assert!(late_store.effects.iter().any(|effect| matches!(
        effect,
        Effect::KeychainDelete { account: deleted, .. } if deleted == &account
    )));
    assert!(core.with(|state| state.tokens.owner(conn_token).is_none()));

    let sweep_reply = core.report(
        Outcome::KeychainListed {
            token: sweep_token,
            result: Ok(vec!["synthetic-orphan-account".into()]),
        },
        20,
    );
    assert!(sweep_reply.effects.iter().any(|effect| matches!(
        effect,
        Effect::KeychainDelete { account: deleted, .. } if deleted == "synthetic-orphan-account"
    )));
    assert!(core.with(|state| state.tokens.owner(sweep_token).is_none()));
}

#[test]
fn settings_projection_aggregates_settings_and_quick_unlock_enablement() {
    let unstarted: SettingsProjection = Core::new().settings_projection();
    assert!(!unstarted.can_change_dropbox_app_key);
    assert_eq!(
        unstarted.dropbox_app_key_block_reason,
        Some(DropboxAppKeyBlockReason::Unavailable)
    );
    assert!(!unstarted.can_reset_dropbox_app_key);
    assert!(!unstarted.quick_unlock_configured);
    assert!(!unstarted.can_toggle_quick_unlock);

    let dir = tempfile::tempdir().unwrap();
    let core = Core::with_config(CoreConfig {
        dropbox_client_id: Some("  synthetic-builtin-key  ".into()),
    });
    let started = core.start(dir.path().to_owned());
    let cap_token = started
        .effects
        .iter()
        .find_map(|effect| match effect {
            Effect::BiometricCapability { token } => Some(*token),
            _ => None,
        })
        .unwrap();
    core.report(
        Outcome::BiometricCapability {
            token: cap_token,
            method: Some(BiometricMethod::TouchId),
        },
        0,
    );

    let initial = core.settings_projection();
    assert!(initial.dropbox_enabled);
    assert!(initial.has_builtin_dropbox_app_key);
    assert!(initial.custom_dropbox_app_key.is_none());
    assert!(initial.can_change_dropbox_app_key);
    assert_eq!(initial.dropbox_app_key_block_reason, None);
    assert!(!initial.can_reset_dropbox_app_key);

    core.set_custom_dropbox_app_key(Some("  synthetic-custom-key  "))
        .unwrap();
    assert!(core.set_color_style(crate::ColorStyle::Emerald));
    assert!(core.set_appearance_mode(crate::AppearanceMode::Dark));
    assert!(core.set_surface_material(crate::SurfaceMaterial::Standard));
    assert!(core.set_icon_pack(crate::IconPack::Solar));
    assert!(core.set_idle_timeout(crate::IdleTimeout::FifteenMinutes));
    assert!(core.set_lock_on_screen_sleep(false));
    assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::OneMinute));
    assert!(core.set_diagnostic_logging_enabled(true));

    let customized = core.settings_projection();
    assert!(matches!(customized.color_style, crate::ColorStyle::Emerald));
    assert!(matches!(
        customized.appearance_mode,
        crate::AppearanceMode::Dark
    ));
    assert!(matches!(
        customized.surface_material,
        crate::SurfaceMaterial::Standard
    ));
    assert!(matches!(customized.icon_pack, crate::IconPack::Solar));
    assert!(matches!(
        customized.idle_timeout,
        crate::IdleTimeout::FifteenMinutes
    ));
    assert!(!customized.lock_on_screen_sleep);
    assert!(matches!(
        customized.clipboard_timeout,
        crate::ClipboardTimeout::OneMinute
    ));
    assert!(customized.diagnostic_logging_enabled);
    assert!(customized.custom_dropbox_app_key.as_deref() == Some("synthetic-custom-key"));
    assert!(customized.can_change_dropbox_app_key);
    assert_eq!(customized.dropbox_app_key_block_reason, None);
    assert!(customized.can_reset_dropbox_app_key);
    assert!(!customized.quick_unlock_configured);
    assert!(!customized.can_toggle_quick_unlock);

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 8 };
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        DatabaseKey::new().with_password("synthetic-secret"),
    )
    .unwrap();
    let file = dir.path().join("local.kdbx");
    std::fs::write(&file, bytes).unwrap();
    let picked = core.report(
        Outcome::OpenFilePicked {
            token: core
                .submit_access_at(AccessIntent::OpenFile, 0)
                .effects
                .into_iter()
                .find_map(|e| match e {
                    Effect::PickOpenFile { token, .. } => Some(token),
                    _ => None,
                })
                .unwrap(),
            result: Ok(Some(FileSelection {
                reference: "ref-local".into(),
                display_name: Some("local.kdbx".into()),
                directory: None,
                writable: Some(true),
            })),
        },
        10,
    );
    let read_token = picked
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    core.report(
        Outcome::FileRead {
            token: read_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(std::fs::read(&file).unwrap()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "local-id".into(),
                }),
                writable: Some(true),
            }),
        },
        11,
    );
    let id = core.access_view().target.unwrap().id;
    let unlock_req = core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new("synthetic-secret".into()),
        },
        12,
    );
    let unlock_token = unlock_req
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    core.report(
        Outcome::FileRead {
            token: unlock_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(std::fs::read(&file).unwrap()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "local-id".into(),
                }),
                writable: Some(true),
            }),
        },
        13,
    );

    let unlocked_proj = core.settings_projection();
    assert!(!unlocked_proj.quick_unlock_configured);
    assert!(unlocked_proj.can_toggle_quick_unlock);

    let enroll = core.set_quick_unlock(&id, true, 14);
    let put_token = enroll
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::KeychainPut { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    assert!(core.claim_effect(put_token));
    core.report(
        Outcome::KeychainStored {
            token: put_token,
            result: Ok(()),
        },
        15,
    );
    core.lock();
    let locked_proj = core.settings_projection();
    assert!(locked_proj.quick_unlock_configured);
    assert!(locked_proj.can_toggle_quick_unlock);

    core.with(|state| {
        state.access.target.as_mut().unwrap().identity = None;
        state.access.suspended.clear();
    });
    core.set_quick_unlock(&id, false, 16);
    let unlock_again = core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new("synthetic-secret".into()),
        },
        17,
    );
    let unlock_again_token = unlock_again
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    core.report(
        Outcome::FileRead {
            token: unlock_again_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(std::fs::read(&file).unwrap()),
                identity: None,
                writable: Some(true),
            }),
        },
        18,
    );
    let no_identity_proj = core.settings_projection();
    assert!(!no_identity_proj.quick_unlock_configured);
    assert!(!no_identity_proj.can_toggle_quick_unlock);

    core.shutdown();
    let stopped = core.settings_projection();
    assert!(!stopped.can_change_dropbox_app_key);
    assert_eq!(
        stopped.dropbox_app_key_block_reason,
        Some(DropboxAppKeyBlockReason::Unavailable)
    );
    assert!(!stopped.can_reset_dropbox_app_key);
    assert!(!stopped.can_toggle_quick_unlock);
    assert_eq!(
        core.set_custom_dropbox_app_key(Some("after-stop")),
        Err(crate::settings::DropboxSupportError::Storage)
    );
}

#[test]
fn clock_current_wrappers_use_core_clock_while_preserving_explicit_now_apis() {
    use std::sync::atomic::{AtomicU64, Ordering};

    struct FakeClock {
        wall: AtomicU64,
        mono: AtomicU64,
    }
    impl crate::Clock for FakeClock {
        fn wall_ms(&self) -> u64 {
            self.wall.load(Ordering::SeqCst)
        }
        fn monotonic_ms(&self) -> u64 {
            self.mono.load(Ordering::SeqCst)
        }
    }

    let clock = Arc::new(FakeClock {
        wall: AtomicU64::new(59_000),
        mono: AtomicU64::new(100),
    });
    let dir = tempfile::tempdir().unwrap();
    let core = Core::with_config_and_clock(CoreConfig::default(), clock.clone());
    core.start(dir.path().to_owned());

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 8 };
    let entry_id = {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(keepass::db::fields::TITLE, "Synthetic TOTP");
        entry.set_protected(keepass::db::fields::PASSWORD, "synthetic-entry-secret");
        entry.set_protected(
                "otp",
                "otpauth://totp/Synthetic:user?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&period=30&digits=6",
            );
        entry.id()
    };
    {
        let mut entry = db.entry_mut(entry_id).unwrap();
        let mut previous = (*entry).clone();
        previous.history = None;
        entry.history.get_or_insert_default().append_entry(previous);
        entry.set_protected(keepass::db::fields::PASSWORD, "synthetic-updated-secret");
    }
    let mut v2_bytes = Vec::new();
    db.save(
        &mut v2_bytes,
        DatabaseKey::new().with_password("synthetic-master"),
    )
    .unwrap();
    let file = dir.path().join("clock-vault.kdbx");
    std::fs::write(&file, &v2_bytes).unwrap();

    let pick_token = core
        .submit_access_now(AccessIntent::OpenFile)
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::PickOpenFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    let picked = core.report_now(Outcome::OpenFilePicked {
        token: pick_token,
        result: Ok(Some(FileSelection {
            reference: "ref-clock".into(),
            display_name: Some("clock-vault.kdbx".into()),
            directory: None,
            writable: Some(true),
        })),
    });
    let inspect_token = picked
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    core.report_now(Outcome::FileRead {
        token: inspect_token,
        result: Ok(FileRead {
            bytes: Zeroizing::new(v2_bytes.clone()),
            identity: Some(FileIdentity {
                scope: "test".into(),
                value: "clock-id".into(),
            }),
            writable: Some(true),
        }),
    });
    let id = core.access_view().target.unwrap().id;
    assert!(core.access_view().target.unwrap().last_opened_ms == Some(59_000));

    let unlock_req = core
        .submit_access_intent_now(AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new("synthetic-master".into()),
        })
        .unwrap();
    let unlock_token = unlock_req
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    let unlocked_reply = core.report_now(Outcome::FileRead {
        token: unlock_token,
        result: Ok(FileRead {
            bytes: Zeroizing::new(v2_bytes),
            identity: Some(FileIdentity {
                scope: "test".into(),
                value: "clock-id".into(),
            }),
            writable: Some(true),
        }),
    });
    assert!(unlocked_reply.events.contains(&Event::Unlocked));
    assert!(unlocked_reply.effects.contains(&Effect::WakeAt {
        at_ms: 59_000 + DEFAULT_IDLE_MS,
    }));

    let start = core.workspace_start(1).unwrap();
    let session = start.session;
    let entry_ref = format!("{session}/{}", entry_id.uuid());

    let totp_t1 = core
        .workspace_read_totp_now(&session, &entry_ref)
        .unwrap()
        .unwrap();
    assert!(totp_t1.valid_until_ms == 60_000);
    let copied = core.workspace_copy_totp_now(&session, &entry_ref).unwrap();
    assert!(matches!(
        copied.effects.as_slice(),
        [Effect::ClipboardWrite { text, .. }] if text.as_str() == totp_t1.code.as_str()
    ));

    let draft_view = core
        .begin_draft(&session, draft::Target::Existing(entry_ref.clone()))
        .unwrap();
    let manual = core
        .preview_draft_totp_manual_now(
            &session,
            Some(&draft_view.revision),
            Zeroizing::new("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".into()),
        )
        .unwrap();
    assert!(manual.valid_until_ms == 60_000);
    clock.wall.store(60_000, Ordering::SeqCst);
    let refreshed = core
        .refresh_draft_totp_preview_now(&session, Some(&draft_view.revision), manual.candidate)
        .unwrap();
    assert!(refreshed.valid_until_ms == 90_000);
    assert!(refreshed.code.as_str() != manual.code.as_str());

    clock.wall.store(1_700_000_000_000, Ordering::SeqCst);
    let (pw, deadline) = core
        .workspace_reveal_now(&session, &entry_ref, keepass::db::fields::PASSWORD)
        .unwrap();
    assert!(pw.as_str() == "synthetic-updated-secret");
    assert!(deadline == 1_700_000_030_000);
    let (explicit_pw, explicit_deadline) = core
        .workspace_reveal(&session, &entry_ref, keepass::db::fields::PASSWORD, 123)
        .unwrap();
    assert!(explicit_pw.as_str() == "synthetic-updated-secret");
    assert!(explicit_deadline == 30_123);

    let versions = core.workspace_history(&session, &entry_ref).unwrap();
    let (hist_pw, hist_deadline) = core
        .workspace_history_reveal_now(
            &session,
            &entry_ref,
            &versions[0].id,
            keepass::db::fields::PASSWORD,
        )
        .unwrap();
    assert!(hist_pw.as_str() == "synthetic-entry-secret");
    assert!(hist_deadline == 1_700_000_030_000);

    assert!(core.web_totp_bind_view_now().unwrap().is_none());
    let quick_reply = core.set_quick_unlock_now(&id, true);
    assert!(matches!(
        quick_reply.effects.as_slice(),
        [Effect::BiometricCapability { .. }] | [Effect::KeychainPut { .. }] | []
    ));
    let http_reply = core.run_http_task_now(999_999, &CountingHttp::default());
    assert!(http_reply.events.is_empty());
    let ipc_reply = core.autofill_local_event_now(LocalIpcEvent::Disconnected {
        connection_id: "missing-conn".into(),
    });
    assert!(ipc_reply.effects.is_empty());
    assert!(matches!(
        core.open_remote_entry_now("missing", "/missing.kdbx", None)
            .err(),
        Some(RemoteError::NotFound)
    ));
    assert!(matches!(
        core.open_remote_vault_now(crate::remote::SourceSelection {
            source: crate::VaultSource::WebDav {
                connection_id: "missing".into(),
                remote_path: "/missing.kdbx".into(),
            },
            display_name: Some("missing.kdbx".into()),
            directory: None,
            writable: None,
        })
        .err(),
        Some(RemoteError::NotFound)
    ));

    clock
        .wall
        .store(59_000 + DEFAULT_IDLE_MS - 1, Ordering::SeqCst);
    let active = core.activity_now();
    assert!(active.events.is_empty());
    assert!(active.effects.contains(&Effect::WakeAt {
        at_ms: 59_000 + DEFAULT_IDLE_MS - 1 + DEFAULT_IDLE_MS,
    }));
    clock.wall.store(
        59_000 + DEFAULT_IDLE_MS - 1 + DEFAULT_IDLE_MS,
        Ordering::SeqCst,
    );
    let expired = core.activity_now();
    assert!(expired.events.contains(&Event::Locked(LockReason::Idle)));
}

#[test]
fn start_access_in_support_dir_joins_keeva_subdirectory_without_breaking_start() {
    let support = tempfile::tempdir().unwrap();
    assert!(app_data_dir_from_support(support.path()) == support.path().join("keeva"));

    let via_support = Core::new();
    let reply = via_support.start_access_in_support_dir(support.path().to_owned());
    assert!(!reply.effects.is_empty());
    assert!(via_support.set_color_style(crate::ColorStyle::Berry));
    assert!(support.path().join("keeva").join("settings.json").exists());
    assert!(!support.path().join("settings.json").exists());

    let direct_dir = tempfile::tempdir().unwrap();
    let direct = Core::new();
    direct.start(direct_dir.path().to_owned());
    assert!(direct.set_color_style(crate::ColorStyle::Ocean));
    assert!(direct_dir.path().join("settings.json").exists());
    assert!(!direct_dir.path().join("keeva").exists());
}

#[test]
fn close_coordination_uses_core_monotonic_clock_and_resets_on_shutdown() {
    use std::sync::atomic::{AtomicU64, Ordering};

    struct FakeClock {
        mono: AtomicU64,
    }
    impl crate::Clock for FakeClock {
        fn wall_ms(&self) -> u64 {
            1_700_000_000_000
        }
        fn monotonic_ms(&self) -> u64 {
            self.mono.load(Ordering::SeqCst)
        }
    }

    let clock = Arc::new(FakeClock {
        mono: AtomicU64::new(10_000),
    });
    let core = Core::with_config_and_clock(CoreConfig::default(), clock.clone());

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r1,
        window_id: w1,
        scope: s1,
        timeout_ms,
    } = core.begin_close_coordination(
        close::CloseCoordinationKind::Termination,
        vec!["settings".into()],
    )
    else {
        panic!("expected PromptWindow for secondary window");
    };
    assert_eq!(w1, "settings");
    assert_eq!(s1, crate::CloseScope::SecondaryWindow);
    assert_eq!(timeout_ms, close::TERMINATION_STEP_TIMEOUT_MS);

    clock.mono.store(15_000, Ordering::SeqCst);
    let close::CloseCoordinationStep::HideAndPromptNext {
        hide_window_id,
        request_id: r2,
        next_window_id,
        scope: s2,
        ..
    } = core.advance_close_coordination(&r1, true)
    else {
        panic!("expected HideAndPromptNext for main window");
    };
    assert_eq!(hide_window_id, "settings");
    assert_eq!(next_window_id, "main");
    assert_eq!(s2, crate::CloseScope::Process);

    clock.mono.store(
        15_000 + close::TERMINATION_STEP_TIMEOUT_MS - 1,
        Ordering::SeqCst,
    );
    assert_eq!(
        core.timeout_close_coordination(&r2),
        close::CloseCoordinationStep::NoOp
    );

    clock.mono.store(
        15_000 + close::TERMINATION_STEP_TIMEOUT_MS,
        Ordering::SeqCst,
    );
    assert_eq!(
        core.timeout_close_coordination(&r2),
        close::CloseCoordinationStep::AbortTerminate {
            restore_window_ids: vec!["settings".into()],
        }
    );

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_win, ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected PromptWindow for Window");
    };
    assert_eq!(
        core.begin_close_coordination(
            close::CloseCoordinationKind::Termination,
            vec!["gen".into()],
        ),
        close::CloseCoordinationStep::NoOp
    );
    assert_eq!(
        core.advance_close_coordination(&r_win, true),
        close::CloseCoordinationStep::StartQueuedTermination
    );

    let close::CloseCoordinationStep::PromptWindow { request_id: r3, .. } = core
        .begin_close_coordination(
            close::CloseCoordinationKind::Termination,
            vec!["gen".into()],
        )
    else {
        panic!("expected PromptWindow for queued termination");
    };
    let close::CloseCoordinationStep::HideAndPromptNext { request_id: r4, .. } =
        core.advance_close_coordination(&r3, true)
    else {
        panic!("expected HideAndPromptNext for main commit");
    };
    assert_eq!(
        core.advance_close_coordination(&r4, true),
        close::CloseCoordinationStep::CommitTerminate {
            close_window_ids: vec!["gen".into()],
        }
    );

    let close::CloseCoordinationStep::PromptWindow { request_id: r5, .. } = core
        .begin_close_coordination(
            close::CloseCoordinationKind::Termination,
            vec!["gen".into()],
        )
    else {
        panic!("expected PromptWindow before shutdown");
    };
    core.shutdown();
    assert_eq!(
        core.advance_close_coordination(&r5, true),
        close::CloseCoordinationStep::NoOp
    );
    assert_eq!(
        core.timeout_close_coordination(&r5),
        close::CloseCoordinationStep::NoOp
    );
    assert_eq!(
        core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![]),
        close::CloseCoordinationStep::NoOp
    );
}

struct CloseClock(std::sync::atomic::AtomicU64);

impl CloseClock {
    fn new(ms: u64) -> Self {
        Self(std::sync::atomic::AtomicU64::new(ms))
    }

    fn advance_by(&self, delta: u64) -> u64 {
        self.0.fetch_add(delta, std::sync::atomic::Ordering::SeqCst) + delta
    }
}

impl crate::Clock for CloseClock {
    fn wall_ms(&self) -> u64 {
        1_700_000_000_000
    }

    fn monotonic_ms(&self) -> u64 {
        self.0.load(std::sync::atomic::Ordering::SeqCst)
    }
}

fn unlocked_dirty_core(
    clock: Arc<CloseClock>,
) -> (Core, tempfile::TempDir, String, draft::Revision, Vec<u8>) {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::with_config_and_clock(CoreConfig::default(), clock);
    core.start(dir.path().to_owned());
    let initial = fixture();
    unlock_fixture(&core, dir.path(), &initial, PASSWORD, 0);
    let session = core.workspace_start(1).unwrap().session;
    let draft = core
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let revision = core
        .update_draft(
            &session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: keepass::db::fields::TITLE.into(),
                value: Zeroizing::new("Synthetic close draft".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;
    (core, dir, session, revision, initial)
}

#[test]
fn close_coordination_timeout_revokes_matching_pending_close_for_window_and_termination() {
    let clock = Arc::new(CloseClock::new(10_000));
    let (core, _dir, session, revision, _initial) = unlocked_dirty_core(clock.clone());

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_win,
        window_id,
        scope,
        ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected Window PromptWindow");
    };
    assert_eq!(window_id, "main");
    assert_eq!(scope, CloseScope::Window);
    assert!(!core.close_request_active(&r_win));
    assert!(matches!(
        core.request_close(r_win.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert!(core.close_request_active(&r_win));
    assert!(!core.close_request_active("wrong-id"));

    clock.advance_by(close::TERMINATION_STEP_TIMEOUT_MS - 1);
    assert_eq!(
        core.timeout_close_coordination(&r_win),
        close::CloseCoordinationStep::NoOp
    );
    assert!(core.close_request_active(&r_win));
    assert!(matches!(
        core.request_close(r_win.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));

    clock.advance_by(1);
    assert_eq!(
        core.timeout_close_coordination("wrong-id"),
        close::CloseCoordinationStep::NoOp
    );
    assert!(core.close_request_active(&r_win));
    assert!(matches!(
        core.request_close(r_win.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));

    assert_eq!(
        core.timeout_close_coordination(&r_win),
        close::CloseCoordinationStep::NoOp
    );
    assert!(!core.close_request_active(&r_win));
    assert!(matches!(
        core.choose_close(&r_win, close::Decision::Discard),
        close::CloseReply::Cancel
    ));
    assert!(matches!(
        core.request_close(r_win, CloseScope::Window),
        close::CloseReply::Cancel
    ));
    assert!(
        core.resume_draft(&session)
            .unwrap()
            .is_some_and(|d| d.dirty && d.revision == revision)
    );
    assert_eq!(core.access_view().phase, AccessPhase::Unlocked);

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_sec,
        scope: s_sec,
        ..
    } = core.begin_close_coordination(
        close::CloseCoordinationKind::Termination,
        vec!["settings".into()],
    )
    else {
        panic!("expected Termination SecondaryWindow PromptWindow");
    };
    assert_eq!(s_sec, CloseScope::SecondaryWindow);
    let close::CloseReply::Allow(sec_allow) =
        core.request_close(r_sec.clone(), CloseScope::SecondaryWindow)
    else {
        panic!("expected secondary window close to allow with clean secondary input");
    };
    assert!(
        !sec_allow
            .effects
            .iter()
            .any(|e| matches!(e, Effect::HideWindow))
    );

    clock.advance_by(1_000);
    let close::CloseCoordinationStep::HideAndPromptNext {
        request_id: r_main,
        scope: s_main,
        ..
    } = core.advance_close_coordination(&r_sec, true)
    else {
        panic!("expected HideAndPromptNext for main Process step");
    };
    assert_eq!(s_main, CloseScope::Process);
    assert!(matches!(
        core.request_close(r_main.clone(), CloseScope::Process),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert!(core.close_request_active(&r_main));

    clock.advance_by(close::TERMINATION_STEP_TIMEOUT_MS - 1);
    assert_eq!(
        core.timeout_close_coordination(&r_main),
        close::CloseCoordinationStep::NoOp
    );
    assert!(core.close_request_active(&r_main));
    assert!(matches!(
        core.request_close(r_main.clone(), CloseScope::Process),
        close::CloseReply::Confirm { can_save: true }
    ));

    clock.advance_by(1);
    assert_eq!(
        core.timeout_close_coordination("wrong-id"),
        close::CloseCoordinationStep::NoOp
    );
    assert!(core.close_request_active(&r_main));
    assert!(eq_step_abort_restore(
        core.timeout_close_coordination(&r_main),
        &["settings"],
    ));
    assert!(!core.close_request_active(&r_main));
    assert!(matches!(
        core.choose_close(&r_main, close::Decision::Discard),
        close::CloseReply::Cancel
    ));
    assert!(
        core.resume_draft(&session)
            .unwrap()
            .is_some_and(|d| d.dirty && d.revision == revision)
    );
    assert_eq!(core.access_view().phase, AccessPhase::Unlocked);

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_sec2, ..
    } = core.begin_close_coordination(
        close::CloseCoordinationKind::Termination,
        vec!["settings".into()],
    )
    else {
        panic!("expected Termination SecondaryWindow PromptWindow");
    };
    assert!(matches!(
        core.request_close_with_input(r_sec2.clone(), CloseScope::SecondaryWindow, true),
        close::CloseReply::Confirm { can_save: false }
    ));
    assert!(core.close_request_active(&r_sec2));
    clock.advance_by(close::TERMINATION_STEP_TIMEOUT_MS);
    assert_eq!(
        core.timeout_close_coordination(&r_sec2),
        close::CloseCoordinationStep::AbortTerminate {
            restore_window_ids: vec![],
        }
    );
    assert!(!core.close_request_active(&r_sec2));
    assert!(matches!(
        core.choose_close(&r_sec2, close::Decision::Discard),
        close::CloseReply::Cancel
    ));
    assert!(
        core.resume_draft(&session)
            .unwrap()
            .is_some_and(|d| d.dirty && d.revision == revision)
    );
    assert_eq!(core.access_view().phase, AccessPhase::Unlocked);
}

fn eq_step_abort_restore(step: close::CloseCoordinationStep, expected: &[&str]) -> bool {
    step == close::CloseCoordinationStep::AbortTerminate {
        restore_window_ids: expected.iter().map(|id| (*id).to_owned()).collect(),
    }
}

#[test]
fn close_coordination_timeout_revokes_close_without_canceling_inflight_save() {
    let clock = Arc::new(CloseClock::new(30_000));
    let (core, _dir, session, revision, mut bytes) = unlocked_dirty_core(clock.clone());
    assert!(core.set_diagnostic_logging_enabled(true));

    let read_orig = core.request_draft_save(&session, &revision).unwrap();
    let Some(Effect::ReadFile {
        token: orig_token, ..
    }) = read_orig.effects.into_iter().next()
    else {
        panic!("expected prewrite ReadFile effect");
    };
    let replace_reply = core.report(
        Outcome::FileRead {
            token: orig_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(bytes.clone()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "fixture".into(),
                }),
                writable: Some(true),
            }),
        },
        0,
    );
    let Some(Effect::AtomicReplace {
        token: replace_token,
        bytes: new_bytes,
        ..
    }) = replace_reply.effects.into_iter().next()
    else {
        panic!("expected AtomicReplace effect");
    };
    assert!(core.claim_effect(replace_token));
    bytes = new_bytes.to_vec();
    let readback_reply = core.report(
        Outcome::FileReplaced {
            token: replace_token,
            result: Ok(Some(FileIdentity {
                scope: "test".into(),
                value: "published-1".into(),
            })),
        },
        0,
    );
    let Some(Effect::ReadFile {
        token: readback_token,
        ..
    }) = readback_reply.effects.into_iter().next()
    else {
        panic!("expected published ReadFile readback effect");
    };

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_win, ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected Window PromptWindow");
    };
    assert!(matches!(
        core.request_close(r_win.clone(), CloseScope::Window),
        close::CloseReply::WaitForSave
    ));
    assert!(core.close_request_active(&r_win));

    clock.advance_by(close::TERMINATION_STEP_TIMEOUT_MS);
    assert_eq!(
        core.timeout_close_coordination(&r_win),
        close::CloseCoordinationStep::NoOp
    );
    assert!(!core.close_request_active(&r_win));
    assert!(matches!(
        core.request_close(r_win, CloseScope::Window),
        close::CloseReply::Cancel
    ));
    assert!(core.with(|state| state.save.pending.is_some()));

    let final_reply = core.report(
        Outcome::FileRead {
            token: readback_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(bytes),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "published-1".into(),
                }),
                writable: Some(true),
            }),
        },
        0,
    );
    assert!(
        final_reply
            .events
            .iter()
            .any(|event| matches!(event, Event::Save(save::Event::Saved { .. })))
    );
    assert!(
        !final_reply
            .events
            .iter()
            .any(|event| matches!(event, Event::CloseSaveSettled { .. }))
    );
    assert!(core.resume_draft(&session).unwrap().is_none());
    assert_eq!(core.access_view().phase, AccessPhase::Unlocked);

    let snapshot = core.diagnostics.export_snapshot().unwrap();
    let records: Vec<crate::DiagnosticRecord> = String::from_utf8(snapshot)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert!(records.iter().any(|record| {
        record.op == crate::DiagnosticOp::CloseWindow
            && record.stage == crate::DiagnosticStage::DraftDecision
            && record.outcome == crate::DiagnosticOutcome::Cancelled
            && record.reason == Some(crate::DiagnosticReason::DecisionContinue)
    }));
    assert!(!records.iter().any(|record| {
        record.op == crate::DiagnosticOp::SafeSave
            && matches!(
                record.outcome,
                crate::DiagnosticOutcome::Cancelled | crate::DiagnosticOutcome::Revoked
            )
    }));

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_shut, ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected Window PromptWindow before shutdown");
    };
    assert!(matches!(
        core.request_close_with_input(r_shut.clone(), CloseScope::Window, true),
        close::CloseReply::Confirm { can_save: false }
    ));
    assert!(core.close_request_active(&r_shut));
    core.shutdown();
    assert!(!core.close_request_active(&r_shut));
}

#[test]
fn close_coordination_negative_and_late_advance_cancel_only_matching_pending_close() {
    let clock = Arc::new(CloseClock::new(20_000));
    let (core, _dir, session, revision, _initial) = unlocked_dirty_core(clock.clone());

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_win1, ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected Window PromptWindow");
    };
    assert!(matches!(
        core.request_close(r_win1.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert_eq!(
        core.advance_close_coordination("wrong-id", false),
        close::CloseCoordinationStep::NoOp
    );
    assert!(matches!(
        core.request_close(r_win1.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert_eq!(
        core.advance_close_coordination(&r_win1, false),
        close::CloseCoordinationStep::NoOp
    );
    assert!(matches!(
        core.choose_close(&r_win1, close::Decision::Discard),
        close::CloseReply::Cancel
    ));
    assert_eq!(core.access_view().phase, AccessPhase::Unlocked);
    assert!(
        core.resume_draft(&session)
            .unwrap()
            .is_some_and(|d| d.dirty && d.revision == revision)
    );

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_win2, ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected second Window PromptWindow");
    };
    assert!(matches!(
        core.request_close(r_win2.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    clock.advance_by(close::TERMINATION_STEP_TIMEOUT_MS);
    assert_eq!(
        core.advance_close_coordination("wrong-id", true),
        close::CloseCoordinationStep::NoOp
    );
    assert!(matches!(
        core.request_close(r_win2.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert_eq!(
        core.advance_close_coordination(&r_win2, true),
        close::CloseCoordinationStep::NoOp
    );
    assert!(matches!(
        core.choose_close(&r_win2, close::Decision::Discard),
        close::CloseReply::Cancel
    ));
    assert_eq!(core.access_view().phase, AccessPhase::Unlocked);
    assert!(
        core.resume_draft(&session)
            .unwrap()
            .is_some_and(|d| d.dirty && d.revision == revision)
    );

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_t1, ..
    } = core.begin_close_coordination(
        close::CloseCoordinationKind::Termination,
        vec!["settings".into()],
    )
    else {
        panic!("expected Termination PromptWindow");
    };
    let close::CloseCoordinationStep::HideAndPromptNext {
        request_id: r_t2, ..
    } = core.advance_close_coordination(&r_t1, true)
    else {
        panic!("expected HideAndPromptNext");
    };
    assert!(matches!(
        core.request_close(r_t2.clone(), CloseScope::Process),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert_eq!(
        core.advance_close_coordination(&r_t2, false),
        close::CloseCoordinationStep::AbortTerminate {
            restore_window_ids: vec!["settings".into()],
        }
    );
    assert!(matches!(
        core.choose_close(&r_t2, close::Decision::Discard),
        close::CloseReply::Cancel
    ));

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_t3, ..
    } = core.begin_close_coordination(
        close::CloseCoordinationKind::Termination,
        vec!["settings".into()],
    )
    else {
        panic!("expected second Termination PromptWindow");
    };
    let close::CloseCoordinationStep::HideAndPromptNext {
        request_id: r_t4, ..
    } = core.advance_close_coordination(&r_t3, true)
    else {
        panic!("expected second HideAndPromptNext");
    };
    assert!(matches!(
        core.request_close(r_t4.clone(), CloseScope::Process),
        close::CloseReply::Confirm { can_save: true }
    ));
    clock.advance_by(close::TERMINATION_STEP_TIMEOUT_MS);
    assert_eq!(
        core.advance_close_coordination(&r_t4, true),
        close::CloseCoordinationStep::AbortTerminate {
            restore_window_ids: vec!["settings".into()],
        }
    );
    assert!(matches!(
        core.choose_close(&r_t4, close::Decision::Discard),
        close::CloseReply::Cancel
    ));

    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_win_ok,
        ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected timely Window PromptWindow");
    };
    assert!(matches!(
        core.request_close(r_win_ok.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    clock.advance_by(10);
    assert_eq!(
        core.advance_close_coordination(&r_win_ok, true),
        close::CloseCoordinationStep::NoOp
    );
    assert!(core.close_request_active(&r_win_ok));
    assert!(matches!(
        core.request_close(r_win_ok.clone(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert!(matches!(
        core.choose_close(&r_win_ok, close::Decision::Continue),
        close::CloseReply::Cancel
    ));
    assert!(!core.close_request_active(&r_win_ok));

    assert!(matches!(
        core.request_close("other-pending".into(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    let close::CloseCoordinationStep::PromptWindow {
        request_id: r_other_win,
        ..
    } = core.begin_close_coordination(close::CloseCoordinationKind::Window, vec![])
    else {
        panic!("expected Window PromptWindow with non-matching pending close");
    };
    clock.advance_by(close::TERMINATION_STEP_TIMEOUT_MS);
    assert_eq!(
        core.timeout_close_coordination(&r_other_win),
        close::CloseCoordinationStep::NoOp
    );
    assert!(core.close_request_active("other-pending"));
    assert!(matches!(
        core.choose_close("other-pending", close::Decision::Continue),
        close::CloseReply::Cancel
    ));
    assert!(!core.close_request_active("other-pending"));
    assert!(
        core.resume_draft(&session)
            .unwrap()
            .is_some_and(|d| d.dirty && d.revision == revision)
    );
}

#[test]
fn startup_sweep_suspends_missing_quick_unlock_until_password_unlock_reenrolls() {
    let dir = tempfile::tempdir().unwrap();
    let vault_file = dir.path().join("session-quick.kdbx");
    std::fs::write(&vault_file, fixture()).unwrap();

    // First session: unlock with password and enable quick unlock.
    let first = Core::new();
    let started = first.start(dir.path().to_owned());
    for effect in started.effects {
        match effect {
            Effect::BiometricCapability { token } => {
                first.report(
                    Outcome::BiometricCapability {
                        token,
                        method: Some(BiometricMethod::TouchId),
                    },
                    1,
                );
            }
            Effect::KeychainList { token } => {
                first.report(
                    Outcome::KeychainListed {
                        token,
                        result: Ok(vec![]),
                    },
                    1,
                );
            }
            _ => {}
        }
    }
    unlock_fixture(&first, dir.path(), &fixture(), PASSWORD, 2);
    let id = first.access_view().target.unwrap().id;
    let enroll = first.set_quick_unlock(&id, true, 3);
    let put_token = enroll
        .effects
        .into_iter()
        .find_map(|effect| match effect {
            Effect::KeychainPut { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    assert!(first.claim_effect(put_token));
    first.report(
        Outcome::KeychainStored {
            token: put_token,
            result: Ok(()),
        },
        4,
    );
    first.shutdown();

    // Second session (cold restart): RAM-only biometric entry is absent from KeychainList.
    let second = Core::new();
    let restarted = second.start(dir.path().to_owned());
    let mut read_token = None;
    let mut cap_token = None;
    let mut sweep_token = None;
    for effect in restarted.effects {
        match effect {
            Effect::ReadFile { token, .. } => read_token = Some(token),
            Effect::BiometricCapability { token } => cap_token = Some(token),
            Effect::KeychainList { token } => sweep_token = Some(token),
            _ => {}
        }
    }
    second.report(
        Outcome::FileRead {
            token: read_token.unwrap(),
            result: Ok(FileRead {
                bytes: Zeroizing::new(fixture()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "fixture".into(),
                }),
                writable: Some(true),
            }),
        },
        10,
    );
    second.report(
        Outcome::BiometricCapability {
            token: cap_token.unwrap(),
            method: Some(BiometricMethod::TouchId),
        },
        11,
    );
    // Before KeychainList completes, QuickUnlock is not enabled and biometric is deferred.
    assert!(second.access_view().biometric.is_none());
    assert!(
        second
            .access_view()
            .actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock && !a.enabled)
    );

    let sweep_reply = second.report(
        Outcome::KeychainListed {
            token: sweep_token.unwrap(),
            result: Ok(vec![]),
        },
        12,
    );
    assert!(sweep_reply.events.contains(&Event::AccessChanged));
    let view = second.access_view();
    assert_eq!(view.biometric, Some(BiometricMethod::TouchId));
    assert!(
        view.actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock && !a.enabled),
        "missing quick-unlock account must suspend quick unlock until password unlock"
    );
    assert!(
        second.settings_projection().quick_unlock_configured,
        "quick unlock registration stays configured across restarts"
    );

    // Unlocking with master password re-arms quick unlock for the session.
    let unlock = second.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(PASSWORD.into()),
        },
        13,
    );
    let unlock_read = unlock
        .effects
        .into_iter()
        .find_map(|effect| match effect {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    let unlocked = second.report(
        Outcome::FileRead {
            token: unlock_read,
            result: Ok(FileRead {
                bytes: Zeroizing::new(fixture()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "fixture".into(),
                }),
                writable: Some(true),
            }),
        },
        14,
    );
    let rearm_token = unlocked
        .effects
        .into_iter()
        .find_map(|effect| match effect {
            Effect::KeychainPut {
                token,
                policy: KeychainPolicy::BiometryCurrentSet,
                ..
            } => Some(token),
            _ => None,
        })
        .expect("password unlock must re-enroll suspended quick unlock");
    assert!(second.claim_effect(rearm_token));
    second.report(
        Outcome::KeychainStored {
            token: rearm_token,
            result: Ok(()),
        },
        15,
    );
    second.lock();
    assert!(
        second
            .access_view()
            .actions
            .iter()
            .any(|a| a.kind == AccessActionKind::QuickUnlock && a.enabled),
        "quick unlock is active again for the rest of the session"
    );
}
