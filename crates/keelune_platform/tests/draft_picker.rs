//! Exercise the public picker seam with the ordinary file capabilities only.
mod support;

use keelune_core::{
    Core, Effect, FileRequest, FileResult, Reply,
    draft::{
        AttachmentPickerReply, AttachmentPickerStatus, AttachmentState, CHUNK_BYTES, Error,
        Revision, Target,
    },
    workspace::Scope,
};
use keelune_platform::Platform;
use std::fs::OpenOptions;
use support::{Fixture, PASSWORD, entries};

fn setup() -> (Fixture, String, Revision) {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let id = fixture.open("/syn/a.kdbx");
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(3).unwrap().session;
    let entry = entries(&fixture.core, &session, &Scope::All)
        .unwrap()
        .remove(0);
    let draft = fixture
        .core
        .begin_draft(&session, Target::Existing(entry.id))
        .unwrap();
    (fixture, session, draft.revision)
}

#[test]
fn a_read_only_core_cannot_start_a_picker_even_with_a_well_formed_reference() {
    let mut fixture = Fixture::new();
    let id = fixture.open("/syn/a.kdbx");
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(3).unwrap().session;
    let revision =
        Revision::from_reference(&format!("{session}/00000000-0000-0000-0000-000000000000/0"))
            .unwrap();
    assert_eq!(
        fixture
            .core
            .pick_draft_attachment(&session, &revision, 1)
            .err(),
        Some(Error::Unavailable)
    );
}

fn take_request(reply: AttachmentPickerReply) -> (u64, FileRequest) {
    assert!(reply.status.is_none());
    let mut effects = reply.effects.into_iter();
    let Some(Effect::Access { token, request }) = effects.next() else {
        panic!("expected one file capability");
    };
    assert!(effects.next().is_none());
    (token, request)
}

fn chose(
    f: &mut Fixture,
    session: &str,
    revision: &Revision,
    operation: u64,
    path: &str,
    bytes: Vec<u8>,
) -> AttachmentPickerReply {
    f.platform.files.insert(path.to_owned(), bytes);
    f.platform.next_pick = Some(path.to_owned());
    let (token, FileRequest::PickOpenFile { extensions }) = take_request(
        f.core
            .pick_draft_attachment(session, revision, operation)
            .unwrap(),
    ) else {
        panic!("expected the system file picker")
    };
    assert!(extensions.is_empty());
    let selected = f.platform.pick_open_file(&[]).unwrap();
    f.core
        .report_draft_attachment(token, FileResult::Selected(Some(selected.into())))
}

fn transfer(f: &mut Fixture, reply: AttachmentPickerReply) -> (u64, String, String) {
    let (token, FileRequest::BeginAccess { reference }) = take_request(reply) else {
        panic!("expected access for the selected file")
    };
    let lease = f.platform.begin_access(&reference).unwrap();
    let (token, FileRequest::OpenFile { lease: opened }) = take_request(
        f.core
            .report_draft_attachment(token, FileResult::Lease(lease.clone())),
    ) else {
        panic!("expected the chosen file descriptor")
    };
    assert_eq!(opened, lease);
    (token, reference, lease)
}

fn deliver(f: &mut Fixture, token: u64, lease: &str) -> AttachmentPickerReply {
    let file = f.platform.open_fd(lease).unwrap();
    f.core.report_draft_attachment(
        token,
        FileResult::Opened {
            identity: f.platform.file_identity(&file).unwrap(),
            file: file.into(),
        },
    )
}

fn cleanup(f: &mut Fixture, reply: AttachmentPickerReply) -> Option<AttachmentPickerStatus> {
    f.run(Reply {
        effects: reply.effects,
        events: vec![],
    });
    reply.status
}

