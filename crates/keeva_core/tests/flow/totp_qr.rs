//! Synthetic TOTP setup flows cross only the public Core and platform boundaries.
use std::{collections::VecDeque, io::Cursor, path::Path, sync::Barrier};

use image::{DynamicImage, GrayImage, ImageFormat, Luma};
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
    db::{Value, fields},
};
use keeva_core::{
    AccessPhase, Core, DIAGNOSTICS_DIR_NAME, DiagnosticRecord, Effect, Event, FileError,
    ImageReadError, Outcome, Reply, Token, Zeroizing,
    draft::{
        self, DropContext, Revision, Target, Template, TotpPreview, TotpSetupError,
        TotpSetupSource, TotpSetupStatus,
    },
    save,
    workspace::Scope,
};
use qrcode::{Color, QrCode};

use super::support::{Fixture, PASSWORD, entries, run_effect};

const VAULT: &str = "/syn/totp.kdbx";
const IMAGE: &str = "/syn/totp.png";
const URI: &str = "otpauth://totp/Synthetic:account?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Synthetic&digits=8&period=60";
const OLD_URI: &str = "otpauth://totp/Original:account?secret=JBSWY3DPEHPK3PXP&issuer=Original";
const IMAGE_BYTES: u64 = 10 * 1024 * 1024;

fn text(value: &str) -> Zeroizing<String> {
    Zeroizing::new(value.to_owned())
}

fn fixture(existing_totp: bool, writable: bool) -> (Fixture, String) {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.version = DatabaseVersion::KDB4(1);
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic earlier title");
        entry.set_unprotected(fields::USERNAME, "Synthetic user");
        entry.set_protected(fields::PASSWORD, "Synthetic preserved password");
        entry.set_unprotected(fields::URL, "https://example.invalid/synthetic");
        entry.set_unprotected(fields::NOTES, "Synthetic preserved notes");
        entry.set_protected("Synthetic custom field", "Synthetic preserved custom value");
        if existing_totp {
            entry.set_protected("otp", OLD_URI);
        }
        entry.add_attachment("synthetic.bin", Value::unprotected(vec![7, 11, 13, 17]));
        entry.edit_tracking(|version| {
            version.set_unprotected(fields::TITLE, "Synthetic current title");
        });
    }
    let mut bytes = Zeroizing::new(Vec::new());
    db.save(&mut *bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    f.platform.add_file(VAULT, &bytes, writable);
    let id = f.open(VAULT);
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    (f, session)
}

fn existing_draft(f: &Fixture, session: &str) -> draft::View {
    let entry = entries(&f.core, session, &Scope::All).unwrap().remove(0);
    f.core
        .begin_draft(session, Target::Existing(entry.id))
        .unwrap()
}

fn new_draft(f: &Fixture, session: &str) -> draft::View {
    f.core
        .begin_draft(
            session,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap()
}

fn qr_image(value: &str) -> GrayImage {
    // This independent encoder is not the product decoder.
    let qr = QrCode::new(value.as_bytes()).expect("synthetic QR fixture");
    let scale = 6;
    let quiet = 4;
    let edge = (qr.width() + quiet * 2) * scale;
    GrayImage::from_fn(edge as u32, edge as u32, |x, y| {
        let x = x as usize / scale;
        let y = y as usize / scale;
        let dark = x >= quiet
            && y >= quiet
            && x < qr.width() + quiet
            && y < qr.width() + quiet
            && qr[(x - quiet, y - quiet)] == Color::Dark;
        Luma([if dark { 0 } else { 255 }])
    })
}

fn image_bytes(image: GrayImage, format: ImageFormat) -> Vec<u8> {
    let mut bytes = Cursor::new(Vec::new());
    DynamicImage::ImageLuma8(image)
        .write_to(&mut bytes, format)
        .unwrap();
    bytes.into_inner()
}

fn png(value: &str) -> Vec<u8> {
    image_bytes(qr_image(value), ImageFormat::Png)
}

fn pair_png(first: &str, second: &str) -> Vec<u8> {
    let first = qr_image(first);
    let second = qr_image(second);
    let gap = 48;
    let mut image = GrayImage::from_pixel(
        first.width() + second.width() + gap,
        first.height().max(second.height()),
        Luma([255]),
    );
    image::imageops::replace(&mut image, &first, 0, 0);
    image::imageops::replace(&mut image, &second, i64::from(first.width() + gap), 0);
    image_bytes(image, ImageFormat::Png)
}

#[derive(Default)]
struct Resources {
    discarded: Vec<String>,
    released: Vec<String>,
}

fn drive(f: &mut Fixture, reply: Reply, now: u64) -> (Vec<Event>, Resources) {
    // Record only public cleanup requests. The existing fake executes each capability.
    let mut events = reply.events;
    let mut effects = VecDeque::from(reply.effects);
    let mut resources = Resources::default();
    while let Some(effect) = effects.pop_front() {
        match &effect {
            Effect::DiscardHandle { handle } => resources.discarded.push(handle.clone()),
            Effect::ReleaseReference { reference } => resources.released.push(reference.clone()),
            _ => {}
        }
        if let Some(outcome) = run_effect(&f.core, &mut f.platform, effect).0 {
            let next = f.core.report(outcome, now);
            events.extend(next.events);
            effects.extend(next.effects);
        }
    }
    (events, resources)
}

fn preview(events: Vec<Event>) -> TotpPreview {
    let mut found = events.into_iter().filter_map(|event| match event {
        Event::TotpSetup(TotpSetupStatus::Preview(preview)) => Some(preview),
        _ => None,
    });
    let preview = found.next().expect("one public TOTP preview");
    assert!(found.next().is_none(), "one candidate per setup");
    preview
}

fn assert_failed(events: &[Event], source: TotpSetupSource, error: TotpSetupError) {
    assert!(
        events.iter().any(|event| matches!(event,
            Event::TotpSetup(TotpSetupStatus::Failed { source: actual_source, error: actual_error })
            if *actual_source == source && *actual_error == error
        )),
        "typed TOTP setup failure"
    );
    assert!(
        !events
            .iter()
            .any(|event| matches!(event, Event::TotpSetup(TotpSetupStatus::Preview(_)))),
        "failure must not publish a preview"
    );
}

fn assert_unchanged(f: &Fixture, session: &str, before: &draft::View, encrypted: &[u8]) {
    assert!(
        f.core.resume_draft(session).unwrap().as_ref() == Some(before),
        "setup must preserve the entire draft and revision"
    );
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(encrypted),
        "setup must not write the encrypted source"
    );
}

