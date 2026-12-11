//! Select or create a key file before changing the vault's credentials.
use zeroize::Zeroizing;

use super::super::{
    Core, CreatedFile, Effect, Event as SessionEvent, FileError, FileIdentity, FileRead,
    FileSelection, Outcome, Reply, State, Token, Unlocked, workspace,
};
use super::{Error, Event, save_workspace};
use crate::kdbx::{GeneratedKeyFile, MAX_KEYFILE_BYTES, canonical_keyfile};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CredentialKeyFileSelection {
    pub reference: Token,
    pub display_name: Option<String>,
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
}

enum Phase {
    ChoosingExisting,
    ChoosingDestination(GeneratedKeyFile),
    Writing {
        grant: String,
        canonical: Zeroizing<String>,
        claimed: bool,
    },
    ReadingGenerated {
        grant: String,
        file: CreatedFile,
        canonical: Zeroizing<String>,
    },
    ReadingExisting(FileSelection),
}

impl Phase {
    fn reference(&self) -> Option<&str> {
        match self {
            Self::ReadingGenerated { file, .. } => Some(&file.reference),
            Self::ReadingExisting(file) => Some(&file.reference),
            _ => None,
        }
    }

    fn accepts(&self, outcome: &Outcome) -> bool {
        matches!(
            (self, outcome),
            (Self::ChoosingExisting, Outcome::OpenFilePicked { .. })
                | (Self::ChoosingDestination(_), Outcome::SaveFilePicked { .. })
                | (
                    Self::Writing { claimed: true, .. },
                    Outcome::NewFileWritten { .. }
                )
                | (
                    Self::ReadingExisting(_) | Self::ReadingGenerated { .. },
                    Outcome::FileRead { .. }
                )
        )
    }

    fn may_have_written(&self) -> bool {
        matches!(
            self,
            Self::Writing { claimed: true, .. } | Self::ReadingGenerated { .. }
        )
    }
}

struct Selected {
    snapshot: Token,
    reference: Token,
    file: FileSelection,
    factor: Zeroizing<String>,
}

impl CredentialPicker {
    pub(in crate::session) fn retains(&self, reference: &str) -> bool {
        self.pending.as_ref().and_then(|p| p.phase.reference()) == Some(reference)
            || self
                .selected
                .as_ref()
                .is_some_and(|s| s.file.reference == reference)
    }

    pub(in crate::session) fn uses_grant(&self, grant: &str) -> bool {
        matches!(self.pending.as_ref().map(|p| &p.phase),
            Some(Phase::Writing { grant: active, .. } | Phase::ReadingGenerated { grant: active, .. })
                if active == grant)
    }

    pub(super) fn generating(&self) -> bool {
        self.pending.as_ref().is_some_and(|pick| {
            matches!(
                pick.phase,
                Phase::ChoosingDestination(_)
                    | Phase::Writing { .. }
                    | Phase::ReadingGenerated { .. }
            )
        })
    }

    pub(in crate::session) fn clear_selected_without_release(&mut self) {
        self.selected = None;
    }

