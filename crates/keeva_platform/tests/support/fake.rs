use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;
use std::sync::Mutex;

use keeva_platform::{
    BiometricMethod, ClipboardClearResult, CreatedFile, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, KeychainPromptKind, Platform,
    PlatformFailure, PlatformResult, SaveGrant, StatusItem, SystemErrorDetail, WebAuthError,
};
use zeroize::Zeroizing;

struct File {
    bytes: Zeroizing<Vec<u8>>,
    identity: FileIdentity,
    writable: bool,
}

struct Clipboard {
    token: String,
    text: Zeroizing<String>,
    concealed: bool,
}

/// Test-only file failure paired with an optional whitelisted OS error detail.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FileFailure {
    pub kind: FileError,
    pub system: Option<SystemErrorDetail>,
}

impl FileFailure {
    pub const fn new(kind: FileError) -> Self {
        Self { kind, system: None }
    }

    pub fn with_whitelisted(kind: FileError, domain: &str, code: i32) -> Self {
        Self {
            kind,
            system: SystemErrorDetail::from_whitelisted(domain, code),
        }
    }
}

impl From<FileError> for FileFailure {
    fn from(kind: FileError) -> Self {
        Self::new(kind)
    }
}

/// Test-only keychain failure paired with an optional whitelisted OS error detail.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KeychainFailure {
    pub kind: KeychainError,
    pub system: Option<SystemErrorDetail>,
}

impl KeychainFailure {
    pub const fn new(kind: KeychainError) -> Self {
        Self { kind, system: None }
    }

    pub fn with_whitelisted(kind: KeychainError, domain: &str, code: i32) -> Self {
        Self {
            kind,
            system: SystemErrorDetail::from_whitelisted(domain, code),
        }
    }
}

impl From<KeychainError> for KeychainFailure {
    fn from(kind: KeychainError) -> Self {
        Self::new(kind)
    }
}

#[derive(Default)]
struct Inner {
    files: BTreeMap<String, File>,
    directories: BTreeSet<String>,
    references: BTreeMap<String, String>,
    handles: BTreeMap<String, String>,
    save_grants: BTreeMap<String, String>,
    keychain: BTreeMap<String, Zeroizing<Vec<u8>>>,
    biometric_accounts: BTreeSet<String>,
    clipboard: Option<Clipboard>,
    next_id: u64,
    next_open: Option<String>,
    next_save: Option<String>,
    omit_display_name: bool,
    write_uncertain: bool,
    last_interactive: Option<bool>,
    last_prompt: Option<KeychainPromptKind>,
    status_item: Option<StatusItem>,
    window_visible: bool,
    settings_opened: Vec<Option<String>>,
    secondary_closed: usize,
    termination_requested: bool,
    opened_url: Option<String>,
    next_web_auth: Option<Result<String, WebAuthError>>,
    web_auth_requests: Vec<(String, String)>,
    revealed: Vec<String>,
    next_file_failure: Option<FileFailure>,
    next_keychain_failure: Option<KeychainFailure>,
    fail_next_clipboard_clear: bool,
    next_clipboard_image: Option<Result<Vec<u8>, ImageReadError>>,
    next_screen_image: Option<Result<Vec<u8>, ImageReadError>>,
    next_photo_image: Option<Result<Vec<u8>, ImageReadError>>,
    next_camera_image: Option<Result<Vec<u8>, ImageReadError>>,
    clipboard_image_requests: Vec<(u32, u64)>,
    screen_image_requests: Vec<(Option<u32>, bool, u32, u64)>,
    photo_image_requests: Vec<(u32, u64)>,
    camera_image_requests: Vec<(u32, u64)>,
    next_system_error: Option<SystemErrorDetail>,
}

impl Inner {
    fn take_injected_file_failure(&mut self) -> PlatformResult<(), FileError> {
        if let Some(failure) = self.next_file_failure.take() {
            Err(PlatformFailure::with_system_error(
                failure.kind,
                failure.system,
            ))
        } else {
            Ok(())
        }
    }

