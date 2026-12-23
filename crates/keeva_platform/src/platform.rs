use crate::{
    BiometricMethod, ClipboardClearResult, CreatedFile, Effect, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, KeychainPromptKind, Outcome,
    PlatformFailure, PlatformResult, SaveGrant, StatusItem, SystemErrorDetail, WebAuthError,
};
use std::collections::VecDeque;
use zeroize::Zeroizing;

/// Atomic OS operations. Implementations report facts without business rules.
pub trait Platform: Send + Sync {
    fn pick_open_file(
        &self,
        extensions: &[String],
    ) -> PlatformResult<Option<FileSelection>, FileError>;
    fn pick_save_file(
        &self,
        suggested_name: &str,
        extensions: &[String],
    ) -> PlatformResult<Option<SaveGrant>, FileError>;
    fn application_support_directory(&self) -> PlatformResult<String, FileError>;
    fn create_reference(&self, handle: &str) -> PlatformResult<FileSelection, FileError>;
    fn release_reference(&self, reference: &str);
    fn discard_handle(&self, handle: &str);
    fn read_file(&self, reference: &str, max_bytes: u64) -> PlatformResult<FileRead, FileError>;
    fn atomic_replace(
        &self,
        reference: &str,
        bytes: &[u8],
    ) -> PlatformResult<Option<FileIdentity>, FileError>;
    fn write_new_file(&self, grant: &str, bytes: &[u8]) -> PlatformResult<CreatedFile, FileError>;
    fn discard_save_grant(&self, grant: &str);
    fn keychain_put(
        &self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<(), KeychainError>;
    fn keychain_get(
        &self,
        account: &str,
        interactive: bool,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError>;
    fn keychain_delete(&self, account: &str) -> PlatformResult<(), KeychainError>;
    fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError>;
    fn biometric_capability(&self) -> Option<BiometricMethod>;
    fn clipboard_write(&self, text: &str, concealed: bool) -> Option<String>;
    fn clipboard_clear_if_token(
        &self,
        clipboard_token: &str,
    ) -> (ClipboardClearResult, Option<SystemErrorDetail>);
    /// Reads one clipboard image as PNG within the supplied size bounds.
    fn clipboard_read_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError>;
    /// Captures one display frame as grayscale PNG within the supplied size bounds.
    fn capture_screen_image(
        &self,
        display_id: Option<u32>,
        exclude_self: bool,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError>;
    /// Picks one photo from the system photo library as PNG within the supplied size bounds.
    fn pick_photo_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError>;
    /// Captures one camera frame as grayscale PNG within the supplied size bounds.
    fn capture_camera_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError>;
    fn set_status_item(&self, item: Option<&StatusItem>);
    fn activate_window(&self);
    fn hide_window(&self);
    fn open_settings_window(&self, argument: Option<&str>);
    fn close_secondary_windows(&self);
    fn request_application_termination(&self);
    fn open_url(&self, url: &str) -> bool;
    fn open_web_auth(
        &self,
        auth_url: &str,
        callback_scheme: &str,
    ) -> PlatformResult<Zeroizing<String>, WebAuthError>;
    fn reveal_in_file_manager(&self, reference: &str);
}

enum DispatchResult {
    Receipt(Outcome),
    Immediate(Option<u64>),
}

fn result_dispatch<T, E>(
    result: PlatformResult<T, E>,
    build: impl FnOnce(Result<T, E>) -> Outcome,
) -> DispatchResult {
    let (result, detail) = match result {
        Ok(value) => (Ok(value), None),
        Err(PlatformFailure {
            error,
            system_error,
        }) => (Err(error), system_error),
    };
    DispatchResult::Receipt(build(result).with_system_error(detail))
}

fn execute_file_effect(platform: &dyn Platform, effect: Effect) -> DispatchResult {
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

fn execute_keychain_and_runtime_effect(platform: &dyn Platform, effect: Effect) -> DispatchResult {
    match effect {
        Effect::LocalIpcListen { token, .. } => {
            DispatchResult::Receipt(Outcome::LocalIpcListening {
                token,
                result: Err(FileError::Unsupported),
            })
        }
        Effect::LocalIpcStop { token, .. } => DispatchResult::Receipt(Outcome::LocalIpcStopped {
            token,
            result: Err(FileError::Unsupported),
        }),
        Effect::LocalIpcSend { token, .. } => DispatchResult::Receipt(Outcome::LocalIpcSent {
            token,
            result: Err(FileError::Unsupported),
        }),
        Effect::LocalIpcClose { token, .. } => DispatchResult::Receipt(Outcome::LocalIpcClosed {
            token,
            result: Err(FileError::Unsupported),
        }),
        Effect::KeychainPut {
            token,
            account,
            policy,
            bytes,
        } => {
            let prompt = match policy {
                KeychainPolicy::BiometryCurrentSet | KeychainPolicy::WindowsHello => {
                    Some(KeychainPromptKind::Enroll)
                }
                KeychainPolicy::WhenUnlockedThisDeviceOnly => None,
            };
            result_dispatch(
                platform.keychain_put(&account, &bytes, policy, prompt),
                |result| Outcome::KeychainStored { token, result },
            )
        }
        Effect::KeychainGet {
            token,
            account,
            interactive,
        } => {
            let prompt = interactive.then_some(KeychainPromptKind::Access);
            result_dispatch(
                platform.keychain_get(&account, interactive, prompt),
                |result| Outcome::KeychainRead { token, result },
            )
        }
        Effect::KeychainDelete { token, account } => {
            result_dispatch(platform.keychain_delete(&account), |result| {
                Outcome::KeychainDeleted { token, result }
            })
        }
        Effect::KeychainList { token } => result_dispatch(platform.keychain_list(), |result| {
            Outcome::KeychainListed { token, result }
        }),
        Effect::BiometricCapability { token } => {
            DispatchResult::Receipt(Outcome::BiometricCapability {
                token,
                method: platform.biometric_capability(),
            })
        }
        _ => unreachable!("non-keychain/runtime effect routed to keychain/runtime dispatcher"),
    }
}

fn execute_clipboard_and_image_effect(platform: &dyn Platform, effect: Effect) -> DispatchResult {
    match effect {
        Effect::ClipboardWrite {
            token,
            text,
            concealed,
        } => DispatchResult::Receipt(Outcome::ClipboardWritten {
            token,
            clipboard_token: platform.clipboard_write(&text, concealed),
        }),
        Effect::ClipboardClearIfToken {
            token,
            clipboard_token,
        } => {
            let (result, system_error) = platform.clipboard_clear_if_token(&clipboard_token);
            let detail = (result == ClipboardClearResult::Failed)
                .then_some(system_error)
                .flatten();
            DispatchResult::Receipt(
                Outcome::ClipboardCleared { token, result }.with_system_error(detail),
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

fn execute_external_and_window_effect(platform: &dyn Platform, effect: Effect) -> DispatchResult {
    match effect {
        Effect::OpenUrl { token, url } => DispatchResult::Receipt(Outcome::UrlOpened {
            token,
            opened: platform.open_url(&url),
        }),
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

pub fn execute_effect(platform: &dyn Platform, effect: Effect) -> (Option<Outcome>, Option<u64>) {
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
            execute_keychain_and_runtime_effect(platform, effect)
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
        DispatchResult::Receipt(outcome) => (Some(outcome), None),
    }
}

/// Runs queued effects in FIFO order until none remain, returning all events and
/// the earliest requested wake deadline.
pub fn drive_effects<E, F>(
    platform: &dyn Platform,
    initial_effects: Vec<Effect>,
    mut on_outcome: F,
) -> (Vec<E>, Option<u64>)
where
    F: FnMut(Outcome) -> (Vec<Effect>, Vec<E>),
{
    let mut events = Vec::new();
    let mut wake: Option<u64> = None;
    let mut queue = VecDeque::from(initial_effects);
    while let Some(effect) = queue.pop_front() {
        let (outcome, next_wake) = execute_effect(platform, effect);
        if let Some(next_wake) = next_wake {
            wake = Some(wake.map_or(next_wake, |prev| prev.min(next_wake)));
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
    use std::sync::Mutex;

    #[derive(Default)]
    struct RecordingState {
        keychain_calls: Vec<(String, bool, Option<KeychainPromptKind>)>,
        released: Vec<String>,
        last_clipboard: Option<(String, bool)>,
        window_visible: bool,
    }

    #[derive(Default)]
    struct RecordingPlatform {
        state: Mutex<RecordingState>,
    }

    impl Platform for RecordingPlatform {
        fn pick_open_file(&self, _: &[String]) -> PlatformResult<Option<FileSelection>, FileError> {
            Ok(None)
        }
        fn pick_save_file(
            &self,
            _: &str,
            _: &[String],
        ) -> PlatformResult<Option<SaveGrant>, FileError> {
            Ok(None)
        }
        fn application_support_directory(&self) -> PlatformResult<String, FileError> {
            Ok("/synthetic".into())
        }
        fn create_reference(&self, _: &str) -> PlatformResult<FileSelection, FileError> {
            Err(PlatformFailure::new(FileError::InvalidReference))
        }
        fn release_reference(&self, reference: &str) {
            self.state
                .lock()
                .unwrap()
                .released
                .push(reference.to_owned());
        }
        fn discard_handle(&self, _: &str) {}
        fn read_file(&self, _: &str, _: u64) -> PlatformResult<FileRead, FileError> {
            Err(PlatformFailure::new(FileError::NotFound))
        }
        fn atomic_replace(
            &self,
            _: &str,
            _: &[u8],
        ) -> PlatformResult<Option<FileIdentity>, FileError> {
            Err(PlatformFailure::new(FileError::NotFound))
        }
        fn write_new_file(&self, _: &str, _: &[u8]) -> PlatformResult<CreatedFile, FileError> {
            Err(PlatformFailure::new(FileError::InvalidReference))
        }
        fn discard_save_grant(&self, _: &str) {}
        fn keychain_put(
            &self,
            _: &str,
            _: &[u8],
            _: KeychainPolicy,
            _: Option<KeychainPromptKind>,
        ) -> PlatformResult<(), KeychainError> {
            Ok(())
        }
        fn keychain_get(
            &self,
            account: &str,
            interactive: bool,
            prompt: Option<KeychainPromptKind>,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError> {
            self.state.lock().unwrap().keychain_calls.push((
                account.to_owned(),
                interactive,
                prompt,
            ));
            if interactive {
                Ok(Zeroizing::new(b"secret-material".to_vec()))
            } else {
                Err(PlatformFailure::with_system_error(
                    KeychainError::NotFound,
                    Some(SystemErrorDetail::new(
                        SystemErrorDomain::LocalAuthentication,
                        -25300,
                    )),
                ))
            }
        }
        fn keychain_delete(&self, _: &str) -> PlatformResult<(), KeychainError> {
            Ok(())
        }
        fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
            Ok(Vec::new())
        }
        fn biometric_capability(&self) -> Option<BiometricMethod> {
            Some(BiometricMethod::TouchId)
        }
        fn clipboard_write(&self, text: &str, concealed: bool) -> Option<String> {
            self.state.lock().unwrap().last_clipboard = Some((text.to_owned(), concealed));
            Some("clip-1".into())
        }
        fn clipboard_clear_if_token(
            &self,
            _: &str,
        ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
            (ClipboardClearResult::Cleared, None)
        }
        fn clipboard_read_image(
            &self,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Empty))
        }
        fn capture_screen_image(
            &self,
            _: Option<u32>,
            _: bool,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Unavailable))
        }
        fn pick_photo_image(
            &self,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Cancelled))
        }
        fn capture_camera_image(
            &self,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Unavailable))
        }
        fn set_status_item(&self, _: Option<&StatusItem>) {}
        fn activate_window(&self) {
            self.state.lock().unwrap().window_visible = true;
        }
        fn hide_window(&self) {
            self.state.lock().unwrap().window_visible = false;
        }
        fn open_settings_window(&self, _: Option<&str>) {}
        fn close_secondary_windows(&self) {}
        fn request_application_termination(&self) {}
        fn open_url(&self, _: &str) -> bool {
            true
        }
        fn open_web_auth(
            &self,
            _: &str,
            _: &str,
        ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
            Err(PlatformFailure::new(WebAuthError::Unsupported))
        }
        fn reveal_in_file_manager(&self, _: &str) {}
    }

    #[test]
    fn keychain_get_forwards_interactive_flag_and_prompt_kind_across_dispatch_domains() {
        let platform = RecordingPlatform::default();
        let (interactive_out, wake) = execute_effect(
            &platform,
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
            &platform,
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
            platform.state.lock().unwrap().keychain_calls,
            vec![
                (
                    "quick-account".into(),
                    true,
                    Some(KeychainPromptKind::Access)
                ),
                ("remote-account".into(), false, None),
            ]
        );

        let (none_out, wake_at) = execute_effect(&platform, Effect::WakeAt { at_ms: 99 });
        assert!(none_out.is_none());
        assert_eq!(wake_at, Some(99));

        let (rel_out, rel_wake) = execute_effect(
            &platform,
            Effect::ReleaseReference {
                reference: "ref-1".into(),
            },
        );
        assert!(rel_out.is_none() && rel_wake.is_none());
        assert_eq!(platform.state.lock().unwrap().released, vec!["ref-1"]);

        let (clip_out, _) = execute_effect(
            &platform,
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
        assert_eq!(
            platform.state.lock().unwrap().last_clipboard,
            Some(("synthetic".into(), true))
        );

        let (win_out, _) = execute_effect(&platform, Effect::ActivateWindow);
        assert!(win_out.is_none());
        assert!(platform.state.lock().unwrap().window_visible);
    }

    #[test]
    fn drive_effects_keeps_minimum_wake_deadline() {
        let platform = RecordingPlatform::default();
        let (_, wake) = drive_effects::<(), _>(
            &platform,
            vec![
                Effect::WakeAt { at_ms: 250 },
                Effect::WakeAt { at_ms: 80 },
                Effect::WakeAt { at_ms: 500 },
            ],
            |_| (Vec::new(), Vec::new()),
        );
        assert_eq!(wake, Some(80));
    }
}
