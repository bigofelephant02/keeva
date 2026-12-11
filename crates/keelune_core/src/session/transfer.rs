//! Session-bound vault import and export orchestration.

use std::sync::Arc;

use keepass::Database;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use super::{
    Core, Effect, Event, FileError, Outcome, Reply, State, SystemErrorDetail, Token, TokenOwner,
    Unlocked,
    export_tx::{ExportTx, ExportTxPhase, PickedOutcome, WriteOutcome},
    kdbx, save, workspace,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticStage, reason_from_file_error,
};
use crate::kdbx::writer::WriteError;
use crate::transfer::{
    ImportPlan, ParsedImport, constant_time_eq_32, export_csv, export_kdbx4, is_kdbx_magic,
    parse_import_kdbx, parse_plaintext_import, preflight_import_kdbx, unique_import_group_name,
};
use crate::{ExportFormat, ImportPreview, TransferError};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransferFailure {
    Transfer(TransferError),
    File(FileError),
}

impl From<TransferError> for TransferFailure {
    fn from(error: TransferError) -> Self {
        Self::Transfer(error)
    }
}

impl From<FileError> for TransferFailure {
    fn from(error: FileError) -> Self {
        Self::File(error)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransferApiError {
    Stale,
    Busy,
    ReadOnly,
    SaveBlocked,
    NotReady,
    WrongPassword,
    Unsupported,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ImportPhase {
    Idle,
    Choosing,
    Reading,
    NeedsCredentials {
        file_name: Option<String>,
        has_key_file: bool,
        key_file_name: Option<String>,
        error: Option<TransferFailure>,
    },
    Ready {
        file_name: Option<String>,
        preview: ImportPreview,
        target_group_name: String,
    },
    Saving,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportPhase {
    Idle,
    Choosing,
    Preparing,
    Writing,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TransferStatus {
    pub import_phase: ImportPhase,
    pub export_phase: ExportPhase,
    pub can_import: bool,
    pub can_export: bool,
    pub export_busy: bool,
}

#[derive(Clone)]
pub(in crate::session) struct ImportOperation {
    pub(super) reference: Token,
    pub(super) snapshot: Token,
    pub(super) plan: Arc<ImportPlan>,
}

impl ImportOperation {
    pub(super) fn is_current(&self, vault: &Unlocked) -> bool {
        vault.snapshot == self.snapshot
    }

    pub(super) fn apply(&self, database: &mut Database) -> Result<(), WriteError> {
        self.plan.apply(database).map(|_| ())
    }

    pub(super) fn event(&self, db: &Database) -> Option<save::Event> {
        let target_group_id = db
            .root()
            .groups()
            .filter(|group| group.name == self.plan.target_group_name)
            .last()
            .map(|group| group.id().uuid().to_string())
            .unwrap_or_default();
        Some(save::Event::ImportSaved {
            reference: self.reference,
            imported_entries: self.plan.entry_count() as u64,
            imported_groups: self.plan.group_count() as u64,
            target_group_id,
            target_group_name: self.plan.target_group_name.clone(),
        })
    }
}

pub(super) struct KdbxPending {
    file_name: Option<String>,
    ciphertext: Zeroizing<Vec<u8>>,
    key_file: Option<Zeroizing<String>>,
    key_file_name: Option<String>,
    error: Option<TransferFailure>,
}

pub(super) enum ImportInternalPhase {
    ChoosingFile,
    ReadingFile {
        reference: String,
        file_name: Option<String>,
    },
    Parsing {
        op_token: Token,
    },
    NeedsCredentials(Box<KdbxPending>),
    ChoosingKeyFile(Box<KdbxPending>),
    ReadingKeyFile {
        kdbx: Box<KdbxPending>,
        key_reference: String,
        key_display_name: Option<String>,
    },
    Unlocking {
        op_token: Token,
        kdbx: Box<KdbxPending>,
    },
    Ready {
        file_name: Option<String>,
        preview: ImportPreview,
        target_group_name: String,
        parsed: Arc<ParsedImport>,
    },
}

pub(in crate::session) struct PendingImport {
    token: Token,
    epoch: u64,
    snapshot: Token,
    op_id: u64,
    vault_id: Option<String>,
    phase: ImportInternalPhase,
}

impl PendingImport {
    pub(super) fn is_busy(&self) -> bool {
        matches!(
            self.phase,
            ImportInternalPhase::ChoosingFile
                | ImportInternalPhase::ReadingFile { .. }
                | ImportInternalPhase::Parsing { .. }
                | ImportInternalPhase::ChoosingKeyFile(_)
                | ImportInternalPhase::ReadingKeyFile { .. }
                | ImportInternalPhase::Unlocking { .. }
        )
    }

    pub(in crate::session) fn retains(&self, reference: &str) -> bool {
        match &self.phase {
            ImportInternalPhase::ReadingFile {
                reference: active, ..
            } => active == reference,
            ImportInternalPhase::ReadingKeyFile { key_reference, .. } => key_reference == reference,
            _ => false,
        }
    }

    pub(in crate::session) fn revoke(self, state: &mut State, refs: &mut Vec<String>) {
        match self.phase {
            ImportInternalPhase::ChoosingFile | ImportInternalPhase::ChoosingKeyFile(_) => {
                state.files.receipt_diagnostics.remember(
                    self.token,
                    DiagnosticOp::VaultImport,
                    self.op_id,
                    self.vault_id,
                );
                state.tokens.retire(self.token, TokenOwner::RetiredFile);
            }
            ImportInternalPhase::ReadingFile { reference, .. } => {
                state.files.receipt_diagnostics.remember(
                    self.token,
                    DiagnosticOp::VaultImport,
                    self.op_id,
                    self.vault_id,
                );
                state.tokens.retire(self.token, TokenOwner::RetiredFile);
                refs.push(reference);
            }
            ImportInternalPhase::ReadingKeyFile { key_reference, .. } => {
                state.files.receipt_diagnostics.remember(
                    self.token,
                    DiagnosticOp::VaultImport,
                    self.op_id,
                    self.vault_id,
                );
                state.tokens.retire(self.token, TokenOwner::RetiredFile);
                refs.push(key_reference);
            }
            ImportInternalPhase::Parsing { .. }
            | ImportInternalPhase::NeedsCredentials(_)
            | ImportInternalPhase::Unlocking { .. }
            | ImportInternalPhase::Ready { .. } => {}
        }
    }

    fn accepts(&self, outcome: &Outcome) -> bool {
        matches!(
            (&self.phase, outcome),
            (
                ImportInternalPhase::ChoosingFile | ImportInternalPhase::ChoosingKeyFile(_),
                Outcome::OpenFilePicked { .. }
            ) | (
                ImportInternalPhase::ReadingFile { .. }
                    | ImportInternalPhase::ReadingKeyFile { .. },
                Outcome::FileRead { .. }
            )
        )
    }

    fn receipt_token(&self) -> Option<Token> {
        matches!(
            self.phase,
            ImportInternalPhase::ChoosingFile
                | ImportInternalPhase::ReadingFile { .. }
                | ImportInternalPhase::ChoosingKeyFile(_)
                | ImportInternalPhase::ReadingKeyFile { .. }
        )
        .then_some(self.token)
    }
}

pub(in crate::session) struct PendingVaultExport {
    pub(super) tx: ExportTx,
    pub(super) session: String,
    pub(super) epoch: u64,
    pub(super) snapshot: Token,
    pub(super) format: ExportFormat,
    pub(super) preparing: bool,
}

impl PendingVaultExport {
    pub(in crate::session) fn uses_grant(&self, grant: &str) -> bool {
        self.tx.uses_grant(grant)
    }

    pub(in crate::session) fn revoke(self, state: &mut State, reply: &mut Reply) {
        self.tx.revoke(state, reply);
    }
}

impl State {
    pub(super) fn claim_vault_export_effect(&mut self, token: Token) -> bool {
        let Some(vault) = self.unlocked.as_mut() else {
            return false;
        };
        let Some(export) = vault.pending_vault_export.as_ref() else {
            return false;
        };
        if export.preparing
            || export.tx.token != token
            || export.epoch != self.epoch
            || export.session != vault.workspace
            || export.snapshot != vault.snapshot
        {
            return false;
        }
        vault
            .pending_vault_export
            .as_mut()
            .is_some_and(|export| export.tx.claim(token))
    }
}

fn ensure_writable_for_import<'a>(
    state: &'a State,
    session: &str,
) -> Result<&'a Unlocked, TransferApiError> {
    if state.access.stopped {
        return Err(TransferApiError::Stale);
    }
    let vault = workspace::unlocked(state, session).map_err(|_| TransferApiError::Stale)?;
    if workspace::write_restriction(state, vault).is_some() {
        return Err(TransferApiError::ReadOnly);
    }
    if state.active_save_block().is_some() {
        return Err(TransferApiError::SaveBlocked);
    }
    Ok(vault)
}

fn map_save_error(error: save::Error) -> TransferApiError {
    match error {
        save::Error::Busy | save::Error::Conflict => TransferApiError::Busy,
        save::Error::Stale => TransferApiError::Stale,
        save::Error::Unavailable => TransferApiError::ReadOnly,
        save::Error::ExternalModification | save::Error::OutcomeUncertain => {
            TransferApiError::SaveBlocked
        }
        save::Error::Unsupported => TransferApiError::Unsupported,
        _ => TransferApiError::NotReady,
    }
}

fn transfer_reason(error: TransferError) -> DiagnosticReason {
    match error {
        TransferError::UnrecognizedFormat => DiagnosticReason::NotKdbx,
        TransferError::EmptySource | TransferError::Corrupted | TransferError::NotUtf8 => {
            DiagnosticReason::Corrupted
        }
        TransferError::EncryptedJsonUnsupported | TransferError::UnsupportedVersion => {
            DiagnosticReason::UnsupportedVersion
        }
        TransferError::TooLarge => DiagnosticReason::TooLarge,
        TransferError::TooManyItems | TransferError::ResourceLimit => {
            DiagnosticReason::ResourceLimit
        }
        TransferError::WrongPassword => DiagnosticReason::WrongPassword,
        TransferError::InvalidKeyFile => DiagnosticReason::InvalidKeyFile,
        TransferError::EncodeFailed => DiagnosticReason::SaveFailed,
    }
}

fn import_outcome_token(outcome: &Outcome) -> Option<Token> {
    match outcome {
        Outcome::OpenFilePicked { token, .. } | Outcome::FileRead { token, .. } => Some(*token),
        _ => None,
    }
}

enum ParsedSource {
    Kdbx(Zeroizing<Vec<u8>>),
    Plaintext(ParsedImport),
}

struct ParseJob {
    op_token: Token,
    epoch: u64,
    snapshot: Token,
    session: String,
    op_id: u64,
    vault_id: Option<String>,
    file_name: Option<String>,
    bytes: Zeroizing<Vec<u8>>,
}

struct ExportEncodeJob {
    write_token: Token,
    epoch: u64,
    snapshot: Token,
    session: String,
    format: ExportFormat,
    grant: keelune_platform::SaveGrant,
    db: Box<Database>,
    digest: Zeroizing<[u8; 32]>,
    key_file: Option<Zeroizing<String>>,
    resident_charge: usize,
}

impl Core {
    pub fn workspace_transfer_status(
        &self,
        session: &str,
    ) -> Result<TransferStatus, TransferApiError> {
        self.with(|state| {
            if state.access.stopped {
                return Err(TransferApiError::Stale);
            }
            let vault = workspace::unlocked(state, session).map_err(|_| TransferApiError::Stale)?;
            let (_, saving_import) = state.import_save_state(session);
            let import_phase = if saving_import {
                ImportPhase::Saving
            } else {
                match vault.pending_import.as_ref().map(|pending| &pending.phase) {
                    None => ImportPhase::Idle,
                    Some(ImportInternalPhase::ChoosingFile) => ImportPhase::Choosing,
                    Some(
                        ImportInternalPhase::ReadingFile { .. }
                        | ImportInternalPhase::Parsing { .. }
                        | ImportInternalPhase::Unlocking { .. },
                    ) => ImportPhase::Reading,
                    Some(
                        ImportInternalPhase::NeedsCredentials(kdbx)
                        | ImportInternalPhase::ChoosingKeyFile(kdbx)
                        | ImportInternalPhase::ReadingKeyFile { kdbx, .. },
                    ) => ImportPhase::NeedsCredentials {
                        file_name: kdbx.file_name.clone(),
                        has_key_file: kdbx.key_file.is_some(),
                        key_file_name: kdbx.key_file_name.clone(),
                        error: kdbx.error,
                    },
                    Some(ImportInternalPhase::Ready {
                        file_name,
                        preview,
                        target_group_name,
                        ..
                    }) => ImportPhase::Ready {
                        file_name: file_name.clone(),
                        preview: *preview,
                        target_group_name: target_group_name.clone(),
                    },
                }
            };
            let export_phase = match vault.pending_vault_export.as_ref() {
                None => ExportPhase::Idle,
                Some(export) if export.preparing => ExportPhase::Preparing,
                Some(export) => match export.tx.phase {
                    ExportTxPhase::Choosing => ExportPhase::Choosing,
                    ExportTxPhase::Writing { .. } => ExportPhase::Writing,
                },
            };
            let export_busy = export_phase != ExportPhase::Idle;
            let import_busy = saving_import
                || vault
                    .pending_import
                    .as_ref()
                    .is_some_and(PendingImport::is_busy);
            let can_import = workspace::write_restriction(state, vault).is_none()
                && state.active_save_block().is_none()
                && !state.save_in_progress()
                && !vault.drafts.has_draft()
                && !import_busy;
            let can_export = !export_busy;
            Ok(TransferStatus {
                import_phase,
                export_phase,
                can_import,
                can_export,
                export_busy,
            })
        })
    }

    pub fn workspace_import_pick_file(&self, session: &str) -> Result<Reply, TransferApiError> {
        self.with(|state| {
            let vault = ensure_writable_for_import(state, session)?;
            if state.save_in_progress() || vault.drafts.has_draft() {
                return Err(TransferApiError::Busy);
            }
            if vault
                .pending_import
                .as_ref()
                .is_some_and(PendingImport::is_busy)
            {
                return Err(TransferApiError::Busy);
            }
            let snapshot = vault.snapshot;
            let op_id = self.diagnostics.next_op_id();
            let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::VaultImport,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Started,
                    op_id,
                )
                .vault(vault_id.clone()),
            );
            let token = state.tokens.issue(TokenOwner::VaultImport);
            let pending = PendingImport {
                token,
                epoch: state.epoch,
                snapshot,
                op_id,
                vault_id,
                phase: ImportInternalPhase::ChoosingFile,
            };
            let vault =
                workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
            vault.pending_import = Some(pending);
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::PickOpenFile {
                    token,
                    extensions: vec!["csv".into(), "json".into(), "kdbx".into()],
                }],
                events: vec![Event::ImportChanged],
            })
        })
    }

    pub fn workspace_import_pick_key_file(&self, session: &str) -> Result<Reply, TransferApiError> {
        self.with(|state| {
            let vault = ensure_writable_for_import(state, session)?;
            if state.save_in_progress() || vault.drafts.has_draft() {
                return Err(TransferApiError::Busy);
            }
            let vault =
                workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
            let Some(current) = vault.pending_import.as_ref() else {
                return Err(TransferApiError::NotReady);
            };
            if current.is_busy() {
                return Err(TransferApiError::Busy);
            }
            if !matches!(current.phase, ImportInternalPhase::NeedsCredentials(_)) {
                return Err(TransferApiError::NotReady);
            }
            let mut pending = vault.pending_import.take().expect("checked");
            let ImportInternalPhase::NeedsCredentials(kdbx) = pending.phase else {
                unreachable!()
            };
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::VaultImport,
                    DiagnosticStage::SystemPick,
                    DiagnosticOutcome::Started,
                    pending.op_id,
                )
                .vault(pending.vault_id.clone()),
            );
            let token = state.tokens.issue(TokenOwner::VaultImport);
            pending.token = token;
            pending.phase = ImportInternalPhase::ChoosingKeyFile(kdbx);
            let vault =
                workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
            vault.pending_import = Some(pending);
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::PickOpenFile {
                    token,
                    extensions: Vec::new(),
                }],
                events: vec![Event::ImportChanged],
            })
        })
    }

    pub fn workspace_import_clear_key_file(
        &self,
        session: &str,
    ) -> Result<Reply, TransferApiError> {
        self.with(|state| {
            if state.access.stopped {
                return Err(TransferApiError::Stale);
            }
            let vault =
                workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
            let Some(pending) = vault.pending_import.as_mut() else {
                return Err(TransferApiError::NotReady);
            };
            if pending.is_busy() {
                return Err(TransferApiError::Busy);
            }
            let ImportInternalPhase::NeedsCredentials(kdbx) = &mut pending.phase else {
                return Err(TransferApiError::NotReady);
            };
            kdbx.key_file = None;
            kdbx.key_file_name = None;
            kdbx.error = None;
            Ok(Reply {
                events: vec![Event::ImportChanged],
                ..Reply::default()
            })
        })
    }

    pub fn workspace_import_unlock_kdbx(
        &self,
        session: &str,
        password: Zeroizing<String>,
    ) -> Result<Reply, TransferApiError> {
        let (op_token, epoch, snapshot, op_id, vault_id, ciphertext, key_file, resident_charge) =
            self.with(|state| {
                let vault = ensure_writable_for_import(state, session)?;
                if state.save_in_progress() || vault.drafts.has_draft() {
                    return Err(TransferApiError::Busy);
                }
                let resident_charge = vault
                    .database
                    .heap_allocation_charge()
                    .unwrap_or(usize::MAX);
                let vault =
                    workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
                let Some(current) = vault.pending_import.as_ref() else {
                    return Err(TransferApiError::NotReady);
                };
                if current.is_busy() {
                    return Err(TransferApiError::Busy);
                }
                if !matches!(current.phase, ImportInternalPhase::NeedsCredentials(_)) {
                    return Err(TransferApiError::NotReady);
                }
                let mut pending = vault.pending_import.take().expect("checked");
                let ImportInternalPhase::NeedsCredentials(kdbx) = pending.phase else {
                    unreachable!()
                };
                let op_token = state.token();
                let ciphertext = kdbx.ciphertext.clone();
                let key_file = kdbx.key_file.clone();
                let epoch = pending.epoch;
                let snapshot = pending.snapshot;
                let op_id = pending.op_id;
                let vault_id = pending.vault_id.clone();
                pending.phase = ImportInternalPhase::Unlocking { op_token, kdbx };
                let vault =
                    workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
                vault.pending_import = Some(pending);
                Ok((
                    op_token,
                    epoch,
                    snapshot,
                    op_id,
                    vault_id,
                    ciphertext,
                    key_file,
                    resident_charge,
                ))
            })?;

        let parsed = parse_import_kdbx(
            &ciphertext,
            &password,
            key_file.as_deref().map(String::as_str),
            resident_charge,
        );
        drop((password, ciphertext, key_file));

        self.with(|state| {
            let valid = !state.access.stopped
                && state.epoch == epoch
                && state.unlocked.as_ref().is_some_and(|vault| {
                    vault.workspace == session
                        && vault.snapshot == snapshot
                        && vault.pending_import.as_ref().is_some_and(|pending| {
                            matches!(
                                pending.phase,
                                ImportInternalPhase::Unlocking { op_token: active, .. }
                                    if active == op_token
                            )
                        })
                });
            if !valid {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::LateReceipt,
                        DiagnosticOutcome::Revoked,
                        op_id,
                    )
                    .vault(vault_id),
                );
                return Err(TransferApiError::Stale);
            }
            let vault =
                workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
            let mut pending = vault.pending_import.take().expect("validated");
            let ImportInternalPhase::Unlocking { mut kdbx, .. } = pending.phase else {
                unreachable!()
            };
            let mut reply = Reply::default();
            match parsed {
                Ok(parsed) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::VaultImport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(vault_id),
                    );
                    let target_group_name =
                        unique_import_group_name(&vault.database, self.clock.wall_ms());
                    let preview = parsed.preview();
                    pending.phase = ImportInternalPhase::Ready {
                        file_name: kdbx.file_name,
                        preview,
                        target_group_name,
                        parsed: Arc::new(parsed),
                    };
                    vault.pending_import = Some(pending);
                    reply.events.push(Event::ImportChanged);
                }
                Err(err @ (TransferError::WrongPassword | TransferError::InvalidKeyFile)) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::VaultImport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(transfer_reason(err))),
                    );
                    kdbx.error = Some(TransferFailure::Transfer(err));
                    pending.phase = ImportInternalPhase::NeedsCredentials(kdbx);
                    vault.pending_import = Some(pending);
                    reply.events.push(Event::ImportChanged);
                }
                Err(err) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            DiagnosticOp::VaultImport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(transfer_reason(err))),
                    );
                    reply.events.push(Event::ImportChanged);
                    reply
                        .events
                        .push(Event::ImportFailed(TransferFailure::Transfer(err)));
                }
            }
            Ok(reply)
        })
    }

    pub fn workspace_import_cancel(&self, session: &str) -> Result<Reply, TransferApiError> {
        self.with(|state| {
            if state.access.stopped {
                return Err(TransferApiError::Stale);
            }
            let _ = workspace::unlocked(state, session).map_err(|_| TransferApiError::Stale)?;
            let (has_import_save, _) = state.import_save_state(session);
            if has_import_save {
                return Err(TransferApiError::Busy);
            }
            let vault =
                workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
            let Some(pending) = vault.pending_import.take() else {
                return Ok(Reply::default());
            };
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::VaultImport,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Cancelled,
                    pending.op_id,
                )
                .vault(pending.vault_id.clone()),
            );
            let mut refs = Vec::new();
            pending.revoke(state, &mut refs);
            let mut reply = Reply {
                events: vec![Event::ImportChanged],
                ..Reply::default()
            };
            self.release_access_refs(state, refs, &mut reply);
            Ok(reply)
        })
    }

    pub fn workspace_commit_import(&self, session: &str) -> Result<Reply, TransferApiError> {
        self.with(|state| {
            let _ = ensure_writable_for_import(state, session)?;
            let _ = Self::save_workspace(state, session).map_err(map_save_error)?;
            if let Some(mut reply) = self
                .retry_import_save(state, session)
                .map_err(map_save_error)?
            {
                if !reply.events.contains(&Event::ImportChanged) {
                    reply.events.push(Event::ImportChanged);
                }
                return Ok(reply);
            }
            if state.save_in_progress() {
                return Err(TransferApiError::Busy);
            }
            let vault = workspace::unlocked(state, session).map_err(|_| TransferApiError::Stale)?;
            if vault.drafts.has_draft() {
                return Err(TransferApiError::Busy);
            }
            let Some(pending) = vault.pending_import.as_ref() else {
                return Err(TransferApiError::NotReady);
            };
            if pending.is_busy() {
                return Err(TransferApiError::Busy);
            }
            let ImportInternalPhase::Ready { parsed, .. } = &pending.phase else {
                return Err(TransferApiError::NotReady);
            };
            let parsed = (**parsed).clone();
            let target_group_name = unique_import_group_name(&vault.database, self.clock.wall_ms());
            let snapshot = vault.snapshot;
            let reference = state.token();
            let import = ImportOperation {
                reference,
                snapshot,
                plan: Arc::new(ImportPlan {
                    target_group_name,
                    parsed,
                }),
            };
            let mut reply = self
                .start_import_save(state, session, import)
                .map_err(map_save_error)?;
            reply.events.push(Event::ImportChanged);
            Ok(reply)
        })
    }

    pub fn workspace_export_vault(
        &self,
        session: &str,
        format: ExportFormat,
        current_password: Option<Zeroizing<String>>,
    ) -> Result<Reply, TransferApiError> {
        self.with(|state| {
            if state.access.stopped {
                return Err(TransferApiError::Stale);
            }
            let vault = workspace::unlocked(state, session).map_err(|_| TransferApiError::Stale)?;
            if vault.pending_vault_export.is_some() {
                return Err(TransferApiError::Busy);
            }
            let op_id = self.diagnostics.next_op_id();
            let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
            if format == ExportFormat::Csv {
                let Some(password) = current_password else {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::VaultExport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(DiagnosticReason::WrongPassword)),
                    );
                    return Err(TransferApiError::WrongPassword);
                };
                if password.len() > kdbx::MAX_PASSWORD_BYTES {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::VaultExport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(DiagnosticReason::WrongPassword)),
                    );
                    return Err(TransferApiError::WrongPassword);
                }
                let candidate: Zeroizing<[u8; 32]> =
                    Zeroizing::new(Sha256::digest(password.as_bytes()).into());
                drop(password);
                if !constant_time_eq_32(&candidate, &vault.digest) {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::VaultExport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(DiagnosticReason::WrongPassword)),
                    );
                    return Err(TransferApiError::WrongPassword);
                }
            } else {
                drop(current_password);
            }

            let snapshot = vault.snapshot;
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::VaultExport,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Started,
                    op_id,
                )
                .vault(vault_id.clone()),
            );
            let (suggested_name, extensions) = match format {
                ExportFormat::Kdbx => ("keelune-export.kdbx".to_owned(), vec!["kdbx".into()]),
                ExportFormat::Csv => ("keelune-export.csv".to_owned(), vec!["csv".into()]),
            };
            let (tx, effect) = ExportTx::begin(
                state,
                TokenOwner::VaultExport,
                DiagnosticOp::VaultExport,
                op_id,
                vault_id,
                suggested_name,
                extensions,
            );
            let epoch = state.epoch;
            let vault =
                workspace::unlocked_mut(state, session).map_err(|_| TransferApiError::Stale)?;
            vault.pending_vault_export = Some(PendingVaultExport {
                tx,
                session: session.to_owned(),
                epoch,
                snapshot,
                format,
                preparing: false,
            });
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![effect],
                events: Vec::new(),
            })
        })
    }

    pub(super) fn report_vault_import_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let mut reply = Reply::default();
        let parse_job = self.with(|state| {
            let token = import_outcome_token(&outcome)?;
            let pending = state.unlocked.as_mut().and_then(|vault| {
                let snapshot = vault.snapshot;
                vault.pending_import.take_if(|pending| {
                    pending.receipt_token() == Some(token)
                        && pending.epoch == state.epoch
                        && pending.snapshot == snapshot
                        && !state.access.stopped
                        && pending.accepts(&outcome)
                })
            });
            let Some(pending) = pending else {
                if state.tokens.owner(token) == Some(TokenOwner::VaultImport) {
                    state.tokens.remove(token);
                }
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                return None;
            };
            state.tokens.remove(token);
            self.handle_import_receipt(state, pending, outcome, system_error, &mut reply)
        });
        if let Some(job) = parse_job {
            self.finish_import_parse(job, &mut reply);
        }
        reply
    }

    fn handle_import_receipt(
        &self,
        state: &mut State,
        mut pending: PendingImport,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> Option<ParseJob> {
        let op_id = pending.op_id;
        let vault_id = pending.vault_id.clone();
        match (pending.phase, outcome) {
            (
                ImportInternalPhase::ChoosingFile,
                Outcome::OpenFilePicked {
                    result: Ok(Some(file)),
                    ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Succeeded,
                        op_id,
                    )
                    .vault(vault_id),
                );
                let next_token = state.tokens.issue(TokenOwner::VaultImport);
                let reference = file.reference;
                pending.token = next_token;
                pending.phase = ImportInternalPhase::ReadingFile {
                    reference: reference.clone(),
                    file_name: file.display_name,
                };
                if let Some(vault) = state.unlocked.as_mut() {
                    vault.pending_import = Some(pending);
                }
                reply.effects.push(Effect::ReadFile {
                    token: next_token,
                    reference,
                    max_bytes: kdbx::MAX_DATABASE_BYTES as u64,
                });
                reply.events.push(Event::ImportChanged);
                None
            }
            (
                ImportInternalPhase::ChoosingFile,
                Outcome::OpenFilePicked {
                    result: Ok(None), ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Cancelled,
                        op_id,
                    )
                    .vault(vault_id),
                );
                reply.events.push(Event::ImportChanged);
                None
            }
            (
                ImportInternalPhase::ChoosingFile,
                Outcome::OpenFilePicked {
                    result: Err(error), ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(reason_from_file_error(error)))
                    .system_error(system_error),
                );
                reply.events.push(Event::ImportChanged);
                reply
                    .events
                    .push(Event::ImportFailed(TransferFailure::File(error)));
                None
            }
            (
                ImportInternalPhase::ChoosingKeyFile(kdbx),
                Outcome::OpenFilePicked {
                    result: Ok(Some(file)),
                    ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Succeeded,
                        op_id,
                    )
                    .vault(vault_id),
                );
                let next_token = state.tokens.issue(TokenOwner::VaultImport);
                let key_reference = file.reference;
                pending.token = next_token;
                pending.phase = ImportInternalPhase::ReadingKeyFile {
                    kdbx,
                    key_reference: key_reference.clone(),
                    key_display_name: file.display_name,
                };
                if let Some(vault) = state.unlocked.as_mut() {
                    vault.pending_import = Some(pending);
                }
                reply.effects.push(Effect::ReadFile {
                    token: next_token,
                    reference: key_reference,
                    max_bytes: kdbx::MAX_KEYFILE_BYTES as u64,
                });
                reply.events.push(Event::ImportChanged);
                None
            }
            (
                ImportInternalPhase::ChoosingKeyFile(kdbx),
                Outcome::OpenFilePicked {
                    result: Ok(None), ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Cancelled,
                        op_id,
                    )
                    .vault(vault_id),
                );
                pending.phase = ImportInternalPhase::NeedsCredentials(kdbx);
                if let Some(vault) = state.unlocked.as_mut() {
                    vault.pending_import = Some(pending);
                }
                reply.events.push(Event::ImportChanged);
                None
            }
            (
                ImportInternalPhase::ChoosingKeyFile(mut kdbx),
                Outcome::OpenFilePicked {
                    result: Err(error), ..
                },
            ) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(reason_from_file_error(error)))
                    .system_error(system_error),
                );
                kdbx.error = Some(TransferFailure::File(error));
                pending.phase = ImportInternalPhase::NeedsCredentials(kdbx);
                if let Some(vault) = state.unlocked.as_mut() {
                    vault.pending_import = Some(pending);
                }
                reply.events.push(Event::ImportChanged);
                None
            }
            (
                ImportInternalPhase::ReadingFile {
                    reference,
                    file_name,
                },
                Outcome::FileRead { result, .. },
            ) => {
                self.release_access_refs(state, vec![reference], reply);
                match result {
                    Ok(read) => {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::VaultImport,
                                DiagnosticStage::FileRead,
                                DiagnosticOutcome::Succeeded,
                                op_id,
                            )
                            .vault(vault_id.clone()),
                        );
                        let op_token = state.token();
                        let session = state
                            .unlocked
                            .as_ref()
                            .expect("unlocked session")
                            .workspace
                            .clone();
                        let epoch = pending.epoch;
                        let snapshot = pending.snapshot;
                        pending.phase = ImportInternalPhase::Parsing { op_token };
                        if let Some(vault) = state.unlocked.as_mut() {
                            vault.pending_import = Some(pending);
                        }
                        Some(ParseJob {
                            op_token,
                            epoch,
                            snapshot,
                            session,
                            op_id,
                            vault_id,
                            file_name,
                            bytes: read.bytes,
                        })
                    }
                    Err(error) => {
                        let mapped = if error == FileError::TooLarge {
                            TransferFailure::Transfer(TransferError::TooLarge)
                        } else {
                            TransferFailure::File(error)
                        };
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::ERROR,
                                DiagnosticOp::VaultImport,
                                DiagnosticStage::FileRead,
                                DiagnosticOutcome::Failed,
                                op_id,
                            )
                            .vault(vault_id)
                            .reason(Some(reason_from_file_error(error)))
                            .system_error(system_error),
                        );
                        reply.events.push(Event::ImportChanged);
                        reply.events.push(Event::ImportFailed(mapped));
                        None
                    }
                }
            }
            (
                ImportInternalPhase::ReadingKeyFile {
                    mut kdbx,
                    key_reference,
                    key_display_name,
                },
                Outcome::FileRead { result, .. },
            ) => {
                self.release_access_refs(state, vec![key_reference], reply);
                match result {
                    Ok(read) => {
                        if read.bytes.len() > kdbx::MAX_KEYFILE_BYTES {
                            self.diagnostics.record(
                                DiagnosticEvent::new(
                                    DiagnosticLevel::ERROR,
                                    DiagnosticOp::VaultImport,
                                    DiagnosticStage::PreflightSize,
                                    DiagnosticOutcome::Failed,
                                    op_id,
                                )
                                .vault(vault_id)
                                .reason(Some(DiagnosticReason::InvalidKeyFile)),
                            );
                            kdbx.error =
                                Some(TransferFailure::Transfer(TransferError::InvalidKeyFile));
                        } else {
                            match kdbx::canonical_keyfile(&read.bytes) {
                                Ok(canonical) => {
                                    self.diagnostics.record(
                                        DiagnosticEvent::new(
                                            DiagnosticLevel::INFO,
                                            DiagnosticOp::VaultImport,
                                            DiagnosticStage::FileRead,
                                            DiagnosticOutcome::Succeeded,
                                            op_id,
                                        )
                                        .vault(vault_id),
                                    );
                                    kdbx.key_file = Some(canonical);
                                    kdbx.key_file_name = key_display_name;
                                    kdbx.error = None;
                                }
                                Err(_) => {
                                    self.diagnostics.record(
                                        DiagnosticEvent::new(
                                            DiagnosticLevel::ERROR,
                                            DiagnosticOp::VaultImport,
                                            DiagnosticStage::RustVerify,
                                            DiagnosticOutcome::Failed,
                                            op_id,
                                        )
                                        .vault(vault_id)
                                        .reason(Some(DiagnosticReason::InvalidKeyFile)),
                                    );
                                    kdbx.error = Some(TransferFailure::Transfer(
                                        TransferError::InvalidKeyFile,
                                    ));
                                }
                            }
                        }
                    }
                    Err(error) => {
                        let mapped = if error == FileError::TooLarge {
                            TransferFailure::Transfer(TransferError::InvalidKeyFile)
                        } else {
                            TransferFailure::File(error)
                        };
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::ERROR,
                                DiagnosticOp::VaultImport,
                                DiagnosticStage::FileRead,
                                DiagnosticOutcome::Failed,
                                op_id,
                            )
                            .vault(vault_id)
                            .reason(Some(reason_from_file_error(error)))
                            .system_error(system_error),
                        );
                        kdbx.error = Some(mapped);
                    }
                }
                pending.phase = ImportInternalPhase::NeedsCredentials(kdbx);
                if let Some(vault) = state.unlocked.as_mut() {
                    vault.pending_import = Some(pending);
                }
                reply.events.push(Event::ImportChanged);
                None
            }
            _ => None,
        }
    }

    fn finish_import_parse(&self, job: ParseJob, reply: &mut Reply) {
        let ParseJob {
            op_token,
            epoch,
            snapshot,
            session,
            op_id,
            vault_id,
            file_name,
            bytes,
        } = job;
        let parsed = if is_kdbx_magic(&bytes) {
            preflight_import_kdbx(&bytes).map(|()| ParsedSource::Kdbx(bytes))
        } else {
            parse_plaintext_import(&bytes, file_name.as_deref()).map(ParsedSource::Plaintext)
        };
        self.with(|state| {
            let valid = !state.access.stopped
                && state.epoch == epoch
                && state.unlocked.as_ref().is_some_and(|vault| {
                    vault.workspace == session
                        && vault.snapshot == snapshot
                        && vault.pending_import.as_ref().is_some_and(|pending| {
                            matches!(
                                pending.phase,
                                ImportInternalPhase::Parsing { op_token: active }
                                    if active == op_token
                            )
                        })
                });
            if !valid {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::VaultImport,
                        DiagnosticStage::LateReceipt,
                        DiagnosticOutcome::Revoked,
                        op_id,
                    )
                    .vault(vault_id),
                );
                return;
            }
            let vault = state.unlocked.as_mut().expect("validated");
            let mut pending = vault.pending_import.take().expect("validated");
            match parsed {
                Ok(ParsedSource::Kdbx(ciphertext)) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::VaultImport,
                            DiagnosticStage::Preflight,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(vault_id),
                    );
                    pending.phase = ImportInternalPhase::NeedsCredentials(Box::new(KdbxPending {
                        file_name,
                        ciphertext,
                        key_file: None,
                        key_file_name: None,
                        error: None,
                    }));
                    vault.pending_import = Some(pending);
                    reply.events.push(Event::ImportChanged);
                }
                Ok(ParsedSource::Plaintext(parsed)) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::VaultImport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(vault_id),
                    );
                    let target_group_name =
                        unique_import_group_name(&vault.database, self.clock.wall_ms());
                    let preview = parsed.preview();
                    pending.phase = ImportInternalPhase::Ready {
                        file_name,
                        preview,
                        target_group_name,
                        parsed: Arc::new(parsed),
                    };
                    vault.pending_import = Some(pending);
                    reply.events.push(Event::ImportChanged);
                }
                Err(error) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            DiagnosticOp::VaultImport,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(transfer_reason(error))),
                    );
                    reply.events.push(Event::ImportChanged);
                    reply
                        .events
                        .push(Event::ImportFailed(TransferFailure::Transfer(error)));
                }
            }
        });
    }

    pub(super) fn report_vault_export_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let mut reply = Reply::default();
        let encode_job = self.with(|state| {
            let token = ExportTx::outcome_token(&outcome)?;
            let pending = state.unlocked.as_mut().and_then(|vault| {
                vault
                    .pending_vault_export
                    .take_if(|export| !export.preparing && export.tx.accepts(token, &outcome))
            });
            let Some(export) = pending else {
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                return None;
            };
            match outcome {
                Outcome::SaveFilePicked { .. } => {
                    self.handle_vault_export_pick(state, export, outcome, system_error, &mut reply)
                }
                Outcome::NewFileWritten { .. } => {
                    self.handle_vault_export_write(
                        state,
                        export,
                        outcome,
                        system_error,
                        &mut reply,
                    );
                    None
                }
                _ => None,
            }
        });
        if let Some(job) = encode_job {
            self.finish_vault_export_encode(job, &mut reply);
        }
        reply
    }

    fn handle_vault_export_pick(
        &self,
        state: &mut State,
        mut export: PendingVaultExport,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> Option<ExportEncodeJob> {
        match export.tx.settle_pick(
            self,
            state,
            DiagnosticStage::OsOutcome,
            outcome,
            system_error,
        ) {
            PickedOutcome::Picked(grant) => {
                let valid = !state.access.stopped
                    && state.epoch == export.epoch
                    && state.unlocked.as_ref().is_some_and(|vault| {
                        vault.workspace == export.session && vault.snapshot == export.snapshot
                    });
                if !valid {
                    export.tx.abort_before_write(
                        self,
                        state,
                        grant.token,
                        DiagnosticReason::StaleSession,
                        reply,
                    );
                    return None;
                }
                let vault = state.unlocked.as_ref().expect("validated");
                let db = Box::new(vault.database.clone());
                let digest = vault.digest.clone();
                let key_file = vault.key_file.clone();
                let resident_charge = vault
                    .database
                    .heap_allocation_charge()
                    .unwrap_or(usize::MAX);
                let write_token = export
                    .tx
                    .start_write(state, TokenOwner::VaultExport, &grant);
                let epoch = export.epoch;
                let snapshot = export.snapshot;
                let session = export.session.clone();
                let format = export.format;
                export.preparing = true;
                state
                    .unlocked
                    .as_mut()
                    .expect("validated")
                    .pending_vault_export = Some(export);
                Some(ExportEncodeJob {
                    write_token,
                    epoch,
                    snapshot,
                    session,
                    format,
                    grant,
                    db,
                    digest,
                    key_file,
                    resident_charge,
                })
            }
            PickedOutcome::Cancelled => None,
            PickedOutcome::Failed(error) => {
                reply
                    .events
                    .push(Event::VaultExportFailed(TransferFailure::File(error)));
                None
            }
        }
    }

    fn finish_vault_export_encode(&self, job: ExportEncodeJob, reply: &mut Reply) {
        let ExportEncodeJob {
            write_token,
            epoch,
            snapshot,
            session,
            format,
            grant,
            db,
            digest,
            key_file,
            resident_charge,
        } = job;
        let encoded = match format {
            ExportFormat::Csv => Ok(export_csv(&db)),
            ExportFormat::Kdbx => export_kdbx4(
                &db,
                &digest,
                key_file.as_deref().map(String::as_str),
                resident_charge,
            ),
        };
        drop((db, digest, key_file));

        self.with(|state| {
            let valid = !state.access.stopped
                && state.epoch == epoch
                && state.unlocked.as_ref().is_some_and(|vault| {
                    vault.workspace == session
                        && vault.snapshot == snapshot
                        && vault.pending_vault_export.as_ref().is_some_and(|export| {
                            export.preparing && export.tx.token == write_token
                        })
                });
            if !valid {
                // Any active grant was already discarded or retired by lock/publish/shutdown.
                return;
            }
            let vault = state.unlocked.as_mut().expect("validated");
            match encoded {
                Ok(bytes) => {
                    let export = vault.pending_vault_export.as_mut().expect("validated");
                    export.preparing = false;
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::VaultExport,
                            DiagnosticStage::RustDecision,
                            DiagnosticOutcome::Started,
                            export.tx.op_id,
                        )
                        .vault(export.tx.vault_id.clone()),
                    );
                    reply.effects.push(Effect::WriteNewFile {
                        token: write_token,
                        grant: grant.token,
                        bytes,
                    });
                }
                Err(error) => {
                    let export = vault.pending_vault_export.take().expect("validated");
                    export.tx.abort_before_write(
                        self,
                        state,
                        grant.token,
                        transfer_reason(error),
                        reply,
                    );
                    reply
                        .events
                        .push(Event::VaultExportFailed(TransferFailure::Transfer(error)));
                }
            }
        });
    }

    fn handle_vault_export_write(
        &self,
        state: &mut State,
        export: PendingVaultExport,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        let op_id = export.tx.op_id;
        let vault_id = export.tx.vault_id.clone();
        let format = export.format;
        match export.tx.settle_write(
            self,
            state,
            DiagnosticStage::OsOutcome,
            outcome,
            system_error,
            reply,
        ) {
            WriteOutcome::Succeeded => {
                reply.events.push(Event::VaultExported(format));
            }
            WriteOutcome::OutcomeUncertain(raw_error) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::VaultExport,
                        DiagnosticStage::RustDecision,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(reason_from_file_error(raw_error))),
                );
                reply
                    .events
                    .push(Event::VaultExportFailed(TransferFailure::File(
                        FileError::OutcomeUncertain,
                    )));
            }
            WriteOutcome::Failed(error) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::VaultExport,
                        DiagnosticStage::RustDecision,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(reason_from_file_error(error))),
                );
                reply
                    .events
                    .push(Event::VaultExportFailed(TransferFailure::File(error)));
            }
        }
    }
}

