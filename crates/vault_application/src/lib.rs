//! Core session ownership. No Flutter, native ABI, codec or OS dependency.
#![forbid(unsafe_code)]

#[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
pub mod save;
pub mod entry_draft;

#[cfg(feature = "local-write")]
pub mod creation;
#[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
pub use save::editing_authorization;

mod admission;
pub mod attachments;
#[cfg(feature = "autofill")]
pub mod autofill;
pub mod backup;
mod byte_budget;
mod cache_budget;
pub mod events;
pub mod password;
pub mod quick_unlock;
pub mod recovery_retirement;
pub mod recycle_restore;
pub mod source;
mod source_snapshot;
pub mod storage;
pub mod totp;
pub mod workspace_entries;

use source::{ReadOnlySource, SourceReadTicket};
use std::{
    collections::BTreeMap,
    sync::{
        Arc, Mutex, MutexGuard,
        atomic::{AtomicU64, Ordering},
    },
};
use storage::{EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageProvider, StorageVersion};
use vault_domain::{
    CoreError, EntryPage, EntrySummary, HostCursor, HostEventBatch, HostStateSnapshot,
    MAX_PAGE_SIZE, ReadOnlyReason, SessionState, SourceState, WriteStatus,
};

/// Readable without a writer registration or platform scope. Business flags
/// and write restrictions are one Core snapshot; no OS authorization is stored.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SessionWriteState {
    pub status: WriteStatus,
    pub dirty: bool,
    pub needs_recovery: bool,
}

pub const MAX_SOURCE_SNAPSHOT_BYTES: usize = 64 * 1024 * 1024;

/// Private model replacement and its encrypted recovery candidate. No paths,
/// platform types or transport serialization; caller must validate lifecycle.
#[cfg(feature = "local-write")]
pub struct StagedEdit {
    pub document: Box<dyn VaultDocument>,
    pub encrypted: Vec<u8>,
}

#[cfg(feature = "local-write")]
pub struct StagedStructuralEdit {
    pub edit: StagedEdit,
    pub receipt: Option<vault_domain::structural_undo::StructuralReceipt>,
}

/// Authentication provenance supplied by the trusted codec, never by UI input.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum AuthenticationOrigin {
    OtherCredentials,
    MasterPassword,
    QuickUnlock,
}

/// Key-equivalent secret. Core must fence access by source/session lifecycle.
/// Rust-only synchronous borrowing; never expose through DTOs or logs.
/// Implementations must zeroize their owned storage on drop.
pub trait QuickUnlockMaterial: Send {
    fn with_bytes(&self, visitor: &mut dyn FnMut(&[u8]));
}

pub trait VaultDocument: Send {
    fn has_quick_unlock_material(&self) -> bool {
        false
    }
    fn authentication_origin(&self) -> AuthenticationOrigin {
        AuthenticationOrigin::OtherCredentials
    }
    /// One-shot transfer, available only after successful primary authentication.
    /// This capability grants no writer authorization.
    fn take_quick_unlock_material(&mut self) -> Option<Box<dyn QuickUnlockMaterial>> {
        None
    }

