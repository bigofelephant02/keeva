//! Draft-bound, memory-only TOTP candidates and revocable image reads.
use std::fmt;

use super::{Error, Revision, Transition, View, authorized_mut, digest};
use crate::session::{Core, Event, Reply, State};
use crate::totp::{self, qr};
use keeva_platform::{Effect, FileError, FileSelection, ImageReadError, Outcome, Token};
use zeroize::Zeroizing;

const IMAGE_MAX_BYTES: u64 = 10 * 1024 * 1024;
const CLIPBOARD_IMAGE_MAX_EDGE_PX: u32 = 4096;
const SCREEN_CAPTURE_MAX_EDGE_PX: u32 = 2560;
const PICK_IMAGE_EXTENSIONS: &[&str] = &["png", "jpg", "jpeg"];

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DropTotpTarget {
    NewEntry,
    Draft(Option<Revision>),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DropContext {
    Access,
    TotpSetup {
        session: String,
        target: DropTotpTarget,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum SetupTarget {
    Draft(Revision),
    NewEntry { session: String },
}

impl SetupTarget {
    fn from_option(session: &str, revision: Option<&Revision>) -> Self {
        match revision {
            Some(revision) => Self::Draft(revision.clone()),
            None => Self::NewEntry {
                session: session.to_owned(),
            },
        }
    }

    fn session(&self) -> &str {
        match self {
            Self::Draft(revision) => revision.session(),
            Self::NewEntry { session } => session,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TotpSetupSource {
    Manual,
    PickImage,
    DropImage,
    ClipboardImage,
    ScreenCapture,
    PhotoImage,
    CameraImage,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TotpSetupError {
    StaleSession,
    StaleRevision,
    NoDraft,
    ReadOnly,
    Busy,
    SaveBlocked,
    UnrecognizedTotp,
    ClipboardEmpty,
    ScreenPermissionDenied,
    ScreenUnavailable,
    UnsupportedPlatform,
    FileReadFailed,
    TooLarge,
    UnsupportedFormat,
    InvalidImage,
    NoQrFound,
    NotOtpAuth,
    UnsupportedHotp,
    MultipleQrCodes,
    InvalidConfig,
}

#[derive(Clone, PartialEq, Eq)]
pub struct TotpPreview {
    pub candidate: Token,
    pub source: TotpSetupSource,
    pub issuer: Option<String>,
    pub account: String,
    pub digits: u8,
    pub period: u32,
    pub code: Zeroizing<String>,
    pub valid_until_ms: i64,
    pub replaces_existing: bool,
}

impl fmt::Debug for TotpPreview {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TotpPreview").finish_non_exhaustive()
    }
}

#[derive(PartialEq, Eq)]
pub enum TotpSetupStatus {
    Preview(TotpPreview),
    Cancelled,
    Failed {
        source: TotpSetupSource,
        error: TotpSetupError,
    },
}

impl fmt::Debug for TotpSetupStatus {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Preview(_) => f.write_str("Preview"),
            Self::Cancelled => f.write_str("Cancelled"),
            Self::Failed { source, error } => f
                .debug_struct("Failed")
                .field("source", source)
                .field("error", error)
                .finish(),
        }
    }
}

pub(in crate::session) struct PendingTotpSetup {
    id: Token,
    token: Token,
    epoch: u64,
    snapshot: Token,
    target: SetupTarget,
    source: TotpSetupSource,
    phase: Phase,
}

enum Phase {
    ChoosingFile,
    ResolvingDrop,
    ReadingFile {
        reference: String,
    },
    ReadingClipboard,
    CapturingScreen,
    PickingPhoto,
    CapturingCamera,
    Decoding,
    Preview {
        candidate: Token,
        uri: Zeroizing<String>,
        issuer: Option<String>,
        account: String,
        digits: u8,
        period: u32,
        replaces_existing: bool,
    },
}

impl PendingTotpSetup {
    pub(super) fn has_reading_reference(&self) -> bool {
        matches!(self.phase, Phase::ReadingFile { .. })
    }

    pub(in crate::session) fn retains(&self, reference: &str) -> bool {
        matches!(&self.phase, Phase::ReadingFile { reference: held } if held == reference)
    }

    pub(in crate::session) fn cleanup(self) -> Option<String> {
        match self.phase {
            Phase::ReadingFile { reference } => Some(reference),
            _ => None,
        }
    }

    pub(in crate::session) fn receipt_token(&self) -> Option<Token> {
        matches!(
            self.phase,
            Phase::ChoosingFile
                | Phase::ResolvingDrop
                | Phase::ReadingFile { .. }
                | Phase::ReadingClipboard
                | Phase::CapturingScreen
                | Phase::PickingPhoto
                | Phase::CapturingCamera
        )
        .then_some(self.token)
    }

    pub(in crate::session) fn is_busy(&self) -> bool {
        !matches!(self.phase, Phase::Preview { .. })
    }
}

fn draft_error(error: Error) -> TotpSetupError {
    match error {
        Error::StaleSession => TotpSetupError::StaleSession,
        Error::NoDraft => TotpSetupError::NoDraft,
        Error::StaleRevision | Error::BaseChanged => TotpSetupError::StaleRevision,
        Error::Unavailable => TotpSetupError::ReadOnly,
        Error::Busy => TotpSetupError::Busy,
        Error::UnrecognizedTotp => TotpSetupError::UnrecognizedTotp,
        _ => TotpSetupError::InvalidConfig,
    }
}

fn validate_totp_target(
    state: &State,
    session: &str,
    target: &SetupTarget,
    check_busy: bool,
) -> Result<bool, TotpSetupError> {
    if state.access.stopped {
        return Err(TotpSetupError::StaleSession);
    }
    let unlocked = state
        .unlocked
        .as_ref()
        .filter(|unlocked| unlocked.workspace == session)
        .ok_or(TotpSetupError::StaleSession)?;
    if target.session() != session {
        return Err(TotpSetupError::StaleSession);
    }
    let auth = unlocked
        .draft_auth
        .as_ref()
        .ok_or(TotpSetupError::ReadOnly)?;
    if state.active_save_block().is_some() {
        return Err(TotpSetupError::SaveBlocked);
    }
    state.ensure_draft_idle(session).map_err(draft_error)?;
    let replaces_existing = match target {
        SetupTarget::Draft(revision) => {
            let form = &unlocked
                .drafts
                .current_record(session, auth, revision)
                .map_err(draft_error)?
                .payload
                .form;
            form.ensure_totp_editable().map_err(draft_error)?;
            form.has_totp()
        }
        SetupTarget::NewEntry { .. } => {
            if unlocked.drafts.has_draft() {
                return Err(TotpSetupError::Busy);
            }
            false
        }
    };
    if check_busy
        && unlocked
            .totp_setup
            .as_ref()
            .is_some_and(PendingTotpSetup::is_busy)
    {
        return Err(TotpSetupError::Busy);
    }
    Ok(replaces_existing)
}

impl PendingTotpSetup {
    fn new(state: &mut State, target: SetupTarget, source: TotpSetupSource, phase: Phase) -> Self {
        let id = state.token();
        Self {
            id,
            token: 0,
            epoch: state.epoch,
            snapshot: state
                .unlocked
                .as_ref()
                .expect("validated TOTP workspace")
                .snapshot,
            target,
            source,
            phase,
        }
    }

    fn current_identity(&self, state: &State) -> bool {
        !state.access.stopped
            && self.epoch == state.epoch
            && state.unlocked.as_ref().is_some_and(|unlocked| {
                unlocked.workspace == self.target.session() && unlocked.snapshot == self.snapshot
            })
    }

    fn park(self, state: &mut State) {
        state
            .unlocked
            .as_mut()
            .expect("validated TOTP workspace")
            .totp_setup = Some(self);
    }

    fn queue(
        mut self,
        state: &mut State,
        phase: Phase,
        effect: impl FnOnce(Token) -> Effect,
    ) -> Reply {
        self.phase = phase;
        self.token = state.tokens.issue(crate::session::TokenOwner::TotpSetup);
        let token = self.token;
        self.park(state);
        Reply {
            http_tasks: Vec::new(),
            effects: vec![effect(token)],
            events: vec![],
        }
    }

    fn preview(&self, now_ms: i64) -> Result<TotpPreview, TotpSetupError> {
        let Phase::Preview {
            candidate,
            uri,
            issuer,
            account,
            digits,
            period,
            replaces_existing,
        } = &self.phase
        else {
            return Err(TotpSetupError::StaleRevision);
        };
        let code = totp::code_at(uri, now_ms).ok_or(TotpSetupError::InvalidConfig)?;
        Ok(TotpPreview {
            candidate: *candidate,
            source: self.source,
            issuer: issuer.clone(),
            account: account.clone(),
            digits: *digits,
            period: *period,
            code: code.code,
            valid_until_ms: code.valid_until_ms,
            replaces_existing: *replaces_existing,
        })
    }

    fn install_preview(
        mut self,
        state: &mut State,
        decoded: qr::DecodedTotp,
        now_ms: i64,
        replaces_existing: bool,
    ) -> Result<TotpPreview, TotpSetupError> {
        self.phase = Phase::Preview {
            candidate: state.token(),
            uri: decoded.uri,
            issuer: decoded.issuer,
            account: decoded.account,
            digits: decoded.digits,
            period: decoded.period,
            replaces_existing,
        };
        let preview = self.preview(now_ms)?;
        self.park(state);
        Ok(preview)
    }

    fn finish(self, core: &Core, state: &State, status: Option<TotpSetupStatus>) -> Reply {
        let mut reply = Reply {
            http_tasks: Vec::new(),
            effects: vec![],
            events: status.into_iter().map(Event::TotpSetup).collect(),
        };
        if let Some(reference) = self.cleanup() {
            core.release_access_refs(state, vec![reference], &mut reply);
        }
        reply
    }

    fn failed(self, core: &Core, state: &State, error: TotpSetupError) -> Reply {
        let source = self.source;
        self.finish(core, state, Some(TotpSetupStatus::Failed { source, error }))
    }
}

impl Core {
    pub fn preview_draft_totp_manual(
        &self,
        session: &str,
        revision: Option<&Revision>,
        input: Zeroizing<String>,
        now_ms: i64,
    ) -> Result<TotpPreview, TotpSetupError> {
        self.with(|state| {
            let target = SetupTarget::from_option(session, revision);
            let replaces_existing = validate_totp_target(state, session, &target, true)?;
            let raw = !input.trim().starts_with("otpauth://");
            if input.trim().starts_with("otpauth://hotp/") {
                return Err(TotpSetupError::UnsupportedHotp);
            }
            let uri = totp::prepare_configuration(&input).ok_or(TotpSetupError::InvalidConfig)?;
            let (issuer, account, digits, period) =
                totp::preview_metadata(&uri).ok_or(TotpSetupError::InvalidConfig)?;
            let decoded = qr::DecodedTotp {
                uri,
                issuer: if raw { None } else { issuer },
                account: if raw { String::new() } else { account },
                digits,
                period,
            };
            PendingTotpSetup::new(state, target, TotpSetupSource::Manual, Phase::Decoding)
                .install_preview(state, decoded, now_ms, replaces_existing)
        })
    }

    pub fn refresh_draft_totp_preview(
        &self,
        session: &str,
        revision: Option<&Revision>,
        candidate: Token,
        now_ms: i64,
    ) -> Result<TotpPreview, TotpSetupError> {
        self.with(|state| {
            let target = SetupTarget::from_option(session, revision);
            validate_totp_target(state, session, &target, false)?;
            let pending = state
                .unlocked
                .as_ref()
                .and_then(|unlocked| unlocked.totp_setup.as_ref())
                .filter(|pending| pending.current_identity(state) && pending.target == target)
                .ok_or(TotpSetupError::StaleRevision)?;
            if !matches!(&pending.phase, Phase::Preview { candidate: current, .. } if *current == candidate) {
                return Err(TotpSetupError::StaleRevision);
            }
            pending.preview(now_ms)
        })
    }

    pub fn begin_draft_from_totp_candidate(
        &self,
        session: &str,
        candidate: Token,
    ) -> Result<View, Error> {
        self.with(|state| {
            state.ensure_draft_idle(session)?;
            if state.active_save_block().is_some() {
                return Err(Error::Busy);
            }
            let epoch = state.epoch;
            let unlocked = authorized_mut(state.unlocked.as_mut(), session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            if unlocked.drafts.has_draft() {
                return Err(Error::AlreadyOpen);
            }
            let expected_target = SetupTarget::NewEntry {
                session: session.to_owned(),
            };
            let current = unlocked.totp_setup.as_ref().filter(|pending| {
                pending.epoch == epoch
                    && pending.snapshot == unlocked.snapshot
                    && pending.target == expected_target
                    && matches!(&pending.phase, Phase::Preview { candidate: current, .. } if *current == candidate)
            });
            let (uri, issuer, account) = match current.map(|pending| &pending.phase) {
                Some(Phase::Preview {
                    uri,
                    issuer,
                    account,
                    ..
                }) => (uri.clone(), issuer.clone(), account.clone()),
                _ => return Err(Error::TotpCandidateExpired),
            };
            let group = unlocked.database.root().id().uuid();
            if !super::editable_group(&unlocked.database, group) {
                return Err(Error::InvalidGroup);
            }
            let blank = super::Form::new(super::Template::Login, group);
            let mut form = blank.clone();
            let mut totp_edit = super::TotpEdit::Unchanged;
            let title = issuer.unwrap_or_default().trim().to_owned();
            let username = account.trim().to_owned();
            form.set_value(keepass::db::fields::TITLE, Zeroizing::new(title))?;
            form.set_value(keepass::db::fields::USERNAME, Zeroizing::new(username))?;
            form.set_totp_uri(uri, &mut totp_edit)?;
            let initial_form = blank.fingerprint(
                &super::TotpEdit::Unchanged,
                &super::PasskeyEdit::Unchanged,
            )?;
            let pair_bytes =
                super::pair_len(&form, &totp_edit, &super::PasskeyEdit::Unchanged)?;
            let mut payload = super::Payload {
                initial_form,
                form,
                totp: totp_edit,
                passkey: super::PasskeyEdit::Unchanged,
                history: super::History::default(),
                accepted: None,
                pair_bytes,
            };
            if payload.encoded_len(super::MAX_PAYLOAD_BYTES)? > super::MAX_PAYLOAD_BYTES {
                return Err(Error::Limit);
            }
            let binding = super::Binding {
                identity: auth.identity.clone(),
                remote_version: auth.remote_version.clone(),
                base: auth.base,
                entry: None,
                initial_group: group,
                draft: uuid::Uuid::new_v4(),
                version: 0,
                dirty: true,
            };
            let view = payload.view(&binding, &unlocked.workspace, false);
            unlocked.totp_setup = None;
            unlocked.drafts.record = Some(super::Record { binding, payload });
            Ok(view)
        })
    }

    pub fn confirm_draft_totp_candidate(
        &self,
        session: &str,
        revision: &Revision,
        operation: u64,
        candidate: Token,
    ) -> Result<View, Error> {
        self.with(|state| {
            state.ensure_draft_idle(session)?;
            if state.active_save_block().is_some() {
                return Err(Error::Busy);
            }
            let epoch = state.epoch;
            let unlocked = authorized_mut(state.unlocked.as_mut(), session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            let expected_target = SetupTarget::Draft(revision.clone());
            let current = unlocked.totp_setup.as_ref().filter(|pending| {
                pending.epoch == epoch && pending.snapshot == unlocked.snapshot && pending.target == expected_target
                    && matches!(&pending.phase, Phase::Preview { candidate: current, .. } if *current == candidate)
            });
            let uri = current.and_then(|pending| match &pending.phase {
                Phase::Preview { uri, .. } => Some(uri.clone()), _ => None,
            });
            let consume = current.is_some();
            let view = unlocked.drafts.accept(session, auth, revision, operation,
                digest(&("totp candidate", candidate))?, Transition::Edit(None), |payload, _| {
                    let uri = uri.ok_or(Error::TotpCandidateExpired)?;
                    payload.form.set_totp_uri(uri, &mut payload.totp)?;
                    Ok(None)
                })?;
            if consume {
                unlocked.totp_setup = None;
            }
            unlocked.drafts.uploads.reconcile(&view);
            Ok(view)
        })
    }

    pub fn cancel_draft_totp_setup(&self, session: &str) -> Reply {
        self.with(|state| {
            let Some(pending) = state
                .unlocked
                .as_mut()
                .filter(|unlocked| unlocked.workspace == session)
                .and_then(|unlocked| unlocked.totp_setup.take())
            else {
                return Reply::default();
            };
            if let Some(token) = pending.receipt_token() {
                state.tokens.remove(token);
            }
            pending.finish(self, state, Some(TotpSetupStatus::Cancelled))
        })
    }
}

struct DecodeJob {
    id: Token,
    epoch: u64,
    snapshot: Token,
    target: SetupTarget,
    source: TotpSetupSource,
    bytes: Zeroizing<Vec<u8>>,
}

fn incoming_reference(outcome: &Outcome) -> Option<String> {
    match outcome {
        Outcome::OpenFilePicked {
            result: Ok(Some(file)),
            ..
        }
        | Outcome::ReferenceCreated {
            result: Ok(file), ..
        } => Some(file.reference.clone()),
        _ => None,
    }
}

fn receipt_token(outcome: &Outcome) -> Option<Token> {
    match outcome {
        Outcome::OpenFilePicked { token, .. }
        | Outcome::ReferenceCreated { token, .. }
        | Outcome::FileRead { token, .. }
        | Outcome::ClipboardImageRead { token, .. }
        | Outcome::ScreenImageCaptured { token, .. }
        | Outcome::PhotoImagePicked { token, .. }
        | Outcome::CameraImageCaptured { token, .. } => Some(*token),
        _ => None,
    }
}

fn file_error(error: FileError) -> TotpSetupError {
    match error {
        FileError::TooLarge => TotpSetupError::TooLarge,
        FileError::Unsupported => TotpSetupError::UnsupportedPlatform,
        _ => TotpSetupError::FileReadFailed,
    }
}

fn image_read_error(error: ImageReadError) -> TotpSetupError {
    match error {
        ImageReadError::Empty => TotpSetupError::ClipboardEmpty,
        ImageReadError::TooLarge => TotpSetupError::TooLarge,
        ImageReadError::PermissionDenied => TotpSetupError::ScreenPermissionDenied,
        ImageReadError::Unavailable => TotpSetupError::ScreenUnavailable,
        ImageReadError::Unsupported => TotpSetupError::UnsupportedPlatform,
        ImageReadError::Cancelled | ImageReadError::Failed => TotpSetupError::FileReadFailed,
    }
}

impl From<qr::DecodeError> for TotpSetupError {
    fn from(error: qr::DecodeError) -> Self {
        match error {
            qr::DecodeError::TooLarge => Self::TooLarge,
            qr::DecodeError::UnsupportedFormat => Self::UnsupportedFormat,
            qr::DecodeError::InvalidImage => Self::InvalidImage,
            qr::DecodeError::NoQrFound => Self::NoQrFound,
            qr::DecodeError::NotOtpAuth => Self::NotOtpAuth,
            qr::DecodeError::UnsupportedHotp => Self::UnsupportedHotp,
            qr::DecodeError::MultipleQrCodes => Self::MultipleQrCodes,
            qr::DecodeError::InvalidConfig => Self::InvalidConfig,
        }
    }
}

impl PendingTotpSetup {
    fn decode_job(mut self, state: &mut State, bytes: Zeroizing<Vec<u8>>) -> DecodeJob {
        self.phase = Phase::Decoding;
        let job = DecodeJob {
            id: self.id,
            epoch: self.epoch,
            snapshot: self.snapshot,
            target: self.target.clone(),
            source: self.source,
            bytes,
        };
        self.park(state);
        job
    }
}

impl Core {
    pub fn begin_draft_totp_pick_image(
        &self,
        session: &str,
        revision: Option<&Revision>,
    ) -> Result<Reply, TotpSetupError> {
        self.with(|state| {
            let target = SetupTarget::from_option(session, revision);
            validate_totp_target(state, session, &target, true)?;
            Ok(PendingTotpSetup::new(
                state,
                target,
                TotpSetupSource::PickImage,
                Phase::ChoosingFile,
            )
            .queue(state, Phase::ChoosingFile, |token| Effect::PickOpenFile {
                token,
                extensions: PICK_IMAGE_EXTENSIONS
                    .iter()
                    .map(|extension| (*extension).to_owned())
                    .collect(),
            }))
        })
    }

    pub fn begin_draft_totp_clipboard_image(
        &self,
        session: &str,
        revision: Option<&Revision>,
    ) -> Result<Reply, TotpSetupError> {
        self.with(|state| {
            let target = SetupTarget::from_option(session, revision);
            validate_totp_target(state, session, &target, true)?;
            Ok(PendingTotpSetup::new(
                state,
                target,
                TotpSetupSource::ClipboardImage,
                Phase::ReadingClipboard,
            )
            .queue(state, Phase::ReadingClipboard, |token| {
                Effect::ClipboardReadImage {
                    token,
                    max_edge_px: CLIPBOARD_IMAGE_MAX_EDGE_PX,
                    max_bytes: IMAGE_MAX_BYTES,
                }
            }))
        })
    }

    pub fn begin_draft_totp_screen_capture(
        &self,
        session: &str,
        revision: Option<&Revision>,
        display_id: Option<u32>,
    ) -> Result<Reply, TotpSetupError> {
        self.with(|state| {
            let target = SetupTarget::from_option(session, revision);
            validate_totp_target(state, session, &target, true)?;
            Ok(PendingTotpSetup::new(
                state,
                target,
                TotpSetupSource::ScreenCapture,
                Phase::CapturingScreen,
            )
            .queue(state, Phase::CapturingScreen, |token| {
                Effect::CaptureScreenImage {
                    token,
                    display_id,
                    exclude_self: true,
                    max_edge_px: SCREEN_CAPTURE_MAX_EDGE_PX,
                    max_bytes: IMAGE_MAX_BYTES,
                }
            }))
        })
    }

    pub fn begin_draft_totp_photo_image(
        &self,
        session: &str,
        revision: Option<&Revision>,
    ) -> Result<Reply, TotpSetupError> {
        self.with(|state| {
            let target = SetupTarget::from_option(session, revision);
            validate_totp_target(state, session, &target, true)?;
            Ok(PendingTotpSetup::new(
                state,
                target,
                TotpSetupSource::PhotoImage,
                Phase::PickingPhoto,
            )
            .queue(state, Phase::PickingPhoto, |token| Effect::PickPhotoImage {
                token,
                max_edge_px: CLIPBOARD_IMAGE_MAX_EDGE_PX,
                max_bytes: IMAGE_MAX_BYTES,
            }))
        })
    }

    pub fn begin_draft_totp_camera_image(
        &self,
        session: &str,
        revision: Option<&Revision>,
    ) -> Result<Reply, TotpSetupError> {
        self.with(|state| {
            let target = SetupTarget::from_option(session, revision);
            validate_totp_target(state, session, &target, true)?;
            Ok(PendingTotpSetup::new(
                state,
                target,
                TotpSetupSource::CameraImage,
                Phase::CapturingCamera,
            )
            .queue(state, Phase::CapturingCamera, |token| {
                Effect::CaptureCameraImage {
                    token,
                    max_edge_px: SCREEN_CAPTURE_MAX_EDGE_PX,
                    max_bytes: IMAGE_MAX_BYTES,
                }
            }))
        })
    }

    pub(in crate::session) fn begin_draft_totp_drop_image(
        &self,
        handle: String,
        session: &str,
        target: DropTotpTarget,
    ) -> Reply {
        self.with(|state| {
            let setup_target = match target {
                DropTotpTarget::NewEntry => Ok(SetupTarget::NewEntry {
                    session: session.to_owned(),
                }),
                DropTotpTarget::Draft(Some(revision)) => Ok(SetupTarget::Draft(revision)),
                DropTotpTarget::Draft(None) => Err(if state.access.stopped {
                    TotpSetupError::StaleSession
                } else {
                    TotpSetupError::StaleRevision
                }),
            }
            .and_then(|setup_target| {
                validate_totp_target(state, session, &setup_target, true)?;
                Ok(setup_target)
            });
            let setup_target = match setup_target {
                Ok(setup_target) => setup_target,
                Err(error) => {
                    return Reply {
                        http_tasks: Vec::new(),
                        effects: vec![Effect::DiscardHandle { handle }],
                        events: vec![Event::TotpSetup(TotpSetupStatus::Failed {
                            source: TotpSetupSource::DropImage,
                            error,
                        })],
                    };
                }
            };
            PendingTotpSetup::new(
                state,
                setup_target,
                TotpSetupSource::DropImage,
                Phase::ResolvingDrop,
            )
            .queue(state, Phase::ResolvingDrop, |token| {
                Effect::CreateReference { token, handle }
            })
        })
    }

    fn selected_totp_image(
        &self,
        pending: PendingTotpSetup,
        state: &mut State,
        file: FileSelection,
    ) -> Reply {
        let allowed = file.display_name.as_deref().is_none_or(|name| {
            name.rsplit_once('.').is_some_and(|(_, extension)| {
                PICK_IMAGE_EXTENSIONS.contains(&extension.to_ascii_lowercase().as_str())
            })
        });
        if !allowed {
            let mut reply = pending.failed(self, state, TotpSetupError::UnsupportedFormat);
            self.release_access_refs(state, vec![file.reference], &mut reply);
            return reply;
        }
        let reference = file.reference;
        let request_reference = reference.clone();
        pending.queue(state, Phase::ReadingFile { reference }, |token| {
            Effect::ReadFile {
                token,
                reference: request_reference,
                max_bytes: IMAGE_MAX_BYTES,
            }
        })
    }

    pub(in crate::session) fn report_totp_setup_receipt(
        &self,
        outcome: Outcome,
        now_ms: u64,
    ) -> Reply {
        self.report_totp_setup_receipt_with(outcome, now_ms, qr::decode)
    }

    // The private closure keeps decoding outside the state mutex without a test ABI.
    fn report_totp_setup_receipt_with(
        &self,
        outcome: Outcome,
        now_ms: u64,
        decode: impl FnOnce(&[u8], &qr::Limits) -> Result<qr::DecodedTotp, qr::DecodeError>,
    ) -> Reply {
        let (mut reply, job) = self.receive_totp_outcome(outcome);
        let Some(job) = job else {
            return reply;
        };
        let decoded = decode(&job.bytes, &qr::Limits::default());
        reply.append(self.finish_totp_decode(job, decoded, now_ms));
        reply
    }

    fn receive_totp_outcome(&self, outcome: Outcome) -> (Reply, Option<DecodeJob>) {
        self.with(|state| {
            let Some(token) = receipt_token(&outcome) else {
                return (Reply::default(), None);
            };
            let incoming = incoming_reference(&outcome);
            let Some(pending) = state.unlocked.as_mut().and_then(|unlocked| {
                unlocked
                    .totp_setup
                    .take_if(|pending| pending.receipt_token() == Some(token))
            }) else {
                let mut reply = Reply::default();
                self.release_access_refs(state, incoming.into_iter().collect(), &mut reply);
                return (reply, None);
            };
            state.tokens.remove(token);
            if !pending.current_identity(state) {
                let mut reply = pending.finish(self, state, None);
                self.release_access_refs(state, incoming.into_iter().collect(), &mut reply);
                return (reply, None);
            }
            if let Err(error) =
                validate_totp_target(state, pending.target.session(), &pending.target, false)
            {
                let mut reply = pending.failed(self, state, error);
                self.release_access_refs(state, incoming.into_iter().collect(), &mut reply);
                return (reply, None);
            }
            self.handle_totp_phase_outcome(state, pending, outcome, incoming)
        })
    }

    fn handle_totp_phase_outcome(
        &self,
        state: &mut State,
        pending: PendingTotpSetup,
        outcome: Outcome,
        incoming: Option<String>,
    ) -> (Reply, Option<DecodeJob>) {
        match (&pending.phase, outcome) {
            (
                Phase::ChoosingFile,
                Outcome::OpenFilePicked {
                    result: Ok(None), ..
                },
            ) => (
                pending.finish(self, state, Some(TotpSetupStatus::Cancelled)),
                None,
            ),
            (
                Phase::ChoosingFile,
                Outcome::OpenFilePicked {
                    result: Ok(Some(file)),
                    ..
                },
            )
            | (
                Phase::ResolvingDrop,
                Outcome::ReferenceCreated {
                    result: Ok(file), ..
                },
            ) => (self.selected_totp_image(pending, state, file), None),
            (
                Phase::ReadingFile { reference },
                Outcome::FileRead {
                    result: Ok(file), ..
                },
            ) => {
                let reference = reference.clone();
                let mut reply = Reply::default();
                self.release_access_refs(state, vec![reference], &mut reply);
                (reply, Some(pending.decode_job(state, file.bytes)))
            }
            (
                Phase::ReadingClipboard,
                Outcome::ClipboardImageRead {
                    result: Ok(bytes), ..
                },
            )
            | (
                Phase::CapturingScreen,
                Outcome::ScreenImageCaptured {
                    result: Ok(bytes), ..
                },
            )
            | (
                Phase::PickingPhoto,
                Outcome::PhotoImagePicked {
                    result: Ok(bytes), ..
                },
            )
            | (
                Phase::CapturingCamera,
                Outcome::CameraImageCaptured {
                    result: Ok(bytes), ..
                },
            ) => (Reply::default(), Some(pending.decode_job(state, bytes))),
            (_, other) => self.handle_totp_unexpected_or_error(state, pending, other, incoming),
        }
    }

    fn handle_totp_unexpected_or_error(
        &self,
        state: &mut State,
        pending: PendingTotpSetup,
        outcome: Outcome,
        incoming: Option<String>,
    ) -> (Reply, Option<DecodeJob>) {
        match outcome {
            Outcome::ClipboardImageRead {
                result: Err(ImageReadError::Cancelled),
                ..
            }
            | Outcome::ScreenImageCaptured {
                result: Err(ImageReadError::Cancelled),
                ..
            }
            | Outcome::PhotoImagePicked {
                result: Err(ImageReadError::Cancelled),
                ..
            }
            | Outcome::CameraImageCaptured {
                result: Err(ImageReadError::Cancelled),
                ..
            } => (
                pending.finish(self, state, Some(TotpSetupStatus::Cancelled)),
                None,
            ),
            Outcome::ClipboardImageRead {
                result: Err(error), ..
            }
            | Outcome::ScreenImageCaptured {
                result: Err(error), ..
            }
            | Outcome::PhotoImagePicked {
                result: Err(error), ..
            }
            | Outcome::CameraImageCaptured {
                result: Err(error), ..
            } => (pending.failed(self, state, image_read_error(error)), None),
            Outcome::OpenFilePicked {
                result: Err(error), ..
            }
            | Outcome::ReferenceCreated {
                result: Err(error), ..
            }
            | Outcome::FileRead {
                result: Err(error), ..
            } => (pending.failed(self, state, file_error(error)), None),
            _ => {
                let mut reply = pending.failed(self, state, TotpSetupError::FileReadFailed);
                self.release_access_refs(state, incoming.into_iter().collect(), &mut reply);
                (reply, None)
            }
        }
    }

    fn finish_totp_decode(
        &self,
        job: DecodeJob,
        decoded: Result<qr::DecodedTotp, qr::DecodeError>,
        now_ms: u64,
    ) -> Reply {
        let DecodeJob {
            id,
            epoch,
            snapshot,
            target,
            source,
            bytes,
        } = job;
        drop(bytes);
        // A late result must never replace a new run, even in the same draft.
        self.with(|state| {
            let Some(pending) = state.unlocked.as_mut().and_then(|unlocked| {
                unlocked
                    .totp_setup
                    .take_if(|pending| pending.id == id && matches!(pending.phase, Phase::Decoding))
            }) else {
                return Reply::default();
            };
            if epoch != state.epoch
                || pending.epoch != epoch
                || pending.snapshot != snapshot
                || pending.target != target
                || pending.source != source
                || !pending.current_identity(state)
            {
                return pending.finish(self, state, None);
            }
            let replaces_existing =
                match validate_totp_target(state, target.session(), &target, false) {
                    Ok(replaces) => replaces,
                    Err(_) => return pending.finish(self, state, None),
                };
            match decoded {
                Err(error) => pending.failed(self, state, error.into()),
                Ok(decoded) => {
                    let now_ms = i64::try_from(now_ms).unwrap_or(i64::MAX);
                    let installed =
                        pending.install_preview(state, decoded, now_ms, replaces_existing);
                    Reply {
                        http_tasks: Vec::new(),
                        effects: vec![],
                        events: vec![Event::TotpSetup(match installed {
                            Ok(preview) => TotpSetupStatus::Preview(preview),
                            Err(error) => TotpSetupStatus::Failed { source, error },
                        })],
                    }
                }
            }
        })
    }
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Barrier, mpsc};
    use std::thread;
    use std::time::Duration;

    use super::*;

    #[test]
    fn lock_completes_while_image_decode_is_blocked_and_revokes_preview() {
        let core = Arc::new(crate::session::tests::unlocked(0));
        let session = core.workspace_start(3).unwrap().session;
        let draft = core
            .begin_draft(
                &session,
                super::super::Target::New {
                    template: super::super::Template::Login,
                    group: None,
                },
            )
            .unwrap();
        let begin = core
            .begin_draft_totp_clipboard_image(&session, Some(&draft.revision))
            .unwrap();
        let token = match begin.effects.as_slice() {
            [Effect::ClipboardReadImage { token, .. }] => *token,
            _ => panic!("TOTP concurrency image read effect"),
        };
        let release = Arc::new(Barrier::new(2));
        let (entered_tx, entered_rx) = mpsc::channel();
        let decode_core = Arc::clone(&core);
        let decode_release = Arc::clone(&release);
        let decoding = thread::spawn(move || {
            decode_core.report_totp_setup_receipt_with(
                Outcome::ClipboardImageRead { token, result: Ok(Zeroizing::new(vec![0])) },
                59_999,
                move |_, _| {
                    entered_tx.send(()).unwrap();
                    decode_release.wait();
                    Ok(qr::DecodedTotp {
                        uri: Zeroizing::new("otpauth://totp/Synthetic:account?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".into()),
                        issuer: Some("Synthetic".into()), account: "account".into(), digits: 6, period: 30,
                    })
                },
            )
        });
        entered_rx
            .recv_timeout(Duration::from_secs(5))
            .expect("TOTP concurrency decoder entered");
        let (locked_tx, locked_rx) = mpsc::channel();
        let lock_core = Arc::clone(&core);
        let locking = thread::spawn(move || {
            let reply = lock_core.lock();
            locked_tx.send(reply).unwrap();
        });
        let completed = locked_rx.recv_timeout(Duration::from_secs(5));
        release.wait();
        let late = decoding.join().expect("TOTP concurrency decoder joins");
        locking.join().expect("TOTP concurrency locker joins");
        assert!(
            completed.is_ok(),
            "TOTP decode must not hold the state mutex"
        );
        assert!(
            !late
                .events
                .iter()
                .any(|event| matches!(event, Event::TotpSetup(_))),
            "TOTP lock revokes late decoded preview"
        );
    }

    #[test]
    fn pre_editor_totp_capture_creates_dirty_login_draft_only_after_confirm() {
        let core = crate::session::tests::unlocked(0);
        let session = core.workspace_start(3).unwrap().session;

        let cancelled = core
            .preview_draft_totp_manual(
                &session,
                None,
                Zeroizing::new("otpauth://totp/Acme:alice@example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Acme".into()),
                59_999,
            )
            .unwrap();
        assert!(!cancelled.replaces_existing);
        assert_eq!(cancelled.issuer.as_deref(), Some("Acme"));
        assert_eq!(cancelled.account, "alice@example.com");
        assert!(core.resume_draft(&session).unwrap().is_none());
        let cancel_reply = core.cancel_draft_totp_setup(&session);
        assert!(
            cancel_reply
                .events
                .iter()
                .any(|event| matches!(event, Event::TotpSetup(TotpSetupStatus::Cancelled)))
        );
        assert!(core.resume_draft(&session).unwrap().is_none());
        assert_eq!(
            core.begin_draft_from_totp_candidate(&session, cancelled.candidate)
                .err(),
            Some(Error::TotpCandidateExpired)
        );

        let qr_preview = core
            .preview_draft_totp_manual(
                &session,
                None,
                Zeroizing::new("otpauth://totp/GitHub:octocat?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub&period=15&digits=8".into()),
                14_000,
            )
            .unwrap();
        assert_eq!(qr_preview.period, 15);
        assert_eq!(qr_preview.digits, 8);
        let created = core
            .begin_draft_from_totp_candidate(&session, qr_preview.candidate)
            .unwrap();
        assert!(created.dirty);
        assert!(created.form.has_totp());
        assert_eq!(created.form.template, Some(super::super::Template::Login));
        assert_eq!(
            created
                .form
                .fields
                .iter()
                .find(|f| f.name.as_str() == keepass::db::fields::TITLE)
                .map(|f| f.value.as_str()),
            Some("GitHub")
        );
        assert_eq!(
            created
                .form
                .fields
                .iter()
                .find(|f| f.name.as_str() == keepass::db::fields::USERNAME)
                .map(|f| f.value.as_str()),
            Some("octocat")
        );
        core.discard_draft(&session, &created.revision).unwrap();

        let raw_preview = core
            .preview_draft_totp_manual(
                &session,
                None,
                Zeroizing::new("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".into()),
                59_999,
            )
            .unwrap();
        assert_eq!(raw_preview.issuer, None);
        let raw_draft = core
            .begin_draft_from_totp_candidate(&session, raw_preview.candidate)
            .unwrap();
        assert!(raw_draft.dirty);
        assert!(raw_draft.form.has_totp());
        assert_eq!(
            raw_draft
                .form
                .fields
                .iter()
                .find(|f| f.name.as_str() == keepass::db::fields::TITLE)
                .map(|f| f.value.as_str()),
            Some("")
        );
    }

    #[test]
    fn lock_revokes_pre_editor_totp_setup() {
        let core = crate::session::tests::unlocked(0);
        let session = core.workspace_start(3).unwrap().session;
        let preview = core
            .preview_draft_totp_manual(
                &session,
                None,
                Zeroizing::new("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".into()),
                59_999,
            )
            .unwrap();
        let _ = core.lock();
        assert_eq!(
            core.begin_draft_from_totp_candidate(&session, preview.candidate)
                .err(),
            Some(Error::StaleSession)
        );
    }

    #[test]
    fn pre_editor_totp_rejects_nul_and_clears_on_begin_draft() {
        let core = crate::session::tests::unlocked(0);
        let session = core.workspace_start(3).unwrap().session;
        let nul_preview = core
            .preview_draft_totp_manual(
                &session,
                None,
                Zeroizing::new(
                    "otpauth://totp/Acme%00Inc:alice%00ops?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Acme%00Inc"
                        .into(),
                ),
                14_000,
            )
            .unwrap();
        assert_eq!(
            core.begin_draft_from_totp_candidate(&session, nul_preview.candidate)
                .err(),
            Some(Error::InvalidFieldValue)
        );

        let _ = core
            .preview_draft_totp_manual(
                &session,
                None,
                Zeroizing::new("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".into()),
                59_999,
            )
            .unwrap();
        let draft = core
            .begin_draft(
                &session,
                super::super::Target::New {
                    template: super::super::Template::Login,
                    group: None,
                },
            )
            .unwrap();
        let cancel = core.cancel_draft_totp_setup(&session);
        assert!(cancel.events.is_empty());
        core.discard_draft(&session, &draft.revision).unwrap();
    }
}
