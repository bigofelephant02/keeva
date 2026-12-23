//! 会话接口：解锁、锁定、用户活动、创建库。
//! 副作用执行、HTTP、定时器与 LocalIPC 全部由 `HostRuntime` 接管。

use std::sync::OnceLock;

use keeva_core::{Core, Zeroizing};

pub use super::close::*;
pub use super::session_views::*;
use super::ui::{CommandResultView, dispatch_reply, dispatch_reply_wait};
use crate::runtime::shared_core;

pub(crate) fn core() -> &'static Core {
    static CORE_REF: OnceLock<std::sync::Arc<Core>> = OnceLock::new();
    CORE_REF.get_or_init(shared_core).as_ref()
}

/// Runs on the default bridge worker, as local creation does.
/// Validate vault creation inputs in Core before starting KDBX encoding or pickers.
pub fn create_vault_validated(
    name: String,
    master: String,
    confirmation: String,
    generate_key_file: bool,
    destination: CreateDestinationView,
) -> Result<CommandResultView, CreateValidationErrorView> {
    let master = Zeroizing::new(master);
    let confirmation = Zeroizing::new(confirmation);
    core()
        .create_vault_validated(
            &name,
            &master,
            &confirmation,
            generate_key_file,
            destination.into(),
        )
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn lock() -> CommandResultView {
    dispatch_reply(core().lock())
}

#[flutter_rust_bridge::frb(sync)]
pub fn report_activity(now_ms: u64) -> CommandResultView {
    dispatch_reply(core().activity(now_ms))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::remote::RemoteErrorView;
    use crate::api::session_conversions::map_reply_event;
    use keeva_core::{
        CloseScope, CreateValidationError, Event, FileError,
        close::{CloseReply, Decision},
    };

    #[test]
    fn create_destination_maps_local_and_remote_without_changing_metadata() {
        let local: keeva_core::CreateDestination = CreateDestinationView::Local.into();
        assert!(local == keeva_core::CreateDestination::Local);
        let remote: keeva_core::CreateDestination = CreateDestinationView::Remote {
            connection_id: "synthetic-connection".into(),
            folder_path: "/Synthetic Folder/".into(),
        }
        .into();
        assert!(
            remote
                == keeva_core::CreateDestination::Remote {
                    connection_id: "synthetic-connection".into(),
                    folder_path: "/Synthetic Folder/".into(),
                }
        );
    }

    #[test]
    fn create_validation_errors_and_validated_command_delegate_to_core() {
        for (core_error, expected) in [
            (
                CreateValidationError::EmptyName,
                CreateValidationErrorView::EmptyName,
            ),
            (
                CreateValidationError::EmptyPassword,
                CreateValidationErrorView::EmptyPassword,
            ),
            (
                CreateValidationError::PasswordTooLong,
                CreateValidationErrorView::PasswordTooLong,
            ),
            (
                CreateValidationError::PasswordConfirmationMismatch,
                CreateValidationErrorView::PasswordConfirmationMismatch,
            ),
        ] {
            assert_eq!(CreateValidationErrorView::from(core_error), expected);
        }
        assert!(matches!(
            create_vault_validated(
                "   ".into(),
                "synthetic-pw".into(),
                "synthetic-pw".into(),
                false,
                CreateDestinationView::Local,
            ),
            Err(CreateValidationErrorView::EmptyName)
        ));
    }

    #[test]
    fn close_scope_and_decision_map_without_business_rules() {
        assert_eq!(CloseScope::from(CloseScopeView::Window), CloseScope::Window);
        assert_eq!(
            CloseScope::from(CloseScopeView::Process),
            CloseScope::Process
        );
        assert_eq!(
            CloseScope::from(CloseScopeView::SecondaryWindow),
            CloseScope::SecondaryWindow
        );
        assert!(Decision::from(CloseDecisionView::ContinueEditing) == Decision::Continue);
        assert!(Decision::from(CloseDecisionView::Discard) == Decision::Discard);
        assert!(Decision::from(CloseDecisionView::Save) == Decision::Save);
        assert!(matches!(
            CloseReplyView::from(CloseReply::Confirm { can_save: true }),
            CloseReplyView::Confirm { can_save: true }
        ));
    }

    #[test]
    fn remote_events_and_file_error_unexpected_map_without_loss() {
        let mapped: Vec<_> = [
            Event::ConnectionsChanged,
            Event::ConnectionFailed(keeva_core::RemoteError::DropboxNotConfigured),
            Event::DropboxAuthCancelled,
            Event::CloseSaveSettled {
                request_id: "close-req-1".into(),
            },
        ]
        .into_iter()
        .filter_map(map_reply_event)
        .collect();
        assert!(matches!(
            mapped.as_slice(),
            [
                EventView::ConnectionsChanged,
                EventView::ConnectionFailed {
                    error: RemoteErrorView::DropboxNotConfigured
                },
                EventView::DropboxAuthCancelled,
                EventView::CloseSaveSettled { request_id },
            ] if request_id == "close-req-1"
        ));
        assert_eq!(
            FileError::from(FileErrorView::Unexpected),
            FileError::Unexpected
        );
        assert_eq!(
            FileErrorView::from(FileError::Unexpected),
            FileErrorView::Unexpected
        );
    }
}