fn assert_image_released_once(f: &Fixture, resources: &Resources) {
    assert!(resources.released.len() == 1, "one image reference release");
    assert!(
        !f.platform.references().values().any(|path| path == IMAGE),
        "image reference must not remain held"
    );
}

fn only_effect(reply: Reply) -> Effect {
    let [effect] = reply.effects.try_into().expect("one atomic capability");
    effect
}

fn execute(f: &mut Fixture, effect: Effect) -> Outcome {
    run_effect(&f.core, &mut f.platform, effect)
        .0
        .expect("atomic receipt")
}

fn drop_context(session: &str, revision: &Revision) -> DropContext {
    DropContext::TotpSetup {
        session: session.to_owned(),
        target: keeva_core::DropTotpTarget::Draft(Some(revision.clone())),
    }
}

#[test]
fn c_02_manual_preview_does_not_change_draft_until_confirmed() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    let draft = new_draft(&f, &session);
    let preview = f
        .core
        .preview_draft_totp_manual(&session, Some(&draft.revision), text(URI), 119_999)
        .unwrap();
    assert!(
        preview.code.as_str() == "94287082",
        "C-02 independent RFC 6238 counter-one vector"
    );
    assert!(
        f.core.resume_draft(&session).unwrap().as_ref() == Some(&draft),
        "C-02 preview must not change the active draft"
    );
    let confirmed = f
        .core
        .confirm_draft_totp_candidate(&session, &draft.revision, 1, preview.candidate)
        .unwrap();
    assert!(
        confirmed.form.has_totp() && confirmed.dirty,
        "C-02 only confirmation updates draft"
    );
}

#[test]
fn c_02_all_sources_share_preview_confirmation_and_verified_save() {
    for existing_totp in [false, true] {
        for source in [
            TotpSetupSource::Manual,
            TotpSetupSource::PickImage,
            TotpSetupSource::DropImage,
            TotpSetupSource::ClipboardImage,
        ] {
            let (mut f, session) = fixture(existing_totp, true);
            let draft = existing_draft(&f, &session);
            let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
            let preview = match source {
                TotpSetupSource::Manual => f
                    .core
                    .preview_draft_totp_manual(&session, Some(&draft.revision), text(URI), 119_999)
                    .unwrap(),
                TotpSetupSource::PickImage => {
                    let path = if existing_totp {
                        "/syn/totp.JPEG"
                    } else {
                        "/syn/totp.jpg"
                    };
                    let jpeg = image_bytes(qr_image(URI), ImageFormat::Jpeg);
                    f.platform.add_file(path, &jpeg, false);
                    f.platform.set_next_open(Some(path));
                    let request = f
                        .core
                        .begin_draft_totp_pick_image(&session, Some(&draft.revision))
                        .unwrap();
                    assert!(
                        matches!(request.effects.as_slice(), [Effect::PickOpenFile { extensions, .. }]
                        if extensions == &["png", "jpg", "jpeg"]),
                        "C-02 image picker formats"
                    );
                    let (events, resources) = drive(&mut f, request, 119_999);
                    assert!(
                        resources.released.len() == 1,
                        "C-02 JPEG reference released once"
                    );
                    assert!(
                        !f.platform.references().values().any(|held| held == path),
                        "C-02 JPEG reference must not remain held"
                    );
                    preview(events)
                }
                TotpSetupSource::DropImage => {
                    f.platform.add_file(IMAGE, &png(URI), false);
                    let handle = f.platform.drop_handle(IMAGE);
                    let request = f
                        .core
                        .file_dropped_in_context(handle, drop_context(&session, &draft.revision));
                    let (events, resources) = drive(&mut f, request, 119_999);
                    assert_image_released_once(&f, &resources);
                    preview(events)
                }
                TotpSetupSource::ClipboardImage => {
                    f.platform.set_next_clipboard_image(Ok(png(URI)));
                    let request = f
                        .core
                        .begin_draft_totp_clipboard_image(&session, Some(&draft.revision))
                        .unwrap();
                    let (events, resources) = drive(&mut f, request, 119_999);
                    assert!(resources.released.is_empty() && resources.discarded.is_empty());
                    assert!(
                        f.platform.clipboard_image_requests() == [(4096, IMAGE_BYTES)],
                        "C-02 bounded clipboard image request"
                    );
                    preview(events)
                }
                TotpSetupSource::ScreenCapture
                | TotpSetupSource::PhotoImage
                | TotpSetupSource::CameraImage => unreachable!(),
            };
            assert!(
                preview.source == source
                    && preview.issuer.as_deref() == Some("Synthetic")
                    && preview.account.as_str() == "account",
                "C-02 shared safe projection"
            );
            assert!(
                preview.digits == 8 && preview.period == 60 && preview.valid_until_ms == 120_000,
                "C-02 configured digits and period"
            );
            assert!(
                preview.code.as_str() == "94287082",
                "C-02 RFC 6238 fixed vector"
            );
            assert!(
                preview.replaces_existing == existing_totp,
                "C-02 explicit replacement projection"
            );
            assert_unchanged(&f, &session, &draft, &original);
            let refreshed = f
                .core
                .refresh_draft_totp_preview(
                    &session,
                    Some(&draft.revision),
                    preview.candidate,
                    120_000,
                )
                .unwrap();
            // RFC 4226 appendix D, counter two, eight-digit truncation.
            assert!(
                refreshed.code.as_str() == "37359152" && refreshed.valid_until_ms == 180_000,
                "C-02 independent next-counter vector"
            );
            assert_unchanged(&f, &session, &draft, &original);
            let confirmed = f
                .core
                .confirm_draft_totp_candidate(&session, &draft.revision, 1, preview.candidate)
                .unwrap();
            assert!(
                confirmed.dirty
                    && confirmed.form.has_totp()
                    && confirmed.revision != draft.revision
            );
            assert!(
                confirmed.form.fields == draft.form.fields
                    && confirmed.form.attachments == draft.form.attachments,
                "C-02 confirmation changes only TOTP"
            );
            let retry = f
                .core
                .confirm_draft_totp_candidate(&session, &draft.revision, 1, preview.candidate)
                .unwrap();
            assert!(
                retry == confirmed,
                "C-02 accepted confirmation retry is idempotent"
            );
            assert!(
                f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
                "C-02 confirmation is memory-only"
            );
            let request = f
                .core
                .request_draft_save(&session, &confirmed.revision)
                .unwrap();
            let (events, _) = drive(&mut f, request, 120_000);
            assert!(
                events
                    .iter()
                    .any(|event| matches!(event, Event::Save(save::Event::Saved { .. }))),
                "C-02 regular save requires verified readback"
            );
            assert!(f.core.resume_draft(&session).unwrap().is_none());
            let saved = keeva_core::read(&f.platform.file_bytes(VAULT).unwrap(), PASSWORD).unwrap();
            let original = keeva_core::read(&original, PASSWORD).unwrap();
            let before = original.iter_all_entries().next().unwrap();
            let after = saved.iter_all_entries().next().unwrap();
            assert!(after.id() == before.id(), "C-02 preserve entry identity");
            for (field, value) in &before.fields {
                if field != "otp" {
                    assert!(
                        after.fields.get(field) == Some(value),
                        "C-02 preserve original field and protection"
                    );
                }
            }
            assert!(
                after.fields["otp"].get() == URI && after.fields["otp"].is_protected(),
                "C-02 save the confirmed protected configuration"
            );
            assert!(
                after
                    .attachment_by_name("synthetic.bin")
                    .unwrap()
                    .data
                    .get()
                    .as_slice()
                    == [7, 11, 13, 17],
                "C-02 preserve attachment bytes"
            );
            assert!(
                after.history.as_ref().unwrap().get_entries().len() == 2,
                "C-02 keep original history and one pre-edit snapshot"
            );
            assert!(
                after.historical(0).unwrap().fields == before.historical(0).unwrap().fields,
                "C-02 preserve original historical fields"
            );
            assert!(
                after
                    .historical(0)
                    .unwrap()
                    .attachment_by_name("synthetic.bin")
                    .unwrap()
                    .data
                    .get()
                    .as_slice()
                    == [7, 11, 13, 17],
                "C-02 preserve historical attachment"
            );
            let entry = entries(&f.core, &session, &Scope::All).unwrap().remove(0);
            let code = f
                .core
                .workspace_read_totp(&session, &entry.id, 119_999)
                .unwrap()
                .unwrap();
            assert!(
                code.code.as_str() == "94287082",
                "C-02 saved configuration is usable at Core boundary"
            );
        }
    }
}

