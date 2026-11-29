//! Keelune 业务核心：规则、会话、epoch/generation 撤销。
//! 直接读写 keepass-rs 模型，未知字段原样保留；不依赖 UI 或平台类型。

mod kdbx;
mod recent;
mod session;
mod settings;
mod strength;
mod view;

pub use kdbx::{
    CreateError, MAX_DATABASE_BYTES, MAX_PASSWORD_BYTES, ReadError, create, default_kdf,
    inspect_header, read,
};
pub use kdbx::{KdfKind, inspect_kdf};
pub use recent::{MAX_RECENT_VAULTS, UnavailableReason};
pub use session::access::{
    AccessAction, AccessActionKind, AccessIntent, AccessIssue, AccessIssueKind, AccessPhase,
    AccessView, BiometricMethod, FileIdentity, FileRequest, FileResult, FileSelection,
    VaultSummary,
};
pub use session::{
    Core, DEFAULT_CLIPBOARD_MS, DEFAULT_IDLE_MS, Effect, Event, FileError, KeychainError,
    LockReason, OpenError, Outcome, OutputError, QuickUnlockError, Reply, SystemEvent, Token,
};
pub use session::{generator, workspace, workspace_media};
pub use settings::{
    AppSettings, AppearanceMode, ClipboardTimeout, ColorStyle, IdleTimeout, SettingsSnapshot,
};
pub use strength::{Strength, password_strength};
pub use view::{EntryDetail, FieldView, GroupNode};
pub use zeroize::Zeroizing;

/// 核心 crate 版本，用于打通 UI → facade → core 调用链。
pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

#[cfg(test)]
mod tests {
    #[test]
    fn version_is_package_version() {
        assert_eq!(super::version(), "0.1.0");
    }
}
