//! Creation step transitions for picker grants, key-file I/O, and vault-file I/O.
use super::super::{Core, OpenError, Reply, State, TokenOwner, file_error};
use super::remote::RemoteCreateDestination;
use super::{
    BoundKey, CreatedKeyFileState, EncodedVault, Factors, KeyGrant, Phase, Write, failure,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticStage, identity_fingerprint, reason_from_file_error, reason_from_open_error,
};
use crate::kdbx;
use keelune_platform::{
    CreatedFile, Effect, FileError, FileIdentity, FileRead, FileSelection, Outcome, SaveGrant,
    SystemErrorDetail, Token,
};
use zeroize::Zeroizing;

pub(super) struct StepContext<'a> {
    pub(super) op_id: u64,
    pub(super) name: &'a str,
    pub(super) remote: Option<&'a RemoteCreateDestination>,
}

pub(super) enum AdvanceOutcome {
    Continue(Token, Phase),
    Verify(VerifyVault),
    Done,
}

pub(super) struct VerifyVault {
    pub(super) token: Token,
    pub(super) file: CreatedFile,
    pub(super) read: FileRead,
    pub(super) digest: Factors,
    pub(super) key: Option<BoundKey>,
}

impl VerifyVault {
    pub(super) fn verify(&self) -> Result<(u16, kdbx::KdfKind), OpenError> {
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
        kdbx::read_with_canonical_factors_cached(
            bytes,
            &self.digest.digest,
            canonical,
            Some(&self.digest.kdf_key),
        )
        .map_err(OpenError::Read)?;
        Ok((
            kdbx::inspect_header(bytes).map_err(OpenError::Read)?,
            kdbx::inspect_kdf(bytes).map_err(OpenError::Read)?,
        ))
    }
}

pub(super) fn discard_vault_grant(grant: Option<SaveGrant>, reply: &mut Reply) {
    if let Some(grant) = grant {
        discard(grant.token, reply);
    }
}

pub(super) fn discard(grant: String, reply: &mut Reply) {
    let effect = Effect::DiscardSaveGrant { grant };
    if !reply.effects.contains(&effect) {
        reply.effects.push(effect);
    }
}

pub(super) fn discard_unclaimed(write: Write, reply: &mut Reply) {
    if !write.claimed {
        discard(write.grant, reply);
    }
}