#[test]
fn c_01_drop_routes_access_and_totp_setup_without_repurposing_the_file() {
    let mut access = Fixture::new();
    let handle = access.platform.drop_handle("/syn/a.kdbx");
    let request = access
        .core
        .file_dropped_in_context(handle, DropContext::Access);
    let (_, resources) = drive(&mut access, request, 0);
    assert!(
        access.core.access_view().phase == AccessPhase::Locked,
        "C-01 access drop selects a database"
    );
    assert!(resources.released.is_empty() && access.platform.references().len() == 1);

    let (mut f, session) = fixture(false, true);
    let draft = existing_draft(&f, &session);
    let target = f.core.access_view().target.unwrap().id;
    f.platform.add_file(IMAGE, &png(URI), false);
    let handle = f.platform.drop_handle(IMAGE);
    let request = f
        .core
        .file_dropped_in_context(handle, drop_context(&session, &draft.revision));
    let (events, resources) = drive(&mut f, request, 119_999);
    assert!(preview(events).source == TotpSetupSource::DropImage);
    assert!(
        f.core.access_view().target.unwrap().id == target,
        "C-01 TOTP drop must not switch databases"
    );
    assert_image_released_once(&f, &resources);
}

fn assert_rejected_drop(
    f: &mut Fixture,
    session: &str,
    revision: &Revision,
    error: TotpSetupError,
) {
    f.platform.add_file(IMAGE, &png(URI), false);
    let handle = f.platform.drop_handle(IMAGE);
    let request = f
        .core
        .file_dropped_in_context(handle.clone(), drop_context(session, revision));
    let (events, resources) = drive(f, request, 0);
    assert_failed(&events, TotpSetupSource::DropImage, error);
    assert!(
        resources.discarded == [handle],
        "C-01 rejected handle discarded exactly once"
    );
    assert!(
        resources.released.is_empty(),
        "C-01 rejection must not create a reference"
    );
}

#[test]
fn malformed_drop_revision_discards_handle_in_core() {
    for stopped in [false, true] {
        let (mut f, session) = fixture(false, true);
        let draft = existing_draft(&f, &session);
        let encrypted = f.platform.file_bytes(VAULT).unwrap().to_vec();
        if stopped {
            let shutdown = f.core.shutdown();
            drive(&mut f, shutdown, 0);
        }
        f.platform.add_file(IMAGE, &png(URI), false);
        let handle = f.platform.drop_handle(IMAGE);
        let request = f.core.file_dropped_in_context(
            handle.clone(),
            DropContext::TotpSetup {
                session: session.clone(),
                target: keeva_core::DropTotpTarget::Draft(None),
            },
        );
        assert!(
            matches!(request.effects.as_slice(), [Effect::DiscardHandle { handle: actual }]
                if actual == &handle),
            "malformed revision must only return the dropped handle"
        );
        assert!(request.events.len() == 1, "one typed failure event");
        let (events, resources) = drive(&mut f, request, 0);
        assert_failed(
            &events,
            TotpSetupSource::DropImage,
            if stopped {
                TotpSetupError::StaleSession
            } else {
                TotpSetupError::StaleRevision
            },
        );
        assert!(
            resources.discarded == [handle],
            "discard handle exactly once"
        );
        assert!(
            resources.released.is_empty(),
            "do not create an image reference"
        );
        if !stopped {
            assert_unchanged(&f, &session, &draft, &encrypted);
        } else {
            assert!(
                f.platform.file_bytes(VAULT).as_deref() == Some(encrypted.as_slice()),
                "stopped drop must not write the encrypted source"
            );
        }
    }
}