    fn take_injected_keychain_failure(&mut self) -> PlatformResult<(), KeychainError> {
        if let Some(failure) = self.next_keychain_failure.take() {
            Err(PlatformFailure::with_system_error(
                failure.kind,
                failure.system,
            ))
        } else {
            Ok(())
        }
    }

    fn finish_file<T>(
        &mut self,
        result: PlatformResult<T, FileError>,
    ) -> PlatformResult<T, FileError> {
        match result {
            Ok(v) => {
                self.next_system_error = None;
                Ok(v)
            }
            Err(mut failure) => {
                if failure.system_error.is_none() {
                    failure.system_error = self.next_system_error.take();
                }
                Err(failure)
            }
        }
    }

    fn finish_keychain<T>(
        &mut self,
        result: PlatformResult<T, KeychainError>,
    ) -> PlatformResult<T, KeychainError> {
        match result {
            Ok(v) => {
                self.next_system_error = None;
                Ok(v)
            }
            Err(mut failure) => {
                if failure.system_error.is_none() {
                    failure.system_error = self.next_system_error.take();
                }
                Err(failure)
            }
        }
    }

    fn finish_image(
        &mut self,
        result: Result<Vec<u8>, ImageReadError>,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let injected = self.next_system_error.take();
        match result {
            Ok(bytes) => Ok(Zeroizing::new(bytes)),
            Err(error) => Err(PlatformFailure::with_system_error(error, injected)),
        }
    }

    fn id(&mut self, prefix: &str) -> String {
        self.next_id += 1;
        format!("{prefix}-{}", self.next_id)
    }

    fn insert_file(&mut self, path: String, bytes: &[u8], writable: bool) -> FileIdentity {
        let identity = FileIdentity {
            scope: "fixture".to_owned(),
            value: self.id("file"),
        };
        self.files.insert(
            path,
            File {
                bytes: Zeroizing::new(bytes.to_vec()),
                identity: identity.clone(),
                writable,
            },
        );
        identity
    }

    fn file_at(&self, path: &str) -> Result<&File, FileError> {
        if self.directories.contains(path) {
            return Err(FileError::PermissionDenied);
        }
        self.files.get(path).ok_or(FileError::NotFound)
    }

    fn path_for(&self, reference: &str) -> Result<&str, FileError> {
        self.references
            .get(reference)
            .map(String::as_str)
            .ok_or(FileError::InvalidReference)
    }

    fn new_reference(&mut self, path: String) -> String {
        let reference = self.id("reference");
        self.references.insert(reference.clone(), path);
        reference
    }

    fn labels_for(&self, path: &str) -> (Option<String>, Option<String>) {
        let (display_name, directory) = file_labels(path);
        (
            if self.omit_display_name {
                None
            } else {
                display_name
            },
            directory,
        )
    }

    fn select_file(&mut self, path: String) -> Result<FileSelection, FileError> {
        let writable = self.file_at(&path)?.writable;
        let (display_name, directory) = self.labels_for(&path);
        Ok(FileSelection {
            reference: self.new_reference(path),
            display_name,
            directory,
            writable: Some(writable),
        })
    }

    fn write_result(&mut self) -> Result<(), FileError> {
        if std::mem::take(&mut self.write_uncertain) {
            Err(FileError::OutcomeUncertain)
        } else {
            Ok(())
        }
    }
}

#[derive(Default)]
pub struct FakePlatform {
    inner: Mutex<Inner>,
}

#[allow(dead_code)]
impl FakePlatform {
    fn lock(&self) -> std::sync::MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn inject_raw_system_error(&self, domain: &str, code: i32) {
        self.lock().next_system_error = SystemErrorDetail::from_whitelisted(domain, code);
    }

    pub fn inject_file_failure(&self, kind: FileError, domain: &str, code: i32) {
        self.lock().next_file_failure = Some(FileFailure::with_whitelisted(kind, domain, code));
    }

