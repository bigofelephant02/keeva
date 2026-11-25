//! FRB lifecycle projection from the same registry as the C ABI.
use flutter_rust_bridge::DartFnFuture;
// The generator discovers this exact static inside its configured api namespace.
// Construction is const: runtime/thread-pool initialization occurs under a guard.
pub static FLUTTER_RUST_BRIDGE_HANDLER: crate::frb_handler::RedactedHandler =
    crate::frb_handler::RedactedHandler::new();

pub struct BridgeHostSession {
    pub handle: u64,
    pub epoch: u64,
    pub unlocked: bool,
}

pub struct BridgeHostState {
    pub generation: u64,
    pub sessions: Vec<BridgeHostSession>,
}

pub struct BridgeEntrySummary {
    pub id: String,
    pub title_group: Option<String>,
    pub title: Option<String>,
    pub username: Option<String>,
    pub icon_index: Option<u32>,
    pub entry_type: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
    pub recycle_origin: Option<BridgeRecycleOrigin>,
}

pub struct BridgeEntryPage {
    pub epoch: u64,
    pub revision: u64,
    pub offset: u64,
    pub total: u64,
    pub previous_offset: Option<u64>,
    pub next_offset: Option<u64>,
    pub entries: Vec<BridgeEntrySummary>,
}

pub struct BridgeGroupSummary {
    pub id: String,
    pub can_receive_entries: Option<bool>,
    pub parent: Option<String>,
    pub name: String,
    pub path: String,
    pub depth: u32,
    pub has_children: bool,
    pub entries: u64,
    pub recycle_bin: bool,
    pub recycled: bool,
    pub recycle_origin: Option<BridgeRecycleOrigin>,
}

pub struct BridgeGroupPage {
    pub epoch: u64,
    pub revision: u64,
    pub offset: u64,
    pub total: u64,
    pub groups: Vec<BridgeGroupSummary>,
}

/// Authenticated vault metadata only; callers must keep its epoch/revision bound.
/// Missing or unlimited history parameters are not replaced with defaults.
pub struct BridgeVaultSettings {
    pub epoch: u64,
    pub revision: u64,
    pub name: Option<String>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_bin_enabled: Option<bool>,
    pub recycle_bin_group: Option<String>,
}

/// Selected-entry metadata only. Secret values require their existing separate
/// capability-bound read and never enter this projection.
pub struct BridgeEntryField {
    pub name: String,
    pub protected: bool,
    pub empty: bool,
}

pub struct BridgeEntryLocation {
    pub group: String,
    pub name: String,
    pub recycled: bool,
    pub recycle_origin: Option<BridgeRecycleOrigin>,
}

pub struct BridgeRecycleOrigin {
    pub path: Option<String>,
    pub available: bool,
}

impl From<vault_domain::RecycleOrigin> for BridgeRecycleOrigin {
    fn from(origin: vault_domain::RecycleOrigin) -> Self {
        Self {
            path: origin.path,
            available: origin.available,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeEntryIconKind {
    BuiltIn,
    CustomPng,
}

pub struct BridgeEntryIcon {
    pub kind: BridgeEntryIconKind,
    pub index: Option<u32>,
    pub base64: Option<String>,
}

pub struct BridgeEntryDetail {
    pub epoch: u64,
    pub revision: u64,
    pub id: String,
    pub fields: Vec<BridgeEntryField>,
    pub tags: Vec<String>,
    pub content_mutation_allowed: bool,
    pub location: Option<BridgeEntryLocation>,
    pub icon: Option<BridgeEntryIcon>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeEntryQueryKind {
    All,
    Search,
    Group,
    Tag,
}

pub enum BridgeEntryOrder {
    Title,
    Created,
    Modified,
}

pub struct BridgeWorkspaceEntryOptions {
    pub search: String,
    pub group: Option<String>,
    pub tag: Option<String>,
    pub order: BridgeEntryOrder,
    pub descending: bool,
}

pub struct BridgeEntryQuery {
    pub workspace: Option<BridgeWorkspaceEntryOptions>,
    pub kind: BridgeEntryQueryKind,
    pub value: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeReadError {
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
    RetirementUnconfirmed,
    PermissionDenied,
    StorageUnavailable,
    RecoveryRequired,
    CommitUncertain,
}

impl From<vault_domain::CoreError> for BridgeReadError {
    fn from(error: vault_domain::CoreError) -> Self {
        use vault_domain::CoreError;
        match error {
            CoreError::InvalidArgument => Self::InvalidArgument,
            CoreError::InvalidHandle => Self::InvalidHandle,
            CoreError::Locked => Self::Locked,
            CoreError::StaleEpoch => Self::StaleEpoch,
            CoreError::AuthenticationFailed => Self::AuthenticationFailed,
            CoreError::InvalidDatabase => Self::InvalidDatabase,
            CoreError::InvalidKeyFile => Self::InvalidKeyFile,
            CoreError::UnsupportedFormat => Self::UnsupportedFormat,
            CoreError::Conflict => Self::Conflict,
            CoreError::NotFound => Self::NotFound,
            CoreError::ResourceLimit => Self::ResourceLimit,
            CoreError::Internal => Self::Internal,
        }
    }
}

impl std::fmt::Display for BridgeReadError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(formatter, "{self:?}")
    }
}

impl std::error::Error for BridgeReadError {}

/// Exact existing Native writer capability; never a path, file descriptor or first-match lookup.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BridgeSafeSaveRequest {
    pub host_handle: u64,
    pub writer: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
}
pub struct BridgeSafeSavePolicy {
    pub automatic_enabled: bool,
    pub retention_limit: u32,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeSavePhase {
    Clean,
    Dirty,
    Encoding,
    Prepared,
    Saving,
    Conflict,
    RecoveryRequired,
    Uncertain,
    ReopenRequired,
}
pub struct BridgeSaveState {
    pub epoch: u64,
    pub revision: u64,
    pub saved_revision: u64,
    pub phase: BridgeSavePhase,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeSaveError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    UnsupportedFormat,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
    BackupFailed,
    ExternalModification,
    CommitUncertain,
    Internal,
}
impl std::fmt::Display for BridgeSaveError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for BridgeSaveError {}
pub struct BridgePasswordOptions {
    pub length: u32,
    pub classes: u32,
    pub exclude_similar: bool,
    pub excluded: String,
}
impl zeroize::Zeroize for BridgePasswordOptions {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.excluded);
    }
}
/// Ephemeral success payload. Never Debug/cache/log generated values.
pub struct BridgeGeneratedPassword {
    pub epoch: u64,
    pub revision: u64,
    pub value: String,
    pub entropy_bits: u32,
}
impl zeroize::Zeroize for BridgeGeneratedPassword {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.value);
    }
}
#[cfg(test)]
pub(crate) fn generate_password(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    options: BridgePasswordOptions,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    let options = zeroize::Zeroizing::new(options);
    super::typed_generator::random(host_handle, session_handle, epoch, &options)
}
#[cfg(test)]
pub(crate) fn generate_passphrase(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    words: u32,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    super::typed_generator::phrase(host_handle, session_handle, epoch, words)
}

/// Generate for an exact editor revision. All option and lifecycle policy is
/// checked in Rust; callers only discard replies for an unmounted presentation.
pub fn generate_draft_password(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    expected_revision: u64,
    options: Option<BridgePasswordOptions>,
    words: Option<u32>,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    super::typed_generator::draft(
        host_handle,
        session_handle,
        epoch,
        expected_revision,
        options,
        words,
    )
}
/// Ephemeral success payload. Never Debug/cache/log generated values.
pub struct BridgeStandalonePassword {
    pub value: String,
    pub entropy_bits: u32,
}

pub struct BridgePasswordGeneratorLimits {
    pub min_length: u32,
    pub max_length: u32,
    pub min_words: u32,
    pub max_words: u32,
    pub max_exclusions: u32,
}

#[flutter_rust_bridge::frb(sync)]
pub fn password_generator_limits() -> BridgePasswordGeneratorLimits {
    use vault_application::password::*;
    BridgePasswordGeneratorLimits {
        min_length: MIN_PASSWORD_LENGTH,
        max_length: MAX_PASSWORD_LENGTH,
        min_words: MIN_PASSPHRASE_WORDS,
        max_words: MAX_PASSPHRASE_WORDS,
        max_exclusions: MAX_PASSWORD_EXCLUSIONS,
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn valid_password_exclusions(excluded: String) -> bool {
    let excluded = zeroize::Zeroizing::new(excluded);
    vault_application::password::valid_password_exclusions(&excluded)
}

pub fn generate_standalone_password(
    options: BridgePasswordOptions,
) -> Result<BridgeStandalonePassword, BridgeReadError> {
    use vault_application::password::{generate, random_entropy_floor};
    let options = zeroize::Zeroizing::new(options);
    let policy = vault_domain::PasswordOptions {
        length: options.length,
        classes: options.classes,
        exclude_similar: options.exclude_similar,
    };
    let entropy_bits = random_entropy_floor(policy, &options.excluded)?;
    let value = generate(policy, &options.excluded, &crate::password::SystemEntropy)?;
    Ok(BridgeStandalonePassword {
        value,
        entropy_bits,
    })
}

pub fn generate_standalone_passphrase(
    words: u32,
    separator: String,
) -> Result<BridgeStandalonePassword, BridgeReadError> {
    use vault_application::password::{generate_phrase_separated, phrase_entropy_floor};
    let entropy_bits = phrase_entropy_floor(words)?;
    let value = generate_phrase_separated(words, &separator, &crate::password::SystemEntropy)?;
    Ok(BridgeStandalonePassword {
        value,
        entropy_bits,
    })
}

/// Copy the currently displayed candidate from either generator.
pub async fn copy_generated_password(
    session: BridgeEditingSessionIdentity,
    value: String,
    is_current: impl Fn() -> DartFnFuture<bool>,
    copy: impl Fn(String) -> DartFnFuture<bool>,
) -> Result<BridgeClipboardCopyOutcome, BridgeReadError> {
    let value = zeroize::Zeroizing::new(value);
    let token = vault_application::SessionToken {
        handle: session.session,
        epoch: session.epoch,
    };
    super::clipboard_policy::handoff(
        value,
        is_current,
        || {
            super::hosts().get(session.host)?.session_revision(token)?;
            Ok(())
        },
        copy,
    )
    .await
}

/// Public header metadata from the currently registered ciphertext snapshot.
pub fn vault_source_format(
    host_handle: u64,
    source_handle: u64,
) -> Result<String, BridgeReadError> {
    let host = super::hosts().get(host_handle)?;
    let snapshot = host.host_snapshot()?;
    let source = snapshot
        .sources
        .iter()
        .find(|source| source.handle == source_handle)
        .ok_or(vault_domain::CoreError::InvalidHandle)?;
    let minor = host.with_source_snapshot(
        source_handle,
        source.epoch,
        snapshot.generation,
        vault_kdbx::supported_version_minor,
    )??;
    Ok(format!("4.{minor}"))
}

/// Non-sensitive restrictions from the authoritative Core session.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeReadOnlyReason {
    WriterUnavailable,
    FormatNotFullyValidated,
    UnmodeledData,
    AmbiguousKeys,
    UnresolvedReferences,
    NoStorageSource,
    ReadOnlySource,
    WritePermissionRequired,
}
pub struct BridgeSessionWriteState {
    pub epoch: u64,
    pub revision: u64,
    pub dirty: bool,
    pub can_save: bool,
    pub needs_recovery: bool,
    pub read_only_reasons: Vec<BridgeReadOnlyReason>,
}
pub struct BridgeMutationObservation {
    pub blocked: bool,
    pub pending: bool,
    pub newly_accepted: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn observe_session_mutation(
    host: u64,
    session: u64,
    epoch: u64,
    accepted_revision: Option<u64>,
    mark_unconfirmed: bool,
) -> Result<BridgeMutationObservation, BridgeReadError> {
    let current = super::hosts().get(host)?.observe_mutation(
        vault_application::SessionToken {
            handle: session,
            epoch,
        },
        accepted_revision,
        mark_unconfirmed,
    )?;
    Ok(BridgeMutationObservation {
        blocked: current.blocked,
        pending: current.pending,
        newly_accepted: current.newly_accepted,
    })
}
pub fn query_session_write_state(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
) -> Result<BridgeSessionWriteState, BridgeReadError> {
    super::typed_write_state::query(host_handle, session_handle, epoch)
}
pub fn query_clean_session_write_state(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    expected_revision: Option<u64>,
    require_writer: bool,
) -> Result<BridgeSessionWriteState, BridgeReadError> {
    let state = query_session_write_state(host_handle, session_handle, epoch)?;
    if state.dirty
        || state.needs_recovery
        || require_writer && !state.can_save
        || expected_revision.is_some_and(|revision| revision != state.revision)
    {
        return Err(BridgeReadError::Conflict);
    }
    Ok(state)
}
struct WorkspaceWriteGrant {
    pub revision: u64,
    pub newly_observed_writable: Option<bool>,
}

pub struct BridgeStructuralHistoryMutation {
    pub expected: BridgeStructuralHistory,
    pub direction: BridgeStructuralHistoryDirection,
}

pub struct BridgeCredentialMutation {
    pub expected: BridgeSaveState,
    pub password: String,
}

impl zeroize::Zeroize for BridgeCredentialMutation {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.password);
    }
}

/// Exactly one operation is supplied. Recycle and history carry their original
/// session and base revision in the Rust-issued plan.
pub struct BridgeWorkspaceMutation {
    pub entries: Option<Vec<BridgeEntryMutation>>,
    pub group: Option<BridgeGroupMutation>,
    pub content: Option<BridgeEntryContentMutation>,
    pub recycle: Option<BridgeRecycleActionPlan>,
    pub structural: Option<BridgeStructuralHistoryMutation>,
    pub credential: Option<BridgeCredentialMutation>,
    pub vault_settings: Option<BridgeVaultSettingsUpdate>,
}

#[derive(Default)]
pub struct BridgeWorkspaceMutationResult {
    pub accepted: Option<BridgeSaveState>,
    pub authorization: Option<bool>,
    pub grant_error: Option<BridgeWorkspaceGrantError>,
    pub save_error: Option<BridgeSaveError>,
    pub failure: Option<String>,
}

#[allow(clippy::too_many_arguments)]
pub async fn run_workspace_mutation(
    scope: BridgeAttachmentRetirementScope,
    expected_revision: Option<u64>,
    mutation: BridgeWorkspaceMutation,
    selection: Option<String>,
    select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
    adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
    close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
    open: impl Fn() -> DartFnFuture<BridgeSaveScopeReply>,
    policy: impl Fn() -> DartFnFuture<Option<BridgeSafeSavePolicy>>,
    close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
    current: impl Fn() -> DartFnFuture<bool>,
    can_dispatch: impl Fn() -> DartFnFuture<bool>,
) -> BridgeWorkspaceMutationResult {
    use crate::mutation_flow::{SubmissionFailure, WorkspaceMutation};
    use std::sync::atomic::{AtomicBool, Ordering};
    let mut result = BridgeWorkspaceMutationResult::default();
    let mutation = match WorkspaceMutation::try_from(mutation) {
        Ok(mutation) => mutation,
        Err(error) => {
            result.save_error = Some(error);
            return result;
        }
    };
    let revision = match mutation.expected_revision(scope, expected_revision) {
        Ok(revision) if revision.is_none_or(|revision| revision <= i64::MAX as u64) => revision,
        Ok(_) => {
            result.save_error = Some(BridgeSaveError::InvalidArgument);
            return result;
        }
        Err(SubmissionFailure::Save(error)) => {
            result.save_error = Some(error);
            return result;
        }
        Err(SubmissionFailure::Scope(code)) => {
            result.failure = Some(code);
            return result;
        }
    };
    let dispatch = || async { current().await && can_dispatch().await };
    if !dispatch().await {
        result.grant_error = Some(BridgeWorkspaceGrantError::Revoked);
        return result;
    }
    let (host, session, epoch) = (scope.host, scope.session, scope.epoch);
    let (mutation, revision) = match mutation.prepare(scope, revision) {
        Ok(prepared) => prepared,
        Err(SubmissionFailure::Save(issue)) => {
            result.save_error = Some(issue);
            return result;
        }
        Err(SubmissionFailure::Scope(code)) => {
            result.failure = Some(code);
            return result;
        }
    };
    let grant = match prepare_workspace_mutation(
        host,
        session,
        epoch,
        revision,
        mutation.requires_clean(),
        selection,
        select_grant,
        adopt_grant,
        close_grant,
        &dispatch,
    )
    .await
    {
        Ok(grant) => grant,
        Err(error) => {
            result.grant_error = Some(error);
            return result;
        }
    };
    result.authorization = grant.newly_observed_writable;
    let attempted = AtomicBool::new(false);
    let open = || {
        attempted.store(true, Ordering::Relaxed);
        open()
    };
    match crate::mutation_flow::with_write_scope(
        scope,
        grant.revision,
        open,
        policy,
        dispatch,
        |request, policy| mutation.apply(request, grant.revision, policy),
    )
    .await
    {
        Ok(state) => result.accepted = Some(state),
        Err(SubmissionFailure::Scope(code)) => result.failure = Some(code),
        Err(SubmissionFailure::Save(error)) => result.save_error = Some(error),
    }
    if attempted.load(Ordering::Relaxed) && !close().await {
        if crate::attachment_handoff::defer_close(scope, Box::new(close)).is_ok() {
            if result.save_error.is_none() {
                result
                    .failure
                    .get_or_insert_with(|| "save_scope_unavailable".into());
            }
        } else {
            let _ = observe_session_mutation(host, session, epoch, None, true);
            result.failure = Some("save_grant_unconfirmed".into());
        }
    }
    if !current().await || !crate::attachment_handoff::live(&scope) {
        return BridgeWorkspaceMutationResult {
            grant_error: Some(BridgeWorkspaceGrantError::Revoked),
            ..Default::default()
        };
    }
    result
}

#[allow(clippy::too_many_arguments)]
async fn prepare_workspace_mutation<F: std::future::Future<Output = bool>>(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    expected_revision: Option<u64>,
    require_clean: bool,
    selection: Option<String>,
    select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
    adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
    close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
    is_current: impl Fn() -> F,
) -> Result<WorkspaceWriteGrant, BridgeWorkspaceGrantError> {
    use BridgeWorkspaceGrantError as Error;
    if !is_current().await {
        return Err(Error::Revoked);
    }
    let check_conflict = || {
        if session_save_conflicted(host_handle, session_handle, epoch)? {
            return Err(Error::ExternalModification);
        }
        Ok(())
    };
    check_conflict()?;
    let mut state =
        query_session_write_state(host_handle, session_handle, epoch).map_err(Error::from)?;
    if state.needs_recovery {
        return Err(Error::Recovery);
    }
    let can_renew = selection.is_some();
    if expected_revision.is_some_and(|r| r != state.revision)
        || (require_clean || can_renew) && state.dirty
    {
        return Err(Error::Conflict);
    }
    if !state.can_save && (can_renew || require_clean) {
        if !can_renew {
            return Err(Error::Conflict);
        }
        let issue = super::save_handoff::renew_writer(
            selection,
            BridgeEditingSessionIdentity {
                host: host_handle,
                session: session_handle,
                epoch,
            },
            state.revision,
            select_grant,
            adopt_grant,
            close_grant,
            &is_current,
        )
        .await;
        if let Some(code) = issue {
            return Err(super::save_handoff::grant_error(&code));
        }
        state = query_clean_session_write_state(
            host_handle,
            session_handle,
            epoch,
            Some(state.revision),
            true,
        )
        .map_err(Error::from)?;
    }
    if !is_current().await {
        return Err(Error::Revoked);
    }
    check_conflict()?;
    Ok(WorkspaceWriteGrant {
        revision: state.revision,
        newly_observed_writable: can_renew.then_some(state.can_save),
    })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeWorkspaceGrantError {
    Revoked,
    Denied,
    Conflict,
    ExternalModification,
    Recovery,
    Unavailable,
    Uncertain,
}
impl From<BridgeReadError> for BridgeWorkspaceGrantError {
    fn from(error: BridgeReadError) -> Self {
        match error {
            BridgeReadError::InvalidHandle
            | BridgeReadError::Locked
            | BridgeReadError::StaleEpoch => Self::Revoked,
            BridgeReadError::Conflict => Self::Conflict,
            BridgeReadError::RecoveryRequired => Self::Recovery,
            BridgeReadError::StorageUnavailable => Self::Unavailable,
            _ => Self::Uncertain,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[flutter_rust_bridge::frb(unignore)]
pub enum BridgeEditorBaseError {
    Stale,
    Dirty,
    RevisionChanged,
}

pub(crate) fn validate_editor_base_revision(
    state: &BridgeSaveState,
    epoch: u64,
    observed: Option<u64>,
) -> Result<u64, BridgeEditorBaseError> {
    if state.epoch != epoch {
        return Err(BridgeEditorBaseError::Stale);
    }
    if state.phase != BridgeSavePhase::Clean || state.saved_revision != state.revision {
        return Err(BridgeEditorBaseError::Dirty);
    }
    if observed.is_some_and(|observed| observed != state.revision) {
        return Err(BridgeEditorBaseError::RevisionChanged);
    }
    Ok(state.revision)
}

#[flutter_rust_bridge::frb(sync)]
pub fn can_preview_attachment_text(name: String, size: u64) -> bool {
    vault_application::attachments::can_preview_text(&name, size)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeUnlockError {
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
#[derive(Clone)]
pub struct BridgeVaultUnlock {
    pub host: u64,
    pub source: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub editable: bool,
    pub vault_name: Option<String>,
}
pub fn unlock_vault(
    host_handle: u64,
    source_handle: u64,
    password: String,
    request_editable: bool,
    unlock_attempt: u64,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    let password = zeroize::Zeroizing::new(password);
    super::typed_unlock::attempts::unlock(
        host_handle,
        source_handle,
        unlock_attempt,
        &password,
        request_editable,
    )
}
/// Caller uses only when platform acceptance failed or its UI intent expired.
/// This is epoch-exact cleanup, not an inference about Native publication.
pub(crate) fn abandon_vault_unlock(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
) -> Result<(), BridgeUnlockError> {
    super::typed_unlock::abandon(host_handle, session_handle, epoch)
}

pub async fn retire_unlock_result(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    writer: Option<u64>,
    authority: Option<u64>,
    withdraw_presentation: impl FnOnce() -> DartFnFuture<bool>,
) -> Result<(), BridgeReadError> {
    let retired =
        super::unlock_retirement::retire(host_handle, session_handle, epoch, writer, authority);
    super::unlock_retirement::confirm_withdrawal(retired, withdraw_presentation()).await
}
/// A one-shot launch capability; the URL never crosses the Dart bridge.
pub struct BridgeWebsiteLaunch {
    pub epoch: u64,
    pub revision: u64,
    pub launch_token: u64,
}
pub fn prepare_entry_website(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    expected_revision: u64,
) -> Result<BridgeWebsiteLaunch, BridgeReadError> {
    super::typed_website::prepare(
        host_handle,
        session_handle,
        epoch,
        entry_id,
        expected_revision,
    )
}
/// Explicit single-value disclosure; never a full entry projection.
pub struct BridgeEntryFieldValue {
    pub epoch: u64,
    pub revision: u64,
    pub value: String,
}
impl zeroize::Zeroize for BridgeEntryFieldValue {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.value);
    }
}
pub fn query_entry_field(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    field_name: String,
    expected_revision: u64,
) -> Result<BridgeEntryFieldValue, BridgeReadError> {
    super::typed_history_reads::entry_field(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        &field_name,
        expected_revision,
    )
}

pub enum BridgeClipboardCopyOutcome {
    Copied,
    Unavailable,
    Revoked,
}

pub async fn copy_workspace_field(
    session: BridgeEditingSessionIdentity,
    entry_id: String,
    field_name: String,
    history_index: Option<u64>,
    expected_revision: u64,
    is_current: impl Fn() -> DartFnFuture<bool>,
    copy: impl Fn(String) -> DartFnFuture<bool>,
) -> Result<BridgeClipboardCopyOutcome, BridgeReadError> {
    super::typed_history_reads::copy_field(
        session,
        &entry_id,
        &field_name,
        history_index,
        expected_revision,
        is_current,
        copy,
    )
    .await
}

pub struct BridgeHistorySummary {
    pub index: u64,
    pub modified: Option<String>,
    pub fields: u64,
    pub attachments: u64,
}
pub struct BridgeHistoryPage {
    pub epoch: u64,
    pub revision: u64,
    pub total: u64,
    pub offset: u64,
    pub previous_offset: Option<u64>,
    pub next_offset: Option<u64>,
    pub history: Vec<BridgeHistorySummary>,
}
pub struct BridgeHistoryDetail {
    pub epoch: u64,
    pub revision: u64,
    pub index: u64,
    pub fields: Vec<BridgeEntryField>,
}
pub struct BridgeHistoryField {
    pub epoch: u64,
    pub revision: u64,
    pub value: String,
}
impl zeroize::Zeroize for BridgeHistoryField {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.value);
    }
}
pub struct BridgeAttachmentTextPreview {
    pub epoch: u64,
    pub revision: u64,
    pub text: String,
}
impl zeroize::Zeroize for BridgeAttachmentTextPreview {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.text);
    }
}
pub fn query_attachment_text_preview(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    expected_revision: u64,
    attachment_name: String,
) -> Result<BridgeAttachmentTextPreview, BridgeReadError> {
    super::typed_history_reads::attachment_text_preview(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        expected_revision,
        &attachment_name,
    )
}
pub struct BridgeAttachmentSummary {
    pub name: String,
    pub bytes: u64,
}
pub struct BridgeAttachmentPage {
    pub epoch: u64,
    pub revision: u64,
    pub total: u64,
    pub offset: u64,
    pub previous_offset: Option<u64>,
    pub next_offset: Option<u64>,
    pub attachments: Vec<BridgeAttachmentSummary>,
}
pub fn query_entry_history_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    expected_revision: u64,
    offset: u64,
    limit: u32,
) -> Result<BridgeHistoryPage, BridgeReadError> {
    super::typed_history_reads::history_page(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        expected_revision,
        offset,
        limit,
    )
}
pub fn query_history_detail(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    index: u64,
    expected_revision: u64,
) -> Result<BridgeHistoryDetail, BridgeReadError> {
    super::typed_history_reads::history_detail(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        index,
        expected_revision,
    )
}
pub fn query_history_field(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    index: u64,
    expected_revision: u64,
    field_name: String,
) -> Result<BridgeHistoryField, BridgeReadError> {
    super::typed_history_reads::history_field(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        index,
        expected_revision,
        &field_name,
    )
}
pub struct BridgeEntryDraftField {
    pub name: String,
    pub protected: bool,
    pub value: String,
}

pub struct BridgeEntryDraft {
    pub fields: Vec<BridgeEntryDraftField>,
    pub attachments: BridgeAttachmentPage,
}

pub fn query_entry_draft(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    expected_revision: u64,
) -> Result<BridgeEntryDraft, BridgeReadError> {
    super::typed_history_reads::entry_draft(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        expected_revision,
    )
}

pub fn query_entry_attachments(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    expected_revision: u64,
    offset: u64,
    limit: u32,
) -> Result<BridgeAttachmentPage, BridgeReadError> {
    super::typed_history_reads::attachments(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        expected_revision,
        offset,
        limit,
    )
}
pub enum BridgeTotpAlgorithm {
    Sha1,
    Sha256,
    Sha512,
}
pub struct BridgeTotpMetadata {
    pub algorithm: BridgeTotpAlgorithm,
    pub digits: u8,
    pub period: u32,
}
pub struct BridgeEntryTotp {
    pub epoch: u64,
    pub revision: u64,
    pub code: String,
    pub digits: u8,
    pub period: u32,
    pub expires_in: u32,
    pub sampled_at: u64,
    pub valid_until: u64,
}
// No Drop: generated FRB encoders must move the plain payload. Native keeps
// this in a Zeroizing guard until the final lifecycle/revision check succeeds.
impl zeroize::Zeroize for BridgeEntryTotp {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.code);
    }
}
/// Parse metadata only. Invalid URI is None; the input is zeroized on every exit.
pub fn validate_totp_uri(uri: String) -> Result<Option<BridgeTotpMetadata>, BridgeReadError> {
    let uri = zeroize::Zeroizing::new(uri);
    super::typed_totp::validate(uri.as_str())
}
/// Validate a submitted setup URI or assemble one from a Base32 key.
pub fn prepare_totp_setup(input: String) -> Result<Option<String>, BridgeReadError> {
    let input = zeroize::Zeroizing::new(input);
    super::typed_totp::prepare_setup(&input)
}
/// Generate against the displayed revision. None time samples the Rust clock;
/// Some(0) is the real Unix epoch, never a sentinel. No URI/secret is returned.
pub fn query_entry_totp(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    expected_revision: u64,
    unix_seconds: Option<u64>,
) -> Result<Option<BridgeEntryTotp>, BridgeReadError> {
    super::typed_totp::query(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        expected_revision,
        unix_seconds,
    )
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeTotpCopyResult {
    Copied,
    Expired,
    Unavailable,
    Revoked,
}

#[allow(clippy::too_many_arguments)]
pub async fn copy_entry_totp(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
    expected_revision: u64,
    now: impl Fn() -> DartFnFuture<u64>,
    copy: impl Fn(BridgeEntryTotp) -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeTotpCopyResult, BridgeReadError> {
    use BridgeTotpCopyResult as Outcome;
    use vault_application::SessionToken;
    let token = SessionToken {
        handle: session_handle,
        epoch,
    };
    let owner = crate::hosts().get(host_handle)?;
    let live = || {
        owner
            .session_revision(token)
            .is_ok_and(|revision| revision == expected_revision)
    };
    if !is_current().await || !live() {
        return Ok(Outcome::Revoked);
    }
    let sampled = now().await;
    if !is_current().await || !live() {
        return Ok(Outcome::Revoked);
    }
    let mut code = zeroize::Zeroizing::new(super::typed_totp::query(
        host_handle,
        session_handle,
        epoch,
        &entry_id,
        expected_revision,
        Some(sampled),
    )?);
    if !is_current().await || !live() {
        return Ok(Outcome::Revoked);
    }
    let Some(value) = code.as_ref() else {
        return Ok(Outcome::Expired);
    };
    let start = value.valid_until.saturating_sub(u64::from(value.period));
    let end = value.valid_until;
    let before_copy = now().await;
    if !is_current().await || !live() {
        return Ok(Outcome::Revoked);
    }
    if !(start..end).contains(&before_copy) {
        return Ok(Outcome::Expired);
    }
    let value = code.take().ok_or(BridgeReadError::Internal)?;
    let copied = copy(value).await;
    if !is_current().await || !live() {
        return Ok(Outcome::Revoked);
    }
    let after_copy = now().await;
    if !is_current().await || !live() {
        return Ok(Outcome::Revoked);
    }
    if !(start..end).contains(&after_copy) {
        return Ok(Outcome::Expired);
    }
    Ok(if copied {
        Outcome::Copied
    } else {
        Outcome::Unavailable
    })
}

/// A field delta. None protection retains the existing protection setting.
pub struct BridgeEntryFieldInput {
    pub name: String,
    pub value: String,
    pub protected: Option<bool>,
    pub remove: bool,
}
impl zeroize::Zeroize for BridgeEntryFieldInput {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.value);
    }
}
pub struct BridgeDraftMutationField {
    pub name: String,
    pub original_name: Option<String>,
    pub value: String,
    pub protected: bool,
    pub remove: bool,
}

impl zeroize::Zeroize for BridgeDraftMutationField {
    fn zeroize(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.value);
    }
}

#[derive(Default)]
pub struct BridgeDraftWorkspaceSubmission {
    pub id: Option<String>,
    pub group: Option<String>,
    pub tags: Vec<String>,
    pub fields: Vec<BridgeDraftMutationField>,
    pub attachment_tokens: Vec<String>,
    pub removed_attachments: Vec<String>,
}

impl zeroize::Zeroize for BridgeDraftWorkspaceSubmission {
    fn zeroize(&mut self) {
        for field in &mut self.fields {
            zeroize::Zeroize::zeroize(field);
        }
    }
}

pub struct BridgeDraftCommitResult {
    pub unchanged: bool,
    pub receipt: Option<BridgeEntryWorkspaceResult>,
    pub save_error: Option<BridgeSaveError>,
    pub grant_error: Option<BridgeWorkspaceGrantError>,
    pub failure: Option<String>,
}