#[test]
fn c_01_drop_gates_readonly_busy_stale_revision_and_nonimage() {
    let (mut readonly, session) = fixture(false, false);
    let revision = Revision::from_reference(&format!("{session}/{}/0", uuid::Uuid::nil())).unwrap();
    assert_rejected_drop(&mut readonly, &session, &revision, TotpSetupError::ReadOnly);

    let (mut f, session) = fixture(false, true);
    let draft = existing_draft(&f, &session);
    let choosing = f
        .core
        .begin_draft_totp_pick_image(&session, Some(&draft.revision))
        .unwrap();
    assert_rejected_drop(&mut f, &session, &draft.revision, TotpSetupError::Busy);
    let cancel = f.core.cancel_draft_totp_setup(&session);
    drive(&mut f, cancel, 0);
    // A picker cancellation after setup cancellation must not cancel a later setup.
    let receipt = execute(&mut f, only_effect(choosing));
    let late = f.core.report(receipt, 0);
    assert!(late.events.is_empty());
    drive(&mut f, late, 0);
    let updated = f
        .core
        .update_draft(
            &session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::NOTES.into(),
                value: text("Synthetic unsaved notes"),
                edit_group: None,
            },
        )
        .unwrap();
    assert_rejected_drop(
        &mut f,
        &session,
        &draft.revision,
        TotpSetupError::StaleRevision,
    );
    assert_rejected_drop(
        &mut f,
        "stale-session",
        &updated.revision,
        TotpSetupError::StaleSession,
    );
    f.platform.add_file("/syn/nonimage.txt", &png(URI), false);
    let handle = f.platform.drop_handle("/syn/nonimage.txt");
    let request = f
        .core
        .file_dropped_in_context(handle, drop_context(&session, &updated.revision));
    let (events, resources) = drive(&mut f, request, 0);
    assert_failed(
        &events,
        TotpSetupSource::DropImage,
        TotpSetupError::UnsupportedFormat,
    );
    assert!(
        resources.released.len() == 1,
        "C-01 nonimage reference released once"
    );
    assert!(
        !f.platform
            .references()
            .values()
            .any(|path| path == "/syn/nonimage.txt")
    );
}

#[test]
fn c_01_save_block_rejects_setup_without_weakening_safe_save() {
    let (mut f, session) = fixture(true, true);
    let draft = existing_draft(&f, &session);
    let draft = f
        .core
        .update_draft(
            &session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::NOTES.into(),
                value: text("Synthetic unsaved notes"),
                edit_group: None,
            },
        )
        .unwrap();
    let save = f
        .core
        .request_draft_save(&session, &draft.revision)
        .unwrap();
    // Same synthetic bytes, different atomic file identity: the public safe-save contract blocks it.
    let bytes = f.platform.file_bytes(VAULT).unwrap().to_vec();
    f.platform.add_file(VAULT, &bytes, true);
    let (events, _) = drive(&mut f, save, 0);
    assert!(events.contains(&Event::Save(save::Event::Failed(
        save::Error::ExternalModification
    ))));
    assert!(f.core.save_block_kind() == Some(save::SaveBlockKind::ExternalModification));
    assert_rejected_drop(
        &mut f,
        &session,
        &draft.revision,
        TotpSetupError::SaveBlocked,
    );
    assert!(
        f.core
            .preview_draft_totp_manual(&session, Some(&draft.revision), text(URI), 0)
            .err()
            == Some(TotpSetupError::SaveBlocked)
    );
    assert_unchanged(&f, &session, &draft, &bytes);
}

#[test]
fn c_03_cancel_choosing_reading_and_preview_preserves_all_draft_input() {
    for stage in ["choosing", "reading", "preview"] {
        let (mut f, session) = fixture(true, true);
        let initial = existing_draft(&f, &session);
        let draft = f
            .core
            .update_draft(
                &session,
                &initial.revision,
                1,
                draft::Change::SetValue {
                    field: fields::NOTES.into(),
                    value: text("Synthetic unsaved notes"),
                    edit_group: None,
                },
            )
            .unwrap();
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        f.platform.add_file(IMAGE, &png(URI), false);
        let mut late = None;
        let mut released_before = 0;
        let candidate = match stage {
            "choosing" => {
                let request = f
                    .core
                    .begin_draft_totp_pick_image(&session, Some(&draft.revision))
                    .unwrap();
                f.platform.set_next_open(Some(IMAGE));
                late = Some(execute(&mut f, only_effect(request)));
                None
            }
            "reading" => {
                f.platform.set_next_open(Some(IMAGE));
                let request = f
                    .core
                    .begin_draft_totp_pick_image(&session, Some(&draft.revision))
                    .unwrap();
                let picked = execute(&mut f, only_effect(request));
                let read = f.core.report(picked, 0);
                late = Some(execute(&mut f, only_effect(read)));
                None
            }
            "preview" => {
                let preview = f
                    .core
                    .preview_draft_totp_manual(&session, Some(&draft.revision), text(URI), 0)
                    .unwrap();
                Some(preview.candidate)
            }
            _ => unreachable!(),
        };
        let cancel = f.core.cancel_draft_totp_setup(&session);
        let (events, resources) = drive(&mut f, cancel, 0);
        assert!(
            events
                .iter()
                .any(|event| matches!(event, Event::TotpSetup(TotpSetupStatus::Cancelled))),
            "C-03 explicit cancel terminal event"
        );
        released_before += resources.released.len();
        if let Some(late) = late {
            let reply = f.core.report(late, 0);
            assert!(
                reply.events.is_empty(),
                "C-03 cancelled receipt must not publish"
            );
            let (_, resources) = drive(&mut f, reply, 0);
            released_before += resources.released.len();
            assert!(
                released_before == 1,
                "C-03 cancelled image resource released exactly once"
            );
        }
        if let Some(candidate) = candidate {
            assert!(
                f.core
                    .refresh_draft_totp_preview(&session, Some(&draft.revision), candidate, 0)
                    .is_err(),
                "C-03 cancelled preview cannot refresh"
            );
            assert!(
                f.core
                    .confirm_draft_totp_candidate(&session, &draft.revision, 2, candidate)
                    .is_err(),
                "C-03 cancelled preview cannot apply"
            );
        }
        assert_unchanged(&f, &session, &draft, &original);
        assert!(!f.platform.references().values().any(|path| path == IMAGE));
        let second_cancel = f.core.cancel_draft_totp_setup(&session);
        assert!(
            second_cancel.effects.is_empty(),
            "C-03 cleanup must not repeat"
        );
    }
}