    #[cfg(feature = "local-write")]
    fn stage_mutation_recorded(
        &self,
        mutation: vault_domain::VaultMutation<'_>,
    ) -> Result<StagedStructuralEdit, CoreError> {
        Ok(StagedStructuralEdit {
            edit: self.stage_mutation(mutation)?,
            receipt: None,
        })
    }
    #[cfg(feature = "local-write")]
    fn structural_inverse_requires_snapshot(
        &self,
        receipt: &vault_domain::structural_undo::StructuralReceipt,
    ) -> Result<bool, CoreError> {
        Ok(receipt.requires_snapshot())
    }
    #[cfg(feature = "local-write")]
    fn stage_structural_inverse(
        &self,
        _receipt: &vault_domain::structural_undo::StructuralReceipt,
    ) -> Result<StagedStructuralEdit, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn vault_settings(&self) -> Result<vault_domain::VaultSettings, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    /// Human-readable name from authenticated vault metadata. Never a path.
    fn vault_name(&self) -> Option<&str> {
        None
    }
    /// Page a single document snapshot in stable order. Attachment names are
    /// unique across the entire entry and are the keys used for reads and edits.
    fn attachments(
        &self,
        _id: &str,
        _offset: u64,
        _limit: u32,
    ) -> Result<(u64, Vec<vault_domain::AttachmentSummary>), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn attachment_bytes(&self, _id: &str, _name: &str) -> Result<&[u8], CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn recycle_group_location(
        &self,
        _id: Option<&str>,
    ) -> Result<Option<recycle_restore::RecycleGroupLocation>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn validate_recycle_removal(
        &self,
        _target: vault_domain::RecycleRemoval<'_>,
    ) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn validate_recycle_restore(&self, _target: vault_domain::RecycleRestore<'_>) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn validate_move_target(&self, _target: &vault_domain::MoveTarget<'_>) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn validate_tag_edit(&self, _edit: vault_domain::EntryTagEdit<'_>) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn validate_entry_workspace_target(
        &self,
        _target: vault_domain::EntryWorkspaceTarget<'_>,
    ) -> Result<vault_domain::EntryWorkspaceTargetCheck, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn validate_attachment_removal(&self, _id: &str, _name: &str) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn validate_group_name_edit(&self, _target: Option<&str>, _name: &str) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn clearable_recycle_entry_count(&self) -> Result<u64, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn groups(
        &self,
        _offset: u64,
        _limit: u32,
    ) -> Result<(u64, Vec<vault_domain::GroupSummary>), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn page_in_group(
        &self,
        _group: &str,
        _offset: u64,
        _limit: u32,
    ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    /// Create exactly one entry and return its adapter-assigned identity from
    /// the same private candidate. No projection diff or second mutation.
    #[cfg(feature = "local-write")]
    fn stage_create_entry(
        &self,
        _mutation: vault_domain::VaultMutation<'_>,
    ) -> Result<(StagedEdit, String), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    #[cfg(feature = "local-write")]
    fn stage_mutation(
        &self,
        _mutation: vault_domain::VaultMutation<'_>,
    ) -> Result<StagedEdit, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    /// Formal adapter qualification; ordinary read-only models must not gain a
    /// byte-copy save path simply by loading a recovery envelope.
    #[cfg(feature = "local-write")]
    fn supports_recovery_save(&self) -> bool {
        false
    }

    #[cfg(feature = "local-write")]
    fn stage_credentials(
        &self,
        _credentials: UnlockCredentials<'_>,
    ) -> Result<StagedEdit, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    #[cfg(feature = "local-write")]
    fn stage_edit(
        &self,
        _id: &str,
        _fields: &[vault_domain::FieldEdit],
    ) -> Result<StagedEdit, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    /// Field edit and optional group move in one staged model. The default
    /// keeps read-only/test adapters source-compatible and ignores the group.
    #[cfg(feature = "local-write")]
    fn stage_edit_in_group(
        &self,
        id: &str,
        fields: &[vault_domain::FieldEdit],
        _group: Option<&str>,
    ) -> Result<StagedEdit, CoreError> {
        self.stage_edit(id, fields)
    }
    #[cfg(feature = "local-write")]
    fn stage_edit_with_tags(
        &self,
        id: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        _tags: Option<&[String]>,
    ) -> Result<StagedEdit, CoreError> {
        self.stage_edit_in_group(id, fields, group)
    }
    #[cfg(feature = "local-write")]
    fn stage_edit_with_tags_and_removals(
        &self,
        id: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        tags: Option<&[String]>,
        removals: &[&str],
    ) -> Result<StagedEdit, CoreError> {
        if removals.is_empty() {
            self.stage_edit_with_tags(id, fields, group, tags)
        } else {
            Err(CoreError::UnsupportedFormat)
        }
    }
    #[cfg(feature = "local-write")]
    fn stage_entry_edit(&self, edit: vault_domain::EntryEdit<'_>) -> Result<StagedEdit, CoreError> {
        if !edit.add_attachments.is_empty() {
            return Err(CoreError::UnsupportedFormat);
        }
        self.stage_edit_with_tags_and_removals(
            edit.id,
            edit.fields,
            edit.group,
            edit.tags,
            edit.remove_attachments,
        )
    }
    fn format_restrictions(&self) -> Vec<ReadOnlyReason> {
        vec![ReadOnlyReason::FormatNotFullyValidated]
    }
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    fn edit_title(&mut self, _id: &str, _title: &str) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    /// Development encoder output must fit MAX_SNAPSHOT_BYTES in both length
    /// and Vec capacity. Core prepays that output; adapters must separately
    /// bound their own parse/serialization/crypto intermediate allocations.
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    fn encode(&self, _credentials: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    /// Newest versions first. The stable index of each item is its position
    /// in the underlying history, from zero for the oldest version.
    fn history_page(
        &self,
        _id: &str,
        _offset: u64,
        _limit: u32,
    ) -> Result<(u64, Vec<vault_domain::HistorySummary>), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn history_fields(
        &self,
        _id: &str,
        _index: u64,
    ) -> Result<Vec<vault_domain::EntryField>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn history_value(&self, _id: &str, _index: u64, _field: &str) -> Result<String, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn entry_location(&self, _id: &str) -> Result<Option<vault_domain::EntryLocation>, CoreError> {
        Ok(None)
    }
    fn entry_icon(&self, _id: &str) -> Result<Option<vault_domain::EntryIcon>, CoreError> {
        Ok(None)
    }
    fn entry_fields(&self, _id: &str) -> Result<Vec<vault_domain::EntryField>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    /// Entry tag projection in storage order, using the shared tag policy.
    fn entry_tags(&self, _id: &str) -> Result<Vec<String>, CoreError> {
        Ok(Vec::new())
    }
    fn tag_catalog(&self) -> Result<Vec<String>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn field_value(&self, _id: &str, _field: &str) -> Result<String, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn field_matches(&self, id: &str, name: &str, proposed: &str) -> Result<bool, CoreError> {
        let stored = zeroize::Zeroizing::new(self.field_value(id, name)?);
        Ok(stored.as_str() == proposed)
    }
    /// Query the live workspace, or the direct entries in an explicitly selected group.
    fn entries_by_tag(
        &self,
        _tag: &str,
        _group: Option<&str>,
        _offset: u64,
        _limit: u32,
    ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn search(
        &self,
        _query: &str,
        _group: Option<&str>,
        _offset: u64,
        _limit: u32,
    ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    #[cfg(feature = "local-write")]
    fn encode_session(&self) -> Result<Vec<u8>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn page(&self, offset: u64, limit: u32) -> Result<(u64, Vec<EntrySummary>), CoreError>;
}

/// Borrowed only during an unlock. None differs from an explicitly empty password.
/// Deliberately has no Debug/Serialize implementation.
pub struct UnlockCredentials<'a> {
    pub password: Option<&'a str>,
    pub keyfile: Option<&'a [u8]>,
}

pub trait VaultCodec: Send + Sync {
    /// Password-factor digest, not a password string, keyfile or transformed KDF key.
    /// The caller must already hold a lifecycle-fenced, platform-authorized lease.
    fn unlock_with_password_digest(
        &self,
        _encrypted: &[u8],
        _digest: &[u8],
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }

    fn unlock(&self, encrypted: &[u8], password: &str)
    -> Result<Box<dyn VaultDocument>, CoreError>;

    fn unlock_with_credentials(
        &self,
        encrypted: &[u8],
        credentials: UnlockCredentials<'_>,
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        if credentials.keyfile.is_some() {
            return Err(CoreError::UnsupportedFormat);
        }
        self.unlock(
            encrypted,
            credentials.password.ok_or(CoreError::InvalidArgument)?,
        )
    }
}

// Handles are process-local and never reused, even across host instances.
// Refuse exhaustion rather than wrapping and accepting an old handle.
static NEXT_HANDLE: AtomicU64 = AtomicU64::new(1);

pub fn allocate_handle() -> Result<u64, CoreError> {
    NEXT_HANDLE
        .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |value| {
            value.checked_add(1)
        })
        .map_err(|_| CoreError::ResourceLimit)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SessionToken {
    pub handle: u64,
    pub epoch: u64,
}

pub struct NavigationWriteIntent {
    token: SessionToken,
    revision: u64,
    write: u64,
}

impl NavigationWriteIntent {
    pub fn sequence(&self) -> u64 {
        self.write
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SessionStatus {
    pub epoch: u64,
    pub unlocked: bool,
}

type SharedDocument = Arc<Mutex<Box<dyn VaultDocument>>>;

#[derive(Default)]
struct SaveConflict {
    exit_request: Option<u64>,
    exit_approved: bool,
}

#[derive(Default)]
struct MutationReceipts {
    in_flight: bool,
    unconfirmed: bool,
    last_notified: Option<u64>,
}

/// Holds admission until the OS provider has returned its outer receipt.
pub struct MutationLease<'a> {
    host: &'a CoreHost,
    token: SessionToken,
    uncertain: bool,
}

impl MutationLease<'_> {
    pub fn finish(mut self, uncertain: bool) {
        self.uncertain = uncertain;
    }
}

impl Drop for MutationLease<'_> {
    fn drop(&mut self) {
        if let Ok(mut state) = self.host.state()
            && let Ok(session) = CoreHost::active_session_mut(&mut state, self.token)
        {
            session.mutation_receipts.unconfirmed |= self.uncertain;
            session.mutation_receipts.in_flight = false;
        }
    }
}

pub struct MutationObservation {
    pub blocked: bool,
    pub pending: bool,
    pub newly_accepted: bool,
}

struct Session {
    mutation_receipts: MutationReceipts,
    navigation_write: Option<u64>,
    save_conflict: Option<SaveConflict>,
    configuration_auth: Option<quick_unlock::configuration::AuthenticationConfigurationWitness>,
    epoch: u64,
    document: Option<SharedDocument>,
    revision: u64,
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    encrypted_identity: save::EncryptedIdentity,
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    saved_revision: u64,
    source: Option<u64>,
}

struct RegisteredSource {
    provider: Arc<ReadOnlySource>,
    epoch: u64,
    pending: Option<SourceReadTicket>,
    bytes: usize,
    has_snapshot: bool,
}

#[derive(Default)]
struct HostState {
    enrollments: quick_unlock::Ledger,
    configuration_bindings: BTreeMap<u64, quick_unlock::configuration::ConfigurationBinding>,
    generation: u64,
    closed: bool,
    adopted: bool,
    sessions: BTreeMap<u64, Session>,
    sources: BTreeMap<u64, RegisteredSource>,
    source_bytes: usize,
    recovery_retirements: BTreeMap<u64, u64>,
    unlocks_in_flight: usize,
    journal: events::Journal,
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    saves: save::Ledger,
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    encoders_in_flight: usize,
}

impl HostState {
    fn retire(&mut self) {
        self.closed = true;
        quick_unlock::clear(self);
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        self.saves.invalidate_all();
        self.sessions.clear();
        self.recovery_retirements.clear();
        self.sources.clear();
        self.source_bytes = 0;
    }

    fn changed(&mut self) -> Result<(), CoreError> {
        quick_unlock::prune(self);
        self.configuration_bindings
            .retain(|source, _| self.sources.contains_key(source));
        if let Err(error) = self.journal.changed() {
            // Exhaustion cannot wrap/reuse a cursor. Fail closed even if the
            // mutation already happened; no partially observed host is reused.
            self.closed = true;
            quick_unlock::clear(self);
            self.sessions.clear();
            self.recovery_retirements.clear();
            self.sources.clear();
            self.source_bytes = 0;
            return Err(error);
        }
        Ok(())
    }
}

pub struct CoreHost {
    state: Mutex<HostState>,
    unlock_budget: Arc<admission::UnlockBudget>,
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    plan_budget: Arc<byte_budget::ByteBudget>,
}
impl Default for CoreHost {
    fn default() -> Self {
        Self {
            state: Mutex::default(),
            unlock_budget: admission::shared_unlock_budget(),
            #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
            plan_budget: save::plan_budget::shared(),
        }
    }
}

impl CoreHost {
    fn state(&self) -> Result<MutexGuard<'_, HostState>, CoreError> {
        let mut state = self.state.lock().map_err(|_| CoreError::Internal)?;
        quick_unlock::prune(&mut state);
        if state.closed {
            return Err(CoreError::InvalidHandle);
        }
        if state.journal.stream == 0 {
            state.journal.stream = allocate_handle()?;
        }
        Ok(state)
    }

    pub fn unlock(
        &self,
        codec: &dyn VaultCodec,
        encrypted: &[u8],
        password: &str,
    ) -> Result<SessionToken, CoreError> {
        self.unlock_with_credentials(
            codec,
            encrypted,
            UnlockCredentials {
                password: Some(password),
                keyfile: None,
            },
        )
    }

    pub fn unlock_with_credentials(
        &self,
        codec: &dyn VaultCodec,
        encrypted: &[u8],
        credentials: UnlockCredentials<'_>,
    ) -> Result<SessionToken, CoreError> {
        let permit = self.begin_unlock()?;
        let generation = permit.generation;
        // Expensive work does not hold the host mutex. lock_all/shutdown can revoke it.
        let document = codec.unlock_with_credentials(encrypted, credentials)?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        let encrypted_identity = save::EncryptedIdentity::of(encrypted);
        let mut state = self.state()?;
        if state.generation != generation {
            return Err(CoreError::StaleEpoch);
        }
        if state.sessions.len() >= 64 {
            return Err(CoreError::ResourceLimit);
        }
        let handle = allocate_handle()?;
        state.sessions.insert(
            handle,
            Session {
                mutation_receipts: Default::default(),
                navigation_write: None,
                save_conflict: None,
                configuration_auth: None,
                epoch: 1,
                document: Some(Arc::new(Mutex::new(document))),
                revision: 0,
                #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
                encrypted_identity,
                #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
                saved_revision: 0,
                source: None,
            },
        );
        state.changed()?;
        Ok(SessionToken { handle, epoch: 1 })
    }

    pub fn source_create(&self) -> Result<u64, CoreError> {
        let mut state = self.state()?;
        if state.sources.len() >= 64 {
            return Err(CoreError::ResourceLimit);
        }
        let id = allocate_handle()?;
        state.sources.insert(
            id,
            RegisteredSource {
                provider: Arc::new(ReadOnlySource::new(id)),
                epoch: 1,
                pending: None,
                bytes: 0,
                has_snapshot: false,
            },
        );
        state.changed()?;
        Ok(id)
    }

    pub fn source_read_begin(&self, source: u64) -> Result<SourceReadTicket, CoreError> {
        let mut state = self.state()?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        if state.sessions.values().any(|session| {
            session.source == Some(source)
                && session.document.is_some()
                && session.revision != session.saved_revision
        }) {
            return Err(CoreError::Conflict);
        }
        let current = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
        if current.pending.is_none()
            && state
                .sources
                .values()
                .filter(|s| s.pending.is_some())
                .count()
                >= 4
        {
            return Err(CoreError::ResourceLimit);
        }
        let epoch = current
            .epoch
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        let ticket = SourceReadTicket {
            source,
            request: allocate_handle()?,
        };
        let current = state
            .sources
            .get_mut(&source)
            .ok_or(CoreError::InvalidHandle)?;
        current.epoch = epoch;
        current.pending = Some(ticket); // A newer request supersedes an older one.
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        {
            let handles: Vec<_> = state
                .sessions
                .iter()
                .filter(|(_, session)| session.source == Some(source))
                .map(|(&handle, _)| handle)
                .collect();
            for handle in handles {
                state.saves.invalidate_session(handle);
            }
        }
        state.changed()?;
        Ok(ticket)
    }

    /// A source can repair its name only while its original read is pending.
    pub fn publish_source_repair<T>(
        &self,
        ticket: SourceReadTicket,
        rename: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        if state
            .sources
            .get(&ticket.source)
            .and_then(|source| source.pending)
            != Some(ticket)
        {
            return Err(CoreError::StaleEpoch);
        }
        let receipt = rename();
        drop(state);
        Ok(receipt)
    }

    pub fn source_read_cancel(&self, ticket: SourceReadTicket) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let source = state
            .sources
            .get_mut(&ticket.source)
            .ok_or(CoreError::StaleEpoch)?;
        if source.pending != Some(ticket) {
            return Err(CoreError::StaleEpoch);
        }
        source.pending = None;
        state.changed()?;
        Ok(())
    }

    pub fn source_read_publish(
        &self,
        ticket: SourceReadTicket,
        encrypted: &[u8],
    ) -> Result<StorageVersion, CoreError> {
        self.source_read_publish_checked(ticket, encrypted, |_| Ok(()))
    }

