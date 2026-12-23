//! Create and verify the selected files before publishing a recent record.
use super::{
    AccessPhase, CheckedHeader, Core, CreatedMetadata, Event, OpenError, Reply, State, TokenOwner,
    password_digest,
};
use crate::connections::ConnectionKind;
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticMeta, DiagnosticOp, DiagnosticOutcome,
    DiagnosticReason, DiagnosticStage, identity_fingerprint, reason_from_open_error,
};
use crate::kdbx::{self, CreateError, GeneratedKeyFile, ReadError};
use keeva_platform::{FileSelection, Outcome, SaveGrant, SystemErrorDetail, Token};
use zeroize::Zeroizing;

mod phases;
mod remote;
#[cfg(test)]
mod tests;

use phases::{
    AdvanceOutcome, StepContext, VerifyVault, discard, discard_unclaimed, discard_vault_grant,
    picker, references, selection,
};
pub(in crate::session) use remote::RemoteCreateDestination;

/// Validation failures for vault creation input before starting KDBX encoding.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CreateValidationError {
    EmptyName,
    EmptyPassword,
    PasswordTooLong,
    PasswordConfirmationMismatch,
}

/// Validate vault creation inputs prior to encoding or opening system pickers.
pub fn validate_create_vault_input(
    name: &str,
    password: &str,
    confirmation: &str,
) -> Result<(), CreateValidationError> {
    if name.trim().is_empty() {
        return Err(CreateValidationError::EmptyName);
    }
    if password.is_empty() {
        return Err(CreateValidationError::EmptyPassword);
    }
    if password.len() > crate::MAX_PASSWORD_BYTES {
        return Err(CreateValidationError::PasswordTooLong);
    }
    if password != confirmation {
        return Err(CreateValidationError::PasswordConfirmationMismatch);
    }
    Ok(())
}

fn normalize_create_destination(destination: CreateDestination) -> CreateDestination {
    match destination {
        CreateDestination::Local => CreateDestination::Local,
        CreateDestination::Remote {
            connection_id,
            folder_path,
        } => CreateDestination::Remote {
            connection_id,
            folder_path: if folder_path.trim().is_empty() {
                "/".to_owned()
            } else {
                folder_path
            },
        },
    }
}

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

/// The generated key file might outlive a failed vault creation.
#[derive(Debug, PartialEq, Eq)]
pub enum CreatedKeyFileState {
    Saved { display_name: Option<String> },
    Uncertain { display_name: Option<String> },
}

impl CreatedKeyFileState {
    fn saved(display_name: Option<&str>) -> Self {
        Self::Saved {
            display_name: display_name.map(str::to_owned),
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
    digest: Factors,
}

/// 主密码摘要与创建时的 KDF 结果。读回校验复用后者，创建只跑一次 KDF。
struct Factors {
    digest: Zeroizing<[u8; 32]>,
    kdf_key: kdbx::Kdbx4TransformedKey,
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
        CreatedKeyFileState::saved(self.file.display_name.as_deref())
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
        key_name: Option<String>,
        canonical: Zeroizing<String>,
    },
    ReadKey {
        vault: EncodedVault,
        vault_grant: Option<SaveGrant>,
        file: keeva_platform::CreatedFile,
        canonical: Zeroizing<String>,
    },
    WriteVault {
        write: Write,
        digest: Factors,
        key: Option<BoundKey>,
    },
    ReadVault {
        file: keeva_platform::CreatedFile,
        digest: Factors,
        key: Option<BoundKey>,
    },
    CheckRemoteVault {
        vault: EncodedVault,
        key: Option<BoundKey>,
    },
    WriteRemoteVault {
        claimed: bool,
        digest: Factors,
        ciphertext_hash: [u8; 32],
        key: Option<BoundKey>,
    },
    ReadRemoteVault {
        source: crate::remote::VaultSource,
        version: Option<crate::remote::RemoteVersion>,
        digest: Factors,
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
            | Self::CheckRemoteVault { key, .. }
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
            Self::CheckRemoteVault { key, .. }
            | Self::WriteRemoteVault { key, .. }
            | Self::ReadRemoteVault { key, .. } => {
                return key.into_iter().map(|key| key.file.reference).collect();
            }
            // The verifier still owns the references and releases them on return.
            Self::PickKey { .. } | Self::PickVault { key: None, .. } | Self::VerifyVault { .. } => {
            }
        }
        Vec::new()
    }
}

impl State {
    fn can_create(&self) -> bool {
        self.access.started
            && !self.access.stopped
            && self.creation.is_none()
            && matches!(self.phase(), AccessPhase::Locked | AccessPhase::Welcome)
    }

    pub(super) fn creation_retains(&self, reference: &str) -> bool {
        self.creation
            .as_ref()
            .is_some_and(|create| create.phase.retains(reference))
    }

    pub(super) fn revoke_creation(&mut self, reply: &mut Reply) -> Vec<String> {
        let Some(create) = self.creation.take() else {
            return Vec::new();
        };
        self.files.receipt_diagnostics.remember(
            create.token,
            DiagnosticOp::CreateVault,
            create.op_id,
            None,
        );
        let retire = match &create.phase {
            Phase::PickKey { .. }
            | Phase::PickVault { .. }
            | Phase::ReadKey { .. }
            | Phase::ReadVault { .. } => true,
            Phase::WriteKey { write, .. } | Phase::WriteVault { write, .. } => {
                if write.claimed {
                    self.files
                        .retired_new_writes
                        .insert(create.token, write.grant.clone());
                    true
                } else {
                    false
                }
            }
            Phase::CheckRemoteVault { .. }
            | Phase::WriteRemoteVault { .. }
            | Phase::ReadRemoteVault { .. }
            | Phase::VerifyVault { .. } => false,
        };
        if retire {
            self.tokens.retire(create.token, TokenOwner::RetiredFile);
        } else {
            self.tokens.remove(create.token);
        }
        self.connections.remote.finish_create_connection();
        create.phase.revoke(reply)
    }

