//! FRB 绑定入口。只放对 UI 开放的函数与视图类型。

/// 返回核心版本，用于验证 UI → facade → core 调用链。
#[flutter_rust_bridge::frb(sync)]
pub fn core_version() -> String {
    crate::core_version()
}

pub mod access;
pub mod generator;
pub mod session;
pub mod totp;
pub mod vault;
pub mod workspace;
pub mod workspace_draft;
pub mod workspace_media;
pub mod workspace_save;
pub mod workspace_structure;