#[test]
fn c_03_decode_failures_keep_original_totp_fields_revision_and_image_resources() {
    let no_qr = image_bytes(GrayImage::from_pixel(80, 80, Luma([255])), ImageFormat::Png);
    let inputs = [
        (no_qr, TotpSetupError::NoQrFound),
        (
            png("https://example.invalid/plain"),
            TotpSetupError::NotOtpAuth,
        ),
        (png("JBSWY3DPEHPK3PXP"), TotpSetupError::NotOtpAuth),
        (
            png("otpauth://hotp/Synthetic:account?secret=JBSWY3DPEHPK3PXP&counter=0"),
            TotpSetupError::UnsupportedHotp,
        ),
        (pair_png(URI, OLD_URI), TotpSetupError::MultipleQrCodes),
        (
            png("otpauth://totp/Synthetic:account?secret=INVALID!"),
            TotpSetupError::InvalidConfig,
        ),
        (
            b"\x89PNG\r\n\x1a\ntruncated".to_vec(),
            TotpSetupError::InvalidImage,
        ),
        (
            b"synthetic unsupported bytes".to_vec(),
            TotpSetupError::UnsupportedFormat,
        ),
        (vec![0; IMAGE_BYTES as usize + 1], TotpSetupError::TooLarge),
    ];
    for (bytes, error) in inputs {
        let (mut f, session) = fixture(true, true);
        let draft = existing_draft(&f, &session);
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        f.platform.add_file(IMAGE, &bytes, false);
        f.platform.set_next_open(Some(IMAGE));
        let request = f
            .core
            .begin_draft_totp_pick_image(&session, Some(&draft.revision))
            .unwrap();
        let (events, resources) = drive(&mut f, request, 0);
        assert_failed(&events, TotpSetupSource::PickImage, error);
        assert_image_released_once(&f, &resources);
        assert_unchanged(&f, &session, &draft, &original);
        let next = f
            .core
            .preview_draft_totp_manual(&session, Some(&draft.revision), text(URI), 0)
            .unwrap();
        assert!(
            next.replaces_existing,
            "C-03 failed input leaves original configuration available"
        );
    }
}

#[test]
fn c_03_file_read_failure_preserves_draft_and_releases_reference_once() {
    let (mut f, session) = fixture(true, true);
    let draft = existing_draft(&f, &session);
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    f.platform.add_file(IMAGE, &png(URI), false);
    f.platform.set_next_open(Some(IMAGE));
    let request = f
        .core
        .begin_draft_totp_pick_image(&session, Some(&draft.revision))
        .unwrap();
    let picked = execute(&mut f, only_effect(request));
    let reading = f.core.report(picked, 0);
    f.platform
        .inject_file_failure(FileError::Io, "NSPOSIXErrorDomain", 5);
    let (events, resources) = drive(&mut f, reading, 0);
    assert_failed(
        &events,
        TotpSetupSource::PickImage,
        TotpSetupError::FileReadFailed,
    );
    assert_image_released_once(&f, &resources);
    assert_unchanged(&f, &session, &draft, &original);
}

#[test]
fn c_03_empty_clipboard_and_manual_invalid_configuration_preserve_draft() {
    let (mut f, session) = fixture(true, true);
    let draft = existing_draft(&f, &session);
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    let request = f
        .core
        .begin_draft_totp_clipboard_image(&session, Some(&draft.revision))
        .unwrap();
    let (events, resources) = drive(&mut f, request, 0);
    assert_failed(
        &events,
        TotpSetupSource::ClipboardImage,
        TotpSetupError::ClipboardEmpty,
    );
    assert!(resources.released.is_empty() && resources.discarded.is_empty());
    assert_unchanged(&f, &session, &draft, &original);
    assert!(
        f.core
            .preview_draft_totp_manual(&session, Some(&draft.revision), text("not a secret"), 0)
            .is_err()
    );
    assert_unchanged(&f, &session, &draft, &original);
}

#[derive(Clone, Copy)]
enum ReceiptStage {
    Picker,
    Reference,
    Read,
    Clipboard,
}

fn delayed_receipt(
    f: &mut Fixture,
    session: &str,
    revision: &Revision,
    stage: ReceiptStage,
) -> Outcome {
    f.platform.add_file(IMAGE, &png(URI), false);
    match stage {
        ReceiptStage::Picker => {
            f.platform.set_next_open(Some(IMAGE));
            let reply = f
                .core
                .begin_draft_totp_pick_image(session, Some(revision))
                .unwrap();
            execute(f, only_effect(reply))
        }
        ReceiptStage::Reference => {
            let handle = f.platform.drop_handle(IMAGE);
            let reply = f
                .core
                .file_dropped_in_context(handle, drop_context(session, revision));
            execute(f, only_effect(reply))
        }
        ReceiptStage::Read => {
            f.platform.set_next_open(Some(IMAGE));
            let reply = f
                .core
                .begin_draft_totp_pick_image(session, Some(revision))
                .unwrap();
            let picked = execute(f, only_effect(reply));
            let read = f.core.report(picked, 0);
            execute(f, only_effect(read))
        }
        ReceiptStage::Clipboard => {
            f.platform.set_next_clipboard_image(Ok(png(URI)));
            let reply = f
                .core
                .begin_draft_totp_clipboard_image(session, Some(revision))
                .unwrap();
            execute(f, only_effect(reply))
        }
    }
}

#[test]
fn c_04_late_picker_reference_read_and_clipboard_cannot_mutate_locked_or_switched_session() {
    for stage in [
        ReceiptStage::Picker,
        ReceiptStage::Reference,
        ReceiptStage::Read,
        ReceiptStage::Clipboard,
    ] {
        for switch in [false, true] {
            let (mut f, session) = fixture(true, true);
            let draft = existing_draft(&f, &session);
            let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
            let receipt = delayed_receipt(&mut f, &session, &draft.revision, stage);
            let locked = f.core.lock();
            let (_, cleanup) = drive(&mut f, locked, 0);
            let new = if switch {
                let id = f.open("/syn/a.kdbx");
                f.unlock(&id, PASSWORD);
                let session = f.core.workspace_start(3).unwrap().session;
                let draft = new_draft(&f, &session);
                Some((session, draft))
            } else {
                None
            };
            let reply = f.core.report(receipt, 119_999);
            assert!(
                reply.events.is_empty(),
                "C-04 old receipt cannot publish into current session"
            );
            let (_, late_cleanup) = drive(&mut f, reply, 119_999);
            let expected = usize::from(!matches!(stage, ReceiptStage::Clipboard));
            assert!(
                cleanup.released.len() + late_cleanup.released.len() == expected,
                "C-04 old image reference released exactly once"
            );
            assert!(!f.platform.references().values().any(|path| path == IMAGE));
            assert!(f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()));
            if let Some((session, draft)) = new {
                assert!(
                    f.core.resume_draft(&session).unwrap().as_ref() == Some(&draft),
                    "C-04 new draft retains its exact revision and input"
                );
            } else {
                assert!(
                    f.core.workspace_start(3).is_err(),
                    "C-04 late receipt cannot unlock"
                );
            }
        }
    }
}

