//! Transport-independent errors and deliberately limited UI projections.
#![forbid(unsafe_code)]

pub mod group_edit;
pub mod input_policy;
pub mod structural_undo;
pub mod totp;

/// Maximum UTF-8 bytes in an interactive field-value response. Stored fields
/// may be larger; readers reject oversized values without truncating them.
pub const MAX_INTERACTIVE_FIELD_BYTES: usize = 8192;

use serde::Serialize;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CoreError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    AuthenticationFailed,
    InvalidDatabase,
    InvalidKeyFile,
    UnsupportedFormat,
    Conflict,
    NotFound,
    ResourceLimit,
    Internal,
}

impl std::fmt::Display for CoreError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        // Never include library errors, file paths, or credential material.
        write!(formatter, "{self:?}")
    }
}

impl std::error::Error for CoreError {}

pub const MAX_PAGE_SIZE: u32 = 100;

/// Passwords, notes, OTP seeds, URLs, custom fields and attachments are excluded.
/// Even titles/usernames are sensitive metadata: do not persist or log these DTOs.
#[derive(Clone, PartialEq, Eq, Serialize)]
pub struct EntrySummary {
    pub id: String,
    pub title: Option<String>,
    pub username: Option<String>,
    pub icon_index: Option<u32>,
    pub entry_type: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub recycle_origin: Option<RecycleOrigin>,
}

#[derive(Clone, Serialize)]
pub struct EntryPage {
    pub epoch: u64,
    pub revision: u64,
    pub offset: u64,
    pub total: u64,
    pub entries: Vec<EntrySummary>,
}

/// Process-local cursor; consumers must bind it to exactly one host stream.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct HostCursor {
    pub stream: u64,
    pub sequence: u64,
}

/// Invalidation hint only. Recover authoritative state with HostStateSnapshot.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct HostEvent {
    pub sequence: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct HostEventBatch {
    pub cursor: HostCursor,
    pub watermark: HostCursor,
    pub resync_required: bool,
    pub events: Vec<HostEvent>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SessionState {
    pub handle: u64,
    pub epoch: u64,
    pub unlocked: bool,
    pub source: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SourceState {
    pub handle: u64,
    pub epoch: u64,
    pub has_snapshot: bool,
    pub read_pending: bool,
}

/// Lifecycle metadata only: no entries, paths, bookmarks, credentials or fields.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct HostStateSnapshot {
    pub cursor: HostCursor,
    pub generation: u64,
    pub sessions: Vec<SessionState>,
    pub sources: Vec<SourceState>,
}

/// Stable, non-sensitive reasons. Never includes XML names, dictionary keys or paths.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ReadOnlyReason {
    WriterUnavailable,
    FormatNotFullyValidated,
    UnmodeledData,
    AmbiguousKeys,
    UnresolvedReferences,
    NoStorageSource,
    ReadOnlySource,
    WritePermissionRequired,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct WriteStatus {
    pub epoch: u64,
    pub revision: u64,
    pub can_save: bool,
    pub read_only_reasons: Vec<ReadOnlyReason>,
}

/// Selected-entry field metadata only. Values require a separate explicit read.
#[derive(Serialize)]
pub struct EntryField {
    pub name: String,
    pub protected: bool,
    /// Whether the stored value is empty; the value itself stays in the model.
    pub empty: bool,
}
#[derive(Serialize)]
pub struct EntryDetail {
    pub epoch: u64,
    pub revision: u64,
    pub id: String,
    pub fields: Vec<EntryField>,
    pub tags: Vec<String>,
    pub location: Option<EntryLocation>,
    /// Selected entry icon only. Custom PNG data is bounded by the adapter.
    pub icon: Option<EntryIcon>,
}
#[derive(Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum EntryIcon {
    BuiltIn { index: u32 },
    CustomPng { base64: String },
}
#[derive(Serialize)]
pub struct EntryLocation {
    pub group: String,
    /// Direct parent group name for a selected entry, even when group pages are incomplete.
    pub name: String,
    pub recycled: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub recycle_origin: Option<RecycleOrigin>,
}

pub fn allows_entry_content_mutation(location: Option<&EntryLocation>) -> bool {
    !location.is_some_and(|location| location.recycled)
}

