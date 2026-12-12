use super::{close::*, session_views::*};
use keelune_core::{
    ClipboardClearResult, ClipboardField, ClipboardSource, CloseScope, CreateDestination,
    CreateValidationError, CreatedFile, CreatedKeyFileState, Event, FileError, FileIdentity,
    FileRead, FileSelection, ImageReadError, KeychainError, LockReason, OpenError,
    QuickUnlockError, ReadError, Reply, SaveGrant, SystemErrorDetail, SystemErrorDomain,
    SystemEvent, WebAuthError, Zeroizing, close,
};

impl From<ImageReadErrorView> for ImageReadError {
    fn from(value: ImageReadErrorView) -> Self {
        match value {
            ImageReadErrorView::Empty => Self::Empty,
            ImageReadErrorView::TooLarge => Self::TooLarge,
            ImageReadErrorView::PermissionDenied => Self::PermissionDenied,
            ImageReadErrorView::Cancelled => Self::Cancelled,
            ImageReadErrorView::Unavailable => Self::Unavailable,
            ImageReadErrorView::Unsupported => Self::Unsupported,
            ImageReadErrorView::Failed => Self::Failed,
        }
    }
}

impl From<WebAuthErrorView> for WebAuthError {
    fn from(value: WebAuthErrorView) -> Self {
        match value {
            WebAuthErrorView::Cancelled => Self::Cancelled,
            WebAuthErrorView::Unsupported => Self::Unsupported,
            WebAuthErrorView::Failed => Self::Failed,
        }
    }
}

impl From<KeychainErrorView> for KeychainError {
    fn from(e: KeychainErrorView) -> Self {
        match e {
            KeychainErrorView::Cancelled => Self::Cancelled,
            KeychainErrorView::NotFound => Self::NotFound,
            KeychainErrorView::Unavailable => Self::Unavailable,
            KeychainErrorView::Failed => Self::Failed,
        }
    }
}

impl From<QuickUnlockError> for QuickUnlockErrorView {
    fn from(e: QuickUnlockError) -> Self {
        match e {
            QuickUnlockError::Keychain(KeychainError::Cancelled) => Self::Cancelled,
            QuickUnlockError::Keychain(KeychainError::NotFound | KeychainError::Unavailable) => {
                Self::Unavailable
            }
            QuickUnlockError::Keychain(KeychainError::Failed) => Self::Failed,
            QuickUnlockError::NotAvailable => Self::NotAvailable,
            QuickUnlockError::Invalidated => Self::Invalidated,
            QuickUnlockError::Busy => Self::Busy,
        }
    }
}

impl From<CloseScopeView> for CloseScope {
    fn from(value: CloseScopeView) -> Self {
        match value {
            CloseScopeView::Window => Self::Window,
            CloseScopeView::Process => Self::Process,
            CloseScopeView::SecondaryWindow => Self::SecondaryWindow,
        }
    }
}

impl From<CloseScope> for CloseScopeView {
    fn from(value: CloseScope) -> Self {
        match value {
            CloseScope::Window => Self::Window,
            CloseScope::Process => Self::Process,
            CloseScope::SecondaryWindow => Self::SecondaryWindow,
        }
    }
}

impl From<CloseDecisionView> for close::Decision {
    fn from(value: CloseDecisionView) -> Self {
        match value {
            CloseDecisionView::ContinueEditing => Self::Continue,
            CloseDecisionView::Discard => Self::Discard,
            CloseDecisionView::Save => Self::Save,
        }
    }
}

impl From<close::CloseReply> for CloseReplyView {
    fn from(value: close::CloseReply) -> Self {
        match value {
            close::CloseReply::Allow(reply) => Self::Allow {
                reply: reply.into(),
            },
            close::CloseReply::Cancel => Self::Cancel,
            close::CloseReply::Confirm { can_save } => Self::Confirm { can_save },
            close::CloseReply::StartSave(reply) => Self::StartSave {
                reply: reply.into(),
            },
            close::CloseReply::WaitForSave => Self::WaitForSave,
        }
    }
}

