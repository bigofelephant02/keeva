//! Each test names the docs/dev/testing.md §1 question it guards.

use serde_json::{Value, json};
use vault_native::effect::{
    Capability as C, EffectError, EffectRuntime, Flow, FlowReply, Intent, Outcome, Step,
};
use vault_platform_contract::{FakePlatform, Platform, drive};

/// Synthetic flow: access a reference, read its identity, end access.
struct ReadIdentity {
    handle: Option<Value>,
}

impl Flow for ReadIdentity {
    fn start(&mut self, _args: &Value) -> Result<FlowReply, EffectError> {
        Ok(FlowReply::Effects(vec![(C::BeginAccess, json!({}))]))
    }

    fn resume(&mut self, capability: C, outcome: &Outcome) -> Result<FlowReply, EffectError> {
        Ok(match (capability, outcome) {
            (C::BeginAccess, Outcome::Ok { value }) => {
                self.handle = value.get("handle").cloned();
                FlowReply::Effects(vec![(C::FileIdentity, json!({ "handle": self.handle }))])
            }
            (C::FileIdentity, Outcome::Ok { value }) => {
                let identity = value.clone();
                self.handle.take().map_or(FlowReply::Done(identity), |h| {
                    FlowReply::Effects(vec![(C::EndAccess, json!({ "handle": h }))])
                })
            }
            (C::EndAccess, Outcome::Ok { .. }) => FlowReply::Done(json!({ "ok": true })),
            (_, Outcome::Unimplemented) => FlowReply::Done(json!({ "unimplemented": true })),
            _ => FlowReply::Done(json!({ "failed": true })),
        })
    }
}

fn runtime() -> EffectRuntime {
    let mut runtime = EffectRuntime::new(1);
    runtime.register("readIdentity", || Box::new(ReadIdentity { handle: None }));
    runtime
}

fn intent() -> Intent {
    Intent {
        flow: "readIdentity".into(),
        args: json!({}),
    }
}

// Q1 (user data): a granted handle can always be released, and only once.
#[test]
fn granted_handles_release_exactly_once() {
    let mut p = FakePlatform::default();
    for (grant, release) in [
        (C::BeginAccess, C::EndAccess),
        (C::CreateReference, C::ReleaseReference),
        (C::ResolveReference, C::ReleaseReference),
    ] {
        let Outcome::Ok { value } = p.invoke(grant, &json!({})) else {
            panic!("{grant:?} must grant a handle");
        };
        assert_eq!(
            grant.release(),
            Some(release),
            "release pairing for {grant:?}"
        );
        assert!(matches!(p.invoke(release, &value), Outcome::Ok { .. }));
        assert!(
            matches!(p.invoke(release, &value), Outcome::Failed { .. }),
            "double release of {grant:?} must fail"
        );
    }
    assert_eq!(p.open_handles(), 0);
}

// Q1 (user data): clearing only removes content this token wrote.
#[test]
fn clipboard_clear_respects_token() {
    let mut p = FakePlatform::default();
    let Outcome::Ok { value: first } = p.invoke(C::ClipboardWrite, &json!({ "text": "a" })) else {
        panic!("write must succeed");
    };
    p.invoke(C::ClipboardWrite, &json!({ "text": "b" }));
    let stale = p.invoke(C::ClipboardClearIfToken, &first);
    let Outcome::Ok { value } = stale else {
        panic!("clear must report an outcome")
    };
    assert_eq!(
        value["cleared"],
        json!(false),
        "stale token must not clear newer content"
    );
    assert_eq!(value["wasOwned"], json!(false));
}

// Q2 (first principle): a flow completes on a platform that implements only the list.
#[test]
fn flow_completes_on_capability_list_only() {
    let mut p = FakePlatform::default();
    let step = drive(&mut runtime(), &mut p, &intent()).unwrap();
    assert_eq!(
        step,
        Step::Done {
            value: json!({ "ok": true })
        }
    );
    assert_eq!(p.calls, [C::BeginAccess, C::FileIdentity, C::EndAccess]);
    assert_eq!(p.open_handles(), 0, "flow must release what it opened");
}

