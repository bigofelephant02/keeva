//! One unlocked key-file selector backed by bounded platform reads.
use zeroize::Zeroizing;

use super::super::{
    Core, Effect, Event as SessionEvent, FileError, FileIdentity, FileRead, FileSelection, Outcome,
    Reply, State, Token, workspace,
};
use super::{Error, Event, save_workspace};
use crate::kdbx::{MAX_KEYFILE_BYTES, canonical_keyfile};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CredentialKeyFileSelection {
    pub reference: Token,
    pub display_name: String,
}

#[derive(Default)]
pub(in crate::session) struct CredentialPicker {
    pending: Option<Pick>,
    selected: Option<Selected>,
}

struct Pick {
    token: Token,
    snapshot: Token,
    original: FileIdentity,
    phase: Phase,
    source: Option<FileSelection>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Choosing,
    Reading,
}

struct Selected {
    snapshot: Token,
    reference: Token,
    file: FileSelection,
    factor: Zeroizing<String>,
}

impl CredentialPicker {
    pub(in crate::session) fn retains(&self, reference: &str) -> bool {
        self.pending
            .as_ref()
            .and_then(|p| p.source.as_ref())
            .is_some_and(|f| f.reference == reference)
            || self
                .selected
                .as_ref()
                .is_some_and(|s| s.file.reference == reference)
    }

    pub(in crate::session) fn owns_token(&self, token: Token) -> bool {
        self.pending
            .as_ref()
            .is_some_and(|pick| pick.token == token)
    }

    pub(in crate::session) fn clear_selected_without_release(&mut self) {
        self.selected = None;
    }

    pub(in crate::session) fn cleanup(&mut self) -> Vec<String> {
        self.pending
            .take()
            .and_then(|pick| pick.source)
            .into_iter()
            .chain(self.selected.take().map(|selected| selected.file))
            .map(|file| file.reference)
            .collect()
    }
}

pub(super) fn selected<'a>(
    state: &'a State,
    session: &str,
    reference: Token,
) -> Result<(&'a FileSelection, &'a Zeroizing<String>), Error> {
    let vault = save_workspace(state, session)?;
    let selected = vault
        .credential_picker
        .selected
        .as_ref()
        .filter(|s| s.reference == reference && s.snapshot == vault.snapshot)
        .ok_or(Error::CredentialExpired)?;
    Ok((&selected.file, &selected.factor))
}

impl Core {
    pub fn pick_credential_key_file(&self, session: &str) -> Result<Reply, Error> {
        self.with(|state| {
            let vault = save_workspace(state, session)?;
            if state.pending_save.is_some() || vault.credential_picker.pending.is_some() {
                return Err(Error::Busy);
            }
            let snapshot = vault.snapshot;
            let original = state.non_draft_source(session)?.identity;
            let token = state.token();
            workspace::unlocked_mut(state, session)
                .map_err(|_| Error::Stale)?
                .credential_picker
                .pending = Some(Pick {
                token,
                snapshot,
                original,
                phase: Phase::Choosing,
                source: None,
            });
            Ok(Reply {
                effects: vec![Effect::PickOpenFile {
                    token,
                    extensions: vec![],
                }],
                events: vec![],
            })
        })
    }

    pub fn clear_credential_key_file(
        &self,
        session: &str,
        reference: Token,
    ) -> Result<Reply, Error> {
        self.with(|state| {
            let vault = workspace::unlocked_mut(state, session).map_err(|_| Error::Stale)?;
            let mut reply = Reply::default();
            if let Some(selected) = vault
                .credential_picker
                .selected
                .take_if(|s| s.reference == reference)
            {
                self.release_access_refs(state, vec![selected.file.reference], &mut reply);
            }
            Ok(reply)
        })
    }

