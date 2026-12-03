use super::*;
use crate::session::generator;

fn text(value: &str) -> Zeroizing<String> {
    Zeroizing::new(value.to_owned())
}

fn existing(fixture: &Fixture, id: EntryId) -> View {
    fixture
        .core
        .begin_draft(
            SESSION,
            Target::Existing(format!("{SESSION}/{}", id.uuid())),
        )
        .unwrap()
}

#[test]
fn replacing_and_removing_attachments_writes_one_history_snapshot() {
    let mut database = source();
    let id = {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic account");
        entry.add_attachment("same.bin", Value::unprotected(vec![1, 2, 3]));
        entry.add_attachment("remove.bin", Value::unprotected(vec![4, 5, 6]));
        entry.id()
    };
    let fixture = Fixture::new(&database);
    let core = &fixture.core;
    let edit = existing(&fixture, id);
    let size = CHUNK_BYTES + 3;
    assert_eq!(
        core.begin_draft_attachment(SESSION, &edit.revision, text("same.bin"), size, false),
        Err(Error::AttachmentReplacementRequired),
    );
    assert_eq!(
        core.begin_draft_attachment(SESSION, &edit.revision, text("../unsafe"), 0, false),
        Err(Error::InvalidAttachmentName),
    );
    let cancelled = core
        .begin_draft_attachment(SESSION, &edit.revision, text("same.bin"), size, true)
        .unwrap();
    core.cancel_draft_attachment(SESSION, &cancelled).unwrap();
    let edit = core.resume_draft(SESSION).unwrap().unwrap();
    assert!(
        edit.form
            .attachments
            .iter()
            .all(|item| item.state == AttachmentState::Saved)
    );
    assert!(!edit.dirty);

    let upload = core
        .begin_draft_attachment(SESSION, &edit.revision, text("same.bin"), size, true)
        .unwrap();
    let tail = vec![7; 3];
    assert_eq!(
        core.append_draft_attachment_chunk(
            SESSION,
            &upload,
            CHUNK_BYTES,
            Zeroizing::new(tail.clone())
        ),
        Err(Error::InvalidAttachmentChunk),
    );
    core.append_draft_attachment_chunk(SESSION, &upload, 0, Zeroizing::new(vec![6; CHUNK_BYTES]))
        .unwrap();
    assert_eq!(
        core.finish_draft_attachment(SESSION, &upload, 1).err(),
        Some(Error::InvalidAttachmentChunk)
    );
    core.append_draft_attachment_chunk(SESSION, &upload, CHUNK_BYTES, Zeroizing::new(tail))
        .unwrap();
    let done = core.finish_draft_attachment(SESSION, &upload, 1).unwrap();
    assert_eq!(
        core.finish_draft_attachment(SESSION, &upload, 1)
            .unwrap()
            .revision,
        done.revision
    );
    let replaced = done
        .form
        .attachments
        .iter()
        .find(|item| item.name.as_str() == "same.bin")
        .unwrap();
    assert_eq!(replaced.state, AttachmentState::Replacement);
    assert_eq!(replaced.size, size);
    let undone = fixture.update(done, 2, Change::Undo);
    assert!(!undone.dirty && undone.can_redo);
    assert!(
        undone
            .form
            .attachments
            .iter()
            .all(|item| item.state == AttachmentState::Saved)
    );
    let done = fixture.update(undone, 3, Change::Redo);
    let done = fixture.update(done, 4, Change::RemoveAttachment("remove.bin".into()));
    let restored = fixture.update(done, 5, Change::Undo);
    assert!(
        restored
            .form
            .attachments
            .iter()
            .any(|item| item.name.as_str() == "remove.bin")
    );
    let done = fixture.update(restored, 6, Change::Redo);
    let done = fixture.update(done, 7, title("Revised synthetic account"));
    let candidate = fixture.prepare(&done.revision).unwrap();
    let reopened = fixture.read_candidate(&candidate);
    let entry = reopened.entry(id).unwrap();
    assert!(entry.fields[fields::TITLE].get() == "Revised synthetic account");
    assert!(entry.attachment_by_name("remove.bin").is_none());
    let replacement = entry.attachment_by_name("same.bin").unwrap();
    let bytes = replacement.data.get();
    assert_eq!(bytes.len(), size);
    assert!(bytes[..CHUNK_BYTES].iter().all(|&byte| byte == 6));
    assert!(bytes[CHUNK_BYTES..].iter().all(|&byte| byte == 7));
    assert_eq!(entry.history.as_ref().unwrap().get_entries().len(), 1);
    let prior = entry.historical(0).unwrap();
    assert!(
        prior
            .attachment_by_name("same.bin")
            .unwrap()
            .data
            .get()
            .as_slice()
            == [1, 2, 3]
    );
    assert!(prior.attachment_by_name("remove.bin").is_some());
    let original = Database::open(&mut fixture.bytes.as_slice(), fixture.key.clone()).unwrap();
    assert!(
        original
            .entry(id)
            .unwrap()
            .attachment_by_name("remove.bin")
            .is_some()
    );

    core.discard_draft(SESSION, &done.revision).unwrap();
    let from_original = existing(&fixture, id);
    assert!(!from_original.dirty);
    assert!(
        from_original
            .form
            .attachments
            .iter()
            .all(|item| item.state == AttachmentState::Saved)
    );
}

