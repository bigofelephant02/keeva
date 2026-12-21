//! FRB 绑定入口。只放对 UI 开放的函数与视图类型。

pub mod access;
pub mod autofill;
mod autofill_conversions;
pub mod close;
pub mod diagnostics;
pub mod generator;
pub mod menu;
pub mod passkey;
pub mod remote;
pub mod session;
mod session_conversions;
mod session_effect_conversions;
mod session_outcome_conversions;
pub mod session_views;
pub mod totp;
pub mod vault;
mod vault_conversions;
pub mod workspace;
pub mod workspace_draft;
mod workspace_draft_conversions;
pub mod workspace_media;
pub mod workspace_save;
mod workspace_save_conversions;
pub mod workspace_structure;
pub mod workspace_transfer;