#[derive(Clone, PartialEq, Eq, Serialize)]
pub struct RecycleOrigin {
    pub path: Option<String>,
    pub available: bool,
}
/// Sensitive caller-owned value: never Debug/log/cache. Best-effort Rust clearing
/// does not erase serialized transport or caller copies.
#[derive(Serialize)]
pub struct FieldValue {
    pub epoch: u64,
    pub revision: u64,
    pub value: String,
}
impl Drop for FieldValue {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        self.value.zeroize();
    }
}

/// Explicit field replacement. None protection preserves an existing field's
/// setting or database defaults for new fields; Password is always protected. Never log or persist these commands.
pub struct FieldEdit {
    pub name: String,
    pub value: String,
    pub protected: Option<bool>,
    /// Remove an existing custom field in the same staged entry edit.
    pub remove: bool,
}

#[derive(Clone, Copy)]
pub struct FieldEditTarget<'a> {
    pub name: &'a str,
    pub remove: bool,
}

pub struct EntryWorkspaceTarget<'a> {
    pub id: Option<&'a str>,
    pub group: Option<&'a str>,
    pub attachment_removals: &'a [&'a str],
    pub attachment_additions: &'a [String],
    pub fields: &'a [FieldEditTarget<'a>],
}

pub enum EntryWorkspaceTargetCheck {
    Valid,
    AttachmentNameConflict,
}
impl Drop for FieldEdit {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        self.value.zeroize();
    }
}

/// Borrowed new attachment content. Never persist or log command inputs.
#[derive(Clone, Copy)]
pub struct NewAttachment<'a> {
    pub name: &'a str,
    pub data: &'a [u8],
}

/// One borrowed entry draft; no transport or KDBX-library types.
#[derive(Clone, Copy)]
pub struct EntryEdit<'a> {
    pub id: &'a str,
    pub fields: &'a [FieldEdit],
    pub group: Option<&'a str>,
    pub tags: Option<&'a [String]>,
    pub remove_attachments: &'a [&'a str],
    pub add_attachments: &'a [NewAttachment<'a>],
}

/// Authenticated database metadata. No platform or third-party codec types.
/// Missing history settings are preserved, not replaced with new-vault defaults.
#[derive(Clone, PartialEq, Eq, Serialize)]
pub struct VaultSettings {
    pub name: Option<String>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_bin_enabled: Option<bool>,
    pub recycle_bin_group: Option<String>,
}

#[derive(Clone, Serialize)]
pub struct VaultSettingsSnapshot {
    pub epoch: u64,
    pub revision: u64,
    pub settings: VaultSettings,
}

/// None means leave unchanged; -1 explicitly requests an unlimited history limit.
#[derive(Clone, Copy, Default)]
pub struct VaultMetadataEdit<'a> {
    pub name: Option<&'a str>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    /// Changes only the native policy flag; never deletes or creates a group.
    pub recycle_bin_enabled: Option<bool>,
    pub confirm_history_pruning: bool,
}

impl VaultMetadataEdit<'_> {
    pub fn changes_history_limits(&self) -> bool {
        self.history_max_items.is_some() || self.history_max_size.is_some()
    }

    pub fn validate(&self) -> Result<(), CoreError> {
        if self.name.is_none()
            && !self.changes_history_limits()
            && self.recycle_bin_enabled.is_none()
            || self
                .name
                .is_some_and(|name| input_policy::vault_name(name) != input_policy::Check::Valid)
            || self.changes_history_limits() && !self.confirm_history_pruning
        {
            return Err(CoreError::InvalidArgument);
        }
        for value in [self.history_max_items, self.history_max_size]
            .into_iter()
            .flatten()
        {
            input_policy::validate_history_limit(value)?;
        }
        Ok(())
    }
}

pub const MAX_BATCH_MUTATIONS: usize = 100;

pub struct MoveTarget<'a> {
    pub id: &'a str,
    pub destination: &'a str,
    pub group: bool,
}

/// Facts about a move from either a document or its same-revision projection.
pub enum MoveSource<T> {
    Entry { parent: Option<T> },
    Group { parent: Option<T> },
}

