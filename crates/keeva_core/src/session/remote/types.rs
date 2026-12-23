use super::http::Receipt;
use super::*;
use crate::connections::ConnectionRecord;
use crate::http::HttpError;
use crate::remote::{
    DropboxSecret, RemoteBrowse, RemoteEntry, RemoteWriteError, VaultSource, webdav::WebDavError,
};
use std::collections::HashMap;

#[derive(Default)]
pub(in crate::session) struct RemoteState {
    pub(super) pending: HashMap<Token, PendingRemote>,
    pub(super) refreshes: HashMap<String, PendingRefresh>,
    pub(super) credentials: HashMap<String, Credential>,
    pub(super) browse: Option<RemoteBrowse>,
    pub(super) creation_connection: Option<String>,
}

#[derive(Clone)]
pub(super) struct Credential {
    pub(super) secret: DropboxSecret,
    pub(super) generation: u64,
}

pub(super) struct PendingRemote {
    pub(super) epoch: u64,
    pub(super) connection: ConnectionRecord,
    pub(super) kind: RemoteKind,
    pub(super) http: bool,
    pub(super) secret: Option<DropboxSecret>,
    pub(super) credential_generation: u64,
    pub(super) retried: bool,
}

pub(super) enum RemoteKind {
    Browse {
        folder_path: String,
        entries: Vec<RemoteEntry>,
        pages: usize,
        entry_count: usize,
        cursor: Option<Zeroizing<String>>,
    },
    Read {
        owner_token: Token,
        source: VaultSource,
        owner: ReadOwner,
        condition: ReadCondition,
    },
    CreateCheck {
        owner_token: Token,
        path: String,
    },
    CreateWrite {
        owner_token: Token,
        path: String,
        bytes: Zeroizing<Vec<u8>>,
    },
    Write {
        owner_token: Token,
        source: VaultSource,
        version: crate::remote::RemoteVersion,
        bytes: Zeroizing<Vec<u8>>,
    },
}

#[derive(Clone)]
pub(super) enum ReadCondition {
    Unconditional,
    WebDavIfNoneMatch {
        vault_id: String,
        version: crate::remote::RemoteVersion,
    },
    DropboxMetadataCheck {
        vault_id: String,
        version: crate::remote::RemoteVersion,
    },
}

#[derive(Clone, Copy)]
pub(super) enum ReadOwner {
    Access,
    Save,
    Create,
}

pub(super) struct PendingRefresh {
    pub(super) token: Token,
    pub(super) epoch: u64,
    pub(super) previous: DropboxSecret,
    pub(super) waiting: Vec<PendingRemote>,
    pub(super) phase: RefreshPhase,
    pub(super) cancelled: bool,
}

pub(super) enum RefreshPhase {
    Request,
    Persist {
        secret: DropboxSecret,
        claimed: bool,
    },
}

impl RemoteState {
    pub(in crate::session) fn create_write_owner(&self, token: Token) -> Option<Token> {
        match &self.pending.get(&token)?.kind {
            RemoteKind::CreateWrite { owner_token, .. } => Some(*owner_token),
            _ => None,
        }
    }

    pub(in crate::session) fn begin_create_connection(&mut self, connection_id: &str) {
        self.creation_connection = Some(connection_id.to_owned());
    }

    pub(in crate::session) fn finish_create_connection(&mut self) {
        self.creation_connection = None;
    }

    pub(in crate::session) fn disable_dropbox(
        &mut self,
        ids: &[String],
        tokens: &mut TokenRegistry,
    ) -> Vec<Token> {
        let mut removed_http = Vec::new();
        self.pending.retain(|token, pending| {
            let keep = !ids.contains(&pending.connection.connection_id);
            if !keep {
                tokens.remove(*token);
                if pending.http {
                    removed_http.push(*token);
                }
            }
            keep
        });
        self.refreshes.retain(|id, refresh| {
            if !ids.contains(id) {
                return true;
            }
            if matches!(refresh.phase, RefreshPhase::Request) {
                removed_http.push(refresh.token);
            }
            if matches!(refresh.phase, RefreshPhase::Persist { claimed: true, .. }) {
                refresh.cancelled = true;
                true
            } else {
                tokens.remove(refresh.token);
                false
            }
        });
        self.credentials.clear();
        if self
            .browse
            .as_ref()
            .is_some_and(|browse| ids.contains(&browse.connection_id))
        {
            self.browse = None;
        }
        if self
            .creation_connection
            .as_ref()
            .is_some_and(|id| ids.contains(id))
        {
            self.creation_connection = None;
        }
        removed_http
    }