    pub(in crate::session) fn cleanup(
        &mut self,
        reply: &mut Reply,
        retired_writes: &mut std::collections::HashMap<Token, String>,
        tokens: &mut super::super::TokenRegistry,
    ) -> Vec<String> {
        let mut refs = Vec::new();
        if let Some(pick) = self.pending.take() {
            match pick.phase {
                Phase::Writing {
                    grant,
                    claimed: false,
                    ..
                } => {
                    tokens.remove(pick.token);
                    reply.effects.push(Effect::DiscardSaveGrant { grant });
                }
                Phase::Writing {
                    grant,
                    claimed: true,
                    ..
                } => {
                    retired_writes.insert(pick.token, grant);
                    tokens.retire(pick.token, super::super::TokenOwner::RetiredFile);
                }
                phase => {
                    tokens.remove(pick.token);
                    refs.extend(phase.reference().map(str::to_owned));
                }
            }
        }
        refs.extend(self.selected.take().map(|s| s.file.reference));
        refs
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

fn suggested_name(name: &str) -> String {
    let mut budget = 200;
    let stem: String = name
        .chars()
        .filter(|c| {
            !c.is_control() && !matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
        })
        .map(|c| {
            if matches!(c, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|') {
                '_'
            } else {
                c
            }
        })
        .take_while(|c| {
            if c.len_utf8() > budget {
                return false;
            }
            budget -= c.len_utf8();
            true
        })
        .collect();
    let stem = stem.trim_matches(|c: char| c == '.' || c.is_whitespace());
    let prefix = stem.split('.').next().unwrap_or("").to_ascii_uppercase();
    let reserved = matches!(prefix.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || prefix
            .strip_prefix("COM")
            .or_else(|| prefix.strip_prefix("LPT"))
            .is_some_and(|digit| {
                digit.len() == 1 && digit.as_bytes()[0].is_ascii_digit()
                    || matches!(digit, "¹" | "²" | "³")
            });
    if stem.is_empty() || reserved {
        "KeyFile.keyx".into()
    } else {
        format!("{stem}.keyx")
    }
}

fn pick_context<'a>(
    state: &'a State,
    session: &str,
) -> Result<(&'a Unlocked, FileIdentity), Error> {
    let vault = save_workspace(state, session)?;
    if state.save.pending.is_some() || vault.credential_picker.pending.is_some() {
        return Err(Error::Busy);
    }
    Ok((vault, state.non_draft_source(session)?.identity))
}

fn retain_pick(state: &mut State, snapshot: Token, original: FileIdentity, phase: Phase) -> Token {
    let token = state
        .tokens
        .issue(super::super::TokenOwner::CredentialKeyPicker);
    state
        .unlocked
        .as_mut()
        .expect("active vault")
        .credential_picker
        .pending = Some(Pick {
        token,
        snapshot,
        original,
        phase,
    });
    token
}

fn validate_existing(original: &FileIdentity, read: &FileRead) -> Result<Zeroizing<String>, Error> {
    let identity = usable_identity(read.identity.as_ref()).ok_or(Error::CredentialKeyFile)?;
    if identity == original {
        return Err(Error::CredentialSameFile);
    }
    canonical_keyfile(&read.bytes).map_err(|_| Error::CredentialKeyFile)
}

fn usable_identity(identity: Option<&FileIdentity>) -> Option<&FileIdentity> {
    identity.filter(|i| !i.scope.is_empty() && !i.value.is_empty())
}

fn validate_generated(
    original: &FileIdentity,
    file: CreatedFile,
    canonical: Zeroizing<String>,
    read: FileRead,
) -> Result<(FileSelection, Zeroizing<String>), Error> {
    usable_identity(file.identity.as_ref())
        .filter(|i| Some(*i) == read.identity.as_ref() && *i != original)
        .ok_or(Error::OutcomeUncertain)?;
    let factor = canonical_keyfile(&read.bytes).map_err(|_| Error::OutcomeUncertain)?;
    if factor != canonical {
        return Err(Error::OutcomeUncertain);
    }
    Ok((
        FileSelection {
            reference: file.reference,
            display_name: file.display_name,
            directory: file.directory,
            writable: read.writable,
        },
        factor,
    ))
}

fn failed(reply: &mut Reply, error: Error) {
    reply
        .events
        .push(SessionEvent::Save(Event::CredentialKeyFileFailed(error)));
}

impl State {
    pub(in crate::session) fn claim_credential_key_write(&mut self, token: Token) -> bool {
        let Some(vault) = self.unlocked.as_mut() else {
            return false;
        };
        let Some(pick) = vault
            .credential_picker
            .pending
            .as_mut()
            .filter(|p| p.token == token && p.snapshot == vault.snapshot)
        else {
            return false;
        };
        if let Phase::Writing { claimed, .. } = &mut pick.phase {
            !std::mem::replace(claimed, true)
        } else {
            false
        }
    }
}

impl Core {
    pub fn pick_credential_key_file(&self, session: &str) -> Result<Reply, Error> {
        self.with(|state| {
            let (vault, original) = pick_context(state, session)?;
            let token = retain_pick(state, vault.snapshot, original, Phase::ChoosingExisting);
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::PickOpenFile {
                    token,
                    extensions: vec![],
                }],
                events: vec![],
            })
        })
    }

    pub fn generate_credential_key_file(&self, session: &str) -> Result<Reply, Error> {
        self.with(|state| {
            let (vault, original) = pick_context(state, session)?;
            let file_name = state
                .access
                .target
                .as_ref()
                .ok_or(Error::Unavailable)?
                .file_name
                .as_deref();
            let fallback = file_name
                .and_then(|name| {
                    name.rsplit_once('.')
                        .filter(|(_, ext)| ext.eq_ignore_ascii_case("kdbx"))
                        .map(|(stem, _)| stem)
                })
                .or(file_name)
                .unwrap_or("");
            let name = vault
                .database
                .meta
                .database_name
                .as_deref()
                .filter(|name| !name.trim().is_empty())
                .unwrap_or(fallback);
            let suggested_name = suggested_name(name);
            let key = GeneratedKeyFile::generate().map_err(|_| Error::Candidate)?;
            let token = retain_pick(
                state,
                vault.snapshot,
                original,
                Phase::ChoosingDestination(key),
            );
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::PickSaveFile {
                    token,
                    suggested_name,
                    extensions: vec!["keyx".into()],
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
            Outcome::OpenFilePicked { token, .. }
            | Outcome::SaveFilePicked { token, .. }
            | Outcome::NewFileWritten { token, .. }
            | Outcome::FileRead { token, .. } => *token,
            _ => return reply,
        };
        if let Outcome::SaveFilePicked {
            result: Ok(Some(grant)),
            ..
        } = &outcome
            && state.grant_is_owned(&grant.token)
        {
            return reply;
        }
        let Some(pick) = state.unlocked.as_mut().and_then(|v| {
            v.credential_picker
                .pending
                .take_if(|p| p.token == token && p.phase.accepts(&outcome))
        }) else {
            self.discard_credential_receipt(state, outcome, &mut reply);
            return reply;
        };
        state.tokens.remove(token);
        let valid = state.save.pending.is_none()
            && state.unlocked.as_ref().is_some_and(|v| {
                v.snapshot == pick.snapshot && save_workspace(state, &v.workspace).is_ok()
            });
        if !valid {
            // A completed write is not reversible, even if this snapshot is no longer usable.
            if pick.phase.may_have_written()
                && !matches!(outcome, Outcome::NewFileWritten { result: Err(e), .. } if e != FileError::OutcomeUncertain)
            {
                failed(&mut reply, Error::OutcomeUncertain);
            }
            if let Some(reference) = pick.phase.reference() {
                self.release_access_refs(state, vec![reference.to_owned()], &mut reply);
            }
            self.discard_credential_receipt(state, outcome, &mut reply);
            return reply;
        }
        self.advance_credential_picker(state, pick, outcome, &mut reply);
        reply
    }

    fn discard_credential_receipt(&self, state: &mut State, outcome: Outcome, reply: &mut Reply) {
        match outcome {
            Outcome::SaveFilePicked {
                result: Ok(Some(grant)),
                ..
            } => {
                reply
                    .effects
                    .push(Effect::DiscardSaveGrant { grant: grant.token });
            }
            Outcome::OpenFilePicked {
                result: Ok(Some(file)),
                ..
            } => {
                self.release_access_refs(state, vec![file.reference], reply);
            }
            Outcome::NewFileWritten { token, result } => {
                state.files.retired_new_writes.remove(&token);
                if let Ok(file) = result {
                    self.release_access_refs(state, vec![file.reference], reply);
                }
            }
            _ => {}
        }
    }

    fn advance_credential_picker(
        &self,
        state: &mut State,
        pick: Pick,
        outcome: Outcome,
        reply: &mut Reply,
    ) {
        let Pick {
            snapshot,
            original,
            phase,
            ..
        } = pick;
        match (phase, outcome) {
            (
                Phase::ChoosingExisting,
                Outcome::OpenFilePicked {
                    result: Ok(Some(file)),
                    ..
                },
            ) => {
                let reference = file.reference.clone();
                let token = retain_pick(state, snapshot, original, Phase::ReadingExisting(file));
                reply.effects.push(Effect::ReadFile {
                    token,
                    reference,
                    max_bytes: MAX_KEYFILE_BYTES as u64,
                });
            }
            (
                Phase::ChoosingDestination(key),
                Outcome::SaveFilePicked {
                    result: Ok(Some(grant)),
                    ..
                },
            ) => {
                let token = retain_pick(
                    state,
                    snapshot,
                    original,
                    Phase::Writing {
                        grant: grant.token.clone(),
                        canonical: key.canonical,
                        claimed: false,
                    },
                );
                reply.effects.push(Effect::WriteNewFile {
                    token,
                    grant: grant.token,
                    bytes: key.xml,
                });
            }
            (
                Phase::Writing {
                    grant, canonical, ..
                },
                Outcome::NewFileWritten {
                    result: Ok(file), ..
                },
            ) => {
                let reference = file.reference.clone();
                let token = retain_pick(
                    state,
                    snapshot,
                    original,
                    Phase::ReadingGenerated {
                        grant,
                        file,
                        canonical,
                    },
                );
                reply.effects.push(Effect::ReadFile {
                    token,
                    reference,
                    max_bytes: MAX_KEYFILE_BYTES as u64,
                });
            }
            (Phase::ReadingExisting(file), Outcome::FileRead { result, .. }) => {
                match result
                    .map_err(key_read_error)
                    .and_then(|read| validate_existing(&original, &read))
                {
                    Ok(factor) => {
                        self.select_credential_key_file(state, snapshot, file, factor, reply)
                    }
                    Err(error) => {
                        self.release_access_refs(state, vec![file.reference], reply);
                        failed(reply, error);
                    }
                }
            }
            (
                Phase::ReadingGenerated {
                    file, canonical, ..
                },
                Outcome::FileRead { result, .. },
            ) => {
                let reference = file.reference.clone();
                match result
                    .map_err(|_| Error::OutcomeUncertain)
                    .and_then(|read| validate_generated(&original, file, canonical, read))
                {
                    Ok((file, factor)) => {
                        self.select_credential_key_file(state, snapshot, file, factor, reply)
                    }
                    Err(error) => {
                        self.release_access_refs(state, vec![reference], reply);
                        failed(reply, error);
                    }
                }
            }
            (
                _,
                Outcome::OpenFilePicked {
                    result: Err(error), ..
                },
            ) => failed(reply, key_read_error(error)),
            (
                _,
                Outcome::SaveFilePicked {
                    result: Err(error), ..
                }
                | Outcome::NewFileWritten {
                    result: Err(error), ..
                },
            ) => {
                failed(
                    reply,
                    if error == FileError::OutcomeUncertain {
                        Error::OutcomeUncertain
                    } else {
                        Error::Publish(error)
                    },
                );
            }
            _ => {} // Cancellation produces no event.
        }
    }

    fn select_credential_key_file(
        &self,
        state: &mut State,
        snapshot: Token,
        file: FileSelection,
        factor: Zeroizing<String>,
        reply: &mut Reply,
    ) {
        let reference = state.token();
        let display_name = file.display_name.clone();
        let old = state
            .unlocked
            .as_mut()
            .expect("active vault")
            .credential_picker
            .selected
            .replace(Selected {
                snapshot,
                reference,
                file,
                factor,
            });
        if let Some(old) = old {
            self.release_access_refs(state, vec![old.file.reference], reply);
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
}

fn key_read_error(error: FileError) -> Error {
    if error == FileError::TooLarge {
        Error::CredentialKeyFile
    } else {
        Error::Read(error)
    }
}