pub fn validate_move<T: Eq>(
    source: MoveSource<T>,
    destination: T,
    source_recycled: bool,
    destination_recycled: bool,
    destination_ancestry_blocked: bool,
) -> Result<(), CoreError> {
    let parent = match source {
        MoveSource::Group { parent: None } => return Err(CoreError::InvalidArgument),
        MoveSource::Entry { parent } | MoveSource::Group { parent } => parent,
    };
    if parent.as_ref() == Some(&destination) || destination_ancestry_blocked {
        return Err(CoreError::InvalidArgument);
    }
    validate_move_recycle_boundary(source_recycled, destination_recycled)
}

pub fn validate_move_recycle_boundary(
    source_recycled: bool,
    destination_recycled: bool,
) -> Result<(), CoreError> {
    if source_recycled || destination_recycled {
        return Err(CoreError::InvalidArgument);
    }
    Ok(())
}

pub enum RecycleRestoreRoute {
    Original,
    ChooseDestination,
    Explicit,
}

pub fn recycle_restore_route(
    original_available: bool,
    explicit_destination: bool,
) -> Result<RecycleRestoreRoute, CoreError> {
    use RecycleRestoreRoute::*;
    match (original_available, explicit_destination) {
        (true, false) => Ok(Original),
        (false, false) => Ok(ChooseDestination),
        (false, true) => Ok(Explicit),
        (true, true) => Err(CoreError::Conflict),
    }
}

#[derive(Clone, Copy)]
pub struct RecycleRemoval<'a> {
    pub id: &'a str,
    pub group: bool,
    pub permanent: bool,
}

#[derive(Clone, Copy)]
pub struct RecycleRestore<'a> {
    pub id: &'a str,
    pub group: bool,
    pub destination: Option<&'a str>,
}

#[derive(Clone, Copy)]
pub struct EntryTagEdit<'a> {
    pub id: &'a str,
    pub tags: &'a [String],
    pub add: bool,
}

/// User-requested recoverable changes. Borrowed inputs, never log commands.
#[derive(Clone, Copy)]
pub enum VaultMutation<'a> {
    EditMetadata {
        edit: VaultMetadataEdit<'a>,
        revision: u64,
    },
    RemoveField {
        id: &'a str,
        name: &'a str,
        revision: u64,
    },
    AddAttachment {
        id: &'a str,
        name: &'a str,
        data: &'a [u8],
        revision: u64,
    },
    RemoveAttachment {
        id: &'a str,
        name: &'a str,
        revision: u64,
    },
    RestoreHistory {
        id: &'a str,
        index: u64,
        revision: u64,
    },
    /// Permanently remove one original KDBX history index without snapshotting
    /// the current entry. Admission is bound to this exact model revision.
    DeleteHistory {
        id: &'a str,
        index: u64,
        revision: u64,
    },
    TrashEntry {
        id: &'a str,
    },
    TrashGroup {
        id: &'a str,
    },
    RestoreEntry {
        id: &'a str,
        destination: Option<&'a str>,
    },
    RestoreGroup {
        id: &'a str,
        destination: Option<&'a str>,
    },
    DeleteEntry {
        id: &'a str,
    },
    DeleteGroup {
        id: &'a str,
    },
    EmptyRecycleBin,
    MoveEntry {
        id: &'a str,
        group: &'a str,
    },
    /// Create a new entry with the current content of an existing live entry.
    /// The new entry receives a fresh identity and no inherited history.
    CopyEntry {
        id: &'a str,
    },
    MoveGroup {
        id: &'a str,
        parent: &'a str,
    },
    CreateGroup {
        parent: Option<&'a str>,
        name: &'a str,
    },
    RenameGroup {
        id: &'a str,
        name: &'a str,
    },
    CreateEntry {
        group: Option<&'a str>,
        fields: &'a [FieldEdit],
        tags: &'a [String],
        attachments: &'a [NewAttachment<'a>],
    },
    /// Add tags to an existing entry, preserving existing tags.
    AddTags {
        id: &'a str,
        tags: &'a [String],
    },
    /// Remove only named direct entry tags, preserving every other tag.
    RemoveTags {
        id: &'a str,
        tags: &'a [String],
    },
    /// Recycle/move/tag operations applied to one cloned document and published once.
    /// Only existing entries/groups; nesting is rejected.
    Batch {
        operations: &'a [VaultMutation<'a>],
    },
}

pub fn validate_batch_size(size: usize) -> Result<(), CoreError> {
    if (1..=MAX_BATCH_MUTATIONS).contains(&size) {
        Ok(())
    } else {
        Err(CoreError::InvalidArgument)
    }
}

