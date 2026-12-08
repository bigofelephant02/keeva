//! Create and verify the selected files before publishing a recent record.
use super::{
    AccessPhase, CheckedHeader, Core, CreatedMetadata, Event, OpenError, Reply, State, file_error,
    password_digest,
};
use crate::connections::ConnectionKind;
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticMeta, DiagnosticOp, DiagnosticOutcome,
    DiagnosticReason, DiagnosticStage, identity_fingerprint, reason_from_file_error,
    reason_from_open_error,
};
use crate::kdbx::{self, CreateError, GeneratedKeyFile, ReadError};
use crate::remote::{RemoteError, RemoteVersion, RemoteWriteError, SourceRead, VaultSource};
use keelune_platform::{
    CreatedFile, Effect, FileError, FileRead, FileSelection, Outcome, SaveGrant, SystemErrorDetail,
    Token,
};
use sha2::{Digest as _, Sha256};
use zeroize::Zeroizing;

/// The vault destination; generated key files always stay local.
#[derive(Clone, PartialEq, Eq)]
pub enum CreateDestination {
    Local,
    Remote {
        connection_id: String,
        folder_path: String,
    },
}

impl std::fmt::Debug for CreateDestination {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Local => f.write_str("CreateDestination::Local"),
            Self::Remote { .. } => f
                .debug_struct("CreateDestination::Remote")
                .finish_non_exhaustive(),
        }
    }
}

#[derive(Clone)]
pub(super) struct RemoteCreateDestination {
    pub(super) connection_id: String,
    pub(super) kind: ConnectionKind,
    pub(super) path: String,
    pub(super) display_name: String,
    pub(super) folder_path: String,
}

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
    pub(super) op_id: u64,
    name: String,
    accepted_grants: Vec<String>,
    remote: Option<RemoteCreateDestination>,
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
        vault_grant: Option<SaveGrant>,
        write: Write,
        key_name: String,
        canonical: Zeroizing<String>,
    },
    ReadKey {
        vault: EncodedVault,
        vault_grant: Option<SaveGrant>,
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
    WriteRemoteVault {
        claimed: bool,
        digest: Zeroizing<[u8; 32]>,
        ciphertext_hash: [u8; 32],
        key: Option<BoundKey>,
    },
    ReadRemoteVault {
        source: VaultSource,
        version: Option<RemoteVersion>,
        digest: Zeroizing<[u8; 32]>,
        ciphertext_hash: [u8; 32],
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
            Self::WriteVault { key, .. }
            | Self::WriteRemoteVault { key, .. }
            | Self::ReadRemoteVault { key, .. } => key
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
                discard_vault_grant(vault_grant, reply);
                discard_unclaimed(write, reply);
            }
            Self::ReadKey {
                vault_grant, file, ..
            } => {
                discard_vault_grant(vault_grant, reply);
                return vec![file.reference];
            }
            Self::WriteVault { write, key, .. } => {
                discard_unclaimed(write, reply);
                return key.into_iter().map(|key| key.file.reference).collect();
            }
            Self::ReadVault { file, key, .. } => return references(&file, key.as_ref()),
            Self::WriteRemoteVault { key, .. } | Self::ReadRemoteVault { key, .. } => {
                return key.into_iter().map(|key| key.file.reference).collect();
            }
            // The verifier still owns the references and releases them on return.
            Self::PickKey { .. } | Self::PickVault { key: None, .. } | Self::VerifyVault { .. } => {
            }
        }
        Vec::new()
    }
}

