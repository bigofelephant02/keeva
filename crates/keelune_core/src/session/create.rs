//! Create and verify the selected files before publishing a recent record.
use super::{
    AccessPhase, CheckedHeader, Core, CreatedMetadata, Event, OpenError, Reply, State, file_error,
    password_digest,
};
use crate::kdbx::{self, CreateError, GeneratedKeyFile, ReadError};
use keelune_platform::{
    CreatedFile, Effect, FileError, FileRead, FileSelection, Outcome, SaveGrant, Token,
};
use zeroize::Zeroizing;

/// The generated key file might outlive a failed vault creation.
#[derive(Debug, PartialEq, Eq)]
pub enum CreatedKeyFileState {
    Saved { display_name: String },
    Uncertain { display_name: String },
}

impl CreatedKeyFileState {
    fn saved(display_name: &str) -> Self {
        Self::Saved {
            display_name: display_name.to_owned(),
        }
    }
}

fn failure(error: OpenError, key_file: Option<CreatedKeyFileState>) -> Event {
    Event::CreateFailed { error, key_file }
}

pub(super) struct PendingCreate {
    pub(super) epoch: u64,
    pub(super) token: Token,
    name: String,
    accepted_grants: Vec<String>,
    phase: Phase,
}

struct EncodedVault {
    bytes: Zeroizing<Vec<u8>>,
    digest: Zeroizing<[u8; 32]>,
}

struct KeyGrant {
    grant: SaveGrant,
    key: GeneratedKeyFile,
}

struct Write {
    grant: String,
    claimed: bool,
}

struct BoundKey {
    file: FileSelection,
    canonical: Zeroizing<String>,
}

impl BoundKey {
    fn saved(&self) -> CreatedKeyFileState {
        CreatedKeyFileState::saved(&self.file.display_name)
    }
}

enum Phase {
    PickKey {
        vault: EncodedVault,
        key: GeneratedKeyFile,
    },
    PickVault {
        vault: EncodedVault,
        key: Option<KeyGrant>,
    },
    WriteKey {
        vault: EncodedVault,
        vault_grant: SaveGrant,
        write: Write,
        key_name: String,
        canonical: Zeroizing<String>,
    },
    ReadKey {
        vault: EncodedVault,
        vault_grant: SaveGrant,
        file: CreatedFile,
        canonical: Zeroizing<String>,
    },
    WriteVault {
        write: Write,
        digest: Zeroizing<[u8; 32]>,
        key: Option<BoundKey>,
    },
    ReadVault {
        file: CreatedFile,
        digest: Zeroizing<[u8; 32]>,
        key: Option<BoundKey>,
    },
    VerifyVault {
        references: Vec<String>,
    },
}

impl Phase {
    fn accepts(&self, outcome: &Outcome) -> bool {
        matches!(
            (self, outcome),
            (
                Self::PickKey { .. } | Self::PickVault { .. },
                Outcome::SaveFilePicked { .. }
            ) | (
                Self::WriteKey {
                    write: Write { claimed: true, .. },
                    ..
                } | Self::WriteVault {
                    write: Write { claimed: true, .. },
                    ..
                },
                Outcome::NewFileWritten { .. }
            ) | (
                Self::ReadKey { .. } | Self::ReadVault { .. },
                Outcome::FileRead { .. }
            )
        )
    }

    fn retains(&self, reference: &str) -> bool {
        match self {
            Self::ReadKey { file, .. } => file.reference == reference,
            Self::WriteVault { key, .. } => key
                .as_ref()
                .is_some_and(|key| key.file.reference == reference),
            Self::ReadVault { file, key, .. } => {
                file.reference == reference
                    || key
                        .as_ref()
                        .is_some_and(|key| key.file.reference == reference)
            }
            Self::VerifyVault { references } => references.iter().any(|active| active == reference),
            _ => false,
        }
    }