#[cfg(test)]
#[allow(dead_code)]
mod test_fake {
    include!("../../../keelune_platform/tests/support/fake.rs");

    impl FakePlatform {
        pub fn file_bytes(&self, path: &str) -> Option<&[u8]> {
            self.files.get(path).map(|file| file.bytes.as_slice())
        }

        pub fn references(&self) -> &BTreeMap<String, String> {
            &self.references
        }

        pub fn save_grants_are_empty(&self) -> bool {
            self.save_grants.is_empty()
        }
    }
}

#[cfg(test)]
mod tests {
    use std::collections::VecDeque;
    use std::sync::{
        Arc,
        atomic::{AtomicU64, Ordering},
    };

    use keepass::{
        Database, DatabaseKey,
        config::{DatabaseVersion, KdfConfig},
        db::fields,
    };
    use zeroize::Zeroizing;

    use crate::{
        Core, CoreConfig, Effect, Event, ExportFormat, FileError, ImportFormat, ImportSourceHint,
        LockReason, Outcome, Reply, TransferError, kdbx, save,
    };

    use super::{ExportPhase, ImportPhase, TransferApiError, TransferFailure};

    use super::test_fake::FakePlatform;
    use keelune_platform::execute_effect;

    const PASSWORD: &str = "synthetic-transfer-session-pw";
    const IMPORT_PASSWORD: &str = "synthetic-import-kdbx-pw";
    // 2026-12-10T00:00:00Z
    const WALL_2026_12_10: u64 = 20_797 * 86_400_000;

