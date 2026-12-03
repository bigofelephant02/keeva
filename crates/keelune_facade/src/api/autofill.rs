//! Autofill settings, pairing decisions, and local transport events.

use super::session::{FileErrorView, ReplyView, core};
use keelune_core::{LocalIpcEvent, Zeroizing, autofill::AutofillIssue};

pub enum AutofillIssueView {
    Directory { error: FileErrorView },
    SecureStore,
    Connection,
}

impl From<AutofillIssue> for AutofillIssueView {
    fn from(issue: AutofillIssue) -> Self {
        match issue {
            AutofillIssue::Directory(error) => Self::Directory {
                error: error.into(),
            },
            AutofillIssue::SecureStore => Self::SecureStore,
            AutofillIssue::Connection => Self::Connection,
        }
    }
}

pub struct AutofillPairingView {
    pub id: String,
    pub code: String,
}

pub struct AutofillView {
    pub enabled: bool,
    pub authorized: bool,
    pub listening: bool,
    pub busy: bool,
    pub issue: Option<AutofillIssueView>,
    pub pairing: Option<AutofillPairingView>,
    pub client_ids: Vec<String>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_view() -> AutofillView {
    let view = core().autofill_view();
    AutofillView {
        enabled: view.enabled,
        authorized: view.authorized,
        listening: view.listening,
        busy: view.busy,
        issue: view.issue.map(Into::into),
        pairing: view.pairing.map(|prompt| AutofillPairingView {
            id: prompt.pairing_id,
            code: prompt.code,
        }),
        client_ids: view.client_ids,
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_set_enabled(enabled: bool) -> ReplyView {
    core().autofill_set_enabled(enabled).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_authorize_directory() -> ReplyView {
    core().autofill_authorize_directory().into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_revoke_directory() -> ReplyView {
    core().autofill_revoke_directory().into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_decide_pairing(id: String, approved: bool) -> ReplyView {
    core().autofill_decide_pairing(&id, approved).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_revoke_client(id: String) -> ReplyView {
    core().autofill_revoke_client(&id).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_sync_appearance() -> ReplyView {
    core().autofill_sync_appearance().into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_local_connected(connection_id: String, peer: String, now_ms: u64) -> ReplyView {
    core()
        .autofill_local_event(
            LocalIpcEvent::Connected {
                connection_id,
                peer,
            },
            now_ms,
        )
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_local_message(connection_id: String, bytes: Vec<u8>, now_ms: u64) -> ReplyView {
    core()
        .autofill_local_event(
            LocalIpcEvent::Message {
                connection_id,
                bytes: Zeroizing::new(bytes),
            },
            now_ms,
        )
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_local_disconnected(connection_id: String, now_ms: u64) -> ReplyView {
    core()
        .autofill_local_event(LocalIpcEvent::Disconnected { connection_id }, now_ms)
        .into()
}