    /// Apply a bounded adapter check after validating the ticket and before
    /// reserving storage. The check must not perform I/O or call back into the host.
    pub fn source_read_publish_checked(
        &self,
        ticket: SourceReadTicket,
        encrypted: &[u8],
        check_header: fn(&[u8]) -> Result<(), CoreError>,
    ) -> Result<StorageVersion, CoreError> {
        if encrypted.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let provider = {
            let state = self.state()?;
            let source = state
                .sources
                .get(&ticket.source)
                .ok_or(CoreError::StaleEpoch)?;
            if source.pending != Some(ticket) {
                return Err(CoreError::StaleEpoch);
            }
            if state.source_bytes - source.bytes + encrypted.len() > MAX_SOURCE_SNAPSHOT_BYTES {
                return Err(CoreError::ResourceLimit);
            }
            check_header(encrypted)?;
            source.provider.clone()
        };
        // Reserve shared bytes BEFORE copying. Revocation does not return the
        // reservation until this actual worker and its buffer have left scope.
        let reservation = provider
            .reserve(encrypted.len())
            .map_err(|error| match error {
                storage::StorageError::ResourceLimit => CoreError::ResourceLimit,
                _ => CoreError::Internal,
            })?;
        // Copy outside the host mutex; revalidate after concurrent lock/revoke/refresh.
        let bytes = encrypted.to_vec();
        let version = StorageVersion(allocate_handle()?);
        let mut state = self.state()?;
        let source = state
            .sources
            .get(&ticket.source)
            .ok_or(CoreError::StaleEpoch)?;
        if source.pending != Some(ticket) {
            return Err(CoreError::StaleEpoch);
        }
        let total = state.source_bytes - source.bytes + bytes.len();
        if total > MAX_SOURCE_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let source = state
            .sources
            .get_mut(&ticket.source)
            .ok_or(CoreError::StaleEpoch)?;
        let epoch = source
            .epoch
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        source
            .provider
            .replace_reserved(EncryptedSnapshot { bytes, version }, reservation)
            .map_err(|error| match error {
                storage::StorageError::ResourceLimit => CoreError::ResourceLimit,
                _ => CoreError::Internal,
            })?;
        source.bytes = encrypted.len();
        source.has_snapshot = true;
        source.pending = None;
        source.epoch = epoch;
        state.source_bytes = total;
        // Read-only Foundation refresh is deliberately conservative: every accepted
        // snapshot invalidates sessions derived from its predecessor, even if equal.
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        {
            let handles: Vec<_> = state
                .sessions
                .iter()
                .filter(|(_, session)| session.source == Some(ticket.source))
                .map(|(&id, _)| id)
                .collect();
            for handle in handles {
                state.saves.invalidate_session(handle);
            }
        }
        state
            .sessions
            .retain(|_, session| session.source != Some(ticket.source));
        state.changed()?;
        Ok(version)
    }

