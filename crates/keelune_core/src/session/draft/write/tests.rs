use super::*;
use keepass::{DatabaseKey, config::KdfConfig, db::fields};

const SESSION: &str = "synthetic-draft-workspace";
const PASSWORD: &str = "synthetic-draft-candidate";

struct Fixture {
    core: Core,
    bytes: Vec<u8>,
    identity: FileIdentity,
    key: DatabaseKey,
    key_file: Zeroizing<String>,
}

impl Fixture {
    fn new(database: &Database) -> Self {
        let raw_key_file = [42; 32];
        let key_file = crate::kdbx::canonical_keyfile(&raw_key_file).unwrap();
        let key = DatabaseKey::new()
            .with_password(PASSWORD)
            .with_keyfile(&mut raw_key_file.as_slice())
            .unwrap();
        let mut bytes = Vec::new();
        database.save(&mut bytes, key.clone()).unwrap();
        let fixture = Self {
            core: Core::new(),
            bytes,
            identity: FileIdentity {
                scope: "synthetic-test".into(),
                value: "same-descriptor".into(),
            },
            key,
            key_file,
        };
        fixture.authenticate(SESSION);
        fixture
    }

    fn authenticate(&self, session: &str) {
        let digest = super::super::super::password_digest(PASSWORD);
        let unlocked_database =
            crate::kdbx::read_with_canonical_factors(&self.bytes, &digest, Some(&self.key_file))
                .unwrap();
        let authenticated = Authenticated::derive(
            &[1; 32],
            self.identity.clone(),
            &self.bytes,
            &digest,
            Some(&self.key_file),
        )
        .unwrap();
        self.core.with(|state| {
            state.unlocked = Some(Unlocked {
                workspace: session.into(),
                generator: None,
                draft_auth: Some(authenticated),
                snapshot: 1,
                database: unlocked_database,
                last_activity_ms: 0,
                lock_at_ms: 100,
                digest: Zeroizing::new(digest),
            });
        });
    }

    fn prepare(&self, revision: &Revision) -> Result<PreparedCandidate, CandidateError> {
        self.core
            .prepare_draft_candidate(SESSION, revision, &self.identity, &self.bytes)
    }

    fn update(&self, before: View, op: u64, change: Change) -> View {
        self.core
            .update_draft(SESSION, &before.revision, op, change)
            .unwrap()
    }

    fn read_candidate(&self, candidate: &PreparedCandidate) -> Database {
        Database::open(&mut candidate.encrypted_bytes(), self.key.clone()).unwrap()
    }
}

mod media;

fn source() -> Database {
    let mut source = Database::new();
    source.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    source
}

fn title(value: &str) -> Change {
    Change::SetValue {
        field: fields::TITLE.into(),
        value: Zeroizing::new(value.into()),
    }
}

