use crate::{
    BiometricMethod, ClipboardClearResult, CreatedFile, Effect, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, Outcome, SaveGrant, StatusItem,
    SystemErrorDetail, WebAuthError,
};
use std::collections::VecDeque;
use zeroize::Zeroizing;

/// Atomic OS operations. Implementations report facts without business rules.
pub trait Platform {
    fn pick_open_file(&mut self, extensions: &[String])
    -> Result<Option<FileSelection>, FileError>;
    fn pick_save_file(
        &mut self,
        suggested_name: &str,
        extensions: &[String],
    ) -> Result<Option<SaveGrant>, FileError>;
    fn local_ipc_listen(&mut self, endpoint: &str) -> Result<(), FileError>;
    fn local_ipc_stop(&mut self, endpoint: &str) -> Result<(), FileError>;
    fn local_ipc_send(&mut self, connection_id: &str, bytes: &[u8]) -> Result<(), FileError>;
    fn local_ipc_close(&mut self, connection_id: &str) -> Result<(), FileError>;
    fn application_support_directory(&mut self) -> Result<String, FileError>;
    fn create_reference(&mut self, handle: &str) -> Result<FileSelection, FileError>;
    fn release_reference(&mut self, reference: &str);
    fn discard_handle(&mut self, handle: &str);
    fn read_file(&mut self, reference: &str, max_bytes: u64) -> Result<FileRead, FileError>;
    fn atomic_replace(
        &mut self,
        reference: &str,
        bytes: &[u8],
    ) -> Result<Option<FileIdentity>, FileError>;
    fn write_new_file(&mut self, grant: &str, bytes: &[u8]) -> Result<CreatedFile, FileError>;
    fn discard_save_grant(&mut self, grant: &str);
    fn keychain_put(
        &mut self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
    ) -> Result<(), KeychainError>;
    fn keychain_get(
        &mut self,
        account: &str,
        interactive: bool,
    ) -> Result<Zeroizing<Vec<u8>>, KeychainError>;
    fn keychain_delete(&mut self, account: &str) -> Result<(), KeychainError>;
    fn keychain_list(&mut self) -> Result<Vec<String>, KeychainError>;
    fn biometric_capability(&mut self) -> Option<BiometricMethod>;
    fn clipboard_write(&mut self, text: &str, concealed: bool) -> Option<String>;
    fn clipboard_clear_if_token(&mut self, clipboard_token: &str) -> ClipboardClearResult;
    /// Reads one clipboard image as PNG within the supplied size bounds.
    fn clipboard_read_image(
        &mut self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError>;
    /// Captures one display frame as grayscale PNG within the supplied size bounds.
    fn capture_screen_image(
        &mut self,
        display_id: Option<u32>,
        exclude_self: bool,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError>;
    /// Picks one photo from the system photo library as PNG within the supplied size bounds.
    fn pick_photo_image(
        &mut self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError>;
    /// Captures one camera frame as grayscale PNG within the supplied size bounds.
    fn capture_camera_image(
        &mut self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError>;
    fn set_status_item(&mut self, item: Option<&StatusItem>);
    fn activate_window(&mut self);
    fn hide_window(&mut self);
    fn request_application_termination(&mut self);
    fn open_url(&mut self, url: &str) -> bool;
    fn open_web_auth(
        &mut self,
        auth_url: &str,
        callback_scheme: &str,
    ) -> Result<Zeroizing<String>, WebAuthError>;
    fn reveal_in_file_manager(&mut self, reference: &str);
    /// Returns and clears any whitelisted OS error detail from the most recent failed operation.
    fn take_system_error(&mut self) -> Option<SystemErrorDetail> {
        None
    }
}

enum DispatchResult {
    Receipt(Outcome, bool),
    Immediate(Option<u64>),
}

fn result_dispatch<T, E>(
    result: Result<T, E>,
    build: impl FnOnce(Result<T, E>) -> Outcome,
) -> DispatchResult {
    let failed = result.is_err();
    DispatchResult::Receipt(build(result), failed)
}

fn execute_file_effect(platform: &mut impl Platform, effect: Effect) -> DispatchResult {
    match effect {
        Effect::PickOpenFile { token, extensions } => {
            result_dispatch(platform.pick_open_file(&extensions), |result| {
                Outcome::OpenFilePicked { token, result }
            })
        }
        Effect::PickSaveFile {
            token,
            suggested_name,
            extensions,
        } => result_dispatch(
            platform.pick_save_file(&suggested_name, &extensions),
            |result| Outcome::SaveFilePicked { token, result },
        ),
        Effect::CreateReference { token, handle } => {
            result_dispatch(platform.create_reference(&handle), |result| {
                Outcome::ReferenceCreated { token, result }
            })
        }
        Effect::ReleaseReference { reference } => {
            platform.release_reference(&reference);
            DispatchResult::Immediate(None)
        }
        Effect::DiscardHandle { handle } => {
            platform.discard_handle(&handle);
            DispatchResult::Immediate(None)
        }
        Effect::ReadFile {
            token,
            reference,
            max_bytes,
        } => result_dispatch(platform.read_file(&reference, max_bytes), |result| {
            Outcome::FileRead { token, result }
        }),
        Effect::AtomicReplace {
            token,
            reference,
            bytes,
        } => result_dispatch(platform.atomic_replace(&reference, &bytes), |result| {
            Outcome::FileReplaced { token, result }
        }),
        Effect::WriteNewFile {
            token,
            grant,
            bytes,
        } => result_dispatch(platform.write_new_file(&grant, &bytes), |result| {
            Outcome::NewFileWritten { token, result }
        }),
        Effect::DiscardSaveGrant { grant } => {
            platform.discard_save_grant(&grant);
            DispatchResult::Immediate(None)
        }
        _ => unreachable!("non-file effect routed to file dispatcher"),
    }
}

fn execute_keychain_auth_and_ipc_effect(
    platform: &mut impl Platform,
    effect: Effect,
) -> DispatchResult {
    match effect {
        Effect::LocalIpcListen { token, endpoint } => {
            result_dispatch(platform.local_ipc_listen(&endpoint), |result| {
                Outcome::LocalIpcListening { token, result }
            })
        }
        Effect::LocalIpcStop { token, endpoint } => {
            result_dispatch(platform.local_ipc_stop(&endpoint), |result| {
                Outcome::LocalIpcStopped { token, result }
            })
        }
        Effect::LocalIpcSend {
            token,
            connection_id,
            bytes,
        } => result_dispatch(platform.local_ipc_send(&connection_id, &bytes), |result| {
            Outcome::LocalIpcSent { token, result }
        }),
        Effect::LocalIpcClose {
            token,
            connection_id,
        } => result_dispatch(platform.local_ipc_close(&connection_id), |result| {
            Outcome::LocalIpcClosed { token, result }
        }),
        Effect::KeychainPut {
            token,
            account,
            policy,
            bytes,
        } => result_dispatch(platform.keychain_put(&account, &bytes, policy), |result| {
            Outcome::KeychainStored { token, result }
        }),
        Effect::KeychainGet {
            token,
            account,
            interactive,
        } => result_dispatch(platform.keychain_get(&account, interactive), |result| {
            Outcome::KeychainRead { token, result }
        }),
        Effect::KeychainDelete { token, account } => {
            result_dispatch(platform.keychain_delete(&account), |result| {
                Outcome::KeychainDeleted { token, result }
            })
        }
        Effect::KeychainList { token } => result_dispatch(platform.keychain_list(), |result| {
            Outcome::KeychainListed { token, result }
        }),
        Effect::BiometricCapability { token } => DispatchResult::Receipt(
            Outcome::BiometricCapability {
                token,
                method: platform.biometric_capability(),
            },
            false,
        ),
        _ => unreachable!("non-keychain/auth/ipc effect routed to keychain/auth/ipc dispatcher"),
    }
}

fn execute_clipboard_and_image_effect(
    platform: &mut impl Platform,
    effect: Effect,
) -> DispatchResult {
    match effect {
        Effect::ClipboardWrite {
            token,
            text,
            concealed,
        } => DispatchResult::Receipt(
            Outcome::ClipboardWritten {
                token,
                clipboard_token: platform.clipboard_write(&text, concealed),
            },
            false,
        ),
        Effect::ClipboardClearIfToken {
            token,
            clipboard_token,
        } => {
            let result = platform.clipboard_clear_if_token(&clipboard_token);
            DispatchResult::Receipt(
                Outcome::ClipboardCleared { token, result },
                result == ClipboardClearResult::Failed,
            )
        }
        Effect::ClipboardReadImage {
            token,
            max_edge_px,
            max_bytes,
        } => result_dispatch(
            platform.clipboard_read_image(max_edge_px, max_bytes),
            |result| Outcome::ClipboardImageRead { token, result },
        ),
        Effect::CaptureScreenImage {
            token,
            display_id,
            exclude_self,
            max_edge_px,
            max_bytes,
        } => result_dispatch(
            platform.capture_screen_image(display_id, exclude_self, max_edge_px, max_bytes),
            |result| Outcome::ScreenImageCaptured { token, result },
        ),
        Effect::PickPhotoImage {
            token,
            max_edge_px,
            max_bytes,
        } => result_dispatch(
            platform.pick_photo_image(max_edge_px, max_bytes),
            |result| Outcome::PhotoImagePicked { token, result },
        ),
        Effect::CaptureCameraImage {
            token,
            max_edge_px,
            max_bytes,
        } => result_dispatch(
            platform.capture_camera_image(max_edge_px, max_bytes),
            |result| Outcome::CameraImageCaptured { token, result },
        ),
        _ => unreachable!("non-clipboard/image effect routed to clipboard/image dispatcher"),
    }
}

fn execute_external_and_window_effect(
    platform: &mut impl Platform,
    effect: Effect,
) -> DispatchResult {
    match effect {
        Effect::OpenUrl { token, url } => DispatchResult::Receipt(
            Outcome::UrlOpened {
                token,
                opened: platform.open_url(&url),
            },
            false,
        ),
        Effect::OpenWebAuth {
            token,
            auth_url,
            callback_scheme,
        } => result_dispatch(
            platform.open_web_auth(&auth_url, &callback_scheme),
            |result| Outcome::WebAuthOpened { token, result },
        ),
        Effect::RevealInFileManager { reference } => {
            platform.reveal_in_file_manager(&reference);
            DispatchResult::Immediate(None)
        }
        Effect::SetStatusItem { item } => {
            platform.set_status_item(item.as_ref());
            DispatchResult::Immediate(None)
        }
        Effect::ActivateWindow => {
            platform.activate_window();
            DispatchResult::Immediate(None)
        }
        Effect::HideWindow => {
            platform.hide_window();
            DispatchResult::Immediate(None)
        }
        Effect::RequestApplicationTermination => {
            platform.request_application_termination();
            DispatchResult::Immediate(None)
        }
        Effect::WakeAt { at_ms } => DispatchResult::Immediate(Some(at_ms)),
        _ => unreachable!("non-external/window effect routed to external/window dispatcher"),
    }
}

pub fn execute_effect(
    platform: &mut impl Platform,
    effect: Effect,
) -> (Option<Outcome>, Option<u64>) {
    let _ = platform.take_system_error();
    let dispatched = match effect {
        Effect::PickOpenFile { .. }
        | Effect::PickSaveFile { .. }
        | Effect::CreateReference { .. }
        | Effect::ReleaseReference { .. }
        | Effect::DiscardHandle { .. }
        | Effect::ReadFile { .. }
        | Effect::AtomicReplace { .. }
        | Effect::WriteNewFile { .. }
        | Effect::DiscardSaveGrant { .. } => execute_file_effect(platform, effect),
        Effect::LocalIpcListen { .. }
        | Effect::LocalIpcStop { .. }
        | Effect::LocalIpcSend { .. }
        | Effect::LocalIpcClose { .. }
        | Effect::KeychainPut { .. }
        | Effect::KeychainGet { .. }
        | Effect::KeychainDelete { .. }
        | Effect::KeychainList { .. }
        | Effect::BiometricCapability { .. } => {
            execute_keychain_auth_and_ipc_effect(platform, effect)
        }
        Effect::ClipboardWrite { .. }
        | Effect::ClipboardClearIfToken { .. }
        | Effect::ClipboardReadImage { .. }
        | Effect::CaptureScreenImage { .. }
        | Effect::PickPhotoImage { .. }
        | Effect::CaptureCameraImage { .. } => execute_clipboard_and_image_effect(platform, effect),
        Effect::OpenUrl { .. }
        | Effect::OpenWebAuth { .. }
        | Effect::RevealInFileManager { .. }
        | Effect::SetStatusItem { .. }
        | Effect::ActivateWindow
        | Effect::HideWindow
        | Effect::RequestApplicationTermination
        | Effect::WakeAt { .. } => execute_external_and_window_effect(platform, effect),
    };
    match dispatched {
        DispatchResult::Immediate(wake) => (None, wake),
        DispatchResult::Receipt(outcome, failed) => {
            let detail = if failed {
                platform.take_system_error()
            } else {
                None
            };
            (Some(outcome.with_system_error(detail)), None)
        }
    }
}

/// Runs queued effects in FIFO order until none remain, returning all events and
/// the latest requested wake deadline.
pub fn drive_effects<E, F>(
    platform: &mut impl Platform,
    initial_effects: Vec<Effect>,
    mut on_outcome: F,
) -> (Vec<E>, Option<u64>)
where
    F: FnMut(Outcome) -> (Vec<Effect>, Vec<E>),
{
    let mut events = Vec::new();
    let mut wake = None;
    let mut queue = VecDeque::from(initial_effects);
    while let Some(effect) = queue.pop_front() {
        let (outcome, next_wake) = execute_effect(platform, effect);
        if next_wake.is_some() {
            wake = next_wake;
        }
        if let Some(outcome) = outcome {
            let (more_effects, more_events) = on_outcome(outcome);
            events.extend(more_events);
            queue.extend(more_effects);
        }
    }
    (events, wake)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::SystemErrorDomain;

    #[derive(Default)]
    struct RecordingPlatform {
        keychain_calls: Vec<(String, bool)>,
        released: Vec<String>,
        last_clipboard: Option<(String, bool)>,
        window_visible: bool,
        system_error: Option<SystemErrorDetail>,
    }

    impl Platform for RecordingPlatform {
        fn pick_open_file(&mut self, _: &[String]) -> Result<Option<FileSelection>, FileError> {
            Ok(None)
        }
        fn pick_save_file(
            &mut self,
            _: &str,
            _: &[String],
        ) -> Result<Option<SaveGrant>, FileError> {
            Ok(None)
        }
        fn local_ipc_listen(&mut self, _: &str) -> Result<(), FileError> {
            Ok(())
        }
        fn local_ipc_stop(&mut self, _: &str) -> Result<(), FileError> {
            Ok(())
        }
        fn local_ipc_send(&mut self, _: &str, _: &[u8]) -> Result<(), FileError> {
            Ok(())
        }
        fn local_ipc_close(&mut self, _: &str) -> Result<(), FileError> {
            Ok(())
        }
        fn application_support_directory(&mut self) -> Result<String, FileError> {
            Ok("/synthetic".into())
        }
        fn create_reference(&mut self, _: &str) -> Result<FileSelection, FileError> {
            Err(FileError::InvalidReference)
        }
        fn release_reference(&mut self, reference: &str) {
            self.released.push(reference.to_owned());
        }
        fn discard_handle(&mut self, _: &str) {}
        fn read_file(&mut self, _: &str, _: u64) -> Result<FileRead, FileError> {
            Err(FileError::NotFound)
        }
        fn atomic_replace(&mut self, _: &str, _: &[u8]) -> Result<Option<FileIdentity>, FileError> {
            Err(FileError::NotFound)
        }
        fn write_new_file(&mut self, _: &str, _: &[u8]) -> Result<CreatedFile, FileError> {
            Err(FileError::InvalidReference)
        }
        fn discard_save_grant(&mut self, _: &str) {}
        fn keychain_put(
            &mut self,
            _: &str,
            _: &[u8],
            _: KeychainPolicy,
        ) -> Result<(), KeychainError> {
            Ok(())
        }
        fn keychain_get(
            &mut self,
            account: &str,
            interactive: bool,
        ) -> Result<Zeroizing<Vec<u8>>, KeychainError> {
            self.keychain_calls.push((account.to_owned(), interactive));
            if interactive {
                Ok(Zeroizing::new(b"secret-material".to_vec()))
            } else {
                self.system_error = Some(SystemErrorDetail::new(
                    SystemErrorDomain::LocalAuthentication,
                    -25300,
                ));
                Err(KeychainError::NotFound)
            }
        }
        fn keychain_delete(&mut self, _: &str) -> Result<(), KeychainError> {
            Ok(())
        }
        fn keychain_list(&mut self) -> Result<Vec<String>, KeychainError> {
            Ok(Vec::new())
        }
        fn biometric_capability(&mut self) -> Option<BiometricMethod> {
            Some(BiometricMethod::TouchId)
        }
        fn clipboard_write(&mut self, text: &str, concealed: bool) -> Option<String> {
            self.last_clipboard = Some((text.to_owned(), concealed));
            Some("clip-1".into())
        }
        fn clipboard_clear_if_token(&mut self, _: &str) -> ClipboardClearResult {
            ClipboardClearResult::Cleared
        }
        fn clipboard_read_image(
            &mut self,
            _: u32,
            _: u64,
        ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(ImageReadError::Empty)
        }
        fn capture_screen_image(
            &mut self,
            _: Option<u32>,
            _: bool,
            _: u32,
            _: u64,
        ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(ImageReadError::Unavailable)
        }
        fn pick_photo_image(
            &mut self,
            _: u32,
            _: u64,
        ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(ImageReadError::Cancelled)
        }
        fn capture_camera_image(
            &mut self,
            _: u32,
            _: u64,
        ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(ImageReadError::Unavailable)
        }
        fn set_status_item(&mut self, _: Option<&StatusItem>) {}
        fn activate_window(&mut self) {
            self.window_visible = true;
        }
        fn hide_window(&mut self) {
            self.window_visible = false;
        }
        fn request_application_termination(&mut self) {}
        fn open_url(&mut self, _: &str) -> bool {
            true
        }
        fn open_web_auth(&mut self, _: &str, _: &str) -> Result<Zeroizing<String>, WebAuthError> {
            Err(WebAuthError::Unsupported)
        }
        fn reveal_in_file_manager(&mut self, _: &str) {}
        fn take_system_error(&mut self) -> Option<SystemErrorDetail> {
            self.system_error.take()
        }
    }

    #[test]
    fn keychain_get_forwards_interactive_flag_across_dispatch_domains() {
        let mut platform = RecordingPlatform::default();
        let (interactive_out, wake) = execute_effect(
            &mut platform,
            Effect::KeychainGet {
                token: 1,
                account: "quick-account".into(),
                interactive: true,
            },
        );
        assert!(wake.is_none());
        assert!(matches!(
            interactive_out,
            Some(Outcome::KeychainRead {
                token: 1,
                result: Ok(_)
            })
        ));

        let (silent_out, _) = execute_effect(
            &mut platform,
            Effect::KeychainGet {
                token: 2,
                account: "remote-account".into(),
                interactive: false,
            },
        );
        assert!(matches!(
            silent_out,
            Some(Outcome::WithSystemError {
                outcome,
                system_error: Some(detail),
            }) if matches!(*outcome, Outcome::KeychainRead { token: 2, result: Err(KeychainError::NotFound) })
                && detail == SystemErrorDetail::new(SystemErrorDomain::LocalAuthentication, -25300)
        ));
        assert_eq!(
            platform.keychain_calls,
            vec![
                ("quick-account".into(), true),
                ("remote-account".into(), false),
            ]
        );

        let (none_out, wake_at) = execute_effect(&mut platform, Effect::WakeAt { at_ms: 99 });
        assert!(none_out.is_none());
        assert_eq!(wake_at, Some(99));

        let (rel_out, rel_wake) = execute_effect(
            &mut platform,
            Effect::ReleaseReference {
                reference: "ref-1".into(),
            },
        );
        assert!(rel_out.is_none() && rel_wake.is_none());
        assert_eq!(platform.released, vec!["ref-1"]);

        let (clip_out, _) = execute_effect(
            &mut platform,
            Effect::ClipboardWrite {
                token: 3,
                text: Zeroizing::new("synthetic".into()),
                concealed: true,
            },
        );
        assert!(matches!(
            clip_out,
            Some(Outcome::ClipboardWritten { token: 3, .. })
        ));
        assert_eq!(platform.last_clipboard, Some(("synthetic".into(), true)));

        let (win_out, _) = execute_effect(&mut platform, Effect::ActivateWindow);
        assert!(win_out.is_none());
        assert!(platform.window_visible);
    }
}
