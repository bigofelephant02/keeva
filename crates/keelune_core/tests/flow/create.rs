use super::*;
use keelune_core::{CreatedKeyFileState, Effect, Outcome, Reply};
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