    fn revoke(self, reply: &mut Reply) -> Vec<String> {
        match self {
            Self::PickVault { key: Some(key), .. } => discard(key.grant.token, reply),
            Self::WriteKey {
                vault_grant, write, ..
            } => {
                discard(vault_grant.token, reply);
                discard_unclaimed(write, reply);
            }
            Self::ReadKey {
                vault_grant, file, ..
            } => {
                discard(vault_grant.token, reply);
                return vec![file.reference];
            }
            Self::WriteVault { write, key, .. } => {
                discard_unclaimed(write, reply);
                return key.into_iter().map(|key| key.file.reference).collect();
            }
            Self::ReadVault { file, key, .. } => return references(&file, key.as_ref()),
            // The verifier still owns the references and releases them on return.
            Self::PickKey { .. } | Self::PickVault { key: None, .. } | Self::VerifyVault { .. } => {
            }
        }
        Vec::new()
    }
}

fn discard(grant: String, reply: &mut Reply) {
    let effect = Effect::DiscardSaveGrant { grant };
    if !reply.effects.contains(&effect) {
        reply.effects.push(effect);
    }
}

fn discard_unclaimed(write: Write, reply: &mut Reply) {
    if !write.claimed {
        discard(write.grant, reply);
    }
}

fn picker(token: Token, name: &str, extension: &str) -> Effect {
    Effect::PickSaveFile {
        token,
        suggested_name: format!("{name}.{extension}"),
        extensions: vec![extension.into()],
    }
}

fn writer(token: Token, grant: String, bytes: Zeroizing<Vec<u8>>, reply: &mut Reply) -> Write {
    reply.effects.push(Effect::WriteNewFile {
        token,
        grant: grant.clone(),
        bytes,
    });
    Write {
        grant,
        claimed: false,
    }
}

fn read_back(token: Token, file: &CreatedFile, limit: usize) -> Effect {
    Effect::ReadFile {
        token,
        reference: file.reference.clone(),
        max_bytes: limit as u64,
    }
}

fn same_destination(a: &SaveGrant, b: &SaveGrant) -> bool {
    a.token == b.token
        || a.directory.as_ref().is_some_and(|directory| {
            !directory.is_empty()
                && b.directory.as_ref() == Some(directory)
                && a.display_name.to_lowercase() == b.display_name.to_lowercase()
        })
}

fn verify_identity(file: &CreatedFile, read: &FileRead) -> Result<(), OpenError> {
    if file.identity.is_some() && file.identity != read.identity {
        return Err(OpenError::OutcomeUncertain);
    }
    Ok(())
}

fn selection(file: &CreatedFile, read: &FileRead) -> FileSelection {
    FileSelection {
        reference: file.reference.clone(),
        display_name: file.display_name.clone(),
        directory: file.directory.clone(),
        writable: read.writable,
    }
}

fn references(file: &CreatedFile, key: Option<&BoundKey>) -> Vec<String> {
    std::iter::once(file.reference.clone())
        .chain(key.map(|key| key.file.reference.clone()))
        .collect()
}

struct VerifyVault {
    token: Token,
    file: CreatedFile,
    read: FileRead,
    digest: Zeroizing<[u8; 32]>,
    key: Option<BoundKey>,
}

impl VerifyVault {
    fn verify(&self) -> Result<(u16, kdbx::KdfKind), OpenError> {
        verify_identity(&self.file, &self.read)?;
        if self
            .key
            .as_ref()
            .is_some_and(|key| key.file.reference == self.file.reference)
        {
            return Err(OpenError::OutcomeUncertain);
        }
        let canonical = self.key.as_ref().map(|key| key.canonical.as_str());
        let bytes = &self.read.bytes;
        kdbx::read_with_canonical_factors(bytes, &self.digest, canonical)
            .map_err(OpenError::Read)?;
        Ok((
            kdbx::inspect_header(bytes).map_err(OpenError::Read)?,
            kdbx::inspect_kdf(bytes).map_err(OpenError::Read)?,
        ))
    }
}

impl State {
    fn can_create(&self) -> bool {
        self.access.started
            && !self.access.stopped
            && self.create.is_none()
            && matches!(self.phase(), AccessPhase::Locked | AccessPhase::Welcome)
    }