impl From<OpenError> for OpenErrorView {
    fn from(e: OpenError) -> Self {
        match e {
            OpenError::Read(r) => match r {
                ReadError::TooLarge => Self::TooLarge,
                ReadError::PasswordTooLong => Self::PasswordTooLong,
                ReadError::NotKdbx => Self::NotKdbx,
                ReadError::UnsupportedVersion => Self::UnsupportedVersion,
                ReadError::ResourceLimit => Self::ResourceLimit,
                ReadError::WrongPassword => Self::WrongPassword,
                ReadError::Corrupted => Self::Corrupted,
                ReadError::InvalidKeyFile => Self::InvalidKeyFile,
            },
            OpenError::NotFound => Self::NotFound,
            OpenError::PermissionDenied => Self::PermissionDenied,
            OpenError::Io => Self::Io,
            OpenError::StaleSession => Self::StaleSession,
            OpenError::Busy => Self::Busy,
            OpenError::NoSuchItem => Self::NoSuchItem,
            OpenError::EmptyPassword => Self::EmptyPassword,
            OpenError::InvalidWebsite => Self::InvalidWebsite,
            OpenError::AlreadyExists => Self::AlreadyExists,
            OpenError::Unsupported => Self::Unsupported,
            OpenError::TooLarge => Self::TooLarge,
            OpenError::OutcomeUncertain => Self::OutcomeUncertain,
        }
    }
}

impl From<CreateValidationError> for CreateValidationErrorView {
    fn from(value: CreateValidationError) -> Self {
        match value {
            CreateValidationError::EmptyName => Self::EmptyName,
            CreateValidationError::EmptyPassword => Self::EmptyPassword,
            CreateValidationError::PasswordTooLong => Self::PasswordTooLong,
            CreateValidationError::PasswordConfirmationMismatch => {
                Self::PasswordConfirmationMismatch
            }
        }
    }
}

impl From<LockReason> for LockReasonView {
    fn from(r: LockReason) -> Self {
        use LockReason as R;
        match r {
            R::Manual => Self::Manual,
            R::Idle => Self::Idle,
            R::ScreenLocked => Self::ScreenLocked,
            R::Sleep => Self::Sleep,
            R::Switched => Self::Switched,
        }
    }
}

impl From<FileErrorView> for FileError {
    fn from(value: FileErrorView) -> Self {
        match value {
            FileErrorView::InvalidReference => Self::InvalidReference,
            FileErrorView::NotFound => Self::NotFound,
            FileErrorView::PermissionDenied => Self::PermissionDenied,
            FileErrorView::TooLarge => Self::TooLarge,
            FileErrorView::AlreadyExists => Self::AlreadyExists,
            FileErrorView::OutcomeUncertain => Self::OutcomeUncertain,
            FileErrorView::Unsupported => Self::Unsupported,
            FileErrorView::Io => Self::Io,
            FileErrorView::Unexpected => Self::Unexpected,
        }
    }
}

impl From<FileError> for FileErrorView {
    fn from(value: FileError) -> Self {
        match value {
            FileError::InvalidReference => Self::InvalidReference,
            FileError::NotFound => Self::NotFound,
            FileError::PermissionDenied => Self::PermissionDenied,
            FileError::TooLarge => Self::TooLarge,
            FileError::AlreadyExists => Self::AlreadyExists,
            FileError::OutcomeUncertain => Self::OutcomeUncertain,
            FileError::Unsupported => Self::Unsupported,
            FileError::Io => Self::Io,
            FileError::Unexpected => Self::Unexpected,
        }
    }
}

impl From<FileIdentityView> for FileIdentity {
    fn from(value: FileIdentityView) -> Self {
        let FileIdentityView { scope, value } = value;
        Self { scope, value }
    }
}

impl From<FileSelectionView> for FileSelection {
    fn from(value: FileSelectionView) -> Self {
        let FileSelectionView {
            reference,
            display_name,
            directory,
            writable,
        } = value;
        Self {
            reference,
            display_name,
            directory,
            writable,
        }
    }
}