fn discard_vault_grant(grant: Option<SaveGrant>, reply: &mut Reply) {
    if let Some(grant) = grant {
        discard(grant.token, reply);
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
        self.receipt_diagnostics.remember(
            create.token,
            DiagnosticOp::CreateVault,
            create.op_id,
            None,
        );
        if let Phase::WriteKey { write, .. } | Phase::WriteVault { write, .. } = &create.phase
            && write.claimed
        {
            self.retired_new_writes
                .insert(create.token, write.grant.clone());
        }
        self.remote.finish_create_connection();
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
        if create
            .remote
            .as_ref()
            .is_some_and(|remote| remote.kind == ConnectionKind::Dropbox)
            && self.dropbox_app_key.is_none()
        {
            return false;
        }
        match &mut create.phase {
            Phase::WriteKey { write, .. } | Phase::WriteVault { write, .. } => {
                !std::mem::replace(&mut write.claimed, true)
            }
            Phase::WriteRemoteVault { claimed, .. } => !std::mem::replace(claimed, true),
            _ => false,
        }
    }

    pub(super) fn prepare_remote_create_write_retry(&mut self, token: Token) -> bool {
        let Some(create) = self
            .create
            .as_mut()
            .filter(|create| create.token == token && create.epoch == self.epoch)
        else {
            return false;
        };
        if create
            .remote
            .as_ref()
            .is_some_and(|remote| remote.kind == ConnectionKind::Dropbox)
            && self.dropbox_app_key.is_none()
        {
            return false;
        }
        if let Phase::WriteRemoteVault { claimed, .. } = &mut create.phase
            && *claimed
        {
            *claimed = false;
            return true;
        }
        false
    }

    pub(super) fn revoke_disabled_dropbox_creation(
        &mut self,
        ids: &[String],
        reply: &mut Reply,
    ) -> Vec<String> {
        if self
            .create
            .as_ref()
            .and_then(|create| create.remote.as_ref())
            .is_some_and(|remote| {
                remote.kind == ConnectionKind::Dropbox && ids.contains(&remote.connection_id)
            })
        {
            return self.revoke_creation(reply);
        }
        Vec::new()
    }

    pub(super) fn grant_is_owned(&self, grant: &str) -> bool {
        self.retired_new_writes
            .values()
            .any(|active| active == grant)
            || self
                .create
                .as_ref()
                .is_some_and(|create| create.accepted_grants.iter().any(|active| active == grant))
            || self
                .pending_diagnostic_export
                .as_ref()
                .is_some_and(|export| export.uses_grant(grant))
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
        self.create_vault_at(name, password, generate_key_file, CreateDestination::Local)
    }

    pub fn create_vault_at(
        &self,
        name: &str,
        password: &str,
        generate_key_file: bool,
        destination: CreateDestination,
    ) -> Reply {
        self.track_access(|| {
            let mut reply = Reply::default();
            let op_id = self.diagnostics.next_op_id();
            let Some(epoch) = self.with(|state| state.can_create().then_some(state.epoch)) else {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::Request,
                        DiagnosticOutcome::Blocked,
                        op_id,
                    )
                    .reason(Some(DiagnosticReason::Busy)),
                );
                reply.events.push(failure(OpenError::Busy, None));
                return reply;
            };
            let remote = match destination {
                CreateDestination::Local => None,
                CreateDestination::Remote {
                    connection_id,
                    folder_path,
                } => {
                    match self.prepare_remote_create_destination(&connection_id, &folder_path, name)
                    {
                        Ok(remote) => Some(remote),
                        Err(error) => {
                            reply
                                .events
                                .push(failure(super::remote::open_error(error), None));
                            return reply;
                        }
                    }
                }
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
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::CreateVault,
                            DiagnosticStage::Request,
                            DiagnosticOutcome::Blocked,
                            op_id,
                        )
                        .reason(Some(DiagnosticReason::Busy)),
                    );
                    reply.events.push(failure(OpenError::Busy, None));
                    return;
                }
                if remote
                    .as_ref()
                    .is_some_and(|target| target.kind == ConnectionKind::Dropbox)
                    && state.dropbox_app_key.is_none()
                {
                    reply.events.push(failure(OpenError::Io, None));
                    return;
                }
                let (vault, key) = match prepared {
                    Ok(prepared) => prepared,
                    Err(error) => {
                        let mapped = match error {
                            CreateError::EmptyPassword => OpenError::EmptyPassword,
                            CreateError::PasswordTooLong => {
                                OpenError::Read(ReadError::PasswordTooLong)
                            }
                            CreateError::Encode => OpenError::Io,
                        };
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::ERROR,
                                DiagnosticOp::CreateVault,
                                DiagnosticStage::RustVerify,
                                DiagnosticOutcome::Failed,
                                op_id,
                            )
                            .reason(Some(reason_from_open_error(mapped)))
                            .meta(DiagnosticMeta {
                                has_key_file: Some(generate_key_file),
                                ..DiagnosticMeta::default()
                            }),
                        );
                        reply.events.push(failure(mapped, None));
                        return;
                    }
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Started,
                        op_id,
                    )
                    .meta(DiagnosticMeta {
                        has_key_file: Some(key.is_some()),
                        ..DiagnosticMeta::default()
                    }),
                );
                let token = state.token();
                let name = name.trim().to_owned();
                if let Some(remote) = &remote {
                    state.remote.begin_create_connection(&remote.connection_id);
                }
                let phase = match key {
                    Some(key) => {
                        reply.effects.push(picker(token, &name, "keyx"));
                        Phase::PickKey { vault, key }
                    }
                    None if remote.is_some() => {
                        match self.write_remote_created_vault(
                            state,
                            token,
                            remote.as_ref().unwrap(),
                            vault,
                            None,
                            &mut reply,
                        ) {
                            Some(phase) => phase,
                            None => {
                                state.remote.finish_create_connection();
                                return;
                            }
                        }
                    }
                    None => {
                        reply.effects.push(picker(token, &name, "kdbx"));
                        Phase::PickVault { vault, key: None }
                    }
                };
                state.create = Some(PendingCreate {
                    epoch,
                    token,
                    op_id,
                    name,
                    accepted_grants: Vec::new(),
                    remote,
                    phase,
                });
            });
            reply
        })
    }

    pub(super) fn report_creation(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let readback = self.with(|state| {
            let readback = self.advance_creation(state, outcome, system_error, &mut reply);
            if state.create.is_none() {
                state.remote.finish_create_connection();
            }
            readback
        });
        if let Some((op_id, readback)) = readback {
            let verified = readback.verify();
            self.with(|state| {
                if let Some(create) = state.create.take_if(|create| {
                    create.token == readback.token
                        && create.epoch == state.epoch
                        && matches!(create.phase, Phase::VerifyVault { .. })
                }) {
                    state.remote.finish_create_connection();
                    let key_file = readback.key.as_ref().map(BoundKey::saved);
                    match verified {
                        Ok((minor, kdf)) => {
                            let file = selection(&readback.file, &readback.read);
                            let fp = readback
                                .read
                                .identity
                                .as_ref()
                                .and_then(identity_fingerprint);
                            let recorded_id = self.record_created(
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
                            if let Some(vault_id) = recorded_id {
                                self.diagnostics.record(
                                    DiagnosticEvent::new(
                                        DiagnosticLevel::INFO,
                                        DiagnosticOp::CreateVault,
                                        DiagnosticStage::RustVerify,
                                        DiagnosticOutcome::Succeeded,
                                        op_id,
                                    )
                                    .vault(Some(vault_id))
                                    .fingerprint(fp)
                                    .meta(DiagnosticMeta {
                                        kdbx_minor: Some(minor),
                                        kdf: Some(kdf),
                                        has_key_file: Some(key_file.is_some()),
                                        ..DiagnosticMeta::default()
                                    }),
                                );
                                reply.events.push(Event::Created);
                            } else {
                                self.diagnostics.record(
                                    DiagnosticEvent::new(
                                        DiagnosticLevel::ERROR,
                                        DiagnosticOp::CreateVault,
                                        DiagnosticStage::RustVerify,
                                        DiagnosticOutcome::Failed,
                                        op_id,
                                    )
                                    .reason(Some(DiagnosticReason::RecentSaveFailed)),
                                );
                                reply.events.push(failure(OpenError::Io, key_file));
                            }
                        }
                        Err(error) => {
                            self.diagnostics.record(
                                DiagnosticEvent::new(
                                    DiagnosticLevel::ERROR,
                                    DiagnosticOp::CreateVault,
                                    DiagnosticStage::RustVerify,
                                    DiagnosticOutcome::Failed,
                                    op_id,
                                )
                                .reason(Some(reason_from_open_error(error))),
                            );
                            reply.events.push(failure(error, key_file));
                        }
                    }
                } else {
                    self.diagnostics.record(DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::LateReceipt,
                        DiagnosticOutcome::Revoked,
                        op_id,
                    ));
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
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> Option<(u64, VerifyVault)> {
        let token = match &outcome {
            Outcome::SaveFilePicked { token, .. }
            | Outcome::NewFileWritten { token, .. }
            | Outcome::FileRead { token, .. } => *token,
            _ => return None,
        };
        let Some(mut create) = state.create.take_if(|create| {
            create.token == token && create.epoch == state.epoch && create.phase.accepts(&outcome)
        }) else {
            self.release_late_file_receipt(state, token, outcome, system_error, reply);
            return None;
        };
        let op_id = create.op_id;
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
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                ));
                let token = state.token();
                if create.remote.is_some() {
                    let write = writer(token, grant.token, key.xml, reply);
                    create.token = token;
                    create.phase = Phase::WriteKey {
                        vault,
                        vault_grant: None,
                        write,
                        key_name: grant.display_name,
                        canonical: key.canonical,
                    };
                    state.create = Some(create);
                    return None;
                }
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
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::CreateVault,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .reason(Some(DiagnosticReason::AlreadyExists)),
                    );
                    discard(key.grant.token, reply);
                    discard(grant.token, reply);
                    reply.events.push(failure(OpenError::AlreadyExists, None));
                    return None;
                }
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                ));
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::ExclusiveCreate,
                    DiagnosticOutcome::Started,
                    op_id,
                ));
                let token = state.token();
                let write = writer(token, key.grant.token, key.key.xml, reply);
                (
                    token,
                    Phase::WriteKey {
                        vault,
                        vault_grant: Some(grant),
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
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                ));
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::ExclusiveCreate,
                    DiagnosticOutcome::Started,
                    op_id,
                ));
                let token = state.token();
                (token, write_vault(token, grant, vault, None, reply))
            }
            (
                phase,
                Outcome::SaveFilePicked {
                    result: Ok(None), ..
                },
            ) => {
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Cancelled,
                    op_id,
                ));
                phase.revoke(reply);
                return None;
            }
            (
                phase,
                Outcome::SaveFilePicked {
                    result: Err(error), ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .reason(Some(reason_from_file_error(error)))
                    .system_error(system_error),
                );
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
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::ExclusiveCreate,
                        DiagnosticOutcome::Succeeded,
                        op_id,
                    )
                    .fingerprint(file.identity.as_ref().and_then(identity_fingerprint)),
                );
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::Readback,
                    DiagnosticOutcome::Started,
                    op_id,
                ));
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
                let level = if error == FileError::OutcomeUncertain {
                    DiagnosticLevel::WARN
                } else {
                    DiagnosticLevel::ERROR
                };
                let outcome_kind = if error == FileError::OutcomeUncertain {
                    DiagnosticOutcome::Uncertain
                } else {
                    DiagnosticOutcome::Failed
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        level,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::ExclusiveCreate,
                        outcome_kind,
                        op_id,
                    )
                    .reason(Some(reason_from_file_error(error)))
                    .system_error(system_error),
                );
                discard_vault_grant(vault_grant, reply);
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
            ) => {
                if let Err(err) = &result {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            DiagnosticOp::CreateVault,
                            DiagnosticStage::Readback,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .reason(Some(reason_from_file_error(*err)))
                        .system_error(system_error),
                    );
                }
                match verify_key(&file, &canonical, result) {
                    Ok(file) => {
                        self.diagnostics.record(DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::CreateVault,
                            DiagnosticStage::Readback,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        ));
                        self.diagnostics.record(DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::CreateVault,
                            DiagnosticStage::ExclusiveCreate,
                            DiagnosticOutcome::Started,
                            op_id,
                        ));
                        let token = state.token();
                        let key = BoundKey { file, canonical };
                        if let Some(remote) = &create.remote {
                            match self.write_remote_created_vault(
                                state,
                                token,
                                remote,
                                vault,
                                Some(key),
                                reply,
                            ) {
                                Some(phase) => (token, phase),
                                None => return None,
                            }
                        } else {
                            (
                                token,
                                write_vault(
                                    token,
                                    vault_grant.expect("local vault grant"),
                                    vault,
                                    Some(key),
                                    reply,
                                ),
                            )
                        }
                    }
                    Err(error) => {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::ERROR,
                                DiagnosticOp::CreateVault,
                                DiagnosticStage::RustVerify,
                                DiagnosticOutcome::Failed,
                                op_id,
                            )
                            .reason(Some(reason_from_open_error(error))),
                        );
                        discard_vault_grant(vault_grant, reply);
                        reply.events.push(failure(
                            error,
                            Some(CreatedKeyFileState::saved(&file.display_name)),
                        ));
                        self.release_access_refs(state, vec![file.reference], reply);
                        return None;
                    }
                }
            }
            (
                Phase::WriteVault { digest, key, .. },
                Outcome::NewFileWritten {
                    result: Ok(file), ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::ExclusiveCreate,
                        DiagnosticOutcome::Succeeded,
                        op_id,
                    )
                    .fingerprint(file.identity.as_ref().and_then(identity_fingerprint)),
                );
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::Readback,
                    DiagnosticOutcome::Started,
                    op_id,
                ));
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
                let level = if error == FileError::OutcomeUncertain {
                    DiagnosticLevel::WARN
                } else {
                    DiagnosticLevel::ERROR
                };
                let outcome_kind = if error == FileError::OutcomeUncertain {
                    DiagnosticOutcome::Uncertain
                } else {
                    DiagnosticOutcome::Failed
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        level,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::ExclusiveCreate,
                        outcome_kind,
                        op_id,
                    )
                    .reason(Some(reason_from_file_error(error)))
                    .system_error(system_error),
                );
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
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::Readback,
                        DiagnosticOutcome::Succeeded,
                        op_id,
                    )
                    .fingerprint(read.identity.as_ref().and_then(identity_fingerprint)),
                );
                create.phase = Phase::VerifyVault {
                    references: references(&file, key.as_ref()),
                };
                state.create = Some(create);
                return Some((
                    op_id,
                    VerifyVault {
                        token,
                        file,
                        read,
                        digest,
                        key,
                    },
                ));
            }
            (
                Phase::ReadVault { file, key, .. },
                Outcome::FileRead {
                    result: Err(error), ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::CreateVault,
                        DiagnosticStage::Readback,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .reason(Some(reason_from_file_error(error)))
                    .system_error(system_error),
                );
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

struct VerifyRemoteVault {
    source: VaultSource,
    read: SourceRead,
    digest: Zeroizing<[u8; 32]>,
    ciphertext_hash: [u8; 32],
    version: Option<RemoteVersion>,
    key: Option<BoundKey>,
}

impl VerifyRemoteVault {
    fn verify(&self) -> Result<(u16, kdbx::KdfKind), OpenError> {
        let identity = self
            .read
            .file
            .identity
            .as_ref()
            .ok_or(OpenError::OutcomeUncertain)?;
        let same_identity = match &self.source {
            VaultSource::WebDav {
                connection_id,
                remote_path,
            } => {
                identity.value == *remote_path
                    && identity
                        .scope
                        .starts_with(&format!("webdav:{connection_id}:"))
            }
            VaultSource::Dropbox {
                connection_id,
                file_id,
                ..
            } => identity.value == *file_id && identity.scope == format!("dropbox:{connection_id}"),
            VaultSource::Local { .. } => false,
        };
        if !same_identity
            || self.read.mode != crate::remote::SourceMode::Online
            || self
                .version
                .as_ref()
                .is_some_and(|version| self.read.remote_version.as_ref() != Some(version))
        {
            return Err(OpenError::OutcomeUncertain);
        }
        let bytes = &self.read.file.bytes;
        let canonical = self.key.as_ref().map(|key| key.canonical.as_str());
        kdbx::read_with_canonical_factors(bytes, &self.digest, canonical)
            .map_err(OpenError::Read)?;
        if <[u8; 32]>::from(Sha256::digest(bytes)) != self.ciphertext_hash {
            return Err(OpenError::OutcomeUncertain);
        }
        Ok((
            kdbx::inspect_header(bytes).map_err(OpenError::Read)?,
            kdbx::inspect_kdf(bytes).map_err(OpenError::Read)?,
        ))
    }
}

impl Core {
    fn write_remote_created_vault(
        &self,
        state: &mut State,
        token: Token,
        target: &RemoteCreateDestination,
        vault: EncodedVault,
        key: Option<BoundKey>,
        reply: &mut Reply,
    ) -> Option<Phase> {
        let ciphertext_hash = Sha256::digest(&vault.bytes).into();
        match self.queue_remote_create_write(state, token, target, vault.bytes) {
            Ok(effect) => {
                reply.effects.push(effect);
                Some(Phase::WriteRemoteVault {
                    claimed: false,
                    digest: vault.digest,
                    ciphertext_hash,
                    key,
                })
            }
            Err(error) => {
                reply.events.push(failure(
                    super::remote::open_error(error),
                    key.as_ref().map(BoundKey::saved),
                ));
                self.release_access_refs(
                    state,
                    key.into_iter().map(|key| key.file.reference).collect(),
                    reply,
                );
                None
            }
        }
    }

    pub(super) fn report_remote_create_write(
        &self,
        token: Token,
        result: Result<(VaultSource, Option<RemoteVersion>), RemoteWriteError>,
        _now_ms: u64,
    ) -> Reply {
        self.with(|state| {
            let mut reply = Reply::default();
            let Some(mut create) = state.create.take_if(|create| {
                create.token == token
                    && create.epoch == state.epoch
                    && matches!(create.phase, Phase::WriteRemoteVault { claimed: true, .. })
            }) else {
                return reply;
            };
            let Phase::WriteRemoteVault {
                digest,
                ciphertext_hash,
                key,
                ..
            } = create.phase
            else {
                unreachable!()
            };
            let valid = create.remote.as_ref().is_some_and(|remote| {
                remote.kind != ConnectionKind::Dropbox || state.dropbox_app_key.is_some()
            });
            let result = result.and_then(|(source, version)| {
                let target = create
                    .remote
                    .as_ref()
                    .ok_or(RemoteWriteError::OutcomeUncertain)?;
                let matches = match &source {
                    VaultSource::WebDav {
                        connection_id,
                        remote_path,
                    } => {
                        target.kind == ConnectionKind::WebDav
                            && connection_id == &target.connection_id
                            && remote_path == &target.path
                    }
                    VaultSource::Dropbox {
                        connection_id,
                        path_display,
                        ..
                    } => {
                        target.kind == ConnectionKind::Dropbox
                            && connection_id == &target.connection_id
                            && path_display.eq_ignore_ascii_case(&target.path)
                    }
                    VaultSource::Local { .. } => false,
                };
                if matches {
                    Ok((source, version))
                } else {
                    Err(RemoteWriteError::OutcomeUncertain)
                }
            });
            if valid && let Ok((source, version)) = result {
                let next_token = state.token();
                match self.queue_remote_create_read(state, next_token, source.clone()) {
                    Ok(effect) => {
                        reply.effects.push(effect);
                        create.token = next_token;
                        create.phase = Phase::ReadRemoteVault {
                            source,
                            version,
                            digest,
                            ciphertext_hash,
                            key,
                        };
                        state.create = Some(create);
                        return reply;
                    }
                    Err(error) => reply.events.push(failure(
                        super::remote::open_error(error),
                        key.as_ref().map(BoundKey::saved),
                    )),
                }
            } else if valid {
                let error = match result.expect_err("failed remote create") {
                    RemoteWriteError::Conflict => OpenError::AlreadyExists,
                    RemoteWriteError::OutcomeUncertain => OpenError::OutcomeUncertain,
                    RemoteWriteError::Failed(error) => super::remote::open_error(error),
                };
                reply
                    .events
                    .push(failure(error, key.as_ref().map(BoundKey::saved)));
            }
            state.remote.finish_create_connection();
            self.release_access_refs(
                state,
                key.into_iter().map(|key| key.file.reference).collect(),
                &mut reply,
            );
            reply
        })
    }

    pub(super) fn report_remote_create_read(
        &self,
        token: Token,
        source: VaultSource,
        result: Result<SourceRead, RemoteError>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let work = self.with(|state| {
            let mut create = state.create.take_if(|create| {
                create.token == token
                    && create.epoch == state.epoch
                    && matches!(create.phase, Phase::ReadRemoteVault { .. })
            })?;
            let Phase::ReadRemoteVault {
                source: expected_source,
                version,
                digest,
                ciphertext_hash,
                key,
            } = create.phase
            else {
                unreachable!()
            };
            let enabled = create.remote.as_ref().is_some_and(|remote| {
                remote.kind != ConnectionKind::Dropbox || state.dropbox_app_key.is_some()
            });
            match result {
                Ok(read) if enabled && expected_source == source => {
                    create.phase = Phase::VerifyVault {
                        references: key
                            .as_ref()
                            .map(|key| key.file.reference.clone())
                            .into_iter()
                            .collect(),
                    };
                    state.create = Some(create);
                    Some(VerifyRemoteVault {
                        source,
                        read,
                        digest,
                        ciphertext_hash,
                        version,
                        key,
                    })
                }
                result => {
                    if enabled {
                        let error = result
                            .err()
                            .map(super::remote::open_error)
                            .unwrap_or(OpenError::OutcomeUncertain);
                        reply
                            .events
                            .push(failure(error, key.as_ref().map(BoundKey::saved)));
                    }
                    state.remote.finish_create_connection();
                    self.release_access_refs(
                        state,
                        key.into_iter().map(|key| key.file.reference).collect(),
                        &mut reply,
                    );
                    None
                }
            }
        });
        let Some(work) = work else {
            return reply;
        };
        let verified = work.verify();
        self.with(|state| {
            if let Some(create) = state.create.take_if(|create| {
                create.token == token
                    && create.epoch == state.epoch
                    && matches!(create.phase, Phase::VerifyVault { .. })
            }) {
                state.remote.finish_create_connection();
                let enabled = create.remote.as_ref().is_some_and(|remote| {
                    remote.kind != ConnectionKind::Dropbox || state.dropbox_app_key.is_some()
                });
                if enabled {
                    let result = verified.and_then(|(minor, kdf)| {
                        self.record_remote_created(
                            state,
                            &create.name,
                            create.remote.as_ref().expect("remote creation destination"),
                            &work,
                            minor,
                            kdf,
                            now_ms,
                            &mut reply,
                        )
                    });
                    match result {
                        Ok(()) => reply.events.push(Event::Created),
                        Err(error) => reply
                            .events
                            .push(failure(error, work.key.as_ref().map(BoundKey::saved))),
                    }
                }
            }
            self.release_access_refs(
                state,
                work.key.into_iter().map(|key| key.file.reference).collect(),
                &mut reply,
            );
        });
        reply
    }

    #[allow(clippy::too_many_arguments)]
    fn record_remote_created(
        &self,
        state: &mut State,
        name: &str,
        target: &RemoteCreateDestination,
        work: &VerifyRemoteVault,
        minor: u16,
        kdf: kdbx::KdfKind,
        now_ms: u64,
        reply: &mut Reply,
    ) -> Result<(), OpenError> {
        let local = self.local_data.get().ok_or(OpenError::Io)?;
        let record = crate::recent::RecentVault {
            id: crate::recent::new_vault_id(),
            identity: work.read.file.identity.clone(),
            key_file: work.key.as_ref().map(|key| key.file.clone()),
            source: work.source.clone(),
            remote_version: work.read.remote_version.clone(),
            display_name: Some(name.to_owned()),
            file_name: target.display_name.clone(),
            directory: target.folder_path.clone(),
            kdbx_minor: Some(minor),
            kdf: Some(kdf),
            unavailable_reason: None,
            last_opened_ms: Some(now_ms),
            read_only: work.read.file.writable == Some(false),
            quick_unlock: None,
        };
        let metadata = crate::remote::cache::CacheMetadata {
            vault_id: record.id.clone(),
            source: record.source.clone(),
            remote_version: record.remote_version.clone(),
            updated_at_ms: now_ms,
        };
        local
            .cache
            .put(&metadata, &work.read.file.bytes)
            .map_err(|_| OpenError::Io)?;
        let released = match self
            .recent()
            .ok_or(OpenError::Io)?
            .store_entry(record.clone(), true)
        {
            Ok(released) => released,
            Err(_) => {
                let _ = local.cache.remove_vault(&record.id);
                return Err(OpenError::Io);
            }
        };
        self.select(state, record, reply);
        self.release_access_refs(state, released, reply);
        Ok(())
    }
}