    pub fn source_revoke(&self, id: u64) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let source = state.sources.remove(&id).ok_or(CoreError::InvalidHandle)?;
        state.recovery_retirements.remove(&id);
        state.source_bytes -= source.bytes;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        {
            let handles: Vec<_> = state
                .sessions
                .iter()
                .filter(|(_, session)| session.source == Some(id))
                .map(|(&handle, _)| handle)
                .collect();
            for handle in handles {
                state.saves.invalidate_session(handle);
            }
        }
        state
            .sessions
            .retain(|_, session| session.source != Some(id));
        state.changed()?;
        Ok(())
    }

    pub fn unlock_source(
        &self,
        codec: &dyn VaultCodec,
        source: u64,
        credentials: UnlockCredentials<'_>,
    ) -> Result<SessionToken, CoreError> {
        self.unlock_source_using(
            source,
            None,
            |bytes| codec.unlock_with_credentials(bytes, credentials),
            None,
            None,
        )
    }
    fn unlock_source_using(
        &self,
        source: u64,
        required_configuration: Option<quick_unlock::EnrollmentConfigurationRecord>,
        decode: impl FnOnce(&[u8]) -> Result<Box<dyn VaultDocument>, CoreError>,
        delivery_gate: Option<&dyn quick_unlock::QuickUnlockReadProvider>,
        configuration_store: Option<Arc<dyn quick_unlock::EnrollmentConfigurationStore>>,
    ) -> Result<SessionToken, CoreError> {
        let permit = self.begin_unlock()?;
        let (generation, source_epoch, provider, configuration_auth) = {
            let state = self.state()?;
            if state.generation != permit.generation {
                return Err(CoreError::StaleEpoch);
            }
            let registered = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
            if registered.pending.is_some() || state.recovery_retirements.contains_key(&source) {
                return Err(CoreError::Conflict);
            }
            (
                state.generation,
                registered.epoch,
                registered.provider.clone(),
                quick_unlock::configuration::capture_auth(&state, source)?,
            )
        };
        let snapshot =
            provider
                .borrow_snapshot(&source.to_string())
                .map_err(|error| match error {
                    storage::StorageError::NotFound => CoreError::NotFound,
                    storage::StorageError::ResourceLimit => CoreError::ResourceLimit,
                    _ => CoreError::Internal,
                })?;
        // The immutable view owns the ciphertext and budget independently.
        // Do not pin a provider's later replacement cache through an old decode.
        drop(provider);
        let document = decode(snapshot.bytes())?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        let encrypted_identity = save::EncryptedIdentity::of(snapshot.bytes());
        // No host/config mutex is held while the trusted store takes its file
        // lock and reads/verifies current persistent metadata after the KDF.
        let publish = move || {
            let mut state = self.state()?;
            let current = state.sources.get(&source).ok_or(CoreError::StaleEpoch)?;
            if generation != state.generation
                || current.epoch != source_epoch
                || state.recovery_retirements.contains_key(&source)
                || current.pending.is_some()
                || !current.has_snapshot
            {
                return Err(CoreError::StaleEpoch);
            }
            let retained_configuration_auth = configuration_auth.clone();
            let token = quick_unlock::configuration::publish_auth(
                &mut state,
                source,
                &configuration_auth,
                required_configuration,
                |state| {
                    if state.sessions.len() >= 64 {
                        return Err(CoreError::ResourceLimit);
                    }
                    let mut document = Some(document);
                    let mut calls = 0usize;
                    let mut inserted = None;
                    let result = {
                        let mut insert = || {
                            calls += 1;
                            if calls != 1 {
                                return Err(CoreError::Conflict);
                            }
                            let document = document.take().ok_or(CoreError::Conflict)?;
                            let handle = allocate_handle()?;
                            let token = SessionToken { handle, epoch: 1 };
                            state.sessions.insert(
                                handle,
                                Session {
                                    mutation_receipts: Default::default(),
                                    navigation_write: None,
                                    save_conflict: None,
                                    configuration_auth: retained_configuration_auth.clone(),
                                    epoch: 1,
                                    document: Some(Arc::new(Mutex::new(document))),
                                    revision: 0,
                                    #[cfg(any(
                                        test,
                                        feature = "dev-fixtures",
                                        feature = "local-write"
                                    ))]
                                    encrypted_identity,
                                    #[cfg(any(
                                        test,
                                        feature = "dev-fixtures",
                                        feature = "local-write"
                                    ))]
                                    saved_revision: 0,
                                    source: Some(source),
                                },
                            );
                            inserted = Some(token);
                            Ok(token)
                        };
                        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                            if let Some(gate) = delivery_gate {
                                gate.publish_if_current(&mut insert)
                            } else {
                                insert()
                            }
                        }))
                        .unwrap_or(Err(CoreError::Internal))
                    };
                    if calls != 1
                        || result.as_ref().is_ok_and(|token| Some(*token) != inserted)
                        || result.is_err()
                    {
                        if let Some(token) = inserted {
                            state.sessions.remove(&token.handle);
                        }
                        return Err(result.err().unwrap_or(CoreError::Conflict));
                    }
                    result
                },
            )?;
            state.changed()?;
            Ok(token)
        };
        match (required_configuration, configuration_store) {
            (None, None) => publish(),
            (Some(expected), Some(store)) => {
                let publication =
                    quick_unlock::QuickUnlockConfigurationPublication::new(self, publish);
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    store.with_exact_current(expected, &publication)
                }))
                .unwrap_or(Err(CoreError::Internal));
                publication.complete(result)
            }
            _ => Err(CoreError::InvalidArgument),
        }
    }

    fn document(&self, token: SessionToken) -> Result<SharedDocument, CoreError> {
        let state = self.state()?;
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        session.document.clone().ok_or(CoreError::Locked)
    }

    /// Metadata-only witness for commands dispatched without loading projections.
    #[cfg(feature = "local-write")]
    pub fn document_qualified_for_editing(&self, token: SessionToken) -> Result<bool, CoreError> {
        let document = self.document(token)?;
        let model = document.lock().map_err(|_| CoreError::Internal)?;
        Ok(model.supports_recovery_save())
    }
    /// Guard publication of nonsecret metadata against lock or source retirement.
    /// Metadata derived from a document snapshot can also require its revision.
    /// Callers stage bytes first. The callback may perform only the final publish.
    pub fn publish_session_metadata<T, E: From<CoreError>>(
        &self,
        token: SessionToken,
        expected_revision: Option<u64>,
        publish: impl FnOnce() -> Result<T, E>,
    ) -> Result<T, E> {
        self.publish_metadata(token, expected_revision, None, publish)
    }

    /// Register the user's new destination before a caller waits on storage.
    pub fn begin_navigation_write(&self, token: SessionToken) -> Result<NavigationWriteIntent, CoreError> {
        let mut state = self.state()?;
        let session = Self::active_session_mut(&mut state, token)?;
        let write = allocate_handle()?;
        session.navigation_write = Some(write);
        Ok(NavigationWriteIntent { token, revision: session.revision, write })
    }

    /// Consume the current intent at the atomic publication boundary.
    pub fn publish_navigation_metadata<E: From<CoreError>>(
        &self,
        intent: &NavigationWriteIntent,
        publish: impl FnOnce() -> Result<(), E>,
    ) -> Result<(), E> {
        self.publish_metadata(intent.token, Some(intent.revision), Some(intent.write), publish)
    }

    fn publish_metadata<T, E: From<CoreError>>(
        &self,
        token: SessionToken,
        expected_revision: Option<u64>,
        navigation_write: Option<u64>,
        publish: impl FnOnce() -> Result<T, E>,
    ) -> Result<T, E> {
        let mut state = self.state()?;
        let session = Self::active_session_mut(&mut state, token)?;
        if expected_revision.is_some_and(|revision| revision != session.revision) {
            return Err(CoreError::Conflict.into());
        }
        if let Some(write) = navigation_write {
            if session.navigation_write != Some(write) {
                return Err(CoreError::Conflict.into());
            }
            session.navigation_write = None;
        }
        let result = publish();
        drop(state);
        result
    }

    pub fn session_revision(&self, token: SessionToken) -> Result<u64, CoreError> {
        let state = self.state()?;
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        Ok(session.revision)
    }
    pub fn session_save_conflicted(&self, token: SessionToken) -> Result<bool, CoreError> {
        let mut state = self.state()?;
        Ok(Self::active_session_mut(&mut state, token)?
            .save_conflict
            .is_some())
    }

    pub fn record_save_conflict(&self, token: SessionToken) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let session = Self::active_session_mut(&mut state, token)?;
        if session.save_conflict.is_none() {
            session.save_conflict = Some(SaveConflict::default());
            state.changed()?;
        }
        Ok(())
    }

    pub fn begin_save_conflict_exit(&self, token: SessionToken) -> Result<Option<u64>, CoreError> {
        let mut state = self.state()?;
        let conflict = Self::active_session_mut(&mut state, token)?
            .save_conflict
            .get_or_insert_with(SaveConflict::default);
        if conflict.exit_request.is_some() {
            return Ok(None);
        }
        let request = allocate_handle()?;
        conflict.exit_request = Some(request);
        Ok(Some(request))
    }

    pub fn approve_save_conflict_exit(
        &self,
        token: SessionToken,
        request: u64,
    ) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let conflict = Self::active_session_mut(&mut state, token)?
            .save_conflict
            .as_mut()
            .filter(|conflict| conflict.exit_request == Some(request))
            .ok_or(CoreError::StaleEpoch)?;
        conflict.exit_approved = true;
        Ok(())
    }

    pub fn consume_save_conflict_exit(&self, token: SessionToken) -> Result<bool, CoreError> {
        let mut state = self.state()?;
        Ok(Self::active_session_mut(&mut state, token)?
            .save_conflict
            .as_mut()
            .is_some_and(|conflict| std::mem::take(&mut conflict.exit_approved)))
    }

    pub fn close_save_conflict_exit(&self, token: SessionToken, request: u64) {
        if let Ok(mut state) = self.state()
            && let Ok(session) = Self::active_session_mut(&mut state, token)
            && let Some(conflict) = &mut session.save_conflict
            && conflict.exit_request == Some(request)
        {
            *conflict = SaveConflict::default();
        }
    }

    fn active_session_mut(
        state: &mut HostState,
        token: SessionToken,
    ) -> Result<&mut Session, CoreError> {
        let session = state
            .sessions
            .get_mut(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        Ok(session)
    }

    pub fn reserve_mutation(
        &self,
        token: SessionToken,
    ) -> Result<Option<MutationLease<'_>>, CoreError> {
        let mut state = self.state()?;
        let receipts = &mut Self::active_session_mut(&mut state, token)?.mutation_receipts;
        if receipts.unconfirmed {
            return Ok(None);
        }
        if receipts.in_flight {
            return Err(CoreError::Conflict);
        }
        receipts.in_flight = true;
        Ok(Some(MutationLease {
            host: self,
            token,
            uncertain: true,
        }))
    }

    /// UI notifications can arrive after a later edit or save. Only the live
    /// unsaved revision can be announced, and only once for this session.
    pub fn observe_mutation(
        &self,
        token: SessionToken,
        revision: Option<u64>,
        mark_unconfirmed: bool,
    ) -> Result<MutationObservation, CoreError> {
        let mut state = self.state()?;
        let session = Self::active_session_mut(&mut state, token)?;
        session.mutation_receipts.unconfirmed |= mark_unconfirmed;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        let pending = session.revision != session.saved_revision;
        #[cfg(not(any(test, feature = "dev-fixtures", feature = "local-write")))]
        let pending = false;
        let receipts = &mut session.mutation_receipts;
        let newly_accepted = pending
            && !receipts.unconfirmed
            && revision == Some(session.revision)
            && revision != receipts.last_notified;
        if newly_accepted {
            receipts.last_notified = revision;
        }
        Ok(MutationObservation {
            blocked: receipts.unconfirmed,
            pending,
            newly_accepted,
        })
    }

    pub fn write_status(&self, token: SessionToken) -> Result<WriteStatus, CoreError> {
        self.session_write_state(token)
            .map(|snapshot| snapshot.status)
    }

    pub fn session_write_state(&self, token: SessionToken) -> Result<SessionWriteState, CoreError> {
        let document = self.document(token)?;
        // Model work never holds the host lifecycle mutex. Encoding will use
        // this same model mutex; lock/revoke must remain able to advance epochs.
        let (restrictions, writer) = {
            let model = document.lock().map_err(|_| CoreError::Internal)?;
            #[cfg(feature = "local-write")]
            let writer = model.supports_recovery_save();
            #[cfg(not(feature = "local-write"))]
            let writer = false;
            (model.format_restrictions(), writer)
        };
        let state = self.state()?;
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        Self::check_document(&state, token, &document)?;
        #[cfg(feature = "local-write")]
        let authorized = state.saves.has_write_authority(&state, token);
        #[cfg(not(feature = "local-write"))]
        let authorized = false;
        let mut reasons = if writer {
            Vec::new()
        } else {
            vec![ReadOnlyReason::WriterUnavailable]
        };
        for reason in restrictions {
            if !reasons.contains(&reason) {
                reasons.push(reason);
            }
        }
        if let Some(id) = session.source {
            let source = state.sources.get(&id).ok_or(CoreError::InvalidHandle)?;
            if !authorized {
                if source.provider.capabilities().read_only {
                    reasons.push(ReadOnlyReason::ReadOnlySource);
                }
                reasons.push(ReadOnlyReason::WritePermissionRequired);
            }
        } else {
            reasons.push(ReadOnlyReason::NoStorageSource);
        }
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        let (uncertain, needs_recovery) = state.saves.session_write_flags(token);
        #[cfg(not(any(test, feature = "dev-fixtures", feature = "local-write")))]
        let (uncertain, needs_recovery) = (false, false);
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        let dirty = session.revision != session.saved_revision || uncertain;
        #[cfg(not(any(test, feature = "dev-fixtures", feature = "local-write")))]
        let dirty = uncertain;
        let needs_recovery = needs_recovery || session.mutation_receipts.unconfirmed;
        let can_save = !session.mutation_receipts.unconfirmed
            && writer
            && authorized
            && session.source.is_some()
            && reasons.is_empty();
        Ok(SessionWriteState {
            status: WriteStatus {
                epoch: session.epoch,
                revision: session.revision,
                can_save,
                read_only_reasons: reasons,
            },
            dirty,
            needs_recovery,
        })
    }

    pub fn host_snapshot(&self) -> Result<HostStateSnapshot, CoreError> {
        let state = self.state()?;
        Ok(HostStateSnapshot {
            cursor: state.journal.cursor(),
            generation: state.generation,
            sessions: state
                .sessions
                .iter()
                .map(|(&handle, session)| SessionState {
                    handle,
                    epoch: session.epoch,
                    unlocked: session.document.is_some(),
                    source: session.source,
                })
                .collect(),
            sources: state
                .sources
                .iter()
                .map(|(&handle, source)| SourceState {
                    handle,
                    epoch: source.epoch,
                    has_snapshot: source.has_snapshot,
                    read_pending: source.pending.is_some(),
                })
                .collect(),
        })
    }

    pub fn host_events(
        &self,
        after: HostCursor,
        limit: usize,
    ) -> Result<HostEventBatch, CoreError> {
        self.state()?.journal.poll(after, limit)
    }

    pub fn status(&self, handle: u64) -> Result<SessionStatus, CoreError> {
        let state = self.state()?;
        let session = state
            .sessions
            .get(&handle)
            .ok_or(CoreError::InvalidHandle)?;
        Ok(SessionStatus {
            epoch: session.epoch,
            unlocked: session.document.is_some(),
        })
    }

    fn check_document(
        state: &HostState,
        token: SessionToken,
        document: &SharedDocument,
    ) -> Result<(), CoreError> {
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        let current = session.document.as_ref().ok_or(CoreError::Locked)?;
        if !Arc::ptr_eq(current, document) {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }

    fn query_document<T>(
        &self,
        token: SessionToken,
        query: impl FnOnce(&dyn VaultDocument, u64) -> Result<T, CoreError>,
    ) -> Result<T, CoreError> {
        let document = self.document(token)?;
        let model = document.lock().map_err(|_| CoreError::Internal)?;
        let revision = {
            let state = self.state()?;
            let session = state
                .sessions
                .get(&token.handle)
                .ok_or(CoreError::InvalidHandle)?;
            if session.epoch != token.epoch {
                return Err(CoreError::StaleEpoch);
            }
            if session.document.is_none() {
                return Err(CoreError::Locked);
            }
            Self::check_document(&state, token, &document)?;
            session.revision
        };
        let value = query(model.as_ref(), revision)?;
        drop(model);
        let state = self.state()?;
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        Self::check_document(&state, token, &document)?;
        if session.revision != revision {
            return Err(CoreError::Conflict);
        }
        Ok(value)
    }
    pub fn validate_move_targets(
        &self,
        token: SessionToken,
        expected: Option<u64>,
        targets: &[vault_domain::MoveTarget<'_>],
    ) -> Result<u64, CoreError> {
        self.query_document(token, |model, revision| {
            if expected.is_some_and(|expected| expected != revision) {
                return Err(CoreError::Conflict);
            }
            for target in targets {
                model.validate_move_target(target)?;
            }
            Ok(revision)
        })
    }

    pub fn validate_tag_edits(
        &self,
        token: SessionToken,
        expected: Option<u64>,
        edits: &[vault_domain::EntryTagEdit<'_>],
    ) -> Result<u64, CoreError> {
        self.query_document(token, |document, revision| {
            if expected.is_some_and(|expected| expected != revision) {
                return Err(CoreError::Conflict);
            }
            for edit in edits {
                document.validate_tag_edit(*edit)?;
            }
            Ok(revision)
        })
    }

    pub fn validate_entry_copy_targets(
        &self,
        token: SessionToken,
        expected: Option<u64>,
        ids: &[&str],
    ) -> Result<u64, CoreError> {
        self.query_document(token, |document, revision| {
            if expected.is_some_and(|expected| expected != revision) {
                return Err(CoreError::Conflict);
            }
            for id in ids {
                let location = document.entry_location(id)?;
                if !vault_domain::allows_entry_content_mutation(location.as_ref()) {
                    return Err(CoreError::InvalidArgument);
                }
            }
            Ok(revision)
        })
    }

    pub fn validate_group_name_edit(
        &self,
        token: SessionToken,
        expected: Option<u64>,
        target: Option<&str>,
        name: &str,
    ) -> Result<u64, CoreError> {
        self.query_document(token, |model, revision| {
            if expected.is_some_and(|expected| expected != revision) {
                return Err(CoreError::Conflict);
            }
            model.validate_group_name_edit(target, name)?;
            Ok(revision)
        })
    }

    pub fn groups(
        &self,
        token: SessionToken,
        offset: u64,
        limit: u32,
    ) -> Result<vault_domain::GroupPage, CoreError> {
        if limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            let (total, groups) = model.groups(offset, limit)?;
            Ok(vault_domain::GroupPage {
                epoch: token.epoch,
                revision,
                total,
                groups,
            })
        })
    }
    pub fn vault_settings(
        &self,
        token: SessionToken,
    ) -> Result<vault_domain::VaultSettingsSnapshot, CoreError> {
        self.query_document(token, |model, revision| {
            Ok(vault_domain::VaultSettingsSnapshot {
                epoch: token.epoch,
                revision,
                settings: model.vault_settings()?,
            })
        })
    }
    pub fn vault_name(&self, token: SessionToken) -> Result<Option<String>, CoreError> {
        self.query_document(token, |model, _| {
            let name = model.vault_name().filter(|name| !name.trim().is_empty());
            if name.is_some_and(|name| name.len() > 4096) {
                return Err(CoreError::ResourceLimit);
            }
            Ok(name.map(str::to_owned))
        })
    }
    pub fn page_in_group(
        &self,
        token: SessionToken,
        group: &str,
        offset: u64,
        limit: u32,
    ) -> Result<EntryPage, CoreError> {
        if group.len() > 256 || limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            let (total, entries) = model.page_in_group(group, offset, limit)?;
            Ok(EntryPage {
                epoch: token.epoch,
                revision,
                total,
                offset,
                entries,
            })
        })
    }
    pub fn history_page(
        &self,
        token: SessionToken,
        id: &str,
        offset: u64,
        limit: u32,
    ) -> Result<vault_domain::HistoryPage, CoreError> {
        if id.len() > 256 || limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            let (total, history) = model.history_page(id, offset, limit)?;
            let remaining = total.saturating_sub(offset);
            if history.len() as u64 != remaining.min(u64::from(limit)) {
                return Err(CoreError::Conflict);
            }
            for (position, version) in history.iter().enumerate() {
                if version.index != remaining - 1 - position as u64 {
                    return Err(CoreError::Conflict);
                }
                if version.fields > 256
                    || version
                        .modified
                        .as_ref()
                        .is_some_and(|value| value.len() > 4096)
                {
                    return Err(CoreError::ResourceLimit);
                }
            }
            Ok(vault_domain::HistoryPage {
                epoch: token.epoch,
                revision,
                total,
                offset,
                history,
            })
        })
    }
    pub fn validate_entry_content_target(
        &self,
        token: SessionToken,
        id: &str,
        expected: u64,
    ) -> Result<(), CoreError> {
        self.query_entry_content_target(token, id, expected, |_| Ok(()))
    }

    pub fn validate_attachment_removal(
        &self,
        token: SessionToken,
        expected_revision: Option<u64>,
        id: &str,
        name: &str,
    ) -> Result<u64, CoreError> {
        self.query_document(token, |document, revision| {
            if expected_revision.is_some_and(|expected| expected != revision) {
                return Err(CoreError::Conflict);
            }
            document.validate_attachment_removal(id, name)?;
            Ok(revision)
        })
    }

    pub fn validate_history_mutation_target(
        &self,
        token: SessionToken,
        id: &str,
        index: u64,
        expected: u64,
    ) -> Result<(), CoreError> {
        self.query_entry_content_target(token, id, expected, |model| {
            // Query the count without projecting historical field metadata.
            let (total, _) = model.history_page(id, u64::MAX, 1)?;
            if index >= total {
                return Err(CoreError::NotFound);
            }
            Ok(())
        })
    }

    fn query_entry_content_target<T>(
        &self,
        token: SessionToken,
        id: &str,
        expected: u64,
        query: impl FnOnce(&dyn VaultDocument) -> Result<T, CoreError>,
    ) -> Result<T, CoreError> {
        if id.is_empty() || id.len() > 256 || id.contains('\0') {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            if revision != expected {
                return Err(CoreError::Conflict);
            }
            if !vault_domain::allows_entry_content_mutation(model.entry_location(id)?.as_ref()) {
                return Err(CoreError::InvalidArgument);
            }
            query(model)
        })
    }

    pub fn history_detail(
        &self,
        token: SessionToken,
        id: &str,
        index: u64,
        expected: u64,
    ) -> Result<vault_domain::HistoryDetail, CoreError> {
        if id.len() > 256 {
            return Err(CoreError::ResourceLimit);
        }
        self.query_document(token, |model, revision| {
            if revision != expected {
                return Err(CoreError::Conflict);
            }
            let fields = model.history_fields(id, index)?;
            if fields.len() > 256 || fields.iter().any(|field| field.name.len() > 4096) {
                return Err(CoreError::ResourceLimit);
            }
            let mut names = std::collections::HashSet::with_capacity(fields.len());
            if fields.iter().any(|field| !names.insert(field.name.as_str())) {
                return Err(CoreError::Conflict);
            }
            Ok(vault_domain::HistoryDetail {
                epoch: token.epoch,
                revision,
                index,
                fields,
            })
        })
    }
    pub fn history_field(
        &self,
        token: SessionToken,
        id: &str,
        index: u64,
        expected: u64,
        field: &str,
    ) -> Result<vault_domain::FieldValue, CoreError> {
        if id.len() > 256 || field.len() > 4096 {
            return Err(CoreError::ResourceLimit);
        }
        self.query_document(token, |model, revision| {
            if revision != expected {
                return Err(CoreError::Conflict);
            }
            Ok(vault_domain::FieldValue {
                epoch: token.epoch,
                revision,
                value: model.history_value(id, index, field)?,
            })
        })
    }
    pub fn entries_by_tag(
        &self,
        token: SessionToken,
        tag: &str,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
        let page = self.page_by_tag(token, tag, offset, limit)?;
        Ok((page.total, page.entries))
    }
    pub fn tag_catalog(&self, token: SessionToken) -> Result<Vec<String>, CoreError> {
        self.query_document(token, |model, _| model.tag_catalog())
    }
    pub fn page_by_tag(
        &self,
        token: SessionToken,
        tag: &str,
        offset: u64,
        limit: u32,
    ) -> Result<EntryPage, CoreError> {
        if tag.is_empty() || tag.len() > 128 || limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            let (total, entries) = model.entries_by_tag(tag, None, offset, limit)?;
            Ok(EntryPage {
                epoch: token.epoch,
                revision,
                offset,
                total,
                entries,
            })
        })
    }
    pub fn entry_detail(
        &self,
        token: SessionToken,
        id: &str,
    ) -> Result<vault_domain::EntryDetail, CoreError> {
        if id.len() > 256 {
            return Err(CoreError::ResourceLimit);
        }
        self.query_document(token, |model, revision| {
            let tags = model.entry_tags(id)?;
            Ok(vault_domain::EntryDetail {
                epoch: token.epoch,
                revision,
                id: id.to_owned(),
                fields: model.entry_fields(id)?,
                tags,
                location: model.entry_location(id)?,
                icon: model.entry_icon(id)?,
            })
        })
    }
    pub fn field_value(
        &self,
        token: SessionToken,
        id: &str,
        field: &str,
    ) -> Result<vault_domain::FieldValue, CoreError> {
        if id.len() > 256 || field.len() > 4096 {
            return Err(CoreError::ResourceLimit);
        }
        self.query_document(token, |model, revision| {
            Ok(vault_domain::FieldValue {
                epoch: token.epoch,
                revision,
                value: model.field_value(id, field)?,
            })
        })
    }
    pub fn search(
        &self,
        token: SessionToken,
        query: &str,
        offset: u64,
        limit: u32,
    ) -> Result<EntryPage, CoreError> {
        if query.len() > 4096 || limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            let (total, entries) = model.search(query, None, offset, limit)?;
            Ok(EntryPage {
                epoch: token.epoch,
                revision,
                offset,
                total,
                entries,
            })
        })
    }
    pub fn page(
        &self,
        token: SessionToken,
        offset: u64,
        limit: u32,
    ) -> Result<EntryPage, CoreError> {
        if limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        let document = self.document(token)?;
        let model = document.lock().map_err(|_| CoreError::Internal)?;
        let revision = {
            let state = self.state()?;
            let session = state
                .sessions
                .get(&token.handle)
                .ok_or(CoreError::InvalidHandle)?;
            if session.epoch != token.epoch {
                return Err(CoreError::StaleEpoch);
            }
            if session.document.is_none() {
                return Err(CoreError::Locked);
            }
            Self::check_document(&state, token, &document)?;
            session.revision
        };
        let (total, entries) = model.page(offset, limit)?;
        drop(model);
        // A late projection must not escape after lock/close/source refresh.
        let state = self.state()?;
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        Self::check_document(&state, token, &document)?;
        if session.revision != revision {
            return Err(CoreError::Conflict);
        }
        Ok(EntryPage {
            epoch: session.epoch,
            revision,
            offset,
            total,
            entries,
        })
    }

    pub fn lock(&self, handle: u64) -> Result<SessionStatus, CoreError> {
        let mut state = self.state()?;
        let session = state
            .sessions
            .get(&handle)
            .ok_or(CoreError::InvalidHandle)?;
        let next_epoch = if session.document.is_some() {
            session
                .epoch
                .checked_add(1)
                .ok_or(CoreError::ResourceLimit)?
        } else {
            session.epoch
        };
        if let Some(id) = session.source {
            let source = state.sources.get_mut(&id).ok_or(CoreError::InvalidHandle)?;
            source.epoch = source
                .epoch
                .checked_add(1)
                .ok_or(CoreError::ResourceLimit)?;
            source.pending = None;
        }
        let session = state
            .sessions
            .get_mut(&handle)
            .ok_or(CoreError::InvalidHandle)?;
        session.epoch = next_epoch;
        session.document = None;
        session.navigation_write = None;
        let status = SessionStatus {
            epoch: session.epoch,
            unlocked: false,
        };
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        {
            state.saves.invalidate_session(handle);
            if let Some(source) = state
                .sessions
                .get(&handle)
                .and_then(|session| session.source)
            {
                let handles: Vec<_> = state
                    .sessions
                    .iter()
                    .filter(|(_, session)| session.source == Some(source))
                    .map(|(&id, _)| id)
                    .collect();
                for id in handles {
                    state.saves.invalidate_session(id);
                }
            }
        }
        state.changed()?;
        Ok(status)
    }

    /// Adopt a complete, unopened candidate and retire the previous host
    /// under the same replacement transaction. The registry serializes calls
    /// that hold two host locks.
    pub fn adopt_prepared_source(
        &self,
        source: u64,
        previous: Option<&CoreHost>,
    ) -> Result<(), CoreError> {
        let (mut candidate, previous) = self.source_adoption_states(source, previous)?;
        if let Some(mut previous) = previous {
            previous.retire();
        }
        candidate.adopted = true;
        Ok(())
    }

    /// Check adoption before an adapter releases the previous source's grants.
    /// The final adoption must validate the same conditions again.
    pub fn check_source_adoption(&self, source: u64, previous: Option<&CoreHost>) -> Result<(), CoreError> {
        self.source_adoption_states(source, previous).map(|_| ())
    }

    fn source_adoption_states<'a>(
        &'a self,
        source: u64,
        previous: Option<&'a CoreHost>,
    ) -> Result<(MutexGuard<'a, HostState>, Option<MutexGuard<'a, HostState>>), CoreError> {
        if previous.is_some_and(|host| std::ptr::eq(host, self)) {
            return Err(CoreError::InvalidArgument);
        }
        let candidate = self.state()?;
        if candidate.adopted
            || candidate.sources.len() != 1
            || !candidate.sessions.is_empty()
            || candidate.unlocks_in_flight != 0
        {
            return Err(CoreError::Conflict);
        }
        let source = candidate
            .sources
            .get(&source)
            .ok_or(CoreError::InvalidHandle)?;
        if !source.has_snapshot || source.pending.is_some() {
            return Err(CoreError::Conflict);
        }
        let previous = previous.map(CoreHost::state).transpose()?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        if let Some(previous) = &previous {
            if previous.encoders_in_flight != 0
                || previous.sessions.iter().any(|(&handle, session)| {
                    if session.document.is_none() {
                        return false;
                    }
                    let (uncertain, recovery) = previous.saves.session_write_flags(SessionToken {
                        handle,
                        epoch: session.epoch,
                    });
                    session.revision != session.saved_revision || uncertain || recovery
                })
            {
                return Err(CoreError::Conflict);
            }
        }
        Ok((candidate, previous))
    }

    /// Lock every session while retaining source handles and their bounded
    /// ciphertext cache. Native uses this for "lock" so the same selected file
    /// can be unlocked again without reopening the file panel; full close uses
    /// `lock_all`, which also removes sources.
    pub fn lock_sessions(&self) -> Result<(), CoreError> {
        let mut state = self.state()?;
        state.generation = state
            .generation
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        state.saves.invalidate_all();
        for source in state.sources.values_mut() {
            source.pending = None;
        }
        state.sessions.clear();
        state.recovery_retirements.clear();
        state.changed()?;
        Ok(())
    }

    pub fn lock_all(&self) -> Result<(), CoreError> {
        let mut state = self.state()?;
        // Clearing handles also avoids any possibility of old clients reattaching.
        state.generation = state
            .generation
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        state.saves.invalidate_all();
        state.sessions.clear();
        state.recovery_retirements.clear();
        state.sources.clear();
        state.source_bytes = 0;
        state.changed()?;
        Ok(())
    }

    /// Close exactly this token under one lifecycle lock. A delayed cleanup
    /// cannot close a locked/replaced epoch or another newly created session.
    pub fn close_token(&self, token: SessionToken) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let current = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if current.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        state
            .sessions
            .remove(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        state.saves.invalidate_session(token.handle);
        state.changed()?;
        Ok(())
    }
    pub fn close(&self, handle: u64) -> Result<(), CoreError> {
        let mut state = self.state()?;
        state
            .sessions
            .remove(&handle)
            .ok_or(CoreError::InvalidHandle)?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        state.saves.invalidate_session(handle);
        state.changed()?;
        Ok(())
    }

    pub fn shutdown(&self) {
        // Poisoned state is never reused; still release it during teardown.
        let mut state = self
            .state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        state.retire();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Barrier, atomic::AtomicUsize};

    struct Document(Arc<AtomicUsize>);
    impl Drop for Document {
        fn drop(&mut self) {
            self.0.fetch_add(1, Ordering::SeqCst);
        }
    }
    impl VaultDocument for Document {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }

        fn history_page(
            &self,
            id: &str,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<vault_domain::HistorySummary>), CoreError> {
            let indices: &[u64] = match id {
                "valid" => &[2, 1],
                "short" => &[2],
                "duplicate" => &[2, 2],
                "skipped" => &[2, 0],
                "reordered" => &[1, 2],
                _ => return Err(CoreError::NotFound),
            };
            Ok((
                3,
                indices
                    .iter()
                    .map(|&index| vault_domain::HistorySummary {
                        index,
                        modified: None,
                        fields: 1,
                        attachments: 0,
                    })
                    .collect(),
            ))
        }

        fn history_fields(&self, _: &str, _: u64) -> Result<Vec<vault_domain::EntryField>, CoreError> {
            Ok(vec![
                vault_domain::EntryField {
                    name: "Title".into(),
                    protected: false,
                    empty: false,
                },
                vault_domain::EntryField {
                    name: "Title".into(),
                    protected: false,
                    empty: true,
                },
            ])
        }
    }
    struct Codec(Arc<AtomicUsize>);
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document(self.0.clone())))
        }
    }

    #[test]
    fn history_rejects_inconsistent_version_pages_and_details_in_core() {
        let host = CoreHost::default();
        let token = host
            .unlock(&Codec(Arc::new(AtomicUsize::new(0))), b"synthetic", "synthetic")
            .unwrap();
        assert!(host.history_page(token, "valid", 0, 2).is_ok());
        for id in ["short", "duplicate", "skipped", "reordered"] {
            assert_eq!(
                host.history_page(token, id, 0, 2).err(),
                Some(CoreError::Conflict)
            );
        }
        assert_eq!(
            host.history_detail(token, "valid", 2, 0).err(),
            Some(CoreError::Conflict)
        );
    }

    #[test]
    fn revision_bound_metadata_cannot_publish_after_a_document_change() {
        let host = CoreHost::default();
        let token = host
            .unlock(&Codec(Arc::new(AtomicUsize::new(0))), b"synthetic", "synthetic")
            .unwrap();
        let observed = host.session_revision(token).unwrap();
        let navigation = host.begin_navigation_write(token).unwrap();
        host.state()
            .unwrap()
            .sessions
            .get_mut(&token.handle)
            .unwrap()
            .revision += 1;

        assert_eq!(
            host.publish_session_metadata::<(), CoreError>(token, Some(observed), || {
                panic!("a stale metadata witness reached publication")
            }),
            Err(CoreError::Conflict)
        );
        assert!(host
            .publish_session_metadata::<(), CoreError>(token, Some(observed + 1), || Ok(()))
            .is_ok());
        assert_eq!(
            host.publish_navigation_metadata::<CoreError>(&navigation, || {
                panic!("a navigation intent cannot move to the new revision")
            }),
            Err(CoreError::Conflict)
        );
        let current = host.begin_navigation_write(token).unwrap();
        assert!(host.publish_navigation_metadata::<CoreError>(&current, || Ok(())).is_ok());
        assert_eq!(
            host.publish_navigation_metadata::<CoreError>(&current, || {
                panic!("a consumed navigation intent reached publication")
            }),
            Err(CoreError::Conflict)
        );
    }

    struct BlockingQueryCodec {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
        status: bool,
    }
    struct BlockingQueryDocument {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
        status: bool,
    }
    impl VaultCodec for BlockingQueryCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(BlockingQueryDocument {
                entered: self.entered.clone(),
                resume: self.resume.clone(),
                status: self.status,
            }))
        }
    }
    impl VaultDocument for BlockingQueryDocument {
        fn format_restrictions(&self) -> Vec<ReadOnlyReason> {
            if self.status {
                self.entered.wait();
                self.resume.wait();
            }
            vec![]
        }
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.entered.wait();
            self.resume.wait();
            Ok((0, vec![]))
        }
    }
    #[test]
    fn model_queries_do_not_block_lock_or_deliver_late_results() {
        use std::{sync::mpsc, time::Duration};
        for status in [false, true] {
            let entered = Arc::new(Barrier::new(2));
            let resume = Arc::new(Barrier::new(2));
            let host = Arc::new(CoreHost::default());
            let token = host
                .unlock(
                    &BlockingQueryCodec {
                        entered: entered.clone(),
                        resume: resume.clone(),
                        status,
                    },
                    b"synthetic",
                    "synthetic",
                )
                .unwrap();
            let querying = host.clone();
            let worker = std::thread::spawn(move || {
                if status {
                    querying.write_status(token).err()
                } else {
                    querying.page(token, 0, 1).err()
                }
            });
            entered.wait();
            let locking = host.clone();
            let (sender, receiver) = mpsc::channel();
            let lock_worker = std::thread::spawn(move || {
                let _ = sender.send(locking.lock(token.handle));
            });
            let locked = receiver.recv_timeout(Duration::from_secs(2));
            // Always release the model worker before asserting, so regressions
            // fail in bounded time instead of hanging the entire test process.
            resume.wait();
            lock_worker.join().unwrap();
            assert!(locked.is_ok());
            assert!(!locked.unwrap().unwrap().unlocked);
            assert_eq!(worker.join().unwrap(), Some(CoreError::StaleEpoch));
        }
    }

    #[test]
    fn uncertain_provider_completion_blocks_the_session_without_a_ui_callback() {
        let host = CoreHost::default();
        let codec = Codec(Arc::new(AtomicUsize::new(0)));
        let token = host.unlock(&codec, &[], "").unwrap();
        let operation = host.reserve_mutation(token).unwrap().unwrap();
        assert!(matches!(
            host.reserve_mutation(token),
            Err(CoreError::Conflict)
        ));
        operation.finish(true);
        assert!(host.reserve_mutation(token).unwrap().is_none());
        assert!(host.session_write_state(token).unwrap().needs_recovery);
        let fresh = host.unlock(&codec, &[], "").unwrap();
        let operation = host.reserve_mutation(fresh).unwrap().unwrap();
        host.lock(fresh.handle).unwrap();
        operation.finish(true);
        let next = host.unlock(&codec, &[], "").unwrap();
        host.reserve_mutation(next).unwrap().unwrap().finish(false);
        assert!(!host.session_write_state(next).unwrap().needs_recovery);
    }

    #[test]
    fn locking_revokes_a_pending_source_repair() {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.lock_sessions().unwrap();

        assert_eq!(
            host.publish_source_repair(read, || panic!("revoked rename must not execute")),
            Err::<(), _>(CoreError::StaleEpoch),
        );
        let fresh_read = host.source_read_begin(source).unwrap();
        assert_eq!(host.publish_source_repair(fresh_read, || true), Ok(true));
    }

    #[test]
    fn lock_revokes_epoch_and_drops_document() {
        let drops = Arc::new(AtomicUsize::new(0));
        let host = CoreHost::default();
        let token = host.unlock(&Codec(drops.clone()), &[], "").unwrap();
        assert!(host.page(token, 0, 1).is_ok());
        let locked = host.lock(token.handle).unwrap();
        assert_eq!(drops.load(Ordering::SeqCst), 1);
        assert_eq!(host.page(token, 0, 1).err(), Some(CoreError::StaleEpoch));
        assert_eq!(
            host.page(
                SessionToken {
                    epoch: locked.epoch,
                    ..token
                },
                0,
                1
            )
            .err(),
            Some(CoreError::Locked)
        );
        assert_eq!(host.lock(token.handle).unwrap(), locked);
        host.close(token.handle).unwrap();
        assert_eq!(host.close(token.handle), Err(CoreError::InvalidHandle));
        let next = host.unlock(&Codec(drops), &[], "").unwrap();
        assert_ne!(next.handle, token.handle);
    }

    struct PausedCodec {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
        drops: Arc<AtomicUsize>,
    }
    impl VaultCodec for PausedCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.entered.wait();
            self.resume.wait();
            Ok(Box::new(Document(self.drops.clone())))
        }
        fn unlock_with_credentials(
            &self,
            encrypted: &[u8],
            credentials: UnlockCredentials<'_>,
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.unlock(encrypted, credentials.password.unwrap_or(""))
        }
    }

    fn pending_unlock_after_revoke(shutdown: bool, with_keyfile: bool) {
        let host = Arc::new(CoreHost::default());
        let entered = Arc::new(Barrier::new(2));
        let resume = Arc::new(Barrier::new(2));
        let drops = Arc::new(AtomicUsize::new(0));
        let codec = PausedCodec {
            entered: entered.clone(),
            resume: resume.clone(),
            drops: drops.clone(),
        };
        let worker_host = host.clone();
        let worker = std::thread::spawn(move || {
            if with_keyfile {
                worker_host.unlock_with_credentials(
                    &codec,
                    &[],
                    UnlockCredentials {
                        password: None,
                        keyfile: Some(b"synthetic-keyfile"),
                    },
                )
            } else {
                worker_host.unlock(&codec, &[], "")
            }
        });
        entered.wait();
        if shutdown {
            host.shutdown();
        } else {
            host.lock_all().unwrap();
        }
        resume.wait();
        assert_eq!(
            worker.join().unwrap(),
            Err(if shutdown {
                CoreError::InvalidHandle
            } else {
                CoreError::StaleEpoch
            })
        );
        assert_eq!(drops.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn lock_all_revokes_in_flight_unlock() {
        pending_unlock_after_revoke(false, false);
    }
    #[test]
    fn shutdown_revokes_in_flight_unlock() {
        pending_unlock_after_revoke(true, false);
    }

    #[test]
    fn keyfile_unlock_is_revoked_by_lock_all_and_shutdown() {
        pending_unlock_after_revoke(false, true);
        pending_unlock_after_revoke(true, true);
    }

    #[test]
    fn foreign_host_handles_and_invalid_pages_are_rejected() {
        let codec = Codec(Arc::new(AtomicUsize::new(0)));
        let host = CoreHost::default();
        let other = CoreHost::default();
        let token = host.unlock(&codec, &[], "").unwrap();
        assert_eq!(other.status(token.handle), Err(CoreError::InvalidHandle));
        assert_eq!(
            host.page(token, 0, MAX_PAGE_SIZE + 1).err(),
            Some(CoreError::InvalidArgument)
        );
    }

    #[test]
    fn repeated_sessions_release_documents_and_capacity_rejections_do_not_leak() {
        let drops = Arc::new(AtomicUsize::new(0));
        let codec = Codec(drops.clone());
        let host = CoreHost::default();
        let mut previous = None;
        for _ in 0..1_000 {
            let token = host.unlock(&codec, &[], "").unwrap();
            if let Some(handle) = previous {
                assert_eq!(host.status(handle), Err(CoreError::InvalidHandle));
                assert_ne!(handle, token.handle);
            }
            host.close(token.handle).unwrap();
            previous = Some(token.handle);
        }
        assert_eq!(drops.load(Ordering::SeqCst), 1_000);
        for _ in 0..64 {
            host.unlock(&codec, &[], "").unwrap();
        }
        assert_eq!(host.unlock(&codec, &[], ""), Err(CoreError::ResourceLimit));
        // Capacity admission now refuses before allocating the extra model.
        assert_eq!(drops.load(Ordering::SeqCst), 1_000);
        host.lock_all().unwrap();
        assert_eq!(drops.load(Ordering::SeqCst), 1_064);
    }
    fn credentials() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("synthetic"),
            keyfile: None,
        }
    }
    fn populated_source(host: &CoreHost) -> u64 {
        let id = host.source_create().unwrap();
        let ticket = host.source_read_begin(id).unwrap();
        host.source_read_publish(ticket, b"encrypted-fixture")
            .unwrap();
        id
    }

    #[test]
    fn source_tickets_refresh_and_host_isolation() {
        let host = CoreHost::default();
        let other = CoreHost::default();
        let codec = Codec(Arc::new(AtomicUsize::new(0)));
        let id = host.source_create().unwrap();
        assert_eq!(other.source_read_begin(id), Err(CoreError::InvalidHandle));
        assert_eq!(
            host.unlock_source(&codec, id, credentials()),
            Err(CoreError::NotFound)
        );
        let old = host.source_read_begin(id).unwrap();
        let current = host.source_read_begin(id).unwrap();
        assert_eq!(
            host.source_read_publish(old, &[]),
            Err(CoreError::StaleEpoch)
        );
        assert_eq!(host.source_read_cancel(old), Err(CoreError::StaleEpoch));
        assert_eq!(
            host.unlock_source(&codec, id, credentials()),
            Err(CoreError::Conflict)
        );
        let version = host.source_read_publish(current, b"fixture").unwrap();
        assert_eq!(
            host.source_read_publish(current, &[]),
            Err(CoreError::StaleEpoch)
        );
        let session = host.unlock_source(&codec, id, credentials()).unwrap();
        let refresh = host.source_read_begin(id).unwrap();
        let next = host.source_read_publish(refresh, b"fixture").unwrap();
        assert_ne!(version, next);
        assert_eq!(
            host.page(session, 0, 1).err(),
            Some(CoreError::InvalidHandle)
        );
        let session = host.unlock_source(&codec, id, credentials()).unwrap();
        host.source_revoke(id).unwrap();
        assert_eq!(host.status(session.handle), Err(CoreError::InvalidHandle));
        assert_eq!(host.source_read_begin(id), Err(CoreError::InvalidHandle));
        assert_eq!(host.state().unwrap().source_bytes, 0);
    }

    #[test]
    fn source_inflight_unlock_and_read_publication_are_revoked() {
        for action in 0..5 {
            let host = Arc::new(CoreHost::default());
            let id = populated_source(&host);
            let drops = Arc::new(AtomicUsize::new(0));
            let session = host
                .unlock_source(&Codec(drops.clone()), id, credentials())
                .unwrap();
            let entered = Arc::new(Barrier::new(2));
            let resume = Arc::new(Barrier::new(2));
            let codec = PausedCodec {
                entered: entered.clone(),
                resume: resume.clone(),
                drops: drops.clone(),
            };
            let worker_host = host.clone();
            let worker =
                std::thread::spawn(move || worker_host.unlock_source(&codec, id, credentials()));
            entered.wait();
            let ticket = host.source_read_begin(id).unwrap();
            match action {
                0 => {
                    host.source_revoke(id).unwrap();
                }
                1 => {
                    host.lock_all().unwrap();
                }
                2 => host.shutdown(),
                3 => {
                    host.lock(session.handle).unwrap();
                }
                _ => {
                    host.source_read_publish(ticket, b"replacement").unwrap();
                }
            }
            let before_late_result = host.host_snapshot();
            resume.wait();
            assert_eq!(
                worker.join().unwrap(),
                Err(if action == 2 {
                    CoreError::InvalidHandle
                } else {
                    CoreError::StaleEpoch
                })
            );
            assert_eq!(
                host.source_read_publish(ticket, &[]),
                Err(if action == 2 {
                    CoreError::InvalidHandle
                } else {
                    CoreError::StaleEpoch
                })
            );
            assert_eq!(host.host_snapshot(), before_late_result);
            assert_eq!(drops.load(Ordering::SeqCst), 2);
        }
    }

    #[test]
    fn lock_sessions_keeps_the_source_for_a_same_file_unlock() {
        let host = CoreHost::default();
        let codec = Codec(Arc::new(AtomicUsize::new(0)));
        let id = populated_source(&host);
        let first = host.unlock_source(&codec, id, credentials()).unwrap();
        host.lock_sessions().unwrap();
        assert_eq!(host.status(first.handle), Err(CoreError::InvalidHandle));
        assert_eq!(
            host.unlock_source(&codec, id, credentials())
                .and_then(|token| host.page(token, 0, 1))
                .map(|page| page.total),
            Ok(0)
        );
        host.lock_all().unwrap();
        assert_eq!(
            host.unlock_source(&codec, id, credentials()),
            Err(CoreError::InvalidHandle)
        );
    }

    #[test]
    fn source_admission_and_aggregate_cache_budget() {
        let host = CoreHost::default();
        let ids: Vec<_> = (0..64).map(|_| host.source_create().unwrap()).collect();
        assert_eq!(host.source_create(), Err(CoreError::ResourceLimit));
        let tickets: Vec<_> = ids[..4]
            .iter()
            .map(|id| host.source_read_begin(*id).unwrap())
            .collect();
        assert_eq!(
            host.source_read_begin(ids[4]),
            Err(CoreError::ResourceLimit)
        );
        let payload = vec![0; MAX_SNAPSHOT_BYTES];
        host.source_read_publish(tickets[0], &payload).unwrap();
        host.source_read_publish(tickets[1], &payload).unwrap();
        assert_eq!(
            host.source_read_publish(tickets[2], b"x"),
            Err(CoreError::ResourceLimit)
        );
        host.source_revoke(ids[0]).unwrap();
        host.source_read_publish(tickets[2], b"x").unwrap();
        host.source_read_cancel(tickets[3]).unwrap();
        assert_eq!(
            host.source_read_publish(tickets[3], &[]),
            Err(CoreError::StaleEpoch)
        );
        host.lock_all().unwrap();
        assert_eq!(host.state().unwrap().source_bytes, 0);
    }
    #[test]
    fn lifecycle_snapshot_and_invalidation_cover_every_mutation() {
        let host = CoreHost::default();
        let initial = host.host_snapshot().unwrap();
        assert!(initial.sessions.is_empty() && initial.sources.is_empty());
        assert!(
            host.host_events(HostCursor::default(), 1)
                .unwrap()
                .resync_required
        );
        assert_eq!(host.source_revoke(0), Err(CoreError::InvalidHandle));
        assert_eq!(host.host_snapshot().unwrap().cursor, initial.cursor);
        let id = host.source_create().unwrap();
        let ticket = host.source_read_begin(id).unwrap();
        assert!(host.host_snapshot().unwrap().sources[0].read_pending);
        host.source_read_cancel(ticket).unwrap();
        let ticket = host.source_read_begin(id).unwrap();
        host.source_read_publish(ticket, &[]).unwrap();
        let state = host.host_snapshot().unwrap();
        assert!(state.sources[0].has_snapshot && !state.sources[0].read_pending);
        let token = host
            .unlock_source(&Codec(Arc::new(AtomicUsize::new(0))), id, credentials())
            .unwrap();
        let snapshot = host.host_snapshot().unwrap();
        assert_eq!(
            snapshot.sessions,
            vec![SessionState {
                handle: token.handle,
                epoch: token.epoch,
                unlocked: true,
                source: Some(id)
            }]
        );
        host.page(token, 0, 1).unwrap();
        assert_eq!(host.host_snapshot().unwrap(), snapshot);
        host.lock(token.handle).unwrap();
        let locked = host.host_snapshot().unwrap();
        assert!(!locked.sessions[0].unlocked && locked.sessions[0].epoch > token.epoch);
        host.close(token.handle).unwrap();
        host.source_revoke(id).unwrap();
        host.lock_all().unwrap();
        let batch = host.host_events(initial.cursor, 64).unwrap();
        assert_eq!(batch.events.len(), 10);
        assert_eq!(batch.cursor, batch.watermark);
        assert!(!batch.resync_required);
        let recovered = host.host_snapshot().unwrap();
        assert!(recovered.sessions.is_empty() && recovered.sources.is_empty());
        assert_eq!(recovered.generation, initial.generation + 1);
        assert_eq!(recovered.cursor, batch.cursor);
        host.shutdown();
        assert_eq!(host.host_snapshot(), Err(CoreError::InvalidHandle));
        assert_eq!(
            host.host_events(batch.cursor, 1),
            Err(CoreError::InvalidHandle)
        );
    }

    #[test]
    fn bounded_events_recover_independent_slow_consumers_and_reject_foreign_cursors() {
        let host = CoreHost::default();
        let initial = host.host_snapshot().unwrap().cursor;
        let mut fast = initial;
        for _ in 0..events::EVENT_RETENTION + 32 {
            let source = host.source_create().unwrap();
            host.source_revoke(source).unwrap();
            let batch = host.host_events(fast, 1).unwrap();
            assert!(!batch.resync_required);
            assert_eq!(batch.events.len(), 1);
            assert!(batch.cursor.sequence < batch.watermark.sequence);
            let tail = host.host_events(batch.cursor, 1).unwrap();
            assert_eq!(tail.cursor, tail.watermark);
            fast = tail.cursor;
        }
        assert_eq!(
            host.state().unwrap().journal.retained_count(),
            events::EVENT_RETENTION
        );
        let slow = host.host_events(initial, 64).unwrap();
        assert!(slow.resync_required && slow.events.is_empty());
        assert_eq!(host.host_snapshot().unwrap().cursor, slow.watermark);
        let empty = host.host_events(fast, 1).unwrap();
        assert!(empty.events.is_empty() && !empty.resync_required);
        assert_eq!(
            host.host_events(initial, 0),
            Err(CoreError::InvalidArgument)
        );
        assert_eq!(
            host.host_events(initial, events::MAX_EVENT_BATCH + 1),
            Err(CoreError::InvalidArgument)
        );
        let other = CoreHost::default();
        assert_eq!(other.host_events(fast, 1), Err(CoreError::InvalidHandle));
        assert_eq!(
            host.host_events(
                HostCursor {
                    sequence: u64::MAX,
                    ..fast
                },
                1
            ),
            Err(CoreError::InvalidArgument)
        );
    }

    #[test]
    fn concurrent_snapshot_metadata_is_atomic_and_consumer_does_not_block_writer() {
        let host = Arc::new(CoreHost::default());
        let baseline = host.host_snapshot().unwrap().cursor;
        let writer_host = host.clone();
        let writer = std::thread::spawn(move || {
            let codec = Codec(Arc::new(AtomicUsize::new(0)));
            for _ in 0..500 {
                let source = populated_source(&writer_host);
                let session = writer_host
                    .unlock_source(&codec, source, credentials())
                    .unwrap();
                writer_host.lock(session.handle).unwrap();
                writer_host.source_revoke(source).unwrap();
            }
        });
        for _ in 0..500 {
            let snapshot = host.host_snapshot().unwrap();
            assert!(snapshot.sessions.len() <= 1 && snapshot.sources.len() <= 1);
            for session in snapshot.sessions {
                assert!(
                    snapshot
                        .sources
                        .iter()
                        .any(|s| Some(s.handle) == session.source && s.has_snapshot)
                );
            }
        }
        writer.join().unwrap();
        assert!(host.host_events(baseline, 64).unwrap().resync_required);
    }
    #[test]
    fn write_status_distinguishes_format_storage_and_permission_and_obeys_epochs() {
        let host = CoreHost::default();
        let other = CoreHost::default();
        let codec = Codec(Arc::new(AtomicUsize::new(0)));
        let direct = host.unlock(&codec, &[], "").unwrap();
        let baseline = host.host_snapshot().unwrap();
        let status = host.write_status(direct).unwrap();
        assert!(!status.can_save);
        assert_eq!(
            status.read_only_reasons,
            vec![
                ReadOnlyReason::WriterUnavailable,
                ReadOnlyReason::FormatNotFullyValidated,
                ReadOnlyReason::NoStorageSource
            ]
        );
        assert_eq!(host.host_snapshot().unwrap(), baseline);
        assert_eq!(other.write_status(direct), Err(CoreError::InvalidHandle));
        let id = populated_source(&host);
        let token = host.unlock_source(&codec, id, credentials()).unwrap();
        let status = host.write_status(token).unwrap();
        assert_eq!(
            status.read_only_reasons,
            vec![
                ReadOnlyReason::WriterUnavailable,
                ReadOnlyReason::FormatNotFullyValidated,
                ReadOnlyReason::ReadOnlySource,
                ReadOnlyReason::WritePermissionRequired
            ]
        );
        let locked = host.lock(token.handle).unwrap();
        assert_eq!(host.write_status(token), Err(CoreError::StaleEpoch));
        assert_eq!(
            host.write_status(SessionToken {
                epoch: locked.epoch,
                ..token
            }),
            Err(CoreError::Locked)
        );
        host.source_revoke(id).unwrap();
        assert_eq!(host.write_status(token), Err(CoreError::InvalidHandle));
        host.shutdown();
        assert_eq!(host.write_status(direct), Err(CoreError::InvalidHandle));
    }
    #[test]
    fn query_waiting_on_replaced_model_cannot_label_old_data_with_new_revision() {
        use std::time::{Duration, Instant};
        for query in 0..3 {
            let host = Arc::new(CoreHost::default());
            let drops = Arc::new(AtomicUsize::new(0));
            let token = host
                .unlock(&Codec(drops.clone()), b"synthetic", "synthetic")
                .unwrap();
            let original = host.document(token).unwrap();
            let held = original.lock().unwrap();
            let reading = host.clone();
            let worker = std::thread::spawn(move || match query {
                0 => reading.page(token, 0, 1).map(|_| ()),
                1 => reading.field_value(token, "entry", "Title").map(|_| ()),
                _ => reading.write_status(token).map(|_| ()),
            });
            // Confirm the specific reader has borrowed the old Arc and is now
            // waiting behind its mutex before publishing a replacement model.
            let deadline = Instant::now() + Duration::from_secs(5);
            while Arc::strong_count(&original) < 3 && Instant::now() < deadline {
                std::thread::yield_now();
            }
            let borrowed = Arc::strong_count(&original) >= 3;
            {
                let mut state = host.state().unwrap();
                let session = state.sessions.get_mut(&token.handle).unwrap();
                session.document = Some(Arc::new(Mutex::new(Box::new(Document(drops.clone())))));
                session.revision += 1;
            }
            drop(held);
            assert!(borrowed);
            assert!(matches!(worker.join().unwrap(), Err(CoreError::Conflict)));
            assert!(host.page(token, 0, 1).is_ok());
        }
    }
}
