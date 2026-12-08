//! Redacted main-flow diagnostic logging with bounded local JSONL rotation.
//!
//! Only strictly typed enums and whitelisted metadata are serialized; paths,
//! filenames, vault names, raw file identities, tokens, credentials, and raw
//! OS error text never cross into diagnostic records.

use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::{
    FileError, FileIdentity, KdfKind, KeychainError, OpenError, ReadError, SystemErrorDetail,
};

pub const DIAGNOSTICS_DIR_NAME: &str = "diagnostics";
pub const DIAGNOSTICS_FILE_NAME: &str = "diagnostics.jsonl";
pub const MAX_DIAGNOSTIC_FILE_BYTES: usize = 2 * 1024 * 1024;
pub const MAX_DIAGNOSTIC_FILES: usize = 3;
pub const DIAGNOSTIC_EXPORT_SUGGESTED_NAME: &str = "keelune-diagnostics.jsonl";
pub const DIAGNOSTIC_EXPORT_EXTENSION: &str = "jsonl";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DiagnosticLevel {
    INFO,
    WARN,
    ERROR,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiagnosticOp {
    StartupRestore,
    OpenVault,
    RetryVault,
    ReauthorizeVault,
    ReloadVault,
    ChooseKeyFile,
    CreateVault,
    UnlockPassword,
    UnlockQuick,
    QuickUnlockEnroll,
    QuickUnlockDisable,
    Lock,
    CloseWindow,
    Quit,
    SafeSave,
    ClipboardWrite,
    ClipboardClear,
    AttachmentExport,
    SettingsSave,
    DiagnosticExport,
    DiagnosticClear,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiagnosticStage {
    Request,
    ReferenceResolve,
    FileRead,
    IdentityCheck,
    PreflightSize,
    PreflightHeader,
    PreflightVersion,
    PreflightKdf,
    Preflight,
    SystemPick,
    DeviceAuth,
    RustVerify,
    ExclusiveCreate,
    Readback,
    DraftDecision,
    WaitSave,
    Revoke,
    LateReceipt,
    FinalAllow,
    PrewriteCheck,
    ExternalModification,
    AtomicReplace,
    PostUncertainCheck,
    OsOutcome,
    RustDecision,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiagnosticOutcome {
    Started,
    Succeeded,
    Failed,
    Cancelled,
    Blocked,
    Revoked,
    Skipped,
    ConfirmRequired,
    Waiting,
    Allowed,
    Uncertain,
    Unresolved,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiagnosticReason {
    NotFound,
    PermissionDenied,
    AlreadyExists,
    TooLarge,
    InvalidReference,
    Unsupported,
    Io,
    OutcomeUncertain,
    KeychainCancelled,
    KeychainNotFound,
    KeychainUnavailable,
    KeychainFailed,
    QuickUnlockInvalidated,
    QuickUnlockUnavailable,
    IdentityMissing,
    IdentityMismatch,
    NotKdbx,
    UnsupportedVersion,
    ResourceLimit,
    Corrupted,
    WrongPassword,
    InvalidKeyFile,
    EmptyPassword,
    PasswordTooLong,
    ExternalModification,
    Conflict,
    ReadbackUnavailable,
    UncertainOriginal,
    UncertainCandidate,
    StaleSession,
    Busy,
    RecentSaveFailed,
    RecentCorrupted,
    SaveBlocked,
    WriteRestricted,
    SaveFailed,
    LockManual,
    LockIdle,
    LockScreenLocked,
    LockSleep,
    LockSwitched,
    CloseWindow,
    CloseProcess,
    DecisionContinue,
    DecisionDiscard,
    DecisionSave,
    ClipboardTokenChanged,
    ClipboardWriteFailed,
    ClipboardClearFailed,
    ClipboardTimeout,
    Superseded,
    NoLogs,
    SettingColorStyle,
    SettingAppearanceMode,
    SettingSurfaceMaterial,
    SettingIconPack,
    SettingIdleTimeout,
    SettingLockOnScreenSleep,
    SettingClipboardTimeout,
    SettingDiagnosticLogging,
    SettingDropbox,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(deny_unknown_fields)]
pub struct DiagnosticMeta {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kdbx_minor: Option<u16>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kdf: Option<KdfKind>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub quick: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub has_key_file: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub writable: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub can_save: Option<bool>,
}

impl DiagnosticMeta {
    fn is_empty(&self) -> bool {
        self.kdbx_minor.is_none()
            && self.kdf.is_none()
            && self.quick.is_none()
            && self.has_key_file.is_none()
            && self.writable.is_none()
            && self.can_save.is_none()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DiagnosticRecord {
    pub ts_ms: u64,
    pub level: DiagnosticLevel,
    pub op: DiagnosticOp,
    pub stage: DiagnosticStage,
    pub outcome: DiagnosticOutcome,
    pub op_id: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub vault_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub related_op_id: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub identity_fingerprint: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub system_error: Option<SystemErrorDetail>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<DiagnosticReason>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub meta: Option<DiagnosticMeta>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagnosticClearError {
    Busy,
    Unavailable,
    Io,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagnosticExportError {
    NoLogs,
    Busy,
    Unavailable,
    File(FileError),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagnosticExportOutcome {
    Succeeded,
    Cancelled,
    OutcomeUncertain,
    Failed(DiagnosticExportError),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DiagnosticStatus {
    pub enabled: bool,
    pub has_logs: Option<bool>,
    pub clearing: bool,
    pub export_in_progress: bool,
    pub last_export: Option<DiagnosticExportOutcome>,
}

pub(crate) struct DiagnosticEvent {
    pub level: DiagnosticLevel,
    pub op: DiagnosticOp,
    pub stage: DiagnosticStage,
    pub outcome: DiagnosticOutcome,
    pub op_id: u64,
    pub vault_id: Option<String>,
    pub related_op_id: Option<u64>,
    pub identity_fingerprint: Option<String>,
    pub system_error: Option<SystemErrorDetail>,
    pub reason: Option<DiagnosticReason>,
    pub meta: Option<DiagnosticMeta>,
}

impl DiagnosticEvent {
    pub(crate) fn new(
        level: DiagnosticLevel,
        op: DiagnosticOp,
        stage: DiagnosticStage,
        outcome: DiagnosticOutcome,
        op_id: u64,
    ) -> Self {
        Self {
            level,
            op,
            stage,
            outcome,
            op_id,
            vault_id: None,
            related_op_id: None,
            identity_fingerprint: None,
            system_error: None,
            reason: None,
            meta: None,
        }
    }

    pub(crate) fn vault(mut self, vault_id: Option<String>) -> Self {
        self.vault_id = vault_id.filter(|id| !id.is_empty());
        self
    }

    pub(crate) fn related_op(mut self, related_op_id: Option<u64>) -> Self {
        self.related_op_id = related_op_id;
        self
    }

    pub(crate) fn fingerprint(mut self, fingerprint: Option<String>) -> Self {
        self.identity_fingerprint = fingerprint;
        self
    }

    pub(crate) fn system_error(mut self, system_error: Option<SystemErrorDetail>) -> Self {
        self.system_error = system_error;
        self
    }

    pub(crate) fn reason(mut self, reason: Option<DiagnosticReason>) -> Self {
        self.reason = reason;
        self
    }

    pub(crate) fn meta(mut self, meta: DiagnosticMeta) -> Self {
        self.meta = (!meta.is_empty()).then_some(meta);
        self
    }
}

/// Computes the 8-lowercase-hex-char diagnostic fingerprint for a file identity.
/// Diagnostic-only; never used for authorization or file-equivalence checks.
pub(crate) fn identity_fingerprint(identity: &FileIdentity) -> Option<String> {
    if identity.scope.is_empty() && identity.value.is_empty() {
        return None;
    }
    let mut hasher = Sha256::new();
    hasher.update(identity.scope.as_bytes());
    hasher.update(b"\0");
    hasher.update(identity.value.as_bytes());
    let digest = hasher.finalize();
    Some(hex::encode(&digest[..4]))
}

pub(crate) const fn reason_from_file_error(error: FileError) -> DiagnosticReason {
    match error {
        FileError::NotFound => DiagnosticReason::NotFound,
        FileError::PermissionDenied => DiagnosticReason::PermissionDenied,
        FileError::AlreadyExists => DiagnosticReason::AlreadyExists,
        FileError::TooLarge => DiagnosticReason::TooLarge,
        FileError::InvalidReference => DiagnosticReason::InvalidReference,
        FileError::Unsupported => DiagnosticReason::Unsupported,
        FileError::Io => DiagnosticReason::Io,
        FileError::OutcomeUncertain => DiagnosticReason::OutcomeUncertain,
    }
}

pub(crate) const fn reason_from_keychain_error(error: KeychainError) -> DiagnosticReason {
    match error {
        KeychainError::Cancelled => DiagnosticReason::KeychainCancelled,
        KeychainError::NotFound => DiagnosticReason::KeychainNotFound,
        KeychainError::Unavailable => DiagnosticReason::KeychainUnavailable,
        KeychainError::Failed => DiagnosticReason::KeychainFailed,
    }
}

pub(crate) const fn reason_from_read_error(error: ReadError) -> DiagnosticReason {
    match error {
        ReadError::TooLarge => DiagnosticReason::TooLarge,
        ReadError::PasswordTooLong => DiagnosticReason::PasswordTooLong,
        ReadError::NotKdbx => DiagnosticReason::NotKdbx,
        ReadError::UnsupportedVersion => DiagnosticReason::UnsupportedVersion,
        ReadError::ResourceLimit => DiagnosticReason::ResourceLimit,
        ReadError::WrongPassword => DiagnosticReason::WrongPassword,
        ReadError::InvalidKeyFile => DiagnosticReason::InvalidKeyFile,
        ReadError::Corrupted => DiagnosticReason::Corrupted,
    }
}

pub(crate) const fn reason_from_open_error(error: OpenError) -> DiagnosticReason {
    match error {
        OpenError::Read(read) => reason_from_read_error(read),
        OpenError::NotFound => DiagnosticReason::NotFound,
        OpenError::PermissionDenied => DiagnosticReason::PermissionDenied,
        OpenError::Io => DiagnosticReason::Io,
        OpenError::StaleSession => DiagnosticReason::StaleSession,
        OpenError::Busy => DiagnosticReason::Busy,
        OpenError::NoSuchItem | OpenError::InvalidWebsite => DiagnosticReason::Unsupported,
        OpenError::EmptyPassword => DiagnosticReason::EmptyPassword,
        OpenError::AlreadyExists => DiagnosticReason::AlreadyExists,
        OpenError::Unsupported => DiagnosticReason::Unsupported,
        OpenError::OutcomeUncertain => DiagnosticReason::OutcomeUncertain,
    }
}

struct LoggerInner {
    dir: Option<PathBuf>,
    enabled: bool,
    clearing: bool,
}

/// Thread-safe redacted diagnostic logger coordinating local JSONL writes,
/// rotation, point-in-time export snapshots, and clears under one mutex.
pub(crate) struct DiagnosticLogger {
    inner: Mutex<LoggerInner>,
    clearing_active: AtomicBool,
    op_seq: AtomicU64,
    #[cfg(test)]
    clear_hook: Mutex<Option<Box<dyn Fn() + Send + Sync>>>,
}

impl Default for DiagnosticLogger {
    fn default() -> Self {
        Self::new()
    }
}

impl DiagnosticLogger {
    pub(crate) fn new() -> Self {
        let random = u64::from_le_bytes(
            uuid::Uuid::new_v4().as_bytes()[..8]
                .try_into()
                .expect("8 bytes"),
        );
        // Keep within 53-bit integer range with 16-bit counter headroom and non-zero start.
        let initial_op_id = ((random & 0x001F_FFFF_FFFF_0000) | 0x0001_0000_0000_0000) + 1;
        Self {
            inner: Mutex::new(LoggerInner {
                dir: None,
                enabled: false,
                clearing: false,
            }),
            clearing_active: AtomicBool::new(false),
            op_seq: AtomicU64::new(initial_op_id),
            #[cfg(test)]
            clear_hook: Mutex::new(None),
        }
    }

    pub(crate) fn next_op_id(&self) -> u64 {
        self.op_seq.fetch_add(1, Ordering::Relaxed)
    }

    pub(crate) fn configure(&self, dir: PathBuf, enabled: bool) {
        let mut inner = self.lock();
        inner.dir = Some(dir);
        inner.enabled = enabled;
    }

    pub(crate) fn set_enabled(&self, enabled: bool) {
        let mut inner = self.lock();
        inner.enabled = enabled;
    }

    pub(crate) fn is_enabled(&self) -> bool {
        self.lock().enabled
    }

    pub(crate) fn is_clearing(&self) -> bool {
        self.clearing_active.load(Ordering::Acquire)
    }

    /// Writes a single redacted diagnostic event if logging is enabled.
    /// IO/rotation errors are swallowed silently so main flows are never blocked
    /// and never trigger recursive diagnostic writes.
    pub(crate) fn record(&self, event: DiagnosticEvent) {
        let inner = self.lock();
        if !inner.enabled || inner.clearing {
            return;
        }
        let Some(dir) = inner.dir.as_ref() else {
            return;
        };
        let mut record = DiagnosticRecord {
            ts_ms: now_unix_ms(),
            level: event.level,
            op: event.op,
            stage: event.stage,
            outcome: event.outcome,
            op_id: event.op_id,
            vault_id: event.vault_id,
            related_op_id: event.related_op_id,
            identity_fingerprint: event.identity_fingerprint,
            system_error: event.system_error,
            reason: event.reason,
            meta: event.meta,
        };
        sanitize_record(&mut record);
        let Ok(mut line) = serde_json::to_string(&record) else {
            return;
        };
        line.push('\n');
        let line_bytes = line.as_bytes();
        if line_bytes.len() > MAX_DIAGNOSTIC_FILE_BYTES {
            return;
        }
        let _ = write_line_with_rotation(dir, line_bytes);
    }

    pub(crate) fn has_logs(&self) -> bool {
        matches!(self.has_logs_state(), Ok(true))
    }

    pub(crate) fn has_logs_state(&self) -> Result<bool, FileError> {
        let inner = self.lock();
        if inner.clearing {
            return Ok(false);
        }
        let Some(dir) = inner.dir.as_ref() else {
            return Ok(false);
        };
        let mut found_valid = false;
        for path in file_slots_oldest_to_newest(dir) {
            match file_has_valid_record(&path) {
                Ok(true) => found_valid = true,
                Ok(false) => {}
                Err(err) => {
                    return Err(match err.kind() {
                        io::ErrorKind::PermissionDenied => FileError::PermissionDenied,
                        _ => FileError::Io,
                    });
                }
            }
        }
        Ok(found_valid)
    }

    /// Captures an atomic point-in-time snapshot of all valid complete JSON lines
    /// ordered oldest-to-newest, ignoring partial/corrupted lines.
    pub(crate) fn export_snapshot(&self) -> Result<Vec<u8>, DiagnosticExportError> {
        let inner = self.lock();
        if inner.clearing {
            return Err(DiagnosticExportError::Busy);
        }
        let Some(dir) = inner.dir.as_ref() else {
            return Err(DiagnosticExportError::Unavailable);
        };
        let mut out = Vec::new();
        for path in file_slots_oldest_to_newest(dir) {
            append_valid_lines(&path, &mut out).map_err(|err| {
                DiagnosticExportError::File(match err.kind() {
                    io::ErrorKind::PermissionDenied => FileError::PermissionDenied,
                    _ => FileError::Io,
                })
            })?;
        }
        if out.is_empty() {
            return Err(DiagnosticExportError::NoLogs);
        }
        Ok(out)
    }

    /// Removes current and rotated diagnostic files under the writer lock.
    /// Rejects concurrent duplicate clears while a clear is already running.
    pub(crate) fn clear(&self) -> Result<(), DiagnosticClearError> {
        if self
            .clearing_active
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return Err(DiagnosticClearError::Busy);
        }
        let _active_guard = ClearActiveGuard(&self.clearing_active);

        #[cfg(test)]
        if let Some(hook) = self
            .clear_hook
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
        {
            hook();
        }

        let mut inner = self.lock();
        if inner.clearing {
            return Err(DiagnosticClearError::Busy);
        }
        inner.clearing = true;
        let dir = inner.dir.clone();
        let result = match dir {
            Some(dir) => remove_all_log_files(&dir).map_err(|_| DiagnosticClearError::Io),
            None => Err(DiagnosticClearError::Unavailable),
        };
        inner.clearing = false;
        result
    }

    #[cfg(test)]
    pub(crate) fn set_clear_hook(&self, hook: Option<Box<dyn Fn() + Send + Sync>>) {
        *self.clear_hook.lock().unwrap_or_else(|e| e.into_inner()) = hook;
    }

    fn lock(&self) -> MutexGuard<'_, LoggerInner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }
}

struct ClearActiveGuard<'a>(&'a AtomicBool);

impl Drop for ClearActiveGuard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Release);
    }
}

fn now_unix_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn file_slots_oldest_to_newest(dir: &Path) -> [PathBuf; MAX_DIAGNOSTIC_FILES] {
    [
        dir.join(format!("{DIAGNOSTICS_FILE_NAME}.2")),
        dir.join(format!("{DIAGNOSTICS_FILE_NAME}.1")),
        dir.join(DIAGNOSTICS_FILE_NAME),
    ]
}

fn ensure_diagnostics_dir(dir: &Path) -> io::Result<()> {
    match fs::symlink_metadata(dir) {
        Ok(meta) if meta.is_dir() => Ok(()),
        Ok(_) => Err(io::Error::new(
            io::ErrorKind::AlreadyExists,
            "diagnostics path is not a directory",
        )),
        Err(e) if e.kind() == io::ErrorKind::NotFound => {
            fs::create_dir_all(dir)?;
            set_dir_perms_0700(dir)
        }
        Err(e) => Err(e),
    }
}

#[cfg(unix)]
fn set_dir_perms_0700(path: &Path) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt as _;
    fs::set_permissions(path, fs::Permissions::from_mode(0o700))
}

#[cfg(not(unix))]
fn set_dir_perms_0700(_path: &Path) -> io::Result<()> {
    Ok(())
}

#[cfg(unix)]
fn set_file_perms_0600(path: &Path) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt as _;
    fs::set_permissions(path, fs::Permissions::from_mode(0o600))
}

#[cfg(not(unix))]
fn set_file_perms_0600(_path: &Path) -> io::Result<()> {
    Ok(())
}

fn open_append_0600(path: &Path) -> io::Result<File> {
    let mut options = OpenOptions::new();
    options.create(true).append(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let file = options.open(path)?;
    set_file_perms_0600(path)?;
    Ok(file)
}

fn ends_with_newline(path: &Path, len: u64) -> io::Result<bool> {
    if len == 0 {
        return Ok(true);
    }
    let mut file = File::open(path)?;
    file.seek(SeekFrom::Start(len - 1))?;
    let mut last = [0u8; 1];
    file.read_exact(&mut last)?;
    Ok(last[0] == b'\n')
}

fn truncate_to_last_newline(path: &Path) -> io::Result<u64> {
    let mut file = OpenOptions::new().read(true).write(true).open(path)?;
    let len = file.metadata()?.len();
    if len == 0 {
        return Ok(0);
    }
    let mut pos = len;
    let mut buf = [0u8; 8192];
    while pos > 0 {
        let chunk_len = pos.min(buf.len() as u64) as usize;
        pos -= chunk_len as u64;
        file.seek(SeekFrom::Start(pos))?;
        file.read_exact(&mut buf[..chunk_len])?;
        if let Some(rel) = buf[..chunk_len].iter().rposition(|&b| b == b'\n') {
            let new_len = pos + rel as u64 + 1;
            file.set_len(new_len)?;
            return Ok(new_len);
        }
    }
    file.set_len(0)?;
    Ok(0)
}

fn remove_file_if_exists(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e),
    }
}

fn rotate_files(dir: &Path) -> io::Result<()> {
    let p2 = dir.join(format!("{DIAGNOSTICS_FILE_NAME}.2"));
    let p1 = dir.join(format!("{DIAGNOSTICS_FILE_NAME}.1"));
    let p0 = dir.join(DIAGNOSTICS_FILE_NAME);

    remove_file_if_exists(&p2)?;
    if p1.exists() {
        fs::rename(&p1, &p2)?;
        set_file_perms_0600(&p2)?;
    }
    if p0.exists() {
        fs::rename(&p0, &p1)?;
        set_file_perms_0600(&p1)?;
    }
    Ok(())
}

fn write_line_with_rotation(dir: &Path, line_bytes: &[u8]) -> io::Result<()> {
    ensure_diagnostics_dir(dir)?;
    let current = dir.join(DIAGNOSTICS_FILE_NAME);

    match fs::symlink_metadata(&current) {
        Ok(meta) => {
            if !meta.is_file() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "diagnostics log target is not a regular file",
                ));
            }
            let mut current_len = meta.len();
            if current_len > 0 && !ends_with_newline(&current, current_len)? {
                current_len = truncate_to_last_newline(&current)?;
            }
            if current_len > 0
                && current_len.saturating_add(line_bytes.len() as u64)
                    > MAX_DIAGNOSTIC_FILE_BYTES as u64
            {
                rotate_files(dir)?;
            }
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => {}
        Err(e) => return Err(e),
    }

    let mut file = open_append_0600(&current)?;
    file.write_all(line_bytes)?;
    file.flush()
}