pub(super) fn picker(token: Token, name: &str, extension: &str) -> Effect {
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

fn usable_identity(identity: Option<&FileIdentity>) -> Option<&FileIdentity> {
    identity.filter(|id| !id.scope.is_empty() && !id.value.is_empty())
}

pub(super) fn same_destination(a: &SaveGrant, b: &SaveGrant) -> bool {
    if a.token == b.token {
        return true;
    }
    if let (Some(a_id), Some(b_id)) = (
        usable_identity(a.destination_identity.as_ref()),
        usable_identity(b.destination_identity.as_ref()),
    ) {
        return a_id == b_id;
    }
    a.directory.as_ref().is_some_and(|directory| {
        !directory.is_empty()
            && b.directory.as_ref() == Some(directory)
            && a.display_name
                .as_deref()
                .zip(b.display_name.as_deref())
                .is_some_and(|(left, right)| {
                    !left.is_empty() && left.to_lowercase() == right.to_lowercase()
                })
    })
}

fn verify_identity(file: &CreatedFile, read: &FileRead) -> Result<(), OpenError> {
    if file.identity.is_some() && file.identity != read.identity {
        return Err(OpenError::OutcomeUncertain);
    }
    Ok(())
}

pub(super) fn selection(file: &CreatedFile, read: &FileRead) -> FileSelection {
    FileSelection {
        reference: file.reference.clone(),
        display_name: file.display_name.clone(),
        directory: file.directory.clone(),
        writable: read.writable,
    }
}

pub(super) fn references(file: &CreatedFile, key: Option<&BoundKey>) -> Vec<String> {
    std::iter::once(file.reference.clone())
        .chain(key.map(|key| key.file.reference.clone()))
        .collect()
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

impl Core {
    pub(super) fn advance_creation_pick(
        &self,
        state: &mut State,
        ctx: StepContext<'_>,
        phase: Phase,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> AdvanceOutcome {
        let Outcome::SaveFilePicked { result, .. } = outcome else {
            unreachable!("creation receipt checked before advancing");
        };
        let op_id = ctx.op_id;
        match (phase, result) {
            (Phase::PickKey { vault, key }, Ok(Some(grant))) => {
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                ));
                let token = state.tokens.issue(TokenOwner::Create);
                if ctx.remote.is_some() {
                    let write = writer(token, grant.token, key.xml, reply);
                    return AdvanceOutcome::Continue(
                        token,
                        Phase::WriteKey {
                            vault,
                            vault_grant: None,
                            write,
                            key_name: grant.display_name,
                            canonical: key.canonical,
                        },
                    );
                }
                reply.effects.push(picker(token, ctx.name, "kdbx"));
                AdvanceOutcome::Continue(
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
                Ok(Some(grant)),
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
                    return AdvanceOutcome::Done;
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
                let token = state.tokens.issue(TokenOwner::Create);
                let write = writer(token, key.grant.token, key.key.xml, reply);
                AdvanceOutcome::Continue(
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
            (Phase::PickVault { vault, key: None }, Ok(Some(grant))) => {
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
                let token = state.tokens.issue(TokenOwner::Create);
                AdvanceOutcome::Continue(token, write_vault(token, grant, vault, None, reply))
            }
            (phase, Ok(None)) => {
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::CreateVault,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Cancelled,
                    op_id,
                ));
                phase.revoke(reply);
                AdvanceOutcome::Done
            }
            (phase, Err(error)) => {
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
                AdvanceOutcome::Done
            }
            _ => unreachable!("creation receipt checked before advancing"),
        }
    }

    pub(super) fn advance_creation_key_io(
        &self,
        state: &mut State,
        ctx: StepContext<'_>,
        phase: Phase,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> AdvanceOutcome {
        let op_id = ctx.op_id;
        match (phase, outcome) {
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
                let token =
                    self.begin_readback(state, op_id, &file, kdbx::MAX_KEYFILE_BYTES, reply);
                AdvanceOutcome::Continue(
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
                self.record_exclusive_create_failure(op_id, error, system_error);
                discard_vault_grant(vault_grant, reply);
                let uncertain =
                    matches!(error, FileError::OutcomeUncertain | FileError::Unexpected);
                let key = uncertain.then_some(CreatedKeyFileState::Uncertain {
                    display_name: key_name,
                });
                let open_error = if uncertain {
                    OpenError::OutcomeUncertain
                } else {
                    file_error(error)
                };
                reply.events.push(failure(open_error, key));
                AdvanceOutcome::Done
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
                    self.record_readback_failure(op_id, *err, system_error);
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
                        let token = state.tokens.issue(TokenOwner::Create);
                        let key = BoundKey { file, canonical };
                        if let Some(remote) = ctx.remote {
                            match self.write_remote_created_vault(
                                state,
                                token,
                                remote,
                                vault,
                                Some(key),
                                reply,
                            ) {
                                Some(phase) => AdvanceOutcome::Continue(token, phase),
                                None => {
                                    state.tokens.remove(token);
                                    AdvanceOutcome::Done
                                }
                            }
                        } else {
                            AdvanceOutcome::Continue(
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
                            Some(CreatedKeyFileState::saved(file.display_name.as_deref())),
                        ));
                        self.release_access_refs(state, vec![file.reference], reply);
                        AdvanceOutcome::Done
                    }
                }
            }
            _ => unreachable!("creation receipt checked before advancing"),
        }
    }

    pub(super) fn advance_creation_vault_io(
        &self,
        state: &mut State,
        op_id: u64,
        phase: Phase,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> AdvanceOutcome {
        match (phase, outcome) {
            (
                Phase::WriteVault { digest, key, .. },
                Outcome::NewFileWritten {
                    result: Ok(file), ..
                },
            ) => {
                let token =
                    self.begin_readback(state, op_id, &file, kdbx::MAX_DATABASE_BYTES, reply);
                AdvanceOutcome::Continue(token, Phase::ReadVault { file, digest, key })
            }
            (
                Phase::WriteVault { key, .. },
                Outcome::NewFileWritten {
                    result: Err(error), ..
                },
            ) => {
                self.record_exclusive_create_failure(op_id, error, system_error);
                let open_error =
                    if matches!(error, FileError::OutcomeUncertain | FileError::Unexpected) {
                        OpenError::OutcomeUncertain
                    } else {
                        file_error(error)
                    };
                reply
                    .events
                    .push(failure(open_error, key.as_ref().map(BoundKey::saved)));
                self.release_access_refs(
                    state,
                    key.into_iter().map(|key| key.file.reference).collect(),
                    reply,
                );
                AdvanceOutcome::Done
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
                let token = state.tokens.issue(TokenOwner::Create);
                AdvanceOutcome::Verify(VerifyVault {
                    token,
                    file,
                    read,
                    digest,
                    key,
                })
            }
            (
                Phase::ReadVault { file, key, .. },
                Outcome::FileRead {
                    result: Err(error), ..
                },
            ) => {
                self.record_readback_failure(op_id, error, system_error);
                reply.events.push(failure(
                    file_error(error),
                    key.as_ref().map(BoundKey::saved),
                ));
                self.release_access_refs(state, references(&file, key.as_ref()), reply);
                AdvanceOutcome::Done
            }
            _ => unreachable!("creation receipt checked before advancing"),
        }
    }

    fn begin_readback(
        &self,
        state: &mut State,
        op_id: u64,
        file: &CreatedFile,
        max_bytes: usize,
        reply: &mut Reply,
    ) -> Token {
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
        let token = state.tokens.issue(TokenOwner::Create);
        reply.effects.push(read_back(token, file, max_bytes));
        token
    }

    fn record_exclusive_create_failure(
        &self,
        op_id: u64,
        error: FileError,
        system_error: Option<SystemErrorDetail>,
    ) {
        let (level, outcome) =
            if matches!(error, FileError::OutcomeUncertain | FileError::Unexpected) {
                (DiagnosticLevel::WARN, DiagnosticOutcome::Uncertain)
            } else {
                (DiagnosticLevel::ERROR, DiagnosticOutcome::Failed)
            };
        self.diagnostics.record(
            DiagnosticEvent::new(
                level,
                DiagnosticOp::CreateVault,
                DiagnosticStage::ExclusiveCreate,
                outcome,
                op_id,
            )
            .reason(Some(reason_from_file_error(error)))
            .system_error(system_error),
        );
    }

    fn record_readback_failure(
        &self,
        op_id: u64,
        error: FileError,
        system_error: Option<SystemErrorDetail>,
    ) {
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
    }
}
