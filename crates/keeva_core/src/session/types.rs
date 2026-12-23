//! Public domain errors, events, reply, and projections for the application session.
use super::{create, draft, save, transfer};
use crate::kdbx::ReadError;
use crate::remote::RemoteError;
use keeva_platform::{FileError, KeychainError};

pub(super) fn file_error(e: FileError) -> OpenError {
    match e {
        FileError::NotFound => OpenError::NotFound,
        FileError::PermissionDenied => OpenError::PermissionDenied,
        FileError::TooLarge => OpenError::Read(ReadError::TooLarge),
        FileError::OutcomeUncertain => OpenError::OutcomeUncertain,
        FileError::AlreadyExists => OpenError::AlreadyExists,
        FileError::Unsupported => OpenError::Unsupported,
        FileError::InvalidReference | FileError::Io | FileError::Unexpected => OpenError::Io,
    }
}

/// 重试最近条目失败时记录的原因。文件访问类错误各自保留，其余归为无法读取。
pub(super) fn unavailable_reason(e: OpenError) -> crate::UnavailableReason {
    match e {
        OpenError::NotFound => crate::UnavailableReason::NotFound,
        OpenError::PermissionDenied => crate::UnavailableReason::PermissionDenied,
        _ => crate::UnavailableReason::Unreadable,
    }
}

pub const DEFAULT_IDLE_MS: u64 = crate::IdleTimeout::FiveMinutes.as_ms();
pub const DEFAULT_CLIPBOARD_MS: u64 = crate::ClipboardTimeout::ThirtySeconds.as_ms();

/// 快速解锁流程的失败，UI 据此选择文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QuickUnlockError {
    Keychain(KeychainError),
    /// 未解锁，或库不在最近列表。
    NotAvailable,
    /// 登记失效（版本不符、条目丢失、摘要不再匹配），已清除，需用主密码重新开启。
    Invalidated,
    Busy,
}

/// 打开或解锁失败的分类，UI 据此选择文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpenError {
    Read(ReadError),
    NotFound,
    PermissionDenied,
    Io,
    /// 已锁定或已切换，请求的会话不存在。
    StaleSession,
    /// 已有解锁进行中。
    Busy,
    /// 条目、分组或字段不存在。
    NoSuchItem,
    /// 条目网址不是有效的 HTTP 或 HTTPS 网址。
    InvalidWebsite,
    /// 新建时主密码为空。
    EmptyPassword,
    AlreadyExists,
    Unsupported,
    TooLarge,
    OutcomeUncertain,
}

/// 锁定的原因（解锁页据此显示提示，如「闲置后已自动锁定」）。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LockReason {
    Manual,
    Idle,
    ScreenLocked,
    Sleep,
    /// 解锁另一个库前先锁定当前库。
    Switched,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardSource {
    Entry,
    History,
    Generator,
}

#[derive(Debug, PartialEq, Eq)]
pub enum ClipboardField {
    Username,
    Password,
    Url,
    Notes,
    Totp,
    GeneratedPassword,
    Custom(String),
}