#[allow(clippy::too_many_arguments)]
pub async fn run_draft_workspace_commit(
    session: BridgeEditingSessionIdentity,
    revision: u64,
    draft: BridgeDraftWorkspaceSubmission,
    retained: Option<BridgeSafeSaveRequest>,
    selection: Option<String>,
    select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
    adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
    close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
    open: impl Fn() -> DartFnFuture<BridgeSaveScopeReply>,
    close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
    current: impl Fn() -> DartFnFuture<bool>,
) -> BridgeDraftCommitResult {
    let mut result = BridgeDraftCommitResult {
        unchanged: false,
        receipt: None,
        save_error: None,
        grant_error: None,
        failure: None,
    };
    let draft = zeroize::Zeroizing::new(draft);
    if !current().await {
        result.grant_error = Some(BridgeWorkspaceGrantError::Revoked);
        return result;
    }
    let (host, session, epoch) = (session.host, session.session, session.epoch);
    let token = vault_application::SessionToken {
        handle: session,
        epoch,
    };
    let retirement = BridgeAttachmentRetirementScope {
        host,
        session,
        epoch,
    };
    let planned = super::draft_submission::plan(host, token, revision, draft);
    if !current().await || !crate::attachment_handoff::live(&retirement) {
        result.grant_error = Some(BridgeWorkspaceGrantError::Revoked);
        return result;
    }
    let mut workspace = match planned {
        Ok(Some(workspace)) => workspace,
        Ok(None) => {
            match query_clean_session_write_state(host, session, epoch, Some(revision), false) {
                Ok(_) => result.unchanged = true,
                Err(issue) => result.grant_error = Some(issue.into()),
            }
            return result;
        }
        Err(super::draft_submission::Error::Read(issue)) => {
            result.grant_error = Some(issue.into());
            return result;
        }
        Err(super::draft_submission::Error::Validation(code)) => {
            result.failure = Some(code.into());
            return result;
        }
    };
    if let Err(status) = super::draft_submission::validate_workspace(&workspace) {
        result.save_error = Some(save_error_from_code(status as u32));
        return result;
    }
    let matching_scope = |request: &BridgeSafeSaveRequest| {
        (request.host_handle, request.session_handle, request.epoch) == (host, session, epoch)
            && request.writer != 0
            && request.registration != 0
    };
    let additions = if workspace.attachment_tokens.is_empty() {
        Vec::new()
    } else {
        let Some(request) = retained.as_ref().filter(|request| matching_scope(request)) else {
            result.failure = Some("attachment_unavailable".into());
            return result;
        };
        match super::draft_submission::staged_attachment_names(
            request,
            &workspace.attachment_tokens,
        ) {
            Ok(names) => names,
            Err(
                super::Status::InvalidArgument
                | super::Status::InvalidHandle
                | super::Status::Conflict,
            ) => {
                result.failure = Some("attachment_unavailable".into());
                return result;
            }
            Err(status) => {
                result.save_error = Some(save_error_from_code(status as u32));
                return result;
            }
        }
    };
    let validate_target = || {
        let removals: Vec<_> = workspace
            .remove_attachments
            .iter()
            .map(String::as_str)
            .collect();
        let fields: Vec<_> = workspace
            .fields
            .iter()
            .map(|field| vault_domain::FieldEditTarget {
                name: &field.name,
                remove: field.remove,
            })
            .collect();
        let target = vault_domain::EntryWorkspaceTarget {
            id: workspace.id.as_deref(),
            group: workspace.group.as_deref(),
            attachment_removals: &removals,
            attachment_additions: &additions,
            fields: &fields,
        };
        crate::hosts()
            .get(host)?
            .validate_entry_workspace_target(token, revision, target)
    };
    match validate_target() {
        Ok(vault_domain::EntryWorkspaceTargetCheck::Valid) => (),
        Ok(vault_domain::EntryWorkspaceTargetCheck::AttachmentNameConflict) => {
            result.failure = Some("draft_attachment_name_conflict".into());
            return result;
        }
        Err(error) => {
            result.save_error = Some(save_error_from_code(super::Status::from(error) as u32));
            return result;
        }
    }
    if let Err(issue) = prepare_workspace_mutation(
        host,
        session,
        epoch,
        Some(revision),
        true,
        selection,
        select_grant,
        adopt_grant,
        close_grant,
        &current,
    )
    .await
    {
        result.grant_error = Some(issue);
        return result;
    }
    match crate::attachment_handoff::retry_current(retirement, &current).await {
        Ok(()) => {}
        Err(BridgeReadError::StaleEpoch) => {
            result.grant_error = Some(BridgeWorkspaceGrantError::Revoked);
            return result;
        }
        Err(_) => {
            result.failure = Some("attachment_unavailable".into());
            return result;
        }
    }
    if let Err(issue) = query_clean_session_write_state(host, session, epoch, Some(revision), true)
    {
        result.grant_error = Some(issue.into());
        return result;
    }
    let opened = match retained {
        Some(request) => BridgeSaveScopeReply {
            request: Some(request),
            failure: None,
        },
        None => open().await,
    };
    if !current().await {
        result.grant_error = Some(BridgeWorkspaceGrantError::Revoked);
    } else if let Some(issue) = opened.failure {
        result.failure = Some(issue);
    } else if let Some(request) = opened.request.filter(matching_scope) {
        match commit_entry_workspace(request, revision, std::mem::take(&mut *workspace)) {
            Ok(receipt) => result.receipt = Some(receipt),
            Err(issue) => result.save_error = Some(issue),
        }
    } else {
        result.failure = Some("save_scope_invalid".into());
    }
    if retained.is_none() && !close().await {
        if crate::attachment_handoff::defer_close(retirement, Box::new(close)).is_err() {
            let _ = observe_session_mutation(host, session, epoch, None, true);
            result.failure = Some("save_grant_unconfirmed".into());
        } else {
            result
                .failure
                .get_or_insert_with(|| "save_scope_unavailable".into());
        }
    }
    if !current().await || !crate::attachment_handoff::live(&retirement) {
        result.receipt = None;
        result.grant_error = Some(BridgeWorkspaceGrantError::Revoked);
    }
    result
}