#[test]
fn c_04_revision_change_revokes_late_receipt_and_preview_candidate() {
    for stage in [
        ReceiptStage::Picker,
        ReceiptStage::Reference,
        ReceiptStage::Read,
        ReceiptStage::Clipboard,
    ] {
        let (mut f, session) = fixture(true, true);
        let draft = existing_draft(&f, &session);
        let receipt = delayed_receipt(&mut f, &session, &draft.revision, stage);
        let updated = f
            .core
            .update_draft(
                &session,
                &draft.revision,
                1,
                draft::Change::SetValue {
                    field: fields::NOTES.into(),
                    value: text("Synthetic new revision"),
                    edit_group: None,
                },
            )
            .unwrap();
        let reply = f.core.report(receipt, 119_999);
        assert!(
            !reply
                .events
                .iter()
                .any(|event| matches!(event, Event::TotpSetup(TotpSetupStatus::Preview(_)))),
            "C-04 stale revision cannot publish a candidate"
        );
        drive(&mut f, reply, 119_999);
        assert!(f.core.resume_draft(&session).unwrap().as_ref() == Some(&updated));
        assert!(!f.platform.references().values().any(|path| path == IMAGE));
    }
    let (f, session) = fixture(true, true);
    let draft = existing_draft(&f, &session);
    let preview = f
        .core
        .preview_draft_totp_manual(&session, Some(&draft.revision), text(URI), 0)
        .unwrap();
    let updated = f
        .core
        .update_draft(
            &session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::NOTES.into(),
                value: text("Synthetic new revision"),
                edit_group: None,
            },
        )
        .unwrap();
    assert!(
        f.core
            .confirm_draft_totp_candidate(&session, &draft.revision, 2, preview.candidate)
            .is_err()
    );
    assert!(
        f.core
            .refresh_draft_totp_preview(&session, Some(&updated.revision), preview.candidate, 0)
            .is_err()
    );
    assert!(f.core.resume_draft(&session).unwrap().as_ref() == Some(&updated));
}

#[test]
fn c_05_cancelled_a_receipt_does_not_overwrite_or_cancel_b() {
    for stage in [
        ReceiptStage::Picker,
        ReceiptStage::Reference,
        ReceiptStage::Read,
        ReceiptStage::Clipboard,
    ] {
        let (mut f, session) = fixture(true, true);
        let draft = existing_draft(&f, &session);
        let a = delayed_receipt(&mut f, &session, &draft.revision, stage);
        let cancel = f.core.cancel_draft_totp_setup(&session);
        let (_, cleanup) = drive(&mut f, cancel, 0);
        f.platform.set_next_clipboard_image(Ok(png(OLD_URI)));
        let b = f
            .core
            .begin_draft_totp_clipboard_image(&session, Some(&draft.revision))
            .unwrap();
        let receipt_b = execute(&mut f, only_effect(b));
        let late_a = f.core.report(a, 119_999);
        assert!(
            late_a.events.is_empty(),
            "C-05 A cannot overwrite or cancel B"
        );
        let (_, late_cleanup) = drive(&mut f, late_a, 119_999);
        let expected = usize::from(!matches!(stage, ReceiptStage::Clipboard));
        assert!(
            cleanup.released.len() + late_cleanup.released.len() == expected,
            "C-05 A reference released exactly once"
        );
        let ready_b = f.core.report(receipt_b, 119_999);
        let b = preview(drive(&mut f, ready_b, 119_999).0);
        assert!(
            b.source == TotpSetupSource::ClipboardImage && b.issuer.as_deref() == Some("Original"),
            "C-05 B remains the active candidate"
        );
        let applied = f
            .core
            .confirm_draft_totp_candidate(&session, &draft.revision, 1, b.candidate)
            .unwrap();
        assert!(applied.form.has_totp());
    }
}

#[test]
fn c_06_screen_maps_seven_outcomes_and_uses_exact_atomic_parameters() {
    let cases = [
        (Ok(png(URI)), None),
        (
            Err(ImageReadError::PermissionDenied),
            Some(TotpSetupError::ScreenPermissionDenied),
        ),
        (Err(ImageReadError::Cancelled), None),
        (
            Err(ImageReadError::Unavailable),
            Some(TotpSetupError::ScreenUnavailable),
        ),
        (
            Err(ImageReadError::Failed),
            Some(TotpSetupError::FileReadFailed),
        ),
        (
            Err(ImageReadError::TooLarge),
            Some(TotpSetupError::TooLarge),
        ),
        (
            Err(ImageReadError::Unsupported),
            Some(TotpSetupError::UnsupportedPlatform),
        ),
    ];
    for (result, expected_error) in cases {
        let cancelled = matches!(result, Err(ImageReadError::Cancelled));
        let success = expected_error.is_none() && !cancelled;
        let (mut f, session) = fixture(!success, true);
        let draft = existing_draft(&f, &session);
        let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
        f.platform.set_next_screen_image(result);
        let request = f
            .core
            .begin_draft_totp_screen_capture(&session, Some(&draft.revision), Some(41))
            .unwrap();
        assert!(
            matches!(
                request.effects.as_slice(),
                [Effect::CaptureScreenImage {
                    display_id: Some(41),
                    exclude_self: true,
                    max_edge_px: 2560,
                    max_bytes: IMAGE_BYTES,
                    ..
                }]
            ),
            "C-06 bounded one-frame request excludes application windows"
        );
        let (events, resources) = drive(&mut f, request, 119_999);
        assert!(f.platform.screen_image_requests() == [(Some(41), true, 2560, IMAGE_BYTES)]);
        assert!(resources.released.is_empty() && resources.discarded.is_empty());
        assert_unchanged(&f, &session, &draft, &original);
        if let Some(error) = expected_error {
            assert_failed(&events, TotpSetupSource::ScreenCapture, error);
        } else if cancelled {
            assert!(
                events
                    .iter()
                    .any(|event| matches!(event, Event::TotpSetup(TotpSetupStatus::Cancelled))),
                "C-06 cancellation is not an error"
            );
        } else {
            let preview = preview(events);
            assert!(
                preview.source == TotpSetupSource::ScreenCapture
                    && preview.code.as_str() == "94287082",
                "C-06 screen uses shared image decoding and RFC 6238 preview"
            );
            assert!(
                !draft.form.has_totp(),
                "C-06 original draft has no configuration"
            );
            let confirmed = f
                .core
                .confirm_draft_totp_candidate(&session, &draft.revision, 1, preview.candidate)
                .unwrap();
            assert!(
                confirmed.form.has_totp() && confirmed.dirty,
                "C-06 screen confirmation installs TOTP only in the draft"
            );
            assert!(
                confirmed.form.fields == draft.form.fields
                    && confirmed.form.attachments == draft.form.attachments
                    && confirmed.form.tags == draft.form.tags,
                "C-06 screen confirmation preserves other draft input"
            );
            assert!(f.core.resume_draft(&session).unwrap().as_ref() == Some(&confirmed));
            assert!(
                f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
                "C-06 screen confirmation must not save the database"
            );
        }
    }
}