    pub(super) fn creation_retains(&self, reference: &str) -> bool {
        self.create
            .as_ref()
            .is_some_and(|create| create.phase.retains(reference))
    }

    pub(super) fn revoke_creation(&mut self, reply: &mut Reply) -> Vec<String> {
        let Some(create) = self.create.take() else {
            return Vec::new();
        };
        if let Phase::WriteKey { write, .. } | Phase::WriteVault { write, .. } = &create.phase
            && write.claimed
        {
            self.retired_new_writes
                .insert(create.token, write.grant.clone());
        }
        create.phase.revoke(reply)
    }

    pub(super) fn claim_creation_effect(&mut self, token: Token) -> bool {
        let Some(create) = self
            .create
            .as_mut()
            .filter(|create| create.token == token && create.epoch == self.epoch)
        else {
            return false;
        };
        match &mut create.phase {
            Phase::WriteKey { write, .. } | Phase::WriteVault { write, .. } => {
                !std::mem::replace(&mut write.claimed, true)
            }
            _ => false,
        }
    }

    pub(super) fn grant_is_owned(&self, grant: &str) -> bool {
        self.retired_new_writes
            .values()
            .any(|active| active == grant)
            || self
                .create
                .as_ref()
                .is_some_and(|create| create.accepted_grants.iter().any(|active| active == grant))
            || self.unlocked.as_ref().is_some_and(|vault| {
                vault.credential_picker.uses_grant(grant)
                    || vault
                        .pending_export
                        .as_ref()
                        .is_some_and(|export| export.uses_grant(grant))
            })
    }
}

impl Core {
    /// Encode before asking for destinations. Neither picker creates a file.
    pub fn create_vault(&self, name: &str, password: &str, generate_key_file: bool) -> Reply {
        self.track_access(|| {
            let mut reply = Reply::default();
            let Some(epoch) = self.with(|state| state.can_create().then_some(state.epoch)) else {
                reply.events.push(failure(OpenError::Busy, None));
                return reply;
            };
            let prepared = (|| {
                let key = generate_key_file
                    .then(GeneratedKeyFile::generate)
                    .transpose()?;
                let canonical = key.as_ref().map(|key| key.canonical.as_str());
                let bytes = Zeroizing::new(kdbx::create_with_keyfile(name, password, canonical)?);
                Ok((
                    EncodedVault {
                        bytes,
                        digest: password_digest(password),
                    },
                    key,
                ))
            })();
            self.with(|state| {
                if state.epoch != epoch || state.access.stopped {
                    return;
                }
                if !state.can_create() {
                    reply.events.push(failure(OpenError::Busy, None));
                    return;
                }
                let (vault, key) = match prepared {
                    Ok(prepared) => prepared,
                    Err(error) => {
                        reply.events.push(failure(
                            match error {
                                CreateError::EmptyPassword => OpenError::EmptyPassword,
                                CreateError::PasswordTooLong => {
                                    OpenError::Read(ReadError::PasswordTooLong)
                                }
                                CreateError::Encode => OpenError::Io,
                            },
                            None,
                        ));
                        return;
                    }
                };
                let token = state.token();
                let name = name.trim().to_owned();
                let (phase, extension) = match key {
                    Some(key) => (Phase::PickKey { vault, key }, "keyx"),
                    None => (Phase::PickVault { vault, key: None }, "kdbx"),
                };
                reply.effects.push(picker(token, &name, extension));
                state.create = Some(PendingCreate {
                    epoch,
                    token,
                    name,
                    accepted_grants: Vec::new(),
                    phase,
                });
            });
            reply
        })
    }