    pub(in crate::session) fn write_owner(&self, token: Token) -> Option<Token> {
        match &self.pending.get(&token)?.kind {
            RemoteKind::Write { owner_token, .. } => Some(*owner_token),
            _ => None,
        }
    }

    pub(in crate::session) fn revoke(&mut self, tokens: &mut TokenRegistry) {
        for token in self.pending.keys().copied() {
            tokens.remove(token);
        }
        self.pending.clear();
        self.refreshes.retain(|_, refresh| {
            if matches!(refresh.phase, RefreshPhase::Persist { claimed: true, .. }) {
                // The OS can still finish this store. Keep its account owned until receipt.
                refresh.cancelled = true;
                true
            } else {
                tokens.remove(refresh.token);
                false
            }
        });
        self.credentials.clear();
        self.browse = None;
        self.creation_connection = None;
    }

    pub(in crate::session) fn forget_connection(&mut self, connection_id: &str) {
        self.credentials.remove(connection_id);
        if self
            .browse
            .as_ref()
            .is_some_and(|browse| browse.connection_id == connection_id)
        {
            self.browse = None;
        }
    }

    pub(in crate::session) fn cancel_access_reads(
        &mut self,
        owner_tokens: &std::collections::HashSet<Token>,
        tokens: &mut TokenRegistry,
    ) -> Vec<Token> {
        let mut removed_http = Vec::new();
        self.pending.retain(|token, pending| {
            let matches = matches!(
                pending.kind,
                RemoteKind::Read {
                    owner_token,
                    owner: ReadOwner::Access,
                    ..
                } if owner_tokens.contains(&owner_token)
            );
            if matches {
                tokens.remove(*token);
                if pending.http {
                    removed_http.push(*token);
                }
            }
            !matches
        });
        self.refreshes.retain(|_, refresh| {
            refresh.waiting.retain(|pending| {
                !matches!(
                    pending.kind,
                    RemoteKind::Read {
                        owner_token,
                        owner: ReadOwner::Access,
                        ..
                    } if owner_tokens.contains(&owner_token)
                )
            });
            if !refresh.waiting.is_empty() {
                return true;
            }
            if matches!(refresh.phase, RefreshPhase::Request) {
                removed_http.push(refresh.token);
            }
            if matches!(refresh.phase, RefreshPhase::Persist { claimed: true, .. }) {
                refresh.cancelled = true;
                true
            } else {
                tokens.remove(refresh.token);
                false
            }
        });
        removed_http
    }

    pub(in crate::session) fn connection_is_active(&self, connection_id: &str) -> bool {
        self.pending
            .values()
            .any(|pending| pending.connection.connection_id == connection_id)
            || self.refreshes.contains_key(connection_id)
            || self.creation_connection.as_deref() == Some(connection_id)
    }

    pub(in crate::session) fn owns(&self, outcome: &Outcome) -> bool {
        match outcome {
            Outcome::KeychainRead { token, .. } => {
                self.pending.get(token).is_some_and(|pending| !pending.http)
            }
            Outcome::KeychainStored { token, .. } => self.refreshes.values().any(|refresh| {
                refresh.token == *token && matches!(refresh.phase, RefreshPhase::Persist { .. })
            }),
            _ => false,
        }
    }

    pub(in crate::session) fn owns_http(&self, token: Token) -> bool {
        self.pending.get(&token).is_some_and(|pending| pending.http)
            || self.refreshes.values().any(|refresh| {
                refresh.token == token && matches!(refresh.phase, RefreshPhase::Request)
            })
    }

    pub(in crate::session) fn claim_refresh(&mut self, token: Token, epoch: u64) -> Option<bool> {
        let refresh = self
            .refreshes
            .values_mut()
            .find(|refresh| refresh.token == token)?;
        Some(match &mut refresh.phase {
            RefreshPhase::Persist { claimed, .. }
                if refresh.epoch == epoch && !refresh.cancelled && !*claimed =>
            {
                *claimed = true;
                true
            }
            _ => false,
        })
    }
}

