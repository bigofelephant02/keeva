use super::session_views::{
    ClipboardClearResultView, FileErrorView, ImageReadErrorView, OutcomeInput, SystemErrorView,
};
use keelune_core::{
    FileError, FileRead, ImageReadError, KeychainError, Outcome, WebAuthError, Zeroizing,
};

impl From<OutcomeInput> for Outcome {
    fn from(value: OutcomeInput) -> Self {
        match value {
            OutcomeInput::OpenFilePicked { .. }
            | OutcomeInput::SaveFilePicked { .. }
            | OutcomeInput::ReferenceCreated { .. }
            | OutcomeInput::FileRead { .. }
            | OutcomeInput::FileReplaced { .. }
            | OutcomeInput::NewFileWritten { .. } => file_outcome(value),
            OutcomeInput::LocalIpcListening { .. }
            | OutcomeInput::LocalIpcStopped { .. }
            | OutcomeInput::LocalIpcSent { .. }
            | OutcomeInput::LocalIpcClosed { .. } => ipc_outcome(value),
            OutcomeInput::KeychainStored { .. }
            | OutcomeInput::KeychainRead { .. }
            | OutcomeInput::KeychainDeleted { .. }
            | OutcomeInput::KeychainListed { .. }
            | OutcomeInput::BiometricCapability { .. }
            | OutcomeInput::ClipboardWritten { .. }
            | OutcomeInput::ClipboardCleared { .. } => security_outcome(value),
            OutcomeInput::ClipboardImageRead { .. }
            | OutcomeInput::ScreenImageCaptured { .. }
            | OutcomeInput::PhotoImagePicked { .. }
            | OutcomeInput::CameraImageCaptured { .. } => media_outcome(value),
            OutcomeInput::UrlOpened { .. }
            | OutcomeInput::WebAuthOpened { .. }
            | OutcomeInput::Woke => system_outcome(value),
        }
    }
}

fn image_receipt(
    bytes: Option<Vec<u8>>,
    error: Option<ImageReadErrorView>,
    system_error: Option<SystemErrorView>,
    outcome: impl FnOnce(Result<Zeroizing<Vec<u8>>, ImageReadError>) -> Outcome,
) -> Outcome {
    let bytes = bytes.map(Zeroizing::new);
    let result = error.map_or_else(
        || bytes.ok_or(ImageReadError::Failed),
        |error| Err(error.into()),
    );
    let detail = result.as_ref().err().and(system_error).map(Into::into);
    outcome(result).with_system_error(detail)
}

fn file_receipt<T>(
    value: Result<T, FileError>,
    error: Option<FileErrorView>,
    system_error: Option<SystemErrorView>,
    outcome: impl FnOnce(Result<T, FileError>) -> Outcome,
) -> Outcome {
    let result = error.map_or(value, |error| Err(error.into()));
    let detail = result.as_ref().err().and(system_error).map(Into::into);
    outcome(result).with_system_error(detail)
}

fn required_file_receipt<T>(
    value: Option<T>,
    error: Option<FileErrorView>,
    system_error: Option<SystemErrorView>,
    outcome: impl FnOnce(Result<T, FileError>) -> Outcome,
) -> Outcome {
    file_receipt(
        value.ok_or(FileError::Unexpected),
        error,
        system_error,
        outcome,
    )
}

fn file_outcome(value: OutcomeInput) -> Outcome {
    match value {
        OutcomeInput::OpenFilePicked {
            token,
            file,
            error,
            system_error,
        } => file_receipt(Ok(file.map(Into::into)), error, system_error, |result| {
            Outcome::OpenFilePicked { token, result }
        }),
        OutcomeInput::SaveFilePicked {
            token,
            grant,
            error,
            system_error,
        } => file_receipt(Ok(grant.map(Into::into)), error, system_error, |result| {
            Outcome::SaveFilePicked { token, result }
        }),
        OutcomeInput::ReferenceCreated {
            token,
            file,
            error,
            system_error,
        } => required_file_receipt(file.map(Into::into), error, system_error, |result| {
            Outcome::ReferenceCreated { token, result }
        }),
        OutcomeInput::FileRead {
            token,
            read,
            error,
            system_error,
        } => required_file_receipt(read.map(FileRead::from), error, system_error, |result| {
            Outcome::FileRead { token, result }
        }),
        OutcomeInput::FileReplaced {
            token,
            identity,
            error,
            system_error,
        } => file_receipt(
            Ok(identity.map(Into::into)),
            error,
            system_error,
            |result| Outcome::FileReplaced { token, result },
        ),
        OutcomeInput::NewFileWritten {
            token,
            created,
            error,
            system_error,
        } => required_file_receipt(created.map(Into::into), error, system_error, |result| {
            Outcome::NewFileWritten { token, result }
        }),
        _ => unreachable!("non-file outcome routed to file_outcome"),
    }
}