    pub(super) fn claim_creation_effect(&mut self, token: Token) -> bool {
        let Some(create) = self
            .creation
            .as_mut()
            .filter(|create| create.token == token && create.epoch == self.epoch)
        else {
            return false;
        };
        if create
            .remote
            .as_ref()
            .is_some_and(|remote| remote.kind == ConnectionKind::Dropbox)
            && self.connections.dropbox_app_key.is_none()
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
            .creation
            .as_mut()
            .filter(|create| create.token == token && create.epoch == self.epoch)
        else {
            return false;
        };
        if create
            .remote
            .as_ref()
            .is_some_and(|remote| remote.kind == ConnectionKind::Dropbox)
            && self.connections.dropbox_app_key.is_none()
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
            .creation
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
        self.files
            .retired_new_writes
            .values()
            .any(|active| active == grant)
            || self
                .creation
                .as_ref()
                .is_some_and(|create| create.accepted_grants.iter().any(|active| active == grant))
            || self
                .exports
                .pending_diagnostic
                .as_ref()
                .is_some_and(|export| export.uses_grant(grant))
            || self.unlocked.as_ref().is_some_and(|vault| {
                vault.credential_picker.uses_grant(grant)
                    || vault
                        .pending_export
                        .as_ref()
                        .is_some_and(|export| export.uses_grant(grant))
                    || vault
                        .pending_vault_export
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

    /// Validate creation inputs and normalize remote folder whitespace before creating.
    pub fn create_vault_validated(
        &self,
        name: &str,
        password: &str,
        confirmation: &str,
        generate_key_file: bool,
        destination: CreateDestination,
    ) -> Result<Reply, CreateValidationError> {
        validate_create_vault_input(name, password, confirmation)?;
        let destination = normalize_create_destination(destination);
        Ok(self.create_vault_at(name, password, generate_key_file, destination))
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
                let (bytes, kdf_key) = kdbx::create_with_keyfile(name, password, canonical)?;
                Ok((
                    EncodedVault {
                        bytes: Zeroizing::new(bytes),
                        digest: Factors {
                            digest: password_digest(password),
                            kdf_key,
                        },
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
                    && state.connections.dropbox_app_key.is_none()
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
                let token = state.tokens.issue(TokenOwner::Create);
                let name = name.trim().to_owned();
                if let Some(remote) = &remote {
                    state
                        .connections
                        .remote
                        .begin_create_connection(&remote.connection_id);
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
                                state.tokens.remove(token);
                                state.connections.remote.finish_create_connection();
                                return;
                            }
                        }
                    }
                    None => {
                        reply.effects.push(picker(token, &name, "kdbx"));
                        Phase::PickVault { vault, key: None }
                    }
                };
                state.creation = Some(PendingCreate {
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
            if state.creation.is_none() {
                state.connections.remote.finish_create_connection();
            }
            readback
        });
        if let Some((op_id, readback)) = readback {
            let verified = readback.verify();
            self.with(|state| {
                if let Some(create) = state.creation.take_if(|create| {
                    create.token == readback.token
                        && create.epoch == state.epoch
                        && matches!(create.phase, Phase::VerifyVault { .. })
                }) {
                    state.tokens.remove(readback.token);
                    state.connections.remote.finish_create_connection();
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
        let Some(mut create) = state.creation.take_if(|create| {
            create.token == token && create.epoch == state.epoch && create.phase.accepts(&outcome)
        }) else {
            self.release_late_file_receipt(state, token, outcome, system_error, reply);
            return None;
        };
        state.tokens.remove(token);
        let op_id = create.op_id;
        if let Outcome::SaveFilePicked {
            result: Ok(Some(grant)),
            ..
        } = &outcome
        {
            create.accepted_grants.push(grant.token.clone());
        }
        let ctx = StepContext {
            op_id,
            name: &create.name,
            remote: create.remote.as_ref(),
        };
        let step = match create.phase {
            phase @ (Phase::PickKey { .. } | Phase::PickVault { .. }) => {
                self.advance_creation_pick(state, ctx, phase, outcome, system_error, reply)
            }
            phase @ (Phase::WriteKey { .. } | Phase::ReadKey { .. }) => {
                self.advance_creation_key_io(state, ctx, phase, outcome, system_error, reply)
            }
            phase @ (Phase::WriteVault { .. } | Phase::ReadVault { .. }) => {
                self.advance_creation_vault_io(state, op_id, phase, outcome, system_error, reply)
            }
            Phase::CheckRemoteVault { .. }
            | Phase::WriteRemoteVault { .. }
            | Phase::ReadRemoteVault { .. }
            | Phase::VerifyVault { .. } => {
                unreachable!("creation receipt checked before advancing")
            }
        };
        match step {
            AdvanceOutcome::Continue(next_token, next_phase) => {
                create.token = next_token;
                create.phase = next_phase;
                state.creation = Some(create);
                None
            }
            AdvanceOutcome::Verify(verify) => {
                create.token = verify.token;
                create.phase = Phase::VerifyVault {
                    references: references(&verify.file, verify.key.as_ref()),
                };
                state.creation = Some(create);
                Some((op_id, verify))
            }
            AdvanceOutcome::Done => None,
        }
    }
}