    pub fn inject_keychain_failure(&self, kind: KeychainError, domain: &str, code: i32) {
        self.lock().next_keychain_failure =
            Some(KeychainFailure::with_whitelisted(kind, domain, code));
    }

    pub fn set_next_open(&self, path: Option<&str>) {
        self.lock().next_open = path.map(str::to_owned);
    }

    pub fn set_next_save(&self, path: Option<&str>) {
        self.lock().next_save = path.map(str::to_owned);
    }

    pub fn set_omit_display_name(&self, omit: bool) {
        self.lock().omit_display_name = omit;
    }

    pub fn set_write_uncertain(&self, uncertain: bool) {
        self.lock().write_uncertain = uncertain;
    }

    pub fn set_fail_next_clipboard_clear(&self, fail: bool) {
        self.lock().fail_next_clipboard_clear = fail;
    }

    pub fn set_next_web_auth(&self, result: Result<String, WebAuthError>) {
        self.lock().next_web_auth = Some(result);
    }

    pub fn web_auth_requests(&self) -> Vec<(String, String)> {
        self.lock().web_auth_requests.clone()
    }

    pub fn set_next_clipboard_image(&self, result: Result<Vec<u8>, ImageReadError>) {
        self.lock().next_clipboard_image = Some(result);
    }

    pub fn set_next_screen_image(&self, result: Result<Vec<u8>, ImageReadError>) {
        self.lock().next_screen_image = Some(result);
    }

    pub fn clipboard_image_requests(&self) -> Vec<(u32, u64)> {
        self.lock().clipboard_image_requests.clone()
    }

    pub fn screen_image_requests(&self) -> Vec<(Option<u32>, bool, u32, u64)> {
        self.lock().screen_image_requests.clone()
    }

    pub fn last_interactive(&self) -> Option<bool> {
        self.lock().last_interactive
    }

    pub fn last_prompt(&self) -> Option<KeychainPromptKind> {
        self.lock().last_prompt
    }

    pub fn status_item(&self) -> Option<StatusItem> {
        self.lock().status_item.clone()
    }

    pub fn window_visible(&self) -> bool {
        self.lock().window_visible
    }

    pub fn settings_opened(&self) -> Vec<Option<String>> {
        self.lock().settings_opened.clone()
    }

    pub fn secondary_closed(&self) -> usize {
        self.lock().secondary_closed
    }

    pub fn termination_requested(&self) -> bool {
        self.lock().termination_requested
    }

    pub fn add_file(&self, path: &str, bytes: &[u8], writable: bool) {
        let mut s = self.lock();
        s.directories.remove(path);
        s.insert_file(path.to_owned(), bytes, writable);
    }

    pub fn add_directory(&self, path: &str) {
        let mut s = self.lock();
        s.files.remove(path);
        s.directories.insert(path.to_owned());
    }

    pub fn drop_handle(&self, path: &str) -> String {
        let mut s = self.lock();
        let handle = s.id("handle");
        s.handles.insert(handle.clone(), path.to_owned());
        handle
    }

    pub fn change_biometry(&self) {
        let mut s = self.lock();
        let accounts = std::mem::take(&mut s.biometric_accounts);
        for account in accounts {
            s.keychain.remove(&account);
        }
    }

    pub fn clipboard(&self) -> Option<(String, bool)> {
        let s = self.lock();
        let clipboard = s.clipboard.as_ref()?;
        Some((clipboard.text.to_string(), clipboard.concealed))
    }

    pub fn clipboard_text(&self) -> Option<String> {
        self.clipboard().map(|(text, _)| text)
    }

    pub fn file_bytes(&self, path: &str) -> Option<Vec<u8>> {
        self.lock().files.get(path).map(|file| file.bytes.to_vec())
    }

    pub fn rewrite(&self, path: &str, bytes: &[u8]) {
        let mut s = self.lock();
        if let Some(file) = s.files.get_mut(path) {
            file.bytes = Zeroizing::new(bytes.to_vec());
        } else {
            s.directories.remove(path);
            s.insert_file(path.to_owned(), bytes, true);
        }
    }

