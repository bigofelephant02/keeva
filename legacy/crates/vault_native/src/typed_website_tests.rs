//! Synthetic encrypted URL authority; never print field values or projections.
use super::*;
struct Fixture {
    owner: u64,
    token: SessionToken,
    id: String,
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
        Self { owner, token, id }
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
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

    // Q1: a lock that lands while Rust reads the address never reaches openUrl.
    #[test]
    fn lock_during_read_never_opens() {
        let _gate = gate();
        let f = Fixture::new("https://example.invalid");
        let owner = f.owner;
        AFTER_READ.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                crate::kl_host_lock_all(owner);
            }))
        });
        let step = runtime().submit_intent(&intent(&f, 0)).unwrap();
        assert_eq!(done(step), json!({ "failure": "stale" }));
    }
}
