//! Synthetic encrypted URL authority; never print field values or projections.
use super::*;
use crate::{KlSessionToken, Status};
struct Fixture {
    owner: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    id: String,
    #[cfg(feature = "local-product")]
    bytes: Vec<u8>,
}
impl Fixture {
    fn new(value: &str) -> Self {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id;
        {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_protected("URL", value);
            id = entry.id().uuid().to_string();
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        #[cfg(feature = "local-product")]
        let codec = vault_kdbx::EditableKdbxCodec;
        #[cfg(not(feature = "local-product"))]
        let codec = vault_kdbx::KdbxCodec;
        let token = host.unlock(&codec, &bytes, "fixture-only").unwrap();
        Self {
            owner,
            host,
            token,
            id,
            #[cfg(feature = "local-product")]
            bytes,
        }
    }
    fn prepare(&self) -> Result<BridgeWebsiteLaunch, BridgeReadError> {
        prepare(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.id.clone(),
            0,
        )
    }
    fn consume(&self, nonce: u64, probe: &mut Probe) -> u32 {
        unsafe {
            crate::kl_website_consume(
                self.owner,
                KlSessionToken {
                    handle: self.token.handle,
                    epoch: self.token.epoch,
                },
                nonce,
                Some(receive),
                std::ptr::from_mut(probe).cast(),
            )
        }
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = crate::kl_host_destroy(self.owner);
    }
}
#[derive(Default)]
struct Probe {
    calls: u32,
    length: usize,
    revision: u64,
    valid: bool,
    status: u32,
    reenter: Option<u64>,
}
unsafe extern "C" fn receive(
    context: *mut c_void,
    bytes: *const u8,
    length: usize,
    revision: u64,
) -> u32 {
    // Invariants are recorded rather than panicking across the foreign boundary.
    let probe = unsafe { &mut *context.cast::<Probe>() };
    probe.calls += 1;
    probe.length = length;
    probe.revision = revision;
    let value = unsafe { std::slice::from_raw_parts(bytes, length) };
    probe.valid = std::str::from_utf8(value).is_ok() && length <= 8192;
    if let Some(owner) = probe.reenter {
        return crate::kl_host_lock_all(owner);
    }
    probe.status
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn native_launch_receives_a_canonical_scheme_and_preserves_the_path() {
    unsafe extern "C" fn check_address(
        _: *mut c_void,
        bytes: *const u8,
        length: usize,
        _: u64,
    ) -> u32 {
        let address = unsafe { std::slice::from_raw_parts(bytes, length) };
        if address == b"https://synthetic.invalid/MixedCase" {
            crate::Status::Ok as u32
        } else {
            crate::Status::InvalidArgument as u32
        }
    }

    let _gate = gate();
    let f = Fixture::new("  HtTpS://synthetic.invalid/MixedCase  ");
    let launch = f.prepare().unwrap();
    let result = unsafe {
        consume(
            f.owner,
            f.token,
            launch.launch_token,
            check_address,
            std::ptr::null_mut(),
        )
    };
    assert!(result.is_ok());
}

#[test]
fn disallowed_address_never_issues_a_launch_ticket() {
    let _gate = gate();
    for address in [
        "file:///synthetic",
        "https://synthetic@synthetic.invalid/",
        "https:///synthetic",
        "https://%00.synthetic.invalid",
        "https://%20.synthetic.invalid",
        "https://synthetic.invalid:0",
        "https://synthetic.invalid:65536",
        "https://synthetic.invalid:port",
        "https://[invalid",
        "https://synthetic.invalid/\n",
    ] {
        let fixture = Fixture::new(address);
        assert!(matches!(
            fixture.prepare(),
            Err(BridgeReadError::InvalidArgument)
        ));
        let mut probe = Probe::default();
        assert_eq!(fixture.consume(1, &mut probe), Status::NotFound as u32);
        assert_eq!(probe.calls, 0);
    }
}

#[test]
fn one_shot_replacement_and_host_identity_never_expose_urls_to_dart() {
    let _gate = gate();
    let f = Fixture::new("https://synthetic.invalid/");
    let other = Fixture::new("https://other.invalid/");
    let first = f.prepare().unwrap();
    let second = f.prepare().unwrap();
    assert!(second.launch_token > first.launch_token);
    assert_eq!(second.epoch, f.token.epoch);
    assert_eq!(second.revision, 0);
    let mut probe = Probe::default();
    assert_eq!(
        f.consume(first.launch_token, &mut probe),
        Status::NotFound as u32
    );
    assert_eq!(
        other.consume(second.launch_token, &mut probe),
        Status::NotFound as u32
    );
    assert_eq!(probe.calls, 0);
    assert_eq!(
        f.consume(second.launch_token, &mut probe),
        Status::Ok as u32
    );
    assert_eq!(probe.calls, 1);
    assert!(probe.valid);
    assert_eq!(probe.revision, 0);
    assert_eq!(
        f.consume(second.launch_token, &mut probe),
        Status::NotFound as u32
    );
    assert_eq!(probe.calls, 1);
    assert!(TICKETS.lock().unwrap().len() <= 16);
}

#[test]
fn a_late_read_cannot_replace_or_revive_a_newer_launch_ticket() {
    use std::{cell::Cell, rc::Rc};

    let _gate = gate();
    for consume_during_read in [false, true] {
        let f = Rc::new(Fixture::new("https://synthetic.invalid/"));
        let newer_nonce = Rc::new(Cell::new(0));
        AFTER_READ.with(|hook| {
            let f = f.clone();
            let newer_nonce = newer_nonce.clone();
            *hook.borrow_mut() = Some(Box::new(move || {
                let newer = f.prepare().unwrap();
                newer_nonce.set(newer.launch_token);
                if consume_during_read {
                    let mut probe = Probe::default();
                    assert_eq!(f.consume(newer.launch_token, &mut probe), Status::Ok as u32);
                    assert_eq!(probe.calls, 1);
                }
            }));
        });

        assert!(matches!(f.prepare(), Err(BridgeReadError::Conflict)));
        let mut probe = Probe::default();
        if consume_during_read {
            assert!(!TICKETS.lock().unwrap().contains_key(&f.owner));
            assert_eq!(
                f.consume(newer_nonce.get(), &mut probe),
                Status::NotFound as u32
            );
            assert_eq!(probe.calls, 0);
        } else {
            assert_eq!(f.consume(newer_nonce.get(), &mut probe), Status::Ok as u32);
            assert_eq!(probe.calls, 1);
        }
    }
}
#[test]
fn bounds_parameters_and_callback_failure_are_fail_closed_and_one_shot() {
    let _gate = gate();
    let limit = crate::typed_history_reads::MAX_FIELD_VALUE_BYTES;
    let prefix = "https://synthetic.invalid/";
    for length in [limit, limit + 1] {
        let f = Fixture::new(&format!("{prefix}{}", "x".repeat(length - prefix.len())));
        let mut probe = Probe::default();
        if length > limit {
            assert!(matches!(f.prepare(), Err(BridgeReadError::ResourceLimit)));
            assert_eq!(probe.calls, 0);
            continue;
        }
        let launch = f.prepare().unwrap();
        assert_eq!(f.consume(launch.launch_token, &mut probe), 0);
        assert!(probe.valid);
        assert_eq!(probe.length, limit);
    }
    let f = Fixture::new("https://synthetic.invalid/");
    for id in [String::new(), "x".repeat(257), "x\0y".into()] {
        assert!(matches!(
            prepare(f.owner, f.token.handle, f.token.epoch, id, 0),
            Err(BridgeReadError::InvalidArgument)
        ));
    }
    assert!(matches!(
        prepare(f.owner, f.token.handle, f.token.epoch, f.id.clone(), 1),
        Err(BridgeReadError::Conflict)
    ));
    assert!(matches!(
        prepare(f.owner, f.token.handle, f.token.epoch, "missing".into(), 0),
        Err(BridgeReadError::NotFound) | Err(BridgeReadError::InvalidArgument)
    ));
    let launch = f.prepare().unwrap();
    let mut unused = Probe::default();
    assert_eq!(
        unsafe {
            crate::kl_website_consume(
                f.owner,
                KlSessionToken {
                    handle: f.token.handle + 1,
                    epoch: f.token.epoch,
                },
                launch.launch_token,
                Some(receive),
                std::ptr::from_mut(&mut unused).cast(),
            )
        },
        Status::StaleEpoch as u32
    );
    assert_eq!(
        f.consume(launch.launch_token, &mut unused),
        Status::NotFound as u32
    );
    assert_eq!(unused.calls, 0);
    let mut probe = Probe {
        status: Status::Conflict as u32,
        ..Probe::default()
    };
    let launch = f.prepare().unwrap();
    assert_eq!(
        f.consume(launch.launch_token, &mut probe),
        Status::Conflict as u32
    );
    assert_eq!(probe.calls, 1);
    assert_eq!(
        f.consume(launch.launch_token, &mut probe),
        Status::NotFound as u32
    );
    probe.status = 12345;
    let launch = f.prepare().unwrap();
    assert_eq!(
        f.consume(launch.launch_token, &mut probe),
        Status::Internal as u32
    );
}
#[test]
fn lifecycle_before_and_after_read_never_invokes_callback() {
    let _gate = gate();
    for phase in 0..8 {
        let f = Fixture::new("https://synthetic.invalid/");
        let launch = f.prepare().unwrap();
        let mut probe = Probe::default();
        match phase {
            0 => {
                let mut status = crate::KlSessionStatus::default();
                assert_eq!(
                    unsafe { crate::kl_session_lock(f.owner, f.token.handle, &mut status) },
                    0
                );
            }
            1 => assert_eq!(crate::kl_session_close(f.owner, f.token.handle), 0),
            2 => assert_eq!(crate::kl_host_lock_all(f.owner), 0),
            3 => assert_eq!(crate::kl_host_lock_sessions(f.owner), 0),
            4 => assert_eq!(crate::kl_host_destroy(f.owner), 0),
            5 => {
                let host = f.host.clone();
                AFTER_READ
                    .with(|hook| *hook.borrow_mut() = Some(Box::new(move || host.shutdown())));
            }
            6 => {
                crate::api::abandon_vault_unlock(f.owner, f.token.handle, f.token.epoch).unwrap();
                assert!(!TICKETS.lock().unwrap().contains_key(&f.owner));
            }
            _ => {
                let source = f.host.source_create().unwrap();
                assert_eq!(crate::kl_source_revoke(f.owner, source), 0);
                assert!(!TICKETS.lock().unwrap().contains_key(&f.owner));
            }
        }
        assert_ne!(f.consume(launch.launch_token, &mut probe), 0);
        assert_eq!(probe.calls, 0);
        assert_ne!(f.consume(launch.launch_token, &mut probe), 0);
    }
    for shutdown in [false, true] {
        let f = Fixture::new("https://synthetic.invalid/");
        let host = f.host.clone();
        let session = f.token.handle;
        AFTER_READ.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                if shutdown {
                    host.shutdown();
                } else {
                    host.lock(session).unwrap();
                }
            }))
        });
        assert!(f.prepare().is_err());
        assert!(!TICKETS.lock().unwrap().contains_key(&f.owner));
    }
}
#[test]
fn callback_can_reenter_lifecycle_without_any_ticket_or_core_mutex() {
    let _gate = gate();
    let f = Fixture::new("https://synthetic.invalid/");
    let launch = f.prepare().unwrap();
    let mut probe = Probe {
        reenter: Some(f.owner),
        ..Probe::default()
    };
    assert_eq!(f.consume(launch.launch_token, &mut probe), 0);
    assert_eq!(probe.calls, 1);
    assert!(f.prepare().is_err());
}
#[cfg(feature = "local-product")]
#[test]
fn revisions_changed_before_or_during_consume_reject_without_callback() {
    use vault_application::storage::{EncryptedSnapshot, StorageVersion};
    let _gate = gate();
    for during in [false, true] {
        let f = Fixture::new("https://synthetic.invalid/");
        let launch = f.prepare().unwrap();
        let binding = f
            .host
            .save_attach(
                f.token,
                &EncryptedSnapshot {
                    bytes: f.bytes.clone(),
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        let host = f.host.clone();
        let token = f.token;
        let id = f.id.clone();
        let mutate = move || {
            host.edit_title(token, binding, &id, "synthetic revised")
                .unwrap()
        };
        if during {
            AFTER_READ.with(|hook| *hook.borrow_mut() = Some(Box::new(mutate)));
        } else {
            mutate();
        }
        let mut probe = Probe::default();
        assert_eq!(
            f.consume(launch.launch_token, &mut probe),
            Status::Conflict as u32
        );
        assert_eq!(probe.calls, 0);
        assert_eq!(
            f.consume(launch.launch_token, &mut probe),
            Status::NotFound as u32
        );
    }
}

#[test]
fn invalid_callback_and_zero_ticket_refuse_before_consumption() {
    let _gate = gate();
    let f = Fixture::new("https://synthetic.invalid/");
    let launch = f.prepare().unwrap();
    let token = KlSessionToken {
        handle: f.token.handle,
        epoch: f.token.epoch,
    };
    let mut probe = Probe::default();
    assert_eq!(
        unsafe {
            crate::kl_website_consume(
                f.owner,
                token,
                launch.launch_token,
                None,
                std::ptr::null_mut(),
            )
        },
        Status::InvalidArgument as u32
    );
    assert_eq!(
        unsafe {
            crate::kl_website_consume(
                f.owner,
                token,
                0,
                Some(receive),
                std::ptr::from_mut(&mut probe).cast(),
            )
        },
        Status::InvalidArgument as u32
    );
    assert_eq!(probe.calls, 0);
    assert_eq!(f.consume(launch.launch_token, &mut probe), 0);
    assert_eq!(probe.calls, 1);
}

mod effect_flow {
    use super::*;
    use crate::effect::{
        Capability, EffectResult, EffectRuntime, Intent, Outcome, Step, register_product_flows,
    };
    use serde_json::json;

    fn runtime() -> EffectRuntime {
        let mut runtime = EffectRuntime::new(21);
        register_product_flows(&mut runtime);
        runtime
    }

    fn intent(f: &Fixture, revision: u64) -> Intent {
        Intent {
            flow: "openEntryWebsite".into(),
            args: json!({
                "host": f.owner, "session": f.token.handle, "epoch": f.token.epoch,
                "id": f.id, "revision": revision,
            }),
        }
    }

    fn done(step: Step) -> serde_json::Value {
        match step {
            Step::Done { value } => value,
            other => panic!("expected done, got {other:?}"),
        }
    }

    // Q2: the only platform step is one openUrl with a canonical scheme.
    #[test]
    fn current_entry_issues_one_open_url() {
        let _gate = gate();
        let f = Fixture::new("HTTPS://example.invalid/path");
        let mut rt = runtime();
        let Step::Effects { effects } = rt.submit_intent(&intent(&f, 0)).unwrap() else {
            panic!("expected an effect");
        };
        assert_eq!(effects.len(), 1);
        assert_eq!(effects[0].capability, Capability::OpenUrl);
        assert_eq!(effects[0].args["url"], "https://example.invalid/path");
        let step = rt
            .complete_effect(&EffectResult {
                id: effects[0].id,
                token: effects[0].token.clone(),
                outcome: Outcome::Ok { value: json!(true) },
            })
            .unwrap();
        assert_eq!(done(step), json!({ "opened": true }));
    }

    // Q1: a changed revision never reaches the platform.
    #[test]
    fn stale_revision_never_opens() {
        let _gate = gate();
        let f = Fixture::new("https://example.invalid");
        let step = runtime().submit_intent(&intent(&f, 7)).unwrap();
        assert_eq!(done(step), json!({ "failure": "stale" }));
    }

    // Q1: a disallowed address is refused by Rust, not the platform.
    #[test]
    fn invalid_address_never_opens() {
        let _gate = gate();
        let f = Fixture::new("javascript:alert(1)");
        let step = runtime().submit_intent(&intent(&f, 0)).unwrap();
        assert_eq!(done(step), json!({ "failure": "invalidAddress" }));
    }

    // Platform failure is reported as a structured outcome, never success.
    #[test]
    fn launch_failure_is_reported() {
        let _gate = gate();
        let f = Fixture::new("https://example.invalid");
        let mut rt = runtime();
        let Step::Effects { effects } = rt.submit_intent(&intent(&f, 0)).unwrap() else {
            panic!("expected an effect");
        };
        for outcome in [
            Outcome::Failed {
                code: "launch".into(),
            },
            Outcome::Unimplemented,
        ] {
            let mut rt = runtime();
            let Step::Effects { effects: again } = rt.submit_intent(&intent(&f, 0)).unwrap() else {
                panic!("expected an effect");
            };
            let step = rt
                .complete_effect(&EffectResult {
                    id: again[0].id,
                    token: again[0].token.clone(),
                    outcome: outcome.clone(),
                })
                .unwrap();
            assert_ne!(done(step), json!({ "opened": true }));
        }
        drop(effects);
    }
}