#[test]
fn accepts_chunks_then_holds_and_replaces_only_the_confirmed_duplicate() {
    let (mut f, session, revision) = setup();
    let original = f.platform.files["/syn/a.kdbx"].clone();
    let bytes = vec![0x42; CHUNK_BYTES * 2 + 3];
    let picked = chose(
        &mut f,
        &session,
        &revision,
        1,
        "/syn/log.txt",
        bytes.clone(),
    );
    let (token, reference, lease) = transfer(&mut f, picked);
    let reply = deliver(&mut f, token, &lease);
    let Some(AttachmentPickerStatus::Accepted(view)) = cleanup(&mut f, reply) else {
        panic!("expected an accepted draft revision")
    };
    assert_eq!(view.form.attachments.len(), 1);
    assert_eq!(view.form.attachments[0].size, bytes.len());
    assert_eq!(view.form.attachments[0].state, AttachmentState::Added);
    assert!(f.platform.resolve_reference(&reference).is_err());

    let same = chose(
        &mut f,
        &session,
        &view.revision,
        2,
        "/syn/log.txt",
        vec![1, 2],
    );
    assert!(same.effects.is_empty());
    let Some(AttachmentPickerStatus::ConfirmReplacement { token, name }) = same.status else {
        panic!("expected replacement prompt before opening file")
    };
    assert_eq!(name.as_str(), "log.txt");
    let cancel = f.core.decide_draft_attachment(token, false);
    assert!(cleanup(&mut f, cancel).is_none());
    let retained = f.core.resume_draft(&session).unwrap().unwrap();
    assert_eq!(retained.revision, view.revision);
    assert_eq!(retained.form.attachments[0].size, bytes.len());

    let same = chose(
        &mut f,
        &session,
        &view.revision,
        3,
        "/syn/log.txt",
        vec![1, 2],
    );
    let Some(AttachmentPickerStatus::ConfirmReplacement { token, .. }) = same.status else {
        panic!("expected replacement prompt")
    };
    let decided = f.core.decide_draft_attachment(token, true);
    let (token, _, lease) = transfer(&mut f, decided);
    let reply = deliver(&mut f, token, &lease);
    let Some(AttachmentPickerStatus::Accepted(replaced)) = cleanup(&mut f, reply) else {
        panic!("expected replacement in the draft")
    };
    assert_eq!(replaced.form.attachments.len(), 1);
    assert_eq!(replaced.form.attachments[0].size, 2);
    assert_eq!(
        replaced.form.attachments[0].state,
        AttachmentState::Replacement
    );
    assert!(f.platform.files["/syn/a.kdbx"] == original);
}

#[test]
fn failed_read_releases_resources_and_keeps_the_revision_available() {
    let (mut f, session, revision) = setup();
    let picked = chose(
        &mut f,
        &session,
        &revision,
        1,
        "/syn/fixture.txt",
        vec![1, 2],
    );
    let (token, reference, _) = transfer(&mut f, picked);
    let source = tempfile::NamedTempFile::new().unwrap();
    std::fs::write(source.path(), b"synthetic").unwrap();
    let file = OpenOptions::new().write(true).open(source.path()).unwrap();
    let failed = f.core.report_draft_attachment(
        token,
        FileResult::Opened {
            file,
            identity: None,
        },
    );
    assert!(matches!(
        cleanup(&mut f, failed),
        Some(AttachmentPickerStatus::ReadFailed(_))
    ));
    assert!(f.platform.resolve_reference(&reference).is_err());
    let preserved = f.core.resume_draft(&session).unwrap().unwrap();
    assert_eq!(preserved.revision, revision);
    assert!(preserved.form.attachments.is_empty());
    assert!(f.core.pick_draft_attachment(&session, &revision, 2).is_ok());
}

#[test]
fn a_late_selected_file_is_released_after_lock_without_opening_it() {
    let (mut f, session, revision) = setup();
    f.platform.files.insert("/syn/fixture.txt".into(), vec![1]);
    f.platform.next_pick = Some("/syn/fixture.txt".into());
    let (token, _) = take_request(
        f.core
            .pick_draft_attachment(&session, &revision, 1)
            .unwrap(),
    );
    let picked = f.platform.pick_open_file(&[]).unwrap();
    let reference = picked.reference.clone();
    f.run(f.core.lock());
    let late = f
        .core
        .report_draft_attachment(token, FileResult::Selected(Some(picked.into())));
    assert!(
        matches!(&late.effects[..], [Effect::ReleaseReference { reference: id }] if id == &reference)
    );
    assert!(cleanup(&mut f, late).is_none());
    assert!(f.platform.resolve_reference(&reference).is_err());
}
