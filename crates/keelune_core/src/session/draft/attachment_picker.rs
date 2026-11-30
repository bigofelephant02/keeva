//! One draft-bound file picker flow. Only Rust reads and stages the selected descriptor.

use std::{fs::File, io::Read};

use super::{CHUNK_BYTES, Error, Revision, Upload, View, Zeroizing, attachments::validate_name};
use crate::session::{Core, Effect, FileError, FileRequest, FileResult, Reply, State, Token};

#[derive(Default)]
pub struct AttachmentPickerReply {
    pub effects: Vec<Effect>,
    pub status: Option<AttachmentPickerStatus>,
}

pub enum AttachmentPickerStatus {
    Accepted(Box<View>),
    ConfirmReplacement {
        token: Token,
        name: Zeroizing<String>,
    },
    Rejected(Error),
    ReadFailed(FileError),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Choose,
    Confirm,
    Access,
    Open,
    Read,
}

pub(in crate::session) struct PendingPicker {
    token: Token,
    epoch: u64,
    revision: Revision,
    operation: u64,
    phase: Phase,
    source: Option<Source>,
    lease: Option<String>,
}

#[derive(Clone)]
struct Source {
    reference: String,
    name: Zeroizing<String>,
    replace: bool,
}

impl PendingPicker {
    pub(in crate::session) fn retains(&self, reference: &str) -> bool {
        self.source
            .as_ref()
            .is_some_and(|source| source.reference == reference)
    }

    fn finish(self, status: Option<AttachmentPickerStatus>) -> AttachmentPickerReply {
        let effects = self.cleanup().collect();
        AttachmentPickerReply { effects, status }
    }

    pub(in crate::session) fn cleanup(self) -> impl Iterator<Item = Effect> {
        self.lease
            .into_iter()
            .map(|lease| Effect::EndAccess { lease })
            .chain(
                self.source
                    .into_iter()
                    .map(|source| Effect::ReleaseReference {
                        reference: source.reference,
                    }),
            )
    }

    fn queue(
        mut self,
        state: &mut State,
        phase: Phase,
        request: FileRequest,
    ) -> AttachmentPickerReply {
        self.phase = phase;
        self.token = state.token();
        let token = self.token;
        self.park(state);
        AttachmentPickerReply {
            effects: vec![Effect::Access { token, request }],
            status: None,
        }
    }

    fn park(self, state: &mut State) {
        state
            .unlocked
            .as_mut()
            .expect("validated picker has an unlocked workspace")
            .draft_picker = Some(self);
    }

    fn validate(&self, state: &State) -> Result<(), Error> {
        if self.epoch != state.epoch {
            return Err(Error::StaleSession);
        }
        let session = &self.revision.session;
        state.ensure_draft_idle(session)?;
        let unlocked = super::authorized(state.unlocked.as_ref(), session)?;
        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        unlocked
            .drafts
            .current_record(session, auth, &self.revision)?;
        Ok(())
    }
}

struct ReadTask {
    token: Token,
    session: String,
    revision: Revision,
    source: Source,
    file: File,
}

enum Transition {
    Reply(AttachmentPickerReply),
    Read(ReadTask),
}

impl From<AttachmentPickerReply> for Transition {
    fn from(reply: AttachmentPickerReply) -> Self {
        Self::Reply(reply)
    }
}

impl Core {
    pub fn pick_draft_attachment(
        &self,
        session: &str,
        revision: &Revision,
        operation: u64,
    ) -> Result<AttachmentPickerReply, Error> {
        self.with(|state| {
            if state
                .unlocked
                .as_ref()
                .is_some_and(|unlocked| unlocked.draft_picker.is_some())
            {
                return Err(Error::Busy);
            }
            let pending = PendingPicker {
                token: 0,
                epoch: state.epoch,
                revision: revision.clone(),
                operation,
                phase: Phase::Choose,
                source: None,
                lease: None,
            };
            if revision.session != session {
                return Err(Error::StaleSession);
            }
            pending.validate(state)?;
            Ok(pending.queue(
                state,
                Phase::Choose,
                FileRequest::PickOpenFile { extensions: vec![] },
            ))
        })
    }