    pub fn move_file(&self, from: &str, to: &str) {
        let mut s = self.lock();
        let file = s.files.remove(from).expect("synthetic file exists");
        s.files.insert(to.to_owned(), file);
    }

    pub fn set_writable(&self, path: &str, writable: bool) {
        self.lock()
            .files
            .get_mut(path)
            .expect("synthetic file exists")
            .writable = writable;
    }

    pub fn references(&self) -> BTreeMap<String, String> {
        self.lock().references.clone()
    }

    pub fn save_grants_are_empty(&self) -> bool {
        self.lock().save_grants.is_empty()
    }

    pub fn keychain(&self) -> BTreeMap<String, Zeroizing<Vec<u8>>> {
        self.lock().keychain.clone()
    }

    pub fn set_window_visible(&self, visible: bool) {
        self.lock().window_visible = visible;
    }

    pub fn set_next_photo_image(&self, result: Result<Vec<u8>, ImageReadError>) {
        self.lock().next_photo_image = Some(result);
    }

    pub fn set_next_camera_image(&self, result: Result<Vec<u8>, ImageReadError>) {
        self.lock().next_camera_image = Some(result);
    }

    pub fn set_next_file_failure(&self, failure: Option<FileFailure>) {
        self.lock().next_file_failure = failure;
    }

    pub fn set_next_system_error(&self, detail: Option<SystemErrorDetail>) {
        self.lock().next_system_error = detail;
    }

    pub fn revealed(&self) -> Vec<String> {
        self.lock().revealed.clone()
    }

    pub fn opened_url(&self) -> Option<String> {
        self.lock().opened_url.clone()
    }

    pub fn set_opened_url(&self, url: Option<String>) {
        self.lock().opened_url = url;
    }
}

fn file_labels(path: &str) -> (Option<String>, Option<String>) {
    let path = Path::new(path);
    let display_name = path
        .file_name()
        .and_then(|name| name.to_str())
        .filter(|name| !name.is_empty())
        .map(str::to_owned);
    let directory = path
        .parent()
        .and_then(Path::to_str)
        .filter(|parent| !parent.is_empty())
        .map(str::to_owned);
    (display_name, directory)
}

fn matches_extension(path: &str, extensions: &[String]) -> bool {
    extensions.is_empty()
        || Path::new(path)
            .extension()
            .and_then(|extension| extension.to_str())
            .is_some_and(|extension| {
                extensions
                    .iter()
                    .any(|allowed| extension.eq_ignore_ascii_case(allowed))
            })
}