    pub(super) fn report_creation(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        let readback = self.with(|state| self.advance_creation(state, outcome, &mut reply));
        if let Some(readback) = readback {
            let verified = readback.verify();
            self.with(|state| {
                if let Some(create) = state.create.take_if(|create| {
                    create.token == readback.token
                        && create.epoch == state.epoch
                        && matches!(create.phase, Phase::VerifyVault { .. })
                }) {
                    let key_file = readback.key.as_ref().map(BoundKey::saved);
                    match verified {
                        Ok((minor, kdf)) => {
                            let file = selection(&readback.file, &readback.read);
                            let recorded = self.record_created(
                                state,
                                &file,
                                CheckedHeader {
                                    identity: readback.read.identity,
                                    minor,
                                    kdf: Some(kdf),
                                    created: Some(CreatedMetadata {
                                        name: create.name,
                                        key_file: readback.key.as_ref().map(|key| key.file.clone()),
                                    }),
                                },
                                now_ms,
                                &mut reply,
                            );
                            reply.events.push(if recorded {
                                Event::Created
                            } else {
                                failure(OpenError::Io, key_file)
                            });
                        }
                        Err(error) => reply.events.push(failure(error, key_file)),
                    }
                }
                self.release_access_refs(
                    state,
                    references(&readback.file, readback.key.as_ref()),
                    &mut reply,
                );
            });
        }
        reply
    }

