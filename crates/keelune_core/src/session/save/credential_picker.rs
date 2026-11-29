//! Read one user-selected key file into a session- and snapshot-bound slot.

use std::{fs::File, io::Read};

use super::{Core, Error, FileIdentity, FileResult, State, Token, save_workspace};
use crate::{
    Effect, FileError, FileRequest, FileSelection, Reply, Zeroizing,
    kdbx::{MAX_KEYFILE_BYTES, canonical_keyfile},
};

#[derive(Default)]
pub struct CredentialPickerReply {
    pub effects: Vec<Effect>,
    pub selection: Option<CredentialKeyFileSelection>,
    pub issue: Option<Error>,
}

pub struct CredentialKeyFileSelection {
    pub reference: Token,
    pub display_name: String,
}

#[derive(Default)]
pub(in crate::session) struct CredentialPicker {
    pending: Option<Pick>,
    selected: Option<Selected>,
}

struct Binding {
    epoch: u64,
    owner: Owner,
    source_identity: FileIdentity,
}

#[derive(PartialEq, Eq)]
enum Owner {
    Workspace { session: String, snapshot: Token },
    Recovery { challenge: Token },
}

struct Selected {
    binding: Binding,
    reference: Token,
    file: FileSelection,
    factor: Zeroizing<String>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Choosing,
    StartingAccess,
    Opening,
    Reading,
}

struct Pick {
    binding: Binding,
    token: Token,
    phase: Phase,
    source: Option<FileSelection>,
    lease: Option<String>,
}

impl Binding {
    fn validate(&self, state: &State) -> Result<(), Error> {
        if state.epoch != self.epoch {
            return Err(Error::CredentialExpired);
        }
        match &self.owner {
            Owner::Workspace { session, snapshot } => {
                let vault = save_workspace(state, session)?;
                (vault.snapshot == *snapshot)
                    .then_some(())
                    .ok_or(Error::CredentialExpired)
            }
            Owner::Recovery { challenge } => {
                state.waiting_credential_recovery(*challenge).map(|_| ())
            }
        }
    }
}

impl Pick {
    fn queue(
        mut self,
        state: &mut State,
        phase: Phase,
        request: FileRequest,
    ) -> CredentialPickerReply {
        self.phase = phase;
        self.token = state.token();
        let token = self.token;
        state.credential_picker.pending = Some(self);
        CredentialPickerReply {
            effects: vec![Effect::Access { token, request }],
            ..Default::default()
        }
    }

    fn resources(self) -> (Option<String>, Option<String>) {
        (self.lease, self.source.map(|file| file.reference))
    }
}

impl CredentialPicker {
    pub(super) fn is_picking(&self) -> bool {
        self.pending.is_some()
    }

    pub(in crate::session) fn retains(&self, reference: &str) -> bool {
        self.selected
            .as_ref()
            .is_some_and(|selected| selected.file.reference == reference)
            || self
                .pending
                .as_ref()
                .and_then(|pick| pick.source.as_ref())
                .is_some_and(|file| file.reference == reference)
    }
}

impl State {
    pub(in crate::session) fn discard_credential_key_after_save(&mut self) -> Option<String> {
        self.credential_picker
            .selected
            .take()
            .map(|selected| selected.file.reference)
    }

    pub(in crate::session) fn clear_credential_picker_on_lock(&mut self, reply: &mut Reply) {
        let previous = self.discard_credential_key_after_save();
        let (lease, pending) = self
            .credential_picker
            .pending
            .take()
            .map(Pick::resources)
            .unwrap_or_default();
        if let Some(lease) = lease {
            reply.effects.push(Effect::EndAccess { lease });
        }
        for reference in previous.into_iter().chain(pending) {
            let retained = self
                .pending_save
                .as_ref()
                .is_some_and(|save| save.uses_reference(&reference))
                || self.access_retains_reference(&reference);
            let effect = Effect::ReleaseReference { reference };
            if !retained && !reply.effects.contains(&effect) {
                reply.effects.push(effect);
            }
        }
    }
}

pub(super) fn credential_key<'a>(
    state: &'a State,
    session: &str,
    reference: Token,
) -> Result<(&'a FileSelection, &'a Zeroizing<String>), Error> {
    let key = state
        .credential_picker
        .selected
        .as_ref()
        .filter(|key| key.reference == reference && matches!(&key.binding.owner, Owner::Workspace { session: owner, .. } if owner == session))
        .ok_or(Error::CredentialExpired)?;
    key.binding.validate(state)?;
    Ok((&key.file, &key.factor))
}

