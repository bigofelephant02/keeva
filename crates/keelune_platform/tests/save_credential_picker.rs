//! Key-file selection exercises the credential picker through its public Core interface.
mod support;

use keelune_core::{
    AccessIntent, AccessPhase, Core, Effect, FileRequest, FileResult, Reply, Zeroizing,
    save::{CredentialChange, CredentialKeyFileChange, CredentialPickerReply, Error, Event},
    workspace::Scope,
};
use keelune_platform::{Platform, drive_save};
use keepass::{Database, DatabaseKey, config::KdfConfig};
use support::{Fixture, PASSWORD, entries};

fn opened(f: &mut Fixture) -> String {
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    f.core.workspace_start(3).unwrap().session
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
    let (token, FileRequest::PickOpenFile { extensions }) =
        request(f.core.pick_credential_key_file(session).unwrap())
    else {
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
