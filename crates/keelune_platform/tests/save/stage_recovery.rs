use std::collections::VecDeque;

use keelune_core::{AccessIssueKind, Event as AccessEvent, save::RecoveryHold};

use super::*;

struct PendingStage {
    library: String,
    slot: StageSlot,
    token: u64,
    entry_count: usize,
}

fn reserve(fixture: &mut Fixture) -> PendingStage {
    let (session, revision) = pending_creation(fixture);
    let library = fixture.core.access_view().target.unwrap().id;
    let entry_count = entries(&fixture.core, &session, &Scope::All).unwrap().len();
    let requested = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let mut effects = VecDeque::from(requested.effects);
    let mut slot: Option<StageSlot> = None;
    while let Some(effect) = effects.pop_front() {
        let reply = match effect {
            Effect::PlanStage {
                token,
                reference,
                operation_id,
            } => {
                assert!(matches!(
                    fixture.core.claim_save_effect(token),
                    Some(Claim::Perform)
                ));
                let planned = fixture
                    .platform
                    .plan_sibling_stage(&reference, &operation_id)
                    .unwrap();
                slot = Some(planned.clone());
                fixture.core.report_save(Outcome::StagePlanned {
                    token,
                    result: Ok(planned),
                })
            }
            Effect::Stage { token, reference } => {
                let slot = slot.expect("staging must use the slot planned first");
                assert_eq!(reference, slot.reference);
                return PendingStage {
                    library,
                    slot,
                    token,
                    entry_count,
                };
            }
            other => run_save_effect(&fixture.core, &mut fixture.platform, other),
        };
        assert!(reply.events.is_empty());
        effects.extend(reply.effects);
    }
    panic!("the saved intent must authorize a specific staging slot");
}

fn assert_held(fixture: &mut Fixture, library: &str, hold: RecoveryHold) {
    let (events, _) = fixture.unlock(library, PASSWORD);
    assert!(!events.contains(&AccessEvent::Unlocked));
    assert!(
        matches!(fixture.core.access_view().issue.unwrap().kind, AccessIssueKind::Recovery(reason) if reason == hold)
    );
    assert!(fixture.core.workspace_start(0).is_err());
}

#[test]
fn restart_handles_empty_and_partial_slots_without_publishing() {
    for partial in [false, true] {
        let mut fixture = Fixture::with_core(Core::with_conditional_publication);
        let pending = reserve(&mut fixture);
        let original = fixture.platform.files[PATH].clone();
        if partial {
            let Some(Claim::Stage(bytes)) = fixture.core.claim_save_effect(pending.token) else {
                panic!("stage was not authorized");
            };
            fixture
                .platform
                .stage_sibling(&pending.slot.reference, &bytes[..bytes.len() / 2])
                .unwrap();
            let slot_path = fixture.platform.references[&pending.slot.reference].clone();
            fixture.platform.read_only.insert(slot_path.clone());
            fixture.restart();
            assert_held(&mut fixture, &pending.library, RecoveryHold::Storage);
            assert_eq!(fixture.platform.prepared_file_count(), 1);
            fixture.platform.read_only.remove(&slot_path);
        }

        fixture.restart();
        assert_held(
            &mut fixture,
            &pending.library,
            RecoveryHold::StageUnavailable,
        );
        assert_eq!(
            fixture.platform.inspect_sibling_stage(&pending.slot),
            Ok(None)
        );
        assert_eq!(fixture.platform.publish_attempt_count(), 0);
        assert!(fixture.platform.files[PATH] == original);
        fixture.restart();
        assert!(
            fixture
                .unlock(&pending.library, PASSWORD)
                .0
                .contains(&AccessEvent::Unlocked)
        );
        assert_eq!(fixture.platform.publish_attempt_count(), 0);
    }
}

#[test]
fn restart_promotes_the_exact_synced_slot_when_the_stage_receipt_is_lost() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let pending = reserve(&mut fixture);
    let Some(Claim::Stage(bytes)) = fixture.core.claim_save_effect(pending.token) else {
        panic!("stage was not authorized");
    };
    let prepared = fixture
        .platform
        .stage_sibling(&pending.slot.reference, &bytes)
        .unwrap();
    fixture.restart();
    assert!(
        !fixture
            .unlock(&pending.library, "wrong fixture password")
            .0
            .contains(&AccessEvent::Unlocked)
    );
    assert_eq!(
        fixture.platform.inspect_sibling_stage(&pending.slot),
        Ok(Some(prepared))
    );
    assert_eq!(fixture.platform.publish_attempt_count(), 0);

    assert!(
        fixture
            .unlock(&pending.library, PASSWORD)
            .0
            .contains(&AccessEvent::Unlocked)
    );
    let session = fixture.core.workspace_start(0).unwrap().session;
    assert_eq!(
        entries(&fixture.core, &session, &Scope::All).unwrap().len(),
        pending.entry_count + 1
    );
    assert!(fixture.platform.files[PATH] == bytes.as_slice());
    assert_eq!(fixture.platform.publish_attempt_count(), 1);
    assert_eq!(
        fixture.platform.inspect_sibling_stage(&pending.slot),
        Ok(None)
    );
    fixture.restart();
    assert!(
        fixture
            .unlock(&pending.library, PASSWORD)
            .0
            .contains(&AccessEvent::Unlocked)
    );
    assert_eq!(fixture.platform.publish_attempt_count(), 1);
}

#[test]
fn another_core_cannot_act_on_a_slot_while_the_first_owns_the_stage_effect() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let pending = reserve(&mut fixture);
    let Some(Claim::Stage(bytes)) = fixture.core.claim_save_effect(pending.token) else {
        panic!("stage was not authorized");
    };
    let first = std::mem::replace(&mut fixture.core, Core::with_conditional_publication());
    fixture.restart();
    assert_held(&mut fixture, &pending.library, RecoveryHold::Busy);
    assert_eq!(fixture.platform.publish_attempt_count(), 0);
    assert_eq!(
        fixture.platform.inspect_sibling_stage(&pending.slot),
        Ok(None)
    );
    // The first adapter can still materialize its claimed slot. Dropping the
    // first Core then simulates loss of the receipt and releases its file lock.
    fixture
        .platform
        .stage_sibling(&pending.slot.reference, &bytes)
        .unwrap();
    drop(first);
    fixture.restart();
    assert!(
        fixture
            .unlock(&pending.library, PASSWORD)
            .0
            .contains(&AccessEvent::Unlocked)
    );
    assert_eq!(fixture.platform.publish_attempt_count(), 1);
}