    #[derive(Default)]
    struct FixedClock(AtomicU64);

    impl crate::Clock for FixedClock {
        fn wall_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }

        fn monotonic_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
    }

    fn cheap_vault_bytes(key_file: Option<&[u8]>) -> Vec<u8> {
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(1);
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        db.meta.database_name = Some("Synthetic Base".to_owned());
        {
            let mut root = db.root_mut();
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, "Existing Entry");
            e.set_unprotected(fields::USERNAME, "existing-user");
            e.set_protected(fields::PASSWORD, "existing-secret");
        }
        let mut key = DatabaseKey::new().with_password(PASSWORD);
        if let Some(raw_kf) = key_file {
            let mut slice = raw_kf;
            key = key.with_keyfile(&mut slice).unwrap();
        }
        let mut out = Vec::new();
        db.save(&mut out, key).unwrap();
        out
    }

    fn import_source_kdbx_bytes(password: &str, raw_keyfile: Option<&[u8]>) -> Vec<u8> {
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(1);
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        {
            let mut root = db.root_mut();
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, "Kdbx Root");
            e.set_unprotected(fields::USERNAME, "kdbx-user");
            e.set_protected(fields::PASSWORD, "kdbx-secret");
            let mut g = root.add_group();
            g.name = "ImportedSub".to_owned();
            let mut sub_e = g.add_entry();
            sub_e.set_unprotected(fields::TITLE, "Kdbx Nested");
            sub_e.set_protected(fields::PASSWORD, "nested-secret");
        }
        let mut key = DatabaseKey::new().with_password(password);
        if let Some(raw) = raw_keyfile {
            let mut slice = raw;
            key = key.with_keyfile(&mut slice).unwrap();
        }
        let mut out = Vec::new();
        db.save(&mut out, key).unwrap();
        out
    }

    fn drive_with(core: &Core, platform: &mut FakePlatform, reply: Reply) -> Vec<Event> {
        let mut events = reply.events;
        let mut queue = VecDeque::from(reply.effects);
        while let Some(effect) = queue.pop_front() {
            if let Effect::AtomicReplace { token, .. }
            | Effect::WriteNewFile { token, .. }
            | Effect::LocalIpcSend { token, .. }
            | Effect::ClipboardWrite { token, .. }
            | Effect::OpenUrl { token, .. }
            | Effect::KeychainPut { token, .. } = &effect
                && !core.claim_effect(*token)
            {
                continue;
            }
            let (outcome, _) = execute_effect(platform, effect);
            if let Some(outcome) = outcome {
                let next = core.report(outcome, 0);
                events.extend(next.events);
                queue.extend(next.effects);
            }
        }
        events
    }

    fn setup_unlocked(
        writable: bool,
        key_file: Option<(&str, &[u8])>,
    ) -> (tempfile::TempDir, Core, FakePlatform, String) {
        let dir = tempfile::tempdir().unwrap();
        let clock = Arc::new(FixedClock(AtomicU64::new(WALL_2026_12_10)));
        let core = Core::with_config_and_clock(CoreConfig::default(), clock);
        let mut platform = FakePlatform::default();
        let vault_bytes = cheap_vault_bytes(key_file.map(|(_, bytes)| bytes));
        platform.add_file("/syn/base.kdbx", &vault_bytes, writable);
        if let Some((kf_path, kf_bytes)) = key_file {
            platform.add_file(kf_path, kf_bytes, false);
        }
        drive_with(&core, &mut platform, core.start(dir.path().to_owned()));
        platform.next_open = Some("/syn/base.kdbx".into());
        drive_with(
            &core,
            &mut platform,
            core.submit_access_at(crate::AccessIntent::OpenFile, 0),
        );
        let id = core.access_view().target.unwrap().id;
        if let Some((kf_path, _)) = key_file {
            platform.next_open = Some(kf_path.into());
            drive_with(
                &core,
                &mut platform,
                core.submit_access_at(crate::AccessIntent::ChooseKeyFile(id.clone()), 0),
            );
        }
        drive_with(
            &core,
            &mut platform,
            core.submit_access_at(
                crate::AccessIntent::UnlockWithPassword {
                    id,
                    secret: Zeroizing::new(PASSWORD.to_owned()),
                },
                0,
            ),
        );
        let session = core.workspace_start(1).unwrap().session;
        (dir, core, platform, session)
    }

    #[test]
    fn csv_import_previews_commits_through_save_readback_and_releases_refs() {
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);
        let csv = concat!(
            "Group,Title,Username,Password,URL,Notes,TOTP,Tags\n",
            "Social,Forum,alice,pw-forum,https://forum.invalid,memo,,personal\n",
            ",Standalone,bob,pw-stand,https://stand.invalid,,,\n",
        );
        platform.add_file("/syn/import.csv", csv.as_bytes(), false);
        platform.next_open = Some("/syn/import.csv".into());

        let pick_reply = core.workspace_import_pick_file(&session).unwrap();
        let events = drive_with(&core, &mut platform, pick_reply);
        assert!(events.contains(&Event::ImportChanged));
        assert!(
            !platform
                .references()
                .values()
                .any(|path| path == "/syn/import.csv")
        );

        let status = core.workspace_transfer_status(&session).unwrap();
        assert!(status.can_import);
        match &status.import_phase {
            ImportPhase::Ready {
                preview,
                target_group_name,
                ..
            } => {
                assert_eq!(preview.format, ImportFormat::Csv);
                assert_eq!(preview.hint, ImportSourceHint::KeePassXc);
                assert_eq!(preview.entry_count, 2);
                assert_eq!(preview.group_count, 1);
                assert_eq!(target_group_name, "导入 · 2026-12-10");
            }
            other => panic!("expected Ready, got {other:?}"),
        }

        let commit_reply = core.workspace_commit_import(&session).unwrap();
        assert_eq!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .import_phase,
            ImportPhase::Saving
        );
        let save_events = drive_with(&core, &mut platform, commit_reply);
        let saved = save_events.iter().find_map(|event| match event {
            Event::Save(save::Event::ImportSaved {
                imported_entries,
                imported_groups,
                target_group_id,
                target_group_name,
                ..
            }) => Some((
                *imported_entries,
                *imported_groups,
                target_group_id.clone(),
                target_group_name.clone(),
            )),
            _ => None,
        });
        let (entries_count, groups_count, target_group_id, target_group_name) =
            saved.expect("expected ImportSaved event");
        assert_eq!(entries_count, 2);
        assert_eq!(groups_count, 1);
        assert_eq!(target_group_name, "导入 · 2026-12-10");
        assert_eq!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .import_phase,
            ImportPhase::Idle
        );

        let start = core.workspace_start(2).unwrap();
        assert_eq!(start.total_entries, 3);
        let group_page = core
            .workspace_browse(
                &session,
                crate::workspace::Query {
                    scope: &crate::workspace::Scope::Group(target_group_id),
                    text: "",
                    order: crate::workspace::Order::Title,
                    descending: false,
                    selected: None,
                },
            )
            .unwrap();
        assert_eq!(group_page.entries.len(), 1);
        assert_eq!(group_page.entries[0].title.as_deref(), Some("Standalone"));
        assert_eq!(group_page.groups.len(), 1);
        assert_eq!(group_page.groups[0].name, "Social");
    }

    #[test]
    fn kdbx_import_with_password_and_key_file_keeps_needs_credentials_on_wrong_password() {
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);
        let raw_kf = b"synthetic-import-key-file-bytes-32";
        let kdbx_bytes = import_source_kdbx_bytes(IMPORT_PASSWORD, Some(raw_kf));
        platform.add_file("/syn/src.kdbx", &kdbx_bytes, false);
        platform.add_file("/syn/src.keyx", raw_kf, false);

        platform.next_open = Some("/syn/src.kdbx".into());
        let pick_reply = core.workspace_import_pick_file(&session).unwrap();
        drive_with(&core, &mut platform, pick_reply);
        assert!(
            !platform
                .references()
                .values()
                .any(|path| path == "/syn/src.kdbx")
        );

        match &core
            .workspace_transfer_status(&session)
            .unwrap()
            .import_phase
        {
            ImportPhase::NeedsCredentials {
                file_name,
                has_key_file,
                key_file_name,
                error,
            } => {
                assert_eq!(file_name.as_deref(), Some("src.kdbx"));
                assert!(!has_key_file);
                assert_eq!(key_file_name.as_deref(), None);
                assert_eq!(error, &None);
            }
            other => panic!("expected NeedsCredentials, got {other:?}"),
        }

        // Wrong password without key file stays in NeedsCredentials with WrongPassword.
        let wrong_reply = core
            .workspace_import_unlock_kdbx(&session, Zeroizing::new("wrong-pw".to_owned()))
            .unwrap();
        assert!(wrong_reply.events.contains(&Event::ImportChanged));
        match &core
            .workspace_transfer_status(&session)
            .unwrap()
            .import_phase
        {
            ImportPhase::NeedsCredentials { error, .. } => {
                assert_eq!(
                    error,
                    &Some(TransferFailure::Transfer(TransferError::WrongPassword))
                );
            }
            other => panic!("expected NeedsCredentials, got {other:?}"),
        }

        // Pick key file, clear it, pick again, then unlock.
        platform.next_open = Some("/syn/src.keyx".into());
        let pick_kf = core.workspace_import_pick_key_file(&session).unwrap();
        drive_with(&core, &mut platform, pick_kf);
        assert!(
            !platform
                .references()
                .values()
                .any(|path| path == "/syn/src.keyx")
        );
        match &core
            .workspace_transfer_status(&session)
            .unwrap()
            .import_phase
        {
            ImportPhase::NeedsCredentials {
                has_key_file,
                key_file_name,
                error,
                ..
            } => {
                assert!(*has_key_file);
                assert_eq!(key_file_name.as_deref(), Some("src.keyx"));
                assert_eq!(error, &None);
            }
            other => panic!("expected NeedsCredentials with key file, got {other:?}"),
        }

        core.workspace_import_clear_key_file(&session).unwrap();
        match &core
            .workspace_transfer_status(&session)
            .unwrap()
            .import_phase
        {
            ImportPhase::NeedsCredentials {
                has_key_file,
                key_file_name,
                ..
            } => {
                assert!(!has_key_file);
                assert_eq!(key_file_name.as_deref(), None);
            }
            other => panic!("expected cleared key file, got {other:?}"),
        }

        platform.next_open = Some("/syn/src.keyx".into());
        let pick_kf2 = core.workspace_import_pick_key_file(&session).unwrap();
        drive_with(&core, &mut platform, pick_kf2);

        let ok_reply = core
            .workspace_import_unlock_kdbx(&session, Zeroizing::new(IMPORT_PASSWORD.to_owned()))
            .unwrap();
        assert!(ok_reply.events.contains(&Event::ImportChanged));
        assert!(matches!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .import_phase,
            ImportPhase::Ready { .. }
        ));
    }

    #[test]
    fn readonly_vault_rejects_import_and_allows_kdbx_export() {
        let (_dir, core, mut platform, session) = setup_unlocked(false, None);
        let status = core.workspace_transfer_status(&session).unwrap();
        assert!(!status.can_import);
        assert!(status.can_export);
        assert_eq!(
            core.workspace_import_pick_file(&session).err(),
            Some(TransferApiError::ReadOnly)
        );
        assert_eq!(
            core.workspace_commit_import(&session).err(),
            Some(TransferApiError::ReadOnly)
        );

        platform.next_save = Some("/syn/readonly-export.kdbx".into());
        let export_reply = core
            .workspace_export_vault(&session, ExportFormat::Kdbx, None)
            .unwrap();
        let events = drive_with(&core, &mut platform, export_reply);
        assert!(events.contains(&Event::VaultExported(ExportFormat::Kdbx)));
        let exported_bytes = platform.file_bytes("/syn/readonly-export.kdbx").unwrap();
        let reopened = kdbx::read(exported_bytes, PASSWORD).unwrap();
        assert_eq!(reopened.iter_all_entries().count(), 1);
    }

    #[test]
    fn lock_mid_import_and_mid_export_revokes_effects_and_discards_grants() {
        // 1. Lock mid-import while PickOpenFile/ReadFile is pending releases late refs.
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);
        let csv = "Title,Password\nA,p1\n";
        platform.add_file("/syn/late.csv", csv.as_bytes(), false);
        let pick = core.workspace_import_pick_file(&session).unwrap();
        let [Effect::PickOpenFile { token, .. }] = pick.effects.as_slice() else {
            panic!("expected PickOpenFile");
        };
        let lock_reply = core.lock();
        assert!(
            lock_reply
                .events
                .contains(&Event::Locked(LockReason::Manual))
        );

        let late_pick = core.report(
            Outcome::OpenFilePicked {
                token: *token,
                result: Ok(Some(crate::FileSelection {
                    reference: "late-import-ref".into(),
                    display_name: Some("late.csv".into()),
                    directory: None,
                    writable: Some(false),
                })),
            },
            0,
        );
        assert!(late_pick.events.is_empty());
        assert_eq!(
            late_pick.effects,
            vec![Effect::ReleaseReference {
                reference: "late-import-ref".into()
            }]
        );

        // 2. Lock mid-export after SaveFilePicked discards unclaimed grant and blocks claim.
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);
        platform.next_save = Some("/syn/late-export.kdbx".into());
        let start_export = core
            .workspace_export_vault(&session, ExportFormat::Kdbx, None)
            .unwrap();
        let [Effect::PickSaveFile { token, .. }] = start_export.effects.as_slice() else {
            panic!("expected PickSaveFile");
        };
        let (picked_outcome, _) = execute_effect(
            &mut platform,
            Effect::PickSaveFile {
                token: *token,
                suggested_name: "keelune-export.kdbx".into(),
                extensions: vec!["kdbx".into()],
            },
        );
        let write_reply = core.report(picked_outcome.unwrap(), 0);
        let [
            Effect::WriteNewFile {
                token: write_token, ..
            },
        ] = write_reply.effects.as_slice()
        else {
            panic!("expected WriteNewFile");
        };
        let lock_reply = core.lock();
        assert!(
            lock_reply
                .effects
                .iter()
                .any(|e| matches!(e, Effect::DiscardSaveGrant { .. }))
        );
        assert!(!core.claim_effect(*write_token));
        drive_with(&core, &mut platform, lock_reply);
        assert!(platform.save_grants_are_empty());
    }

    #[test]
    fn csv_export_requires_password_and_writes_expected_bytes() {
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);
        let bad = core.workspace_export_vault(
            &session,
            ExportFormat::Csv,
            Some(Zeroizing::new("wrong-password".to_owned())),
        );
        assert_eq!(bad.err(), Some(TransferApiError::WrongPassword));
        assert_eq!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .export_phase,
            ExportPhase::Idle
        );

        platform.next_save = Some("/syn/out.csv".into());
        let good = core
            .workspace_export_vault(
                &session,
                ExportFormat::Csv,
                Some(Zeroizing::new(PASSWORD.to_owned())),
            )
            .unwrap();
        let events = drive_with(&core, &mut platform, good);
        assert!(events.contains(&Event::VaultExported(ExportFormat::Csv)));
        let csv_text = std::str::from_utf8(platform.file_bytes("/syn/out.csv").unwrap()).unwrap();
        assert!(csv_text.contains("\"Existing Entry\",\"existing-user\",\"existing-secret\""));
    }

    #[test]
    fn kdbx_export_preserves_vault_key_file_and_reopens_with_same_factors() {
        let raw_kf = b"synthetic-vault-key-file-bytes-32";
        let (_dir, core, mut platform, session) =
            setup_unlocked(true, Some(("/syn/vault.keyx", raw_kf)));
        platform.next_save = Some("/syn/with-key.kdbx".into());
        let reply = core
            .workspace_export_vault(&session, ExportFormat::Kdbx, None)
            .unwrap();
        let events = drive_with(&core, &mut platform, reply);
        assert!(events.contains(&Event::VaultExported(ExportFormat::Kdbx)));

        let exported = platform.file_bytes("/syn/with-key.kdbx").unwrap();
        assert_eq!(
            kdbx::read(exported, PASSWORD).err(),
            Some(kdbx::ReadError::WrongPassword)
        );
        let canonical = kdbx::canonical_keyfile(raw_kf).unwrap();
        let digest = crate::session::password_digest(PASSWORD);
        let reopened =
            kdbx::read_with_canonical_factors(exported, &digest, Some(&canonical)).unwrap();
        assert_eq!(reopened.iter_all_entries().count(), 1);
    }

    #[test]
    fn import_cancel_save_retry_export_cancel_and_failures_work_cleanly() {
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);

        // 1. Cancel CSV import from Ready returns to Idle cleanly.
        platform.add_file("/syn/c.csv", b"Title,Password\nOne,p1\n", false);
        platform.next_open = Some("/syn/c.csv".into());
        let pick = core.workspace_import_pick_file(&session).unwrap();
        drive_with(&core, &mut platform, pick);
        assert!(matches!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .import_phase,
            ImportPhase::Ready { .. }
        ));
        let cancelled = core.workspace_import_cancel(&session).unwrap();
        assert!(cancelled.events.contains(&Event::ImportChanged));
        assert_eq!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .import_phase,
            ImportPhase::Idle
        );

        // 2. Commit import with injected readback failure -> Unresolved -> retry_save succeeds!
        platform.next_open = Some("/syn/c.csv".into());
        let pick = core.workspace_import_pick_file(&session).unwrap();
        drive_with(&core, &mut platform, pick);
        let mut commit_reply = core.workspace_commit_import(&session).unwrap();
        let mut read_count = 0usize;
        let mut events = commit_reply.events;
        let mut queue = VecDeque::from(commit_reply.effects);
        while let Some(effect) = queue.pop_front() {
            if let Effect::ReadFile { .. } = &effect {
                read_count += 1;
                if read_count == 2 {
                    platform.inject_file_failure(FileError::Io, "posix", 5);
                }
            }
            if let Effect::AtomicReplace { token, .. } = &effect {
                assert!(core.claim_effect(*token));
            }
            let (outcome, _) = execute_effect(&mut platform, effect);
            if let Some(outcome) = outcome {
                let next = core.report(outcome, 0);
                events.extend(next.events);
                queue.extend(next.effects);
            }
        }
        assert!(events.contains(&Event::Save(save::Event::Failed(
            save::Error::ReadbackUnavailable
        ))));
        // Cannot cancel while unresolved readback is pending.
        assert_eq!(
            core.workspace_import_cancel(&session).err(),
            Some(TransferApiError::Busy)
        );
        // Retrying commit_import executes readback verification and succeeds!
        commit_reply = core.workspace_commit_import(&session).unwrap();
        let retry_events = drive_with(&core, &mut platform, commit_reply);
        assert!(retry_events.iter().any(|e| matches!(
            e,
            Event::Save(save::Event::ImportSaved {
                imported_entries: 1,
                ..
            })
        )));
        assert_eq!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .import_phase,
            ImportPhase::Idle
        );

        // 3. Cancelled PickSaveFile emits no event and resets export_phase to Idle.
        platform.next_save = None;
        let exp = core
            .workspace_export_vault(&session, ExportFormat::Kdbx, None)
            .unwrap();
        let cancel_events = drive_with(&core, &mut platform, exp);
        assert!(cancel_events.is_empty());
        assert_eq!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .export_phase,
            ExportPhase::Idle
        );

        // 4. WriteNewFile failure (AlreadyExists) emits VaultExportFailed(File(AlreadyExists)).
        platform.next_save = Some("/syn/base.kdbx".into());
        let exp_exists = core
            .workspace_export_vault(&session, ExportFormat::Kdbx, None)
            .unwrap();
        let fail_events = drive_with(&core, &mut platform, exp_exists);
        assert_eq!(
            fail_events,
            vec![Event::VaultExportFailed(TransferFailure::File(
                FileError::AlreadyExists
            ))]
        );

        // 5. Corrupted CSV import releases ref and emits ImportFailed.
        platform.add_file("/syn/bad.csv", b"foo,bar\n1,2\n", false);
        platform.next_open = Some("/syn/bad.csv".into());
        let bad_pick = core.workspace_import_pick_file(&session).unwrap();
        let bad_events = drive_with(&core, &mut platform, bad_pick);
        assert!(
            !platform
                .references()
                .values()
                .any(|path| path == "/syn/bad.csv")
        );
        assert!(
            bad_events.contains(&Event::ImportFailed(TransferFailure::Transfer(
                TransferError::UnrecognizedFormat
            )))
        );

        // 6. Snapshot advance revokes pending_import and pending_vault_export.
        platform.next_open = Some("/syn/c.csv".into());
        let p = core.workspace_import_pick_file(&session).unwrap();
        drive_with(&core, &mut platform, p);
        assert!(matches!(
            core.workspace_transfer_status(&session)
                .unwrap()
                .import_phase,
            ImportPhase::Ready { .. }
        ));
        platform.next_save = Some("/syn/pending-export.kdbx".into());
        let e = core
            .workspace_export_vault(&session, ExportFormat::Kdbx, None)
            .unwrap();
        let [
            Effect::PickSaveFile {
                token: exp_pick_tok,
                ..
            },
        ] = e.effects.as_slice()
        else {
            panic!("expected PickSaveFile");
        };
        let (picked_exp, _) = execute_effect(
            &mut platform,
            Effect::PickSaveFile {
                token: *exp_pick_tok,
                suggested_name: "keelune-export.kdbx".into(),
                extensions: vec!["kdbx".into()],
            },
        );
        let write_exp = core.report(picked_exp.unwrap(), 0);
        let [
            Effect::WriteNewFile {
                token: exp_write_tok,
                ..
            },
        ] = write_exp.effects.as_slice()
        else {
            panic!("expected WriteNewFile");
        };
        // Commit a different save (library settings rename) to advance snapshot.
        let preview = core
            .preview_library_settings(
                &session,
                crate::save::LibrarySettingsEdit {
                    name: Some("Renamed Base".into()),
                    history_enabled: None,
                    history_max_items: None,
                    history_max_size: None,
                    recycle_enabled: None,
                },
            )
            .unwrap();
        let save_reply = core
            .request_library_settings_save(&session, preview.reference, false)
            .unwrap();
        let save_events = drive_with(&core, &mut platform, save_reply);
        assert!(save_events.contains(&Event::ImportChanged));
        assert!(!core.claim_effect(*exp_write_tok));
        assert!(platform.save_grants_are_empty());
        let post_status = core.workspace_transfer_status(&session).unwrap();
        assert_eq!(post_status.import_phase, ImportPhase::Idle);
        assert_eq!(post_status.export_phase, ExportPhase::Idle);
    }

    #[test]
    fn bitwarden_json_import_and_cancel_while_reading_release_refs() {
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);
        let bw = r#"{
            "encrypted": false,
            "folders": [{ "id": "f1", "name": "Cloud" }],
            "items": [{
                "folderId": "f1",
                "type": 1,
                "name": "Portal",
                "login": { "username": "bw-u", "password": "bw-p", "uris": [{ "uri": "https://bw.invalid" }] }
            }]
        }"#;
        platform.add_file("/syn/bw.json", bw.as_bytes(), false);

        // Cancel mid-ReadingFile releases reference immediately.
        let pick = core.workspace_import_pick_file(&session).unwrap();
        let [Effect::PickOpenFile { token, .. }] = pick.effects.as_slice() else {
            panic!("expected PickOpenFile");
        };
        platform.next_open = Some("/syn/bw.json".into());
        let (picked_outcome, _) = execute_effect(
            &mut platform,
            Effect::PickOpenFile {
                token: *token,
                extensions: vec!["csv".into(), "json".into(), "kdbx".into()],
            },
        );
        let read_reply = core.report(picked_outcome.unwrap(), 0);
        let [
            Effect::ReadFile {
                token: read_token, ..
            },
        ] = read_reply.effects.as_slice()
        else {
            panic!("expected ReadFile");
        };
        assert!(platform.references().values().any(|p| p == "/syn/bw.json"));
        let cancel_reply = core.workspace_import_cancel(&session).unwrap();
        assert!(cancel_reply.events.contains(&Event::ImportChanged));
        drive_with(&core, &mut platform, cancel_reply);
        assert!(!platform.references().values().any(|p| p == "/syn/bw.json"));
        // Late FileRead produces no events.
        let late = core.report(
            Outcome::FileRead {
                token: *read_token,
                result: Ok(crate::FileRead {
                    bytes: Zeroizing::new(bw.as_bytes().to_vec()),
                    identity: None,
                    writable: Some(false),
                }),
            },
            0,
        );
        assert!(late.events.is_empty());

        // Full Bitwarden JSON import flow succeeds.
        platform.next_open = Some("/syn/bw.json".into());
        let pick2 = core.workspace_import_pick_file(&session).unwrap();
        drive_with(&core, &mut platform, pick2);
        match &core
            .workspace_transfer_status(&session)
            .unwrap()
            .import_phase
        {
            ImportPhase::Ready { preview, .. } => {
                assert_eq!(preview.format, ImportFormat::BitwardenJson);
                assert_eq!(preview.hint, ImportSourceHint::Bitwarden);
                assert_eq!(preview.entry_count, 1);
                assert_eq!(preview.group_count, 1);
            }
            other => panic!("expected Ready, got {other:?}"),
        }
        let commit = core.workspace_commit_import(&session).unwrap();
        let events = drive_with(&core, &mut platform, commit);
        assert!(events.iter().any(|e| matches!(
            e,
            Event::Save(save::Event::ImportSaved {
                imported_entries: 1,
                imported_groups: 1,
                ..
            })
        )));
    }

    #[test]
    fn credentials_save_updates_unlocked_key_file_for_subsequent_kdbx_export() {
        let (_dir, core, mut platform, session) = setup_unlocked(true, None);
        let new_kf = b"synthetic-replacement-keyfile-bytes-32";
        platform.add_file("/syn/new.keyx", new_kf, false);
        platform.next_open = Some("/syn/new.keyx".into());

        let pick_kf = core.pick_credential_key_file(&session).unwrap();
        let kf_events = drive_with(&core, &mut platform, pick_kf);
        let kf_ref = kf_events
            .iter()
            .find_map(|event| match event {
                Event::Save(save::Event::CredentialKeyFilePicked(selection)) => {
                    Some(selection.reference)
                }
                _ => None,
            })
            .expect("expected CredentialKeyFilePicked");

        let new_pw = "synthetic-updated-vault-pw";
        let cred_req = core
            .request_credentials_save(
                &session,
                save::CredentialChange {
                    current_password: Zeroizing::new(PASSWORD.to_owned()),
                    new_password: Zeroizing::new(new_pw.to_owned()),
                    confirmation: Zeroizing::new(new_pw.to_owned()),
                    key_file: save::CredentialKeyFileChange::Replace { reference: kf_ref },
                },
            )
            .unwrap();
        let cred_events = drive_with(&core, &mut platform, cred_req.reply);
        assert!(cred_events.iter().any(|e| matches!(
            e,
            Event::Save(save::Event::CredentialsSaved { reference }) if *reference == cred_req.reference
        )));

        platform.next_save = Some("/syn/after-cred.kdbx".into());
        let exp = core
            .workspace_export_vault(&session, ExportFormat::Kdbx, None)
            .unwrap();
        let exp_events = drive_with(&core, &mut platform, exp);
        assert!(exp_events.contains(&Event::VaultExported(ExportFormat::Kdbx)));

        let exported = platform.file_bytes("/syn/after-cred.kdbx").unwrap();
        assert_eq!(
            kdbx::read(exported, new_pw).err(),
            Some(kdbx::ReadError::WrongPassword)
        );
        let canonical = kdbx::canonical_keyfile(new_kf).unwrap();
        let digest = crate::session::password_digest(new_pw);
        let reopened =
            kdbx::read_with_canonical_factors(exported, &digest, Some(&canonical)).unwrap();
        assert_eq!(reopened.iter_all_entries().count(), 1);
    }
}
