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
            http_tasks: Vec::new(),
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
        self.token = state
            .tokens
            .issue(crate::session::TokenOwner::DraftAttachmentPicker);
        let token = self.token;
        self.park(state);
        Reply {
            http_tasks: Vec::new(),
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
            let Some(token) = receipt_token(&outcome) else {
                return Reply::default();
            };
            let Some(pending) = state.unlocked.as_mut().and_then(|vault| {
                vault
                    .draft_picker
                    .take_if(|picker| picker.receipt_token() == Some(token))
            }) else {
                if state.tokens.owner(token)
                    == Some(crate::session::TokenOwner::DraftAttachmentPicker)
                {
                    state.tokens.remove(token);
                }
                let mut reply = Reply::default();
                self.release_late_file_receipt(state, token, outcome, None, &mut reply);
                return reply;
            };
            state.tokens.remove(token);
            if let Err(error) = pending.validate(state) {
                let mut reply =
                    pending.finish(self, state, Some(AttachmentPickerStatus::Rejected(error)));
                self.release_incoming_pick_ref(state, &outcome, &mut reply);
                return reply;
            }
            self.handle_picker_outcome(state, pending, outcome)
        })
    }

    fn release_incoming_pick_ref(&self, state: &State, outcome: &Outcome, reply: &mut Reply) {
        if let Outcome::OpenFilePicked {
            result: Ok(Some(file)),
            ..
        } = outcome
        {
            self.release_access_refs(state, vec![file.reference.clone()], reply);
        }
    }

    fn handle_picker_outcome(
        &self,
        state: &mut State,
        mut pending: PendingPicker,
        outcome: Outcome,
    ) -> Reply {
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
            ) => self.handle_picked_file(state, &mut pending, file),
            (
                Phase::Read,
                Outcome::FileRead {
                    result: Ok(FileRead { bytes, .. }),
                    ..
                },
            ) => self.stage_read_attachment(state, pending, bytes),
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
            (_, unexpected) => {
                let mut reply = pending.finish(
                    self,
                    state,
                    Some(AttachmentPickerStatus::ReadFailed(FileError::Io)),
                );
                self.release_incoming_pick_ref(state, &unexpected, &mut reply);
                reply
            }
        }
    }

    fn handle_picked_file(
        &self,
        state: &mut State,
        pending: &mut PendingPicker,
        file: crate::FileSelection,
    ) -> Reply {
        let Some(display_name) = file.display_name else {
            let taken = std::mem::replace(
                pending,
                PendingPicker {
                    token: 0,
                    epoch: 0,
                    revision: pending.revision.clone(),
                    operation: 0,
                    phase: Phase::Choose,
                    source: None,
                },
            );
            let mut reply = taken.finish(
                self,
                state,
                Some(AttachmentPickerStatus::Rejected(
                    Error::InvalidAttachmentName,
                )),
            );
            self.release_access_refs(state, vec![file.reference], &mut reply);
            return reply;
        };
        pending.source = Some(Source {
            reference: file.reference,
            name: Zeroizing::new(display_name),
            replace: false,
        });
        let taken = std::mem::replace(
            pending,
            PendingPicker {
                token: 0,
                epoch: 0,
                revision: pending.revision.clone(),
                operation: 0,
                phase: Phase::Choose,
                source: None,
            },
        );
        let source = taken.source.as_ref().expect("selected source");
        let same_name = (|| {
            validate_name(&source.name)?;
            let unlocked = super::authorized(state.unlocked.as_ref(), &taken.revision.session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            let form = &unlocked
                .drafts
                .current_record(&taken.revision.session, auth, &taken.revision)?
                .payload
                .form;
            Ok(form.attachments.iter().any(|item| item.name == source.name))
        })();
        match same_name {
            Ok(true) => {
                let name = source.name.clone();
                let mut next = taken;
                next.phase = Phase::Confirm;
                next.token = state.token();
                let token = next.token;
                next.park(state);
                Reply {
                    http_tasks: Vec::new(),
                    effects: vec![],
                    events: vec![Event::AttachmentPicker(
                        AttachmentPickerStatus::ConfirmReplacement { token, name },
                    )],
                }
            }
            Ok(false) => {
                let reference = source.reference.clone();
                taken.queue(state, Phase::Read, |token| Effect::ReadFile {
                    token,
                    reference,
                    max_bytes: MAX_DATABASE_BYTES as u64,
                })
            }
            Err(error) => taken.finish(self, state, Some(AttachmentPickerStatus::Rejected(error))),
        }
    }

    fn stage_read_attachment(
        &self,
        state: &mut State,
        pending: PendingPicker,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Reply {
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
                unlocked
                    .drafts
                    .finish_attachment(session, auth, &upload, pending.operation)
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
}

fn receipt_token(outcome: &Outcome) -> Option<Token> {
    match outcome {
        Outcome::OpenFilePicked { token, .. } | Outcome::FileRead { token, .. } => Some(*token),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::tests::{PASSWORD, fixture, unlock_fixture};
    use crate::{Effect, FileSelection, Outcome};

    #[test]
    fn late_or_mismatched_picker_receipt_releases_file_reference_and_token() {
        let dir = tempfile::tempdir().unwrap();
        let core = Core::new();
        core.start(dir.path().to_owned());
        unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 0);
        let session = core.workspace_start(1).unwrap().session;
        let draft = core
            .begin_draft(
                &session,
                super::super::Target::New {
                    template: super::super::Template::Login,
                    group: None,
                },
            )
            .unwrap();

        let pick = core
            .pick_draft_attachment(&session, &draft.revision, 1)
            .unwrap();
        let [
            Effect::PickOpenFile {
                token: pick_token, ..
            },
        ] = pick.effects.as_slice()
        else {
            panic!("expected PickOpenFile");
        };

        // Simulate picker cleared before OS receipt arrives while token still maps to DraftAttachmentPicker.
        core.with(|state| {
            state.unlocked.as_mut().unwrap().draft_picker = None;
        });

        let late = core.report(
            Outcome::OpenFilePicked {
                token: *pick_token,
                result: Ok(Some(FileSelection {
                    reference: "late-picker-ref".into(),
                    display_name: Some("late.bin".into()),
                    directory: None,
                    writable: Some(true),
                })),
            },
            0,
        );
        assert!(late.effects.contains(&Effect::ReleaseReference {
            reference: "late-picker-ref".into(),
        }));
        assert!(core.with(|state| state.tokens.owner(*pick_token).is_none()));
    }
}