pub(super) fn recovery_key(
    state: &State,
    challenge: Token,
    reference: Token,
) -> Result<(&FileSelection, &Zeroizing<String>), Error> {
    let key = state
        .credential_picker
        .selected
        .as_ref()
        .filter(|key| {
            key.reference == reference && key.binding.owner == (Owner::Recovery { challenge })
        })
        .ok_or(Error::CredentialExpired)?;
    key.binding.validate(state)?;
    Ok((&key.file, &key.factor))
}

impl Core {
    pub fn pick_credential_key_file(&self, session: &str) -> Result<CredentialPickerReply, Error> {
        self.with(|state| {
            if state.credential_picker.pending.is_some() || state.pending_save.is_some() {
                return Err(Error::Busy);
            }
            let snapshot = save_workspace(state, session)?.snapshot;
            let binding = Binding {
                epoch: state.epoch,
                owner: Owner::Workspace {
                    session: session.to_owned(),
                    snapshot,
                },
                source_identity: state.non_draft_source(session)?.identity,
            };
            Ok(begin_pick(state, binding))
        })
    }

    pub fn pick_recovery_key_file(&self, challenge: Token) -> Result<CredentialPickerReply, Error> {
        self.with(|state| {
            if state.credential_picker.is_picking() || state.pending_save.is_some() {
                return Err(Error::Busy);
            }
            let binding = Binding {
                epoch: state.epoch,
                owner: Owner::Recovery { challenge },
                source_identity: state
                    .waiting_credential_recovery(challenge)?
                    .original
                    .identity
                    .clone(),
            };
            Ok(begin_pick(state, binding))
        })
    }

    pub fn clear_credential_key_file(
        &self,
        session: &str,
        reference: Token,
    ) -> Result<Reply, Error> {
        self.with(|state| {
            credential_key(state, session, reference)?;
            let mut reply = Reply::default();
            if let Some(reference) = state.discard_credential_key_after_save() {
                self.release_access_refs(state, vec![reference], &mut reply);
            }
            Ok(reply)
        })
    }

    pub fn report_credential_key_file(
        &self,
        token: Token,
        result: FileResult,
    ) -> CredentialPickerReply {
        let opened = self.with(|state| self.receive_credential_file(state, token, result));
        match opened {
            Ok((file, identity, original)) => {
                let factor = read_key_file(file, identity, original);
                self.with(|state| self.finish_credential_file(state, token, factor))
            }
            Err(reply) => *reply,
        }
    }

    fn receive_credential_file(
        &self,
        state: &mut State,
        token: Token,
        result: FileResult,
    ) -> Result<(File, Option<FileIdentity>, FileIdentity), Box<CredentialPickerReply>> {
        let current = state
            .credential_picker
            .pending
            .take_if(|pick| pick.token == token && pick.phase != Phase::Reading);
        let mut pick = match current {
            Some(pick) => pick,
            None => {
                return Err(Box::new(self.release_key_receipt(
                    state,
                    result,
                    CredentialPickerReply::default(),
                )));
            }
        };
        if let Err(issue) = pick.binding.validate(state) {
            let reply = self.end_key_pick(state, pick, Some(issue));
            return Err(Box::new(self.release_key_receipt(state, result, reply)));
        }
        let reply = match (pick.phase, result) {
            (Phase::Choosing, FileResult::Selected(None)) => self.end_key_pick(state, pick, None),
            (Phase::Choosing, FileResult::Selected(Some(file))) => {
                let reference = file.reference.clone();
                pick.source = Some(file);
                pick.queue(
                    state,
                    Phase::StartingAccess,
                    FileRequest::BeginAccess { reference },
                )
            }
            (Phase::StartingAccess, FileResult::Lease(lease)) => {
                pick.lease = Some(lease.clone());
                pick.queue(state, Phase::Opening, FileRequest::OpenFile { lease })
            }
            (Phase::Opening, FileResult::Opened { file, identity }) => {
                let original = pick.binding.source_identity.clone();
                pick.phase = Phase::Reading;
                state.credential_picker.pending = Some(pick);
                return Ok((file, identity, original));
            }
            (_, FileResult::Failed(error)) => {
                self.end_key_pick(state, pick, Some(Error::Read(error)))
            }
            (_, unexpected) => {
                let reply = self.end_key_pick(state, pick, Some(Error::Read(FileError::Io)));
                self.release_key_receipt(state, unexpected, reply)
            }
        };
        Err(Box::new(reply))
    }

