//! Key-file selection exercises the credential picker through its public Core interface.
mod support;

use keelune_core::{
    AccessIntent, AccessPhase, Core, Effect, FileRequest, FileResult, Reply, Zeroizing,
    save::{
        CredentialChange, CredentialKeyFileChange, CredentialPickerReply, Error, Event,
        RecoveryKeyFile,
    },
    workspace::Scope,
};
use keelune_platform::{Platform, drive_save, run_save_effect};
use keepass::{Database, DatabaseKey, config::KdfConfig};
use support::{Fixture, PASSWORD, entries};

fn opened(f: &mut Fixture) -> String {
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    f.core.workspace_start(3).unwrap().session
}

fn opened_with_key(f: &mut Fixture, path: &str, key: &[u8; 32]) -> (String, String, Vec<u8>) {
    let mut source = Vec::new();
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    database
        .save(
            &mut source,
            DatabaseKey::new()
                .with_password(PASSWORD)
                .with_keyfile(&mut key.as_slice())
                .unwrap(),
        )
        .unwrap();
    f.platform
        .files
        .insert("/syn/a.kdbx".to_owned(), source.clone());
    f.platform.files.insert(path.to_owned(), key.to_vec());
    let id = f.open("/syn/a.kdbx");
    f.platform.next_pick = Some(path.to_owned());
    f.run(
        f.core
            .submit_access(AccessIntent::ChooseKeyFile(id.clone())),
    );
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(0).unwrap().session;
    (id, session, source)
}

fn request(reply: CredentialPickerReply) -> (u64, FileRequest) {
    assert!(reply.selection.is_none() && reply.issue.is_none());
    let mut effects = reply.effects.into_iter();
    let Some(Effect::Access { token, request }) = effects.next() else {
        panic!("expected next file operation");
    };
    assert!(effects.next().is_none());
    (token, request)
}

fn choose(f: &mut Fixture, session: &str, path: &str) -> (u64, String, String) {
    let pick = f.core.pick_credential_key_file(session).unwrap();
    choose_from(f, pick, path)
}

fn choose_from(f: &mut Fixture, pick: CredentialPickerReply, path: &str) -> (u64, String, String) {
    let (token, FileRequest::PickOpenFile { extensions }) = request(pick) else {
        panic!("expected file picker")
    };
    assert!(extensions.is_empty());
    f.platform.next_pick = Some(path.to_owned());
    let selected = f.platform.pick_open_file(&[]).unwrap();
    let (token, FileRequest::BeginAccess { reference }) = request(
        f.core
            .report_credential_key_file(token, FileResult::Selected(Some(selected.into()))),
    ) else {
        panic!("expected access grant")
    };
    let lease = f.platform.begin_access(&reference).unwrap();
    let (token, FileRequest::OpenFile { lease: fd_lease }) = request(
        f.core
            .report_credential_key_file(token, FileResult::Lease(lease.clone())),
    ) else {
        panic!("expected owned file descriptor")
    };
    assert_eq!(lease, fd_lease);
    (token, reference, lease)
}

fn stage_rotation(f: &mut Fixture, session: &str, key_file: CredentialKeyFileChange) {
    let replacement = Zeroizing::new("synthetic replacement password".to_owned());
    let reply = f
        .core
        .request_credentials_save(
            session,
            CredentialChange {
                current_password: Zeroizing::new(PASSWORD.to_owned()),
                new_password: replacement.clone(),
                confirmation: replacement,
                key_file,
            },
        )
        .unwrap()
        .reply;
    assert!(reply.events.is_empty());
    let mut effects = std::collections::VecDeque::from(reply.effects);
    while let Some(effect) = effects.pop_front() {
        if matches!(effect, keelune_core::save::Effect::Publish { .. }) {
            return;
        }
        let reply = run_save_effect(&f.core, &mut f.platform, effect);
        assert!(reply.events.is_empty());
        effects.extend(reply.effects);
    }
    panic!("expected a staged credential rotation");
}