impl ClipboardField {
    pub(super) fn from_key(key: &str) -> Self {
        use keepass::db::fields;
        match key {
            fields::USERNAME => Self::Username,
            fields::PASSWORD => Self::Password,
            fields::URL => Self::Url,
            fields::NOTES => Self::Notes,
            key => Self::Custom(key.to_owned()),
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct ClipboardCopyInfo {
    pub source: ClipboardSource,
    pub field: ClipboardField,
    pub clear_after_ms: u64,
}

/// 状态变化通知，UI 据此刷新。
#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    ConnectionsChanged,
    ConnectionAdded {
        id: String,
    },
    ConnectionUpdated {
        id: String,
    },
    RemoteReauthorized {
        id: String,
    },
    RemoteVaultOpened {
        id: String,
    },
    RemoteBrowseChanged,
    RemoteBrowseFailed(RemoteError),
    DropboxAuthCancelled,
    ConnectionFailed(RemoteError),
    AutofillChanged,
    WebTotpBindChanged,
    AccessChanged,
    Unlocked,
    Locked(LockReason),
    ClipboardCleared,
    ClipboardCopied(ClipboardCopyInfo),
    ClipboardCopyFailed,
    WebsiteOpenFailed,
    AttachmentExported,
    AttachmentExportFailed(FileError),
    ImportChanged,
    ImportFailed(transfer::TransferFailure),
    VaultExported(crate::ExportFormat),
    VaultExportFailed(transfer::TransferFailure),
    AttachmentPicker(draft::AttachmentPickerStatus),
    TotpSetup(draft::TotpSetupStatus),
    Save(save::Event),
    /// 最近记录或设备登记持久化失败。
    RecentSaveFailed,
    /// 新建的库已写盘并读回校验，已进入最近列表。
    Created,
    CreateFailed {
        error: OpenError,
        key_file: Option<create::CreatedKeyFileState>,
    },
    /// 快速解锁已开启（Keychain 写入成功并已登记）。
    QuickUnlockEnabled,
    QuickUnlockEnableFailed(QuickUnlockError),
    /// 快速解锁已关闭，或因失效被清除。
    QuickUnlockDisabled,
    /// 快速解锁失败；主密码入口不受影响。
    QuickUnlockFailed(QuickUnlockError),
    CloseSaveSettled {
        request_id: String,
    },
}

/// Opaque task metadata; sensitive HTTP requests remain owned by Core.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HttpTaskSpec {
    pub token: super::Token,
    pub mutating: bool,
}

/// 一次调用的结果：要执行的效果与发生的事件。
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Reply {
    pub effects: Vec<keeva_platform::Effect>,
    pub http_tasks: Vec<HttpTaskSpec>,
    pub events: Vec<Event>,
}

impl Reply {
    pub(crate) fn append(&mut self, mut other: Reply) {
        self.effects.append(&mut other.effects);
        self.http_tasks.append(&mut other.http_tasks);
        self.events.append(&mut other.events);
    }

    pub fn changed(&self) -> bool {
        self.events.iter().any(|event| match event {
            Event::Save(save) => save.changes_visible_state(),
            Event::AttachmentPicker(_) | Event::TotpSetup(_) => false,
            _ => true,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DropboxAppKeyBlockReason {
    ActiveDropboxVault,
    Unavailable,
}

#[derive(Clone, PartialEq, Eq)]
pub struct SettingsProjection {
    pub color_style: crate::ColorStyle,
    pub appearance_mode: crate::AppearanceMode,
    pub surface_material: crate::SurfaceMaterial,
    pub icon_pack: crate::IconPack,
    pub unlock_landing: crate::UnlockLanding,
    pub idle_timeout: crate::IdleTimeout,
    pub lock_on_screen_sleep: bool,
    pub clipboard_timeout: crate::ClipboardTimeout,
    pub diagnostic_logging_enabled: bool,
    pub dropbox_enabled: bool,
    pub has_builtin_dropbox_app_key: bool,
    pub custom_dropbox_app_key: Option<String>,
    pub can_change_dropbox_app_key: bool,
    pub dropbox_app_key_block_reason: Option<DropboxAppKeyBlockReason>,
    pub can_reset_dropbox_app_key: bool,
    pub quick_unlock_configured: bool,
    pub can_toggle_quick_unlock: bool,
}

impl std::fmt::Debug for SettingsProjection {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SettingsProjection")
            .field("color_style", &self.color_style)
            .field("appearance_mode", &self.appearance_mode)
            .field("surface_material", &self.surface_material)
            .field("icon_pack", &self.icon_pack)
            .field("unlock_landing", &self.unlock_landing)
            .field("idle_timeout", &self.idle_timeout)
            .field("lock_on_screen_sleep", &self.lock_on_screen_sleep)
            .field("clipboard_timeout", &self.clipboard_timeout)
            .field(
                "diagnostic_logging_enabled",
                &self.diagnostic_logging_enabled,
            )
            .field("dropbox_enabled", &self.dropbox_enabled)
            .field(
                "has_builtin_dropbox_app_key",
                &self.has_builtin_dropbox_app_key,
            )
            .field(
                "has_custom_dropbox_app_key",
                &self.custom_dropbox_app_key.is_some(),
            )
            .field(
                "can_change_dropbox_app_key",
                &self.can_change_dropbox_app_key,
            )
            .field(
                "dropbox_app_key_block_reason",
                &self.dropbox_app_key_block_reason,
            )
            .field("can_reset_dropbox_app_key", &self.can_reset_dropbox_app_key)
            .field("quick_unlock_configured", &self.quick_unlock_configured)
            .field("can_toggle_quick_unlock", &self.can_toggle_quick_unlock)
            .finish()
    }
}