    fn finish_credential_file(
        &self,
        state: &mut State,
        token: Token,
        factor: Result<Zeroizing<String>, Error>,
    ) -> CredentialPickerReply {
        let Some(mut pick) = state
            .credential_picker
            .pending
            .take_if(|pick| pick.token == token && pick.phase == Phase::Reading)
        else {
            return CredentialPickerReply::default();
        };
        let factor = match factor.and_then(|factor| {
            pick.binding.validate(state)?;
            if state.pending_save.is_some() {
                return Err(Error::Busy);
            }
            Ok(factor)
        }) {
            Ok(factor) => factor,
            Err(issue) => return self.end_key_pick(state, pick, Some(issue)),
        };
        let file = pick.source.take().expect("opened key file has a selection");
        let reference = state.token();
        let display_name = file.file_name.clone();
        let lease = pick.lease.take().expect("opened key file has a lease");
        let old = state.credential_picker.selected.replace(Selected {
            binding: pick.binding,
            reference,
            file,
            factor,
        });
        let mut reply = Reply::default();
        reply.effects.push(Effect::EndAccess { lease });
        if let Some(old) = old {
            self.release_access_refs(state, vec![old.file.reference], &mut reply);
        }
        CredentialPickerReply {
            effects: reply.effects,
            selection: Some(CredentialKeyFileSelection {
                reference,
                display_name,
            }),
            issue: None,
        }
    }

    fn end_key_pick(
        &self,
        state: &State,
        pick: Pick,
        issue: Option<Error>,
    ) -> CredentialPickerReply {
        let (lease, reference) = pick.resources();
        let mut reply = Reply::default();
        if let Some(lease) = lease {
            reply.effects.push(Effect::EndAccess { lease });
        }
        if let Some(reference) = reference {
            self.release_access_refs(state, vec![reference], &mut reply);
        }
        CredentialPickerReply {
            effects: reply.effects,
            issue,
            selection: None,
        }
    }

    fn release_key_receipt(
        &self,
        state: &State,
        result: FileResult,
        mut picked: CredentialPickerReply,
    ) -> CredentialPickerReply {
        match result {
            FileResult::Selected(Some(file)) => {
                let mut reply = Reply {
                    effects: picked.effects,
                    ..Default::default()
                };
                self.release_access_refs(state, vec![file.reference], &mut reply);
                picked.effects = reply.effects;
            }
            FileResult::Lease(lease)
                if state
                    .credential_picker
                    .pending
                    .as_ref()
                    .and_then(|pick| pick.lease.as_ref())
                    != Some(&lease) =>
            {
                let effect = Effect::EndAccess { lease };
                if !picked.effects.contains(&effect) {
                    picked.effects.push(effect);
                }
            }
            _ => {}
        }
        picked
    }
}

fn begin_pick(state: &mut State, binding: Binding) -> CredentialPickerReply {
    Pick {
        binding,
        token: 0,
        phase: Phase::Choosing,
        source: None,
        lease: None,
    }
    .queue(
        state,
        Phase::Choosing,
        FileRequest::PickOpenFile { extensions: vec![] },
    )
}

fn read_key_file(
    mut file: File,
    identity: Option<FileIdentity>,
    original: FileIdentity,
) -> Result<Zeroizing<String>, Error> {
    let identity = identity
        .filter(|identity| !identity.value.is_empty() && !identity.scope.is_empty())
        .ok_or(Error::CredentialKeyFile)?;
    if identity == original {
        return Err(Error::CredentialSameFile);
    }
    let stat = file.metadata().map_err(|_| Error::Read(FileError::Io))?;
    if !stat.is_file() || stat.len() > MAX_KEYFILE_BYTES as u64 {
        return Err(Error::CredentialKeyFile);
    }
    let mut bytes = Zeroizing::new(Vec::new());
    (&mut file)
        .take(MAX_KEYFILE_BYTES as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| Error::Read(FileError::Io))?;
    let after = file.metadata().map_err(|_| Error::Read(FileError::Io))?;
    if bytes.len() > MAX_KEYFILE_BYTES
        || bytes.len() as u64 != stat.len()
        || stat.len() != after.len()
        || stat.modified().ok() != after.modified().ok()
    {
        return Err(Error::CredentialKeyFile);
    }
    canonical_keyfile(&bytes).map_err(|_| Error::CredentialKeyFile)
}