#[derive(Default)]
pub struct BridgeEntryWorkspace {
    pub id: Option<String>,
    pub group: Option<String>,
    pub tags: Option<Vec<String>>,
    pub fields: Vec<BridgeEntryFieldInput>,
    pub remove_attachments: Vec<String>,
    pub attachment_tokens: Vec<String>,
}
impl zeroize::Zeroize for BridgeEntryWorkspace {
    fn zeroize(&mut self) {
        for field in &mut self.fields {
            field.zeroize();
        }
    }
}
pub struct BridgeEntryWorkspaceResult {
    pub state: BridgeSaveState,
    pub entry_id: String,
}
pub fn commit_entry_workspace(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    workspace: BridgeEntryWorkspace,
) -> Result<BridgeEntryWorkspaceResult, BridgeSaveError> {
    let workspace = zeroize::Zeroizing::new(workspace);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        let mut entry_id = None;
        let state = run_save_state(request.epoch, || {
            let (state, id) =
                super::entry_workspace_flow::commit(&request, expected_revision, workspace)?;
            entry_id = Some(id);
            Ok(state)
        })?;
        Ok(BridgeEntryWorkspaceResult {
            state,
            entry_id: entry_id.ok_or(BridgeSaveError::Internal)?,
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected_revision, workspace);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
pub fn discard_staged_attachments(
    request: BridgeSafeSaveRequest,
    tokens: Vec<String>,
) -> Result<(), BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        let code =
            super::guard(|| super::local::discard_staged_attachments_typed(&request, &tokens));
        attachment_discard_receipt(code)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, tokens);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

#[cfg(all(target_os = "macos", feature = "local-product"))]
fn attachment_discard_receipt(code: u32) -> Result<(), BridgeSaveError> {
    match code {
        0 => Ok(()),
        _ => match save_error_from_code(code) {
            BridgeSaveError::InvalidHandle
            | BridgeSaveError::Locked
            | BridgeSaveError::StaleEpoch => Ok(()),
            error => Err(error),
        },
    }
}

pub struct BridgeStagedAttachment {
    pub name: Option<String>,
    pub bytes: Option<u64>,
    pub token: Option<String>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct BridgeAttachmentRetirementScope {
    pub host: u64,
    pub session: u64,
    pub epoch: u64,
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeAttachmentHandoff {
    owner: futures::lock::Mutex<super::attachment_handoff::Owner>,
}

impl BridgeAttachmentHandoff {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self {
            owner: Default::default(),
        }
    }

    /// Borrow and retain a writer only when the user asks to add a file.
    pub async fn prepare_scope(
        &self,
        scope: BridgeAttachmentRetirementScope,
        revision: u64,
        selection: Option<String>,
        select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
        adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
        close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
        open: impl Fn() -> DartFnFuture<BridgeSaveScopeReply>,
        close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
        current: impl Fn() -> DartFnFuture<bool>,
    ) -> Result<BridgeSaveScopeReply, BridgeWorkspaceGrantError> {
        use super::attachment_handoff::{defer_close, live, prepare_write_scope};
        use std::sync::{
            Mutex,
            atomic::{AtomicBool, Ordering},
        };

        let mut owner = self.owner.lock().await;
        owner.bind_scope(scope)?;
        if owner.is_retired() || owner.scope_close.is_some() || !current().await {
            return Err(BridgeWorkspaceGrantError::Revoked);
        }
        prepare_workspace_mutation(
            scope.host,
            scope.session,
            scope.epoch,
            Some(revision),
            true,
            selection,
            select_grant,
            adopt_grant,
            close_grant,
            &current,
        )
        .await?;

        let check = || {
            if session_save_conflicted(scope.host, scope.session, scope.epoch)? {
                return Err(BridgeWorkspaceGrantError::ExternalModification);
            }
            query_clean_session_write_state(
                scope.host,
                scope.session,
                scope.epoch,
                Some(revision),
                true,
            )?;
            Ok(())
        };
        let attempted = AtomicBool::new(false);
        let preflight = Mutex::new(None);
        let mut reply = prepare_write_scope(
            scope,
            || async {
                if let Err(issue) = check() {
                    *preflight.lock().unwrap_or_else(|error| error.into_inner()) = Some(issue);
                    return BridgeSaveScopeReply {
                        request: None,
                        failure: None,
                    };
                }
                attempted.store(true, Ordering::Relaxed);
                open().await
            },
            &current,
        )
        .await;
        if !attempted.load(Ordering::Relaxed) {
            if !current().await || !live(&scope) {
                return Err(BridgeWorkspaceGrantError::Revoked);
            }
            if let Some(issue) = preflight
                .into_inner()
                .unwrap_or_else(|error| error.into_inner())
            {
                return Err(issue);
            }
            return Ok(reply);
        }

        let confirmed = if reply.failure.is_none() && reply.request.is_some() {
            check()
        } else {
            Err(BridgeWorkspaceGrantError::Unavailable)
        };
        if confirmed.is_ok() {
            owner.scope_close = Some(Box::new(close));
        } else {
            let closed = close().await;
            if !closed {
                defer_close(scope, Box::new(close))?;
            }
            if !current().await || !live(&scope) {
                return Err(BridgeWorkspaceGrantError::Revoked);
            }
            if !closed {
                return Ok(BridgeSaveScopeReply {
                    request: None,
                    failure: Some("attachment_unavailable".into()),
                });
            }
            if reply.failure.is_none() {
                confirmed?;
            }
            reply.request = None;
        }
        Ok(reply)
    }

    pub async fn pick(
        &self,
        scope: BridgeAttachmentRetirementScope,
        select: impl Fn() -> DartFnFuture<Option<BridgeStagedAttachment>>,
        discard: impl Fn(Vec<String>) -> DartFnFuture<bool> + Send + Sync + 'static,
        current: impl Fn() -> DartFnFuture<bool>,
    ) -> Result<Option<BridgeStagedAttachment>, BridgeReadError> {
        if !current().await || !super::attachment_handoff::live(&scope) {
            return Ok(None);
        }
        {
            let mut owner = self.owner.lock().await;
            owner.bind_scope(scope)?;
            if owner.is_retired() {
                return Ok(None);
            }
            owner.check_pick_capacity()?;
        }
        if !current().await || !super::attachment_handoff::live(&scope) {
            return Ok(None);
        }
        let Some(item) = select().await else {
            if !current().await || !super::attachment_handoff::live(&scope) {
                return Err(BridgeReadError::StaleEpoch);
            }
            return Ok(None);
        };
        let (admission, live) = {
            let mut owner = self.owner.lock().await;
            let live = current().await && super::attachment_handoff::live(&scope);
            (owner.admit(&item, live), live && !owner.is_retired())
        };
        match admission {
            super::attachment_handoff::Admission::Accepted => Ok(Some(item)),
            super::attachment_handoff::Admission::Duplicate => Ok(None),
            super::attachment_handoff::Admission::Rejected(error) => {
                if let Some(token) = item.token.filter(|token| !token.is_empty()) {
                    super::attachment_handoff::enqueue(scope, vec![token], Box::new(discard), None)
                        .await?;
                }
                if live && current().await && super::attachment_handoff::live(&scope) {
                    Err(error)
                } else {
                    Ok(None)
                }
            }
        }
    }

    pub async fn remove(
        &self,
        token: String,
        discard: impl Fn(Vec<String>) -> DartFnFuture<bool>,
    ) -> Result<bool, BridgeReadError> {
        let mut owner = self.owner.lock().await;
        if !owner.owns(&token) {
            return Ok(false);
        }
        if !owner.has_live_session() {
            return Err(BridgeReadError::StaleEpoch);
        }
        let discarded = discard(vec![token.clone()]).await;
        if discarded {
            owner.transfer(&token);
        }
        if !owner.has_live_session() {
            return Err(BridgeReadError::StaleEpoch);
        }
        if !discarded {
            return Err(BridgeReadError::StorageUnavailable);
        }
        Ok(true)
    }

    pub async fn close(
        &self,
        scope: BridgeAttachmentRetirementScope,
        consumed: bool,
        discard: impl Fn(Vec<String>) -> DartFnFuture<bool> + Send + Sync + 'static,
        close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
    ) -> Result<(), BridgeReadError> {
        let retirement = {
            let mut owner = self.owner.lock().await;
            owner.bind_scope(scope)?;
            owner
                .retire(consumed)
                .map(|tokens| (tokens, owner.scope_close.take()))
        };
        if let Some((tokens, scope_close)) = retirement {
            super::attachment_handoff::enqueue(
                scope,
                tokens,
                Box::new(discard),
                scope_close.or_else(|| Some(Box::new(close))),
            )
            .await?;
        }
        Ok(())
    }
}
/// Current save metadata from the exact existing writer; performs no FD IO.
pub(crate) fn query_save_state(
    request: BridgeSafeSaveRequest,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::query_save_state_typed(&request)
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = request;
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeCredentialPreparationError {
    Dirty,
    Uncertain,
    StateUnavailable,
    ExternalModification,
    AuthorizationUnconfirmed,
    ScopeUnavailable,
}

#[allow(clippy::too_many_arguments)]
pub async fn prepare_credential_change(
    scope: BridgeAttachmentRetirementScope,
    selection: Option<String>,
    select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
    adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
    close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
    open: impl Fn(u32) -> DartFnFuture<BridgeSaveScopeReply>,
    close: impl Fn(u32) -> DartFnFuture<bool> + Send + Sync + 'static,
    save: impl Fn(u64) -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<Option<BridgeSaveState>, BridgeCredentialPreparationError> {
    use BridgeCredentialPreparationError as Error;
    use BridgeWorkspaceGrantError as GrantError;
    let (host, session, epoch) = (scope.host, scope.session, scope.epoch);
    if !is_current().await {
        return Ok(None);
    }
    if session_save_conflicted(host, session, epoch).map_err(|_| Error::StateUnavailable)? {
        return Err(Error::ExternalModification);
    }
    let inspect =
        || query_session_write_state(host, session, epoch).map_err(|_| Error::StateUnavailable);
    let before = inspect()?;
    if before.needs_recovery {
        return Err(Error::Uncertain);
    }
    if !before.can_save {
        if !before
            .read_only_reasons
            .contains(&BridgeReadOnlyReason::WritePermissionRequired)
        {
            return Err(Error::StateUnavailable);
        }
        if selection.is_none() {
            return Ok(None);
        }
        if let Some(code) = super::save_handoff::renew_writer(
            selection,
            BridgeEditingSessionIdentity {
                host,
                session,
                epoch,
            },
            before.revision,
            select_grant,
            adopt_grant,
            close_grant,
            &is_current,
        )
        .await
        {
            return match super::save_handoff::grant_error(&code) {
                GrantError::Denied | GrantError::Revoked => Ok(None),
                GrantError::ExternalModification => Err(Error::ExternalModification),
                GrantError::Recovery => Err(Error::Uncertain),
                GrantError::Uncertain => Err(Error::AuthorizationUnconfirmed),
                GrantError::Unavailable => Err(Error::ScopeUnavailable),
                GrantError::Conflict => Err(Error::StateUnavailable),
            };
        }
        if !is_current().await {
            return Ok(None);
        }
        let after = inspect()?;
        if after.needs_recovery {
            return Err(Error::Uncertain);
        }
        if !after.can_save || after.revision != before.revision {
            return Err(Error::StateUnavailable);
        }
    }
    let next_read = std::sync::atomic::AtomicU32::new(0);
    let close = std::sync::Arc::new(close);
    let read = || {
        let ticket = next_read.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        super::save_handoff::credential_save_state(
            scope,
            before.revision,
            ticket,
            &open,
            close.clone(),
            &is_current,
        )
    };
    let prepared =
        super::save_handoff::prepare_credentials(epoch, before.revision, read, save, &is_current)
            .await?;
    let Some(prepared) = prepared else {
        return Ok(None);
    };
    if !is_current().await {
        return Ok(None);
    }
    let confirmed = inspect()?;
    if confirmed.needs_recovery {
        return Err(Error::Uncertain);
    }
    if !confirmed.can_save
        || confirmed.dirty
        || prepared.epoch != epoch
        || prepared.revision != before.revision
        || confirmed.revision != before.revision
    {
        return Err(Error::StateUnavailable);
    }
    Ok(Some(prepared))
}

/// Stage a pure master password only after creating a mandatory protection
/// point. The shared save flow persists the accepted candidate revision.
pub fn change_master_password(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    new_password: String,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    let new_password = zeroize::Zeroizing::new(new_password);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::mutation_admission::change_master_password(
                &request,
                expected_revision,
                new_password.as_str(),
                &policy,
            )
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected_revision, new_password, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

/// Normal safe save, including Rust-owned daily backup admission. High-risk
/// mutations keep their separate mandatory snapshot transaction.
pub fn safe_save(
    request: BridgeSafeSaveRequest,
    policy: BridgeSafeSavePolicy,
    expected_revision: u64,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            let owner = crate::hosts().get(request.host_handle)?;
            let token = vault_application::SessionToken {
                handle: request.session_handle,
                epoch: request.epoch,
            };
            crate::safe_save_flow::require_no_source_conflict(&owner, token)?;
            #[cfg(target_os = "macos")]
            let result = super::local::safe_save_typed(&request, &policy, expected_revision);
            if matches!(result, Err(super::Status::ExternalModification)) {
                let _ = owner.record_save_conflict(token);
            }
            result
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, policy, expected_revision);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn run_save_state(
    epoch: u64,
    action: impl FnOnce() -> Result<vault_application::save::SaveStatus, super::Status>,
) -> Result<BridgeSaveState, BridgeSaveError> {
    let mut output = None;
    let code = super::guard(|| {
        let state = action()?;
        use vault_application::save::SavePhase;
        let phase = match state.phase {
            SavePhase::Clean => BridgeSavePhase::Clean,
            SavePhase::Dirty => BridgeSavePhase::Dirty,
            SavePhase::Encoding => BridgeSavePhase::Encoding,
            SavePhase::Prepared => BridgeSavePhase::Prepared,
            SavePhase::Saving => BridgeSavePhase::Saving,
            SavePhase::Conflict => BridgeSavePhase::Conflict,
            SavePhase::RecoveryRequired => BridgeSavePhase::RecoveryRequired,
            SavePhase::Uncertain => BridgeSavePhase::Uncertain,
            SavePhase::ReopenRequired => BridgeSavePhase::ReopenRequired,
        };
        output = Some(BridgeSaveState {
            epoch,
            revision: state.revision,
            saved_revision: state.saved_revision,
            phase,
        });
        Ok(())
    });
    if code == 0 {
        output.ok_or(BridgeSaveError::Internal)
    } else {
        Err(save_error_from_code(code))
    }
}
pub(crate) fn save_error_from_code(code: u32) -> BridgeSaveError {
    match code {
        1 => BridgeSaveError::InvalidArgument,
        2 => BridgeSaveError::InvalidHandle,
        3 => BridgeSaveError::Locked,
        4 => BridgeSaveError::StaleEpoch,
        7 => BridgeSaveError::UnsupportedFormat,
        9 => BridgeSaveError::ResourceLimit,
        10 => BridgeSaveError::Conflict,
        11 => BridgeSaveError::NotFound,
        13 => BridgeSaveError::StorageUnavailable,
        14 => BridgeSaveError::RecoveryRequired,
        15 => BridgeSaveError::CommitUncertain,
        16 => BridgeSaveError::BackupFailed,
        17 => BridgeSaveError::ExternalModification,
        _ => BridgeSaveError::Internal,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeStructuralHistoryDirection {
    Undo,
    Redo,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeStructuralHistoryBlocked {
    None,
    UnsavedChanges,
    CommitUncertain,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeStructuralActionKind {
    EntryMove,
    EntryTags,
    EntryTrash,
    EntryRestore,
    EntryCopy,
    GroupCreate,
    GroupRename,
    GroupMove,
    GroupTrash,
    GroupRestore,
    Batch,
}
pub struct BridgeStructuralHistory {
    pub binding: u64,
    pub scope: BridgeSafeSaveRequest,
    pub revision: u64,
    pub saved_revision: u64,
    pub cursor: u64,
    pub can_undo: bool,
    pub can_redo: bool,
    pub pending: bool,
    pub undo_kind: Option<BridgeStructuralActionKind>,
    pub redo_kind: Option<BridgeStructuralActionKind>,
    pub undo_count: u32,
    pub redo_count: u32,
    pub blocked: BridgeStructuralHistoryBlocked,
}

/// A recycle notice can only expose the inverse of its own saved entry move.
#[flutter_rust_bridge::frb(sync)]
pub fn recycle_notice_can_undo(
    history: BridgeStructuralHistory,
    session: BridgeEditingSessionIdentity,
    saved_revision: u64,
) -> bool {
    history.scope.host_handle == session.host
        && history.scope.session_handle == session.session
        && history.scope.epoch == session.epoch
        && history.saved_revision == saved_revision
        && history.revision == saved_revision
        && !history.pending
        && history.can_undo
        && matches!(
            history.undo_kind,
            Some(BridgeStructuralActionKind::EntryTrash)
        )
}

#[cfg(all(target_os = "macos", feature = "local-product"))]
fn structural_history_blocked(
    state: &vault_application::save::StructuralHistoryState,
) -> BridgeStructuralHistoryBlocked {
    use vault_application::save::SavePhase;
    if state.phase == SavePhase::Uncertain {
        BridgeStructuralHistoryBlocked::CommitUncertain
    } else if state.phase != SavePhase::Clean
        || state.pending
        || state.revision != state.saved_revision
    {
        BridgeStructuralHistoryBlocked::UnsavedChanges
    } else {
        BridgeStructuralHistoryBlocked::None
    }
}
pub(crate) fn query_structural_history(
    request: BridgeSafeSaveRequest,
) -> Result<BridgeStructuralHistory, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        let mut output = None;
        let code = super::guard(|| {
            #[cfg(target_os = "macos")]
            let state = super::local::query_structural_history_typed(&request)?;
            use vault_domain::structural_undo::StructuralActionKind as Kind;
            let project = |kind| match kind {
                Kind::EntryMove => BridgeStructuralActionKind::EntryMove,
                Kind::EntryTags => BridgeStructuralActionKind::EntryTags,
                Kind::EntryTrash => BridgeStructuralActionKind::EntryTrash,
                Kind::EntryRestore => BridgeStructuralActionKind::EntryRestore,
                Kind::EntryCopy => BridgeStructuralActionKind::EntryCopy,
                Kind::GroupCreate => BridgeStructuralActionKind::GroupCreate,
                Kind::GroupRename => BridgeStructuralActionKind::GroupRename,
                Kind::GroupMove => BridgeStructuralActionKind::GroupMove,
                Kind::GroupTrash => BridgeStructuralActionKind::GroupTrash,
                Kind::GroupRestore => BridgeStructuralActionKind::GroupRestore,
                Kind::Batch => BridgeStructuralActionKind::Batch,
            };
            let blocked = structural_history_blocked(&state);
            output = Some(BridgeStructuralHistory {
                binding: state.binding,
                scope: request,
                revision: state.revision,
                saved_revision: state.saved_revision,
                cursor: state.cursor,
                can_undo: state.can_undo,
                can_redo: state.can_redo,
                pending: state.pending,
                undo_kind: state.undo_kind.map(project),
                redo_kind: state.redo_kind.map(project),
                undo_count: state.undo_count,
                redo_count: state.redo_count,
                blocked,
            });
            Ok(())
        });
        if code == 0 {
            output.ok_or(BridgeSaveError::Internal)
        } else {
            Err(save_error_from_code(code))
        }
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = request;
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
pub(crate) fn execute_structural_history(
    request: BridgeSafeSaveRequest,
    expected: &BridgeStructuralHistory,
    direction: BridgeStructuralHistoryDirection,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    // Renewing the OS grant can replace its registration without changing
    // the Core session, writer binding or history cursor.
    let original = &expected.scope;
    if (request.host_handle, request.session_handle, request.epoch)
        != (
            original.host_handle,
            original.session_handle,
            original.epoch,
        )
    {
        return Err(BridgeSaveError::StaleEpoch);
    }
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::mutation_admission::execute_structural_history(
                &request,
                expected.binding,
                expected.revision,
                expected.cursor,
                direction,
                &policy,
            )
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected, direction, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeEntryMutationKind {
    Copy,
    Move,
    AddTags,
    RemoveTags,
    Trash,
    Restore,
    Delete,
}
pub struct BridgeEntryMutation {
    pub kind: BridgeEntryMutationKind,
    pub id: String,
    pub target_group: Option<String>,
    pub tags: Vec<String>,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeGroupMutationKind {
    Create,
    Rename,
    Move,
    Trash,
    Restore,
    Delete,
}
pub struct BridgeGroupMutation {
    pub kind: BridgeGroupMutationKind,
    pub id: Option<String>,
    pub parent: Option<String>,
    pub name: Option<String>,
}

pub enum BridgeGroupNameCheck {
    Valid,
    Missing,
    TooLong,
    Invalid,
}

#[flutter_rust_bridge::frb(sync)]
pub fn check_group_name(name: String) -> BridgeGroupNameCheck {
    use vault_domain::group_edit::NameCheck;
    match vault_domain::group_edit::check_name(&name) {
        NameCheck::Valid => BridgeGroupNameCheck::Valid,
        NameCheck::Required => BridgeGroupNameCheck::Missing,
        NameCheck::TooLong => BridgeGroupNameCheck::TooLong,
        NameCheck::Invalid => BridgeGroupNameCheck::Invalid,
    }
}

#[flutter_rust_bridge::frb(unignore)]
pub struct BridgeVaultMetadataMutation {
    pub name: Option<String>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_bin_enabled: Option<bool>,
    pub confirm_history_pruning: bool,
}

pub enum BridgeVaultSettingsLimitMode {
    Keep,
    Limited,
    Unlimited,
}

pub struct BridgeVaultSettingsLimit {
    pub mode: BridgeVaultSettingsLimitMode,
    pub text: String,
}

pub enum BridgeVaultSettingsSizeUnit {
    Bytes,
    Kibibytes,
    Mebibytes,
}

pub struct BridgeVaultSettingsInput {
    pub name: String,
    pub history_items: BridgeVaultSettingsLimit,
    pub history_size: BridgeVaultSettingsLimit,
    pub size_unit: BridgeVaultSettingsSizeUnit,
    pub recycle_bin_enabled: Option<bool>,
}

pub struct BridgeVaultSettingsUpdate {
    pub input: BridgeVaultSettingsInput,
    pub confirm_history_pruning: bool,
}

pub enum BridgeVaultSettingsDecision {
    Invalid,
    Unchanged,
    Ready,
    ConfirmHistory,
}

pub fn plan_vault_settings_change(
    scope: BridgeAttachmentRetirementScope,
    revision: u64,
    input: BridgeVaultSettingsInput,
) -> Result<BridgeVaultSettingsDecision, BridgeReadError> {
    use BridgeVaultSettingsDecision as Decision;
    Ok(
        match super::vault_settings::plan(scope, revision, &input)? {
            super::vault_settings::Plan::Invalid => Decision::Invalid,
            super::vault_settings::Plan::Unchanged => Decision::Unchanged,
            super::vault_settings::Plan::Ready(change) if change.confirm_history_pruning => {
                Decision::ConfirmHistory
            }
            super::vault_settings::Plan::Ready(_) => Decision::Ready,
        },
    )
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeEntryContentMutationKind {
    RestoreHistory,
    DeleteHistory,
    RemoveAttachment,
}
pub struct BridgeEntryContentMutation {
    pub kind: BridgeEntryContentMutationKind,
    pub id: String,
    pub index: Option<u64>,
    pub name: Option<String>,
}
pub fn mutate_entries(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    operations: Vec<BridgeEntryMutation>,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::typed_mutations::mutate_entries_typed(
                &request,
                expected_revision,
                &operations,
                &policy,
            )
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected_revision, operations, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

pub enum BridgeGroupOperation {
    Move,
    Trash,
    Restore,
    Delete,
    EmptyRecycleBin,
}

#[flutter_rust_bridge::frb(sync)]
pub fn group_operation_allowed(
    operation: BridgeGroupOperation,
    root: bool,
    recycle_bin: bool,
    recycled: bool,
) -> bool {
    match operation {
        BridgeGroupOperation::EmptyRecycleBin => recycle_bin,
        _ if root || recycle_bin => false,
        BridgeGroupOperation::Move | BridgeGroupOperation::Trash => !recycled,
        BridgeGroupOperation::Restore | BridgeGroupOperation::Delete => recycled,
    }
}

pub struct BridgeMoveGroup {
    pub id: String,
    pub parent: Option<String>,
    pub recycled: bool,
    pub recycle_bin: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn entry_move_targets(
    current_group: Option<String>,
    groups: Vec<BridgeMoveGroup>,
) -> Vec<String> {
    let current_group = current_group.as_deref();
    let source_recycled = groups.iter().any(|group| {
        current_group == Some(group.id.as_str()) && (group.recycled || group.recycle_bin)
    });
    groups
        .into_iter()
        .filter(|group| {
            vault_domain::validate_move(
                vault_domain::MoveSource::Entry {
                    parent: current_group,
                },
                group.id.as_str(),
                source_recycled,
                group.recycled || group.recycle_bin,
                false,
            )
            .is_ok()
        })
        .map(|group| group.id)
        .collect()
}

#[flutter_rust_bridge::frb(sync)]
pub fn group_move_targets(id: String, groups: Vec<BridgeMoveGroup>) -> Vec<String> {
    use std::collections::{HashMap, HashSet};
    let groups: HashMap<_, _> = groups
        .iter()
        .map(|group| (group.id.as_str(), group))
        .collect();
    let Some(source) = groups.get(id.as_str()) else {
        return Vec::new();
    };
    let mut valid = HashMap::new();
    let mut targets = Vec::new();
    for target in groups.values() {
        let mut path = HashSet::new();
        let mut next = target.id.as_str();
        let allowed = loop {
            if next == id || !path.insert(next) {
                break false;
            }
            if let Some(&allowed) = valid.get(next) {
                break allowed;
            }
            let Some(group) = groups.get(next) else {
                break false;
            };
            if group.recycled || group.recycle_bin {
                break false;
            }
            match group.parent.as_deref() {
                Some(parent) => next = parent,
                None => break true,
            }
        };
        valid.extend(path.into_iter().map(|node| (node, allowed)));
        if vault_domain::validate_move(
            vault_domain::MoveSource::Group {
                parent: source.parent.as_deref(),
            },
            target.id.as_str(),
            source.recycled || source.recycle_bin,
            target.recycled || target.recycle_bin,
            !allowed,
        )
        .is_ok()
        {
            targets.push(target.id.clone())
        }
    }
    targets
}

#[cfg(test)]
#[test]
fn projected_group_move_targets_reject_protected_sources_and_destination_ancestors() {
    let groups = || {
        [
            ("root", None, false, false),
            ("source", Some("root"), false, false),
            ("child", Some("source"), false, false),
            ("valid", Some("root"), false, false),
            ("recycle", Some("root"), false, true),
            ("recycled", Some("recycle"), true, false),
            ("partial", Some("recycled"), false, false),
        ]
        .into_iter()
        .map(|(id, parent, recycled, recycle_bin)| BridgeMoveGroup {
            id: id.into(),
            parent: parent.map(str::to_owned),
            recycled,
            recycle_bin,
        })
        .collect()
    };
    for source in ["root", "recycle", "recycled"] {
        assert!(group_move_targets(source.into(), groups()).is_empty());
    }
    assert_eq!(group_move_targets("source".into(), groups()), ["valid"]);
    assert!(entry_move_targets(Some("recycled".into()), groups()).is_empty());
    let targets = entry_move_targets(Some("source".into()), groups());
    assert!(targets.iter().any(|id| id == "valid"));
    assert!(!targets.iter().any(|id| id == "source" || id == "recycle"));
}

pub fn mutate_group(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    mutation: BridgeGroupMutation,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::typed_mutations::mutate_group_typed(
                &request,
                expected_revision,
                &mutation,
                &policy,
            )
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected_revision, mutation, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

pub(crate) fn mutate_metadata(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    mutation: BridgeVaultMetadataMutation,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::typed_mutations::mutate_metadata_typed(
                &request,
                expected_revision,
                &mutation,
                &policy,
            )
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected_revision, mutation, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

pub fn mutate_entry_content(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    mutation: BridgeEntryContentMutation,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::typed_mutations::mutate_entry_content_typed(
                &request,
                expected_revision,
                &mutation,
                &policy,
            )
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected_revision, mutation, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

pub(crate) fn empty_recycle_bin(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::typed_mutations::empty_recycle_bin_typed(&request, expected_revision, &policy)
        })
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (request, expected_revision, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
#[derive(Clone, serde::Serialize, serde::Deserialize, PartialEq, Eq)]
#[serde(default, rename_all = "camelCase")]
pub struct BridgeAppPreferences {
    pub appearance: String,
    pub list_density: String,
    pub idle_minutes: u32,
    pub clipboard_seconds: u32,
    pub restore_recent_vault: bool,
    pub restore_navigation: bool,
    pub backup_enabled: bool,
    pub backup_limit: u32,
}

#[allow(dead_code)] // Fields are read by Dart through the generated bridge.
pub struct BridgeAppPreferencesUpdate {
    pub value: BridgeAppPreferences,
    pub clear_clipboard: bool,
    pub clear_legacy_navigation: bool,
}

pub async fn read_application_save_policy(
    directory: String,
) -> Result<BridgeSafeSavePolicy, BridgeReadError> {
    super::app_preferences::read_save_policy(std::path::Path::new(&directory))
}

pub struct BridgePreferenceSnapshot {
    pub value: BridgeAppPreferences,
    pub confirmed: bool,
}

#[derive(Clone, Copy)]
pub enum BridgePreferenceReadPurpose {
    Startup,
    Clipboard,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgePreferenceEffect {
    ClearClipboard,
    Publish,
    ClearLegacyNavigation,
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgePreferencePresentation {
    state: futures::lock::Mutex<super::app_preferences::Presentation>,
}

impl BridgePreferencePresentation {
    #[flutter_rust_bridge::frb(sync)]
    pub fn create() -> Self {
        Self {
            state: Default::default(),
        }
    }

    pub async fn read(
        &self,
        directory: String,
        purpose: BridgePreferenceReadPurpose,
        legacy: impl Fn() -> DartFnFuture<Option<String>>,
        apply: impl Fn(BridgePreferenceEffect, BridgeAppPreferences) -> DartFnFuture<bool>
        + Send
        + Sync
        + 'static,
        manages_clipboard: bool,
        presents_preferences: bool,
        has_legacy_navigation: bool,
    ) -> Result<BridgePreferenceSnapshot, BridgeReadError> {
        let mut effects = super::app_preferences::COMMANDS.lock().await;
        let mut presentation = self.state.lock().await;
        let directory = std::path::Path::new(&directory);
        super::app_preferences::ensure_loaded(directory, legacy).await?;
        let apply: super::app_preferences::ApplyEffect = std::sync::Arc::new(apply);
        let snapshot = presentation
            .flush(
                directory,
                &mut effects,
                |effect, value| apply(effect, value),
                manages_clipboard,
                presents_preferences,
                has_legacy_navigation,
            )
            .await;
        if let Some(task) = effects.resume_after_reply(
            directory.to_owned(),
            presentation.clone(),
            apply,
            manages_clipboard,
            presents_preferences,
            has_legacy_navigation,
        ) {
            std::mem::drop(flutter_rust_bridge::spawn(task));
        }
        snapshot?.for_read(purpose)
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn write(
        &self,
        directory: String,
        value: BridgeAppPreferences,
        settings: Option<BridgePreferenceWriteIdentity>,
        committed: impl Fn() -> DartFnFuture<()>,
        apply: impl Fn(BridgePreferenceEffect, BridgeAppPreferences) -> DartFnFuture<bool>
        + Send
        + Sync
        + 'static,
        manages_clipboard: bool,
        presents_preferences: bool,
        has_legacy_navigation: bool,
    ) -> Result<BridgeAppPreferences, BridgeReadError> {
        let mut effects = super::app_preferences::COMMANDS.lock().await;
        let mut presentation = self.state.lock().await;
        let directory = std::path::Path::new(&directory);
        let apply: super::app_preferences::ApplyEffect = std::sync::Arc::new(apply);
        let result = presentation
            .write(
                directory,
                &mut effects,
                value,
                settings.as_ref(),
                committed,
                |effect, value| apply(effect, value),
                manages_clipboard,
                presents_preferences,
                has_legacy_navigation,
            )
            .await;
        if let Some(task) = effects.resume_after_reply(
            directory.to_owned(),
            presentation.clone(),
            apply,
            manages_clipboard,
            presents_preferences,
            has_legacy_navigation,
        ) {
            std::mem::drop(flutter_rust_bridge::spawn(task));
        }
        result
    }
}

#[derive(Clone, serde::Serialize, serde::Deserialize)]
pub struct BridgePaneWidths {
    pub sidebar: f64,
    pub entries: f64,
}

#[derive(serde::Serialize, serde::Deserialize)]
pub struct BridgePaneWidthState {
    pub widths: Option<BridgePaneWidths>,
}

pub async fn workspace_pane_widths(
    directory: String,
    legacy: impl Fn() -> DartFnFuture<Option<String>>,
) -> Result<BridgePaneWidthState, BridgeReadError> {
    super::pane_widths::read_widths(directory.as_ref(), legacy).await
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgePaneWidthWriter(super::pane_widths::WriteOrder);

impl BridgePaneWidthWriter {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self(Default::default())
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn begin(&self) -> Result<u64, BridgeReadError> {
        self.0.begin()
    }

    pub fn write(
        &self,
        directory: String,
        ticket: u64,
        widths: BridgePaneWidths,
    ) -> Result<(), BridgeReadError> {
        self.0.write(directory.as_ref(), ticket, widths)
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecentStartupOutcome {
    Complete,
    Revoked,
    PreferenceUnavailable,
    HistoryUnavailable,
}

async fn run_recent_startup<C, F>(
    preference: impl Fn() -> DartFnFuture<Option<bool>>,
    history: impl Fn() -> DartFnFuture<Option<Vec<String>>>,
    reopen: impl Fn(String) -> DartFnFuture<bool>,
    is_current: C,
) -> BridgeRecentStartupOutcome
where
    C: Fn() -> F,
    F: std::future::Future<Output = bool>,
{
    use BridgeRecentStartupOutcome::*;
    if !is_current().await {
        return Revoked;
    }
    let enabled = preference().await;
    if !is_current().await {
        return Revoked;
    }
    // Listing recent vaults is independent of the automatic reopen setting.
    let history = history().await;
    if !is_current().await {
        return Revoked;
    }
    let Some(history) = history else {
        return HistoryUnavailable;
    };
    let Some(enabled) = enabled else {
        return PreferenceUnavailable;
    };
    if enabled
        && let Some(reference) = history.into_iter().next()
        && !reopen(reference).await
        && !is_current().await
    {
        return Revoked;
    }
    // A confirmed adoption can advance the window operation itself.
    Complete
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeVaultOpenFeedback {
    OperationFailure,
    Unreadable,
    PermissionDenied,
    Missing,
    TooLarge,
    InvalidFormat,
    UnsupportedFormat,
    Changed,
}

/// Availability observations last for the current workspace. The persistent
/// recent list remains the source for membership and identity.
#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeRecentOpenState {
    snapshot: std::sync::Mutex<RecentOpenSnapshot>,
}

struct RecentOpenSnapshot {
    references: std::collections::BTreeMap<String, String>,
    unavailable: std::collections::BTreeSet<String>,
}

impl BridgeRecentOpenState {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self {
            snapshot: std::sync::Mutex::new(RecentOpenSnapshot {
                references: Default::default(),
                unavailable: Default::default(),
            }),
        }
    }

    fn replace_references(&self, references: Vec<String>) -> Vec<String> {
        let ids: Vec<_> = references
            .iter()
            .map(|reference| super::recent_vaults::reference_id(reference))
            .collect();
        let references: std::collections::BTreeMap<_, _> =
            ids.iter().cloned().zip(references).collect();
        let mut snapshot = self.snapshot.lock().unwrap_or_else(|e| e.into_inner());
        snapshot
            .unavailable
            .retain(|id| references.contains_key(id));
        snapshot.references = references;
        ids
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn reference(&self, id: String) -> Option<String> {
        self.snapshot
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .references
            .get(&id)
            .cloned()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn unavailable(&self) -> Vec<String> {
        self.snapshot
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .unavailable
            .iter()
            .cloned()
            .collect()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn opened(&self, id: String) {
        self.snapshot
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .unavailable
            .remove(&id);
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn failed(
        &self,
        id: Option<String>,
        selection_started: bool,
        startup: bool,
        code: Option<String>,
        reason: Option<String>,
        access_expired: bool,
    ) -> BridgeVaultOpenFeedback {
        use BridgeVaultOpenFeedback::*;
        if !selection_started {
            return OperationFailure;
        }
        let feedback = match code.as_deref() {
            Some("core_6") => InvalidFormat,
            Some("core_7") => UnsupportedFormat,
            Some("core_9") => TooLarge,
            Some("file_access") => match reason.as_deref() {
                Some("permissionDenied") => PermissionDenied,
                Some("notFound") => Missing,
                Some("resourceLimit") => TooLarge,
                Some("conflict") => Changed,
                _ => Unreadable,
            },
            _ => OperationFailure,
        };
        if let Some(id) = id
            && (matches!(feedback, InvalidFormat | UnsupportedFormat) || access_expired)
        {
            let mut snapshot = self.snapshot.lock().unwrap_or_else(|e| e.into_inner());
            if snapshot.references.contains_key(&id) {
                snapshot.unavailable.insert(id);
            }
        }
        if startup { OperationFailure } else { feedback }
    }
}

/// Public metadata and an opaque host file-access reference. No vault secrets.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize)]
pub struct BridgeRecentVault {
    pub reference: String,
    pub filename: String,
    pub directory: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub format: Option<String>,
    #[serde(default)]
    pub read_only: bool,
}

pub struct BridgeRecentSource {
    pub host: u64,
    pub source: u64,
    pub reference: Option<String>,
}

pub enum BridgeLegacyReferenceFormat {
    LocalPaths,
    ContentUris,
}

pub async fn import_legacy_file_references(
    format: BridgeLegacyReferenceFormat,
    payload: Option<String>,
    describe: impl Fn(String) -> DartFnFuture<Option<BridgeRecentVault>>,
) -> Result<Vec<BridgeRecentVault>, BridgeReadError> {
    let Some(payload) = payload else {
        return Ok(Vec::new());
    };
    let references = super::recent_vaults::legacy_references(format, &payload)?;
    let mut entries = Vec::with_capacity(references.len());
    for reference in references {
        entries.push(
            describe(reference)
                .await
                .ok_or(BridgeReadError::StorageUnavailable)?,
        );
    }
    Ok(entries)
}

pub async fn read_recent_vault_history(
    directory: String,
    releases_grants: bool,
    legacy: impl Fn() -> DartFnFuture<Option<Vec<BridgeRecentVault>>>,
    release: impl Fn(String) -> DartFnFuture<bool> + Send + 'static,
) -> Result<Vec<BridgeRecentVault>, BridgeReadError> {
    if releases_grants {
        // Listing the current index never needs an old grant's release receipt.
        std::mem::drop(flutter_rust_bridge::spawn(
            super::recent_vaults::retry_available_retirements(directory.clone(), release),
        ));
    }
    super::recent_vaults::read_with_legacy(directory.as_ref(), legacy)
        .await?
        .ok_or(BridgeReadError::StorageUnavailable)
}

pub async fn remove_recent_vault(
    directory: String,
    reference: String,
    releases_grants: bool,
    release: impl Fn(String) -> DartFnFuture<bool> + Send + 'static,
) -> Result<(), BridgeReadError> {
    super::recent_vaults::remove(directory.as_ref(), &reference, releases_grants)?;
    if releases_grants {
        std::mem::drop(flutter_rust_bridge::spawn(
            super::recent_vaults::retry_available_retirements(directory, release),
        ));
    }
    Ok(())
}

pub async fn remember_recent_vault_with_grant(
    directory: String,
    observe_source: impl Fn() -> DartFnFuture<Option<BridgeRecentSource>>,
    releases_grants: bool,
    format: Option<String>,
    legacy: impl Fn() -> DartFnFuture<Option<Vec<BridgeRecentVault>>>,
    identify: impl Fn() -> DartFnFuture<Option<String>>,
    retain: impl Fn(Option<String>) -> DartFnFuture<Option<BridgeRecentVault>>,
    release: impl Fn(String) -> DartFnFuture<bool> + Send + Sync + 'static,
) -> Result<BridgeRecentVault, BridgeReadError> {
    let path = std::path::Path::new(&directory);
    let intent = super::recent_vaults::RememberIntent::begin(path)?;
    let source = super::app_preferences::wait_for_observation(observe_source())
        .await
        .ok_or(BridgeReadError::StorageUnavailable)?;
    // A missing legacy index cannot prevent recording a new usable file.
    super::recent_vaults::read_with_legacy(path, legacy).await?;
    let result = super::recent_vaults::remember_with_grant(
        || async {
            if let Some(reference) = source.as_ref().and_then(|source| source.reference.as_ref()) {
                Some(reference.clone())
            } else if releases_grants {
                identify().await
            } else {
                None
            }
        },
        retain,
        releases_grants,
        format,
        |entry| {
            let Some(source) = source.as_ref() else {
                return Ok(());
            };
            super::recent_vaults::bind_title_source(
                source.host,
                source.source,
                path,
                &entry.reference,
            )
        },
        &intent,
    )
    .await;
    if releases_grants {
        std::mem::drop(flutter_rust_bridge::spawn(
            super::recent_vaults::retry_available_retirements(directory, release),
        ));
    }
    result
}

#[flutter_rust_bridge::frb(sync)]
pub fn document_snapshot_limit() -> u32 {
    vault_application::storage::MAX_SNAPSHOT_BYTES as u32
}

pub struct BridgeClipboardWindow {
    pub not_before: u64,
    pub not_after: u64,
}

#[flutter_rust_bridge::frb(sync)]
pub fn prepare_clipboard_window(
    now: u64,
    lifetime: Option<u32>,
    not_before: Option<u64>,
    not_after: Option<u64>,
) -> Result<BridgeClipboardWindow, BridgeReadError> {
    super::clipboard_policy::prepare(now, lifetime, not_before, not_after)
}

pub enum BridgeEntryTemplate {
    Login,
    SecureNote,
    BankCard,
    Identity,
    Server,
}

pub struct BridgeTemplateField {
    pub name: String,
    pub protected: bool,
}

pub enum BridgeMutationRetryAction {
    Submit,
    PersistAccepted,
    RequireConfirmation,
}

#[flutter_rust_bridge::frb(sync)]
pub fn accepted_mutation_revision(result: BridgeSaveState) -> Option<u64> {
    matches!(result.phase, BridgeSavePhase::Dirty)
        .then_some(result.revision)
        .filter(|revision| *revision > 0 && *revision <= i64::MAX as u64)
}

#[flutter_rust_bridge::frb(unignore)]
pub enum BridgeDraftFieldCheck {
    Keep,
    Omit,
    TitleRequired,
    TooLong,
}

#[flutter_rust_bridge::frb(sync)]
pub fn entry_template_fields(template: BridgeEntryTemplate) -> Vec<BridgeTemplateField> {
    super::interaction_policy::template(template)
}

#[flutter_rust_bridge::frb(sync)]
pub fn sensitive_field_reveal_seconds() -> u32 {
    super::interaction_policy::FIELD_REVEAL_SECONDS
}

#[flutter_rust_bridge::frb(sync)]
pub fn history_field_requires_reveal(name: String, protected: bool) -> bool {
    super::interaction_policy::history_field_requires_reveal(&name, protected)
}

/// Record a protected clipboard write; Rust owns its deadline.
#[flutter_rust_bridge::frb(sync)]
pub fn clipboard_written(token: String, not_after: u64) -> bool {
    super::clipboard_expiry::written(token, not_after)
}

/// Ownership token whose deadline has passed; the UI asks the platform to clear it.
#[flutter_rust_bridge::frb(sync)]
pub fn clipboard_due(now: u64) -> Option<String> {
    super::clipboard_expiry::due(now)
}

/// Seconds until clearing, 0 while the cleared notice shows, None when idle.
#[flutter_rust_bridge::frb(sync)]
pub fn clipboard_remaining(now: u64) -> Option<u64> {
    super::clipboard_expiry::remaining(now)
}

/// The user cleared the clipboard explicitly: end the deadline without a notice.
#[flutter_rust_bridge::frb(sync)]
pub fn clipboard_forget() {
    super::clipboard_expiry::forget()
}

/// Platform result of clearing this token (owned_by_us: it was still ours).
#[flutter_rust_bridge::frb(sync)]
pub fn clipboard_cleared(token: String, owned_by_us: bool, now: u64) {
    super::clipboard_expiry::cleared(&token, owned_by_us, now)
}

#[flutter_rust_bridge::frb(sync)]
pub fn clipboard_accepts_text_bytes(bytes: u32) -> bool {
    bytes as usize <= vault_domain::MAX_INTERACTIVE_FIELD_BYTES
}

#[derive(Clone)]
pub struct BridgeMetadataScope {
    pub host: u64,
    pub session: u64,
    pub epoch: u64,
}

#[derive(serde::Serialize, serde::Deserialize)]
pub struct BridgeFavoriteState {
    pub version: u64,
    pub favorites: Vec<String>,
}

#[derive(Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct BridgeNavigationLocation {
    pub section: String,
    pub group: Option<String>,
}

pub async fn workspace_favorites(
    directory: String,
    scope: BridgeMetadataScope,
    legacy: impl Fn() -> DartFnFuture<Option<String>>,
    toggle: Option<String>,
) -> Result<BridgeFavoriteState, BridgeReadError> {
    super::workspace_metadata::favorite_command(directory.as_ref(), scope, legacy, toggle).await
}

pub async fn restore_workspace_navigation(
    directory: String,
    scope: BridgeMetadataScope,
    legacy: impl Fn() -> DartFnFuture<Option<String>>,
    prepare: impl Fn(BridgeNavigationLocation) -> DartFnFuture<Option<bool>>,
) -> Result<Option<BridgeNavigationLocation>, BridgeReadError> {
    super::workspace_metadata::restore_navigation(directory.as_ref(), scope, legacy, prepare).await
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeNavigationWrite(super::workspace_metadata::NavigationWrite);

#[flutter_rust_bridge::frb(sync)]
pub fn prepare_workspace_navigation(
    scope: BridgeMetadataScope,
    next: BridgeNavigationLocation,
) -> Result<BridgeNavigationWrite, BridgeReadError> {
    super::workspace_metadata::prepare_navigation(scope, next).map(BridgeNavigationWrite)
}

pub fn update_workspace_navigation(
    directory: String,
    intent: &BridgeNavigationWrite,
) -> Result<(), BridgeReadError> {
    super::workspace_metadata::write_navigation(directory.as_ref(), &intent.0)
}

pub fn bridge_abi_version() -> u32 {
    2
}

pub fn host_state_typed(host_handle: u64) -> Result<BridgeHostState, BridgeReadError> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let snapshot = host.host_snapshot().map_err(BridgeReadError::from)?;
    Ok(project_host_state(snapshot))
}

pub enum BridgeSessionConnection {
    Active,
    Retired,
    Interrupted,
}

pub fn probe_vault_session_connection(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
) -> BridgeSessionConnection {
    use BridgeSessionConnection::*;
    use vault_domain::CoreError;
    let token = vault_application::SessionToken {
        handle: session_handle,
        epoch,
    };
    match super::hosts()
        .get(host_handle)
        .and_then(|host| host.session_revision(token))
    {
        Ok(_) => Active,
        Err(CoreError::InvalidHandle | CoreError::Locked | CoreError::StaleEpoch) => Retired,
        Err(_) => Interrupted,
    }
}

pub fn query_entry_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    offset: u64,
    query: BridgeEntryQuery,
) -> Result<BridgeEntryPage, BridgeReadError> {
    entry_page(host_handle, session_handle, epoch, offset, query, None)
}

pub async fn query_favorite_entry_page(
    directory: String,
    scope: BridgeMetadataScope,
    legacy: impl Fn() -> DartFnFuture<Option<String>>,
    offset: u64,
    search: String,
    order: BridgeEntryOrder,
    descending: bool,
) -> Result<BridgeEntryPage, BridgeReadError> {
    super::workspace_metadata::project_favorites(
        directory.as_ref(),
        scope.clone(),
        legacy,
        |favorites| {
            entry_page(
                scope.host,
                scope.session,
                scope.epoch,
                offset,
                BridgeEntryQuery {
                    kind: BridgeEntryQueryKind::All,
                    value: String::new(),
                    workspace: Some(BridgeWorkspaceEntryOptions {
                        search,
                        group: None,
                        tag: None,
                        order,
                        descending,
                    }),
                },
                Some(&favorites.favorites),
            )
        },
    )
    .await
}

pub(crate) fn adjacent_page_offsets(
    offset: u64,
    total: u64,
    limit: u32,
) -> (Option<u64>, Option<u64>) {
    let limit = u64::from(limit);
    let next = offset.saturating_add(limit);
    (
        (offset > 0).then(|| offset.saturating_sub(limit)),
        (next < total).then_some(next),
    )
}

fn entry_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    offset: u64,
    query: BridgeEntryQuery,
    favorites: Option<&[String]>,
) -> Result<BridgeEntryPage, BridgeReadError> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let token = vault_application::SessionToken {
        handle: session_handle,
        epoch,
    };
    use vault_application::workspace_entries::{
        EntryOrder, WorkspaceEntryQuery, title_group, title_key,
    };
    let page = if let Some(options) = query.workspace {
        host.workspace_entries(
            token,
            offset,
            WorkspaceEntryQuery {
                search: &options.search,
                group: options.group.as_deref(),
                tag: options.tag.as_deref(),
                favorites,
                order: match options.order {
                    BridgeEntryOrder::Title => EntryOrder::Title,
                    BridgeEntryOrder::Created => EntryOrder::Created,
                    BridgeEntryOrder::Modified => EntryOrder::Modified,
                },
                descending: options.descending,
            },
        )
    } else {
        match query.kind {
            BridgeEntryQueryKind::All => {
                if !query.value.is_empty() {
                    return Err(BridgeReadError::InvalidArgument);
                }
                host.search(token, "", offset, vault_domain::MAX_PAGE_SIZE)
            }
            BridgeEntryQueryKind::Search => {
                host.search(token, &query.value, offset, vault_domain::MAX_PAGE_SIZE)
            }
            BridgeEntryQueryKind::Group => {
                host.page_in_group(token, &query.value, offset, vault_domain::MAX_PAGE_SIZE)
            }
            BridgeEntryQueryKind::Tag => {
                host.page_by_tag(token, &query.value, offset, vault_domain::MAX_PAGE_SIZE)
            }
        }
    }
    .map_err(BridgeReadError::from)?;
    let (previous_offset, next_offset) =
        adjacent_page_offsets(page.offset, page.total, vault_domain::MAX_PAGE_SIZE);
    Ok(BridgeEntryPage {
        epoch: page.epoch,
        revision: page.revision,
        offset: page.offset,
        total: page.total,
        previous_offset,
        next_offset,
        entries: page
            .entries
            .into_iter()
            .map(|entry| BridgeEntrySummary {
                title_group: Some(title_group(&title_key(entry.title.as_deref())).to_string()),
                id: entry.id,
                title: entry.title,
                username: entry.username,
                icon_index: entry.icon_index,
                entry_type: entry.entry_type,
                created_at: entry.created_at,
                modified_at: entry.modified_at,
                recycle_origin: entry.recycle_origin.map(Into::into),
            })
            .collect(),
    })
}

pub fn query_tag_catalog(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
) -> Result<Vec<String>, BridgeReadError> {
    super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?
        .tag_catalog(vault_application::SessionToken {
            handle: session_handle,
            epoch,
        })
        .map_err(BridgeReadError::from)
}

pub fn query_vault_settings(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
) -> Result<BridgeVaultSettings, BridgeReadError> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let snapshot = host
        .vault_settings(vault_application::SessionToken {
            handle: session_handle,
            epoch,
        })
        .map_err(BridgeReadError::from)?;
    Ok(BridgeVaultSettings {
        epoch: snapshot.epoch,
        revision: snapshot.revision,
        name: snapshot.settings.name,
        history_max_items: snapshot.settings.history_max_items,
        history_max_size: snapshot.settings.history_max_size,
        recycle_bin_enabled: snapshot.settings.recycle_bin_enabled,
        recycle_bin_group: snapshot.settings.recycle_bin_group,
    })
}

pub fn query_entry_detail(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    entry_id: String,
) -> Result<BridgeEntryDetail, BridgeReadError> {
    if entry_id.is_empty() {
        return Err(BridgeReadError::InvalidArgument);
    }
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let detail = host
        .entry_detail(
            vault_application::SessionToken {
                handle: session_handle,
                epoch,
            },
            &entry_id,
        )
        .map_err(BridgeReadError::from)?;
    Ok(BridgeEntryDetail {
        epoch: detail.epoch,
        revision: detail.revision,
        id: detail.id,
        fields: detail
            .fields
            .into_iter()
            .map(|field| BridgeEntryField {
                name: field.name,
                protected: field.protected,
                empty: field.empty,
            })
            .collect(),
        tags: detail.tags,
        content_mutation_allowed: vault_domain::allows_entry_content_mutation(
            detail.location.as_ref(),
        ),
        location: detail.location.map(|location| BridgeEntryLocation {
            group: location.group,
            name: location.name,
            recycled: location.recycled,
            recycle_origin: location.recycle_origin.map(Into::into),
        }),
        icon: detail.icon.map(|icon| match icon {
            vault_domain::EntryIcon::BuiltIn { index } => BridgeEntryIcon {
                kind: BridgeEntryIconKind::BuiltIn,
                index: Some(index),
                base64: None,
            },
            vault_domain::EntryIcon::CustomPng { base64 } => BridgeEntryIcon {
                kind: BridgeEntryIconKind::CustomPng,
                index: None,
                base64: Some(base64),
            },
        }),
    })
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeTrashDisposition {
    Recycle,
    ConfirmPermanentDeletion,
    RecycleDisabled,
}

#[flutter_rust_bridge::frb(unignore)]
pub struct BridgeTrashPlan {
    pub revision: u64,
    pub disposition: BridgeTrashDisposition,
}

pub(crate) fn plan_recycle_trash(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    trash_only: bool,
) -> Result<BridgeTrashPlan, BridgeReadError> {
    use BridgeTrashDisposition::*;
    let token = vault_application::SessionToken {
        handle: session_handle,
        epoch,
    };
    let snapshot = super::hosts().get(host_handle)?.vault_settings(token)?;
    let disposition = match (snapshot.settings.recycle_bin_enabled, trash_only) {
        (Some(false), true) => RecycleDisabled,
        (Some(false), false) => ConfirmPermanentDeletion,
        _ => Recycle,
    };
    Ok(BridgeTrashPlan {
        revision: snapshot.revision,
        disposition,
    })
}

pub struct BridgeRecycleRestoreChoice {
    pub group: Option<String>,
}

#[flutter_rust_bridge::frb(unignore)]
pub struct BridgeRecycleRestorePlan {
    pub choose_destination: bool,
    pub target_group: Option<String>,
    pub path: Option<String>,
    pub root: bool,
}

pub(crate) fn plan_recycle_restore(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    expected_revision: u64,
    id: String,
    group: bool,
    choice: Option<BridgeRecycleRestoreChoice>,
) -> Result<BridgeRecycleRestorePlan, BridgeReadError> {
    use vault_application::recycle_restore::{RestoreChoice, RestorePlan};
    let choice = match choice.as_ref().map(|choice| choice.group.as_deref()) {
        None => RestoreChoice::Unselected,
        Some(None) => RestoreChoice::Root,
        Some(Some(id)) => RestoreChoice::Group(id),
    };
    let host = super::hosts().get(host_handle)?;
    let token = vault_application::SessionToken {
        handle: session_handle,
        epoch,
    };
    let plan = host.plan_recycle_restore(token, expected_revision, &id, group, choice)?;
    let (choose_destination, target_group, path, root) = match plan {
        RestorePlan::Original(path) => (false, None, path, false),
        RestorePlan::ChooseDestination => (true, None, None, false),
        RestorePlan::Explicit { group, path } => {
            let root = path.is_none();
            (false, Some(group), path, root)
        }
    };
    Ok(BridgeRecycleRestorePlan {
        choose_destination,
        target_group,
        path,
        root,
    })
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecycleAction {
    Trash,
    Restore,
    Delete,
    Empty,
}

pub enum BridgeRecycleFailureAction {
    ResolveConflict,
    Stop,
    RetryOperation,
    RetrySave,
}

#[flutter_rust_bridge::frb(sync)]
pub fn recycle_failure_action(
    accepted: bool,
    blocked: bool,
    code: String,
) -> BridgeRecycleFailureAction {
    use BridgeRecycleFailureAction as A;
    let action = save_failure_action(accepted, code.clone(), BridgeSaveFailureContext::Mutation);
    if action == BridgeSaveFailureAction::Conflict {
        return A::ResolveConflict;
    }
    if blocked
        || action == BridgeSaveFailureAction::Stop
        || matches!(code.as_str(), "core_1" | "core_10" | "core_11")
    {
        return A::Stop;
    }
    if accepted {
        A::RetrySave
    } else {
        A::RetryOperation
    }
}

pub struct BridgeRecycleActionPlan {
    pub host: u64,
    pub session: u64,
    pub epoch: u64,
    pub revision: u64,
    pub action: BridgeRecycleAction,
    pub confirm: bool,
    pub bin_disabled: bool,
    pub id: Option<String>,
    pub group: bool,
    pub destination: Option<String>,
    pub restore_path: Option<String>,
    pub restore_root: bool,
    pub recycled_entry_count: Option<u64>,
}

pub enum BridgeRecyclePlanError {
    Disabled,
    Conflict,
    Stale,
    Unavailable,
    ExternalModification,
    RecoveryRequired,
}

impl From<BridgeReadError> for BridgeRecyclePlanError {
    fn from(value: BridgeReadError) -> Self {
        match value {
            BridgeReadError::Conflict => Self::Conflict,
            BridgeReadError::RecoveryRequired => Self::RecoveryRequired,
            BridgeReadError::Locked
            | BridgeReadError::InvalidHandle
            | BridgeReadError::StaleEpoch => Self::Stale,
            _ => Self::Unavailable,
        }
    }
}

#[allow(clippy::too_many_arguments)]
pub async fn prepare_recycle_action(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    expected_revision: u64,
    action: BridgeRecycleAction,
    id: Option<String>,
    group: bool,
    trash_only: bool,
    choose: impl Fn(u64) -> DartFnFuture<Option<BridgeRecycleRestoreChoice>>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<Option<BridgeRecycleActionPlan>, BridgeRecyclePlanError> {
    use BridgeRecycleAction::*;
    if !is_current().await {
        return Ok(None);
    }
    if action != Empty
        && id
            .as_ref()
            .is_none_or(|id| id.is_empty() || id.len() > 256 || id.contains('\0'))
        || trash_only && (group || action != Trash)
    {
        return Err(BridgeRecyclePlanError::Unavailable);
    }
    use BridgeRecyclePlanError as PlanError;
    // Bind confirmation to the observed revision without acquiring write access.
    let clean_revision = || {
        let state = query_session_write_state(host_handle, session_handle, epoch)?;
        if state.needs_recovery {
            return Err(PlanError::RecoveryRequired);
        }
        if session_save_conflicted(host_handle, session_handle, epoch)? {
            return Err(PlanError::ExternalModification);
        }
        if state.dirty {
            return Err(PlanError::Conflict);
        }
        Ok(state.revision)
    };
    let revision = clean_revision()?;
    if revision != expected_revision {
        return Err(PlanError::Conflict);
    }
    let mut effective = action;
    if action == Trash {
        let plan = plan_recycle_trash(host_handle, session_handle, epoch, trash_only)?;
        if plan.revision != revision {
            return Err(PlanError::Conflict);
        }
        match plan.disposition {
            BridgeTrashDisposition::RecycleDisabled => return Err(PlanError::Disabled),
            BridgeTrashDisposition::ConfirmPermanentDeletion => effective = Delete,
            BridgeTrashDisposition::Recycle => (),
        }
    }
    let mut restore_path = None;
    let mut restore_root = false;
    let mut destination = None;
    if effective == Restore {
        let plan = |choice| {
            plan_recycle_restore(
                host_handle,
                session_handle,
                epoch,
                revision,
                id.clone().ok_or(BridgeReadError::InvalidArgument)?,
                group,
                choice,
            )
        };
        let mut restore = plan(None)?;
        if restore.choose_destination {
            if !is_current().await {
                return Ok(None);
            }
            if clean_revision()? != revision {
                return Err(PlanError::Conflict);
            }
            let choice = choose(revision).await;
            if !is_current().await {
                return Ok(None);
            }
            if clean_revision()? != revision {
                return Err(PlanError::Conflict);
            }
            let Some(choice) = choice else {
                return Ok(None);
            };
            restore = plan(Some(choice))?;
        }
        restore_path = restore.path;
        restore_root = restore.root;
        destination = restore.target_group;
    }
    if !is_current().await {
        return Ok(None);
    }
    if clean_revision()? != revision {
        return Err(PlanError::Conflict);
    }
    let mut plan = BridgeRecycleActionPlan {
        host: host_handle,
        session: session_handle,
        epoch,
        revision,
        action: effective,
        confirm: matches!(effective, Delete | Empty) || group && effective == Trash,
        bin_disabled: effective == Delete && action == Trash,
        id,
        group,
        destination,
        restore_root,
        restore_path,
        recycled_entry_count: None,
    };
    plan.recycled_entry_count =
        validate_recycle_plan_target(&plan).map_err(BridgeReadError::from)?;
    Ok(Some(plan))
}

fn validate_recycle_plan_target(
    plan: &BridgeRecycleActionPlan,
) -> Result<Option<u64>, vault_domain::CoreError> {
    use BridgeRecycleAction::*;
    use vault_domain::{CoreError, RecycleRemoval, RecycleRestore};

    let host = crate::hosts().get(plan.host)?;
    let token = vault_application::SessionToken {
        handle: plan.session,
        epoch: plan.epoch,
    };
    if plan.action == Empty {
        return host
            .clearable_recycle_entry_count(token, plan.revision)
            .map(Some);
    }
    let id = plan.id.as_deref().ok_or(CoreError::InvalidArgument)?;
    match plan.action {
        Trash | Delete => {
            if plan.destination.is_some() {
                return Err(CoreError::InvalidArgument);
            }
            host.validate_recycle_removals(
                token,
                Some(plan.revision),
                &[RecycleRemoval {
                    id,
                    group: plan.group,
                    permanent: plan.action == Delete,
                }],
            )?;
        }
        Restore => {
            host.validate_recycle_restores(
                token,
                Some(plan.revision),
                &[RecycleRestore {
                    id,
                    group: plan.group,
                    destination: plan.destination.as_deref(),
                }],
            )?;
        }
        Empty => unreachable!(),
    }
    Ok(None)
}

pub(crate) fn revalidate_recycle_plan(
    plan: &BridgeRecycleActionPlan,
) -> Result<(), BridgeSaveError> {
    validate_recycle_plan_target(plan)
        .map(|_| ())
        .map_err(|error| save_error_from_code(super::Status::from(error) as u32))
}

pub(crate) fn apply_recycle_action(
    request: BridgeSafeSaveRequest,
    plan: BridgeRecycleActionPlan,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    use BridgeRecycleAction::*;
    if (request.host_handle, request.session_handle, request.epoch)
        != (plan.host, plan.session, plan.epoch)
    {
        return Err(BridgeSaveError::StaleEpoch);
    }
    revalidate_recycle_plan(&plan)?;
    if plan.action == Empty {
        return empty_recycle_bin(request, plan.revision, policy);
    }
    let id = plan.id.ok_or(BridgeSaveError::InvalidArgument)?;
    if plan.group {
        let kind = match plan.action {
            Trash => BridgeGroupMutationKind::Trash,
            Restore => BridgeGroupMutationKind::Restore,
            Delete => BridgeGroupMutationKind::Delete,
            Empty => unreachable!(),
        };
        mutate_group(
            request,
            plan.revision,
            BridgeGroupMutation {
                kind,
                id: Some(id),
                parent: plan.destination,
                name: None,
            },
            policy,
        )
    } else {
        let kind = match plan.action {
            Trash => BridgeEntryMutationKind::Trash,
            Restore => BridgeEntryMutationKind::Restore,
            Delete => BridgeEntryMutationKind::Delete,
            Empty => unreachable!(),
        };
        mutate_entries(
            request,
            plan.revision,
            vec![BridgeEntryMutation {
                kind,
                id,
                target_group: plan.destination,
                tags: vec![],
            }],
            policy,
        )
    }
}

pub struct BridgeGroupSliceRequest {
    pub epoch: u64,
    pub count: u64,
    pub previous_ids: Vec<String>,
    pub previous_revision: Option<u64>,
    pub previous_total: Option<u64>,
}

pub struct BridgeGroupSlice {
    pub groups: Vec<BridgeGroupSummary>,
    pub revision: u64,
    pub total: u64,
    pub append: bool,
}

pub fn query_workspace_groups(
    host_handle: u64,
    session_handle: u64,
    request: BridgeGroupSliceRequest,
) -> Result<BridgeGroupSlice, BridgeReadError> {
    let epoch = request.epoch;
    crate::group_projection::read(request, |offset| {
        query_group_page(host_handle, session_handle, epoch, offset)
    })
}

fn query_group_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    offset: u64,
) -> Result<BridgeGroupPage, BridgeReadError> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let page = host
        .groups(
            vault_application::SessionToken {
                handle: session_handle,
                epoch,
            },
            offset,
            vault_domain::MAX_PAGE_SIZE,
        )
        .map_err(BridgeReadError::from)?;
    Ok(BridgeGroupPage {
        epoch: page.epoch,
        revision: page.revision,
        offset,
        total: page.total,
        groups: page
            .groups
            .into_iter()
            .map(|group| BridgeGroupSummary {
                can_receive_entries: Some(
                    group.parent.is_some() && !group.recycled && !group.recycle_bin,
                ),
                id: group.id,
                parent: group.parent,
                name: group.name,
                path: group.path,
                depth: group.depth,
                has_children: group.has_children,
                entries: group.entries,
                recycle_bin: group.recycle_bin,
                recycled: group.recycled,
                recycle_origin: group.recycle_origin.map(Into::into),
            })
            .collect(),
    })
}

fn project_host_state(snapshot: vault_domain::HostStateSnapshot) -> BridgeHostState {
    BridgeHostState {
        generation: snapshot.generation,
        sessions: snapshot
            .sessions
            .into_iter()
            .map(|session| BridgeHostSession {
                handle: session.handle,
                epoch: session.epoch,
                unlocked: session.unlocked,
            })
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn recycle_notice_undo_requires_its_exact_saved_receipt() {
        use super::*;
        let history = |epoch| BridgeStructuralHistory {
            binding: 1,
            scope: BridgeSafeSaveRequest {
                host_handle: 2,
                session_handle: 3,
                epoch,
                writer: 5,
                registration: 6,
            },
            revision: 8,
            saved_revision: 8,
            cursor: 1,
            can_undo: true,
            can_redo: false,
            pending: false,
            undo_kind: Some(BridgeStructuralActionKind::EntryTrash),
            redo_kind: None,
            undo_count: 1,
            redo_count: 0,
            blocked: BridgeStructuralHistoryBlocked::None,
        };
        let session = || BridgeEditingSessionIdentity {
            host: 2,
            session: 3,
            epoch: 4,
        };
        assert!(!recycle_notice_can_undo(history(4), session(), 7));
        assert!(recycle_notice_can_undo(history(4), session(), 8));
        assert!(!recycle_notice_can_undo(history(5), session(), 8));
    }
    #[test]
    fn recent_open_failure_updates_only_the_attempted_record() {
        use super::{BridgeRecentOpenState, BridgeVaultOpenFeedback};
        let state = BridgeRecentOpenState::new();
        let ids = state.replace_references(vec!["abc".into(), "synthetic-other".into()]);
        let id = ids[0].clone();
        assert_eq!(
            id,
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        assert_eq!(state.reference(id.clone()).as_deref(), Some("abc"));
        let unavailable = Some("file_access".to_string());
        let missing = Some("notFound".to_string());
        assert_eq!(
            state.failed(
                Some(id.clone()),
                false,
                false,
                unavailable.clone(),
                missing.clone(),
                true
            ),
            BridgeVaultOpenFeedback::OperationFailure
        );
        assert!(state.unavailable().is_empty());
        assert_eq!(
            state.failed(
                Some(id.clone()),
                true,
                true,
                unavailable.clone(),
                missing.clone(),
                true
            ),
            BridgeVaultOpenFeedback::OperationFailure
        );
        assert_eq!(state.unavailable(), vec![id.clone()]);
        state.opened(ids[1].clone());
        assert_eq!(state.unavailable().len(), 1);
        let retained = state.replace_references(vec!["synthetic-other".into()]);
        assert_eq!(retained, vec![ids[1].clone()]);
        assert!(state.reference(id.clone()).is_none());
        state.failed(Some(id), true, false, unavailable, missing, true);
        assert!(state.unavailable().is_empty());
    }

    #[test]
    fn recycle_save_failures_require_the_original_accepted_operation() {
        use super::{BridgeRecycleFailureAction as Action, recycle_failure_action};

        for accepted in [false, true] {
            for code in ["core_10", "core_11", "save_grant_unconfirmed"] {
                assert!(matches!(
                    recycle_failure_action(accepted, false, code.into()),
                    Action::Stop
                ));
            }
            assert!(matches!(
                recycle_failure_action(accepted, true, "save_scope_unavailable".into()),
                Action::Stop
            ));
            assert!(matches!(
                recycle_failure_action(accepted, false, "external_modification".into()),
                Action::ResolveConflict
            ));
        }
        assert!(matches!(
            recycle_failure_action(false, false, "save_scope_unavailable".into()),
            Action::RetryOperation
        ));
        assert!(matches!(
            recycle_failure_action(true, false, "save_scope_unavailable".into()),
            Action::RetrySave
        ));
    }

    #[test]
    fn recycle_planning_discards_cancelled_or_late_restore_destinations() {
        use super::{BridgeRecycleAction, BridgeRecyclePlanError, BridgeRecycleRestoreChoice};
        use std::cell::Cell;

        for revoked in [false, true] {
            let owner = crate::hosts().create().unwrap();
            let host = crate::hosts().get(owner).unwrap();
            let token = host
                .unlock(&RoutingCodec, b"synthetic", "synthetic")
                .unwrap();
            let asked = Cell::new(false);
            let result = futures::executor::block_on(super::prepare_recycle_action(
                owner,
                token.handle,
                token.epoch,
                0,
                BridgeRecycleAction::Restore,
                Some("synthetic-recycled".into()),
                false,
                false,
                |_| {
                    asked.set(true);
                    if revoked {
                        host.lock(token.handle).unwrap();
                    }
                    Box::pin(async move {
                        revoked.then_some(BridgeRecycleRestoreChoice { group: None })
                    })
                },
                || Box::pin(async { true }),
            ));
            assert!(asked.get());
            if revoked {
                assert!(matches!(result, Err(BridgeRecyclePlanError::Stale)));
            } else {
                assert!(matches!(result, Ok(None)));
            }
            crate::destroy_host(owner).unwrap();
        }
    }

    #[test]
    fn recycle_planning_skips_destination_picker_after_lock_during_observation() {
        use super::{BridgeRecycleAction, BridgeRecyclePlanError};
        use std::cell::Cell;

        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let observations = Cell::new(0);
        let result = futures::executor::block_on(super::prepare_recycle_action(
            owner,
            token.handle,
            token.epoch,
            0,
            BridgeRecycleAction::Restore,
            Some("synthetic-recycled".into()),
            false,
            false,
            |_| panic!("a locked vault must not request a destination"),
            || {
                observations.set(observations.get() + 1);
                if observations.get() == 2 {
                    host.lock(token.handle).unwrap();
                }
                Box::pin(std::future::ready(true))
            },
        ));
        assert_eq!(observations.get(), 2);
        assert!(matches!(result, Err(BridgeRecyclePlanError::Stale)));
        crate::destroy_host(owner).unwrap();
    }

    #[test]
    fn permanent_deletion_confirmation_can_be_planned_without_a_writer() {
        use super::BridgeRecycleAction;

        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let state = super::query_session_write_state(owner, token.handle, token.epoch).unwrap();
        assert!(!state.can_save);
        let plan = futures::executor::block_on(super::prepare_recycle_action(
            owner,
            token.handle,
            token.epoch,
            state.revision,
            BridgeRecycleAction::Delete,
            Some("synthetic-recycled".into()),
            false,
            false,
            |_| Box::pin(async { panic!("deletion never asks for a restore destination") }),
            || Box::pin(async { true }),
        ))
        .ok()
        .flatten()
        .expect("confirmation is available before write authorization");
        assert!(plan.confirm);
        assert_eq!(plan.revision, state.revision);
        let observed = super::query_session_write_state(owner, token.handle, token.epoch).unwrap();
        assert_eq!(observed.revision, state.revision);
        assert!(!observed.dirty && !observed.can_save);
        crate::destroy_host(owner).unwrap();
    }

    #[test]
    fn recycled_copy_is_rejected_during_workspace_mutation_preparation() {
        use super::{
            BridgeAttachmentRetirementScope, BridgeEntryMutation, BridgeEntryMutationKind,
            BridgeSaveError,
        };
        use crate::mutation_flow::{SubmissionFailure, WorkspaceMutation};

        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let result = WorkspaceMutation::Entries(vec![BridgeEntryMutation {
            kind: BridgeEntryMutationKind::Copy,
            id: "synthetic-recycled".into(),
            target_group: None,
            tags: Vec::new(),
        }])
        .prepare(
            BridgeAttachmentRetirementScope {
                host: owner,
                session: token.handle,
                epoch: token.epoch,
            },
            Some(0),
        );
        assert!(matches!(
            result,
            Err(SubmissionFailure::Save(BridgeSaveError::InvalidArgument))
        ));
        crate::destroy_host(owner).unwrap();
    }

    #[test]
    fn stale_attachment_draft_never_requests_a_writer_or_opens_scope() {
        use super::{BridgeAttachmentRetirementScope, BridgeWorkspaceGrantError};

        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let revision = host.session_revision(token).unwrap();

        let result =
            futures::executor::block_on(super::BridgeAttachmentHandoff::new().prepare_scope(
                BridgeAttachmentRetirementScope {
                    host: owner,
                    session: token.handle,
                    epoch: token.epoch,
                },
                revision + 1,
                Some("synthetic-selection".into()),
                |_| Box::pin(async { panic!("a stale draft cannot request write authority") }),
                |_, _| Box::pin(async { panic!("there is no grant to adopt") }),
                |_, _| Box::pin(async { panic!("there is no grant to close") }),
                || Box::pin(async { panic!("a stale draft cannot open an attachment scope") }),
                || Box::pin(async { panic!("there is no attachment scope to close") }),
                || Box::pin(async { true }),
            ));
        assert!(matches!(result, Err(BridgeWorkspaceGrantError::Conflict)));
        crate::destroy_host(owner).unwrap();
    }

    #[test]
    fn attachment_removal_reports_revocation_and_keeps_unconfirmed_cleanup() {
        for discarded in [false, true] {
            let owner = crate::hosts().create().unwrap();
            let host = crate::hosts().get(owner).unwrap();
            let session = host
                .unlock(&RoutingCodec, b"synthetic", "synthetic")
                .unwrap();
            let scope = super::BridgeAttachmentRetirementScope {
                host: owner,
                session: session.handle,
                epoch: session.epoch,
            };
            let handoff = super::BridgeAttachmentHandoff::new();
            futures::executor::block_on(async {
                handoff
                    .pick(
                        scope,
                        || {
                            Box::pin(async {
                                Some(super::BridgeStagedAttachment {
                                    name: Some("synthetic.bin".into()),
                                    bytes: Some(1),
                                    token: Some("synthetic-token".into()),
                                })
                            })
                        },
                        |_| Box::pin(async { panic!("the picker result is valid") }),
                        || Box::pin(async { true }),
                    )
                    .await
                    .unwrap()
                    .unwrap();
                let outcome = handoff
                    .remove("synthetic-token".into(), |tokens| {
                        assert_eq!(tokens, ["synthetic-token"]);
                        host.lock(session.handle).unwrap();
                        Box::pin(std::future::ready(discarded))
                    })
                    .await;
                assert!(matches!(outcome, Err(super::BridgeReadError::StaleEpoch)));
                assert_eq!(
                    handoff.owner.lock().await.owns("synthetic-token"),
                    !discarded
                );
            });
            crate::destroy_host(owner).unwrap();
        }
    }

    #[test]
    fn empty_attachment_picker_reply_after_lock_is_revoked() {
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let session = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let scope = super::BridgeAttachmentRetirementScope {
            host: owner,
            session: session.handle,
            epoch: session.epoch,
        };
        let handoff = super::BridgeAttachmentHandoff::new();
        let result = futures::executor::block_on(handoff.pick(
            scope,
            || {
                host.lock(session.handle).unwrap();
                Box::pin(async { None })
            },
            |_| Box::pin(async { panic!("an empty reply has no token to release") }),
            || Box::pin(async { true }),
        ));
        assert!(matches!(result, Err(super::BridgeReadError::StaleEpoch)));
        crate::destroy_host(owner).unwrap();
    }

    #[test]
    fn attachment_picker_rejection_is_withdrawn_when_cleanup_revokes_the_draft() {
        use std::sync::atomic::{AtomicBool, Ordering};

        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let session = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let scope = super::BridgeAttachmentRetirementScope {
            host: owner,
            session: session.handle,
            epoch: session.epoch,
        };
        let current = Arc::new(AtomicBool::new(true));
        let obsolete = current.clone();
        let result = futures::executor::block_on(super::BridgeAttachmentHandoff::new().pick(
            scope,
            || {
                Box::pin(async {
                    Some(super::BridgeStagedAttachment {
                        name: None,
                        bytes: Some(0),
                        token: Some("synthetic-rejected-token".into()),
                    })
                })
            },
            move |tokens| {
                assert_eq!(tokens, ["synthetic-rejected-token"]);
                obsolete.store(false, Ordering::SeqCst);
                Box::pin(async { true })
            },
            || Box::pin(std::future::ready(current.load(Ordering::SeqCst))),
        ));
        assert!(!current.load(Ordering::SeqCst));
        assert!(matches!(result, Ok(None)));
        crate::destroy_host(owner).unwrap();
    }

    #[test]
    fn full_attachment_draft_rejects_picker_and_releases_a_late_extra_token() {
        use super::{
            BridgeAttachmentHandoff, BridgeAttachmentRetirementScope, BridgeReadError,
            BridgeStagedAttachment,
        };
        use crate::attachment_handoff::MAX_WORKSPACE_ATTACHMENTS;
        use std::sync::Mutex;

        fn attachment(index: usize) -> BridgeStagedAttachment {
            BridgeStagedAttachment {
                name: Some(format!("synthetic-{index}.bin")),
                bytes: Some(0),
                token: Some(format!("synthetic-token-{index}")),
            }
        }

        let host_handle = crate::hosts().create().unwrap();
        let host = crate::hosts().get(host_handle).unwrap();
        let session = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let scope = BridgeAttachmentRetirementScope {
            host: host_handle,
            session: session.handle,
            epoch: session.epoch,
        };
        let handoff = Arc::new(BridgeAttachmentHandoff::new());
        let discarded = Arc::new(Mutex::new(Vec::new()));
        futures::executor::block_on(async {
            for index in 0..MAX_WORKSPACE_ATTACHMENTS - 1 {
                assert!(
                    handoff
                        .pick(
                            scope,
                            move || Box::pin(async move { Some(attachment(index)) }),
                            |_| Box::pin(async { panic!("accepted attachments are retained") }),
                            || Box::pin(async { true }),
                        )
                        .await
                        .unwrap()
                        .is_some()
                );
            }

            let last = handoff.clone();
            let released = discarded.clone();
            let late = handoff
                .pick(
                    scope,
                    move || {
                        let last = last.clone();
                        Box::pin(async move {
                            assert!(
                                last.pick(
                                    scope,
                                    || Box::pin(async {
                                        Some(attachment(MAX_WORKSPACE_ATTACHMENTS - 1))
                                    }),
                                    |_| Box::pin(async {
                                        panic!("the last available slot is retained")
                                    }),
                                    || Box::pin(async { true }),
                                )
                                .await
                                .unwrap()
                                .is_some()
                            );
                            Some(attachment(MAX_WORKSPACE_ATTACHMENTS))
                        })
                    },
                    move |tokens| {
                        released.lock().unwrap().extend(tokens);
                        Box::pin(async { true })
                    },
                    || Box::pin(async { true }),
                )
                .await;
            assert!(matches!(late, Err(BridgeReadError::ResourceLimit)));
            assert_eq!(
                *discarded.lock().unwrap(),
                [format!("synthetic-token-{MAX_WORKSPACE_ATTACHMENTS}")]
            );

            let full = handoff
                .pick(
                    scope,
                    || Box::pin(async { panic!("a full draft should not open the system picker") }),
                    |_| Box::pin(async { panic!("there is no new token to release") }),
                    || Box::pin(async { true }),
                )
                .await;
            assert!(matches!(full, Err(BridgeReadError::ResourceLimit)));

            assert!(
                handoff
                    .remove("synthetic-token-0".into(), |_| Box::pin(async { true }))
                    .await
                    .unwrap()
            );
            assert!(
                handoff
                    .pick(
                        scope,
                        || Box::pin(async { Some(attachment(MAX_WORKSPACE_ATTACHMENTS + 1)) }),
                        |_| Box::pin(async { panic!("removing an attachment makes room") }),
                        || Box::pin(async { true }),
                    )
                    .await
                    .unwrap()
                    .is_some()
            );
        });
        crate::destroy_host(host_handle).unwrap();
    }

    use std::sync::{Arc, Barrier};
    use vault_application::{VaultCodec, VaultDocument};
    use vault_domain::{CoreError, EntrySummary};

    #[test]
    fn standalone_generator_works_without_a_session() {
        use super::{
            BridgePasswordOptions, BridgeReadError, generate_standalone_passphrase,
            generate_standalone_password,
        };
        let password = generate_standalone_password(BridgePasswordOptions {
            length: 24,
            classes: 4,
            exclude_similar: false,
            excluded: "09".into(),
        })
        .unwrap();
        assert_eq!(password.value.len(), 24);
        assert!(
            password
                .value
                .bytes()
                .all(|byte| (b'1'..=b'8').contains(&byte))
        );
        let phrase = generate_standalone_passphrase(6, "-".into()).unwrap();
        // The source wordlist includes hyphenated words.
        assert!(phrase.value.split('-').count() >= 6);
        assert_eq!(phrase.entropy_bits, 77);
        assert!(matches!(
            generate_standalone_passphrase(6, "/".into()),
            Err(BridgeReadError::InvalidArgument)
        ));
    }

    struct BlockingCodec {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
    }

    struct BlockingDocument {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
    }

    impl VaultCodec for BlockingCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(BlockingDocument {
                entered: self.entered.clone(),
                resume: self.resume.clone(),
            }))
        }
    }

    impl VaultDocument for BlockingDocument {
        fn entry_fields(&self, _: &str) -> Result<Vec<vault_domain::EntryField>, CoreError> {
            self.entered.wait();
            self.resume.wait();
            Ok(synthetic_fields())
        }
        fn vault_settings(&self) -> Result<vault_domain::VaultSettings, CoreError> {
            self.entered.wait();
            self.resume.wait();
            Ok(synthetic_settings())
        }
        fn groups(
            &self,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<vault_domain::GroupSummary>), CoreError> {
            self.entered.wait();
            self.resume.wait();
            Ok((1, vec![synthetic_group()]))
        }
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }

        fn page_in_group(
            &self,
            _: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.search("group", None, offset, limit)
        }
        fn entries_by_tag(
            &self,
            _: &str,
            _: Option<&str>,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.search("tag", None, offset, limit)
        }

        fn search(
            &self,
            value: &str,
            _: Option<&str>,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.entered.wait();
            self.resume.wait();
            if value == "synthetic-error" {
                return Err(CoreError::ResourceLimit);
            }
            Ok((
                1,
                vec![EntrySummary {
                    id: "synthetic-entry".into(),
                    title: Some("synthetic-title".into()),
                    username: None,
                    icon_index: None,
                    entry_type: None,
                    created_at: None,
                    modified_at: None,
                    recycle_origin: None,
                }],
            ))
        }
    }

    struct RoutingCodec;
    struct RoutingDocument;
    impl VaultCodec for RoutingCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(RoutingDocument))
        }
    }
    impl RoutingDocument {
        fn result(
            kind: &str,
            value: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            assert_eq!(offset, 7);
            assert_eq!(limit, vault_domain::MAX_PAGE_SIZE);
            Ok((
                9,
                vec![EntrySummary {
                    id: format!("{kind}:{value}"),
                    title: None,
                    username: None,
                    icon_index: None,
                    entry_type: None,
                    created_at: None,
                    modified_at: None,
                    recycle_origin: None,
                }],
            ))
        }
    }
    impl VaultDocument for RoutingDocument {
        fn entry_fields(&self, id: &str) -> Result<Vec<vault_domain::EntryField>, CoreError> {
            if id == "missing" {
                return Err(CoreError::NotFound);
            }
            Ok(synthetic_fields())
        }
        fn entry_tags(&self, _: &str) -> Result<Vec<String>, CoreError> {
            vault_domain::input_policy::project_entry_tags(&["direct".into(), "direct".into()])
        }
        fn entry_location(
            &self,
            id: &str,
        ) -> Result<Option<vault_domain::EntryLocation>, CoreError> {
            Ok(Some(vault_domain::EntryLocation {
                group: "parent-id".into(),
                name: "合成分组".into(),
                recycled: true,
                recycle_origin: (id == "synthetic-recycled").then_some(
                    vault_domain::RecycleOrigin {
                        path: None,
                        available: false,
                    },
                ),
            }))
        }
        fn validate_recycle_removal(
            &self,
            target: vault_domain::RecycleRemoval<'_>,
        ) -> Result<(), CoreError> {
            if target.id == "synthetic-recycled" && target.permanent && !target.group {
                Ok(())
            } else {
                Err(CoreError::NotFound)
            }
        }
        fn entry_icon(&self, id: &str) -> Result<Option<vault_domain::EntryIcon>, CoreError> {
            Ok(Some(if id == "custom" {
                vault_domain::EntryIcon::CustomPng {
                    base64: "c3ludGhldGlj".into(),
                }
            } else {
                vault_domain::EntryIcon::BuiltIn { index: 17 }
            }))
        }
        fn vault_settings(&self) -> Result<vault_domain::VaultSettings, CoreError> {
            Ok(synthetic_settings())
        }
        fn groups(
            &self,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<vault_domain::GroupSummary>), CoreError> {
            assert_eq!(offset, 7);
            assert_eq!(limit, vault_domain::MAX_PAGE_SIZE);
            Ok((9, vec![synthetic_group()]))
        }
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            unreachable!()
        }
        fn search(
            &self,
            value: &str,
            _: Option<&str>,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Self::result("search", value, offset, limit)
        }
        fn page_in_group(
            &self,
            value: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Self::result("group", value, offset, limit)
        }
        fn entries_by_tag(
            &self,
            value: &str,
            _: Option<&str>,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Self::result("tag", value, offset, limit)
        }
    }

    fn synthetic_settings() -> vault_domain::VaultSettings {
        vault_domain::VaultSettings {
            name: Some("Synthetic 库".into()),
            history_max_items: None,
            history_max_size: Some(9_007_199_254_740_993),
            recycle_bin_enabled: Some(false),
            recycle_bin_group: Some("synthetic-bin".into()),
        }
    }

    fn synthetic_fields() -> Vec<vault_domain::EntryField> {
        vec![
            vault_domain::EntryField {
                name: "Password".into(),
                protected: true,
                empty: false,
            },
            vault_domain::EntryField {
                name: "Synthetic empty".into(),
                protected: false,
                empty: true,
            },
        ]
    }

    #[test]
    fn typed_entry_detail_preserves_metadata_without_reading_values_and_is_host_bound() {
        use super::{BridgeEntryIconKind, BridgeReadError};
        let first = super::super::hosts().create().unwrap();
        let second = super::super::hosts().create().unwrap();
        let host = super::super::hosts().get(first).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        for id in ["synthetic-entry", "custom"] {
            let result =
                super::query_entry_detail(first, token.handle, token.epoch, id.into()).unwrap();
            assert_eq!((result.epoch, result.revision), (token.epoch, 0));
            assert_eq!(result.id, id);
            assert_eq!(result.fields.len(), 2);
            assert_eq!(result.fields[0].name, "Password");
            assert!(result.fields[0].protected && !result.fields[0].empty);
            assert!(!result.fields[1].protected && result.fields[1].empty);
            assert_eq!(result.tags, ["direct"]);
            let location = result.location.unwrap();
            assert_eq!(
                (location.group.as_str(), location.name.as_str()),
                ("parent-id", "合成分组")
            );
            assert!(location.recycled);
            let icon = result.icon.unwrap();
            if id == "custom" {
                assert_eq!(icon.kind, BridgeEntryIconKind::CustomPng);
                assert_eq!(icon.base64.as_deref(), Some("c3ludGhldGlj"));
                assert_eq!(icon.index, None);
            } else {
                assert_eq!(icon.kind, BridgeEntryIconKind::BuiltIn);
                assert_eq!(icon.index, Some(17));
                assert!(icon.base64.is_none());
            }
        }
        for (host_id, epoch, id, error) in [
            (
                second,
                token.epoch,
                "synthetic-entry".into(),
                BridgeReadError::InvalidHandle,
            ),
            (
                first,
                token.epoch + 1,
                "synthetic-entry".into(),
                BridgeReadError::StaleEpoch,
            ),
            (
                first,
                token.epoch,
                String::new(),
                BridgeReadError::InvalidArgument,
            ),
            (
                first,
                token.epoch,
                "x".repeat(257),
                BridgeReadError::ResourceLimit,
            ),
            (
                first,
                token.epoch,
                "missing".into(),
                BridgeReadError::NotFound,
            ),
        ] {
            assert!(
                matches!(super::query_entry_detail(host_id, token.handle, epoch, id), Err(actual) if actual == error)
            );
        }
        host.lock(token.handle).unwrap();
        assert!(matches!(
            super::query_entry_detail(first, token.handle, token.epoch, "synthetic-entry".into()),
            Err(BridgeReadError::StaleEpoch)
        ));
        super::super::hosts().remove(first).unwrap();
        super::super::hosts().remove(second).unwrap();
        assert!(matches!(
            super::query_entry_detail(first, token.handle, token.epoch, "synthetic-entry".into()),
            Err(BridgeReadError::InvalidHandle)
        ));
    }

    #[test]
    fn typed_entry_detail_rejects_inflight_results_after_lock_and_shutdown() {
        for shutdown in [false, true] {
            let id = super::super::hosts().create().unwrap();
            let host = super::super::hosts().get(id).unwrap();
            let entered = Arc::new(Barrier::new(2));
            let resume = Arc::new(Barrier::new(2));
            let token = host
                .unlock(
                    &BlockingCodec {
                        entered: entered.clone(),
                        resume: resume.clone(),
                    },
                    b"synthetic",
                    "synthetic",
                )
                .unwrap();
            let reading = std::thread::spawn(move || {
                super::query_entry_detail(id, token.handle, token.epoch, "synthetic-entry".into())
            });
            entered.wait();
            if shutdown {
                host.shutdown();
            } else {
                host.lock(token.handle).unwrap();
            }
            resume.wait();
            let expected = if shutdown {
                super::BridgeReadError::InvalidHandle
            } else {
                super::BridgeReadError::StaleEpoch
            };
            assert_eq!(
                reading.join().unwrap().err(),
                Some(expected),
                "shutdown={shutdown}"
            );
            host.shutdown();
            super::super::hosts().remove(id).unwrap();
        }
    }

    #[test]
    fn typed_vault_settings_keep_raw_limits_and_explicit_host_lifecycle() {
        let first = super::super::hosts().create().unwrap();
        let second = super::super::hosts().create().unwrap();
        let host = super::super::hosts().get(first).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let result = super::query_vault_settings(first, token.handle, token.epoch).unwrap();
        assert_eq!((result.epoch, result.revision), (token.epoch, 0));
        assert_eq!(result.name.as_deref(), Some("Synthetic 库"));
        assert_eq!(result.history_max_items, None);
        assert_eq!(result.history_max_size, Some(9_007_199_254_740_993));
        assert_eq!(result.recycle_bin_enabled, Some(false));
        assert_eq!(result.recycle_bin_group.as_deref(), Some("synthetic-bin"));
        assert!(matches!(
            super::query_vault_settings(second, token.handle, token.epoch),
            Err(super::BridgeReadError::InvalidHandle)
        ));
        assert!(matches!(
            super::query_vault_settings(first, token.handle, token.epoch + 1),
            Err(super::BridgeReadError::StaleEpoch)
        ));
        host.lock(token.handle).unwrap();
        assert!(matches!(
            super::query_vault_settings(first, token.handle, token.epoch),
            Err(super::BridgeReadError::StaleEpoch)
        ));
        super::super::hosts().remove(first).unwrap();
        super::super::hosts().remove(second).unwrap();
        assert!(matches!(
            super::query_vault_settings(first, token.handle, token.epoch),
            Err(super::BridgeReadError::InvalidHandle)
        ));
    }

    #[test]
    fn typed_vault_settings_revoke_inflight_results_after_lock_and_shutdown() {
        for shutdown in [false, true] {
            let id = super::super::hosts().create().unwrap();
            let host = super::super::hosts().get(id).unwrap();
            let entered = Arc::new(Barrier::new(2));
            let resume = Arc::new(Barrier::new(2));
            let token = host
                .unlock(
                    &BlockingCodec {
                        entered: entered.clone(),
                        resume: resume.clone(),
                    },
                    b"synthetic",
                    "synthetic",
                )
                .unwrap();
            let worker = std::thread::spawn(move || {
                super::query_vault_settings(id, token.handle, token.epoch)
            });
            entered.wait();
            if shutdown {
                host.shutdown();
            } else {
                host.lock(token.handle).unwrap();
            }
            resume.wait();
            let expected = if shutdown {
                super::BridgeReadError::InvalidHandle
            } else {
                super::BridgeReadError::StaleEpoch
            };
            assert!(matches!(worker.join().unwrap(), Err(error) if error == expected));
            host.shutdown();
            super::super::hosts().remove(id).unwrap();
        }
    }

    fn synthetic_group() -> vault_domain::GroupSummary {
        vault_domain::GroupSummary {
            id: "group-id".into(),
            parent: Some("root-id".into()),
            name: "group".into(),
            path: "root/group".into(),
            depth: 1,
            has_children: true,
            entries: 3,
            recycle_bin: false,
            recycled: true,
            recycle_origin: None,
        }
    }

    #[test]
    fn typed_groups_preserve_paging_and_complete_projection() {
        let id = super::super::hosts().create().unwrap();
        let host = super::super::hosts().get(id).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let page = super::query_group_page(id, token.handle, token.epoch, 7).unwrap();
        assert_eq!(
            (page.epoch, page.revision, page.offset, page.total),
            (token.epoch, 0, 7, 9)
        );
        let group = &page.groups[0];
        assert_eq!(group.id, "group-id");
        assert_eq!(group.parent.as_deref(), Some("root-id"));
        assert_eq!((&*group.name, &*group.path), ("group", "root/group"));
        assert_eq!((group.depth, group.entries), (1, 3));
        assert!(group.has_children && group.recycled && !group.recycle_bin);
        host.shutdown();
        super::super::hosts().remove(id).unwrap();
        assert!(matches!(
            super::query_group_page(id, token.handle, token.epoch, 7),
            Err(super::BridgeReadError::InvalidHandle)
        ));
    }

    #[test]
    fn typed_groups_revoke_inflight_results_after_lock_and_shutdown() {
        for shutdown in [false, true] {
            let id = super::super::hosts().create().unwrap();
            let host = super::super::hosts().get(id).unwrap();
            let entered = Arc::new(Barrier::new(2));
            let resume = Arc::new(Barrier::new(2));
            let token = host
                .unlock(
                    &BlockingCodec {
                        entered: entered.clone(),
                        resume: resume.clone(),
                    },
                    b"synthetic",
                    "synthetic",
                )
                .unwrap();
            let reading = std::thread::spawn(move || {
                super::query_group_page(id, token.handle, token.epoch, 0)
            });
            entered.wait();
            if shutdown {
                host.shutdown();
            } else {
                host.lock(token.handle).unwrap();
            }
            resume.wait();
            let expected = if shutdown {
                super::BridgeReadError::InvalidHandle
            } else {
                super::BridgeReadError::StaleEpoch
            };
            assert_eq!(
                reading.join().unwrap().err(),
                Some(expected),
                "shutdown={shutdown}"
            );
            host.shutdown();
            super::super::hosts().remove(id).unwrap();
        }
    }

    #[test]
    fn typed_query_routes_values_and_preserves_page_contract() {
        use super::{BridgeEntryQuery, BridgeEntryQueryKind as Kind, BridgeReadError};
        let handle = super::super::hosts().create().unwrap();
        let host = super::super::hosts().get(handle).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        for (kind, value, expected) in [
            (Kind::All, "", "search:"),
            (Kind::Search, "needle", "search:needle"),
            (Kind::Group, "group-id", "group:group-id"),
            (Kind::Tag, "tag-name", "tag:tag-name"),
        ] {
            let page = super::query_entry_page(
                handle,
                token.handle,
                token.epoch,
                7,
                BridgeEntryQuery {
                    workspace: None,
                    kind,
                    value: value.into(),
                },
            )
            .unwrap();
            assert_eq!(
                (page.epoch, page.revision, page.offset, page.total),
                (token.epoch, 0, 7, 9)
            );
            assert_eq!(page.entries.len(), 1);
            assert_eq!(page.entries[0].id, expected);
        }
        for (kind, value) in [
            (Kind::All, "invalid".into()),
            (Kind::Search, "x".repeat(4097)),
            (Kind::Group, "x".repeat(257)),
            (Kind::Tag, String::new()),
            (Kind::Tag, "x".repeat(129)),
        ] {
            assert!(matches!(
                super::query_entry_page(
                    handle,
                    token.handle,
                    token.epoch,
                    7,
                    BridgeEntryQuery {
                        workspace: None,
                        kind,
                        value
                    }
                ),
                Err(BridgeReadError::InvalidArgument)
            ));
        }
        for limit in [0, vault_domain::MAX_PAGE_SIZE + 1] {
            assert!(matches!(
                host.page_by_tag(token, "synthetic", 7, limit),
                Err(CoreError::InvalidArgument)
            ));
        }
        host.shutdown();
        super::super::hosts().remove(handle).unwrap();
    }

    #[test]
    fn session_connection_probe_requires_the_exact_live_epoch() {
        use super::{BridgeSessionConnection as State, probe_vault_session_connection as probe};
        let owner = super::super::hosts().create().unwrap();
        let other = super::super::hosts().create().unwrap();
        let host = super::super::hosts().get(owner).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        assert!(matches!(
            probe(owner, token.handle, token.epoch),
            State::Active
        ));
        assert!(matches!(
            probe(owner, token.handle, token.epoch + 1),
            State::Retired
        ));
        assert!(matches!(
            probe(other, token.handle, token.epoch),
            State::Retired
        ));
        host.lock(token.handle).unwrap();
        assert!(matches!(
            probe(owner, token.handle, token.epoch),
            State::Retired
        ));
        super::close_document_host(owner).unwrap();
        super::close_document_host(other).unwrap();
    }

    #[test]
    fn attachment_cleanup_reports_revocation_before_a_failed_platform_close() {
        use super::{BridgeAttachmentRetirementScope, BridgeReadError};
        use crate::attachment_handoff::{defer_close, retry_current};
        use futures::executor::block_on;
        use std::sync::{
            Arc,
            atomic::{AtomicUsize, Ordering},
        };

        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        let scope = BridgeAttachmentRetirementScope {
            host: owner,
            session: token.handle,
            epoch: token.epoch,
        };
        let close_attempts = Arc::new(AtomicUsize::new(0));
        defer_close(
            scope,
            Box::new({
                let close_attempts = close_attempts.clone();
                move || {
                    if close_attempts.fetch_add(1, Ordering::SeqCst) == 1 {
                        host.lock(token.handle).unwrap();
                    }
                    Box::pin(std::future::ready(false))
                }
            }),
        )
        .unwrap();

        assert!(matches!(
            block_on(retry_current(scope, || std::future::ready(true))),
            Err(BridgeReadError::StorageUnavailable)
        ));
        assert!(matches!(
            block_on(retry_current(scope, || std::future::ready(true))),
            Err(BridgeReadError::StaleEpoch)
        ));
        assert_eq!(close_attempts.load(Ordering::SeqCst), 2);
        super::close_document_host(owner).unwrap();
    }

    #[test]
    fn unlock_refresh_failure_does_not_prepare_or_authenticate() {
        use super::{BridgeUnlockPreflight as Preflight, BridgeUnlockWorkflowResult as Outcome};
        let window = super::BridgeWindowSelection::new();
        window.publish("synthetic-selection".into(), false).unwrap();
        let result = futures::executor::block_on(super::run_unlock_workflow(
            &window,
            true,
            || Box::pin(async { Preflight::Failed }),
            || panic!("do not prepare after an unsuccessful file refresh"),
            || panic!("do not inspect recovery after an unsuccessful file refresh"),
            |_| panic!("do not authenticate after an unsuccessful file refresh"),
            || Box::pin(async { true }),
        ));
        assert!(matches!(result, Outcome::Failed));
    }

    #[test]
    fn recent_startup_distinguishes_revoked_reopen_from_completed_adoption() {
        use super::{BridgeRecentStartupOutcome as Outcome, run_recent_startup};
        use std::cell::Cell;

        for (adopted, still_current, expected) in [
            (false, false, Outcome::Revoked),
            (false, true, Outcome::Complete),
            (true, false, Outcome::Complete),
        ] {
            let current = Cell::new(true);
            let outcome = futures::executor::block_on(run_recent_startup(
                || Box::pin(async { Some(true) }),
                || Box::pin(async { Some(vec!["synthetic-recent".into()]) }),
                |reference| {
                    assert_eq!(reference, "synthetic-recent");
                    current.set(still_current);
                    Box::pin(async move { adopted })
                },
                || Box::pin(std::future::ready(current.get())),
            ));
            assert!(outcome == expected);
        }
    }

    #[test]
    fn a_completed_recent_read_cannot_publish_after_removal_begins() {
        use super::{BridgeRecentOpenState, BridgeSelectionRetirements};
        let owner = BridgeSelectionRetirements::new();
        let view = BridgeRecentOpenState::new();
        futures::executor::block_on(async {
            let old = owner
                .refresh_recent_list(None, || Box::pin(async {}))
                .await
                .unwrap()
                .unwrap();
            owner
                .remove_recent_list_entry(|| Box::pin(async {}))
                .await
                .unwrap();
            let current = owner
                .refresh_recent_list(None, || Box::pin(async {}))
                .await
                .unwrap()
                .unwrap();
            let ids = owner
                .publish_recent_list(current, &view, vec!["current".into()])
                .unwrap();
            assert!(
                owner
                    .publish_recent_list(old, &view, vec!["removed".into()])
                    .is_none()
            );
            assert_eq!(view.reference(ids[0].clone()).as_deref(), Some("current"));
        });
    }

    #[test]
    fn removing_recent_history_revokes_a_pending_startup_reopen() {
        use super::{BridgeRecentStartupOutcome as Outcome, BridgeSelectionRetirements};
        let owner = BridgeSelectionRetirements::new();
        let startup = owner.start_restore(0).unwrap();
        let outcome = futures::executor::block_on(async {
            let (started, entered) = futures::channel::oneshot::channel();
            let (release, ready) = futures::channel::oneshot::channel();
            let pending = std::cell::RefCell::new(Some((started, ready)));
            let restoring = owner.run_recent_startup(
                startup,
                || Box::pin(async { Some(true) }),
                || {
                    let (started, ready) = pending.borrow_mut().take().unwrap();
                    started.send(()).unwrap();
                    Box::pin(async move {
                        ready.await.unwrap();
                        Some(vec!["synthetic-recent".into()])
                    })
                },
                |_| panic!("a stale history read must not request file access"),
                || Box::pin(async { true }),
            );
            let removing = async {
                entered.await.unwrap();
                owner
                    .remove_recent_list_entry(|| Box::pin(async {}))
                    .await
                    .unwrap();
                release.send(()).unwrap();
            };
            let (outcome, ()) = futures::join!(restoring, removing);
            outcome
        });
        assert!(outcome == Outcome::Revoked);
        assert!(owner.latest_restore(startup));
    }

    #[test]
    fn cancelled_selection_release_preserves_the_exact_reference_before_admission() {
        use std::{
            future::{Future, pending, ready},
            task::{Context, Waker},
        };

        let owner = super::BridgeSelectionRetirements::new();
        for wait_for_serial in [true, false] {
            let serial = wait_for_serial.then(|| futures::executor::block_on(owner.serial.lock()));
            let mut release = Box::pin(owner.release(
                "synthetic-reference".into(),
                |_| Box::pin(pending()),
                |_| panic!("retained-state admission has not finished"),
            ));
            assert!(
                release
                    .as_mut()
                    .poll(&mut Context::from_waker(Waker::noop()))
                    .is_pending()
            );
            drop(release);
            drop(serial);
            let intent = owner.selection_intent(false, None, None).unwrap().unwrap();
            let calls = std::cell::Cell::new(0);
            let retried = futures::executor::block_on(owner.prepare_replacement(
                intent,
                None,
                || Box::pin(ready(true)),
                |_| Box::pin(ready(false)),
                |reference| {
                    assert_eq!(reference, "synthetic-reference");
                    calls.set(calls.get() + 1);
                    Box::pin(ready(true))
                },
                || Box::pin(ready(true)),
            ));
            assert_eq!(retried, Ok(true));
            assert_eq!(calls.get(), 1);
            assert!(owner.pending.lock().unwrap().is_empty());
        }
    }

    #[test]
    fn cancelled_replacement_queues_the_picker_reference_until_adoption_replies() {
        use std::{
            future::{Future, pending, ready},
            task::{Context, Waker},
        };

        let owner = super::BridgeSelectionRetirements::new();
        let intent = owner.selection_intent(false, None, None).unwrap().unwrap();
        let mut open = Box::pin(owner.open_replacement(
            intent,
            None,
            || Box::pin(ready(true)),
            |_| Box::pin(ready(false)),
            |_| panic!("no reference to release before the picker"),
            || Box::pin(ready(true)),
            |_| Box::pin(ready(true)),
            || Box::pin(ready(Some("synthetic-picker".into()))),
            |reference| {
                assert_eq!(reference, "synthetic-picker");
                Box::pin(pending())
            },
        ));
        assert!(
            open.as_mut()
                .poll(&mut Context::from_waker(Waker::noop()))
                .is_pending()
        );
        assert!(owner.pending.lock().unwrap().is_empty());
        drop(open);
        assert_eq!(
            owner
                .pending
                .lock()
                .unwrap()
                .iter()
                .next()
                .map(String::as_str),
            Some("synthetic-picker")
        );
    }

    #[test]
    fn selected_source_retries_only_the_unconfirmed_previous_reference() {
        use super::{BridgeReadError, BridgeSelectionRetirements, BridgeSourceAdoption};
        use std::{cell::Cell, future::ready};

        let owner = BridgeSelectionRetirements::new();
        let selected = Cell::new("synthetic-previous");
        let result = futures::executor::block_on(super::run_selected_source_handoff(
            &owner,
            "synthetic-new".into(),
            || Box::pin(ready(true)),
            || {
                selected.set("synthetic-new");
                Box::pin(ready(BridgeSourceAdoption {
                    committed: true,
                    previous: Some("synthetic-previous".into()),
                }))
            },
            |reference| {
                assert_eq!(reference, "synthetic-previous");
                Box::pin(ready(false))
            },
            || panic!("retirement must be confirmed first"),
            true,
            false,
            || Box::pin(ready(Some(selected.get().into()))),
            || Box::pin(ready(true)),
        ));
        assert!(matches!(
            result,
            Err(BridgeReadError::RetirementUnconfirmed)
        ));
        let intent = owner.selection_intent(false, None, None).unwrap().unwrap();
        let retries = Cell::new(0);
        let result = futures::executor::block_on(owner.prepare_replacement(
            intent,
            None,
            || Box::pin(ready(true)),
            |reference| Box::pin(ready(reference == selected.get())),
            |reference| {
                assert_eq!(reference, "synthetic-previous");
                retries.set(retries.get() + 1);
                Box::pin(ready(true))
            },
            || Box::pin(ready(true)),
        ));
        assert!(matches!(result, Ok(true)));
        assert_eq!(retries.get(), 1);
        assert!(owner.pending.lock().unwrap().is_empty());
    }

    #[test]
    fn aborted_direct_handoff_preserves_both_references_until_acknowledged() {
        use std::{
            future::{Future, pending, ready},
            task::{Context, Waker},
        };

        let owner = super::BridgeSelectionRetirements::new();
        let mut handoff = Box::pin(super::run_selected_source_handoff(
            &owner,
            "synthetic-new".into(),
            || Box::pin(ready(true)),
            || Box::pin(pending()),
            |_| panic!("adoption has not acknowledged"),
            || Box::pin(ready(true)),
            false,
            false,
            || Box::pin(ready(Some("synthetic-previous".into()))),
            || Box::pin(ready(true)),
        ));
        assert!(
            handoff
                .as_mut()
                .poll(&mut Context::from_waker(Waker::noop()))
                .is_pending()
        );
        drop(handoff);
        let pending = owner.pending.lock().unwrap();
        assert_eq!(
            pending.iter().map(String::as_str).collect::<Vec<_>>(),
            ["synthetic-new", "synthetic-previous"]
        );
    }

    #[test]
    fn revoked_reload_does_not_publish_adoption_or_retire_its_transferred_reference() {
        use std::{cell::Cell, future::ready};
        let owner = super::BridgeSelectionRetirements::new();
        let current = Cell::new(true);
        let outcome = futures::executor::block_on(super::reload_selected_source(
            &owner,
            Some("synthetic-selection".into()),
            true,
            |selection| Box::pin(ready(Some(selection))),
            || {
                current.set(false);
                Box::pin(ready(true))
            },
            |_| panic!("an adopted reference belongs to the new owner"),
            || Box::pin(ready(current.get())),
        ));
        assert!(matches!(
            outcome,
            Ok(super::BridgeSourceReloadOutcome::NotAdopted)
        ));
        assert!(owner.pending.lock().unwrap().is_empty());
    }

    #[test]
    fn interrupted_reload_preserves_the_owned_and_returned_references() {
        use std::{
            future::{Future, pending, ready},
            task::{Context, Waker},
        };

        let owner = super::BridgeSelectionRetirements::new();
        let mut reload = Box::pin(super::reload_selected_source(
            &owner,
            Some("synthetic-expected".into()),
            true,
            |_| Box::pin(ready(Some("synthetic-returned".into()))),
            || panic!("a different selection cannot be adopted"),
            |reference| {
                assert_eq!(reference, "synthetic-returned");
                Box::pin(pending())
            },
            || Box::pin(ready(true)),
        ));
        assert!(
            reload
                .as_mut()
                .poll(&mut Context::from_waker(Waker::noop()))
                .is_pending()
        );
        drop(reload);
        let pending = owner.pending.lock().unwrap();
        assert_eq!(
            pending.iter().map(String::as_str).collect::<Vec<_>>(),
            ["synthetic-expected", "synthetic-returned"]
        );
    }

    #[test]
    fn typed_snapshot_resolves_explicit_host_and_rejects_removed_handle() {
        let first = super::super::hosts().create().unwrap();
        let second = super::super::hosts().create().unwrap();
        assert!(super::host_state_typed(first).is_ok());
        assert!(super::host_state_typed(second).is_ok());
        super::close_document_host(first).unwrap();
        super::close_document_host(first).unwrap();
        assert!(matches!(
            super::host_state_typed(first),
            Err(super::BridgeReadError::InvalidHandle)
        ));
        assert!(super::host_state_typed(second).is_ok());
        super::super::hosts().remove(second).unwrap();
    }

    #[test]
    fn typed_entry_page_rejects_result_completed_after_lock_and_shutdown() {
        use super::{
            BridgeEntryOrder, BridgeEntryQuery, BridgeEntryQueryKind as Kind,
            BridgeWorkspaceEntryOptions,
        };

        // The formal workspace uses the combined query, while independent
        // bridge clients still exercise the four individual query kinds.
        for (kind, search) in [
            (Some(Kind::All), ""),
            (Some(Kind::Search), "synthetic"),
            (Some(Kind::Group), "synthetic"),
            (Some(Kind::Tag), "synthetic"),
            (None, "synthetic"),
            (None, "synthetic-error"),
        ] {
            let query = move || BridgeEntryQuery {
                workspace: kind.is_none().then(|| BridgeWorkspaceEntryOptions {
                    search: search.into(),
                    group: Some("synthetic-group".into()),
                    tag: None,
                    order: BridgeEntryOrder::Title,
                    descending: false,
                }),
                kind: kind.unwrap_or(Kind::All),
                value: if kind.is_some() {
                    search.into()
                } else {
                    String::new()
                },
            };
            for shutdown in [false, true] {
                let host_handle = super::super::hosts().create().unwrap();
                let host = super::super::hosts().get(host_handle).unwrap();
                let entered = Arc::new(Barrier::new(2));
                let resume = Arc::new(Barrier::new(2));
                let token = host
                    .unlock(
                        &BlockingCodec {
                            entered: entered.clone(),
                            resume: resume.clone(),
                        },
                        b"synthetic",
                        "synthetic",
                    )
                    .unwrap();
                let reading = std::thread::spawn(move || {
                    super::query_entry_page(host_handle, token.handle, token.epoch, 0, query())
                });
                entered.wait();
                if shutdown {
                    host.shutdown();
                } else {
                    host.lock(token.handle).unwrap();
                }
                resume.wait();
                let expected = if shutdown {
                    super::BridgeReadError::InvalidHandle
                } else {
                    super::BridgeReadError::StaleEpoch
                };
                assert_eq!(
                    reading.join().unwrap().err(),
                    Some(expected),
                    "shutdown={shutdown}"
                );
                assert!(
                    super::query_entry_page(host_handle, token.handle, token.epoch, 0, query())
                        .is_err()
                );
                host.shutdown();
                super::super::hosts().remove(host_handle).unwrap();
                assert!(matches!(
                    super::query_entry_page(host_handle, token.handle, token.epoch, 0, query()),
                    Err(super::BridgeReadError::InvalidHandle)
                ));
            }
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryUnlockError {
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
    StorageUnavailable,
    RecoveryRequired,
    CommitUncertain,
    Internal,
}
#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn recovery_unlock_error(s: super::Status) -> BridgeRecoveryUnlockError {
    use super::Status;
    match s {
        Status::InvalidArgument => BridgeRecoveryUnlockError::InvalidArgument,
        Status::InvalidHandle => BridgeRecoveryUnlockError::InvalidHandle,
        Status::Locked => BridgeRecoveryUnlockError::Locked,
        Status::StaleEpoch => BridgeRecoveryUnlockError::StaleEpoch,
        Status::AuthenticationFailed => BridgeRecoveryUnlockError::AuthenticationFailed,
        Status::InvalidDatabase => BridgeRecoveryUnlockError::InvalidDatabase,
        Status::InvalidKeyFile => BridgeRecoveryUnlockError::InvalidKeyFile,
        Status::UnsupportedFormat => BridgeRecoveryUnlockError::UnsupportedFormat,
        Status::ResourceLimit | Status::BufferTooSmall => BridgeRecoveryUnlockError::ResourceLimit,
        Status::Conflict => BridgeRecoveryUnlockError::Conflict,
        Status::NotFound => BridgeRecoveryUnlockError::NotFound,
        Status::StorageUnavailable => BridgeRecoveryUnlockError::StorageUnavailable,
        Status::RecoveryRequired => BridgeRecoveryUnlockError::RecoveryRequired,
        Status::CommitUncertain => BridgeRecoveryUnlockError::CommitUncertain,
        _ => BridgeRecoveryUnlockError::Internal,
    }
}
#[derive(Clone)]
pub struct BridgeRecoveryUnlock {
    pub host: u64,
    pub source: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub vault_name: Option<String>,
    pub writer: u64,
    pub authority: u64,
    pub registration: u64,
}
pub fn restore_vault(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
    password: String,
) -> Result<BridgeRecoveryUnlock, BridgeRecoveryUnlockError> {
    let password = zeroize::Zeroizing::new(password);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::restore_vault_typed(host_handle, source_handle, registration, &password)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, registration, password);
        Err(BridgeRecoveryUnlockError::UnsupportedFormat)
    }
}
/// Exact cleanup only when platform adoption failed or caller intent expired.
pub(crate) fn abandon_recovery_unlock(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    writer: u64,
) -> Result<(), BridgeRecoveryUnlockError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::abandon_recovery_unlock_typed(host_handle, session_handle, epoch, writer)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, session_handle, epoch, writer);
        Err(BridgeRecoveryUnlockError::UnsupportedFormat)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[flutter_rust_bridge::frb(unignore)]
pub enum BridgeRecoveryCleanupError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
    CommitUncertain,
    Internal,
}
#[flutter_rust_bridge::frb(unignore)]
pub struct BridgeRecoveryCleanupResult {
    pub host: u64,
    pub source: u64,
    pub registration: u64,
    pub source_epoch: u64,
}
pub(crate) fn cleanup_saved_recovery(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
) -> Result<BridgeRecoveryCleanupResult, BridgeRecoveryCleanupError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::cleanup_saved_recovery_typed(host_handle, source_handle, registration)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, registration);
        Err(BridgeRecoveryCleanupError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeAttachmentExportError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    CommitUncertain,
    Internal,
}
impl From<vault_domain::CoreError> for BridgeAttachmentExportError {
    fn from(error: vault_domain::CoreError) -> Self {
        use vault_domain::CoreError;
        match error {
            CoreError::InvalidArgument => Self::InvalidArgument,
            CoreError::InvalidHandle => Self::InvalidHandle,
            CoreError::Locked => Self::Locked,
            CoreError::StaleEpoch => Self::StaleEpoch,
            CoreError::Conflict => Self::Conflict,
            CoreError::NotFound => Self::NotFound,
            CoreError::ResourceLimit => Self::ResourceLimit,
            _ => Self::Internal,
        }
    }
}
#[flutter_rust_bridge::frb(unignore)]
pub struct BridgeAttachmentExportResult {
    pub host: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
    pub revision: u64,
}
pub(crate) fn export_entry_attachment(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    registration: u64,
    entry_id: String,
    attachment_name: String,
    expected_revision: u64,
) -> Result<BridgeAttachmentExportResult, BridgeAttachmentExportError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::export_entry_attachment_typed(
            host_handle,
            session_handle,
            epoch,
            registration,
            &entry_id,
            &attachment_name,
            expected_revision,
        )
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            registration,
            entry_id,
            attachment_name,
            expected_revision,
        );
        Err(BridgeAttachmentExportError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeEditingAuthorizationError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    UnsupportedFormat,
    Conflict,
    ExternalModification,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
    CommitUncertain,
    Internal,
}
#[derive(Clone)]
pub struct BridgeEditingAuthorization {
    pub host: u64,
    pub source: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
    pub writer: u64,
    pub authority: u64,
    pub revision: u64,
    pub saved_revision: u64,
    pub source_epoch: u64,
    pub reused_writer: bool,
}
#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn editing_authorization_error(e: super::Status) -> BridgeEditingAuthorizationError {
    use super::Status;
    match e {
        Status::InvalidArgument => BridgeEditingAuthorizationError::InvalidArgument,
        Status::InvalidHandle => BridgeEditingAuthorizationError::InvalidHandle,
        Status::Locked => BridgeEditingAuthorizationError::Locked,
        Status::StaleEpoch => BridgeEditingAuthorizationError::StaleEpoch,
        Status::UnsupportedFormat => BridgeEditingAuthorizationError::UnsupportedFormat,
        Status::Conflict => BridgeEditingAuthorizationError::Conflict,
        Status::ExternalModification => BridgeEditingAuthorizationError::ExternalModification,
        Status::NotFound => BridgeEditingAuthorizationError::NotFound,
        Status::ResourceLimit | Status::BufferTooSmall => {
            BridgeEditingAuthorizationError::ResourceLimit
        }
        Status::StorageUnavailable => BridgeEditingAuthorizationError::StorageUnavailable,
        Status::RecoveryRequired => BridgeEditingAuthorizationError::RecoveryRequired,
        Status::CommitUncertain => BridgeEditingAuthorizationError::CommitUncertain,
        _ => BridgeEditingAuthorizationError::Internal,
    }
}
#[allow(clippy::too_many_arguments)]
pub(crate) fn authorize_vault_editing(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
    session_handle: u64,
    epoch: u64,
    expected_revision: u64,
    previous_writer: Option<u64>,
    previous_authority: Option<u64>,
) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::authorize_vault_editing_typed(
            host_handle,
            source_handle,
            registration,
            session_handle,
            epoch,
            expected_revision,
            previous_writer,
            previous_authority,
        )
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (
            host_handle,
            source_handle,
            registration,
            session_handle,
            epoch,
            expected_revision,
            previous_writer,
            previous_authority,
        );
        Err(BridgeEditingAuthorizationError::UnsupportedFormat)
    }
}
pub(crate) fn confirm_editing_authorization(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
    session_handle: u64,
    epoch: u64,
    writer: u64,
    authority: u64,
) -> Result<(), BridgeEditingAuthorizationError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::confirm_editing_authorization_typed(
            host_handle,
            source_handle,
            registration,
            session_handle,
            epoch,
            writer,
            authority,
        )
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (
            host_handle,
            source_handle,
            registration,
            session_handle,
            epoch,
            writer,
            authority,
        );
        Err(BridgeEditingAuthorizationError::UnsupportedFormat)
    }
}
pub(crate) fn abandon_editing_authorization(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    writer: u64,
    authority: u64,
    reused_writer: bool,
) -> Result<(), BridgeEditingAuthorizationError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::abandon_editing_authorization_typed(
            host_handle,
            session_handle,
            epoch,
            writer,
            authority,
            reused_writer,
        )
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            writer,
            authority,
            reused_writer,
        );
        Err(BridgeEditingAuthorizationError::UnsupportedFormat)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryDisposition {
    None,
    Unsaved,
    AlreadySaved,
    Conflict,
}

#[flutter_rust_bridge::frb(unignore)]
pub enum BridgeUnlockRecoveryAction {
    Authenticate,
    ResumeSubmittedSave,
    RequirePassword,
    RetireSavedRecord,
    ReportExternalConflict,
    ReportAuthenticationConflict,
}

/// Decide how to proceed from a verified recovery disposition. A failed
/// recovery authentication may only restart after the recovery state changes
/// to a confirmed save or an external conflict.
pub(crate) fn plan_unlock_recovery(
    disposition: BridgeRecoveryDisposition,
    can_authenticate_recovery: bool,
    rechecking_authentication_conflict: bool,
) -> BridgeUnlockRecoveryAction {
    use BridgeRecoveryDisposition as Disposition;
    use BridgeUnlockRecoveryAction as Action;

    match disposition {
        Disposition::AlreadySaved => Action::RetireSavedRecord,
        Disposition::Conflict => Action::ReportExternalConflict,
        _ if rechecking_authentication_conflict => Action::ReportAuthenticationConflict,
        Disposition::None => Action::Authenticate,
        Disposition::Unsaved if can_authenticate_recovery => Action::ResumeSubmittedSave,
        Disposition::Unsaved => Action::RequirePassword,
    }
}

pub enum BridgeUnlockStep {
    PrepareQuickMetadata,
    RetireSavedRecovery,
    AuthorizeRecovery,
    AuthenticateReadOnly,
    AuthenticateWithWriter,
    AuthenticateRecovery,
    PublishOrdinary,
    PublishRecovery,
    ResumeSave,
    ReportSaveConflict,
    FinishPresentation,
    RejectReceipt,
    CloseFailedSource,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeUnlockStepResult {
    Done,
    Cancelled,
    Failed,
    Conflict,
    Interrupted,
    MetadataUnavailable,
    RecoveredPresentationFailed,
}

#[flutter_rust_bridge::frb(sync)]
pub fn classify_unlock_step_failure(
    step: BridgeUnlockStep,
    code: Option<String>,
) -> BridgeUnlockStepResult {
    use BridgeUnlockStep::*;
    use BridgeUnlockStepResult::*;
    match (step, code.as_deref()) {
        (_, Some("vault_revocation_unconfirmed" | "unlock_retirement_unconfirmed")) => Interrupted,
        (RetireSavedRecovery, Some("core_15")) => Interrupted,
        (AuthenticateRecovery, Some("external_modification" | "core_10")) => Conflict,
        (PrepareQuickMetadata, Some("quick_unlock" | "file_access")) => MetadataUnavailable,
        _ => Failed,
    }
}

pub enum BridgeUnlockWorkflowResult {
    Published,
    Cancelled,
    RequirePassword,
    RecoveryUnavailable,
    ExternalModification,
    RetirementUnconfirmed,
    Failed,
}

pub enum BridgeUnlockPreflight {
    Ready,
    RecoveryReady,
    Cancelled,
    Failed,
}

pub async fn run_unlock_workflow(
    window: &BridgeWindowSelection,
    using_password: bool,
    refresh_source: impl Fn() -> DartFnFuture<BridgeUnlockPreflight>,
    prepare_source: impl Fn() -> DartFnFuture<BridgeUnlockPreflight>,
    read_recovery: impl Fn() -> DartFnFuture<Option<BridgeRecoveryDisposition>>,
    perform: impl Fn(BridgeUnlockStep) -> DartFnFuture<BridgeUnlockStepResult>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> BridgeUnlockWorkflowResult {
    run_window_unlock_workflow(
        window,
        None,
        using_password,
        refresh_source,
        prepare_source,
        read_recovery,
        perform,
        is_current,
    )
    .await
}

async fn run_window_unlock_workflow(
    window: &BridgeWindowSelection,
    document: Option<&super::document_source_handoff::Owner>,
    using_password: bool,
    refresh_source: impl Fn() -> DartFnFuture<BridgeUnlockPreflight>,
    prepare_source: impl Fn() -> DartFnFuture<BridgeUnlockPreflight>,
    read_recovery: impl Fn() -> DartFnFuture<Option<BridgeRecoveryDisposition>>,
    perform: impl Fn(BridgeUnlockStep) -> DartFnFuture<BridgeUnlockStepResult>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> BridgeUnlockWorkflowResult {
    use BridgeUnlockPreflight as Preflight;
    use BridgeUnlockStep as Step;
    use BridgeUnlockStepResult as Reply;
    use BridgeUnlockWorkflowResult as Outcome;
    if !is_current().await {
        return Outcome::Cancelled;
    }
    let Some((selection, generation)) = window.begin_unlock_workflow() else {
        return Outcome::Cancelled;
    };
    let current =
        || async { is_current().await && window.authentication_is_current(&selection, generation) };
    if !current().await {
        return Outcome::Cancelled;
    }
    let refreshed = refresh_source().await;
    if !current().await {
        return Outcome::Cancelled;
    }
    match refreshed {
        Preflight::Ready | Preflight::RecoveryReady => {}
        Preflight::Cancelled => return Outcome::Cancelled,
        Preflight::Failed => return Outcome::Failed,
    }
    let document_source = match document {
        Some(document) => match document.current() {
            Ok(Some(source)) if source.selection == selection => Some((document, source)),
            Ok(_) => return Outcome::Cancelled,
            Err(_) => return Outcome::Failed,
        },
        None => None,
    };
    let document_is_current = || {
        document_source
            .as_ref()
            .is_none_or(|(owner, source)| owner.current().ok().flatten().as_ref() == Some(source))
    };
    let active = || async { current().await && document_is_current() };
    let prepared = prepare_source().await;
    if !active().await {
        return Outcome::Cancelled;
    }
    let has_recovery_authentication = match prepared {
        Preflight::Ready => false,
        Preflight::RecoveryReady => true,
        Preflight::Cancelled => return Outcome::Cancelled,
        Preflight::Failed => return Outcome::Failed,
    };
    // Keep the attempt active through presentation and any revocation. Preflight
    // can show a system file picker before quick authentication starts.
    let activity = WindowUnlockActivity { window, generation };
    let tracked_step = |step| {
        let activity = &activity;
        let perform = &perform;
        let selection = &selection;
        let document_source = &document_source;
        let document_is_current = &document_is_current;
        async move {
            if matches!(step, Step::CloseFailedSource) {
                return match document_source {
                    Some((owner, source)) => activity.close_failed_source(owner, source),
                    None => Reply::Done,
                };
            }
            let authenticating = matches!(
                step,
                Step::AuthenticateReadOnly
                    | Step::AuthenticateWithWriter
                    | Step::AuthenticateRecovery
            );
            if authenticating && (!document_is_current() || !activity.begin()) {
                return Reply::Cancelled;
            }
            let publishing = matches!(step, Step::PublishOrdinary | Step::PublishRecovery);
            if publishing
                && (!document_is_current()
                    || !activity
                        .window
                        .authentication_is_current(selection, generation))
            {
                return Reply::Cancelled;
            }
            let rejecting = matches!(step, Step::RejectReceipt);
            let reply = perform(step).await;
            // Any non-confirming revocation reply leaves the exact receipt unresolved.
            let unconfirmed = reply == Reply::Interrupted || (rejecting && reply != Reply::Done);
            if unconfirmed && document_is_current() {
                activity.interrupt();
            }
            reply
        }
    };
    let outcome = super::unlock_handoff::run_workflow(
        using_password,
        has_recovery_authentication,
        read_recovery,
        tracked_step,
        active,
    )
    .await;
    if window.lock_state().authentication_interrupted(generation) {
        Outcome::RetirementUnconfirmed
    } else {
        outcome
    }
}

struct WindowUnlockActivity<'a> {
    window: &'a BridgeWindowSelection,
    generation: u64,
}

impl WindowUnlockActivity<'_> {
    fn begin(&self) -> bool {
        self.window
            .lock_state()
            .begin_authentication(self.generation)
    }

    fn finish(&self) {
        self.window
            .lock_state()
            .finish_authentication(self.generation);
    }

    fn interrupt(&self) {
        let mut lock = self.window.lock_state();
        if lock.authentication_generation() == Some(self.generation) {
            lock.observe(Some(false));
        }
    }

    fn close_failed_source(
        &self,
        owner: &super::document_source_handoff::Owner,
        expected: &BridgeDocumentSource,
    ) -> BridgeUnlockStepResult {
        let mut lock = self.window.lock_state();
        if lock.authentication_generation() != Some(self.generation) {
            return BridgeUnlockStepResult::Done;
        }
        if owner.withdraw_failed_unlock(expected).is_ok() {
            return BridgeUnlockStepResult::Done;
        }
        lock.observe(Some(false));
        BridgeUnlockStepResult::Interrupted
    }
}

impl Drop for WindowUnlockActivity<'_> {
    fn drop(&mut self) {
        self.finish();
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryDirectoryTask {
    Inspect,
    Cleanup,
    RetireForUnlock,
}

pub struct BridgeRecoveryDirectoryGrant {
    pub selection: Option<String>,
    pub host: u64,
    pub source: u64,
    pub registration: u64,
}

pub struct BridgeRecoveryDirectoryBorrow {
    pub grant: Option<BridgeRecoveryDirectoryGrant>,
    pub error: Option<String>,
    pub can_reselect: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryDirectoryError {
    Stale,
    Unavailable,
    InvalidScope,
    BorrowFailed,
    Uncertain,
    UnlockUnavailable,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
}

pub async fn run_scoped_recovery(
    task: BridgeRecoveryDirectoryTask,
    selection: Option<String>,
    needs_refresh: bool,
    refresh: impl Fn(String) -> DartFnFuture<BridgeRecoveryDirectoryBorrow>,
    borrow: impl Fn(String) -> DartFnFuture<BridgeRecoveryDirectoryBorrow>,
    release: impl Fn() -> DartFnFuture<bool>,
    current: impl Fn() -> DartFnFuture<bool>,
) -> Result<Option<BridgeRecoveryDisposition>, BridgeRecoveryDirectoryError> {
    crate::recovery_directory::run(
        task,
        selection,
        needs_refresh,
        refresh,
        borrow,
        release,
        current,
    )
    .await
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[flutter_rust_bridge::frb(unignore)]
pub enum BridgeRecoveryStateError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
    Internal,
}
#[flutter_rust_bridge::frb(unignore)]
pub struct BridgeRecoveryState {
    pub host: u64,
    pub source: u64,
    pub source_epoch: u64,
    pub registration: u64,
    pub disposition: BridgeRecoveryDisposition,
}
pub(crate) fn query_recovery_state(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
) -> Result<BridgeRecoveryState, BridgeRecoveryStateError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::query_recovery_state_typed(host_handle, source_handle, registration)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, registration);
        Err(BridgeRecoveryStateError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeVaultCreationError {
    InvalidArgument,
    InvalidHandle,
    StaleEpoch,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
    CommitUncertain,
    Internal,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeVaultCreationPhase {
    ReadyToCreate,
    Created,
    NeedsReconciliation,
}
#[derive(Clone)]
pub struct BridgeVaultCreationReceipt {
    pub host: u64,
    pub request: u64,
    pub registration: u64,
    pub phase: BridgeVaultCreationPhase,
}
pub fn prepare_vault_creation(
    host_handle: u64,
    registration: u64,
    title: String,
    password: String,
) -> Result<BridgeVaultCreationReceipt, BridgeVaultCreationError> {
    let password = zeroize::Zeroizing::new(password);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::vault_creation::prepare(host_handle, registration, &title, &password)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, registration, title, password);
        Err(BridgeVaultCreationError::InvalidHandle)
    }
}
pub(crate) fn query_vault_creation(
    host_handle: u64,
    registration: u64,
) -> Result<BridgeVaultCreationReceipt, BridgeVaultCreationError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::vault_creation::query(host_handle, registration)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, registration);
        Err(BridgeVaultCreationError::InvalidHandle)
    }
}
pub fn run_vault_creation(
    host_handle: u64,
    request: u64,
    registration: u64,
    reconcile: bool,
) -> Result<BridgeVaultCreationReceipt, BridgeVaultCreationError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::vault_creation::run(host_handle, request, registration, reconcile)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, request, registration, reconcile);
        Err(BridgeVaultCreationError::InvalidHandle)
    }
}
pub(crate) fn cancel_vault_creation(
    host_handle: u64,
    request: u64,
) -> Result<(), BridgeVaultCreationError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::local::vault_creation::cancel(host_handle, request)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, request);
        Err(BridgeVaultCreationError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeQuickUnlockError {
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
    Cancelled,
    Unavailable,
    Uncertain,
}
pub struct BridgeQuickUnlockState {
    pub host: u64,
    pub source: u64,
    pub enabled: bool,
    pub can_enable: bool,
    pub can_disable: bool,
    pub can_authenticate: bool,
}
pub fn query_vault_quick_unlock(
    host_handle: u64,
    source_handle: u64,
    session_handle: Option<u64>,
    epoch: Option<u64>,
) -> Result<BridgeQuickUnlockState, BridgeQuickUnlockError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::typed_quick::query(host_handle, source_handle, session_handle, epoch)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, session_handle, epoch);
        Err(BridgeQuickUnlockError::Unavailable)
    }
}
/// Operation numbers increase within each host/source lifecycle.
pub fn configure_vault_quick_unlock(
    host_handle: u64,
    source_handle: u64,
    session_handle: u64,
    epoch: u64,
    operation: u64,
    enabled: bool,
    authenticator_available: bool,
    presentation: Option<String>,
) -> Result<BridgeQuickUnlockState, BridgeQuickUnlockError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        use BridgeQuickUnlockError as Error;
        let query = || {
            super::typed_quick::query(
                host_handle,
                source_handle,
                Some(session_handle),
                Some(epoch),
            )
        };
        let available = query()?;
        if enabled && (!available.can_enable || !authenticator_available)
            || !enabled && !available.can_disable
        {
            return Err(Error::Conflict);
        }
        let action = if enabled {
            super::typed_quick::enable
        } else {
            super::typed_quick::disable
        };
        let publish = |state| {
            super::typed_quick::publish_configuration_result(
                host_handle,
                source_handle,
                vault_application::SessionToken {
                    handle: session_handle,
                    epoch,
                },
                operation,
                state,
            )
        };
        let failure = match action(
            host_handle,
            source_handle,
            session_handle,
            epoch,
            operation,
            presentation.as_deref(),
        ) {
            Ok(state) if state.enabled == enabled => return Ok(state),
            Err(
                error @ (Error::Cancelled
                | Error::InvalidHandle
                | Error::Locked
                | Error::StaleEpoch),
            ) => return Err(error),
            Ok(_) => Error::Uncertain,
            Err(error) => error,
        };
        match query() {
            Ok(state) if state.enabled == enabled => publish(state),
            Err(error @ (Error::InvalidHandle | Error::Locked | Error::StaleEpoch)) => Err(error),
            _ => Err(failure),
        }
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (
            host_handle,
            source_handle,
            session_handle,
            epoch,
            operation,
            enabled,
            authenticator_available,
            presentation,
        );
        Err(BridgeQuickUnlockError::Unavailable)
    }
}

