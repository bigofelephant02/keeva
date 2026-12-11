//! Remote source operations at the authenticated session boundary.
use super::*;

mod operations;
mod projection;
mod receipts;
mod refresh;
mod requests;
#[cfg(test)]
mod tests;
mod types;

use types::{
    Credential, PendingRefresh, PendingRemote, ReadOwner, RefreshPhase, RemoteKind, receipt_token,
    webdav_write_error,
};
pub(in crate::session) use types::{
    RemoteState, file_error, open_error, protocol_error, transport_error,
};
pub use types::{
    RemoteSubmitError, RemoteSubmitKind, RemoteSubmitNavigation, RemoteSubmitOutcome,
    remote_error_for_unavailable,
};
