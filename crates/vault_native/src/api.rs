//! FRB lifecycle projection from the same registry as the C ABI.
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
    pub title: Option<String>,
    pub username: Option<String>,
    pub icon_index: Option<u32>,
    pub entry_type: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
}

pub struct BridgeEntryPage {
    pub epoch: u64,
    pub revision: u64,
    pub offset: u64,
    pub total: u64,
    pub entries: Vec<BridgeEntrySummary>,
}

pub struct BridgeGroupSummary {
    pub id: String,
    pub parent: Option<String>,
    pub name: String,
    pub path: String,
    pub tags: Vec<String>,
    pub depth: u32,
    pub has_children: bool,
    pub entries: u64,
    pub recycle_bin: bool,
    pub recycled: bool,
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
    pub inherited_tags: Vec<String>,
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

pub struct BridgeEntryQuery {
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
pub fn generate_password(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    options: BridgePasswordOptions,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    let options = zeroize::Zeroizing::new(options);
    super::typed_generator::random(host_handle, session_handle, epoch, &options)
}
pub fn generate_passphrase(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    words: u32,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    super::typed_generator::phrase(host_handle, session_handle, epoch, words)
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeBackupReadError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    CorruptBackup,
    AuthenticationFailed,
    UnsupportedFormat,
    InvalidDatabase,
    InvalidKeyFile,
    Internal,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BridgeBackupKind {
    Automatic,
    HighRisk,
}
pub struct BridgeBackupReadRequest {
    pub host_handle: u64,
    pub source_handle: u64,
    pub source_epoch: u64,
    pub session_handle: Option<u64>,
    pub epoch: Option<u64>,
    pub registration: u64,
}
pub struct BridgeBackupItem {
    pub name: String,
    pub bytes: u64,
    pub unix_seconds: u64,
    pub kind: BridgeBackupKind,
    pub entry_token: u64,
}
pub struct BridgeBackupList {
    pub registration: u64,
    pub source_epoch: u64,
    pub total: u64,
    pub offset: u64,
    pub items: Vec<BridgeBackupItem>,
}
pub struct BridgeBackupVerification {
    pub registration: u64,
    pub source_epoch: u64,
    pub name: Option<String>,
    pub total: u64,
    pub verified_token: u64,
}
pub fn query_backup_list(
    request: BridgeBackupReadRequest,
    offset: u64,
    limit: u32,
) -> Result<BridgeBackupList, BridgeBackupReadError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::query_backup_list_typed(&request, offset, limit)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, offset, limit);
        Err(BridgeBackupReadError::UnsupportedFormat)
    }
}
pub fn verify_backup(
    request: BridgeBackupReadRequest,
    entry_token: u64,
    password: String,
) -> Result<BridgeBackupVerification, BridgeBackupReadError> {
    let password = zeroize::Zeroizing::new(password);
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::verify_backup_typed(&request, entry_token, &password)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, entry_token, password);
        Err(BridgeBackupReadError::UnsupportedFormat)
    }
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
pub fn query_session_write_state(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
) -> Result<BridgeSessionWriteState, BridgeReadError> {
    super::typed_write_state::query(host_handle, session_handle, epoch)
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
pub fn abandon_vault_unlock(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
) -> Result<(), BridgeUnlockError> {
    super::typed_unlock::abandon(host_handle, session_handle, epoch)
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        let mut entry_id = None;
        let state = run_save_state(request.epoch, || {
            let (state, id) =
                super::local::commit_entry_workspace_typed(&request, expected_revision, workspace)?;
            entry_id = Some(id);
            Ok(state)
        })?;
        Ok(BridgeEntryWorkspaceResult {
            state,
            entry_id: entry_id.ok_or(BridgeSaveError::Internal)?,
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, expected_revision, workspace);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
pub fn add_entry_attachment(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    id: String,
    attachment_token: String,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::add_entry_attachment_typed(
                &request,
                expected_revision,
                &id,
                attachment_token,
            )
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, expected_revision, id, attachment_token);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
pub fn discard_staged_attachments(
    request: BridgeSafeSaveRequest,
    tokens: Vec<String>,
) -> Result<(), BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        let code =
            super::guard(|| super::local::discard_staged_attachments_typed(&request, &tokens));
        if code == 0 {
            Ok(())
        } else {
            Err(save_error_from_code(code))
        }
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, tokens);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
/// Current save metadata from the exact existing writer; performs no FD IO.
pub fn query_save_state(
    request: BridgeSafeSaveRequest,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::query_save_state_typed(&request)
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = request;
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
/// Stage a pure master password only after a mandatory high-risk protection
/// point. The caller saves precisely the returned candidate revision.
pub fn change_master_password(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    new_password: String,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    let new_password = zeroize::Zeroizing::new(new_password);
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::change_master_password_typed(
                &request,
                expected_revision,
                new_password.as_str(),
                &policy,
            )
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::safe_save_typed(&request, &policy, expected_revision)
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, policy, expected_revision);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

#[cfg(all(unix, feature = "local-product"))]
fn run_save_state(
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
#[cfg(all(unix, feature = "local-product"))]
fn save_error_from_code(code: u32) -> BridgeSaveError {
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
    pub epoch: u64,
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
pub fn query_structural_history(
    request: BridgeSafeSaveRequest,
) -> Result<BridgeStructuralHistory, BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        let mut output = None;
        let code = super::guard(|| {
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
            let blocked = if state.phase == vault_application::save::SavePhase::Uncertain {
                BridgeStructuralHistoryBlocked::CommitUncertain
            } else if state.phase != vault_application::save::SavePhase::Clean
                || state.pending
                || state.revision != state.saved_revision
            {
                BridgeStructuralHistoryBlocked::UnsavedChanges
            } else {
                BridgeStructuralHistoryBlocked::None
            };
            output = Some(BridgeStructuralHistory {
                epoch: request.epoch,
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
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = request;
        Err(BridgeSaveError::UnsupportedFormat)
    }
}
pub fn execute_structural_history(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    cursor: u64,
    direction: BridgeStructuralHistoryDirection,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::execute_structural_history_typed(
                &request,
                expected_revision,
                cursor,
                direction,
                &policy,
            )
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, expected_revision, cursor, direction, policy);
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
    pub tags: Option<Vec<String>>,
}
pub struct BridgeVaultMetadataMutation {
    pub name: Option<String>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_bin_enabled: Option<bool>,
    pub confirm_history_pruning: bool,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeEntryContentMutationKind {
    RestoreHistory,
    DeleteHistory,
    RemoveAttachment,
    RemoveField,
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::mutate_entries_typed(&request, expected_revision, &operations, &policy)
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, expected_revision, operations, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

pub fn mutate_group(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    mutation: BridgeGroupMutation,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::mutate_group_typed(&request, expected_revision, &mutation, &policy)
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, expected_revision, mutation, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

pub fn mutate_metadata(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    mutation: BridgeVaultMetadataMutation,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::mutate_metadata_typed(&request, expected_revision, &mutation, &policy)
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::mutate_entry_content_typed(
                &request,
                expected_revision,
                &mutation,
                &policy,
            )
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, expected_revision, mutation, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
}

pub fn empty_recycle_bin(
    request: BridgeSafeSaveRequest,
    expected_revision: u64,
    policy: BridgeSafeSavePolicy,
) -> Result<BridgeSaveState, BridgeSaveError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        run_save_state(request.epoch, || {
            super::local::empty_recycle_bin_typed(&request, expected_revision, &policy)
        })
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (request, expected_revision, policy);
        Err(BridgeSaveError::UnsupportedFormat)
    }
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

pub fn query_entry_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    offset: u64,
    query: BridgeEntryQuery,
) -> Result<BridgeEntryPage, BridgeReadError> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let token = vault_application::SessionToken {
        handle: session_handle,
        epoch,
    };
    let page = match query.kind {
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
    .map_err(BridgeReadError::from)?;
    Ok(BridgeEntryPage {
        epoch: page.epoch,
        revision: page.revision,
        offset: page.offset,
        total: page.total,
        entries: page
            .entries
            .into_iter()
            .map(|entry| BridgeEntrySummary {
                id: entry.id,
                title: entry.title,
                username: entry.username,
                icon_index: entry.icon_index,
                entry_type: entry.entry_type,
                created_at: entry.created_at,
                modified_at: entry.modified_at,
            })
            .collect(),
    })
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
        inherited_tags: detail.inherited_tags,
        location: detail.location.map(|location| BridgeEntryLocation {
            group: location.group,
            name: location.name,
            recycled: location.recycled,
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

pub fn query_group_page(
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
                id: group.id,
                parent: group.parent,
                name: group.name,
                path: group.path,
                tags: group.tags,
                depth: group.depth,
                has_children: group.has_children,
                entries: group.entries,
                recycle_bin: group.recycle_bin,
                recycled: group.recycled,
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
    use std::sync::{Arc, Barrier};
    use vault_application::{VaultCodec, VaultDocument};
    use vault_domain::{CoreError, EntrySummary};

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
            self.search("group", offset, limit)
        }
        fn entries_by_tag(
            &self,
            _: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.search("tag", offset, limit)
        }

        fn search(&self, _: &str, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.entered.wait();
            self.resume.wait();
            Ok((
                1,
                vec![EntrySummary {
                    id: "synthetic-entry".into(),
                    title: Some("synthetic-title".into()),
                    username: None,
                    icon_index: None, entry_type: None, created_at: None, modified_at: None,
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
                    icon_index: None, entry_type: None, created_at: None, modified_at: None,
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
            Ok(vec!["direct".into()])
        }
        fn entry_inherited_tags(&self, _: &str) -> Result<Vec<String>, CoreError> {
            Ok(vec!["inherited".into()])
        }
        fn entry_location(
            &self,
            _: &str,
        ) -> Result<Option<vault_domain::EntryLocation>, CoreError> {
            Ok(Some(vault_domain::EntryLocation {
                group: "parent-id".into(),
                name: "合成分组".into(),
                recycled: true,
            }))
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
            assert_eq!(result.inherited_tags, ["inherited"]);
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
            tags: vec!["tag".into()],
            depth: 1,
            has_children: true,
            entries: 3,
            recycle_bin: false,
            recycled: true,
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
        assert_eq!(group.tags, ["tag"]);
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
                    BridgeEntryQuery { kind, value }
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
    fn typed_snapshot_resolves_explicit_host_and_rejects_removed_handle() {
        let first = super::super::hosts().create().unwrap();
        let second = super::super::hosts().create().unwrap();
        assert!(super::host_state_typed(first).is_ok());
        assert!(super::host_state_typed(second).is_ok());
        super::super::hosts().remove(first).unwrap();
        assert!(matches!(
            super::host_state_typed(first),
            Err(super::BridgeReadError::InvalidHandle)
        ));
        assert!(super::host_state_typed(second).is_ok());
        super::super::hosts().remove(second).unwrap();
    }

    #[test]
    fn typed_entry_page_rejects_result_completed_after_lock_and_shutdown() {
        for kind in [
            super::BridgeEntryQueryKind::All,
            super::BridgeEntryQueryKind::Search,
            super::BridgeEntryQueryKind::Group,
            super::BridgeEntryQueryKind::Tag,
        ] {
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
                    super::query_entry_page(
                        host_handle,
                        token.handle,
                        token.epoch,
                        0,
                        super::BridgeEntryQuery {
                            kind,
                            value: if kind == super::BridgeEntryQueryKind::All {
                                String::new()
                            } else {
                                "synthetic".into()
                            },
                        },
                    )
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
                    super::query_entry_page(
                        host_handle,
                        token.handle,
                        token.epoch,
                        0,
                        super::BridgeEntryQuery {
                            kind,
                            value: if kind == super::BridgeEntryQueryKind::All {
                                String::new()
                            } else {
                                "synthetic".into()
                            },
                        }
                    )
                    .is_err()
                );
                host.shutdown();
                super::super::hosts().remove(host_handle).unwrap();
                assert!(matches!(
                    super::query_entry_page(
                        host_handle,
                        token.handle,
                        token.epoch,
                        0,
                        super::BridgeEntryQuery {
                            kind,
                            value: if kind == super::BridgeEntryQueryKind::All {
                                String::new()
                            } else {
                                "synthetic".into()
                            },
                        }
                    ),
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::restore_vault_typed(host_handle, source_handle, registration, &password)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, registration, password);
        Err(BridgeRecoveryUnlockError::UnsupportedFormat)
    }
}
/// Exact cleanup only when platform adoption failed or caller intent expired.
pub fn abandon_recovery_unlock(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    writer: u64,
) -> Result<(), BridgeRecoveryUnlockError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::abandon_recovery_unlock_typed(host_handle, session_handle, epoch, writer)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, session_handle, epoch, writer);
        Err(BridgeRecoveryUnlockError::UnsupportedFormat)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeBackupRestoreError {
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
    BackupFailed,
    CommitUncertain,
    Internal,
}
pub struct BridgeBackupRestoreResult {
    pub host: u64,
    pub writer: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub read_registration: u64,
    pub verified_token: u64,
}
pub fn restore_verified_backup(
    request: BridgeSafeSaveRequest,
    read: BridgeBackupReadRequest,
    verified_token: u64,
    expected_revision: u64,
    retention_limit: u32,
    password: String,
) -> Result<BridgeBackupRestoreResult, BridgeBackupRestoreError> {
    let password = zeroize::Zeroizing::new(password);
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::restore_verified_backup_typed(
            &request,
            &read,
            verified_token,
            expected_revision,
            retention_limit,
            &password,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            request,
            read,
            verified_token,
            expected_revision,
            retention_limit,
            password,
        );
        Err(BridgeBackupRestoreError::UnsupportedFormat)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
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
pub struct BridgeRecoveryCleanupResult {
    pub host: u64,
    pub source: u64,
    pub registration: u64,
    pub source_epoch: u64,
}
pub fn cleanup_saved_recovery(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
) -> Result<BridgeRecoveryCleanupResult, BridgeRecoveryCleanupError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::cleanup_saved_recovery_typed(host_handle, source_handle, registration)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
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
pub struct BridgeAttachmentExportResult {
    pub host: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
    pub revision: u64,
}
pub fn export_entry_attachment(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    registration: u64,
    entry_id: String,
    attachment_name: String,
    expected_revision: u64,
) -> Result<BridgeAttachmentExportResult, BridgeAttachmentExportError> {
    #[cfg(all(unix, feature = "local-product"))]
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
    #[cfg(not(all(unix, feature = "local-product")))]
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
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
    CommitUncertain,
    Internal,
}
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
#[allow(clippy::too_many_arguments)]
pub fn authorize_vault_editing(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
    session_handle: u64,
    epoch: u64,
    expected_revision: u64,
    previous_writer: Option<u64>,
    previous_authority: Option<u64>,
) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError> {
    #[cfg(all(unix, feature = "local-product"))]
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
    #[cfg(not(all(unix, feature = "local-product")))]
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
pub fn confirm_editing_authorization(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
    session_handle: u64,
    epoch: u64,
    writer: u64,
    authority: u64,
) -> Result<(), BridgeEditingAuthorizationError> {
    #[cfg(all(unix, feature = "local-product"))]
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
    #[cfg(not(all(unix, feature = "local-product")))]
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
pub fn abandon_editing_authorization(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    writer: u64,
    authority: u64,
    reused_writer: bool,
) -> Result<(), BridgeEditingAuthorizationError> {
    #[cfg(all(unix, feature = "local-product"))]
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
    #[cfg(not(all(unix, feature = "local-product")))]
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
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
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
pub struct BridgeRecoveryState {
    pub host: u64,
    pub source: u64,
    pub source_epoch: u64,
    pub registration: u64,
    pub disposition: BridgeRecoveryDisposition,
}
pub fn query_recovery_state(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
) -> Result<BridgeRecoveryState, BridgeRecoveryStateError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::query_recovery_state_typed(host_handle, source_handle, registration)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, registration);
        Err(BridgeRecoveryStateError::InvalidHandle)
    }
}

/// Exact create-only manual backup plan. No file content or path is exposed.
pub struct BridgeManualBackupReceipt {
    pub host: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
    pub request: u64,
    pub revision: u64,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeManualBackupOutcome {
    Created,
    ReadyToCreate,
}
pub struct BridgeManualBackupResult {
    pub host: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
    pub request: u64,
    pub revision: u64,
    pub outcome: BridgeManualBackupOutcome,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeManualBackupError {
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
    CommitUncertain,
    Internal,
}
pub fn prepare_manual_backup(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    registration: u64,
    expected_revision: u64,
) -> Result<BridgeManualBackupReceipt, BridgeManualBackupError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::prepare(
            host_handle,
            session_handle,
            epoch,
            registration,
            expected_revision,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            registration,
            expected_revision,
        );
        Err(BridgeManualBackupError::InvalidHandle)
    }
}
/// Transfer exact pending-plan ownership only after the platform observer adopts it.
pub fn confirm_manual_backup(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    registration: u64,
    request: u64,
    expected_revision: u64,
) -> Result<(), BridgeManualBackupError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::confirm(
            host_handle,
            session_handle,
            epoch,
            registration,
            request,
            expected_revision,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            registration,
            request,
            expected_revision,
        );
        Err(BridgeManualBackupError::InvalidHandle)
    }
}
/// Reconciliation is explicit and restricted to the original pinned destination.
pub fn run_manual_backup(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    request: u64,
    registration: u64,
    expected_revision: u64,
    reconcile: bool,
) -> Result<BridgeManualBackupResult, BridgeManualBackupError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::run(
            host_handle,
            session_handle,
            epoch,
            request,
            registration,
            expected_revision,
            reconcile,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            request,
            registration,
            expected_revision,
            reconcile,
        );
        Err(BridgeManualBackupError::InvalidHandle)
    }
}
/// Idempotent resource release, including after lock/shutdown or lost confirm ACK.
pub fn cancel_manual_backup(host_handle: u64, request: u64) -> Result<(), BridgeManualBackupError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::cancel(host_handle, request)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, request);
        Err(BridgeManualBackupError::InvalidHandle)
    }
}

/// Exact ordinary session copy; Created does not close its original session. No file content or path is exposed.
pub struct BridgeSessionCopyReceipt {
    pub host: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
    pub request: u64,
    pub revision: u64,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeSessionCopyOutcome {
    Created,
    ReadyToCreate,
}
pub struct BridgeSessionCopyResult {
    pub host: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub registration: u64,
    pub request: u64,
    pub revision: u64,
    pub outcome: BridgeSessionCopyOutcome,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeSessionCopyError {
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
    CommitUncertain,
    Internal,
}
pub fn prepare_session_copy(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    registration: u64,
    expected_revision: u64,
) -> Result<BridgeSessionCopyReceipt, BridgeSessionCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::session_prepare(
            host_handle,
            session_handle,
            epoch,
            registration,
            expected_revision,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            registration,
            expected_revision,
        );
        Err(BridgeSessionCopyError::InvalidHandle)
    }
}
/// Transfer exact pending-plan ownership only after the platform observer adopts it.
pub fn confirm_session_copy(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    registration: u64,
    request: u64,
    expected_revision: u64,
) -> Result<(), BridgeSessionCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::session_confirm(
            host_handle,
            session_handle,
            epoch,
            registration,
            request,
            expected_revision,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            registration,
            request,
            expected_revision,
        );
        Err(BridgeSessionCopyError::InvalidHandle)
    }
}
/// Reconciliation is explicit and restricted to the original pinned destination.
pub fn run_session_copy(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    request: u64,
    registration: u64,
    expected_revision: u64,
    reconcile: bool,
) -> Result<BridgeSessionCopyResult, BridgeSessionCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::session_run(
            host_handle,
            session_handle,
            epoch,
            request,
            registration,
            expected_revision,
            reconcile,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            request,
            registration,
            expected_revision,
            reconcile,
        );
        Err(BridgeSessionCopyError::InvalidHandle)
    }
}
/// Idempotent resource release, including after lock/shutdown or lost confirm ACK.
pub fn cancel_session_copy(host_handle: u64, request: u64) -> Result<(), BridgeSessionCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::session_cancel(host_handle, request)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, request);
        Err(BridgeSessionCopyError::InvalidHandle)
    }
}

/// Receipt of exact ordinary-copy session closure and private draft archival.
pub struct BridgeSessionCopyCompletion {
    pub host: u64,
    pub session_handle: u64,
    pub epoch: u64,
    pub request: u64,
    pub registration: u64,
    pub revision: u64,
}
pub fn finish_session_copy(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    request: u64,
    registration: u64,
    expected_revision: u64,
) -> Result<BridgeSessionCopyCompletion, BridgeSessionCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::finish_session_copy_typed(
            host_handle,
            session_handle,
            epoch,
            request,
            registration,
            expected_revision,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            session_handle,
            epoch,
            request,
            registration,
            expected_revision,
        );
        Err(BridgeSessionCopyError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryCopyError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    InvalidCredentials,
    InvalidDatabase,
    UnsupportedFormat,
    Conflict,
    NotFound,
    ResourceLimit,
    StorageUnavailable,
    RecoveryRequired,
    CommitUncertain,
    Internal,
}
pub struct BridgeRecoveryCopyReceipt {
    pub host: u64,
    pub source: u64,
    pub registration: u64,
    pub request: u64,
    pub revision: u64,
}
/// Fresh main-password authentication; no credential reaches Native.
pub fn prepare_recovery_copy(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
    password: String,
) -> Result<BridgeRecoveryCopyReceipt, BridgeRecoveryCopyError> {
    let password = zeroize::Zeroizing::new(password);
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::prepare_recovery_copy_typed(
            host_handle,
            source_handle,
            registration,
            &password,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, registration, password);
        Err(BridgeRecoveryCopyError::InvalidHandle)
    }
}
pub fn confirm_recovery_copy(
    host_handle: u64,
    source_handle: u64,
    registration: u64,
    request: u64,
) -> Result<(), BridgeRecoveryCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::confirm_recovery_copy_typed(host_handle, source_handle, registration, request)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, registration, request);
        Err(BridgeRecoveryCopyError::InvalidHandle)
    }
}
pub fn cancel_recovery_copy(host_handle: u64, request: u64) -> Result<(), BridgeRecoveryCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::cancel_recovery_copy_typed(host_handle, request)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, request);
        Err(BridgeRecoveryCopyError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryCopyOutcome {
    Created,
    ReadyToCreate,
}
pub struct BridgeRecoveryCopyResult {
    pub host: u64,
    pub source: u64,
    pub request: u64,
    pub registration: u64,
    pub revision: u64,
    pub outcome: BridgeRecoveryCopyOutcome,
}
pub struct BridgeRecoveryCopyCompletion {
    pub host: u64,
    pub source: u64,
    pub request: u64,
    pub registration: u64,
    pub revision: u64,
}
pub fn run_recovery_copy(
    host_handle: u64,
    source_handle: u64,
    request: u64,
    registration: u64,
    expected_revision: u64,
    reconcile: bool,
) -> Result<BridgeRecoveryCopyResult, BridgeRecoveryCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::manual_backup::recovery_run(
            host_handle,
            source_handle,
            request,
            registration,
            expected_revision,
            reconcile,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            source_handle,
            request,
            registration,
            expected_revision,
            reconcile,
        );
        Err(BridgeRecoveryCopyError::InvalidHandle)
    }
}
pub fn finish_recovery_copy(
    host_handle: u64,
    source_handle: u64,
    request: u64,
    registration: u64,
    expected_revision: u64,
) -> Result<BridgeRecoveryCopyCompletion, BridgeRecoveryCopyError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::finish_recovery_copy_typed(
            host_handle,
            source_handle,
            request,
            registration,
            expected_revision,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (
            host_handle,
            source_handle,
            request,
            registration,
            expected_revision,
        );
        Err(BridgeRecoveryCopyError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryCatalogError {
    InvalidArgument,
    InvalidHandle,
    StaleEpoch,
    ResourceLimit,
    StorageUnavailable,
    Internal,
    RecoveryRequired,
}
pub struct BridgeRecoveryCatalogItem {
    pub source_id: Vec<u8>,
    pub name: String,
    pub unavailable: bool,
}
pub struct BridgeRecoveryCatalogPage {
    pub host: u64,
    pub registration: u64,
    pub generation: u64,
    pub offset: u64,
    pub next_offset: Option<u64>,
    pub items: Vec<BridgeRecoveryCatalogItem>,
}
pub fn query_recovery_catalog(
    host_handle: u64,
    registration: u64,
) -> Result<BridgeRecoveryCatalogPage, BridgeRecoveryCatalogError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::query_recovery_catalog_typed(host_handle, registration)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, registration);
        Err(BridgeRecoveryCatalogError::InvalidHandle)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeRecoveryDiscardError {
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
pub struct BridgeRecoveryDiscardTicket {
    pub host: u64,
    pub source: u64,
    pub registration: u64,
    pub ticket: u64,
}
pub struct BridgeRecoveryDiscardExecution {
    pub host: u64,
    pub ticket: u64,
    pub registration: u64,
    pub revoked: bool,
    pub error: Option<BridgeRecoveryDiscardError>,
}
pub fn prepare_recovery_discard(
    host_handle: u64,
    source: u64,
    registration: u64,
) -> Result<BridgeRecoveryDiscardTicket, BridgeRecoveryDiscardError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::recovery_discard::prepare(host_handle, source, registration)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source, registration);
        Err(BridgeRecoveryDiscardError::InvalidHandle)
    }
}
pub fn cancel_recovery_discard(
    host_handle: u64,
    ticket: u64,
) -> Result<(), BridgeRecoveryDiscardError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::recovery_discard::cancel(host_handle, ticket)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, ticket);
        Err(BridgeRecoveryDiscardError::InvalidHandle)
    }
}
pub fn execute_recovery_discard(
    host_handle: u64,
    ticket: u64,
    registration: u64,
) -> BridgeRecoveryDiscardExecution {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::recovery_discard::execute(host_handle, ticket, registration)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        BridgeRecoveryDiscardExecution {
            host: host_handle,
            ticket,
            registration,
            revoked: false,
            error: Some(BridgeRecoveryDiscardError::InvalidHandle),
        }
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::vault_creation::prepare(host_handle, registration, &title, &password)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, registration, title, password);
        Err(BridgeVaultCreationError::InvalidHandle)
    }
}
pub fn query_vault_creation(
    host_handle: u64,
    registration: u64,
) -> Result<BridgeVaultCreationReceipt, BridgeVaultCreationError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::vault_creation::query(host_handle, registration)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::vault_creation::run(host_handle, request, registration, reconcile)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, request, registration, reconcile);
        Err(BridgeVaultCreationError::InvalidHandle)
    }
}
pub fn cancel_vault_creation(
    host_handle: u64,
    request: u64,
) -> Result<(), BridgeVaultCreationError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::local::vault_creation::cancel(host_handle, request)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::typed_quick::query(host_handle, source_handle, session_handle, epoch)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, session_handle, epoch);
        Err(BridgeQuickUnlockError::Unavailable)
    }
}
pub fn enable_vault_quick_unlock(
    host_handle: u64,
    source_handle: u64,
    session_handle: u64,
    epoch: u64,
    operation: u64,
) -> Result<BridgeQuickUnlockState, BridgeQuickUnlockError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::typed_quick::enable(host_handle, source_handle, session_handle, epoch, operation)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, session_handle, epoch, operation);
        Err(BridgeQuickUnlockError::Unavailable)
    }
}
pub fn disable_vault_quick_unlock(
    host_handle: u64,
    source_handle: u64,
    session_handle: u64,
    epoch: u64,
    operation: u64,
) -> Result<BridgeQuickUnlockState, BridgeQuickUnlockError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::typed_quick::disable(host_handle, source_handle, session_handle, epoch, operation)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, session_handle, epoch, operation);
        Err(BridgeQuickUnlockError::Unavailable)
    }
}
pub fn cancel_vault_quick_unlock(
    host_handle: u64,
    source_handle: u64,
    operation: u64,
) -> Result<(), BridgeQuickUnlockError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::typed_quick::cancel(host_handle, source_handle, operation)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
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
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::typed_quick::authenticate(
            host_handle,
            source_handle,
            request_editable,
            unlock_attempt,
        )
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, source_handle, request_editable, unlock_attempt);
        Err(BridgeQuickUnlockError::Unavailable)
    }
}