/// A cancellation retires this operation and supersedes older queued starts.
pub fn cancel_vault_quick_unlock(
    host_handle: u64,
    source_handle: u64,
    operation: u64,
) -> Result<(), BridgeQuickUnlockError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::typed_quick::cancel(host_handle, source_handle, operation)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, operation);
        Err(BridgeQuickUnlockError::Unavailable)
    }
}
pub fn quick_unlock_vault(
    host_handle: u64,
    source_handle: u64,
    request_editable: bool,
    unlock_attempt: u64,
) -> Result<BridgeVaultUnlock, BridgeQuickUnlockError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        super::typed_quick::authenticate(
            host_handle,
            source_handle,
            request_editable,
            unlock_attempt,
        )
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, request_editable, unlock_attempt);
        Err(BridgeQuickUnlockError::Unavailable)
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct BridgeDocumentSource {
    pub host: u64,
    pub source: u64,
    pub selection: String,
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeDocumentSourceOwner {
    owner: std::sync::Arc<super::document_source_handoff::Owner>,
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeDocumentRetirement {
    result:
        futures::future::Shared<futures::future::BoxFuture<'static, Result<(), BridgeReadError>>>,
}
impl BridgeDocumentRetirement {
    pub async fn confirmation(&self) -> Result<(), BridgeReadError> {
        self.result.clone().await
    }
}

impl BridgeDocumentSourceOwner {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self {
            owner: Default::default(),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn creation_form(&self) -> Result<BridgeCreationForm, BridgeReadError> {
        Ok(BridgeCreationForm {
            owner: self.owner.creation_form()?,
        })
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn current(&self) -> Result<Option<BridgeDocumentSource>, BridgeReadError> {
        self.owner.current()
    }

    pub async fn run_unlock_workflow(
        &self,
        window: &BridgeWindowSelection,
        using_password: bool,
        refresh_source: impl Fn() -> DartFnFuture<BridgeUnlockPreflight>,
        prepare_source: impl Fn() -> DartFnFuture<BridgeUnlockPreflight>,
        read_recovery: impl Fn() -> DartFnFuture<Option<BridgeRecoveryDisposition>>,
        perform: impl Fn(BridgeUnlockStep) -> DartFnFuture<BridgeUnlockStepResult>,
        is_current: impl Fn() -> DartFnFuture<bool>,
    ) -> BridgeUnlockWorkflowResult {
        run_window_unlock_workflow(
            window,
            Some(&self.owner),
            using_password,
            refresh_source,
            prepare_source,
            read_recovery,
            perform,
            is_current,
        )
        .await
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn retry(&self) -> Result<(), BridgeReadError> {
        self.owner.retry()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn retire(
        &self,
        retain: bool,
        selection: Option<String>,
        has_clipboard: bool,
        clear: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
        release: impl Fn(String) -> DartFnFuture<bool> + Send + Sync + 'static,
        release_creation: impl Fn(String) -> DartFnFuture<bool> + Send + Sync + 'static,
    ) -> BridgeDocumentRetirement {
        use futures::FutureExt;
        let owner = self.owner.clone();
        let retired = owner.retire(retain, selection);
        let result = async move {
            owner
                .finish_withdrawal(
                    has_clipboard,
                    None,
                    retired.is_ok(),
                    clear,
                    release,
                    release_creation,
                )
                .await
        }
        .boxed()
        .shared();
        BridgeDocumentRetirement { result }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn selection_retirements(&self) -> BridgeSelectionRetirements {
        BridgeSelectionRetirements {
            creation_owner: self.owner.clone(),
            ..BridgeSelectionRetirements::new()
        }
    }

    pub async fn adopt(
        &self,
        path: String,
        has_clipboard: bool,
        clear: impl Fn() -> DartFnFuture<bool>,
        release: impl Fn(String) -> DartFnFuture<bool>,
        release_creation: impl Fn(String) -> DartFnFuture<bool>,
        selection: String,
        current: impl Fn() -> DartFnFuture<bool>,
        present: impl Fn() -> DartFnFuture<bool>,
    ) -> Result<(), BridgeReadError> {
        let withdraw = |candidate| {
            self.owner.finish_withdrawal(
                has_clipboard,
                Some(candidate),
                true,
                clear,
                release,
                release_creation,
            )
        };
        self.owner
            .adopt(path, selection, current, withdraw, present)
            .await?;
        Ok(())
    }
}

/// Lifecycle owner for a document-provider entry workflow; no platform state.
#[flutter_rust_bridge::frb(sync)]
pub fn create_document_host() -> Result<u64, BridgeReadError> {
    super::hosts().create().map_err(BridgeReadError::from)
}
#[flutter_rust_bridge::frb(sync)]
pub fn close_document_host(host_handle: u64) -> Result<(), BridgeReadError> {
    match super::destroy_host(host_handle) {
        Ok(()) | Err(vault_domain::CoreError::InvalidHandle) => Ok(()),
        Err(error) => Err(error.into()),
    }
}
/// Lock a selected source without discarding its host or file identity.
pub(crate) fn lock_vault_sessions(host_handle: u64) -> Result<(), BridgeReadError> {
    super::lock_host_sessions(host_handle).map_err(BridgeReadError::from)
}
/// Publish a prepared source and retire the exact previous owner.
#[flutter_rust_bridge::frb(sync)]
pub fn adopt_vault_source(
    candidate_host: u64,
    candidate_source: u64,
    previous_host: Option<u64>,
) -> Result<(), BridgeReadError> {
    super::adopt_vault_source(candidate_host, candidate_source, previous_host)
        .map_err(BridgeReadError::from)
}

/// The UI supplies elapsed time since the last activity and schedules the next
/// wake-up. Rust returns zero when the window must lock.
pub async fn idle_lock_remaining_ms(directory: String, elapsed_ms: u32) -> u32 {
    super::app_preferences::idle_remaining_ms(std::path::Path::new(&directory), elapsed_ms)
}

pub struct BridgeIdleLockReadBudget {
    pub max_wait_ms: u32,
    pub unavailable_remaining_ms: u32,
}

#[flutter_rust_bridge::frb(sync)]
pub fn idle_lock_read_budget() -> BridgeIdleLockReadBudget {
    super::app_preferences::idle_lock_read_budget()
}

pub fn open_document_source(
    host_handle: u64,
    encrypted_path: String,
) -> Result<u64, BridgeReadError> {
    super::document_entry::open(host_handle, &encrypted_path)
}
#[flutter_rust_bridge::frb(sync)]
pub fn prepare_unlock_attempt(
    host_handle: u64,
    source_handle: u64,
) -> Result<u64, BridgeUnlockError> {
    super::typed_unlock::attempts::register(host_handle, source_handle)
        .map_err(super::typed_unlock::error)
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_unlock_attempt(
    host_handle: u64,
    source_handle: u64,
    attempt: u64,
    session_handle: u64,
    epoch: u64,
) -> Result<(), BridgeUnlockError> {
    super::typed_unlock::attempts::claim(
        host_handle,
        source_handle,
        attempt,
        vault_application::SessionToken {
            handle: session_handle,
            epoch,
        },
    )
    .map(|_| ())
    .map_err(super::typed_unlock::error)
}

#[flutter_rust_bridge::frb(sync)]
pub fn close_unlock_attempt(
    host_handle: u64,
    source_handle: u64,
    attempt: u64,
) -> Result<(), BridgeUnlockError> {
    match super::typed_unlock::attempts::close(host_handle, source_handle, attempt) {
        Ok(()) | Err(vault_domain::CoreError::InvalidHandle) => Ok(()),
        Err(error) => Err(super::typed_unlock::error(error)),
    }
}

/// An authentication result remains provisional until the shared handoff completes.
pub struct BridgeUnlockAuthentication {
    pub unlock: Option<BridgeVaultUnlock>,
    pub recovery: Option<BridgeRecoveryUnlock>,
}

pub struct BridgeUnlockHandoff {
    pub unlock: BridgeVaultUnlock,
    pub writer: Option<u64>,
    pub authority: Option<u64>,
}

#[derive(Clone)]
pub struct BridgeUnlockPreparation {
    pub host: u64,
    pub source: u64,
    pub selection: String,
    pub ticket: String,
    pub request_editable: bool,
    pub can_authorize: bool,
    pub unlock_attempt: Option<u64>,
    pub recovery_registration: Option<u64>,
}

#[allow(clippy::too_many_arguments)]
pub async fn run_unlock_handoff(
    selection: String,
    prepare: impl Fn(String) -> DartFnFuture<Option<BridgeUnlockPreparation>>,
    cancel_preparation: impl Fn(String) -> DartFnFuture<bool>,
    authenticate: impl Fn(BridgeUnlockPreparation) -> DartFnFuture<BridgeUnlockAuthentication>,
    authorize: impl Fn(BridgeVaultUnlock) -> DartFnFuture<Option<BridgeEditingAuthorization>>,
    handoff: impl Fn(BridgeUnlockHandoff, Option<BridgeRecoveryUnlock>) -> DartFnFuture<bool>,
    withdraw_handoff: impl Fn(BridgeVaultUnlock) -> DartFnFuture<bool>,
    close: impl Fn() -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeUnlockHandoff, BridgeReadError> {
    super::unlock_handoff::prepare_and_run(
        selection,
        prepare,
        cancel_preparation,
        authenticate,
        authorize,
        handoff,
        withdraw_handoff,
        close,
        is_current,
    )
    .await
}

#[derive(Clone)]
pub struct BridgeEditingSessionIdentity {
    pub host: u64,
    pub session: u64,
    pub epoch: u64,
}

pub struct BridgeSelectedEditingScope {
    pub session: Option<BridgeEditingScope>,
}

#[derive(Clone)]
pub struct BridgeEditingScope {
    pub source: u64,
    pub registration: u64,
    /// Session the platform reply names; Rust compares it with the request.
    pub reply_host: u64,
    pub reply_handle: u64,
    pub reply_epoch: u64,
    pub ticket: String,
    pub previous_writer: Option<u64>,
    pub previous_authority: Option<u64>,
}

pub async fn run_selected_editing_authorization(
    selection: Option<String>,
    session: Option<BridgeEditingSessionIdentity>,
    expected_revision: Option<u64>,
    select: impl Fn(String) -> DartFnFuture<Option<BridgeSelectedEditingScope>>,
    adopt: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<bool>,
    close: impl Fn(u64, bool) -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<bool, BridgeEditingAuthorizationError> {
    super::unlock_handoff::selected_editing(
        selection,
        session,
        expected_revision,
        select,
        adopt,
        close,
        is_current,
    )
    .await
}

pub async fn run_document_editing_authorization(
    session: BridgeEditingSessionIdentity,
    source: u64,
    editable: bool,
    open: impl Fn() -> DartFnFuture<Option<u64>>,
    close: impl Fn(u64) -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError> {
    super::unlock_handoff::document_editing(session, source, editable, open, close, is_current)
        .await
}

#[allow(clippy::too_many_arguments)]
pub async fn run_editing_handoff(
    host: u64,
    source: u64,
    registration: u64,
    session: u64,
    epoch: u64,
    expected_revision: Option<u64>,
    previous_writer: Option<u64>,
    previous_authority: Option<u64>,
    adopt: impl Fn(BridgeEditingAuthorization) -> DartFnFuture<bool>,
    claim: impl Fn(BridgeEditingAuthorization) -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError> {
    super::unlock_handoff::editing(
        host,
        source,
        registration,
        session,
        epoch,
        expected_revision,
        previous_writer,
        previous_authority,
        adopt,
        claim,
        is_current,
    )
    .await
}

#[derive(Clone, Copy)]
pub enum BridgeInputCheck {
    Valid,
    Missing,
    TooLong,
    Invalid,
    Duplicate,
    Reserved,
    Limit,
    Mismatch,
}
impl From<vault_domain::input_policy::Check> for BridgeInputCheck {
    fn from(value: vault_domain::input_policy::Check) -> Self {
        use vault_domain::input_policy::Check;
        match value {
            Check::Valid => Self::Valid,
            Check::Required => Self::Missing,
            Check::TooLong => Self::TooLong,
            Check::Invalid => Self::Invalid,
            Check::Duplicate => Self::Duplicate,
            Check::Reserved => Self::Reserved,
            Check::Limit => Self::Limit,
            Check::Mismatch => Self::Mismatch,
        }
    }
}
#[flutter_rust_bridge::frb(sync)]
pub fn check_master_password_input(bytes: u32, confirmation_matches: bool) -> BridgeInputCheck {
    vault_domain::input_policy::password(bytes, confirmation_matches).into()
}
#[flutter_rust_bridge::frb(sync)]
pub fn check_vault_name_input(name: String) -> BridgeInputCheck {
    vault_domain::input_policy::vault_name(&name).into()
}
#[flutter_rust_bridge::frb(sync)]
pub fn check_custom_field_name(name: String, existing: Vec<String>) -> BridgeInputCheck {
    vault_domain::input_policy::custom_field(&name, &existing).into()
}
pub struct BridgeTagSelection {
    pub tags: Vec<String>,
    pub check: BridgeInputCheck,
}
#[flutter_rust_bridge::frb(sync)]
pub fn select_draft_tag(selected: Vec<String>, name: String, choose: bool) -> BridgeTagSelection {
    let (tags, check) = vault_domain::input_policy::select_tag(selected, name, choose);
    BridgeTagSelection {
        tags,
        check: check.into(),
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeCreationOutcome {
    Opened,
    Retry,
    RetrySameDestination,
    SelectAnother,
    OpenCreated,
    CheckDestination,
    CreatedNeedsOpen,
}
#[derive(Clone)]
pub struct BridgeCreationScope {
    pub host: u64,
    pub registration: u64,
    pub selection: Option<String>,
    pub ticket: String,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeCreationGrantSource {
    Current,
    Saved,
    SelectedDirectory,
}

pub struct BridgeCreationScopeReply {
    pub scope: Option<BridgeCreationScope>,
    pub error: Option<String>,
}
pub struct BridgeCreatedLocation {
    pub selection: String,
    pub name: String,
}
pub struct BridgeCreatedLocationReply {
    pub location: Option<BridgeCreatedLocation>,
    pub error: Option<String>,
}
pub struct BridgeCreationSubmission {
    pub location: Option<BridgeCreatedLocation>,
    pub outcome: BridgeCreationOutcome,
    pub error: Option<String>,
}
#[flutter_rust_bridge::frb(sync)]
pub fn creation_flow_outcome(flow: Option<u64>, failure: Option<String>) -> BridgeCreationOutcome {
    crate::creation_flow::outcome(flow, failure)
}
#[allow(clippy::too_many_arguments)]
pub async fn submit_creation_flow(
    flow: u64,
    title: String,
    password: String,
    open: impl Fn(String, String) -> DartFnFuture<BridgeCreationScopeReply>,
    renew: impl Fn(
        u64,
        u64,
        String,
        BridgeCreationGrantSource,
    ) -> DartFnFuture<BridgeCreationScopeReply>,
    activate: impl Fn(BridgeVaultCreationReceipt, String) -> DartFnFuture<BridgeCreatedLocationReply>,
    close: impl Fn(String) -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeCreationSubmission, BridgeVaultCreationError> {
    crate::creation_flow::submit(
        flow, title, password, open, renew, activate, close, is_current,
    )
    .await
}
pub struct BridgeCreationFormSelection {
    pub selection: Option<String>,
    pub failure: Option<String>,
}
#[derive(Clone)]
pub struct BridgeCreationFormAttempt {
    pub flow: u64,
    pub host: u64,
    pub selection: Option<String>,
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeCreationForm {
    owner: std::sync::Arc<crate::creation_flow::FormOwner>,
}
impl BridgeCreationForm {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self {
            owner: Default::default(),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn withdraw(&self, shutting_down: bool) -> Result<(), BridgeVaultCreationError> {
        self.owner.withdraw(shutting_down)
    }

    pub async fn finish(
        &self,
        release: impl Fn(String) -> DartFnFuture<bool>,
    ) -> Result<(), BridgeVaultCreationError> {
        self.owner.finish(release).await
    }

    pub async fn run(
        &self,
        can_resume: bool,
        prepare: impl Fn(bool) -> DartFnFuture<Option<BridgeCreationFormSelection>>,
        submit: impl Fn(BridgeCreationFormAttempt) -> DartFnFuture<BridgeCreationOutcome>,
        release: impl Fn(String) -> DartFnFuture<bool>,
        is_current: impl Fn() -> DartFnFuture<bool>,
        transfer: impl Fn() -> DartFnFuture<Option<String>>,
    ) -> Result<Option<BridgeCreationOutcome>, BridgeVaultCreationError> {
        self.owner
            .run(can_resume, prepare, submit, release, is_current, transfer)
            .await
    }
}

pub async fn read_structural_history_scoped(
    scope: BridgeAttachmentRetirementScope,
    open: impl Fn() -> DartFnFuture<BridgeSaveScopeReply>,
    close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
    current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeStructuralHistory, BridgeSaveError> {
    use crate::attachment_handoff::{defer_close, live, prepare_write_scope};
    use BridgeSaveError as Error;
    use std::sync::atomic::{AtomicBool, Ordering};

    let attempted = AtomicBool::new(false);
    let opened = prepare_write_scope(
        scope,
        || {
            attempted.store(true, Ordering::Relaxed);
            open()
        },
        &current,
    )
    .await;
    let result = match (opened.failure.as_deref(), opened.request) {
        (None, Some(request)) => query_structural_history(request),
        (Some(code), _) if super::save_handoff::revoked(code) => Err(Error::StaleEpoch),
        (Some("core_10"), _) => Err(Error::Conflict),
        (Some("core_14"), _) => Err(Error::RecoveryRequired),
        (Some("core_15"), _) => Err(Error::CommitUncertain),
        (None | Some("save_scope_invalid"), _) => Err(Error::InvalidArgument),
        _ => Err(Error::StorageUnavailable),
    };
    let cleanup = if attempted.load(Ordering::Relaxed) && !close().await {
        match defer_close(scope, Box::new(close)) {
            Ok(()) => Err(Error::StorageUnavailable),
            Err(_) => Err(Error::CommitUncertain),
        }
    } else {
        Ok(())
    };
    if !current().await || !live(&scope) {
        return Err(Error::StaleEpoch);
    }
    let history = result?;
    cleanup?;
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        // Scope release may outlive a save or a change to the undo cursor.
        let refreshed = super::hosts()
            .get(scope.host)
            .and_then(|host| {
                host.structural_history_state(
                    vault_application::SessionToken {
                        handle: scope.session,
                        epoch: scope.epoch,
                    },
                    history.binding,
                )
            })
            .map_err(|error| save_error_from_code(super::Status::from(error) as u32))?;
        if refreshed.revision != history.revision
            || refreshed.saved_revision != history.saved_revision
            || refreshed.cursor != history.cursor
            || refreshed.pending != history.pending
            || structural_history_blocked(&refreshed) != history.blocked
        {
            return Err(Error::Conflict);
        }
    }
    Ok(history)
}

pub struct BridgeSaveScopeReply {
    pub request: Option<BridgeSafeSaveRequest>,
    pub failure: Option<String>,
}
pub struct BridgeSaveHandoffResult {
    pub saved: Option<BridgeSaveState>,
    pub error: Option<BridgeSaveError>,
    pub failure: Option<String>,
}
pub struct BridgeSaveGrantReply {
    pub scope: Option<BridgeSelectedEditingScope>,
    pub failure: Option<String>,
}
#[allow(clippy::too_many_arguments)]
pub async fn run_save_handoff(
    host: u64,
    session: u64,
    epoch: u64,
    revision: u64,
    scope: impl Fn() -> DartFnFuture<BridgeSaveScopeReply>,
    policy: impl Fn() -> DartFnFuture<Option<BridgeSafeSavePolicy>>,
    selection: Option<String>,
    select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
    adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
    close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
    refresh: impl Fn(u64, u64) -> DartFnFuture<bool>,
    close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> BridgeSaveHandoffResult {
    let retirement = BridgeAttachmentRetirementScope {
        host,
        session,
        epoch,
    };
    let blocked = match super::attachment_handoff::retry_current(retirement, &is_current).await {
        Ok(()) => None,
        Err(BridgeReadError::StaleEpoch) => Some("core_4"),
        Err(_) => Some("save_scope_unavailable"),
    };
    if let Some(failure) = blocked {
        return BridgeSaveHandoffResult {
            saved: None,
            error: None,
            failure: Some(failure.into()),
        };
    }
    let close = std::sync::Arc::new(close);
    crate::save_handoff::run(
        host,
        session,
        epoch,
        revision,
        scope,
        policy,
        |revision| {
            super::save_handoff::renew_writer(
                selection.clone(),
                BridgeEditingSessionIdentity {
                    host,
                    session,
                    epoch,
                },
                revision,
                &select_grant,
                &adopt_grant,
                &close_grant,
                &is_current,
            )
        },
        refresh,
        || {
            let close = close.clone();
            async move {
                if close().await {
                    return Ok(true);
                }
                super::attachment_handoff::defer_close(retirement, Box::new(move || close()))?;
                Ok(false)
            }
        },
        &is_current,
    )
    .await
}

pub struct BridgeMutationExecution {
    pub unchanged: bool,
    pub revision: Option<u64>,
    pub failure: Option<String>,
}
pub struct BridgeConfirmedMutationAttempt {
    pub saved: bool,
    pub revoked: bool,
    pub failure: Option<String>,
}

pub struct BridgeMutationRetryNotice {
    pub accepted: bool,
    pub unconfirmed: bool,
    pub backup_failed: bool,
}

pub enum BridgeConfirmedMutationOutcome {
    Saved,
    Revoked,
    Conflict,
    Failed,
}

#[derive(Clone, PartialEq, Eq)]
pub struct BridgeHistoryMutationTarget {
    pub host: u64,
    pub session: u64,
    pub epoch: u64,
    pub entry_id: String,
    pub deleting: bool,
    pub index: u64,
    pub revision: u64,
}

pub enum BridgeHistoryRunResult {
    Saved,
    Incomplete,
    NeedsAuthorization,
    AcceptedNeedsAuthorization,
}

pub struct BridgeHistoryRunOutcome {
    pub result: BridgeHistoryRunResult,
    pub failure: Option<String>,
}

impl BridgeHistoryRunOutcome {
    fn with_result(result: BridgeHistoryRunResult) -> Self {
        Self {
            result,
            failure: None,
        }
    }

    fn failed(code: String) -> Self {
        Self {
            result: BridgeHistoryRunResult::Incomplete,
            failure: Some(code),
        }
    }
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeMutationCoordinator {
    receipt: crate::mutation_flow::Receipt,
}
impl BridgeMutationCoordinator {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self {
            receipt: crate::mutation_flow::Receipt::default(),
        }
    }
    #[flutter_rust_bridge::frb(sync)]
    pub fn pending_revision(&self) -> Option<u64> {
        self.receipt.revision()
    }
    #[flutter_rust_bridge::frb(sync)]
    pub fn retry_blocked(&self) -> bool {
        self.receipt.blocked()
    }
    #[flutter_rust_bridge::frb(sync)]
    pub fn record_accepted(&self, revision: u64) -> bool {
        self.receipt.record(revision)
    }
    #[flutter_rust_bridge::frb(sync)]
    pub fn next_action(&self, staged: bool) -> BridgeMutationRetryAction {
        self.receipt.action(staged)
    }
    pub async fn retry_confirmed(
        &self,
        context: BridgeSaveFailureContext,
        attempt: impl Fn() -> DartFnFuture<BridgeConfirmedMutationAttempt>,
        confirm_retry: impl Fn(BridgeMutationRetryNotice) -> DartFnFuture<bool>,
        is_current: impl Fn() -> DartFnFuture<bool>,
    ) -> BridgeConfirmedMutationOutcome {
        self.receipt
            .retry_confirmed(context, attempt, confirm_retry, is_current)
            .await
    }
    #[allow(clippy::too_many_arguments)]
    pub async fn run_history(
        &self,
        target: BridgeHistoryMutationTarget,
        selection: Option<String>,
        select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
        adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
        close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
        open: impl Fn() -> DartFnFuture<BridgeSaveScopeReply>,
        policy: impl Fn() -> DartFnFuture<Option<BridgeSafeSavePolicy>>,
        close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
        save: impl Fn(u64) -> DartFnFuture<Option<String>>,
        accepted: impl Fn(u64) -> DartFnFuture<()>,
        observe: impl Fn(BridgeSessionWriteState) -> DartFnFuture<bool>,
        is_current: impl Fn() -> DartFnFuture<bool>,
    ) -> Result<BridgeHistoryRunOutcome, BridgeReadError> {
        use BridgeHistoryRunResult as ResultKind;
        use std::sync::atomic::{AtomicBool, Ordering};
        let incomplete = || BridgeHistoryRunOutcome::with_result(ResultKind::Incomplete);
        let Some(_lease) = self.receipt.reserve() else {
            return Ok(incomplete());
        };
        if !is_current().await || self.receipt.blocked() {
            return Ok(incomplete());
        }
        if !self.receipt.accepts_target(Some(&target)) {
            return Err(BridgeReadError::Conflict);
        }
        let (host, session, epoch) = (target.host, target.session, target.epoch);
        let pending = self.receipt.revision();
        let scope = BridgeAttachmentRetirementScope {
            host,
            session,
            epoch,
        };
        match crate::attachment_handoff::retry_current(scope, &is_current).await {
            Ok(()) => {}
            Err(BridgeReadError::StaleEpoch) => return Ok(incomplete()),
            Err(_) => {
                return Ok(BridgeHistoryRunOutcome::failed(
                    "save_scope_unavailable".into(),
                ));
            }
        }
        let conflict = || session_save_conflicted(host, session, epoch);
        let external_change = || BridgeHistoryRunOutcome::failed("external_modification".into());
        if conflict()? {
            return Ok(external_change());
        }
        let denied = || {
            BridgeHistoryRunOutcome::with_result(if pending.is_some() {
                ResultKind::AcceptedNeedsAuthorization
            } else {
                ResultKind::NeedsAuthorization
            })
        };
        if pending.is_none() {
            crate::hosts().get(host)?.validate_history_mutation_target(
                vault_application::SessionToken {
                    handle: session,
                    epoch,
                },
                &target.entry_id,
                target.index,
                target.revision,
            )?;
            let save = &save;
            let outcome = super::save_handoff::finish_submitted(
                host,
                session,
                epoch,
                Some(target.revision),
                None,
                &observe,
                |revision| async move {
                    if let Some(code) = save(revision).await {
                        self.receipt.failure(&code);
                        BridgeSubmittedSaveResult::Failed
                    } else {
                        BridgeSubmittedSaveResult::Complete
                    }
                },
                &is_current,
            )
            .await?;
            match outcome {
                BridgeSubmittedSaveResult::Complete => (),
                BridgeSubmittedSaveResult::Conflict => return Ok(external_change()),
                BridgeSubmittedSaveResult::Cancelled | BridgeSubmittedSaveResult::Failed => {
                    return Ok(incomplete());
                }
            }
        }
        let expected = pending.unwrap_or(target.revision);
        let read = || {
            let state = query_session_write_state(host, session, epoch)?;
            if state.revision != expected {
                return Err(BridgeReadError::Conflict);
            }
            if state.needs_recovery {
                return Err(BridgeReadError::RecoveryRequired);
            }
            Ok(state)
        };
        if !is_current().await {
            return Ok(incomplete());
        }
        if conflict()? {
            return Ok(external_change());
        }
        let mut state = read()?;
        if !state.can_save {
            if selection.is_none()
                || !state
                    .read_only_reasons
                    .contains(&BridgeReadOnlyReason::WritePermissionRequired)
            {
                return Ok(denied());
            }
            let failure = super::save_handoff::renew_writer(
                selection,
                BridgeEditingSessionIdentity {
                    host,
                    session,
                    epoch,
                },
                expected,
                select_grant,
                adopt_grant,
                close_grant,
                &is_current,
            )
            .await;
            if let Some(code) = failure {
                use BridgeWorkspaceGrantError as Grant;
                return match super::save_handoff::grant_error(&code) {
                    Grant::Denied => Ok(denied()),
                    Grant::Revoked => Ok(incomplete()),
                    Grant::Conflict => Err(BridgeReadError::Conflict),
                    Grant::ExternalModification => Ok(BridgeHistoryRunOutcome::failed(
                        "external_modification".into(),
                    )),
                    Grant::Recovery => Err(BridgeReadError::RecoveryRequired),
                    Grant::Unavailable => Err(BridgeReadError::StorageUnavailable),
                    Grant::Uncertain => {
                        self.receipt.failure("save_grant_unconfirmed");
                        Ok(BridgeHistoryRunOutcome::failed(
                            "save_grant_unconfirmed".into(),
                        ))
                    }
                };
            }
            if !is_current().await {
                return Ok(incomplete());
            }
            state = read()?;
        }
        let writable = state.can_save;
        if !observe(state).await || !is_current().await {
            return Ok(incomplete());
        }
        if conflict()? {
            return Ok(external_change());
        }
        if !writable {
            return Ok(denied());
        }
        let failure = std::sync::Mutex::new(None);
        let close = std::sync::Arc::new(close);
        let execute = || async {
            let attempted = AtomicBool::new(false);
            let open = || {
                attempted.store(true, Ordering::Relaxed);
                open()
            };
            let applied =
                crate::mutation_flow::submit_history(&target, open, &policy, &is_current).await;
            let mut result = match applied {
                Ok(revision) => {
                    if self.receipt.record(revision) && is_current().await {
                        accepted(revision).await;
                    }
                    BridgeMutationExecution {
                        unchanged: false,
                        revision: Some(revision),
                        failure: None,
                    }
                }
                Err(code) => BridgeMutationExecution {
                    unchanged: false,
                    revision: None,
                    failure: Some(code),
                },
            };
            if attempted.load(Ordering::Relaxed) && !close().await {
                let pending_close = close.clone();
                if crate::attachment_handoff::defer_close(scope, Box::new(move || pending_close()))
                    .is_err()
                {
                    let _ = observe_session_mutation(host, session, epoch, None, true);
                    result.failure = Some("save_grant_unconfirmed".into());
                } else {
                    result
                        .failure
                        .get_or_insert_with(|| "save_scope_unavailable".into());
                }
            }
            *failure.lock().unwrap_or_else(|error| error.into_inner()) = result.failure.clone();
            result
        };
        let persist = |revision| {
            let failure = &failure;
            let save = &save;
            async move {
                let code = save(revision).await.or_else(|| {
                    super::save_handoff::confirm_submitted_save(host, session, epoch, revision)
                        .err()
                        .map(|_| "save_unconfirmed".into())
                });
                *failure.lock().unwrap_or_else(|error| error.into_inner()) = code.clone();
                code
            }
        };
        let saved = self
            .receipt
            .run_reserved(
                false,
                Some(target.clone()),
                execute,
                persist,
                &accepted,
                &is_current,
            )
            .await;
        Ok(
            match failure
                .into_inner()
                .unwrap_or_else(|error| error.into_inner())
            {
                Some(code) => BridgeHistoryRunOutcome::failed(code),
                None if saved => BridgeHistoryRunOutcome::with_result(ResultKind::Saved),
                None => incomplete(),
            },
        )
    }

    pub async fn run(
        &self,
        staged: bool,
        execute: impl Fn() -> DartFnFuture<BridgeMutationExecution>,
        save: impl Fn(u64) -> DartFnFuture<Option<String>>,
        accepted: impl Fn(u64) -> DartFnFuture<()>,
        is_current: impl Fn() -> DartFnFuture<bool>,
    ) -> bool {
        self.receipt
            .run(staged, None, execute, save, accepted, is_current)
            .await
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeMutationFailureKind {
    SubmissionUnconfirmed,
    SourceConflict,
    RecoveryRequired,
    AcceptedSaveUnconfirmed,
    AcceptedSaveFailed,
    SubmissionFailed,
}
#[flutter_rust_bridge::frb(sync)]
pub fn classify_mutation_failure(accepted: bool, code: String) -> BridgeMutationFailureKind {
    use BridgeMutationFailureKind as K;
    match (accepted, code.as_str()) {
        (
            false,
            "workspace_unconfirmed"
            | "mutation_unconfirmed"
            | "credential_unconfirmed"
            | "save_grant_unconfirmed"
            | "core_14"
            | "core_15"
            | "core_255"
            | "bridge_unavailable",
        ) => K::SubmissionUnconfirmed,
        (_, "external_modification") => K::SourceConflict,
        (true, "core_14" | "save_grant_unconfirmed") => K::RecoveryRequired,
        (true, "core_15" | "save_unconfirmed") => K::AcceptedSaveUnconfirmed,
        (true, _) => K::AcceptedSaveFailed,
        _ => K::SubmissionFailed,
    }
}
#[flutter_rust_bridge::frb(sync)]
pub fn credential_retry_blocked(code: String) -> bool {
    matches!(
        code.as_str(),
        "credential_unconfirmed"
            | "mutation_unconfirmed"
            | "save_grant_unconfirmed"
            | "core_14"
            | "core_15"
    )
}

pub struct BridgeAttachmentExportScope {
    pub host: u64,
    pub session: u64,
    pub epoch: u64,
    pub registration: u64,
}
pub struct BridgeAttachmentExportOpenReply {
    pub scope: Option<BridgeAttachmentExportScope>,
    pub failed: bool,
}
pub struct BridgeAttachmentChangeReply {
    pub changed: bool,
    pub failure: Option<String>,
}

pub struct BridgeAttachmentPickReply {
    pub item: Option<BridgeStagedAttachment>,
    pub failure: Option<String>,
}

/// The same Rust owner keeps the chosen token until acceptance or withdrawal.
/// Saving an accepted revision releases staging first and never selects again.
#[allow(clippy::too_many_arguments)]
pub async fn add_staged_entry_attachment(
    scope: BridgeAttachmentRetirementScope,
    entry: String,
    revision: u64,
    open: impl Fn() -> DartFnFuture<BridgeSaveScopeReply>,
    select: impl Fn() -> DartFnFuture<BridgeAttachmentPickReply> + Send + Sync + 'static,
    close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
    accepted: impl Fn(u64) -> DartFnFuture<()>,
    save: impl Fn(u64) -> DartFnFuture<Option<String>>,
    confirm_retry: impl Fn(BridgeMutationRetryNotice) -> DartFnFuture<bool>,
    current: impl Fn() -> DartFnFuture<bool>,
) -> BridgeAttachmentChangeReply {
    use crate::attachment_handoff::{live, retry, retry_current};
    use std::sync::{Arc, Mutex};
    let reply = |changed, code: Option<String>| BridgeAttachmentChangeReply {
        changed,
        failure: code,
    };
    match retry_current(scope, &current).await {
        Ok(()) => {}
        Err(BridgeReadError::StaleEpoch) => return reply(false, None),
        Err(_) => return reply(false, Some("attachment_unavailable".into())),
    }
    let check_target = || {
        check_attachment_edit_target(scope, &entry, revision).map_err(|error| {
            let code = match error {
                BridgeWorkspaceGrantError::Conflict => "core_10",
                BridgeWorkspaceGrantError::Revoked => "core_4",
                BridgeWorkspaceGrantError::ExternalModification => "external_modification",
                _ => "attachment_unavailable",
            };
            code.to_owned()
        })
    };
    if let Err(code) = check_target() {
        return reply(false, Some(code));
    }
    let opened = open().await;
    let request = opened.request;
    let owner = BridgeAttachmentHandoff::new();
    let close = Arc::new(close);
    let retire = || {
        let close = close.clone();
        owner.close(
            scope,
            false,
            move |tokens| {
                Box::pin(async move {
                    request.is_some_and(|req| discard_staged_attachments(req, tokens).is_ok())
                })
            },
            move || close(),
        )
    };
    let result: Result<bool, String> = async {
        if !current().await || !live(&scope) {
            return Ok(false);
        }
        if let Some(error) = opened.failure {
            return Err(error);
        }
        let req = request
            .filter(|r| {
                (r.host_handle, r.session_handle, r.epoch)
                    == (scope.host, scope.session, scope.epoch)
                    && r.writer != 0
                    && r.registration != 0
            })
            .ok_or("save_scope_invalid")?;
        check_target()?;
        let pick_failure = Arc::new(Mutex::new(None));
        let captured = pick_failure.clone();
        let selection = owner
            .pick(
                scope,
                move || {
                    let selection = select();
                    let captured = captured.clone();
                    Box::pin(async move {
                        let reply = selection.await;
                        *captured.lock().unwrap_or_else(|e| e.into_inner()) = reply.failure;
                        reply.item
                    })
                },
                move |tokens| {
                    Box::pin(async move { discard_staged_attachments(req, tokens).is_ok() })
                },
                &current,
            )
            .await;
        if !current().await || !live(&scope) {
            return Ok(false);
        }
        let selected = selection.map_err(|_| "attachment_unavailable")?;
        if let Some(error) = pick_failure
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
        {
            return Err(error);
        }
        let Some(token) = selected.and_then(|item| item.token) else {
            return Ok(false);
        };
        let receipt = crate::mutation_flow::Receipt::default();
        let last_error = Mutex::new(None);
        let outcome = receipt
            .retry_confirmed(
                BridgeSaveFailureContext::Attachment,
                || async {
                    let attempt: Result<bool, String> = async {
                        if receipt.revision().is_none() {
                            let mut held = owner.owner.lock().await;
                            if !current().await || !live(&scope) || !held.owns(&token) {
                                return Ok(false);
                            }
                            check_target()?;
                            let workspace = BridgeEntryWorkspace {
                                id: Some(entry.clone()),
                                group: None,
                                tags: None,
                                fields: Vec::new(),
                                remove_attachments: Vec::new(),
                                attachment_tokens: vec![token.clone()],
                            };
                            let result = commit_entry_workspace(req, revision, workspace)
                                .map_err(|error| save_error_code(error).to_owned())?;
                            held.transfer(&token);
                            if !receipt.record(result.state.revision) {
                                return Err("mutation_unconfirmed".into());
                            }
                            drop(held);
                            let observed = observe_session_mutation(
                                scope.host,
                                scope.session,
                                scope.epoch,
                                Some(result.state.revision),
                                false,
                            );
                            if observed.is_ok_and(|view| view.newly_accepted) && current().await {
                                accepted(result.state.revision).await;
                            }
                        }
                        retire().await.map_err(|_| "attachment_unavailable")?;
                        retry(scope).await.map_err(|_| "attachment_unavailable")?;
                        if !current().await || !live(&scope) {
                            return Ok(false);
                        }
                        let version = receipt.revision().ok_or("mutation_unconfirmed")?;
                        if let Some(issue) = save(version).await {
                            return Err(issue);
                        }
                        super::save_handoff::confirm_submitted_save(
                            scope.host,
                            scope.session,
                            scope.epoch,
                            version,
                        )
                        .map_err(|_| "save_unconfirmed")?;
                        Ok(true)
                    }
                    .await;
                    let (saved, revoked, failure) = match attempt {
                        Ok(done) => (done, !done, None),
                        Err(issue) => {
                            receipt.failure(&issue);
                            if receipt.blocked() {
                                let _ = observe_session_mutation(
                                    scope.host,
                                    scope.session,
                                    scope.epoch,
                                    None,
                                    true,
                                );
                            }
                            (false, false, Some(issue))
                        }
                    };
                    *last_error.lock().unwrap_or_else(|e| e.into_inner()) = failure.clone();
                    BridgeConfirmedMutationAttempt {
                        saved,
                        revoked,
                        failure,
                    }
                },
                confirm_retry,
                &current,
            )
            .await;
        match outcome {
            BridgeConfirmedMutationOutcome::Saved => Ok(true),
            BridgeConfirmedMutationOutcome::Revoked => Ok(false),
            _ => Err(last_error
                .into_inner()
                .unwrap_or_else(|e| e.into_inner())
                .unwrap_or_else(|| "save_unconfirmed".into())),
        }
    }
    .await;
    if retire().await.is_err() || retry(scope).await.is_err() {
        return reply(false, Some("attachment_unavailable".into()));
    }
    match result {
        Ok(changed) => reply(changed, None),
        Err(issue) => reply(false, Some(issue)),
    }
}

pub(crate) fn save_error_code(error: BridgeSaveError) -> &'static str {
    use BridgeSaveError::*;
    match error {
        InvalidArgument => "core_1",
        InvalidHandle => "core_2",
        Locked => "core_3",
        StaleEpoch => "core_4",
        UnsupportedFormat => "core_7",
        ResourceLimit => "core_9",
        Conflict => "core_10",
        NotFound => "core_11",
        StorageUnavailable => "core_13",
        RecoveryRequired => "core_14",
        CommitUncertain => "core_15",
        BackupFailed => "core_16",
        ExternalModification => "external_modification",
        Internal => "core_255",
    }
}

fn check_attachment_edit_target(
    scope: BridgeAttachmentRetirementScope,
    entry: &str,
    revision: u64,
) -> Result<(), BridgeWorkspaceGrantError> {
    use vault_domain::CoreError;
    if session_save_conflicted(scope.host, scope.session, scope.epoch)? {
        return Err(BridgeWorkspaceGrantError::ExternalModification);
    }
    let host = crate::hosts()
        .get(scope.host)
        .map_err(BridgeReadError::from)?;
    host.validate_entry_content_target(
        vault_application::SessionToken {
            handle: scope.session,
            epoch: scope.epoch,
        },
        entry,
        revision,
    )
    .map_err(|error| match error {
        CoreError::NotFound | CoreError::InvalidArgument => BridgeWorkspaceGrantError::Conflict,
        _ => BridgeReadError::from(error).into(),
    })
}

/// Add and remove use the same clean, writable base before touching a staged
/// file or entry. A dialog becoming stale invalidates the whole pending command.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeAttachmentChangeOutcome {
    Changed,
    Cancelled,
    SaveFailed,
    ChangeFailed,
}

#[allow(clippy::too_many_arguments)]
pub async fn run_attachment_change(
    scope: BridgeEditingSessionIdentity,
    entry_id: String,
    revision: u64,
    selection: Option<String>,
    observe: impl Fn(BridgeSessionWriteState) -> DartFnFuture<bool>,
    save: impl Fn(u64) -> DartFnFuture<BridgeSubmittedSaveResult>,
    select_grant: impl Fn(String) -> DartFnFuture<BridgeSaveGrantReply>,
    adopt_grant: impl Fn(String, BridgeEditingAuthorization) -> DartFnFuture<Option<String>>,
    close_grant: impl Fn(u64, bool) -> DartFnFuture<Option<String>>,
    submit: impl Fn() -> DartFnFuture<BridgeAttachmentChangeOutcome>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeAttachmentChangeOutcome, BridgeWorkspaceGrantError> {
    use BridgeAttachmentChangeOutcome as Outcome;
    let target = BridgeAttachmentRetirementScope {
        host: scope.host,
        session: scope.session,
        epoch: scope.epoch,
    };
    if !is_current().await {
        return Ok(Outcome::Cancelled);
    }
    check_attachment_edit_target(target, &entry_id, revision)?;
    match super::save_handoff::finish_submitted(
        scope.host,
        scope.session,
        scope.epoch,
        Some(revision),
        None,
        &observe,
        save,
        &is_current,
    )
    .await?
    {
        BridgeSubmittedSaveResult::Cancelled => return Ok(Outcome::Cancelled),
        BridgeSubmittedSaveResult::Conflict => {
            return Err(BridgeWorkspaceGrantError::ExternalModification);
        }
        BridgeSubmittedSaveResult::Failed => return Ok(Outcome::SaveFailed),
        BridgeSubmittedSaveResult::Complete => (),
    }
    match prepare_workspace_mutation(
        scope.host,
        scope.session,
        scope.epoch,
        Some(revision),
        true,
        selection,
        select_grant,
        adopt_grant,
        close_grant,
        &is_current,
    )
    .await
    {
        Err(BridgeWorkspaceGrantError::Revoked | BridgeWorkspaceGrantError::Denied) => {
            return Ok(Outcome::Cancelled);
        }
        other => {
            other?;
        }
    }
    if !is_current().await {
        return Ok(Outcome::Cancelled);
    }
    let state = query_clean_session_write_state(
        scope.host,
        scope.session,
        scope.epoch,
        Some(revision),
        true,
    )?;
    if !observe(state).await || !is_current().await {
        return Ok(Outcome::Cancelled);
    }
    check_attachment_edit_target(target, &entry_id, revision)?;
    let result = submit().await;
    Ok(
        if is_current().await && super::attachment_handoff::live(&target) {
            result
        } else {
            Outcome::Cancelled
        },
    )
}

#[allow(clippy::too_many_arguments)]
pub async fn run_attachment_export(
    host: u64,
    session: u64,
    epoch: u64,
    entry_id: String,
    attachment_name: String,
    revision: u64,
    open: impl Fn() -> DartFnFuture<BridgeAttachmentExportOpenReply>,
    close: impl Fn() -> DartFnFuture<bool> + Send + Sync + 'static,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<bool, BridgeAttachmentExportError> {
    use BridgeAttachmentExportError as E;
    let retirement = BridgeAttachmentRetirementScope {
        host,
        session,
        epoch,
    };
    let current = || async { is_current().await && super::attachment_handoff::live(&retirement) };
    let mut acquired = false;
    let result = async {
        super::attachment_handoff::retry_current(retirement, &is_current)
            .await
            .map_err(|error| match error {
                BridgeReadError::StaleEpoch => E::StaleEpoch,
                _ => E::StorageUnavailable,
            })?;
        crate::hosts().get(host)?.check_attachment_export(
            vault_application::SessionToken {
                handle: session,
                epoch,
            },
            &entry_id,
            &attachment_name,
            revision,
        )?;
        let reply = open().await;
        acquired = reply.scope.is_some();
        if !current().await {
            return Err(E::StaleEpoch);
        }
        if reply.failed {
            return Err(E::StorageUnavailable);
        }
        let Some(scope) = reply.scope else {
            return Ok(false);
        };
        if scope.host != host
            || scope.session != session
            || scope.epoch != epoch
            || scope.registration == 0
        {
            return Err(E::StaleEpoch);
        }
        if !current().await {
            return Err(E::StaleEpoch);
        }
        let saved = export_entry_attachment(
            host,
            session,
            epoch,
            scope.registration,
            entry_id,
            attachment_name,
            revision,
        )?;
        if saved.host != host
            || saved.session_handle != session
            || saved.epoch != epoch
            || saved.registration != scope.registration
            || saved.revision != revision
            || !current().await
        {
            return Err(E::CommitUncertain);
        }
        Ok(true)
    }
    .await;
    let closed = if !acquired || close().await {
        true
    } else {
        // Keep this exact destination grant for the next cleanup attempt.
        // Never replay the export itself.
        super::attachment_handoff::defer_close(retirement, Box::new(close))
            .map_err(|_| E::CommitUncertain)?;
        false
    };
    let live = current().await;
    match result {
        Ok(true) if !closed || !live => Err(E::CommitUncertain),
        Err(E::CommitUncertain) => Err(E::CommitUncertain),
        _ if !live => Err(E::StaleEpoch),
        result => result,
    }
}

pub struct BridgePreferenceOptions {
    pub idle: Vec<u32>,
    pub clipboard: Vec<u32>,
    pub backups: Vec<u32>,
}
#[flutter_rust_bridge::frb(sync)]
pub fn preference_options() -> BridgePreferenceOptions {
    BridgePreferenceOptions {
        idle: crate::app_preferences::IDLE_MINUTES.to_vec(),
        clipboard: crate::interaction_policy::CLIPBOARD_LIFETIMES.to_vec(),
        backups: crate::app_preferences::BACKUP_LIMITS.to_vec(),
    }
}
#[flutter_rust_bridge::frb(sync)]
pub fn decode_preferences(raw: String) -> Result<BridgeAppPreferences, BridgeReadError> {
    crate::app_preferences::decode(&raw)
}
#[flutter_rust_bridge::frb(sync)]
pub fn decode_preference_snapshot(raw: String) -> Result<BridgeAppPreferences, BridgeReadError> {
    crate::app_preferences::decode_snapshot(&raw)
}
pub struct BridgePreferenceSaveObservation {
    pub presentation: String,
    pub receipt_presentation: Option<String>,
    pub receipt_operation: Option<String>,
    pub preferences: String,
}
pub struct BridgePreferenceWriteIdentity {
    pub presentation: String,
    pub operation: String,
}

pub struct BridgePreferenceSaveReply {
    pub direct: Option<BridgePreferenceSaveObservation>,
    pub pushed: Option<BridgePreferenceSaveObservation>,
    pub events_at_request: u32,
    pub events_at_reply: u32,
}

pub async fn confirm_preferences_save(
    expected: String,
    presentation: String,
    operation: String,
    write: impl Fn() -> DartFnFuture<Option<BridgePreferenceSaveReply>>,
    read_back: impl Fn() -> DartFnFuture<Option<BridgePreferenceSaveReply>>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeAppPreferences, BridgeReadError> {
    let expected = crate::app_preferences::decode_snapshot(&expected)?;
    if !is_current().await {
        return Err(BridgeReadError::StaleEpoch);
    }
    let identity = BridgePreferenceWriteIdentity {
        presentation,
        operation,
    };
    let _write = crate::settings_flow::begin_preference_write(&identity, &expected)?;
    for attempt in 0..2 {
        if !is_current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        let reply = if attempt == 0 {
            write().await
        } else {
            crate::app_preferences::wait_for_observation(read_back())
                .await
                .flatten()
        };
        if !is_current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        let confirmed = crate::settings_flow::preference_write_confirmed(&identity)?;
        if confirmed
            && let Some(reply) = reply
            && let Some(saved) = crate::settings_flow::confirm_preference_observation(
                reply,
                &identity.presentation,
                &identity.operation,
                &expected,
                attempt != 0,
            )
        {
            return Ok(saved);
        }
    }
    Err(BridgeReadError::Internal)
}

#[derive(Clone, Debug)]
pub struct BridgeBackupLocation {
    pub is_default: bool,
    pub path: String,
    pub available: bool,
    pub can_change: bool,
}
pub struct BridgeBackupLocationReply {
    pub value: Option<BridgeBackupLocation>,
    pub confirmed: bool,
    pub cancelled: bool,
}
pub struct BridgeBackupLocationObservation {
    pub presentation: String,
    pub value: BridgeBackupLocation,
    pub write: Option<BridgeBackupLocationWrite>,
}
pub struct BridgeBackupLocationWrite {
    pub presentation: String,
    pub operation: String,
    pub path: String,
    pub is_default: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn reconcile_backup_location_observation(
    presentation: String,
    operation: String,
    direct: Option<BridgeBackupLocationObservation>,
    pushed: Option<BridgeBackupLocationObservation>,
    events_at_request: u32,
    events_at_reply: u32,
    readback: bool,
) -> BridgeBackupLocationReply {
    crate::settings_flow::reconcile_observation(
        &presentation,
        &operation,
        direct,
        pushed,
        events_at_request != events_at_reply,
        readback,
    )
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeBackupLocationWarning {
    None,
    CancellationUnconfirmed,
    ChangeUnconfirmed,
    Unavailable,
}
pub struct BridgeBackupLocationResult {
    pub value: Option<BridgeBackupLocation>,
    pub warning: BridgeBackupLocationWarning,
}
pub async fn change_backup_location(
    original: Option<BridgeBackupLocation>,
    action: impl Fn() -> DartFnFuture<BridgeBackupLocationReply>,
    read_back: impl Fn() -> DartFnFuture<BridgeBackupLocationReply>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Option<BridgeBackupLocationResult> {
    crate::settings_flow::change(original, action, read_back, is_current).await
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeSaveFailureAction {
    Conflict,
    Stop,
    Retry,
    RetryUnconfirmed,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeSaveFailureContext {
    Mutation,
    StructuralUndo,
    Attachment,
}
#[flutter_rust_bridge::frb(sync)]
pub fn save_failure_action(
    accepted: bool,
    code: String,
    context: BridgeSaveFailureContext,
) -> BridgeSaveFailureAction {
    use BridgeSaveFailureAction as A;
    if code == "external_modification" {
        return A::Conflict;
    }
    if matches!(
        code.as_str(),
        "core_2" | "core_3" | "core_4" | "core_14" | "save_grant_unconfirmed" | "move_reselect"
    ) {
        return A::Stop;
    }
    if accepted && matches!(code.as_str(), "core_15" | "save_unconfirmed") {
        return if context == BridgeSaveFailureContext::Attachment {
            A::RetryUnconfirmed
        } else {
            A::Stop
        };
    }
    if classify_mutation_failure(accepted, code) == BridgeMutationFailureKind::SubmissionUnconfirmed
    {
        A::Stop
    } else {
        A::Retry
    }
}
#[flutter_rust_bridge::frb(sync)]
pub fn is_backup_failure(code: String) -> bool {
    matches!(code.as_str(), "backup" | "core_16")
}

pub struct BridgeQuickUnlockObservation {
    pub configured: bool,
    pub working: bool,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeQuickUnlockConfirmation {
    Confirmed,
    Revoked,
    Unconfirmed,
    Failed,
    Pending,
}
pub async fn confirm_quick_unlock_change(
    enabled: bool,
    change: impl Fn() -> DartFnFuture<bool>,
    read_back: impl Fn() -> DartFnFuture<Option<BridgeQuickUnlockObservation>>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> BridgeQuickUnlockConfirmation {
    use BridgeQuickUnlockConfirmation as Result;
    if !is_current().await {
        return Result::Revoked;
    }
    let dispatched = change().await;
    if !is_current().await {
        return Result::Revoked;
    }
    if dispatched {
        return Result::Pending;
    }
    let observation = crate::app_preferences::wait_for_observation(read_back())
        .await
        .flatten();
    if !is_current().await {
        return Result::Revoked;
    }
    match observation {
        Some(state) if state.working => Result::Pending,
        Some(state) if state.configured == enabled => Result::Confirmed,
        Some(_) => Result::Failed,
        None => Result::Unconfirmed,
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeWindowLockOutcome {
    Locked,
    Revoked,
    Unconfirmed,
}

#[derive(Clone, Copy)]
pub enum BridgeWindowLockEvent {
    Manual,
    SystemLock,
    LockUnconfirmed,
    Background,
    Detach,
    SessionRetired,
    ConnectionInterrupted,
}

impl BridgeWindowLockEvent {
    fn plan(self) -> (Option<bool>, bool, bool) {
        match self {
            Self::Manual => (None, true, true),
            Self::SystemLock => (Some(true), false, true),
            Self::LockUnconfirmed | Self::ConnectionInterrupted => (Some(false), false, false),
            Self::Background | Self::Detach => (None, true, false),
            Self::SessionRetired => (None, false, false),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeSubmittedSaveResult {
    Complete,
    Cancelled,
    Conflict,
    Failed,
}

#[allow(clippy::too_many_arguments)]
pub async fn finish_submitted_save(
    scope: Option<BridgeEditingSessionIdentity>,
    workspace_available: bool,
    expected_revision: Option<u64>,
    recovery_can_renew: Option<bool>,
    observe: impl Fn(BridgeSessionWriteState) -> DartFnFuture<bool>,
    save: impl Fn(u64) -> DartFnFuture<BridgeSubmittedSaveResult>,
    conflict: impl Fn() -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeSubmittedSaveResult, BridgeReadError> {
    use BridgeSubmittedSaveResult as Outcome;
    if !is_current().await {
        return Ok(Outcome::Cancelled);
    }
    let Some(scope) = scope else {
        return Ok(if recovery_can_renew.is_some() {
            Outcome::Cancelled
        } else {
            Outcome::Complete
        });
    };
    if !workspace_available {
        return Ok(Outcome::Cancelled);
    }
    let result = super::save_handoff::finish_submitted(
        scope.host,
        scope.session,
        scope.epoch,
        expected_revision,
        recovery_can_renew,
        observe,
        save,
        &is_current,
    )
    .await?;
    if result == Outcome::Conflict
        && (!is_current().await || conflict().await || !is_current().await)
    {
        return Ok(Outcome::Cancelled);
    }
    Ok(result)
}

#[flutter_rust_bridge::frb(sync)]
pub fn session_save_conflicted(
    host: u64,
    session: u64,
    epoch: u64,
) -> Result<bool, BridgeReadError> {
    Ok(crate::hosts()
        .get(host)?
        .session_save_conflicted(vault_application::SessionToken {
            handle: session,
            epoch,
        })?)
}

pub(crate) fn consume_save_conflict_exit(
    host: u64,
    session: u64,
    epoch: u64,
) -> Result<bool, BridgeReadError> {
    Ok(crate::hosts()
        .get(host)?
        .consume_save_conflict_exit(vault_application::SessionToken {
            handle: session,
            epoch,
        })?)
}

pub async fn prepare_window_close(
    window: &BridgeWindowSelection,
    session: Option<BridgeEditingSessionIdentity>,
    conflict_exit: bool,
    settle_interactions: impl Fn() -> DartFnFuture<bool>,
    save_submitted: impl Fn() -> DartFnFuture<bool>,
    retire_document: impl Fn() -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<bool, BridgeReadError> {
    let Some(epoch) = window.lock_state().close_epoch() else {
        return Ok(false);
    };
    let current =
        || async { is_current().await && window.lock_state().close_epoch() == Some(epoch) };
    if !current().await {
        return Ok(false);
    }
    if conflict_exit {
        let Some(session) = session else {
            return Ok(false);
        };
        if !consume_save_conflict_exit(session.host, session.session, session.epoch)? {
            return Ok(false);
        }
    } else if !settle_interactions().await || !current().await || !save_submitted().await {
        return Ok(false);
    }
    if !current().await {
        return Ok(false);
    }
    let retired = retire_document().await;
    if !is_current().await {
        return Ok(false);
    }
    window.complete_close(epoch, retired)
}

#[cfg(test)]
#[test]
fn window_close_preparation_does_not_save_after_interaction_revocation() {
    use std::{cell::Cell, future::ready};

    let current = Cell::new(true);
    let approved = futures::executor::block_on(prepare_window_close(
        &BridgeWindowSelection::new(),
        None,
        false,
        || {
            current.set(false);
            Box::pin(ready(true))
        },
        || panic!("a retired close request cannot start a save"),
        || panic!("a retired close request cannot withdraw the document"),
        || Box::pin(ready(current.get())),
    ));
    assert!(matches!(approved, Ok(false)));
}

#[allow(clippy::too_many_arguments)]
#[cfg(test)]
#[test]
fn window_close_preparation_requires_the_document_retirement_receipt() {
    use std::{cell::Cell, future::ready};

    let retired = Cell::new(false);
    let approved = futures::executor::block_on(prepare_window_close(
        &BridgeWindowSelection::new(),
        None,
        false,
        || Box::pin(ready(true)),
        || Box::pin(ready(true)),
        || {
            retired.set(true);
            Box::pin(ready(false))
        },
        || Box::pin(ready(true)),
    ));
    assert!(retired.get());
    assert!(matches!(
        approved,
        Err(BridgeReadError::RetirementUnconfirmed)
    ));
}

#[cfg(test)]
#[test]
fn window_close_cannot_retire_a_reopened_selection_with_the_same_name() {
    use std::future::ready;

    for retired in [false, true] {
        let window = BridgeWindowSelection::new();
        window.publish("synthetic-selection".into(), false).unwrap();
        let approved = futures::executor::block_on(prepare_window_close(
            &window,
            None,
            false,
            || Box::pin(ready(true)),
            || Box::pin(ready(true)),
            || {
                window.publish("synthetic-selection".into(), false).unwrap();
                Box::pin(ready(retired))
            },
            || Box::pin(ready(true)),
        ));
        assert!(matches!(approved, Ok(false)));
        assert_eq!(window.retained().as_deref(), Some("synthetic-selection"));
    }
}

#[cfg(test)]
#[test]
fn window_close_checks_rust_epoch_before_saving_and_retiring() {
    use std::future::ready;

    for revoke_during_settlement in [true, false] {
        let window = BridgeWindowSelection::new();
        let replace = || window.publish("synthetic-selection".into(), false).unwrap();
        replace();
        let approved = futures::executor::block_on(prepare_window_close(
            &window,
            None,
            false,
            || {
                if revoke_during_settlement {
                    replace();
                }
                Box::pin(ready(true))
            },
            || {
                assert!(!revoke_during_settlement, "superseded close cannot save");
                replace();
                Box::pin(ready(true))
            },
            || panic!("superseded close cannot retire the replacement"),
            || Box::pin(ready(true)),
        ));
        assert!(matches!(approved, Ok(false)));
        assert_eq!(window.retained().as_deref(), Some("synthetic-selection"));
    }
}

#[cfg(test)]
#[test]
fn window_close_does_not_start_while_rust_lock_is_pending() {
    use std::future::ready;

    let window = BridgeWindowSelection::new();
    window
        .begin_lock_event(BridgeWindowLockEvent::Manual)
        .unwrap()
        .unwrap();
    let approved = futures::executor::block_on(prepare_window_close(
        &window,
        None,
        false,
        || panic!("a pending lock must finish before settling a close"),
        || panic!("a pending lock must finish before saving"),
        || panic!("a pending lock owns the retirement"),
        || Box::pin(ready(true)),
    ));
    assert!(matches!(approved, Ok(false)));
}

#[allow(clippy::too_many_arguments)]
pub async fn run_save_conflict_exit(
    window: &BridgeWindowSelection,
    host: u64,
    session: u64,
    epoch: u64,
    host_confirms_exit: bool,
    supports_exit: bool,
    confirm: impl Fn() -> DartFnFuture<bool>,
    retire: impl Fn() -> DartFnFuture<bool>,
    exit: impl Fn() -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<bool, BridgeReadError> {
    let Some(ticket) = window.lock_state().begin_conflict_exit()? else {
        return Ok(false);
    };
    struct PendingExit<'a>(&'a BridgeWindowSelection, u64);
    impl Drop for PendingExit<'_> {
        fn drop(&mut self) {
            self.0.lock_state().finish_conflict_exit(self.1);
        }
    }
    let _pending = PendingExit(window, ticket);
    super::save_handoff::conflict_exit(
        host,
        vault_application::SessionToken {
            handle: session,
            epoch,
        },
        host_confirms_exit,
        supports_exit,
        confirm,
        retire,
        || async {
            let valid = window.lock_state().finish_conflict_exit(ticket);
            valid && exit().await
        },
        || async { is_current().await && window.lock_state().owns_conflict_exit(ticket) },
    )
    .await
}

pub struct BridgeSourceAdoption {
    pub committed: bool,
    pub previous: Option<String>,
}

/// Session-scoped OS-grant ownership. A UI label is never evidence of a grant.
#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeWindowSelection {
    state: std::sync::Mutex<Option<(String, bool)>>,
    lock: std::sync::Mutex<crate::document_source_handoff::WindowLock>,
}

impl BridgeWindowSelection {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self {
            state: Default::default(),
            lock: Default::default(),
        }
    }

    fn lock_state(&self) -> std::sync::MutexGuard<'_, crate::document_source_handoff::WindowLock> {
        self.lock.lock().unwrap_or_else(|err| err.into_inner())
    }

    fn complete_close(&self, epoch: u64, retired: bool) -> Result<bool, BridgeReadError> {
        let mut selection = self.state.lock().unwrap_or_else(|error| error.into_inner());
        let mut lock = self.lock_state();
        if lock.close_epoch() != Some(epoch) {
            return Ok(false);
        }
        if !retired {
            *selection = None;
            lock.reopened();
            return Err(BridgeReadError::RetirementUnconfirmed);
        }
        Ok(true)
    }

    fn authentication_is_current(&self, selection: &str, generation: u64) -> bool {
        self.selected().as_deref() == Some(selection)
            && self.lock_state().authentication_generation() == Some(generation)
    }

    fn begin_unlock_workflow(&self) -> Option<(String, u64)> {
        let state = self.state.lock().unwrap_or_else(|err| err.into_inner());
        let selection = &state.as_ref()?.0;
        let generation = self.lock_state().begin_unlock_workflow()?;
        Some((selection.clone(), generation))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn connection_interrupted(&self) -> bool {
        self.lock_state().interrupted()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn permits_authentication(&self) -> bool {
        let permits = self.lock_state().permits_authentication();
        permits && self.selected().is_some()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn record_lock_receipt(&self, confirmed: bool) {
        self.lock_state().observe(Some(confirmed));
    }

    #[cfg(test)]
    pub(crate) fn begin_lock(&self, host_receipt: Option<bool>) -> Result<u64, BridgeReadError> {
        self.lock_state().begin(host_receipt)
    }

    #[cfg(test)]
    pub(crate) fn begin_background_lock(&self) -> Result<Option<u64>, BridgeReadError> {
        self.lock_state().begin_background_lock()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn begin_password_submission(&self) -> Result<Option<u64>, BridgeReadError> {
        self.lock_state().begin_password_submission()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn finish_password_submission(&self, ticket: u64) {
        self.lock_state().finish_password_submission(ticket);
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn cancel_authentication(&self) {
        self.lock_state().cancel_authentication();
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn begin_lock_event(
        &self,
        event: BridgeWindowLockEvent,
    ) -> Result<Option<u64>, BridgeReadError> {
        let mut lock = self.lock_state();
        let ticket = if matches!(event, BridgeWindowLockEvent::Background) {
            lock.begin_background_lock()?
        } else {
            Some(lock.begin(event.plan().0)?)
        };
        if ticket.is_some() {
            lock.event = Some(event);
        }
        Ok(ticket)
    }

    pub async fn run_lock_event(
        &self,
        ticket: u64,
        retire: impl Fn() -> DartFnFuture<bool>,
        revoke_host: impl Fn() -> DartFnFuture<bool>,
        inspect: impl Fn() -> DartFnFuture<()>,
        is_current: impl Fn() -> DartFnFuture<bool>,
    ) -> BridgeWindowLockOutcome {
        let event = {
            let mut lock = self.lock_state();
            if !lock.owns(ticket) {
                return BridgeWindowLockOutcome::Revoked;
            }
            let Some(event) = lock.event.take() else {
                return BridgeWindowLockOutcome::Revoked;
            };
            event
        };
        let (host_receipt, requires_host_confirmation, inspect_recovery) = event.plan();
        let inspect = || {
            if inspect_recovery {
                inspect()
            } else {
                Box::pin(std::future::ready(()))
            }
        };
        self.finish_lock(
            ticket,
            host_receipt,
            requires_host_confirmation,
            retire,
            revoke_host,
            inspect,
            is_current,
        )
        .await
    }

    pub(crate) async fn finish_lock(
        &self,
        ticket: u64,
        host_receipt: Option<bool>,
        requires_host_confirmation: bool,
        retire: impl Fn() -> DartFnFuture<bool>,
        revoke_host: impl Fn() -> DartFnFuture<bool>,
        inspect: impl Fn() -> DartFnFuture<()>,
        is_current: impl Fn() -> DartFnFuture<bool>,
    ) -> BridgeWindowLockOutcome {
        use BridgeWindowLockOutcome::*;
        if !self.lock_state().owns(ticket) {
            return Revoked;
        }
        let local = retire().await;
        if !is_current().await || !self.lock_state().owns(ticket) {
            return Revoked;
        }
        let confirmed = match host_receipt {
            Some(receipt) => receipt,
            None => !requires_host_confirmation || revoke_host().await,
        };
        if !is_current().await {
            return Revoked;
        }
        let lock_epoch = {
            let mut lock = self.lock_state();
            let outcome = lock.finish(ticket, local && confirmed);
            if outcome != Locked {
                return outcome;
            }
            lock.completed_lock_epoch(ticket)
        };
        inspect().await;
        if !is_current().await || self.lock_state().completed_lock_epoch(ticket) != lock_epoch {
            return Revoked;
        }
        Locked
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn selected(&self) -> Option<String> {
        self.state
            .lock()
            .unwrap_or_else(|err| err.into_inner())
            .as_ref()
            .map(|(id, _)| id.clone())
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn retained(&self) -> Option<String> {
        self.state
            .lock()
            .unwrap_or_else(|err| err.into_inner())
            .as_ref()
            .filter(|(_, owned)| *owned)
            .map(|(id, _)| id.clone())
    }

    /// Record a transport observation without granting ownership. Reset clears an
    /// invalidated reference; a repeated observation preserves its existing grant.
    #[flutter_rust_bridge::frb(sync)]
    pub fn observe(&self, selection: Option<String>) {
        let mut state = self.state.lock().unwrap_or_else(|err| err.into_inner());
        if selection.is_none() {
            self.lock_state().reopened();
        }
        if state.as_ref().map(|(id, _)| id) != selection.as_ref() {
            if selection.is_some() {
                let mut lock = self.lock_state();
                lock.invalidate_conflict_exit();
                lock.cancel_authentication();
            }
            *state = selection.map(|id| (id, false));
        }
    }

    /// Publication follows successful native adoption. Refresh can only
    /// reaffirm an existing grant and cannot adopt another candidate.
    #[flutter_rust_bridge::frb(sync)]
    pub fn publish(&self, selection: String, refresh: bool) -> Result<(), BridgeReadError> {
        let mut state = self.state.lock().unwrap_or_else(|err| err.into_inner());
        if selection.is_empty() {
            return Err(BridgeReadError::InvalidArgument);
        }
        if refresh
            && !state
                .as_ref()
                .is_some_and(|(id, owned)| *owned && id == &selection)
        {
            return Err(BridgeReadError::StaleEpoch);
        }
        if !refresh {
            let mut lock = self.lock_state();
            lock.invalidate_conflict_exit();
            lock.reopened();
        }
        *state = Some((selection, true));
        Ok(())
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn release_observed(&self, selection: String) -> bool {
        let mut state = self.state.lock().unwrap_or_else(|err| err.into_inner());
        if !state
            .as_ref()
            .is_some_and(|(id, owned)| !*owned && id == &selection)
        {
            return false;
        }
        self.lock_state().cancel_authentication();
        *state = None;
        true
    }
}

#[flutter_rust_bridge::frb(opaque)]
pub struct BridgeSelectionRetirements {
    creation_owner: std::sync::Arc<super::document_source_handoff::Owner>,
    intents: std::sync::Mutex<super::document_source_handoff::SelectionIntents>,
    pending: std::sync::Mutex<std::collections::BTreeSet<String>>,
    serial: futures::lock::Mutex<()>,
}

/// Keep an exact reference if its operation stops before transferring ownership
/// or handing the release to the serialized retirement queue.
struct PendingSelection<'a> {
    owner: &'a BridgeSelectionRetirements,
    selection: Option<&'a str>,
}

impl PendingSelection<'_> {
    fn queue(&mut self) {
        if let Some(selection) = self.selection.take() {
            self.owner
                .pending
                .lock()
                .unwrap_or_else(|error| error.into_inner())
                .insert(selection.to_owned());
        }
    }

    fn settle(&mut self) {
        self.selection = None;
    }

    fn acknowledge(&mut self, released: bool) {
        if released {
            self.settle();
        } else {
            self.queue();
        }
    }
}

impl Drop for PendingSelection<'_> {
    fn drop(&mut self) {
        self.queue();
    }
}

struct PendingRecentRemoval<'a>(&'a BridgeSelectionRetirements);

impl Drop for PendingRecentRemoval<'_> {
    fn drop(&mut self) {
        self.0.intents().recent_removals -= 1;
    }
}

impl BridgeSelectionRetirements {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> Self {
        Self {
            creation_owner: Default::default(),
            intents: Default::default(),
            pending: Default::default(),
            serial: Default::default(),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn creation_form(&self) -> Result<BridgeCreationForm, BridgeReadError> {
        Ok(BridgeCreationForm {
            owner: self.creation_owner.creation_form()?,
        })
    }

    fn intents(
        &self,
    ) -> std::sync::MutexGuard<'_, super::document_source_handoff::SelectionIntents> {
        self.intents
            .lock()
            .unwrap_or_else(|error| error.into_inner())
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn start_restore(&self, window: i64) -> Result<u64, BridgeReadError> {
        let mut state = self.intents();
        state.startup = state
            .startup
            .checked_add(1)
            .ok_or(BridgeReadError::ResourceLimit)?;
        state.startup_manual = state.manual;
        state.startup_recent_list = state.recent_list;
        state.startup_window = window;
        Ok(state.startup)
    }

    fn begin_recent_list(&self, startup: Option<u64>) -> Result<Option<u64>, BridgeReadError> {
        let mut state = self.intents();
        if state.recent_removals != 0 || startup.is_some_and(|ticket| !state.owns_startup(ticket)) {
            return Ok(None);
        }
        state.recent_list = state
            .recent_list
            .checked_add(1)
            .ok_or(BridgeReadError::ResourceLimit)?;
        if startup.is_some() {
            state.startup_recent_list = state.recent_list;
        }
        Ok(Some(state.recent_list))
    }

    pub async fn refresh_recent_list(
        &self,
        startup: Option<u64>,
        read: impl Fn() -> DartFnFuture<()>,
    ) -> Result<Option<u64>, BridgeReadError> {
        let Some(ticket) = self.begin_recent_list(startup)? else {
            return Ok(None);
        };
        read().await;
        Ok(Some(ticket))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn publish_recent_list(
        &self,
        ticket: u64,
        view: &BridgeRecentOpenState,
        references: Vec<String>,
    ) -> Option<Vec<String>> {
        let state = self.intents();
        (ticket != 0 && state.recent_list == ticket).then(|| view.replace_references(references))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn publish_startup_recent_list(
        &self,
        startup: u64,
        view: &BridgeRecentOpenState,
        references: Vec<String>,
    ) -> Option<Vec<String>> {
        let state = self.intents();
        state
            .owns_startup(startup)
            .then(|| view.replace_references(references))
    }

    pub async fn remove_recent_list_entry(
        &self,
        remove: impl Fn() -> DartFnFuture<()>,
    ) -> Result<(), BridgeReadError> {
        {
            let mut state = self.intents();
            let next = state
                .recent_list
                .checked_add(1)
                .ok_or(BridgeReadError::ResourceLimit)?;
            state.recent_removals = state
                .recent_removals
                .checked_add(1)
                .ok_or(BridgeReadError::ResourceLimit)?;
            state.recent_list = next;
        }
        let _removal = PendingRecentRemoval(self);
        remove().await;
        Ok(())
    }

    pub async fn run_recent_startup(
        &self,
        startup: u64,
        preference: impl Fn() -> DartFnFuture<Option<bool>>,
        history: impl Fn() -> DartFnFuture<Option<Vec<String>>>,
        reopen: impl Fn(String) -> DartFnFuture<bool>,
        is_current: impl Fn() -> DartFnFuture<bool>,
    ) -> BridgeRecentStartupOutcome {
        let current = || {
            let observed = is_current();
            async move { observed.await && self.restore_current(startup) }
        };
        let history = || -> DartFnFuture<Option<Vec<String>>> {
            if !matches!(self.begin_recent_list(Some(startup)), Ok(Some(_))) {
                return Box::pin(std::future::ready(None));
            }
            history()
        };
        run_recent_startup(preference, history, reopen, current).await
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn latest_restore(&self, ticket: u64) -> bool {
        self.intents().startup == ticket
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn restore_current(&self, ticket: u64) -> bool {
        self.intents().owns_startup(ticket)
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn can_restore(
        &self,
        ticket: u64,
        window: i64,
        active: bool,
        retained: bool,
        can_reopen: bool,
    ) -> bool {
        let state = self.intents();
        state.owns_startup(ticket)
            && active
            && state.startup_window == window
            && !retained
            && can_reopen
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn selection_intent(
        &self,
        resume: bool,
        previous: Option<u64>,
        startup: Option<u64>,
    ) -> Result<Option<u64>, BridgeReadError> {
        let mut state = self.intents();
        if let Some(ticket) = startup {
            return Ok((!resume && state.owns_startup(ticket)).then_some(state.manual));
        }
        if resume {
            return Ok(previous.filter(|&id| id != 0 && id == state.manual));
        }
        state.manual = state
            .manual
            .checked_add(1)
            .ok_or(BridgeReadError::ResourceLimit)?;
        Ok(Some(state.manual))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn selection_current(&self, intent: u64, startup: Option<u64>) -> bool {
        let state = self.intents();
        state.manual == intent && startup.is_none_or(|ticket| state.owns_startup(ticket))
    }

    /// Both a picker and a stored reference enter the same open sequence.
    /// Only the exact unretained late grant is eligible for retirement.
    pub async fn open_replacement(
        &self,
        intent: u64,
        startup: Option<u64>,
        current: impl Fn() -> DartFnFuture<bool>,
        retained: impl Fn(String) -> DartFnFuture<bool>,
        release: impl Fn(String) -> DartFnFuture<bool>,
        prepare: impl Fn() -> DartFnFuture<bool>,
        release_creation: impl Fn(String) -> DartFnFuture<bool>,
        choose: impl Fn() -> DartFnFuture<Option<String>>,
        adopt: impl Fn(String) -> DartFnFuture<bool>,
    ) -> Result<bool, BridgeReadError> {
        if !self
            .prepare_replacement(intent, startup, &current, &retained, &release, prepare)
            .await?
        {
            return Ok(false);
        }
        let withdrawn = self
            .creation_owner
            .withdraw_creation(release_creation)
            .await;
        if !self.selection_current(intent, startup) || !current().await {
            return Ok(false);
        }
        withdrawn?;
        let Some(selection) = choose().await else {
            return Ok(false);
        };
        let mut pending = PendingSelection {
            owner: self,
            selection: Some(&selection),
        };
        if !self.selection_current(intent, startup) || !current().await {
            let released = self.release(selection.clone(), retained, release).await;
            pending.settle();
            if released == Some(false) {
                return Err(BridgeReadError::RetirementUnconfirmed);
            }
            return Ok(false);
        }
        // A completed selected-source handoff has handled the exact reference.
        let adopted = adopt(selection.clone()).await;
        pending.settle();
        Ok(adopted && self.selection_current(intent, startup) && current().await)
    }

    pub async fn prepare_replacement(
        &self,
        intent: u64,
        startup: Option<u64>,
        current: impl Fn() -> DartFnFuture<bool>,
        retained: impl Fn(String) -> DartFnFuture<bool>,
        release: impl Fn(String) -> DartFnFuture<bool>,
        prepare: impl Fn() -> DartFnFuture<bool>,
    ) -> Result<bool, BridgeReadError> {
        if !self.selection_current(intent, startup) || !current().await {
            return Ok(false);
        }
        let retired = self
            .retry(intent, startup, &current, retained, release)
            .await;
        if !self.selection_current(intent, startup) || !current().await {
            return Ok(false);
        }
        match retired {
            Some(true) => (),
            Some(false) => return Err(BridgeReadError::RetirementUnconfirmed),
            None => return Ok(false),
        }
        Ok(prepare().await && self.selection_current(intent, startup) && current().await)
    }

    pub async fn release(
        &self,
        selection: String,
        retained: impl Fn(String) -> DartFnFuture<bool>,
        release: impl Fn(String) -> DartFnFuture<bool>,
    ) -> Option<bool> {
        self.release_reference(selection, retained, release).await
    }

    async fn release_reference<F: std::future::Future<Output = bool>>(
        &self,
        selection: String,
        retained: impl Fn(String) -> F,
        release: impl Fn(String) -> DartFnFuture<bool>,
    ) -> Option<bool> {
        let pending = PendingSelection {
            owner: self,
            selection: Some(&selection),
        };
        let _guard = self.serial.lock().await;
        let mut pending = pending;
        if retained(selection.clone()).await {
            pending.settle();
            return None;
        }
        pending.queue();
        self.release_one(selection.clone(), &retained, &release)
            .await
    }

    async fn retry(
        &self,
        intent: u64,
        startup: Option<u64>,
        current: impl Fn() -> DartFnFuture<bool>,
        retained: impl Fn(String) -> DartFnFuture<bool>,
        release: impl Fn(String) -> DartFnFuture<bool>,
    ) -> Option<bool> {
        let _guard = self.serial.lock().await;
        let pending = self
            .pending
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .clone();
        for selection in pending {
            if !self.selection_current(intent, startup) || !current().await {
                return None;
            }
            if self.release_one(selection, &retained, &release).await == Some(false) {
                return Some(false);
            }
        }
        (self.selection_current(intent, startup) && current().await).then_some(true)
    }

    async fn release_one<F: std::future::Future<Output = bool>>(
        &self,
        selection: String,
        retained: &impl Fn(String) -> F,
        release: &impl Fn(String) -> DartFnFuture<bool>,
    ) -> Option<bool> {
        let queued = self
            .pending
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .contains(&selection);
        if !queued || retained(selection.clone()).await {
            return None;
        }
        let released = release(selection.clone()).await;
        if released {
            self.pending
                .lock()
                .unwrap_or_else(|error| error.into_inner())
                .remove(&selection);
        }
        if !released && retained(selection).await {
            return None;
        }
        Some(released)
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeSourceReloadOutcome {
    Adopted,
    NotAdopted,
    MissingSelection,
    DifferentSelection,
}

pub async fn reload_selected_source(
    retirements: &BridgeSelectionRetirements,
    selection: Option<String>,
    owns_selection: bool,
    read: impl Fn(String) -> DartFnFuture<Option<String>>,
    adopt: impl Fn() -> DartFnFuture<bool>,
    release: impl Fn(String) -> DartFnFuture<bool>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<BridgeSourceReloadOutcome, BridgeReadError> {
    use BridgeSourceReloadOutcome::*;

    let Some(selection) = selection.filter(|selection| !selection.is_empty()) else {
        return Ok(if is_current().await {
            MissingSelection
        } else {
            NotAdopted
        });
    };
    let mut pending = PendingSelection {
        owner: retirements,
        selection: owns_selection.then_some(selection.as_str()),
    };
    let mut retired = true;
    let outcome = if is_current().await {
        match read(selection.clone()).await {
            Some(actual) if actual == selection => {
                // The adoption entry owns an exact candidate, including the
                // release when its UI or source has already been withdrawn.
                pending.selection = Some(&selection);
                if !is_current().await {
                    let released = release(selection.clone()).await;
                    pending.acknowledge(released);
                    return if released {
                        Ok(NotAdopted)
                    } else {
                        Err(BridgeReadError::RetirementUnconfirmed)
                    };
                }
                let adopted = adopt().await;
                pending.settle();
                return Ok(if adopted && is_current().await {
                    Adopted
                } else {
                    NotAdopted
                });
            }
            Some(actual) => {
                let mut returned = PendingSelection {
                    owner: retirements,
                    selection: Some(&actual),
                };
                retired = release(actual.clone()).await;
                returned.acknowledge(retired);
                if is_current().await {
                    DifferentSelection
                } else {
                    NotAdopted
                }
            }
            None => NotAdopted,
        }
    } else {
        NotAdopted
    };
    if owns_selection {
        let released = release(selection.clone()).await;
        pending.acknowledge(released);
        retired &= released;
    }
    if retired {
        Ok(if is_current().await {
            outcome
        } else {
            NotAdopted
        })
    } else {
        Err(BridgeReadError::RetirementUnconfirmed)
    }
}

pub async fn run_selected_source_handoff(
    retirements: &BridgeSelectionRetirements,
    selection: String,
    prepare: impl Fn() -> DartFnFuture<bool>,
    adopt: impl Fn() -> DartFnFuture<BridgeSourceAdoption>,
    release: impl Fn(String) -> DartFnFuture<bool>,
    remember: impl Fn() -> DartFnFuture<bool>,
    should_remember: bool,
    refresh: bool,
    retained: impl Fn() -> DartFnFuture<Option<String>>,
    is_current: impl Fn() -> DartFnFuture<bool>,
) -> Result<bool, BridgeReadError> {
    let retire = |reference: String| {
        let retained = &retained;
        let release = &release;
        async move {
            retirements
                .release_reference(
                    reference,
                    |candidate| {
                        let observed = retained();
                        async move { observed.await.as_deref() == Some(candidate.as_str()) }
                    },
                    release,
                )
                .await
                != Some(false)
        }
    };
    let mut pending = PendingSelection {
        owner: retirements,
        selection: Some(&selection),
    };
    if refresh && is_current().await && retained().await.as_deref() != Some(selection.as_str()) {
        let released = retire(selection.clone()).await;
        pending.acknowledge(released);
        return Err(if released {
            BridgeReadError::StaleEpoch
        } else {
            BridgeReadError::RetirementUnconfirmed
        });
    }
    let adoption = if is_current().await && prepare().await && is_current().await {
        let previous = retained().await;
        if is_current().await {
            let mut before_adoption = PendingSelection {
                owner: retirements,
                selection: previous
                    .as_deref()
                    .filter(|previous| *previous != selection.as_str()),
            };
            let result = adopt().await;
            before_adoption.settle();
            Some(result)
        } else {
            None
        }
    } else {
        None
    };
    let mut retired = true;
    let accepted = if let Some(result) = adoption {
        if let Some(previous) = result.previous.filter(|previous| previous != &selection) {
            let mut replaced = PendingSelection {
                owner: retirements,
                selection: Some(&previous),
            };
            retired = retire(previous.clone()).await;
            replaced.acknowledge(retired);
        }
        if result.committed && retired && should_remember && is_current().await {
            remember().await;
        }
        result.committed
    } else {
        false
    };
    let released = retire(selection.clone()).await;
    pending.acknowledge(released);
    if !released || !retired {
        return Err(BridgeReadError::RetirementUnconfirmed);
    }
    Ok(accepted && is_current().await)
}

/// A previous source may disappear during the exact post-creation transfer.
#[flutter_rust_bridge::frb(sync)]
pub fn created_selection_current(
    original: Option<String>,
    observed: Option<String>,
    created: String,
) -> bool {
    observed.is_none() || observed == original || observed.as_deref() == Some(&created)
}

pub struct BridgeCreatedAuthentication {
    pub selection: String,
    pub unlock: BridgeVaultUnlock,
}

pub async fn complete_created_source_handoff(
    selection: String,
    adopt: impl Fn() -> DartFnFuture<bool>,
    close: impl Fn() -> DartFnFuture<bool>,
    unlock: impl Fn() -> DartFnFuture<Option<BridgeCreatedAuthentication>>,
    retained: impl Fn() -> DartFnFuture<bool>,
    selected: impl Fn() -> DartFnFuture<bool>,
) -> Result<bool, BridgeReadError> {
    super::creation_flow::complete_handoff(&selection, adopt, close, unlock, retained, selected)
        .await
}

/// Compatibility entry for the generated bridge.
pub fn read_windows_backup_location(
    directory: String,
) -> Result<BridgeBackupLocation, BridgeReadError> {
    // TODO(Windows): Assemble a backup-directory access port.
    let _ = directory;
    Err(BridgeReadError::StorageUnavailable)
}

/// Compatibility entry for the generated bridge.
pub async fn change_windows_backup_location(
    directory: String,
    use_default: bool,
    choose: impl Fn() -> DartFnFuture<Option<String>>,
) -> Result<Option<BridgeBackupLocation>, BridgeReadError> {
    // TODO(Windows): Supply the OS selection and directory reference to the shared flow.
    let _ = (directory, use_default, choose);
    Err(BridgeReadError::StorageUnavailable)
}

/// Effect runtime entry: submit a UI intent (JSON) and get the next Step (JSON).
/// Rust alone decodes tokens and decides revocation; Dart only forwards.
pub fn effect_submit_intent(intent_json: String) -> Result<String, String> {
    super::effect::submit_json(intent_json.as_bytes())
        .map(|bytes| String::from_utf8(bytes).unwrap_or_default())
        .map_err(|error| format!("{error:?}"))
}

/// Effect runtime entry: return one capability result with its original token.
pub fn effect_complete(result_json: String) -> Result<String, String> {
    super::effect::complete_json(result_json.as_bytes())
        .map(|bytes| String::from_utf8(bytes).unwrap_or_default())
        .map_err(|error| format!("{error:?}"))
}