    pub(in crate::session) fn receive_credential_picker(
        &self,
        state: &mut State,
        outcome: Outcome,
    ) -> Reply {
        let mut reply = Reply::default();
        let token = match &outcome {
            Outcome::OpenFilePicked { token, .. } | Outcome::FileRead { token, .. } => *token,
            _ => return reply,
        };
        let Some(mut pick) = state
            .unlocked
            .as_mut()
            .and_then(|v| v.credential_picker.pending.take_if(|p| p.token == token))
        else {
            if let Outcome::OpenFilePicked {
                result: Ok(Some(file)),
                ..
            } = outcome
            {
                self.release_access_refs(state, vec![file.reference], &mut reply);
            }
            return reply;
        };
        let valid = state.pending_save.is_none()
            && state.unlocked.as_ref().is_some_and(|v| {
                v.snapshot == pick.snapshot && workspace::write_restriction(state, v).is_none()
            });
        if !valid {
            let mut refs: Vec<String> = pick.source.into_iter().map(|f| f.reference).collect();
            if let Outcome::OpenFilePicked {
                result: Ok(Some(file)),
                ..
            } = outcome
            {
                refs.push(file.reference);
            }
            self.release_access_refs(state, refs, &mut reply);
            return reply;
        }
        match (pick.phase, outcome) {
            (
                Phase::Choosing,
                Outcome::OpenFilePicked {
                    result: Ok(None), ..
                },
            ) => {}
            (
                Phase::Choosing,
                Outcome::OpenFilePicked {
                    result: Ok(Some(file)),
                    ..
                },
            ) => {
                let reference = file.reference.clone();
                let next = state.token();
                pick.token = next;
                pick.phase = Phase::Reading;
                pick.source = Some(file);
                state
                    .unlocked
                    .as_mut()
                    .expect("active vault")
                    .credential_picker
                    .pending = Some(pick);
                reply.effects.push(Effect::ReadFile {
                    token: next,
                    reference,
                    max_bytes: MAX_KEYFILE_BYTES as u64,
                });
            }
            (
                Phase::Reading,
                Outcome::FileRead {
                    result:
                        Ok(FileRead {
                            bytes, identity, ..
                        }),
                    ..
                },
            ) => {
                let file = pick.source.take().expect("reading key file has selection");
                let validated = (|| {
                    let id = identity
                        .filter(|i| !i.scope.is_empty() && !i.value.is_empty())
                        .ok_or(Error::CredentialKeyFile)?;
                    if id == pick.original {
                        return Err(Error::CredentialSameFile);
                    }
                    if bytes.len() > MAX_KEYFILE_BYTES {
                        return Err(Error::CredentialKeyFile);
                    }
                    canonical_keyfile(&bytes).map_err(|_| Error::CredentialKeyFile)
                })();
                match validated {
                    Ok(factor) => {
                        let reference = state.token();
                        let display_name = file.display_name.clone();
                        let old = state
                            .unlocked
                            .as_mut()
                            .expect("active vault")
                            .credential_picker
                            .selected
                            .replace(Selected {
                                snapshot: pick.snapshot,
                                reference,
                                file,
                                factor,
                            });
                        if let Some(old) = old {
                            self.release_access_refs(state, vec![old.file.reference], &mut reply);
                        }
                        reply
                            .events
                            .push(SessionEvent::Save(Event::CredentialKeyFilePicked(
                                CredentialKeyFileSelection {
                                    reference,
                                    display_name,
                                },
                            )));
                    }
                    Err(error) => {
                        self.release_access_refs(state, vec![file.reference], &mut reply);
                        reply
                            .events
                            .push(SessionEvent::Save(Event::CredentialKeyFileFailed(error)));
                    }
                }
            }
            (
                _,
                Outcome::OpenFilePicked {
                    result: Err(error), ..
                }
                | Outcome::FileRead {
                    result: Err(error), ..
                },
            ) => {
                if let Some(file) = pick.source {
                    self.release_access_refs(state, vec![file.reference], &mut reply);
                }
                let issue = if error == FileError::TooLarge {
                    Error::CredentialKeyFile
                } else {
                    Error::Read(error)
                };
                reply
                    .events
                    .push(SessionEvent::Save(Event::CredentialKeyFileFailed(issue)));
            }
            _ => {
                if let Some(file) = pick.source {
                    self.release_access_refs(state, vec![file.reference], &mut reply);
                }
            }
        }
        reply
    }
}