    pub fn decide_draft_attachment(&self, token: Token, replace: bool) -> AttachmentPickerReply {
        self.with(|state| {
            let Some(mut pending) = state.unlocked.as_mut().and_then(|unlocked| {
                unlocked
                    .draft_picker
                    .take_if(|pending| pending.token == token && pending.phase == Phase::Confirm)
            }) else {
                return AttachmentPickerReply::default();
            };
            if !replace {
                return pending.finish(None);
            }
            if let Err(error) = pending.validate(state) {
                return pending.finish(Some(AttachmentPickerStatus::Rejected(error)));
            }
            let source = pending.source.as_mut().expect("confirmation has a source");
            source.replace = true;
            let reference = source.reference.clone();
            pending.queue(state, Phase::Access, FileRequest::BeginAccess { reference })
        })
    }

    pub fn report_draft_attachment(
        &self,
        token: Token,
        result: FileResult,
    ) -> AttachmentPickerReply {
        match self.with(|state| self.accept_file_receipt(state, token, result)) {
            Transition::Reply(reply) => reply,
            Transition::Read(task) => self.read_draft_attachment(task),
        }
    }

    fn accept_file_receipt(
        &self,
        state: &mut State,
        token: Token,
        result: FileResult,
    ) -> Transition {
        let Some(mut pending) = state.unlocked.as_mut().and_then(|unlocked| {
            unlocked.draft_picker.take_if(|pending| {
                pending.token == token
                    && matches!(pending.phase, Phase::Choose | Phase::Access | Phase::Open)
            })
        }) else {
            return self.release_attachment_receipt(state, result).into();
        };
        if let Err(error) = pending.validate(state) {
            let mut reply = pending.finish(Some(AttachmentPickerStatus::Rejected(error)));
            reply
                .effects
                .extend(self.release_attachment_receipt(state, result).effects);
            return reply.into();
        }
        match (pending.phase, result) {
            (Phase::Choose, FileResult::Selected(None)) => pending.finish(None).into(),
            (Phase::Choose, FileResult::Selected(Some(file))) => {
                pending.source = Some(Source {
                    reference: file.reference,
                    name: Zeroizing::new(file.file_name),
                    replace: false,
                });
                let source = pending.source.as_ref().expect("selected source");
                let same_name = (|| {
                    validate_name(&source.name)?;
                    let unlocked =
                        super::authorized(state.unlocked.as_ref(), &pending.revision.session)?;
                    let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
                    let form = &unlocked
                        .drafts
                        .current_record(&pending.revision.session, auth, &pending.revision)?
                        .payload
                        .form;
                    Ok(form.attachments.iter().any(|file| file.name == source.name))
                })();
                match same_name {
                    Ok(true) => {
                        let name = source.name.clone();
                        pending.phase = Phase::Confirm;
                        pending.token = state.token();
                        let token = pending.token;
                        pending.park(state);
                        AttachmentPickerReply {
                            effects: vec![],
                            status: Some(AttachmentPickerStatus::ConfirmReplacement {
                                token,
                                name,
                            }),
                        }
                        .into()
                    }
                    Ok(false) => {
                        let reference = source.reference.clone();
                        pending
                            .queue(state, Phase::Access, FileRequest::BeginAccess { reference })
                            .into()
                    }
                    Err(error) => pending
                        .finish(Some(AttachmentPickerStatus::Rejected(error)))
                        .into(),
                }
            }
            (Phase::Access, FileResult::Lease(lease)) => {
                pending.lease = Some(lease.clone());
                pending
                    .queue(state, Phase::Open, FileRequest::OpenFile { lease })
                    .into()
            }
            (Phase::Open, FileResult::Opened { file, .. }) => {
                let task = ReadTask {
                    token,
                    session: pending.revision.session.clone(),
                    revision: pending.revision.clone(),
                    source: pending.source.as_ref().expect("opened source").clone(),
                    file,
                };
                pending.phase = Phase::Read;
                pending.park(state);
                Transition::Read(task)
            }
            (_, FileResult::Failed(error)) => pending
                .finish(Some(AttachmentPickerStatus::ReadFailed(error)))
                .into(),
            (_, unexpected) => {
                let mut reply =
                    pending.finish(Some(AttachmentPickerStatus::ReadFailed(FileError::Io)));
                reply
                    .effects
                    .extend(self.release_attachment_receipt(state, unexpected).effects);
                reply.into()
            }
        }
    }