/// The model supplies the canonical identity for its format. Bridge adapters
/// can reject exact duplicates before opening a document.
pub fn batch_targets_by<'a, I: Ord>(
    operations: &[VaultMutation<'a>],
    identity: impl Fn(&'a str) -> Result<I, CoreError>,
) -> Result<Vec<&'a str>, CoreError> {
    validate_batch_size(operations.len())?;
    let mut seen = std::collections::BTreeSet::new();
    operations
        .iter()
        .map(|operation| {
            use VaultMutation::*;
            let id = match *operation {
                TrashEntry { id }
                | RestoreEntry { id, .. }
                | DeleteEntry { id }
                | TrashGroup { id }
                | RestoreGroup { id, .. }
                | DeleteGroup { id }
                | MoveEntry { id, .. }
                | CopyEntry { id }
                | MoveGroup { id, .. }
                | AddTags { id, .. }
                | RemoveTags { id, .. } => id,
                _ => return Err(CoreError::InvalidArgument),
            };
            if !seen.insert(identity(id)?) {
                return Err(CoreError::InvalidArgument);
            }
            Ok(id)
        })
        .collect()
}

impl<'a> VaultMutation<'a> {
    pub fn entry_tag_edit(&self) -> Option<EntryTagEdit<'a>> {
        let (id, tags, add) = match *self {
            Self::AddTags { id, tags } => (id, tags, true),
            Self::RemoveTags { id, tags } => (id, tags, false),
            _ => return None,
        };
        Some(EntryTagEdit { id, tags, add })
    }

    pub fn recycle_restore(&self) -> Option<RecycleRestore<'a>> {
        let (id, group, destination) = match *self {
            Self::RestoreEntry { id, destination } => (id, false, destination),
            Self::RestoreGroup { id, destination } => (id, true, destination),
            _ => return None,
        };
        Some(RecycleRestore {
            id,
            group,
            destination,
        })
    }

    pub fn recycle_removal(&self) -> Option<RecycleRemoval<'a>> {
        let (id, group, permanent) = match self {
            Self::TrashEntry { id } => (*id, false, false),
            Self::TrashGroup { id } => (*id, true, false),
            Self::DeleteEntry { id } => (*id, false, true),
            Self::DeleteGroup { id } => (*id, true, true),
            _ => return None,
        };
        Some(RecycleRemoval {
            id,
            group,
            permanent,
        })
    }
}

#[derive(Serialize)]
pub struct GroupSummary {
    pub id: String,
    pub parent: Option<String>,
    pub name: String,
    /// Human-readable path from the root, e.g. `Root/Finance/Cards`.
    pub path: String,
    pub depth: u32,
    pub has_children: bool,
    pub entries: u64,
    pub recycle_bin: bool,
    pub recycled: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub recycle_origin: Option<RecycleOrigin>,
}
#[derive(Serialize)]
pub struct GroupPage {
    pub epoch: u64,
    pub revision: u64,
    pub total: u64,
    pub groups: Vec<GroupSummary>,
}

/// Generation settings contain no credentials or generated values.
#[derive(Clone, Copy)]
pub struct PasswordOptions {
    pub length: u32,
    /// Uppercase1, lowercase2, digits4, symbols8. Unknown bits are refused.
    pub classes: u32,
    pub exclude_similar: bool,
}

#[derive(Serialize)]
pub struct HistorySummary {
    pub index: u64,
    pub modified: Option<String>,
    pub fields: u64,
    pub attachments: u64,
}
#[derive(Serialize)]
pub struct HistoryPage {
    pub epoch: u64,
    pub revision: u64,
    pub total: u64,
    pub offset: u64,
    pub history: Vec<HistorySummary>,
}
#[derive(Serialize)]
pub struct HistoryDetail {
    pub epoch: u64,
    pub revision: u64,
    pub index: u64,
    pub fields: Vec<EntryField>,
}

#[derive(Serialize)]
pub struct AttachmentSummary {
    pub name: String,
    pub bytes: u64,
}
#[derive(Serialize)]
pub struct AttachmentPage {
    pub epoch: u64,
    pub revision: u64,
    pub total: u64,
    pub offset: u64,
    pub attachments: Vec<AttachmentSummary>,
}
