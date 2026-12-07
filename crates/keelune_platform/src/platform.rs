use crate::{
    BiometricMethod, ClipboardClearResult, CreatedFile, Effect, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, MenuItemState, Outcome,
    SaveGrant, StatusItem, SystemErrorDetail, WebAuthError,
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
        prompt: &str,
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
    fn set_menu_items(&mut self, items: &[MenuItemState]);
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

pub fn execute_effect(
    platform: &mut impl Platform,
    effect: Effect,
) -> (Option<Outcome>, Option<u64>) {
    // HTTP is executed by the shared Rust transport, never by the OS adapter.
    if matches!(effect, Effect::HttpRequest { .. }) {
        return (None, None);
    }
    let _ = platform.take_system_error();
    let (outcome, failed) = match effect {
        Effect::PickOpenFile { token, extensions } => {
            let result = platform.pick_open_file(&extensions);
            let failed = result.is_err();
            (Outcome::OpenFilePicked { token, result }, failed)
        }
        Effect::PickSaveFile {
            token,
            suggested_name,
            extensions,
        } => {
            let result = platform.pick_save_file(&suggested_name, &extensions);
            let failed = result.is_err();
            (Outcome::SaveFilePicked { token, result }, failed)
        }
        Effect::LocalIpcListen { token, endpoint } => {
            let result = platform.local_ipc_listen(&endpoint);
            let failed = result.is_err();
            (Outcome::LocalIpcListening { token, result }, failed)
        }
        Effect::LocalIpcStop { token, endpoint } => {
            let result = platform.local_ipc_stop(&endpoint);
            let failed = result.is_err();
            (Outcome::LocalIpcStopped { token, result }, failed)
        }
        Effect::LocalIpcSend {
            token,
            connection_id,
            bytes,
        } => {
            let result = platform.local_ipc_send(&connection_id, &bytes);
            let failed = result.is_err();
            (Outcome::LocalIpcSent { token, result }, failed)
        }
        Effect::LocalIpcClose {
            token,
            connection_id,
        } => {
            let result = platform.local_ipc_close(&connection_id);
            let failed = result.is_err();
            (Outcome::LocalIpcClosed { token, result }, failed)
        }
        Effect::CreateReference { token, handle } => {
            let result = platform.create_reference(&handle);
            let failed = result.is_err();
            (Outcome::ReferenceCreated { token, result }, failed)
        }
        Effect::ReleaseReference { reference } => {
            platform.release_reference(&reference);
            return (None, None);
        }
        Effect::DiscardHandle { handle } => {
            platform.discard_handle(&handle);
            return (None, None);
        }
        Effect::ReadFile {
            token,
            reference,
            max_bytes,
        } => {
            let result = platform.read_file(&reference, max_bytes);
            let failed = result.is_err();
            (Outcome::FileRead { token, result }, failed)
        }
        Effect::AtomicReplace {
            token,
            reference,
            bytes,
        } => {
            let result = platform.atomic_replace(&reference, &bytes);
            let failed = result.is_err();
            (Outcome::FileReplaced { token, result }, failed)
        }
        Effect::WriteNewFile {
            token,
            grant,
            bytes,
        } => {
            let result = platform.write_new_file(&grant, &bytes);
            let failed = result.is_err();
            (Outcome::NewFileWritten { token, result }, failed)
        }
        Effect::DiscardSaveGrant { grant } => {
            platform.discard_save_grant(&grant);
            return (None, None);
        }
        Effect::KeychainPut {
            token,
            account,
            policy,
            bytes,
        } => {
            let result = platform.keychain_put(&account, &bytes, policy);
            let failed = result.is_err();
            (Outcome::KeychainStored { token, result }, failed)
        }
        Effect::KeychainGet {
            token,
            account,
            prompt,
        } => {
            let result = platform.keychain_get(&account, &prompt);
            let failed = result.is_err();
            (Outcome::KeychainRead { token, result }, failed)
        }
        Effect::KeychainDelete { token, account } => {
            let result = platform.keychain_delete(&account);
            let failed = result.is_err();
            (Outcome::KeychainDeleted { token, result }, failed)
        }
        Effect::KeychainList { token } => {
            let result = platform.keychain_list();
            let failed = result.is_err();
            (Outcome::KeychainListed { token, result }, failed)
        }
        Effect::BiometricCapability { token } => (
            Outcome::BiometricCapability {
                token,
                method: platform.biometric_capability(),
            },
            false,
        ),
        Effect::ClipboardWrite {
            token,
            text,
            concealed,
        } => (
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
            (
                Outcome::ClipboardCleared { token, result },
                result == ClipboardClearResult::Failed,
            )
        }
        Effect::ClipboardReadImage {
            token,
            max_edge_px,
            max_bytes,
        } => {
            let result = platform.clipboard_read_image(max_edge_px, max_bytes);
            let failed = result.is_err();
            (Outcome::ClipboardImageRead { token, result }, failed)
        }
        Effect::CaptureScreenImage {
            token,
            display_id,
            exclude_self,
            max_edge_px,
            max_bytes,
        } => {
            let result =
                platform.capture_screen_image(display_id, exclude_self, max_edge_px, max_bytes);
            let failed = result.is_err();
            (Outcome::ScreenImageCaptured { token, result }, failed)
        }
        Effect::PickPhotoImage {
            token,
            max_edge_px,
            max_bytes,
        } => {
            let result = platform.pick_photo_image(max_edge_px, max_bytes);
            let failed = result.is_err();
            (Outcome::PhotoImagePicked { token, result }, failed)
        }
        Effect::CaptureCameraImage {
            token,
            max_edge_px,
            max_bytes,
        } => {
            let result = platform.capture_camera_image(max_edge_px, max_bytes);
            let failed = result.is_err();
            (Outcome::CameraImageCaptured { token, result }, failed)
        }
        Effect::OpenUrl { token, url } => (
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
        } => {
            let result = platform.open_web_auth(&auth_url, &callback_scheme);
            let failed = result.is_err();
            (Outcome::WebAuthOpened { token, result }, failed)
        }
        Effect::RevealInFileManager { reference } => {
            platform.reveal_in_file_manager(&reference);
            return (None, None);
        }
        Effect::SetMenuItems { items } => {
            platform.set_menu_items(&items);
            return (None, None);
        }
        Effect::SetStatusItem { item } => {
            platform.set_status_item(item.as_ref());
            return (None, None);
        }
        Effect::ActivateWindow => {
            platform.activate_window();
            return (None, None);
        }
        Effect::HideWindow => {
            platform.hide_window();
            return (None, None);
        }
        Effect::RequestApplicationTermination => {
            platform.request_application_termination();
            return (None, None);
        }
        Effect::HttpRequest { .. } => return (None, None),
        Effect::WakeAt { at_ms } => return (None, Some(at_ms)),
    };
    let detail = if failed {
        platform.take_system_error()
    } else {
        None
    };
    (Some(outcome.with_system_error(detail)), None)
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
