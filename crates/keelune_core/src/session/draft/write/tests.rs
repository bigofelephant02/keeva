use super::*;
use crate::session::draft::StandardField;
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
        let authenticated = Authenticated::new(
            self.identity.clone(),
            None,
            &self.bytes,
            &digest,
            Some(&self.key_file),
        )
        .unwrap();
        self.core.with(|state| {
            state.unlocked = Some(Unlocked {
                workspace: session.into(),
                generator: None,
                drafts: Default::default(),
                draft_picker: None,
                totp_setup: None,
                credential_picker: Default::default(),
                structure_command: None,
                structure_history: Default::default(),
                settings_preview: None,
                last_positive_history_items: None,
                last_positive_history_size: None,
                pending_url: None,
                pending_export: None,
                draft_auth: Some(authenticated),
                source_mode: crate::remote::SourceMode::Online,
                snapshot: 1,
                database: unlocked_database,
                last_activity_ms: 0,
                lock_at_ms: 100,
                digest,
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
        edit_group: None,
    }
}

#[test]
fn undo_coalesces_typing_and_restoring_a_standard_field_keeps_its_value() {
    let fixture = Fixture::new(&source());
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
    let type_password = |value: &str| Change::SetValue {
        field: fields::PASSWORD.into(),
        value: Zeroizing::new(value.into()),
        edit_group: Some(1),
    };
    let edit = fixture.update(initial, 1, type_password("Synthetic"));
    let edit = fixture.update(edit, 2, type_password(""));
    assert!(!edit.dirty && !edit.can_undo && !edit.can_redo);
    let edit = fixture.update(edit, 3, type_password("Synthetic"));
    let edit = fixture.update(edit, 4, type_password("Synthetic value"));
    let edit = fixture.update(edit, 5, Change::Undo);
    assert!(!edit.dirty && !edit.can_undo && edit.can_redo);
    let edit = fixture.update(edit, 6, Change::Redo);
    let edit = fixture.update(
        edit,
        7,
        Change::RemoveField {
            field: fields::PASSWORD.into(),
        },
    );
    assert_eq!(edit.removed_fields[0].index, 2);
    assert!(
        edit.available_standard_fields
            .contains(&StandardField::Password)
    );
    let edit = fixture.update(
        edit,
        8,
        Change::AddStandardField {
            field: StandardField::Password,
        },
    );
    assert!(edit.removed_fields.is_empty());
    assert!(edit.form.fields[2].value.as_str() == "Synthetic value");
    assert!(edit.form.fields[2].protected);
}

#[test]
fn standard_fields_restore_at_the_original_slots_and_reject_custom_aliases() {
    let mut database = source();
    let legacy = {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic legacy account");
        entry.set_protected(fields::PASSWORD, "Synthetic password");
        entry.set_protected("密码", "Synthetic custom value");
        entry.id()
    };
    let fixture = Fixture::new(&database);
    let core = &fixture.core;
    let initial = core
        .begin_draft(
            SESSION,
            Target::New {
                template: Template::SecureNote,
                group: None,
            },
        )
        .unwrap();
    assert_eq!(
        initial.available_standard_fields,
        [
            StandardField::Username,
            StandardField::Password,
            StandardField::Url
        ],
    );
    for name in ["password", "密码"] {
        assert_eq!(
            core.update_draft(
                SESSION,
                &initial.revision,
                1,
                Change::AddField {
                    name: Zeroizing::new(name.into()),
                    value: Zeroizing::new(String::new()),
                    protected: false,
                }
            )
            .err(),
            Some(Error::DuplicateField),
        );
    }
    let edit = fixture.update(
        initial,
        1,
        Change::AddStandardField {
            field: StandardField::Password,
        },
    );
    assert!(edit.form.fields[2].fixed_name && edit.form.fields[2].protected);
    let edit = fixture.update(
        edit,
        2,
        Change::SetProtection {
            field: fields::PASSWORD.into(),
            protected: false,
        },
    );
    let edit = fixture.update(
        edit,
        3,
        Change::RemoveField {
            field: fields::NOTES.into(),
        },
    );
    let edit = fixture.update(
        edit,
        4,
        Change::RemoveField {
            field: fields::PASSWORD.into(),
        },
    );
    assert_eq!(
        edit.removed_fields
            .iter()
            .map(|item| item.index)
            .collect::<Vec<_>>(),
        [1, 2]
    );
    let edit = fixture.update(
        edit,
        5,
        Change::AddStandardField {
            field: StandardField::Password,
        },
    );
    assert_eq!(edit.removed_fields[0].index, 1);
    assert!(!edit.form.fields[1].protected);
    let edit = fixture.update(
        edit,
        6,
        Change::RestoreField {
            field: fields::NOTES.into(),
        },
    );
    assert!(edit.removed_fields.is_empty());
    assert!(edit.form.fields[1].name.as_str() == fields::NOTES);
    assert!(edit.form.fields[2].name.as_str() == fields::PASSWORD);
    core.discard_draft(SESSION, &edit.revision).unwrap();

    let edit = core
        .begin_draft(
            SESSION,
            Target::Existing(format!("{SESSION}/{}", legacy.uuid())),
        )
        .unwrap();
    let edit = fixture.update(
        edit,
        1,
        Change::RenameField {
            field: "密码".into(),
            name: Zeroizing::new("密码".into()),
            edit_group: None,
        },
    );
    assert!(!edit.dirty);
    let edit = fixture.update(
        edit,
        2,
        Change::SetValue {
            field: "密码".into(),
            value: Zeroizing::new("Synthetic replacement".into()),
            edit_group: None,
        },
    );
    let candidate = fixture.read_candidate(&fixture.prepare(&edit.revision).unwrap());
    let entry = candidate.entry(legacy).unwrap();
    assert!(entry.fields["密码"].get() == "Synthetic replacement");
    assert!(entry.fields["密码"].is_protected());
    assert!(entry.fields[fields::PASSWORD].get() == "Synthetic password");
}

#[test]
fn a_cross_field_history_uses_one_revision_per_intent_and_drops_redo_on_branch() {
    let mut database = source();
    let destination = database.root_mut().add_group().id().uuid();
    let fixture = Fixture::new(&database);
    let core = &fixture.core;
    let initial = core
        .begin_draft(
            SESSION,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    let origin = initial.form.group;
    assert_eq!(
        core.update_draft(SESSION, &initial.revision, 1, Change::Undo)
            .err(),
        Some(Error::HistoryUnavailable),
    );
    let edit = fixture.update(initial, 1, title("Synthetic account"));
    let edit = fixture.update(edit, 2, Change::SetGroup(destination));
    let edit = fixture.update(
        edit,
        3,
        Change::SetTags(vec![Zeroizing::new("Fixture".into())]),
    );
    let undo = core
        .update_draft(SESSION, &edit.revision, 4, Change::Undo)
        .unwrap();
    assert!(undo.form.tags.is_empty());
    assert_eq!(undo.form.group, destination);
    let retry = core
        .update_draft(SESSION, &edit.revision, 4, Change::Undo)
        .unwrap();
    assert_eq!(retry.revision, undo.revision);
    assert_eq!(
        core.update_draft(SESSION, &edit.revision, 4, Change::Redo)
            .err(),
        Some(Error::ConflictingRetry),
    );
    let edit = fixture.update(undo, 5, Change::Undo);
    assert_eq!(edit.form.group, origin);
    assert!(edit.can_redo);
    let edit = fixture.update(edit, 6, Change::SetGroup(origin));
    assert!(edit.can_redo);
    let edit = fixture.update(edit, 7, title("Synthetic branch"));
    assert!(edit.dirty && edit.can_undo && !edit.can_redo);
    assert_eq!(
        core.update_draft(SESSION, &edit.revision, 8, Change::Redo)
            .err(),
        Some(Error::HistoryUnavailable),
    );
}

#[test]
fn custom_rename_history_tracks_the_field_through_its_new_name() {
    let fixture = Fixture::new(&source());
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
        Change::AddField {
            name: Zeroizing::new("Fixture".into()),
            value: Zeroizing::new("Synthetic value".into()),
            protected: true,
        },
    );
    let rename = |field: &str, name: &str| Change::RenameField {
        field: field.into(),
        name: Zeroizing::new(name.into()),
        edit_group: Some(1),
    };
    let edit = fixture.update(edit, 2, rename("Fixture", "Fixture i"));
    let edit = fixture.update(edit, 3, rename("Fixture i", "Fixture ID"));
    let edit = fixture.update(edit, 4, Change::Undo);
    assert!(edit.form.fields.last().unwrap().name.as_str() == "Fixture");
    let edit = fixture.update(edit, 5, Change::Redo);
    assert!(edit.form.fields.last().unwrap().name.as_str() == "Fixture ID");
    let edit = fixture.update(
        edit,
        6,
        Change::RemoveField {
            field: "Fixture ID".into(),
        },
    );
    let encoded = encode(&edit.form).unwrap();
    assert!(
        !std::str::from_utf8(&encoded)
            .unwrap()
            .contains("Synthetic value")
    );
    assert_eq!(
        fixture
            .core
            .update_draft(
                SESSION,
                &edit.revision,
                7,
                Change::AddField {
                    name: Zeroizing::new("Fixture id".into()),
                    value: Zeroizing::new(String::new()),
                    protected: false,
                }
            )
            .err(),
        Some(Error::DuplicateField),
    );
    let edit = fixture.update(
        edit,
        7,
        Change::RestoreField {
            field: "Fixture ID".into(),
        },
    );
    let field = edit.form.fields.last().unwrap();
    assert!(field.protected && field.value.as_str() == "Synthetic value");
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
            edit_group: None,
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