/// Lifecycle owner for a document-provider entry workflow; no platform state.
#[flutter_rust_bridge::frb(sync)]
pub fn create_document_host() -> Result<u64, BridgeReadError> {
    super::hosts().create().map_err(BridgeReadError::from)
}
#[flutter_rust_bridge::frb(sync)]
pub fn close_document_host(host_handle: u64) {
    super::kl_host_destroy(host_handle);
}
pub fn open_document_source(
    host_handle: u64,
    encrypted_path: String,
) -> Result<u64, BridgeReadError> {
    super::document_entry::open(host_handle, &encrypted_path)
}
pub fn unlock_document_source(
    host_handle: u64,
    source_handle: u64,
    password: String,
    request_editable: bool,
) -> Result<BridgeVaultUnlock, BridgeReadError> {
    let password = zeroize::Zeroizing::new(password);
    if request_editable {
        super::document_entry::unlock_with_mode(host_handle, source_handle, &password, true)
    } else {
        super::document_entry::unlock(host_handle, source_handle, &password)
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeDocumentStageError {
    InvalidArgument,
    Revoked,
    ResourceLimit,
    EncodingFailed,
    StorageUnavailable,
    Conflict,
    CommitUncertain,
}
/// Creates a verified encrypted staging candidate, NOT a saved provider document.
pub fn stage_new_document(
    host_handle: u64,
    directory: String,
    title: String,
    password: String,
) -> Result<(), BridgeDocumentStageError> {
    let password = zeroize::Zeroizing::new(password);
    #[cfg(all(unix, feature = "local-product"))]
    {
        super::document_entry::stage(host_handle, &directory, &title, &password)
    }
    #[cfg(not(all(unix, feature = "local-product")))]
    {
        let _ = (host_handle, directory, title, password);
        Err(BridgeDocumentStageError::StorageUnavailable)
    }
}