#[test]
fn accepted_edit_round_trips_without_changing_original_or_hidden_data() {
    let mut database = source();
    let destination = database.root_mut().add_group().id();
    let id = {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic account");
        entry.set_protected(fields::PASSWORD, "Prior protected value");
        entry.set_protected("otp", "Synthetic hidden seed");
        entry.set_icon_custom_new(vec![1, 2, 3]);
        entry.add_attachment("sample.dat", Value::unprotected(vec![3, 4, 5]));
        let previous = (*entry).clone();
        entry.history.get_or_insert_default().append_entry(previous);
        entry.id()
    };
    let fixture = Fixture::new(&database);
    let edit = fixture
        .core
        .begin_draft(
            SESSION,
            Target::Existing(format!("{SESSION}/{}", id.uuid())),
        )
        .unwrap();
    assert_eq!(
        fixture.prepare(&edit.revision).err(),
        Some(CandidateError::NoChanges)
    );
    let before = edit.revision.clone();
    let edit = fixture.update(edit, 1, title("New title"));
    let edit = fixture.update(edit, 2, Change::SetGroup(destination.uuid()));
    let edit = fixture.update(
        edit,
        3,
        Change::SetTags(vec![Zeroizing::new("New tag".into())]),
    );
    assert_eq!(
        fixture.prepare(&before).err(),
        Some(Error::StaleRevision.into())
    );
    let changed_origin = FileIdentity {
        value: "a-copy".into(),
        ..fixture.identity.clone()
    };
    assert_eq!(
        fixture
            .core
            .prepare_draft_candidate(SESSION, &edit.revision, &changed_origin, &fixture.bytes)
            .err(),
        Some(Error::BaseChanged.into()),
    );
    let mut other_bytes = fixture.bytes.clone();
    other_bytes[0] ^= 1;
    assert_eq!(
        fixture
            .core
            .prepare_draft_candidate(SESSION, &edit.revision, &fixture.identity, &other_bytes)
            .err(),
        Some(Error::BaseChanged.into()),
    );

    let candidate = fixture.prepare(&edit.revision).unwrap();
    assert_eq!(
        candidate.source_sha256().as_slice(),
        &Sha256::digest(&fixture.bytes)[..]
    );
    assert!(candidate.encrypted_bytes() != fixture.bytes);
    assert!(crate::kdbx::read(candidate.encrypted_bytes(), PASSWORD).is_err());
    assert!(
        crate::kdbx::read_with_canonical_factors(
            candidate.encrypted_bytes(),
            &super::super::super::password_digest(PASSWORD),
            Some(&fixture.key_file),
        )
        .is_ok()
    );
    let new = fixture.read_candidate(&candidate);
    let entry = new.entry(id).unwrap();
    assert_eq!(entry.parent().id(), destination);
    assert_eq!(entry.fields[fields::TITLE].get(), "New title");
    assert_eq!(entry.tags, ["New tag"]);
    assert!(entry.fields[fields::PASSWORD].is_protected());
    assert!(entry.fields["otp"].is_protected());
    assert_eq!(entry.fields["otp"].get(), "Synthetic hidden seed");
    assert!(entry.custom_icon().is_some());
    assert_eq!(entry.attachments_named().count(), 1);
    assert_eq!(entry.history.as_ref().unwrap().get_entries().len(), 2);
    assert_eq!(
        entry.historical(1).unwrap().fields[fields::TITLE].get(),
        "Synthetic account"
    );
    assert_eq!(entry.historical(1).unwrap().attachments_named().count(), 1);
    let original = Database::open(&mut fixture.bytes.as_slice(), fixture.key.clone()).unwrap();
    assert_eq!(
        original.entry(id).unwrap().fields[fields::TITLE].get(),
        "Synthetic account"
    );
    let _ = fixture.core.lock();
    assert_eq!(
        fixture.prepare(&edit.revision).err(),
        Some(Error::StaleSession.into())
    );
}

#[test]
fn repeated_creation_keeps_id_and_requires_a_title() {
    let database = source();
    let fixture = Fixture::new(&database);
    let initial = fixture
        .core
        .begin_draft(
            SESSION,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    let edit = fixture.update(
        initial,
        1,
        Change::SetValue {
            field: fields::PASSWORD.into(),
            value: Zeroizing::new("Synthetic value".into()),
        },
    );
    assert_eq!(
        fixture.prepare(&edit.revision).err(),
        Some(Error::TitleRequired.into())
    );
    let edit = fixture.update(edit, 2, title("New record"));
    for _ in 0..2 {
        let candidate = fixture.prepare(&edit.revision).unwrap();
        let database = fixture.read_candidate(&candidate);
        let entry = database
            .entry(EntryId::from_uuid(edit.revision.draft))
            .unwrap();
        assert_eq!(entry.fields[fields::TITLE].get(), "New record");
        assert_eq!(entry.fields["Keeplune.Type"].get(), "login");
        assert!(entry.fields[fields::PASSWORD].is_protected());
        assert!(
            entry
                .history
                .as_ref()
                .is_none_or(|history| history.get_entries().is_empty())
        );
    }
}