#[test]
fn locking_discards_draft_and_all_staged_attachments() {
    let fixture = Fixture::new(&source());
    let core = &fixture.core;
    let empty = core
        .begin_draft(
            SESSION,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    let edit = fixture.update(empty, 1, title("New synthetic record"));
    let upload = core
        .begin_draft_attachment(SESSION, &edit.revision, text("kept.bin"), 2, false)
        .unwrap();
    core.append_draft_attachment_chunk(SESSION, &upload, 0, Zeroizing::new(vec![1, 3]))
        .unwrap();
    let accepted = core.finish_draft_attachment(SESSION, &upload, 2).unwrap();
    let partial = core
        .begin_draft_attachment(
            SESSION,
            &accepted.revision,
            text("partial.bin"),
            CHUNK_BYTES + 1,
            false,
        )
        .unwrap();
    core.append_draft_attachment_chunk(SESSION, &partial, 0, Zeroizing::new(vec![5; CHUNK_BYTES]))
        .unwrap();
    let _ = core.lock();
    assert_eq!(
        core.finish_draft_attachment(SESSION, &partial, 3).err(),
        Some(Error::StaleSession)
    );
    let reopened = "synthetic-reopened-workspace";
    fixture.authenticate(reopened);
    assert!(core.resume_draft(reopened).unwrap().is_none());
    assert_eq!(
        core.finish_draft_attachment(reopened, &partial, 3).err(),
        Some(Error::StaleSession)
    );
    let draft = accepted.revision.draft;
    let blob = accepted.form.attachments[0].blob.unwrap();
    core.with(|state| {
        let unlocked = state.unlocked.as_ref().unwrap();
        assert!(!unlocked.drafts.has_draft());
        assert!(!unlocked.drafts.uploads.has_pending(draft));
        assert!(unlocked.drafts.uploads.open_chunk(draft, blob, 0).is_err());
        assert!(!unlocked.database.iter_all_entries().any(|entry| {
            entry
                .fields
                .get(fields::TITLE)
                .is_some_and(|title| title.get() == "New synthetic record")
        }));
    });
    assert!(
        core.begin_draft(
            reopened,
            Target::New {
                template: Template::Login,
                group: None
            }
        )
        .is_ok()
    );
}

#[test]
fn branching_from_undo_releases_an_attachment_kept_only_for_redo() {
    let fixture = Fixture::new(&source());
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
    let upload = core
        .begin_draft_attachment(SESSION, &initial.revision, text("branch.bin"), 1, false)
        .unwrap();
    core.append_draft_attachment_chunk(SESSION, &upload, 0, Zeroizing::new(vec![1]))
        .unwrap();
    let edit = core.finish_draft_attachment(SESSION, &upload, 1).unwrap();
    let draft = edit.revision.draft;
    let blob = edit.form.attachments[0].blob.unwrap();
    let retained = || {
        core.with(|state| {
            state
                .unlocked
                .as_ref()
                .unwrap()
                .drafts
                .uploads
                .open_chunk(draft, blob, 0)
                .is_ok()
        })
    };
    let edit = fixture.update(edit, 2, Change::Undo);
    assert!(edit.can_redo && edit.form.attachments.is_empty());
    assert!(retained());
    let edit = fixture.update(edit, 3, title("Synthetic branch"));
    assert!(!edit.can_redo);
    assert!(!retained());
}

#[test]
fn totp_changes_are_protected_and_only_replace_recognized_configuration() {
    const FIRST: &str = "otpauth://totp/Fixture?secret=JBSWY3DPEHPK3PXP";
    const SECOND: &str = "otpauth://totp/Fixture?secret=GEZDGNBVGY3TQOJQ&digits=8";
    let mut database = source();
    let (id, unknown) = {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic account");
        entry.set_unprotected(totp::FIELD, FIRST);
        entry.set_protected("TOTP Seed", "Unrecognized legacy value");
        let known = entry.id();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic legacy record");
        entry.set_protected(totp::FIELD, "Unrecognized legacy value");
        (known, entry.id())
    };
    let fixture = Fixture::new(&database);
    let core = &fixture.core;
    let edit = existing(&fixture, id);
    assert!(edit.form.has_totp());
    assert!(
        edit.form
            .fields
            .iter()
            .all(|field| !reserved(field.name.as_str()))
    );
    assert_eq!(
        core.update_draft(SESSION, &edit.revision, 1, Change::SetTotp(text("invalid")))
            .err(),
        Some(Error::InvalidTotp)
    );
    let edit = fixture.update(edit, 1, Change::SetTotp(text(SECOND)));
    let encoded_form = serde_json::to_string(&edit.form).unwrap();
    assert!(!encoded_form.contains("otpauth://"));
    let candidate = fixture.prepare(&edit.revision).unwrap();
    let saved = fixture.read_candidate(&candidate);
    let entry = saved.entry(id).unwrap();
    assert!(entry.fields[totp::FIELD].get() == SECOND);
    assert!(entry.fields[totp::FIELD].is_protected());
    assert!(entry.fields["TOTP Seed"].get() == "Unrecognized legacy value");
    let raw = fixture.update(edit, 2, Change::SetTotp(text(" jbsw y3dp\n ehpk 3pxp ")));
    let saved = fixture.read_candidate(&fixture.prepare(&raw.revision).unwrap());
    assert!(
        saved.entry(id).unwrap().fields[totp::FIELD].get()
            == "otpauth://totp/Keelune?secret=JBSWY3DPEHPK3PXP"
    );
    let edit = fixture.update(raw, 3, Change::RemoveTotp);
    assert!(!edit.form.has_totp());
    let edit = fixture.update(edit, 4, Change::Undo);
    assert!(edit.form.has_totp());
    let reopened = fixture.read_candidate(&fixture.prepare(&edit.revision).unwrap());
    assert!(
        reopened.entry(id).unwrap().fields[totp::FIELD].get()
            == "otpauth://totp/Keelune?secret=JBSWY3DPEHPK3PXP"
    );
    let edit = fixture.update(edit, 5, Change::Redo);
    let removed = fixture.read_candidate(&fixture.prepare(&edit.revision).unwrap());
    let removed = removed.entry(id).unwrap();
    assert!(!removed.fields.contains_key(totp::FIELD));
    assert!(removed.fields.contains_key("TOTP Seed"));
    assert!(removed.historical(0).unwrap().fields[totp::FIELD].get() == FIRST);
    core.discard_draft(SESSION, &edit.revision).unwrap();

    let edit = existing(&fixture, unknown);
    assert!(!edit.form.has_totp());
    assert_eq!(
        core.update_draft(SESSION, &edit.revision, 3, Change::SetTotp(text(SECOND)))
            .err(),
        Some(Error::UnrecognizedTotp)
    );
    let edit = fixture.update(edit, 4, Change::RemoveTotp);
    assert!(!edit.dirty);
    let edit = fixture.update(edit, 5, title("Legacy value retained"));
    let saved = fixture.read_candidate(&fixture.prepare(&edit.revision).unwrap());
    assert!(saved.entry(unknown).unwrap().fields[totp::FIELD].get() == "Unrecognized legacy value");
}

#[test]
fn generated_password_cannot_fill_a_later_draft_revision() {
    let fixture = Fixture::new(&source());
    let core = &fixture.core;
    let dir = tempfile::tempdir().unwrap();
    core.start(dir.path().into());
    let draft = core
        .begin_draft(
            SESSION,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    let candidate = core
        .generator_generate(
            Some(SESSION),
            generator::Request::Phrase {
                words: 6,
                separator: generator::Separator::Hyphen,
            },
        )
        .unwrap();
    let edited = fixture.update(draft, 1, title("Updated draft"));
    assert_eq!(
        core.fill_draft_password(SESSION, &edited.revision, 2, candidate.id)
            .err(),
        Some(Error::GeneratorCandidateExpired)
    );
}

#[test]
fn password_generator_only_fills_after_confirmation_and_accepts_exact_retry() {
    let fixture = Fixture::new(&source());
    let core = &fixture.core;
    let dir = tempfile::tempdir().unwrap();
    core.start(dir.path().into());
    let edit = core
        .begin_draft(
            SESSION,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    let request = || generator::Request::Phrase {
        words: 6,
        separator: generator::Separator::Hyphen,
    };
    let standalone = core.generator_generate(None, request()).unwrap();
    assert_eq!(
        core.fill_draft_password(SESSION, &edit.revision, 1, standalone.id)
            .err(),
        Some(Error::GeneratorCandidateExpired)
    );
    let cancelled = core.generator_generate(Some(SESSION), request()).unwrap();
    core.generator_discard(Some(SESSION), cancelled.id);
    assert_eq!(
        core.fill_draft_password(SESSION, &edit.revision, 1, cancelled.id)
            .err(),
        Some(Error::GeneratorCandidateExpired)
    );
    assert!(!core.resume_draft(SESSION).unwrap().unwrap().dirty);

    let approved = core.generator_generate(Some(SESSION), request()).unwrap();
    let filled = core
        .fill_draft_password(SESSION, &edit.revision, 2, approved.id)
        .unwrap();
    let retry = core
        .fill_draft_password(SESSION, &edit.revision, 2, approved.id)
        .unwrap();
    assert_eq!(retry.revision, filled.revision);
    assert_eq!(
        core.fill_draft_password(SESSION, &filled.revision, 3, approved.id)
            .err(),
        Some(Error::GeneratorCandidateExpired)
    );
    let undone = fixture.update(filled, 4, Change::Undo);
    assert!(!undone.dirty && undone.can_redo);
    let filled = fixture.update(undone, 5, Change::Redo);
    let done = fixture.update(filled, 6, title("Generated account"));
    let saved = fixture.read_candidate(&fixture.prepare(&done.revision).unwrap());
    let entry = saved
        .entry(EntryId::from_uuid(done.revision.draft))
        .unwrap();
    assert!(entry.fields[fields::PASSWORD].get().as_str() == approved.value.as_str());
    assert!(entry.fields[fields::PASSWORD].is_protected());
}