impl Platform for FakePlatform {
    fn pick_open_file(
        &self,
        extensions: &[String],
    ) -> PlatformResult<Option<FileSelection>, FileError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_file_failure()?;
            let Some(path) = s.next_open.take() else {
                return Ok(None);
            };
            s.file_at(&path).map_err(PlatformFailure::new)?;
            if !matches_extension(&path, extensions) {
                return Ok(None);
            }
            s.select_file(path).map(Some).map_err(PlatformFailure::new)
        })();
        s.finish_file(result)
    }

    fn pick_save_file(
        &self,
        _suggested_name: &str,
        extensions: &[String],
    ) -> PlatformResult<Option<SaveGrant>, FileError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_file_failure()?;
            let Some(path) = s.next_save.take() else {
                return Ok(None);
            };
            if !matches_extension(&path, extensions) {
                return Ok(None);
            }
            let (display_name, directory) = s.labels_for(&path);
            let token = s.id("save-grant");
            s.save_grants.insert(token.clone(), path);
            Ok(Some(SaveGrant {
                token,
                display_name,
                directory,
                destination_identity: None,
            }))
        })();
        s.finish_file(result)
    }

    fn application_support_directory(&self) -> PlatformResult<String, FileError> {
        Ok("/fixture/support".to_owned())
    }

    fn create_reference(&self, handle: &str) -> PlatformResult<FileSelection, FileError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_file_failure()?;
            let path = s
                .handles
                .remove(handle)
                .ok_or_else(|| PlatformFailure::new(FileError::InvalidReference))?;
            s.select_file(path).map_err(PlatformFailure::new)
        })();
        s.finish_file(result)
    }

    fn release_reference(&self, reference: &str) {
        self.lock().references.remove(reference);
    }

    fn discard_handle(&self, handle: &str) {
        self.lock().handles.remove(handle);
    }

    fn read_file(&self, reference: &str, max_bytes: u64) -> PlatformResult<FileRead, FileError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_file_failure()?;
            let file = s
                .file_at(s.path_for(reference).map_err(PlatformFailure::new)?)
                .map_err(PlatformFailure::new)?;
            if file.bytes.len() as u64 > max_bytes {
                return Err(PlatformFailure::new(FileError::TooLarge));
            }
            Ok(FileRead {
                bytes: file.bytes.clone(),
                identity: Some(file.identity.clone()),
                writable: Some(file.writable),
            })
        })();
        s.finish_file(result)
    }

    fn atomic_replace(
        &self,
        reference: &str,
        bytes: &[u8],
    ) -> PlatformResult<Option<FileIdentity>, FileError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_file_failure()?;
            let path = s
                .path_for(reference)
                .map_err(PlatformFailure::new)?
                .to_owned();
            if !s.file_at(&path).map_err(PlatformFailure::new)?.writable {
                return Err(PlatformFailure::new(FileError::PermissionDenied));
            }
            let identity = s.insert_file(path, bytes, true);
            s.write_result().map_err(PlatformFailure::new)?;
            Ok(Some(identity))
        })();
        s.finish_file(result)
    }

    fn write_new_file(&self, grant: &str, bytes: &[u8]) -> PlatformResult<CreatedFile, FileError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_file_failure()?;
            let path = s
                .save_grants
                .remove(grant)
                .ok_or_else(|| PlatformFailure::new(FileError::InvalidReference))?;
            if s.files.contains_key(&path) || s.directories.contains(&path) {
                return Err(PlatformFailure::new(FileError::AlreadyExists));
            }
            let identity = s.insert_file(path.clone(), bytes, true);
            s.write_result().map_err(PlatformFailure::new)?;
            let (display_name, directory) = s.labels_for(&path);
            Ok(CreatedFile {
                reference: s.new_reference(path),
                display_name,
                directory,
                identity: Some(identity),
            })
        })();
        s.finish_file(result)
    }

    fn discard_save_grant(&self, grant: &str) {
        self.lock().save_grants.remove(grant);
    }

    fn keychain_put(
        &self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<(), KeychainError> {
        let mut s = self.lock();
        s.last_prompt = prompt;
        let result = (|| {
            s.take_injected_keychain_failure()?;
            match policy {
                KeychainPolicy::BiometryCurrentSet | KeychainPolicy::WindowsHello => {
                    s.biometric_accounts.insert(account.to_owned());
                }
                KeychainPolicy::WhenUnlockedThisDeviceOnly => {
                    s.biometric_accounts.remove(account);
                }
            }
            s.keychain
                .insert(account.to_owned(), Zeroizing::new(bytes.to_vec()));
            Ok(())
        })();
        s.finish_keychain(result)
    }

    fn keychain_get(
        &self,
        account: &str,
        interactive: bool,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError> {
        let mut s = self.lock();
        s.last_interactive = Some(interactive);
        s.last_prompt = prompt;
        let result = (|| {
            s.take_injected_keychain_failure()?;
            s.keychain
                .get(account)
                .cloned()
                .ok_or_else(|| PlatformFailure::new(KeychainError::NotFound))
        })();
        s.finish_keychain(result)
    }

    fn keychain_delete(&self, account: &str) -> PlatformResult<(), KeychainError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_keychain_failure()?;
            s.keychain.remove(account);
            s.biometric_accounts.remove(account);
            Ok(())
        })();
        s.finish_keychain(result)
    }

    fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
        let mut s = self.lock();
        let result = (|| {
            s.take_injected_keychain_failure()?;
            Ok(s.keychain.keys().cloned().collect())
        })();
        s.finish_keychain(result)
    }

    fn biometric_capability(&self) -> Option<BiometricMethod> {
        Some(BiometricMethod::TouchId)
    }

    fn clipboard_write(&self, text: &str, concealed: bool) -> Option<String> {
        let mut s = self.lock();
        let token = s.id("clipboard");
        s.clipboard = Some(Clipboard {
            token: token.clone(),
            text: Zeroizing::new(text.to_owned()),
            concealed,
        });
        Some(token)
    }

    fn clipboard_clear_if_token(
        &self,
        token: &str,
    ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
        let mut s = self.lock();
        if std::mem::take(&mut s.fail_next_clipboard_clear) {
            return (ClipboardClearResult::Failed, s.next_system_error.take());
        }
        if s.clipboard
            .as_ref()
            .is_some_and(|clipboard| clipboard.token == token)
        {
            s.clipboard = None;
            (ClipboardClearResult::Cleared, None)
        } else {
            (ClipboardClearResult::OwnerChanged, None)
        }
    }

    fn clipboard_read_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let mut s = self.lock();
        s.clipboard_image_requests.push((max_edge_px, max_bytes));
        let result = s
            .next_clipboard_image
            .take()
            .unwrap_or(Err(ImageReadError::Empty));
        s.finish_image(result)
    }

    fn capture_screen_image(
        &self,
        display_id: Option<u32>,
        exclude_self: bool,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let mut s = self.lock();
        s.screen_image_requests
            .push((display_id, exclude_self, max_edge_px, max_bytes));
        let result = s
            .next_screen_image
            .take()
            .unwrap_or(Err(ImageReadError::Unavailable));
        s.finish_image(result)
    }

    fn pick_photo_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let mut s = self.lock();
        s.photo_image_requests.push((max_edge_px, max_bytes));
        let result = s
            .next_photo_image
            .take()
            .unwrap_or(Err(ImageReadError::Cancelled));
        s.finish_image(result)
    }

    fn capture_camera_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let mut s = self.lock();
        s.camera_image_requests.push((max_edge_px, max_bytes));
        let result = s
            .next_camera_image
            .take()
            .unwrap_or(Err(ImageReadError::Unavailable));
        s.finish_image(result)
    }

    fn set_status_item(&self, item: Option<&StatusItem>) {
        self.lock().status_item = item.cloned();
    }

    fn activate_window(&self) {
        self.lock().window_visible = true;
    }

    fn hide_window(&self) {
        self.lock().window_visible = false;
    }

    fn open_settings_window(&self, argument: Option<&str>) {
        self.lock()
            .settings_opened
            .push(argument.map(str::to_owned));
    }

    fn close_secondary_windows(&self) {
        self.lock().secondary_closed += 1;
    }

    fn request_application_termination(&self) {
        self.lock().termination_requested = true;
    }

    fn open_url(&self, url: &str) -> bool {
        let allowed = url.split_once("://").is_some_and(|(scheme, location)| {
            !location.is_empty()
                && (scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
        });
        if allowed {
            self.lock().opened_url = Some(url.to_owned());
        }
        allowed
    }

    fn open_web_auth(
        &self,
        auth_url: &str,
        callback_scheme: &str,
    ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
        let mut s = self.lock();
        s.web_auth_requests
            .push((auth_url.to_owned(), callback_scheme.to_owned()));
        let injected = s.next_system_error.take();
        let result = s
            .next_web_auth
            .take()
            .unwrap_or(Err(WebAuthError::Unsupported));
        match result {
            Ok(url) => Ok(Zeroizing::new(url)),
            Err(error) => Err(PlatformFailure::with_system_error(error, injected)),
        }
    }

    fn reveal_in_file_manager(&self, reference: &str) {
        let mut s = self.lock();
        if let Ok(path) = s.path_for(reference).map(str::to_owned)
            && s.files.contains_key(&path)
        {
            s.revealed.push(path);
        }
    }
}