fn assert_no_sensitive_debug(payload: &str, secret: &str, account: &str, uri: &str, code: &str) {
    assert!(
        !payload.contains(secret)
            && !payload.contains(account)
            && !payload.contains(uri)
            && !payload.contains(code)
            && !payload.contains("otpauth://"),
        "C-17 diagnostics and Debug must redact configuration and live code"
    );
}

fn diagnostic_jsonl_files(dir: &Path) -> Vec<String> {
    let mut files = Vec::new();
    if let Ok(entries) = std::fs::read_dir(dir.join(DIAGNOSTICS_DIR_NAME)) {
        for entry in entries {
            let path = entry.unwrap().path();
            if path.is_file() {
                files.push(std::fs::read_to_string(path).unwrap());
            }
        }
    }
    files
}

#[test]
fn c_17_sensitive_configuration_image_and_live_code_never_enter_debug_or_diagnostics() {
    const SECRET: &str = "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP";
    const ACCOUNT: &str = "SYNTHETIC_TOTP_ACCOUNT_SENTINEL_17";
    let uri = Zeroizing::new(format!(
        "otpauth://totp/Synthetic:{ACCOUNT}?secret={SECRET}&issuer=Synthetic&digits=8&period=60"
    ));
    let (mut f, session) = fixture(false, true);
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let draft = existing_draft(&f, &session);
    f.platform.set_next_clipboard_image(Ok(png(&uri)));
    let request = f
        .core
        .begin_draft_totp_clipboard_image(&session, Some(&draft.revision))
        .unwrap();
    let receipt = execute(&mut f, only_effect(request));
    let receipt_debug = [format!("{receipt:?}"), format!("{receipt:#?}")];
    let reply = f.core.report(receipt, 119_999);
    let debug = [format!("{reply:?}"), format!("{reply:#?}")];
    let candidate = preview(reply.events);
    let live_code = Zeroizing::new(candidate.code.to_string());
    assert!(
        candidate.account.as_str() == ACCOUNT,
        "C-17 usable projection contains synthetic account"
    );
    for payload in receipt_debug.iter().chain(debug.iter()) {
        assert_no_sensitive_debug(payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    for payload in [
        format!("{candidate:?}"),
        format!("{candidate:#?}"),
        format!("{:?}", TotpSetupStatus::Preview(candidate.clone())),
        format!("{:#?}", TotpSetupStatus::Preview(candidate.clone())),
    ] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    let cancel = f.core.cancel_draft_totp_setup(&session);
    drive(&mut f, cancel, 119_999);

    f.platform.set_next_screen_image(Ok(png(&uri)));
    let request = f
        .core
        .begin_draft_totp_screen_capture(&session, Some(&draft.revision), Some(41))
        .unwrap();
    let receipt = execute(&mut f, only_effect(request));
    for payload in [format!("{receipt:?}"), format!("{receipt:#?}")] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    let reply = f.core.report(receipt, 119_999);
    for payload in [format!("{reply:?}"), format!("{reply:#?}")] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    let candidate = preview(reply.events);
    assert!(
        candidate.source == TotpSetupSource::ScreenCapture
            && candidate.account.as_str() == ACCOUNT
            && candidate.code == live_code,
        "C-17 screen projection remains usable without leaking through Debug"
    );
    for payload in [
        format!("{candidate:?}"),
        format!("{candidate:#?}"),
        format!("{:?}", TotpSetupStatus::Preview(candidate.clone())),
        format!("{:#?}", TotpSetupStatus::Preview(candidate.clone())),
    ] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    let cancel = f.core.cancel_draft_totp_setup(&session);
    drive(&mut f, cancel, 119_999);

    let candidate = f
        .core
        .preview_draft_totp_manual(&session, Some(&draft.revision), text(&uri), 119_999)
        .unwrap();
    assert!(
        candidate.source == TotpSetupSource::Manual
            && candidate.account.as_str() == ACCOUNT
            && candidate.code == live_code,
        "C-17 manual projection remains usable without leaking through Debug"
    );
    for payload in [
        format!("{candidate:?}"),
        format!("{candidate:#?}"),
        format!("{:?}", TotpSetupStatus::Preview(candidate.clone())),
        format!("{:#?}", TotpSetupStatus::Preview(candidate.clone())),
    ] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    let cancel = f.core.cancel_draft_totp_setup(&session);
    drive(&mut f, cancel, 119_999);
    let invalid_uri = Zeroizing::new(format!("{}&digits=7", uri.as_str()));
    let error = f
        .core
        .preview_draft_totp_manual(&session, Some(&draft.revision), text(&invalid_uri), 119_999)
        .expect_err("C-17 typed manual configuration error");
    assert!(error == TotpSetupError::InvalidConfig);
    let failed = TotpSetupStatus::Failed {
        source: TotpSetupSource::Manual,
        error,
    };
    for payload in [
        format!("{error:?}"),
        format!("{error:#?}"),
        format!("{failed:?}"),
        format!("{failed:#?}"),
    ] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }

    f.platform.set_next_screen_image(Ok(png(&invalid_uri)));
    let invalid = f
        .core
        .begin_draft_totp_screen_capture(&session, Some(&draft.revision), Some(41))
        .unwrap();
    let (events, _) = drive(&mut f, invalid, 119_999);
    assert_failed(
        &events,
        TotpSetupSource::ScreenCapture,
        TotpSetupError::InvalidConfig,
    );
    for event in &events {
        if let Event::TotpSetup(status) = event {
            for payload in [format!("{status:?}"), format!("{status:#?}")] {
                assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
            }
        }
    }
    for payload in [format!("{events:?}"), format!("{events:#?}")] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    f.platform.set_next_clipboard_image(Ok(png(&invalid_uri)));
    let invalid = f
        .core
        .begin_draft_totp_clipboard_image(&session, Some(&draft.revision))
        .unwrap();
    let (events, _) = drive(&mut f, invalid, 119_999);
    assert_failed(
        &events,
        TotpSetupSource::ClipboardImage,
        TotpSetupError::InvalidConfig,
    );
    for event in &events {
        if let Event::TotpSetup(status) = event {
            for payload in [format!("{status:?}"), format!("{status:#?}")] {
                assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
            }
        }
    }
    for payload in [format!("{events:?}"), format!("{events:#?}")] {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
    }
    let records = diagnostic_jsonl_files(f.dir.path());
    assert!(
        !records.is_empty(),
        "C-17 enabled diagnostics have persisted records"
    );
    for payload in records {
        assert_no_sensitive_debug(&payload, SECRET, ACCOUNT, &uri, &live_code);
        for line in payload.lines() {
            let _: DiagnosticRecord =
                serde_json::from_str(line).expect("C-17 diagnostic JSONL schema");
        }
    }
}

#[test]
fn c_18_concurrent_image_receipt_and_lock_cannot_restore_an_unlocked_candidate() {
    let (mut f, session) = fixture(true, true);
    let draft = existing_draft(&f, &session);
    let original = Zeroizing::new(f.platform.file_bytes(VAULT).unwrap().to_vec());
    f.platform.set_next_clipboard_image(Ok(png(URI)));
    let request = f
        .core
        .begin_draft_totp_clipboard_image(&session, Some(&draft.revision))
        .unwrap();
    let receipt = execute(&mut f, only_effect(request));
    let token: Token = match &receipt {
        Outcome::ClipboardImageRead { token, .. } => *token,
        _ => panic!("C-18 clipboard image receipt"),
    };
    let barrier = Barrier::new(2);
    let core: &Core = &f.core;
    let (decoding, locked) = std::thread::scope(|threads| {
        let decoding = threads.spawn(|| {
            barrier.wait();
            core.report(receipt, 119_999)
        });
        let locked = threads.spawn(|| {
            barrier.wait();
            core.lock()
        });
        (decoding.join().unwrap(), locked.join().unwrap())
    });
    // Scheduling may finish decoding before lock. Any returned candidate is nevertheless revoked.
    for event in &decoding.events {
        if let Event::TotpSetup(TotpSetupStatus::Preview(preview)) = event {
            assert!(
                f.core
                    .confirm_draft_totp_candidate(&session, &draft.revision, 1, preview.candidate)
                    .is_err(),
                "C-18 no candidate accepted after lock"
            );
        }
    }
    drive(&mut f, locked, 119_999);
    drive(&mut f, decoding, 119_999);
    assert!(
        f.core.access_view().phase == AccessPhase::Locked && f.core.workspace_start(3).is_err(),
        "C-18 final state remains locked"
    );
    let late = f.core.report(
        Outcome::ClipboardImageRead {
            token,
            result: Ok(Zeroizing::new(png(URI))),
        },
        120_000,
    );
    assert!(
        late.events.is_empty(),
        "C-18 a receipt delivered after lock cannot publish"
    );
    drive(&mut f, late, 120_000);
    assert!(
        f.platform.file_bytes(VAULT).as_deref() == Some(original.as_slice()),
        "C-18 locking never saves candidate data"
    );
}

#[test]
fn mobile_photo_and_camera_capture_decode_preview_map_errors_and_revoke_on_lock() {
    let (mut f, session) = fixture(false, true);
    let draft = existing_draft(&f, &session);

    f.platform.set_next_photo_image(Ok(png(URI)));
    let photo = f
        .core
        .begin_draft_totp_photo_image(&session, Some(&draft.revision))
        .unwrap();
    let (events, _) = drive(&mut f, photo, 119_999);
    let picked = preview(events);
    assert_eq!(picked.source, TotpSetupSource::PhotoImage);
    assert_eq!(picked.digits, 8);
    assert_eq!(picked.period, 60);

    f.platform
        .set_next_photo_image(Err(ImageReadError::Cancelled));
    let cancelled = f
        .core
        .begin_draft_totp_photo_image(&session, Some(&draft.revision))
        .unwrap();
    let (events, _) = drive(&mut f, cancelled, 119_999);
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::TotpSetup(TotpSetupStatus::Cancelled)))
    );

    for (err, expected) in [
        (
            ImageReadError::PermissionDenied,
            TotpSetupError::ScreenPermissionDenied,
        ),
        (ImageReadError::TooLarge, TotpSetupError::TooLarge),
        (
            ImageReadError::Unsupported,
            TotpSetupError::UnsupportedPlatform,
        ),
        (
            ImageReadError::Unavailable,
            TotpSetupError::ScreenUnavailable,
        ),
    ] {
        f.platform.set_next_camera_image(Err(err));
        let failed = f
            .core
            .begin_draft_totp_camera_image(&session, Some(&draft.revision))
            .unwrap();
        let (events, _) = drive(&mut f, failed, 119_999);
        assert_failed(&events, TotpSetupSource::CameraImage, expected);
    }

    f.platform.set_next_camera_image(Ok(png(URI)));
    let camera = f
        .core
        .begin_draft_totp_camera_image(&session, Some(&draft.revision))
        .unwrap();
    let (events, _) = drive(&mut f, camera, 119_999);
    let captured = preview(events);
    assert_eq!(captured.source, TotpSetupSource::CameraImage);

    let lock_reply = f.core.lock();
    drive(&mut f, lock_reply, 120_000);
    assert!(
        f.core
            .confirm_draft_totp_candidate(&session, &draft.revision, 1, captured.candidate)
            .is_err()
    );
}