fn remove_all_log_files(dir: &Path) -> io::Result<()> {
    for path in file_slots_oldest_to_newest(dir) {
        remove_file_if_exists(&path)?;
    }
    Ok(())
}

fn is_canonical_uuid(raw: &str) -> bool {
    uuid::Uuid::parse_str(raw)
        .ok()
        .is_some_and(|u| u.hyphenated().to_string() == raw)
}

fn is_valid_fingerprint(fp: &str) -> bool {
    fp.len() == 8 && fp.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn allows_vault_id(op: DiagnosticOp) -> bool {
    !matches!(
        op,
        DiagnosticOp::SettingsSave | DiagnosticOp::DiagnosticExport | DiagnosticOp::DiagnosticClear
    )
}

fn allows_related_op_id(op: DiagnosticOp) -> bool {
    matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::UnlockPassword
            | DiagnosticOp::UnlockQuick
    )
}

fn allows_identity_fingerprint(op: DiagnosticOp) -> bool {
    matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::OpenVault
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::CreateVault
            | DiagnosticOp::UnlockPassword
            | DiagnosticOp::UnlockQuick
            | DiagnosticOp::SafeSave
    )
}

fn allows_system_error(op: DiagnosticOp, outcome: DiagnosticOutcome) -> bool {
    !matches!(
        op,
        DiagnosticOp::Lock
            | DiagnosticOp::CloseWindow
            | DiagnosticOp::Quit
            | DiagnosticOp::SettingsSave
            | DiagnosticOp::DiagnosticClear
    ) && matches!(
        outcome,
        DiagnosticOutcome::Failed
            | DiagnosticOutcome::Cancelled
            | DiagnosticOutcome::Revoked
            | DiagnosticOutcome::Uncertain
            | DiagnosticOutcome::Unresolved
    )
}