#[test]
fn interrupted_rotation_can_authenticate_new_factors_without_unlocking_the_original() {
    let mut f = Fixture::with_core(Core::with_conditional_publication);
    let session = opened(&mut f);
    let id = f.core.access_view().target.unwrap().id;
    f.run(f.core.set_quick_unlock(&id, true, 0));
    let previous_registration = f.platform.keychain.keys().next().unwrap().clone();
    let old = f.platform.files["/syn/a.kdbx"].clone();
    stage_rotation(&mut f, &session, CredentialKeyFileChange::Keep);
    f.restart();
    f.unlock(&id, "synthetic wrong original");
    assert!(f.core.credential_recovery_challenge().is_none());
    f.unlock(&id, PASSWORD);
    let challenge = f.core.credential_recovery_challenge().unwrap().reference;
    assert!(f.core.workspace_start(0).is_err());

    let incorrect = f
        .core
        .submit_credential_recovery(
            challenge,
            Zeroizing::new("synthetic wrong replacement".to_owned()),
            RecoveryKeyFile::None,
        )
        .unwrap();
    assert!(matches!(
        drive_save(&f.core, &mut f.platform, incorrect).as_slice(),
        [Event::RecoveryHeld(_)]
    ));
    assert_eq!(
        f.core.credential_recovery_challenge().unwrap().reference,
        challenge
    );
    assert!(f.core.workspace_start(0).is_err());
    assert!(f.platform.files["/syn/a.kdbx"] == old);
    assert_eq!(f.platform.publish_attempt_count(), 0);

    let recovered = f
        .core
        .submit_credential_recovery(
            challenge,
            Zeroizing::new("synthetic replacement password".to_owned()),
            RecoveryKeyFile::None,
        )
        .unwrap();
    let mut events = drive_save(&f.core, &mut f.platform, recovered);
    assert_eq!(events.len(), 1);
    let Event::RecoveryCompleted { access } = events.pop().unwrap() else {
        panic!("expected recovery completion")
    };
    f.run(access);
    assert!(f.core.credential_recovery_challenge().is_none());
    assert_eq!(f.platform.publish_attempt_count(), 1);
    assert!(f.core.workspace_start(0).is_ok());
    assert!(keelune_core::read(&f.platform.files["/syn/a.kdbx"], PASSWORD).is_err());
    assert!(
        keelune_core::read(
            &f.platform.files["/syn/a.kdbx"],
            "synthetic replacement password"
        )
        .is_ok()
    );
    assert!(!f.platform.keychain.contains_key(&previous_registration));
    f.run(f.core.lock());
    f.run(f.core.submit_access(AccessIntent::QuickUnlock(id)));
    assert!(f.core.workspace_start(0).is_ok());
}

