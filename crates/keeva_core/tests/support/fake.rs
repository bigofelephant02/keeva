//! Reuse the platform contract fake. Add only fixture controls for Core tests.
#![allow(dead_code)]

mod base_fake {
    include!("../../../keeva_platform/tests/support/fake.rs");
}

use std::collections::{BTreeMap, BTreeSet};
use std::ops::Deref;
use std::sync::Mutex;

use keeva_platform::{
    BiometricMethod, ClipboardClearResult, CreatedFile, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, KeychainPromptKind, Platform,
    PlatformResult, SaveGrant, StatusItem, SystemErrorDetail, WebAuthError,
};
use zeroize::Zeroizing;

#[derive(Default)]
struct TestIpcState {
    endpoints: BTreeSet<String>,
    connections: BTreeMap<String, String>,
    next_id: u64,
}

#[derive(Default)]
pub struct FakePlatform {
    inner: base_fake::FakePlatform,
    ipc: Mutex<TestIpcState>,
    pub sent_frames: Vec<(String, Zeroizing<Vec<u8>>)>,
}

impl Deref for FakePlatform {
    type Target = base_fake::FakePlatform;

    fn deref(&self) -> &Self::Target {
        &self.inner
    }
}

impl FakePlatform {
    pub fn local_ipc_listen(&mut self, endpoint: &str) -> Result<(), FileError> {
        let mut ipc = self.ipc.lock().unwrap_or_else(|e| e.into_inner());
        if endpoint.is_empty()
            || endpoint.contains('/')
            || endpoint.contains('\\')
            || endpoint.contains('\0')
        {
            return Err(FileError::InvalidReference);
        }
        ipc.endpoints.insert(endpoint.to_owned());
        Ok(())
    }

    pub fn local_ipc_stop(&mut self, endpoint: &str) -> Result<(), FileError> {
        let mut ipc = self.ipc.lock().unwrap_or_else(|e| e.into_inner());
        ipc.endpoints.remove(endpoint);
        ipc.connections.retain(|_, ep| ep != endpoint);
        Ok(())
    }

    pub fn local_ipc_send(
        &mut self,
        connection_id: &str,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<(), FileError> {
        let ipc = self.ipc.lock().unwrap_or_else(|e| e.into_inner());
        if !ipc.connections.contains_key(connection_id) {
            return Err(FileError::NotFound);
        }
        drop(ipc);
        self.sent_frames.push((connection_id.to_owned(), bytes));
        Ok(())
    }

    pub fn local_ipc_close(&mut self, connection_id: &str) -> Result<(), FileError> {
        let mut ipc = self.ipc.lock().unwrap_or_else(|e| e.into_inner());
        ipc.connections.remove(connection_id);
        Ok(())
    }

    pub fn connect(&mut self, endpoint: &str) -> Result<String, FileError> {
        let mut ipc = self.ipc.lock().unwrap_or_else(|e| e.into_inner());
        if !ipc.endpoints.contains(endpoint) {
            return Err(FileError::NotFound);
        }
        ipc.next_id += 1;
        let id = format!("conn-{}", ipc.next_id);
        ipc.connections.insert(id.clone(), endpoint.to_owned());
        Ok(id)
    }
}

impl Platform for FakePlatform {
    fn pick_open_file(
        &self,
        extensions: &[String],
    ) -> PlatformResult<Option<FileSelection>, FileError> {
        self.inner.pick_open_file(extensions)
    }
    fn pick_save_file(
        &self,
        suggested_name: &str,
        extensions: &[String],
    ) -> PlatformResult<Option<SaveGrant>, FileError> {
        self.inner.pick_save_file(suggested_name, extensions)
    }
    fn application_support_directory(&self) -> PlatformResult<String, FileError> {
        self.inner.application_support_directory()
    }
    fn create_reference(&self, handle: &str) -> PlatformResult<FileSelection, FileError> {
        self.inner.create_reference(handle)
    }
    fn release_reference(&self, reference: &str) {
        self.inner.release_reference(reference);
    }
    fn discard_handle(&self, handle: &str) {
        self.inner.discard_handle(handle);
    }
    fn read_file(&self, reference: &str, max_bytes: u64) -> PlatformResult<FileRead, FileError> {
        self.inner.read_file(reference, max_bytes)
    }
    fn atomic_replace(
        &self,
        reference: &str,
        bytes: &[u8],
    ) -> PlatformResult<Option<FileIdentity>, FileError> {
        self.inner.atomic_replace(reference, bytes)
    }
    fn write_new_file(&self, grant: &str, bytes: &[u8]) -> PlatformResult<CreatedFile, FileError> {
        self.inner.write_new_file(grant, bytes)
    }
    fn discard_save_grant(&self, grant: &str) {
        self.inner.discard_save_grant(grant);
    }
    fn keychain_put(
        &self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<(), KeychainError> {
        self.inner.keychain_put(account, bytes, policy, prompt)
    }
    fn keychain_get(
        &self,
        account: &str,
        interactive: bool,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError> {
        self.inner.keychain_get(account, interactive, prompt)
    }
    fn keychain_delete(&self, account: &str) -> PlatformResult<(), KeychainError> {
        self.inner.keychain_delete(account)
    }
    fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
        self.inner.keychain_list()
    }
    fn biometric_capability(&self) -> Option<BiometricMethod> {
        self.inner.biometric_capability()
    }
    fn clipboard_write(&self, text: &str, concealed: bool) -> Option<String> {
        self.inner.clipboard_write(text, concealed)
    }
    fn clipboard_clear_if_token(
        &self,
        token: &str,
    ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
        self.inner.clipboard_clear_if_token(token)
    }
    fn clipboard_read_image(
        &self,
        max_dimension: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        self.inner.clipboard_read_image(max_dimension, max_bytes)
    }
    fn capture_screen_image(
        &self,
        display_id: Option<u32>,
        prompt_permission: bool,
        max_dimension: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        self.inner
            .capture_screen_image(display_id, prompt_permission, max_dimension, max_bytes)
    }
    fn pick_photo_image(
        &self,
        max_dimension: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        self.inner.pick_photo_image(max_dimension, max_bytes)
    }
    fn capture_camera_image(
        &self,
        max_dimension: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        self.inner.capture_camera_image(max_dimension, max_bytes)
    }
    fn set_status_item(&self, item: Option<&StatusItem>) {
        self.inner.set_status_item(item);
    }
    fn activate_window(&self) {
        self.inner.activate_window();
    }
    fn hide_window(&self) {
        self.inner.hide_window();
    }
    fn open_settings_window(&self, section: Option<&str>) {
        self.inner.open_settings_window(section);
    }
    fn close_secondary_windows(&self) {
        self.inner.close_secondary_windows();
    }
    fn request_application_termination(&self) {
        self.inner.request_application_termination();
    }
    fn open_url(&self, url: &str) -> bool {
        self.inner.open_url(url)
    }
    fn open_web_auth(
        &self,
        url: &str,
        callback_scheme: &str,
    ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
        self.inner.open_web_auth(url, callback_scheme)
    }
    fn reveal_in_file_manager(&self, path: &str) {
        self.inner.reveal_in_file_manager(path);
    }
}