impl From<SaveGrantView> for SaveGrant {
    fn from(value: SaveGrantView) -> Self {
        let SaveGrantView {
            token,
            display_name,
            directory,
            destination_identity,
        } = value;
        Self {
            token,
            display_name,
            directory,
            destination_identity: destination_identity.map(Into::into),
        }
    }
}

impl From<CreatedFileView> for CreatedFile {
    fn from(value: CreatedFileView) -> Self {
        let CreatedFileView {
            reference,
            display_name,
            directory,
            identity,
        } = value;
        Self {
            reference,
            display_name,
            directory,
            identity: identity.map(Into::into),
        }
    }
}

impl From<FileReadView> for FileRead {
    fn from(value: FileReadView) -> Self {
        let FileReadView {
            bytes,
            identity,
            writable,
        } = value;
        Self {
            bytes: Zeroizing::new(bytes),
            identity: identity.map(Into::into),
            writable,
        }
    }
}

impl From<SystemErrorDomainView> for SystemErrorDomain {
    fn from(value: SystemErrorDomainView) -> Self {
        match value {
            SystemErrorDomainView::Cocoa => Self::Cocoa,
            SystemErrorDomainView::Posix => Self::Posix,
            SystemErrorDomainView::LocalAuthentication => Self::LocalAuthentication,
            SystemErrorDomainView::OsStatus => Self::OsStatus,
            SystemErrorDomainView::AndroidBiometric => Self::AndroidBiometric,
            SystemErrorDomainView::AndroidKeystore => Self::AndroidKeystore,
            SystemErrorDomainView::Http => Self::Http,
            SystemErrorDomainView::Tls => Self::Tls,
            SystemErrorDomainView::Win32 => Self::Win32,
            SystemErrorDomainView::HResult => Self::HResult,
        }
    }
}

impl From<SystemErrorView> for SystemErrorDetail {
    fn from(value: SystemErrorView) -> Self {
        Self::new(value.domain.into(), value.code)
    }
}

impl From<ClipboardClearResultView> for ClipboardClearResult {
    fn from(result: ClipboardClearResultView) -> Self {
        match result {
            ClipboardClearResultView::Cleared => Self::Cleared,
            ClipboardClearResultView::OwnerChanged => Self::OwnerChanged,
            ClipboardClearResultView::Failed => Self::Failed,
        }
    }
}

impl From<CreatedKeyFileState> for CreatedKeyFileStateView {
    fn from(value: CreatedKeyFileState) -> Self {
        match value {
            CreatedKeyFileState::Saved { display_name } => Self::Saved { display_name },
            CreatedKeyFileState::Uncertain { display_name } => Self::Uncertain { display_name },
        }
    }
}

impl From<ClipboardSource> for ClipboardSourceView {
    fn from(source: ClipboardSource) -> Self {
        match source {
            ClipboardSource::Entry => Self::Entry,
            ClipboardSource::History => Self::History,
            ClipboardSource::Generator => Self::Generator,
        }
    }
}

impl From<ClipboardField> for ClipboardFieldView {
    fn from(field: ClipboardField) -> Self {
        match field {
            ClipboardField::Username => Self::Username,
            ClipboardField::Password => Self::Password,
            ClipboardField::Url => Self::Url,
            ClipboardField::Notes => Self::Notes,
            ClipboardField::Totp => Self::Totp,
            ClipboardField::GeneratedPassword => Self::GeneratedPassword,
            ClipboardField::Custom(name) => Self::Custom(name),
        }
    }
}

impl From<CreateDestinationView> for CreateDestination {
    fn from(value: CreateDestinationView) -> Self {
        match value {
            CreateDestinationView::Local => Self::Local,
            CreateDestinationView::Remote {
                connection_id,
                folder_path,
            } => Self::Remote {
                connection_id,
                folder_path,
            },
        }
    }
}

