//! One draft-bound file picker flow backed by bounded platform reads.
use std::fmt;

use super::{CHUNK_BYTES, Error, Revision, View, Zeroizing, attachments::validate_name};
use crate::session::{Core, Event, Reply, State};
use crate::{Effect, FileError, FileRead, Outcome, Token, kdbx::MAX_DATABASE_BYTES};

#[derive(PartialEq, Eq)]
pub enum AttachmentPickerStatus {
    Accepted(Box<View>),
    ConfirmReplacement {
        token: Token,
        name: Zeroizing<String>,
    },
    Rejected(Error),
    ReadFailed(FileError),
}

impl fmt::Debug for AttachmentPickerStatus {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::Accepted(_) => "Accepted",
            Self::ConfirmReplacement { .. } => "ConfirmReplacement",
            Self::Rejected(_) => "Rejected",
            Self::ReadFailed(_) => "ReadFailed",
        })
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Choose,
    Confirm,
    Read,
}

pub(in crate::session) struct PendingPicker {
    token: Token,
    epoch: u64,
    revision: Revision,
    operation: u64,
    phase: Phase,
    source: Option<Source>,
}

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

    pub(in crate::session) fn receipt_token(&self) -> Option<Token> {
        matches!(self.phase, Phase::Choose | Phase::Read).then_some(self.token)
    }

    fn finish(self, core: &Core, state: &State, status: Option<AttachmentPickerStatus>) -> Reply {
        let mut reply = Reply {
            effects: Vec::new(),
            events: status.into_iter().map(Event::AttachmentPicker).collect(),
        };
        if let Some(reference) = self.cleanup() {
            core.release_access_refs(state, vec![reference], &mut reply);
        }
        reply
    }

    pub(in crate::session) fn cleanup(self) -> Option<String> {
        self.source.map(|source| source.reference)
    }

    fn queue(
        mut self,
        state: &mut State,
        phase: Phase,
        effect: impl FnOnce(Token) -> Effect,
    ) -> Reply {
        self.phase = phase;
        self.token = state.token();
        let token = self.token;
        self.park(state);
        Reply {
            effects: vec![effect(token)],
            events: vec![],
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

impl Core {
    pub fn pick_draft_attachment(
        &self,
        session: &str,
        revision: &Revision,
        operation: u64,
    ) -> Result<Reply, Error> {
        self.with(|state| {
            if state
                .unlocked
                .as_ref()
                .is_some_and(|vault| vault.draft_picker.is_some())
            {
                return Err(Error::Busy);
            }
            if revision.session != session {
                return Err(Error::StaleSession);
            }
            let pending = PendingPicker {
                token: 0,
                epoch: state.epoch,
                revision: revision.clone(),
                operation,
                phase: Phase::Choose,
                source: None,
            };
            pending.validate(state)?;
            Ok(
                pending.queue(state, Phase::Choose, |token| Effect::PickOpenFile {
                    token,
                    extensions: vec![],
                }),
            )
        })
    }

    pub fn decide_draft_attachment(&self, token: Token, replace: bool) -> Reply {
        self.with(|state| {
            let Some(mut pending) = state.unlocked.as_mut().and_then(|vault| {
                vault
                    .draft_picker
                    .take_if(|picker| picker.token == token && picker.phase == Phase::Confirm)
            }) else {
                return Reply::default();
            };
            if !replace {
                return pending.finish(self, state, None);
            }
            if let Err(error) = pending.validate(state) {
                return pending.finish(self, state, Some(AttachmentPickerStatus::Rejected(error)));
            }
            let source = pending.source.as_mut().expect("confirmation has a source");
            source.replace = true;
            let reference = source.reference.clone();
            pending.queue(state, Phase::Read, |token| Effect::ReadFile {
                token,
                reference,
                max_bytes: MAX_DATABASE_BYTES as u64,
            })
        })
    }

    pub(in crate::session) fn report_attachment_receipt(&self, outcome: Outcome) -> Reply {
        self.with(|state| {
            let token = match &outcome {
                Outcome::OpenFilePicked { token, .. } | Outcome::FileRead { token, .. } => *token,
                _ => return Reply::default(),
            };
            let Some(mut pending) = state.unlocked.as_mut().and_then(|vault| {
                vault
                    .draft_picker
                    .take_if(|picker| picker.receipt_token() == Some(token))
            }) else {
                return Reply::default();
            };
            if let Err(error) = pending.validate(state) {
                let mut reply =
                    pending.finish(self, state, Some(AttachmentPickerStatus::Rejected(error)));
                if let Outcome::OpenFilePicked {
                    result: Ok(Some(file)),
                    ..
                } = outcome
                {
                    self.release_access_refs(state, vec![file.reference], &mut reply);
                }
                return reply;
            }
            match (pending.phase, outcome) {
                (
                    Phase::Choose,
                    Outcome::OpenFilePicked {
                        result: Ok(None), ..
                    },
                ) => pending.finish(self, state, None),
                (
                    Phase::Choose,
                    Outcome::OpenFilePicked {
                        result: Ok(Some(file)),
                        ..
                    },
                ) => {
                    pending.source = Some(Source {
                        reference: file.reference,
                        name: Zeroizing::new(file.display_name),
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
                        Ok(form.attachments.iter().any(|item| item.name == source.name))
                    })();
                    match same_name {
                        Ok(true) => {
                            let name = source.name.clone();
                            pending.phase = Phase::Confirm;
                            pending.token = state.token();
                            let token = pending.token;
                            pending.park(state);
                            Reply {
                                effects: vec![],
                                events: vec![Event::AttachmentPicker(
                                    AttachmentPickerStatus::ConfirmReplacement { token, name },
                                )],
                            }
                        }
                        Ok(false) => {
                            let reference = source.reference.clone();
                            pending.queue(state, Phase::Read, |token| Effect::ReadFile {
                                token,
                                reference,
                                max_bytes: MAX_DATABASE_BYTES as u64,
                            })
                        }
                        Err(error) => pending.finish(
                            self,
                            state,
                            Some(AttachmentPickerStatus::Rejected(error)),
                        ),
                    }
                }
                (
                    Phase::Read,
                    Outcome::FileRead {
                        result: Ok(FileRead { bytes, .. }),
                        ..
                    },
                ) => {
                    let result = (|| -> Result<View, Error> {
                        let source = pending.source.as_ref().expect("read has a source");
                        let session = &pending.revision.session;
                        let unlocked = super::authorized_mut(state.unlocked.as_mut(), session)?;
                        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
                        let upload = unlocked.drafts.begin_attachment(
                            session,
                            auth,
                            &pending.revision,
                            source.name.clone(),
                            bytes.len(),
                            source.replace,
                        )?;
                        let staged = (|| -> Result<View, Error> {
                            for (index, chunk) in bytes.chunks(CHUNK_BYTES).enumerate() {
                                unlocked.drafts.append_attachment_chunk(
                                    session,
                                    auth,
                                    &upload,
                                    index * CHUNK_BYTES,
                                    Zeroizing::new(chunk.to_vec()),
                                )?;
                            }
                            unlocked.drafts.finish_attachment(
                                session,
                                auth,
                                &upload,
                                pending.operation,
                            )
                        })();
                        if staged.is_err() {
                            unlocked.drafts.cancel_attachment_upload(&upload);
                        }
                        staged
                    })();
                    pending.finish(
                        self,
                        state,
                        Some(match result {
                            Ok(view) => AttachmentPickerStatus::Accepted(Box::new(view)),
                            Err(error) => AttachmentPickerStatus::Rejected(error),
                        }),
                    )
                }
                (
                    _,
                    Outcome::OpenFilePicked {
                        result: Err(error), ..
                    }
                    | Outcome::FileRead {
                        result: Err(error), ..
                    },
                ) => pending.finish(
                    self,
                    state,
                    Some(if error == FileError::TooLarge {
                        AttachmentPickerStatus::Rejected(Error::Limit)
                    } else {
                        AttachmentPickerStatus::ReadFailed(error)
                    }),
                ),
                _ => pending.finish(
                    self,
                    state,
                    Some(AttachmentPickerStatus::ReadFailed(FileError::Io)),
                ),
            }
        })
    }
}