    fn release_attachment_receipt(
        &self,
        state: &State,
        receipt: FileResult,
    ) -> AttachmentPickerReply {
        let mut reply = Reply::default();
        match receipt {
            FileResult::Selected(Some(file)) => {
                self.release_access_refs(state, vec![file.reference], &mut reply)
            }
            FileResult::Lease(lease)
                if state
                    .unlocked
                    .as_ref()
                    .and_then(|unlocked| unlocked.draft_picker.as_ref())
                    .and_then(|pending| pending.lease.as_ref())
                    != Some(&lease) =>
            {
                reply.effects.push(Effect::EndAccess { lease });
            }
            _ => {}
        }
        AttachmentPickerReply {
            effects: reply.effects,
            status: None,
        }
    }

    fn read_draft_attachment(&self, mut task: ReadTask) -> AttachmentPickerReply {
        let mut upload = None;
        let staged = self.stage_attachment(&mut task, &mut upload);
        drop(task.file);
        self.with(|state| {
            let Some(pending) = state.unlocked.as_mut().and_then(|unlocked| {
                unlocked
                    .draft_picker
                    .take_if(|pending| pending.token == task.token && pending.phase == Phase::Read)
            }) else {
                return AttachmentPickerReply::default();
            };
            let result = staged.and_then(|()| {
                pending
                    .validate(state)
                    .map_err(AttachmentPickerStatus::Rejected)?;
                let unlocked = super::authorized_mut(state.unlocked.as_mut(), &task.session)
                    .map_err(AttachmentPickerStatus::Rejected)?;
                let auth = unlocked
                    .draft_auth
                    .as_ref()
                    .ok_or(AttachmentPickerStatus::Rejected(Error::Unavailable))?;
                unlocked
                    .drafts
                    .finish_attachment(
                        &task.session,
                        auth,
                        upload.as_ref().expect("staged attachment has an upload"),
                        pending.operation,
                    )
                    .map(|view| AttachmentPickerStatus::Accepted(Box::new(view)))
                    .map_err(AttachmentPickerStatus::Rejected)
            });
            if result.is_err()
                && let Some(upload) = upload.as_ref()
                && let Ok(unlocked) = super::authorized_mut(state.unlocked.as_mut(), &task.session)
            {
                unlocked.drafts.cancel_attachment_upload(upload);
            }
            match result {
                Ok(status) | Err(status) => pending.finish(Some(status)),
            }
        })
    }

    fn stage_attachment(
        &self,
        task: &mut ReadTask,
        upload: &mut Option<Upload>,
    ) -> Result<(), AttachmentPickerStatus> {
        use AttachmentPickerStatus::{ReadFailed, Rejected};
        let before = task
            .file
            .metadata()
            .map_err(|_| ReadFailed(FileError::Io))?;
        if !before.is_file() {
            return Err(ReadFailed(FileError::Io));
        }
        let size = usize::try_from(before.len()).map_err(|_| Rejected(Error::Limit))?;
        let grant = self
            .with(|state| {
                let pending = state
                    .unlocked
                    .as_ref()
                    .and_then(|unlocked| unlocked.draft_picker.as_ref())
                    .filter(|pending| pending.token == task.token && pending.phase == Phase::Read)
                    .ok_or(Error::AttachmentExpired)?;
                pending.validate(state)?;
                let unlocked = super::authorized_mut(state.unlocked.as_mut(), &task.session)?;
                let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
                unlocked.drafts.begin_attachment(
                    &task.session,
                    auth,
                    &task.revision,
                    task.source.name.clone(),
                    size,
                    task.source.replace,
                )
            })
            .map_err(Rejected)?;
        *upload = Some(grant.clone());
        let mut offset = 0;
        while offset < size {
            let count = (size - offset).min(CHUNK_BYTES);
            let mut bytes = Zeroizing::new(vec![0; count]);
            task.file
                .read_exact(&mut bytes)
                .map_err(|_| ReadFailed(FileError::Io))?;
            self.append_draft_attachment_chunk(&task.session, &grant, offset, bytes)
                .map_err(Rejected)?;
            offset += count;
        }
        let mut extra = Zeroizing::new([0]);
        if task
            .file
            .read(&mut *extra)
            .map_err(|_| ReadFailed(FileError::Io))?
            != 0
        {
            return Err(ReadFailed(FileError::Io));
        }
        let after = task
            .file
            .metadata()
            .map_err(|_| ReadFailed(FileError::Io))?;
        if before.len() != after.len() || before.modified().ok() != after.modified().ok() {
            return Err(ReadFailed(FileError::Io));
        }
        Ok(())
    }
}