    fn advance_creation(
        &self,
        state: &mut State,
        outcome: Outcome,
        reply: &mut Reply,
    ) -> Option<VerifyVault> {
        let token = match &outcome {
            Outcome::SaveFilePicked { token, .. }
            | Outcome::NewFileWritten { token, .. }
            | Outcome::FileRead { token, .. } => *token,
            _ => return None,
        };
        let Some(mut create) = state.create.take_if(|create| {
            create.token == token && create.epoch == state.epoch && create.phase.accepts(&outcome)
        }) else {
            match outcome {
                Outcome::SaveFilePicked {
                    result: Ok(Some(grant)),
                    ..
                } if !state.grant_is_owned(&grant.token) => discard(grant.token, reply),
                Outcome::NewFileWritten { token, result } => {
                    state.retired_new_writes.remove(&token);
                    if let Ok(file) = result {
                        self.release_access_refs(state, vec![file.reference], reply);
                    }
                }
                _ => {}
            }
            return None;
        };
        if let Outcome::SaveFilePicked {
            result: Ok(Some(grant)),
            ..
        } = &outcome
        {
            create.accepted_grants.push(grant.token.clone());
        }
        (create.token, create.phase) = match (create.phase, outcome) {
            (
                Phase::PickKey { vault, key },
                Outcome::SaveFilePicked {
                    result: Ok(Some(grant)),
                    ..
                },
            ) => {
                let token = state.token();
                reply.effects.push(picker(token, &create.name, "kdbx"));
                (
                    token,
                    Phase::PickVault {
                        vault,
                        key: Some(KeyGrant { grant, key }),
                    },
                )
            }
            (
                Phase::PickVault {
                    vault,
                    key: Some(key),
                },
                Outcome::SaveFilePicked {
                    result: Ok(Some(grant)),
                    ..
                },
            ) => {
                if same_destination(&key.grant, &grant) {
                    discard(key.grant.token, reply);
                    discard(grant.token, reply);
                    reply.events.push(failure(OpenError::AlreadyExists, None));
                    return None;
                }
                let token = state.token();
                let write = writer(token, key.grant.token, key.key.xml, reply);
                (
                    token,
                    Phase::WriteKey {
                        vault,
                        vault_grant: grant,
                        write,
                        key_name: key.grant.display_name,
                        canonical: key.key.canonical,
                    },
                )
            }
            (
                Phase::PickVault { vault, key: None },
                Outcome::SaveFilePicked {
                    result: Ok(Some(grant)),
                    ..
                },
            ) => {
                let token = state.token();
                (token, write_vault(token, grant, vault, None, reply))
            }
            (
                phase,
                Outcome::SaveFilePicked {
                    result: Ok(None), ..
                },
            ) => {
                phase.revoke(reply);
                return None;
            }
            (
                phase,
                Outcome::SaveFilePicked {
                    result: Err(error), ..
                },
            ) => {
                phase.revoke(reply);
                reply.events.push(failure(file_error(error), None));
                return None;
            }
            (
                Phase::WriteKey {
                    vault,
                    vault_grant,
                    canonical,
                    ..
                },
                Outcome::NewFileWritten {
                    result: Ok(file), ..
                },
            ) => {
                let token = state.token();
                reply
                    .effects
                    .push(read_back(token, &file, kdbx::MAX_KEYFILE_BYTES));
                (
                    token,
                    Phase::ReadKey {
                        vault,
                        vault_grant,
                        file,
                        canonical,
                    },
                )
            }
            (
                Phase::WriteKey {
                    vault_grant,
                    key_name,
                    ..
                },
                Outcome::NewFileWritten {
                    result: Err(error), ..
                },
            ) => {
                discard(vault_grant.token, reply);
                let key = (error == FileError::OutcomeUncertain).then_some(
                    CreatedKeyFileState::Uncertain {
                        display_name: key_name,
                    },
                );
                reply.events.push(failure(file_error(error), key));
                return None;
            }
            (
                Phase::ReadKey {
                    vault,
                    vault_grant,
                    file,
                    canonical,
                },
                Outcome::FileRead { result, .. },
            ) => match verify_key(&file, &canonical, result) {
                Ok(file) => {
                    let token = state.token();
                    let key = BoundKey { file, canonical };
                    (
                        token,
                        write_vault(token, vault_grant, vault, Some(key), reply),
                    )
                }
                Err(error) => {
                    discard(vault_grant.token, reply);
                    reply.events.push(failure(
                        error,
                        Some(CreatedKeyFileState::saved(&file.display_name)),
                    ));
                    self.release_access_refs(state, vec![file.reference], reply);
                    return None;
                }
            },
            (
                Phase::WriteVault { digest, key, .. },
                Outcome::NewFileWritten {
                    result: Ok(file), ..
                },
            ) => {
                let token = state.token();
                reply
                    .effects
                    .push(read_back(token, &file, kdbx::MAX_DATABASE_BYTES));
                (token, Phase::ReadVault { file, digest, key })
            }
            (
                Phase::WriteVault { key, .. },
                Outcome::NewFileWritten {
                    result: Err(error), ..
                },
            ) => {
                reply.events.push(failure(
                    file_error(error),
                    key.as_ref().map(BoundKey::saved),
                ));
                self.release_access_refs(
                    state,
                    key.into_iter().map(|key| key.file.reference).collect(),
                    reply,
                );
                return None;
            }
            (
                Phase::ReadVault { file, digest, key },
                Outcome::FileRead {
                    result: Ok(read), ..
                },
            ) => {
                create.phase = Phase::VerifyVault {
                    references: references(&file, key.as_ref()),
                };
                state.create = Some(create);
                return Some(VerifyVault {
                    token,
                    file,
                    read,
                    digest,
                    key,
                });
            }
            (
                Phase::ReadVault { file, key, .. },
                Outcome::FileRead {
                    result: Err(error), ..
                },
            ) => {
                reply.events.push(failure(
                    file_error(error),
                    key.as_ref().map(BoundKey::saved),
                ));
                self.release_access_refs(state, references(&file, key.as_ref()), reply);
                return None;
            }
            _ => unreachable!("creation receipt checked before advancing"),
        };
        state.create = Some(create);
        None
    }
}

fn write_vault(
    token: Token,
    grant: SaveGrant,
    vault: EncodedVault,
    key: Option<BoundKey>,
    reply: &mut Reply,
) -> Phase {
    let write = writer(token, grant.token, vault.bytes, reply);
    Phase::WriteVault {
        write,
        digest: vault.digest,
        key,
    }
}

fn verify_key(
    file: &CreatedFile,
    canonical: &str,
    read: Result<FileRead, FileError>,
) -> Result<FileSelection, OpenError> {
    let read = read.map_err(file_error)?;
    verify_identity(file, &read)?;
    let recovered = kdbx::canonical_keyfile(&read.bytes).map_err(OpenError::Read)?;
    if recovered.as_str() != canonical {
        return Err(OpenError::OutcomeUncertain);
    }
    Ok(selection(file, &read))
}