impl From<SystemEventView> for SystemEvent {
    fn from(event: SystemEventView) -> Self {
        match event {
            SystemEventView::ScreenLocked => Self::ScreenLocked,
            SystemEventView::WillSleep => Self::WillSleep,
            SystemEventView::DidWake => Self::DidWake,
            SystemEventView::AppActivated => Self::AppActivated,
            SystemEventView::AppDeactivated => Self::AppDeactivated,
        }
    }
}

fn map_reply_event(event: Event) -> Option<EventView> {
    Some(match event {
        Event::AccessChanged | Event::AutofillChanged | Event::WebTotpBindChanged => return None,
        Event::ConnectionsChanged => EventView::ConnectionsChanged,
        Event::ConnectionAdded { id } => EventView::ConnectionAdded { id },
        Event::ConnectionUpdated { id } => EventView::ConnectionUpdated { id },
        Event::ConnectionFailed(error) => EventView::ConnectionFailed {
            error: error.into(),
        },
        Event::RemoteBrowseChanged => EventView::RemoteBrowseChanged,
        Event::RemoteBrowseFailed(error) => EventView::RemoteBrowseFailed {
            error: error.into(),
        },
        Event::RemoteReauthorized { id } => EventView::RemoteReauthorized { id },
        Event::RemoteVaultOpened { id } => EventView::RemoteVaultOpened { id },
        Event::DropboxAuthCancelled => EventView::DropboxAuthCancelled,
        Event::TotpSetup(status) => EventView::TotpSetup {
            status: status.into(),
        },
        Event::Unlocked => EventView::Unlocked,
        Event::Locked(reason) => EventView::Locked {
            reason: reason.into(),
        },
        Event::ClipboardCleared => EventView::ClipboardCleared,
        Event::ClipboardCopied(info) => EventView::ClipboardCopied {
            source: info.source.into(),
            field: info.field.into(),
            clear_after_ms: info.clear_after_ms,
        },
        Event::ClipboardCopyFailed => EventView::ClipboardCopyFailed,
        Event::WebsiteOpenFailed => EventView::WebsiteOpenFailed,
        Event::AttachmentExported => EventView::AttachmentExported,
        Event::AttachmentExportFailed(error) => EventView::AttachmentExportFailed {
            error: error.into(),
        },
        Event::ImportChanged => EventView::ImportChanged,
        Event::ImportFailed(error) => EventView::ImportFailed {
            error: error.into(),
        },
        Event::VaultExported(format) => EventView::VaultExported {
            format: format.into(),
        },
        Event::VaultExportFailed(error) => EventView::VaultExportFailed {
            error: error.into(),
        },
        Event::AttachmentPicker(status) => EventView::AttachmentPicker {
            status: status.into(),
        },
        Event::Save(event) => EventView::Save {
            event: event.into(),
        },
        Event::CloseSaveSettled { request_id } => EventView::CloseSaveSettled { request_id },
        Event::RecentSaveFailed => EventView::RecentSaveFailed,
        Event::Created => EventView::Created,
        Event::CreateFailed { error, key_file } => EventView::CreateFailed {
            error: error.into(),
            key_file: key_file.map(Into::into),
        },
        Event::QuickUnlockEnabled => EventView::QuickUnlockEnabled,
        Event::QuickUnlockEnableFailed(error) => EventView::QuickUnlockEnableFailed {
            error: error.into(),
        },
        Event::QuickUnlockDisabled => EventView::QuickUnlockDisabled,
        Event::QuickUnlockFailed(error) => EventView::QuickUnlockFailed {
            error: error.into(),
        },
    })
}

impl From<Reply> for ReplyView {
    fn from(reply: Reply) -> Self {
        Self {
            changed: reply.changed(),
            effects: reply
                .effects
                .into_iter()
                .map(Into::into)
                .chain(
                    reply
                        .http_tasks
                        .into_iter()
                        .map(|task| EffectView::RunHttpTask {
                            token: task.token,
                            mutating: task.mutating,
                        }),
                )
                .collect(),
            events: reply
                .events
                .into_iter()
                .filter_map(map_reply_event)
                .collect(),
        }
    }
}