fn filter_meta_for_op(op: DiagnosticOp, mut meta: DiagnosticMeta) -> Option<DiagnosticMeta> {
    if !matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::OpenVault
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::CreateVault
    ) {
        meta.kdbx_minor = None;
        meta.kdf = None;
    }
    if !matches!(op, DiagnosticOp::UnlockPassword | DiagnosticOp::UnlockQuick) {
        meta.quick = None;
    }
    if !matches!(
        op,
        DiagnosticOp::UnlockPassword | DiagnosticOp::UnlockQuick | DiagnosticOp::CreateVault
    ) {
        meta.has_key_file = None;
    }
    if !matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::OpenVault
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::UnlockPassword
            | DiagnosticOp::UnlockQuick
    ) {
        meta.writable = None;
    }
    if !matches!(op, DiagnosticOp::CloseWindow | DiagnosticOp::Quit) {
        meta.can_save = None;
    }
    (!meta.is_empty()).then_some(meta)
}

fn sanitize_record(record: &mut DiagnosticRecord) {
    record.vault_id = record
        .vault_id
        .take()
        .filter(|id| allows_vault_id(record.op) && is_canonical_uuid(id));
    if !allows_related_op_id(record.op) {
        record.related_op_id = None;
    }
    record.identity_fingerprint = record
        .identity_fingerprint
        .take()
        .filter(|fp| allows_identity_fingerprint(record.op) && is_valid_fingerprint(fp));
    if !allows_system_error(record.op, record.outcome) {
        record.system_error = None;
    }
    record.meta = record
        .meta
        .take()
        .and_then(|meta| filter_meta_for_op(record.op, meta));
}