pub(in crate::session) fn protocol_error(error: WebDavError) -> RemoteError {
    match error {
        WebDavError::InvalidPath => RemoteError::InvalidPath,
        WebDavError::InvalidConnection => RemoteError::InvalidConnection,
        WebDavError::InvalidResponse => RemoteError::InvalidResponse,
        WebDavError::TooLarge => RemoteError::TooLarge,
        WebDavError::AuthExpired => RemoteError::AuthExpired,
        WebDavError::NotFound => RemoteError::NotFound,
        WebDavError::NetworkUnavailable | WebDavError::OutcomeUncertain => {
            RemoteError::NetworkUnavailable
        }
        WebDavError::Conflict | WebDavError::Unsupported => RemoteError::Unsupported,
    }
}

pub(super) fn webdav_write_error(error: WebDavError) -> RemoteWriteError {
    match error {
        WebDavError::Conflict => RemoteWriteError::Conflict,
        WebDavError::OutcomeUncertain => RemoteWriteError::OutcomeUncertain,
        error => RemoteWriteError::Failed(protocol_error(error)),
    }
}

pub(in crate::session) fn transport_error(error: HttpError) -> RemoteError {
    match error {
        HttpError::InvalidUrl => RemoteError::InvalidUrl,
        HttpError::PlaintextDisallowed => RemoteError::InsecureTransport,
        HttpError::Tls => RemoteError::TlsFailed,
        HttpError::TooLarge => RemoteError::TooLarge,
        HttpError::Network
        | HttpError::Timeout
        | HttpError::TooManyRedirects
        | HttpError::OutcomeUncertain => RemoteError::NetworkUnavailable,
        HttpError::Unsupported => RemoteError::Unsupported,
    }
}

pub(in crate::session) fn open_error(error: RemoteError) -> OpenError {
    match error {
        RemoteError::NotFound => OpenError::NotFound,
        RemoteError::AuthExpired => OpenError::PermissionDenied,
        RemoteError::TooLarge => OpenError::Read(ReadError::TooLarge),
        RemoteError::Unsupported => OpenError::Unsupported,
        _ => OpenError::Io,
    }
}

pub(in crate::session) fn file_error(error: RemoteError) -> FileError {
    match error {
        RemoteError::NotFound => FileError::NotFound,
        RemoteError::AuthExpired => FileError::PermissionDenied,
        RemoteError::TooLarge => FileError::TooLarge,
        RemoteError::Unsupported => FileError::Unsupported,
        _ => FileError::Io,
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteSubmitError {
    Remote(RemoteError),
    AccessIssue {
        issue: AccessIssue,
        unavailable_reason: Option<crate::UnavailableReason>,
    },
    DropboxDisabled,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteSubmitKind {
    AddWebDav,
    ReauthorizeWebDav {
        connection_id: String,
        from_browser: bool,
        browse_folder: String,
        modal_reauthorize: bool,
    },
    ConnectDropbox,
    ReauthorizeDropbox {
        connection_id: String,
        from_browser: bool,
        browse_folder: String,
    },
    BrowseFolder {
        connection_id: String,
        folder_path: String,
    },
    OpenVault,
    RecoverAccess {
        action: AccessActionKind,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteSubmitNavigation {
    Unchanged,
    Connections,
    Browser {
        connection_id: String,
        browse_folder: String,
    },
    Close,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RemoteSubmitOutcome {
    pub navigation: RemoteSubmitNavigation,
    pub error: Option<RemoteSubmitError>,
    pub clear_credentials: bool,
    pub connections_changed: bool,
    pub needs_access_refresh: bool,
    pub cancelled: bool,
}

/// Maps a persisted vault unavailability reason to the controller's remote error domain.
pub fn remote_error_for_unavailable(reason: crate::UnavailableReason) -> RemoteError {
    match reason {
        crate::UnavailableReason::AuthExpired => RemoteError::AuthExpired,
        crate::UnavailableReason::NetworkUnavailable => RemoteError::NetworkUnavailable,
        crate::UnavailableReason::NotFound => RemoteError::NotFound,
        crate::UnavailableReason::PermissionDenied | crate::UnavailableReason::Unreadable => {
            RemoteError::InvalidResponse
        }
    }
}

pub(super) fn receipt_token(receipt: &Receipt) -> Option<Token> {
    match receipt {
        Receipt::KeychainRead { token, .. }
        | Receipt::HttpResponse { token, .. }
        | Receipt::KeychainStored { token, .. } => Some(*token),
        _ => None,
    }
}