#[test]
fn interrupted_rotation_checks_the_reselected_key_before_publishing() {
    let mut f = Fixture::with_core(Core::with_conditional_publication);
    let (id, session, original) = opened_with_key(&mut f, "/syn/original.key", &[11; 32]);
    let new_key = "/syn/replacement.key";
    f.platform.files.insert(new_key.to_owned(), vec![17; 32]);
    let (token, _, lease) = choose(&mut f, &session, new_key);
    let selected = read(&mut f, token, &lease);
    cleanup(&mut f, selected.effects);
    stage_rotation(
        &mut f,
        &session,
        CredentialKeyFileChange::Replace {
            reference: selected.selection.unwrap().reference,
        },
    );
    f.restart();
    f.unlock(&id, PASSWORD);
    let challenge = f.core.credential_recovery_challenge().unwrap();
    assert_eq!(
        challenge.original_key_file_name.as_deref(),
        Some("original.key")
    );
    let pick = f.core.pick_recovery_key_file(challenge.reference).unwrap();
    let (token, key_reference, lease) = choose_from(&mut f, pick, new_key);
    let selected = read(&mut f, token, &lease);
    cleanup(&mut f, selected.effects);
    let reference = selected.selection.unwrap().reference;
    let password = || Zeroizing::new("synthetic replacement password".to_owned());

    f.platform.files.insert(new_key.to_owned(), vec![19; 32]);
    let rejected = f
        .core
        .submit_credential_recovery(
            challenge.reference,
            password(),
            RecoveryKeyFile::Selected { reference },
        )
        .unwrap();
    assert!(f.core.credential_recovery_challenge().unwrap().busy);
    assert!(matches!(
        drive_save(&f.core, &mut f.platform, rejected).as_slice(),
        [Event::RecoveryHeld(_)]
    ));
    assert!(f.platform.files["/syn/a.kdbx"] == original);
    assert_eq!(f.platform.publish_attempt_count(), 0);

    f.platform.files.insert(new_key.to_owned(), vec![17; 32]);
    let accepted = f
        .core
        .submit_credential_recovery(
            challenge.reference,
            password(),
            RecoveryKeyFile::Selected { reference },
        )
        .unwrap();
    assert!(matches!(
        drive_save(&f.core, &mut f.platform, accepted).as_slice(),
        [Event::RecoveryCompleted { .. }]
    ));
    assert_eq!(f.platform.publish_attempt_count(), 1);
    assert!(
        keelune_core::read(
            &f.platform.files["/syn/a.kdbx"],
            "synthetic replacement password"
        )
        .is_err()
    );
    assert!(f.platform.resolve_reference(&key_reference).is_ok());
    f.restart();
    f.unlock(&id, "synthetic replacement password");
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn cancelled_or_locked_challenges_cannot_publish_a_rotation_that_removes_the_key() {
    let mut f = Fixture::with_core(Core::with_conditional_publication);
    let (id, session, original) = opened_with_key(&mut f, "/syn/original.key", &[11; 32]);
    stage_rotation(&mut f, &session, CredentialKeyFileChange::Remove);
    f.restart();
    f.unlock(&id, PASSWORD);
    let cancelled = f.core.credential_recovery_challenge().unwrap().reference;
    let pick = f.core.pick_recovery_key_file(cancelled).unwrap();
    let (late_token, FileRequest::PickOpenFile { .. }) = request(pick) else {
        panic!("expected a file chooser")
    };
    let reply = f.core.cancel_credential_recovery(cancelled).unwrap();
    f.run(reply);
    f.platform.next_pick = Some("/syn/original.key".to_owned());
    let picked = f.platform.pick_open_file(&[]).unwrap();
    let returned_reference = picked.reference.clone();
    let late = f
        .core
        .report_credential_key_file(late_token, FileResult::Selected(Some(picked.into())));
    cleanup(&mut f, late.effects);
    assert!(f.platform.resolve_reference(&returned_reference).is_err());

    f.unlock(&id, PASSWORD);
    let locked = f.core.credential_recovery_challenge().unwrap().reference;
    assert_ne!(cancelled, locked);
    let password = || Zeroizing::new("synthetic replacement password".to_owned());
    let in_flight = f
        .core
        .submit_credential_recovery(locked, password(), RecoveryKeyFile::None)
        .unwrap();
    f.run(f.core.lock());
    assert!(drive_save(&f.core, &mut f.platform, in_flight).is_empty());
    assert!(f.core.credential_recovery_challenge().is_none());
    for expired in [cancelled, locked] {
        assert_eq!(
            f.core
                .submit_credential_recovery(expired, password(), RecoveryKeyFile::None)
                .err(),
            Some(Error::CredentialExpired)
        );
    }
    assert_eq!(f.platform.publish_attempt_count(), 0);
    assert!(f.platform.files["/syn/a.kdbx"] == original);

    f.unlock(&id, PASSWORD);
    let active = f.core.credential_recovery_challenge().unwrap().reference;
    let accepted = f
        .core
        .submit_credential_recovery(active, password(), RecoveryKeyFile::None)
        .unwrap();
    assert!(matches!(
        drive_save(&f.core, &mut f.platform, accepted).as_slice(),
        [Event::RecoveryCompleted { .. }]
    ));
    assert_eq!(f.platform.publish_attempt_count(), 1);
    assert!(
        keelune_core::read(
            &f.platform.files["/syn/a.kdbx"],
            "synthetic replacement password"
        )
        .is_ok()
    );
    assert!(f.core.access_view().target.unwrap().key_file_name.is_none());
}

fn read(f: &mut Fixture, token: u64, lease: &str) -> CredentialPickerReply {
    let file = f.platform.open_fd(lease).unwrap();
    let identity = f.platform.file_identity(&file).unwrap();
    f.core.report_credential_key_file(
        token,
        FileResult::Opened {
            file: file.into(),
            identity,
        },
    )
}

fn cleanup(f: &mut Fixture, effect: Vec<Effect>) {
    f.run(Reply {
        effects: effect,
        events: vec![],
    });
}

#[test]
fn cancelling_a_new_picker_keeps_the_previous_key_until_explicit_clear() {
    let mut f = Fixture::with_core(Core::with_conditional_publication);
    let session = opened(&mut f);
    assert!(!entries(&f.core, &session, &Scope::All).unwrap().is_empty());
    let key = "/syn/replacement.key";
    f.platform.files.insert(key.to_owned(), vec![7; 32]);
    let (token, reference, lease) = choose(&mut f, &session, key);
    let chosen = read(&mut f, token, &lease);
    cleanup(&mut f, chosen.effects);
    let selected = chosen.selection.unwrap();
    assert_eq!(selected.display_name, "replacement.key");
    assert!(f.platform.resolve_reference(&reference).is_ok());

    let (token, _) = request(f.core.pick_credential_key_file(&session).unwrap());
    let cancelled = f
        .core
        .report_credential_key_file(token, FileResult::Selected(None));
    assert!(cancelled.selection.is_none() && cancelled.issue.is_none());
    assert!(f.platform.resolve_reference(&reference).is_ok());
    let clear = f
        .core
        .clear_credential_key_file(&session, selected.reference)
        .unwrap();
    f.run(clear);
    assert!(f.platform.resolve_reference(&reference).is_err());
    assert_eq!(
        f.core
            .clear_credential_key_file(&session, selected.reference)
            .err(),
        Some(Error::CredentialExpired)
    );
}

#[test]
fn selecting_the_database_itself_or_invalid_key_material_releases_the_selection() {
    let mut f = Fixture::with_core(Core::with_conditional_publication);
    let session = opened(&mut f);
    let (token, reference, lease) = choose(&mut f, &session, "/syn/a.kdbx");
    let rejected = read(&mut f, token, &lease);
    assert_eq!(rejected.issue, Some(Error::CredentialSameFile));
    cleanup(&mut f, rejected.effects);
    assert!(f.platform.resolve_reference(&reference).is_err());

    let bad_key = "/syn/malformed.key";
    f.platform.files.insert(
        bad_key.to_owned(),
        b"<?xml version=\"1.0\"?><KeyFile>".to_vec(),
    );
    let (token, reference, lease) = choose(&mut f, &session, bad_key);
    let rejected = read(&mut f, token, &lease);
    assert_eq!(rejected.issue, Some(Error::CredentialKeyFile));
    cleanup(&mut f, rejected.effects);
    assert!(f.platform.resolve_reference(&reference).is_err());
}

#[test]
fn lock_cleans_selected_key_and_late_descriptor() {
    let mut f = Fixture::with_core(Core::with_conditional_publication);
    let session = opened(&mut f);
    let key = "/syn/replacement.key";
    f.platform.files.insert(key.to_owned(), vec![7; 32]);
    let (token, old_reference, lease) = choose(&mut f, &session, key);
    let chosen = read(&mut f, token, &lease);
    cleanup(&mut f, chosen.effects);
    let selected = chosen.selection.unwrap();
    let (token, new_reference, lease) = choose(&mut f, &session, key);
    let file = f.platform.open_fd(&lease).unwrap();
    let identity = f.platform.file_identity(&file).unwrap();
    f.run(f.core.lock());
    let late = f.core.report_credential_key_file(
        token,
        FileResult::Opened {
            file: file.into(),
            identity,
        },
    );
    assert!(late.effects.is_empty() && late.selection.is_none());
    assert!(f.platform.resolve_reference(&old_reference).is_err());
    assert!(f.platform.resolve_reference(&new_reference).is_err());
    assert!(
        f.core
            .clear_credential_key_file(&session, selected.reference)
            .is_err()
    );
}

#[test]
fn read_only_core_rejects_credential_file_selection() {
    let mut f = Fixture::new();
    let session = opened(&mut f);
    assert_eq!(
        f.core.pick_credential_key_file(&session).err(),
        Some(Error::Unavailable)
    );
}

#[test]
fn picker_replacement_authenticates_before_publish_and_reopens_with_new_factors() {
    const VAULT: &str = "/syn/a.kdbx";
    const OLD_FILE: &str = "/syn/former.key";
    const NEW_FILE: &str = "/syn/replacement.key";
    const NEW_PASSWORD: &str = "synthetic replacement password";
    const OLD: [u8; 32] = [11; 32];
    const NEW: [u8; 32] = [7; 32];
    let mut original = Vec::new();
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    database
        .save(
            &mut original,
            DatabaseKey::new()
                .with_password(PASSWORD)
                .with_keyfile(&mut OLD.as_slice())
                .unwrap(),
        )
        .unwrap();
    let mut f = Fixture::with_core(Core::with_conditional_publication);
    f.platform.files.insert(VAULT.to_owned(), original.clone());
    f.platform.files.insert(OLD_FILE.to_owned(), OLD.to_vec());
    f.platform.files.insert(NEW_FILE.to_owned(), NEW.to_vec());
    let id = f.open(VAULT);
    f.platform.next_pick = Some(OLD_FILE.to_owned());
    f.run(
        f.core
            .submit_access(AccessIntent::ChooseKeyFile(id.clone())),
    );
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    let (token, reference, lease) = choose(&mut f, &session, NEW_FILE);
    let chosen = read(&mut f, token, &lease);
    cleanup(&mut f, chosen.effects);
    let selected = chosen.selection.unwrap();
    let change = |password: &str| CredentialChange {
        current_password: Zeroizing::new(password.to_owned()),
        new_password: Zeroizing::new(NEW_PASSWORD.to_owned()),
        confirmation: Zeroizing::new(NEW_PASSWORD.to_owned()),
        key_file: CredentialKeyFileChange::Replace {
            reference: selected.reference,
        },
    };
    let failed = f
        .core
        .request_credentials_save(&session, change("synthetic incorrect password"))
        .unwrap();
    assert_eq!(
        drive_save(&f.core, &mut f.platform, failed.reply),
        [Event::Failed(Error::CredentialCurrentRejected)]
    );
    assert!(f.platform.files[VAULT] == original);

    f.platform.files.insert(NEW_FILE.to_owned(), vec![19; 32]);
    let changed_key = f
        .core
        .request_credentials_save(&session, change(PASSWORD))
        .unwrap();
    assert_eq!(
        drive_save(&f.core, &mut f.platform, changed_key.reply),
        [Event::Failed(Error::CredentialKeyFile)]
    );
    assert!(f.platform.files[VAULT] == original);
    f.platform.files.insert(NEW_FILE.to_owned(), NEW.to_vec());

    let accepted = f
        .core
        .request_credentials_save(&session, change(PASSWORD))
        .unwrap();
    assert_eq!(
        drive_save(&f.core, &mut f.platform, accepted.reply),
        [Event::CredentialsSaved {
            reference: accepted.reference
        }]
    );
    let bytes = f.platform.files[VAULT].as_slice();
    let with_old_key = DatabaseKey::new()
        .with_password(NEW_PASSWORD)
        .with_keyfile(&mut OLD.as_slice())
        .unwrap();
    let mut source = bytes;
    assert!(Database::open(&mut source, with_old_key).is_err());
    assert!(keelune_core::read(bytes, NEW_PASSWORD).is_err());
    assert!(f.platform.resolve_reference(&reference).is_ok());
    assert!(!f.platform.references.values().any(|path| path == OLD_FILE));
    assert_eq!(
        f.core
            .clear_credential_key_file(&session, selected.reference)
            .err(),
        Some(Error::CredentialExpired)
    );
    f.run(f.core.lock());
    f.restart();
    f.unlock(&id, NEW_PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}