#[test]
fn totp_pick_and_drop_with_missing_display_name_decodes_valid_png_and_rejects_nonimage_by_bytes() {
    let (mut f, session) = fixture(false, true);
    f.platform.set_omit_display_name(true);
    let draft = new_draft(&f, &session);

    // Valid PNG without OS display_name succeeds via magic-byte check + qr::decode.
    f.platform.add_file("/syn/opaque-qr.png", &png(URI), false);
    f.platform.set_next_open(Some("/syn/opaque-qr.png"));
    let pick_ok = f
        .core
        .begin_draft_totp_pick_image(&session, Some(&draft.revision))
        .unwrap();
    let (events, resources) = drive(&mut f, pick_ok, 119_999);
    assert_eq!(resources.released.len(), 1);
    let picked = preview(events);
    assert_eq!(picked.account, "account");

    // Non-image bytes without OS display_name still fail with UnsupportedFormat and release reference.
    f.platform
        .add_file("/syn/opaque-text", b"not an image", false);
    let handle = f.platform.drop_handle("/syn/opaque-text");
    let drop_bad = f
        .core
        .file_dropped_in_context(handle, drop_context(&session, &draft.revision));
    let (bad_events, bad_resources) = drive(&mut f, drop_bad, 119_999);
    assert_eq!(bad_resources.released.len(), 1);
    assert_failed(
        &bad_events,
        TotpSetupSource::DropImage,
        TotpSetupError::UnsupportedFormat,
    );
}