fn parse_complete_line(chunk: &[u8]) -> Option<DiagnosticRecord> {
    if !chunk.ends_with(b"\n") {
        return None;
    }
    let body = chunk
        .strip_suffix(b"\n")?
        .strip_suffix(b"\r")
        .unwrap_or_else(|| chunk.strip_suffix(b"\n").unwrap_or(chunk));
    let text = std::str::from_utf8(body).ok()?.trim();
    if text.is_empty() {
        return None;
    }
    let mut record = serde_json::from_str::<DiagnosticRecord>(text).ok()?;
    sanitize_record(&mut record);
    Some(record)
}

fn file_has_valid_record(path: &Path) -> io::Result<bool> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(false),
        Err(err) => return Err(err),
    };
    Ok(bytes
        .split_inclusive(|&b| b == b'\n')
        .any(|chunk| parse_complete_line(chunk).is_some()))
}

fn append_valid_lines(path: &Path, out: &mut Vec<u8>) -> io::Result<()> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(err) => return Err(err),
    };
    for chunk in bytes.split_inclusive(|&b| b == b'\n') {
        if let Some(record) = parse_complete_line(chunk)
            && serde_json::to_writer(&mut *out, &record).is_ok()
        {
            out.push(b'\n');
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Barrier};

    fn sample_event(op_id: u64) -> DiagnosticEvent {
        DiagnosticEvent::new(
            DiagnosticLevel::INFO,
            DiagnosticOp::SafeSave,
            DiagnosticStage::AtomicReplace,
            DiagnosticOutcome::Succeeded,
            op_id,
        )
        .vault(Some("11111111-1111-1111-1111-111111111111".into()))
    }

    #[test]
    fn rotation_bounds_file_sizes_and_count_and_sets_unix_0600_perms() {
        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        let logger = DiagnosticLogger::new();
        logger.configure(diag_dir.clone(), true);

        // Write enough events to exceed 3 * 2 MiB and trigger multiple rotations.
        let sample_line = serde_json::to_string(&DiagnosticRecord {
            ts_ms: 1,
            level: DiagnosticLevel::INFO,
            op: DiagnosticOp::SafeSave,
            stage: DiagnosticStage::AtomicReplace,
            outcome: DiagnosticOutcome::Succeeded,
            op_id: 100_000,
            vault_id: Some("11111111-1111-1111-1111-111111111111".into()),
            related_op_id: None,
            identity_fingerprint: None,
            system_error: None,
            reason: None,
            meta: None,
        })
        .unwrap()
        .len()
            + 1;
        let needed = (MAX_DIAGNOSTIC_FILE_BYTES * 3 / sample_line) + 500;
        for op_id in 1..=(needed as u64) {
            logger.record(sample_event(op_id));
        }

        let entries: Vec<_> = fs::read_dir(&diag_dir)
            .unwrap()
            .map(|e| e.unwrap().path())
            .collect();
        assert_eq!(entries.len(), MAX_DIAGNOSTIC_FILES);
        for slot in file_slots_oldest_to_newest(&diag_dir) {
            let meta = fs::metadata(&slot).unwrap();
            assert!(meta.len() <= MAX_DIAGNOSTIC_FILE_BYTES as u64);
            assert!(meta.len() > 0);
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt as _;
                assert_eq!(meta.permissions().mode() & 0o777, 0o600);
            }
            let content = fs::read_to_string(&slot).unwrap();
            assert!(content.ends_with('\n'));
            for line in content.lines() {
                let parsed: DiagnosticRecord = serde_json::from_str(line).unwrap();
                assert!(parsed.op_id >= 1);
            }
        }
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt as _;
            let dir_mode = fs::metadata(&diag_dir).unwrap().permissions().mode() & 0o777;
            assert_eq!(dir_mode, 0o700);
        }

        // Export snapshot preserves oldest-to-newest order with no gaps or duplicates.
        let snapshot = logger.export_snapshot().unwrap();
        let text = String::from_utf8(snapshot).unwrap();
        let ids: Vec<u64> = text
            .lines()
            .map(|line| {
                serde_json::from_str::<DiagnosticRecord>(line)
                    .unwrap()
                    .op_id
            })
            .collect();
        assert!(!ids.is_empty());
        for pair in ids.windows(2) {
            assert_eq!(pair[0] + 1, pair[1]);
        }
    }

    #[test]
    fn concurrent_write_and_export_snapshot_has_no_gaps_or_duplicates() {
        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        let logger = Arc::new(DiagnosticLogger::new());
        logger.configure(diag_dir, true);

        let writer_logger = Arc::clone(&logger);
        let stop = Arc::new(AtomicBool::new(false));
        let writer_stop = Arc::clone(&stop);

        let writer = std::thread::spawn(move || {
            let mut seq = 1u64;
            while !writer_stop.load(Ordering::Acquire) || seq < 200 {
                writer_logger.record(sample_event(seq));
                seq += 1;
            }
        });

        for _ in 0..40 {
            if logger.has_logs() {
                let snapshot = logger.export_snapshot().unwrap();
                let text = String::from_utf8(snapshot).unwrap();
                let ids: Vec<u64> = text
                    .lines()
                    .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
                    .collect();
                assert!(!ids.is_empty());
                for pair in ids.windows(2) {
                    assert_eq!(pair[0] + 1, pair[1]);
                }
            }
            std::thread::yield_now();
        }

        stop.store(true, Ordering::Release);
        writer.join().unwrap();
    }

    #[test]
    fn concurrent_clear_rejects_duplicate_and_prevents_cleared_records_from_reappearing() {
        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        let logger = Arc::new(DiagnosticLogger::new());
        logger.configure(diag_dir.clone(), true);

        // Pre-populate rotated files with pre-clear records (op_id <= 10_000).
        let line_len = 200usize;
        let pre_count = (MAX_DIAGNOSTIC_FILE_BYTES * 2 / line_len) as u64;
        for op_id in 1..=pre_count {
            logger.record(sample_event(op_id));
        }

        // Verify duplicate clear while one clear is in flight is rejected with Busy.
        let entered = Arc::new(Barrier::new(2));
        let proceed = Arc::new(Barrier::new(2));
        let entered_hook = Arc::clone(&entered);
        let proceed_hook = Arc::clone(&proceed);
        logger.set_clear_hook(Some(Box::new(move || {
            entered_hook.wait();
            proceed_hook.wait();
        })));

        let logger_1 = Arc::clone(&logger);
        let t1 = std::thread::spawn(move || logger_1.clear());
        entered.wait();
        assert_eq!(logger.clear(), Err(DiagnosticClearError::Busy));
        proceed.wait();
        assert_eq!(t1.join().unwrap(), Ok(()));
        logger.set_clear_hook(None);
        assert!(!logger.has_logs());

        // Now race concurrent clear against continuous writing + rotation.
        for op_id in 1..=500u64 {
            logger.record(sample_event(op_id));
        }
        let logger_w = Arc::clone(&logger);
        let start = Arc::new(Barrier::new(2));
        let start_w = Arc::clone(&start);
        let writer = std::thread::spawn(move || {
            start_w.wait();
            for op_id in 1_000_000..1_000_500u64 {
                logger_w.record(sample_event(op_id));
            }
        });
        start.wait();
        assert_eq!(logger.clear(), Ok(()));
        writer.join().unwrap();

        if logger.has_logs() {
            let snapshot = logger.export_snapshot().unwrap();
            let text = String::from_utf8(snapshot).unwrap();
            for line in text.lines() {
                let record: DiagnosticRecord = serde_json::from_str(line).unwrap();
                assert!(
                    record.op_id >= 1_000_000,
                    "pre-clear record {} reappeared",
                    record.op_id
                );
            }
        }
    }

    #[test]
    fn corrupt_half_lines_are_ignored_and_never_stitched_on_append() {
        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        fs::create_dir_all(&diag_dir).unwrap();
        let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);
        // Simulate crash mid-line without trailing newline.
        fs::write(&file_path, br#"{"ts_ms":1,"level":"INFO""#).unwrap();

        let logger = DiagnosticLogger::new();
        logger.configure(diag_dir.clone(), true);
        assert!(!logger.has_logs());
        assert_eq!(logger.export_snapshot(), Err(DiagnosticExportError::NoLogs));

        // Next append must not stitch onto the half-line.
        logger.record(sample_event(42));
        assert!(logger.has_logs());
        let snapshot = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
        let lines: Vec<_> = snapshot.lines().collect();
        assert_eq!(lines.len(), 1);
        let parsed: DiagnosticRecord = serde_json::from_str(lines[0]).unwrap();
        assert_eq!(parsed.op_id, 42);
    }

    #[test]
    fn export_rejects_and_never_copies_unknown_fields() {
        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        fs::create_dir_all(&diag_dir).unwrap();
        let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);

        let lines = [
            // Unknown top-level field
            r#"{"ts_ms":1,"level":"INFO","op":"safe_save","stage":"atomic_replace","outcome":"succeeded","op_id":1,"unknown_secret":"SYNTH_UNKNOWN_TOP"}"#,
            // Unknown field in meta
            r#"{"ts_ms":2,"level":"INFO","op":"safe_save","stage":"atomic_replace","outcome":"succeeded","op_id":2,"meta":{"writable":true,"secret_path":"SYNTH_UNKNOWN_META"}}"#,
            // Unknown field in system_error
            r#"{"ts_ms":3,"level":"ERROR","op":"safe_save","stage":"atomic_replace","outcome":"failed","op_id":3,"system_error":{"domain":"posix","code":13,"raw":"SYNTH_UNKNOWN_SYS"}}"#,
        ];
        fs::write(&file_path, format!("{}\n", lines.join("\n"))).unwrap();

        let logger = DiagnosticLogger::new();
        logger.configure(diag_dir.clone(), true);
        assert!(!logger.has_logs());
        assert_eq!(logger.export_snapshot(), Err(DiagnosticExportError::NoLogs));

        // Append a real valid event; export must include ONLY the valid event and zero unknown fields.
        logger.record(sample_event(99));
        assert!(logger.has_logs());
        let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
        assert!(!exported.contains("SYNTH_UNKNOWN_TOP"));
        assert!(!exported.contains("SYNTH_UNKNOWN_META"));
        assert!(!exported.contains("SYNTH_UNKNOWN_SYS"));
        let exported_lines: Vec<_> = exported.lines().collect();
        assert_eq!(exported_lines.len(), 1);
        let parsed: DiagnosticRecord = serde_json::from_str(exported_lines[0]).unwrap();
        assert_eq!(parsed.op_id, 99);
    }

    #[cfg(unix)]
    #[test]
    fn export_snapshot_fails_on_unreadable_retained_file_instead_of_partial_success() {
        use std::os::unix::fs::PermissionsExt as _;

        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        let logger = DiagnosticLogger::new();
        logger.configure(diag_dir.clone(), true);

        logger.record(sample_event(1));
        let p1 = diag_dir.join(format!("{DIAGNOSTICS_FILE_NAME}.1"));
        fs::write(&p1, b"not-even-reached").unwrap();
        fs::set_permissions(&p1, fs::Permissions::from_mode(0o000)).unwrap();

        let res = logger.export_snapshot();
        fs::set_permissions(&p1, fs::Permissions::from_mode(0o600)).unwrap();
        assert_eq!(
            res,
            Err(DiagnosticExportError::File(FileError::PermissionDenied))
        );
    }

    #[test]
    fn non_uuid_vault_id_is_stripped_on_record_and_parse_and_optional_fields_restricted() {
        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        let logger = DiagnosticLogger::new();
        logger.configure(diag_dir.clone(), true);

        // 1. On record: non-UUID vault_id and disallowed optional fields for SettingsSave are stripped.
        logger.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SettingsSave,
                DiagnosticStage::RustDecision,
                DiagnosticOutcome::Succeeded,
                10,
            )
            .vault(Some("/secret/vault/name.kdbx".into()))
            .related_op(Some(99))
            .fingerprint(Some("abcdef01".into()))
            .meta(DiagnosticMeta {
                kdbx_minor: Some(1),
                writable: Some(true),
                ..DiagnosticMeta::default()
            }),
        );

        let retained = fs::read_to_string(diag_dir.join(DIAGNOSTICS_FILE_NAME)).unwrap();
        assert!(!retained.contains("/secret/vault/name.kdbx"));
        assert!(!retained.contains("abcdef01"));
        assert!(!retained.contains("related_op_id"));
        let parsed: DiagnosticRecord =
            serde_json::from_str(retained.lines().next().unwrap()).unwrap();
        assert_eq!(parsed.vault_id, None);
        assert_eq!(parsed.related_op_id, None);
        assert_eq!(parsed.identity_fingerprint, None);
        assert_eq!(parsed.meta, None);

        // 2. On parse/export: non-UUID vault_id and disallowed optional fields on disk are stripped.
        let legacy_line = r#"{"ts_ms":5,"level":"INFO","op":"clipboard_write","stage":"request","outcome":"started","op_id":11,"vault_id":"legacy-name-leak","related_op_id":7,"identity_fingerprint":"01234567","meta":{"kdbx_minor":1}}"#;
        fs::write(
            diag_dir.join(DIAGNOSTICS_FILE_NAME),
            format!("{legacy_line}\n"),
        )
        .unwrap();
        let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
        assert!(!exported.contains("legacy-name-leak"));
        assert!(!exported.contains("01234567"));
        assert!(!exported.contains("related_op_id"));
        assert!(!exported.contains("kdbx_minor"));
        let exp_record: DiagnosticRecord =
            serde_json::from_str(exported.lines().next().unwrap()).unwrap();
        assert_eq!(exp_record.op_id, 11);
        assert_eq!(exp_record.vault_id, None);
    }

    #[test]
    fn missing_trailing_newline_tail_is_truncated_instead_of_promoted_on_append() {
        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        fs::create_dir_all(&diag_dir).unwrap();
        let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);

        // Case A: Entire file has valid JSON shape except missing trailing '\n'.
        let un_terminated = r#"{"ts_ms":1,"level":"INFO","op":"safe_save","stage":"atomic_replace","outcome":"succeeded","op_id":77}"#;
        fs::write(&file_path, un_terminated.as_bytes()).unwrap();

        let logger = DiagnosticLogger::new();
        logger.configure(diag_dir.clone(), true);
        assert!(!logger.has_logs());

        logger.record(sample_event(88));
        let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
        let ids: Vec<u64> = exported
            .lines()
            .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
            .collect();
        assert_eq!(ids, vec![88]);

        // Case B: One complete line + one un-terminated complete-JSON tail -> preserve first, drop tail.
        let complete = serde_json::to_string(&DiagnosticRecord {
            ts_ms: 2,
            level: DiagnosticLevel::INFO,
            op: DiagnosticOp::SafeSave,
            stage: DiagnosticStage::AtomicReplace,
            outcome: DiagnosticOutcome::Succeeded,
            op_id: 55,
            vault_id: None,
            related_op_id: None,
            identity_fingerprint: None,
            system_error: None,
            reason: None,
            meta: None,
        })
        .unwrap();
        fs::write(&file_path, format!("{complete}\n{un_terminated}")).unwrap();

        logger.record(sample_event(99));
        let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
        let ids: Vec<u64> = exported
            .lines()
            .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
            .collect();
        assert_eq!(ids, vec![55, 99]);
    }

    #[cfg(unix)]
    #[test]
    fn unreadable_log_file_reports_none_has_logs_and_remains_clearable() {
        use std::os::unix::fs::PermissionsExt as _;

        let dir = tempfile::tempdir().unwrap();
        let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
        fs::create_dir_all(&diag_dir).unwrap();
        let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);
        fs::write(&file_path, b"placeholder\n").unwrap();
        fs::set_permissions(&file_path, fs::Permissions::from_mode(0o000)).unwrap();

        let logger = DiagnosticLogger::new();
        logger.configure(diag_dir.clone(), false);
        assert_eq!(logger.has_logs_state(), Err(FileError::PermissionDenied));
        assert_eq!(
            logger.export_snapshot(),
            Err(DiagnosticExportError::File(FileError::PermissionDenied))
        );
        assert_eq!(logger.clear(), Ok(()));
        assert!(!file_path.exists());
        assert_eq!(logger.has_logs_state(), Ok(false));
    }
}