fn ipc_outcome(value: OutcomeInput) -> Outcome {
    match value {
        OutcomeInput::LocalIpcListening {
            token,
            error,
            system_error,
        } => file_receipt(Ok(()), error, system_error, |result| {
            Outcome::LocalIpcListening { token, result }
        }),
        OutcomeInput::LocalIpcStopped {
            token,
            error,
            system_error,
        } => file_receipt(Ok(()), error, system_error, |result| {
            Outcome::LocalIpcStopped { token, result }
        }),
        OutcomeInput::LocalIpcSent {
            token,
            error,
            system_error,
        } => file_receipt(Ok(()), error, system_error, |result| {
            Outcome::LocalIpcSent { token, result }
        }),
        OutcomeInput::LocalIpcClosed {
            token,
            error,
            system_error,
        } => file_receipt(Ok(()), error, system_error, |result| {
            Outcome::LocalIpcClosed { token, result }
        }),
        _ => unreachable!("non-ipc outcome routed to ipc_outcome"),
    }
}

fn security_outcome(value: OutcomeInput) -> Outcome {
    match value {
        OutcomeInput::KeychainStored {
            token,
            error,
            system_error,
        } => Outcome::KeychainStored {
            token,
            result: error.map_or_else(|| Ok(()), |error| Err(error.into())),
        }
        .with_system_error(error.and(system_error).map(Into::into)),
        OutcomeInput::KeychainRead {
            token,
            bytes,
            error,
            system_error,
        } => {
            let result = error.map_or_else(
                || bytes.map(Zeroizing::new).ok_or(KeychainError::Failed),
                |error| Err(error.into()),
            );
            let detail = result.as_ref().err().and(system_error).map(Into::into);
            Outcome::KeychainRead { token, result }.with_system_error(detail)
        }
        OutcomeInput::KeychainDeleted {
            token,
            error,
            system_error,
        } => Outcome::KeychainDeleted {
            token,
            result: error.map_or_else(|| Ok(()), |error| Err(error.into())),
        }
        .with_system_error(error.and(system_error).map(Into::into)),
        OutcomeInput::KeychainListed {
            token,
            accounts,
            error,
            system_error,
        } => {
            let result = error.map_or_else(
                || accounts.ok_or(KeychainError::Failed),
                |error| Err(error.into()),
            );
            let detail = result.as_ref().err().and(system_error).map(Into::into);
            Outcome::KeychainListed { token, result }.with_system_error(detail)
        }
        OutcomeInput::BiometricCapability { token, method } => Outcome::BiometricCapability {
            token,
            method: method.map(Into::into),
        },
        OutcomeInput::ClipboardWritten {
            token,
            clipboard_token,
        } => Outcome::ClipboardWritten {
            token,
            clipboard_token,
        },
        OutcomeInput::ClipboardCleared {
            token,
            result,
            system_error,
        } => {
            let failed = result == ClipboardClearResultView::Failed;
            Outcome::ClipboardCleared {
                token,
                result: result.into(),
            }
            .with_system_error(failed.then_some(system_error).flatten().map(Into::into))
        }
        _ => unreachable!("non-security outcome routed to security_outcome"),
    }
}

fn media_outcome(value: OutcomeInput) -> Outcome {
    match value {
        OutcomeInput::ClipboardImageRead {
            token,
            bytes,
            error,
            system_error,
        } => image_receipt(bytes, error, system_error, |result| {
            Outcome::ClipboardImageRead { token, result }
        }),
        OutcomeInput::ScreenImageCaptured {
            token,
            bytes,
            error,
            system_error,
        } => image_receipt(bytes, error, system_error, |result| {
            Outcome::ScreenImageCaptured { token, result }
        }),
        OutcomeInput::PhotoImagePicked {
            token,
            bytes,
            error,
            system_error,
        } => image_receipt(bytes, error, system_error, |result| {
            Outcome::PhotoImagePicked { token, result }
        }),
        OutcomeInput::CameraImageCaptured {
            token,
            bytes,
            error,
            system_error,
        } => image_receipt(bytes, error, system_error, |result| {
            Outcome::CameraImageCaptured { token, result }
        }),
        _ => unreachable!("non-media outcome routed to media_outcome"),
    }
}

fn system_outcome(value: OutcomeInput) -> Outcome {
    match value {
        OutcomeInput::UrlOpened { token, opened } => Outcome::UrlOpened { token, opened },
        OutcomeInput::WebAuthOpened {
            token,
            callback_url,
            error,
            system_error,
        } => {
            let callback_url = callback_url.map(Zeroizing::new);
            let result = error.map_or_else(
                || callback_url.ok_or(WebAuthError::Failed),
                |error| Err(error.into()),
            );
            let detail = result.as_ref().err().and(system_error).map(Into::into);
            Outcome::WebAuthOpened { token, result }.with_system_error(detail)
        }
        OutcomeInput::Woke => Outcome::Woke,
        _ => unreachable!("non-system outcome routed to system_outcome"),
    }
}