// Q2 (first principle): a missing capability fails explicitly, no substitute.
#[test]
fn missing_capability_is_explicit() {
    let mut p = FakePlatform::without(vec![C::FileIdentity]);
    let step = drive(&mut runtime(), &mut p, &intent()).unwrap();
    assert_eq!(
        step,
        Step::Done {
            value: json!({ "unimplemented": true })
        }
    );
}

// Q1 (revocation): after lock, Rust releases the stale handle; the platform never compares.
#[test]
fn revoked_run_releases_handle_via_rust() {
    let mut rt = runtime();
    let mut p = FakePlatform::default();
    let Step::Effects { effects } = rt.submit_intent(&intent()).unwrap() else {
        panic!("expected effects");
    };
    let begin = &effects[0];
    let outcome = p.invoke(begin.capability, &begin.args);
    rt.revoke_all();
    let step = rt
        .complete_effect(&vault_native::effect::EffectResult {
            id: begin.id,
            token: begin.token.clone(),
            outcome,
        })
        .unwrap();
    let Step::Effects { effects } = step else {
        panic!("stale handle must be answered with a release effect");
    };
    assert_eq!(effects[0].capability, C::EndAccess);
    p.invoke(effects[0].capability, &effects[0].args);
    assert_eq!(p.open_handles(), 0);
}

// Q2 (first principle): every listed capability can be invoked on a platform
// that implements only the list, and reports a structured outcome.
#[test]
fn every_listed_capability_reports_a_structured_outcome() {
    for capability in C::ALL {
        let mut p = FakePlatform::default();
        let outcome = p.invoke(capability, &json!({}));
        assert!(
            matches!(
                outcome,
                Outcome::Ok { .. } | Outcome::Failed { .. } | Outcome::Cancelled
            ),
            "{capability:?} must report a fact, a cancel or a structured error"
        );
        assert_eq!(p.calls, [capability]);
    }
}

// Q2 (first principle): a partial port reports each missing capability
// explicitly and never substitutes another capability for it.
#[test]
fn missing_capabilities_never_substitute() {
    for capability in C::ALL {
        let mut p = FakePlatform::without(vec![capability]);
        assert_eq!(p.invoke(capability, &json!({})), Outcome::Unimplemented);
        assert_eq!(p.calls, [capability], "no other capability may run instead");
    }
}

// Q1 (user data): releases without a matching grant fail and keep no state.
#[test]
fn releases_without_a_grant_fail() {
    let mut p = FakePlatform::default();
    for release in [C::EndAccess, C::ReleaseReference] {
        assert!(matches!(
            p.invoke(release, &json!({ "handle": 99 })),
            Outcome::Failed { .. }
        ));
        assert!(matches!(
            p.invoke(release, &json!({})),
            Outcome::Failed { .. }
        ));
    }
    assert_eq!(p.open_handles(), 0);
}

mod product_flows {
    use super::*;
    use vault_native::clipboard_expiry as clip;
    use vault_native::effect::register_product_flows;

    fn product() -> EffectRuntime {
        let mut runtime = EffectRuntime::new(11);
        register_product_flows(&mut runtime);
        runtime
    }

    fn expiry(now: u64) -> Intent {
        Intent {
            flow: "clipboardExpiry".into(),
            args: json!({ "now": now }),
        }
    }

    // Q1 + Q2: on a platform that implements only the list, a copied secret is
    // cleared at the Rust deadline through clipboardClearIfToken alone.
    #[test]
    fn clipboard_expiry_runs_on_capability_list_only() {
        clip::forget();
        let mut p = FakePlatform::default();
        let Outcome::Ok { value } = p.invoke(C::ClipboardWrite, &json!({ "text": "synthetic" }))
        else {
            panic!("write must succeed");
        };
        let token = value["token"].to_string();
        assert!(clip::written(token, 130));
        p.calls.clear();

        let early = drive(&mut product(), &mut p, &expiry(129)).unwrap();
        assert_eq!(
            early,
            Step::Done {
                value: json!({ "remaining": 1 })
            }
        );
        assert!(
            p.calls.is_empty(),
            "nothing is due before the Rust deadline"
        );

        let due = drive(&mut product(), &mut p, &expiry(130)).unwrap();
        assert_eq!(p.calls, [C::ClipboardClearIfToken]);
        assert_eq!(
            due,
            Step::Done {
                value: json!({ "remaining": 0 })
            }
        );
        clip::forget();
    }
}
