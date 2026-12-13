use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

use keelune_platform::{
    BiometricMethod, ClipboardClearResult, CreatedFile, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, Platform, SaveGrant, StatusItem,
    SystemErrorDetail, WebAuthError,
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
pub struct FakePlatform {
    files: BTreeMap<String, File>,
    directories: BTreeSet<String>,
    references: BTreeMap<String, String>,
    handles: BTreeMap<String, String>,
    listeners: BTreeSet<String>,
    connections: BTreeMap<String, String>,
    pub sent_frames: Vec<(String, Zeroizing<Vec<u8>>)>,
    save_grants: BTreeMap<String, String>,
    keychain: BTreeMap<String, Zeroizing<Vec<u8>>>,
    biometric_accounts: BTreeSet<String>,
    clipboard: Option<Clipboard>,
    next_id: u64,
    pub next_open: Option<String>,
    pub next_save: Option<String>,
    /// When true, `FakePlatform` omits system display names on open, drop, and create receipts.
    pub omit_display_name: bool,
    /// The next write that modifies a file reports an uncertain outcome.
    pub write_uncertain: bool,
    pub last_interactive: Option<bool>,
    pub status_item: Option<StatusItem>,
    pub window_visible: bool,
    pub termination_requested: bool,
    pub opened_url: Option<String>,
    pub next_web_auth: Option<Result<String, WebAuthError>>,
    pub web_auth_requests: Vec<(String, String)>,
    pub revealed: Vec<String>,
    pub next_file_failure: Option<FileFailure>,
    pub next_keychain_failure: Option<KeychainFailure>,
    pub fail_next_clipboard_clear: bool,
    pub next_clipboard_image: Option<Result<Vec<u8>, ImageReadError>>,
    pub next_screen_image: Option<Result<Vec<u8>, ImageReadError>>,
    pub next_photo_image: Option<Result<Vec<u8>, ImageReadError>>,
    pub next_camera_image: Option<Result<Vec<u8>, ImageReadError>>,
    pub clipboard_image_requests: Vec<(u32, u64)>,
    pub screen_image_requests: Vec<(Option<u32>, bool, u32, u64)>,
    pub photo_image_requests: Vec<(u32, u64)>,
    pub camera_image_requests: Vec<(u32, u64)>,
    pub next_system_error: Option<SystemErrorDetail>,
    last_system_error: Option<SystemErrorDetail>,
}

impl FakePlatform {
    pub fn inject_raw_system_error(&mut self, domain: &str, code: i32) {
        self.next_system_error = SystemErrorDetail::from_whitelisted(domain, code);
    }

    pub fn inject_file_failure(&mut self, kind: FileError, domain: &str, code: i32) {
        self.next_file_failure = Some(FileFailure::with_whitelisted(kind, domain, code));
    }

    pub fn inject_keychain_failure(&mut self, kind: KeychainError, domain: &str, code: i32) {
        self.next_keychain_failure = Some(KeychainFailure::with_whitelisted(kind, domain, code));
    }

    fn take_injected_file_failure(&mut self) -> Result<(), FileError> {
        if let Some(failure) = self.next_file_failure.take() {
            self.last_system_error = failure.system;
            Err(failure.kind)
        } else {
            Ok(())
        }
    }

    fn take_injected_keychain_failure(&mut self) -> Result<(), KeychainError> {
        if let Some(failure) = self.next_keychain_failure.take() {
            self.last_system_error = failure.system;
            Err(failure.kind)
        } else {
            Ok(())
        }
    }

    fn finish_file<T>(&mut self, result: Result<T, FileError>) -> Result<T, FileError> {
        if result.is_err() {
            if let Some(detail) = self.next_system_error.take() {
                self.last_system_error = Some(detail);
            }
        } else {
            self.next_system_error = None;
            self.last_system_error = None;
        }
        result
    }

    fn finish_keychain<T>(&mut self, result: Result<T, KeychainError>) -> Result<T, KeychainError> {
        if result.is_err() {
            if let Some(detail) = self.next_system_error.take() {
                self.last_system_error = Some(detail);
            }
        } else {
            self.next_system_error = None;
            self.last_system_error = None;
        }
        result
    }
    fn finish_image(
        &mut self,
        result: Result<Vec<u8>, ImageReadError>,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
        // Inject details on success too, so the dispatcher must reject stray OS detail.
        self.last_system_error = self.next_system_error.take();
        result.map(Zeroizing::new)
    }

    pub fn add_file(&mut self, path: &str, bytes: &[u8], writable: bool) {
        self.directories.remove(path);
        self.insert_file(path.to_owned(), bytes, writable);
    }

    pub fn add_directory(&mut self, path: &str) {
        self.files.remove(path);
        self.directories.insert(path.to_owned());
    }

    pub fn drop_handle(&mut self, path: &str) -> String {
        let handle = self.id("handle");
        self.handles.insert(handle.clone(), path.to_owned());
        handle
    }

    pub fn change_biometry(&mut self) {
        for account in std::mem::take(&mut self.biometric_accounts) {
            self.keychain.remove(&account);
        }
    }

    pub fn clipboard(&self) -> Option<(&str, bool)> {
        let clipboard = self.clipboard.as_ref()?;
        Some((clipboard.text.as_str(), clipboard.concealed))
    }

    fn file_operation<T>(
        &mut self,
        operation: impl FnOnce(&mut Self) -> Result<T, FileError>,
    ) -> Result<T, FileError> {
        let result = self
            .take_injected_file_failure()
            .and_then(|()| operation(self));
        self.finish_file(result)
    }

    pub fn connect(&mut self, endpoint: &str) -> Result<String, FileError> {
        if !self.listeners.contains(endpoint) {
            return Err(FileError::NotFound);
        }
        let id = self.id("connection");
        self.connections.insert(id.clone(), endpoint.to_owned());
        Ok(id)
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

fn validate_name(name: &str) -> Result<(), FileError> {
    if name.is_empty() || matches!(name, "." | "..") || name.contains(['/', '\\', '\0']) {
        Err(FileError::InvalidReference)
    } else {
        Ok(())
    }
}

impl Platform for FakePlatform {
    fn local_ipc_listen(&mut self, endpoint: &str) -> Result<(), FileError> {
        self.file_operation(|host| {
            validate_name(endpoint)?;
            if !host.listeners.insert(endpoint.to_owned()) {
                return Err(FileError::AlreadyExists);
            }
            Ok(())
        })
    }

    fn local_ipc_stop(&mut self, endpoint: &str) -> Result<(), FileError> {
        self.file_operation(|host| {
            if !host.listeners.remove(endpoint) {
                return Err(FileError::NotFound);
            }
            host.connections.retain(|_, address| address != endpoint);
            Ok(())
        })
    }

    fn local_ipc_send(&mut self, connection_id: &str, bytes: &[u8]) -> Result<(), FileError> {
        self.file_operation(|host| {
            if !host.connections.contains_key(connection_id) {
                return Err(FileError::NotFound);
            }
            host.sent_frames
                .push((connection_id.to_owned(), Zeroizing::new(bytes.to_vec())));
            Ok(())
        })
    }

    fn local_ipc_close(&mut self, connection_id: &str) -> Result<(), FileError> {
        self.file_operation(|host| {
            host.connections
                .remove(connection_id)
                .ok_or(FileError::NotFound)?;
            Ok(())
        })
    }

    fn pick_open_file(
        &mut self,
        extensions: &[String],
    ) -> Result<Option<FileSelection>, FileError> {
        let result = (|| {
            self.take_injected_file_failure()?;
            let Some(path) = self.next_open.take() else {
                return Ok(None);
            };
            self.file_at(&path)?;
            if !matches_extension(&path, extensions) {
                return Ok(None);
            }
            self.select_file(path).map(Some)
        })();
        self.finish_file(result)
    }

    fn pick_save_file(
        &mut self,
        _suggested_name: &str,
        extensions: &[String],
    ) -> Result<Option<SaveGrant>, FileError> {
        let result = (|| {
            self.take_injected_file_failure()?;
            let Some(path) = self.next_save.take() else {
                return Ok(None);
            };
            if !matches_extension(&path, extensions) {
                return Ok(None);
            }
            let (display_name, directory) = self.labels_for(&path);
            let token = self.id("save-grant");
            self.save_grants.insert(token.clone(), path);
            Ok(Some(SaveGrant {
                token,
                display_name,
                directory,
                destination_identity: None,
            }))
        })();
        self.finish_file(result)
    }

    fn application_support_directory(&mut self) -> Result<String, FileError> {
        Ok("/fixture/support".to_owned())
    }

    fn create_reference(&mut self, handle: &str) -> Result<FileSelection, FileError> {
        let result = (|| {
            self.take_injected_file_failure()?;
            let path = self
                .handles
                .remove(handle)
                .ok_or(FileError::InvalidReference)?;
            self.select_file(path)
        })();
        self.finish_file(result)
    }

    fn release_reference(&mut self, reference: &str) {
        self.references.remove(reference);
    }

    fn discard_handle(&mut self, handle: &str) {
        self.handles.remove(handle);
    }

    fn read_file(&mut self, reference: &str, max_bytes: u64) -> Result<FileRead, FileError> {
        let result = (|| {
            self.take_injected_file_failure()?;
            let file = self.file_at(self.path_for(reference)?)?;
            if file.bytes.len() as u64 > max_bytes {
                return Err(FileError::TooLarge);
            }
            Ok(FileRead {
                bytes: file.bytes.clone(),
                identity: Some(file.identity.clone()),
                writable: Some(file.writable),
            })
        })();
        self.finish_file(result)
    }

    fn atomic_replace(
        &mut self,
        reference: &str,
        bytes: &[u8],
    ) -> Result<Option<FileIdentity>, FileError> {
        let result = (|| {
            self.take_injected_file_failure()?;
            let path = self.path_for(reference)?.to_owned();
            if !self.file_at(&path)?.writable {
                return Err(FileError::PermissionDenied);
            }
            let identity = self.insert_file(path, bytes, true);
            self.write_result()?;
            Ok(Some(identity))
        })();
        self.finish_file(result)
    }

    fn write_new_file(&mut self, grant: &str, bytes: &[u8]) -> Result<CreatedFile, FileError> {
        let result = (|| {
            self.take_injected_file_failure()?;
            let path = self
                .save_grants
                .remove(grant)
                .ok_or(FileError::InvalidReference)?;
            if self.files.contains_key(&path) || self.directories.contains(&path) {
                return Err(FileError::AlreadyExists);
            }
            let identity = self.insert_file(path.clone(), bytes, true);
            self.write_result()?;
            let (display_name, directory) = self.labels_for(&path);
            Ok(CreatedFile {
                reference: self.new_reference(path),
                display_name,
                directory,
                identity: Some(identity),
            })
        })();
        self.finish_file(result)
    }

    fn discard_save_grant(&mut self, grant: &str) {
        self.save_grants.remove(grant);
    }

    fn keychain_put(
        &mut self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
    ) -> Result<(), KeychainError> {
        let result = (|| {
            self.take_injected_keychain_failure()?;
            match policy {
                KeychainPolicy::BiometryCurrentSet | KeychainPolicy::WindowsHello => {
                    self.biometric_accounts.insert(account.to_owned());
                }
                KeychainPolicy::WhenUnlockedThisDeviceOnly => {
                    self.biometric_accounts.remove(account);
                }
            }
            self.keychain
                .insert(account.to_owned(), Zeroizing::new(bytes.to_vec()));
            Ok(())
        })();
        self.finish_keychain(result)
    }

    fn keychain_get(
        &mut self,
        account: &str,
        interactive: bool,
    ) -> Result<Zeroizing<Vec<u8>>, KeychainError> {
        self.last_interactive = Some(interactive);
        let result = (|| {
            self.take_injected_keychain_failure()?;
            self.keychain
                .get(account)
                .cloned()
                .ok_or(KeychainError::NotFound)
        })();
        self.finish_keychain(result)
    }

    fn keychain_delete(&mut self, account: &str) -> Result<(), KeychainError> {
        let result = (|| {
            self.take_injected_keychain_failure()?;
            self.keychain.remove(account);
            self.biometric_accounts.remove(account);
            Ok(())
        })();
        self.finish_keychain(result)
    }

    fn keychain_list(&mut self) -> Result<Vec<String>, KeychainError> {
        let result = (|| {
            self.take_injected_keychain_failure()?;
            Ok(self.keychain.keys().cloned().collect())
        })();
        self.finish_keychain(result)
    }

    fn biometric_capability(&mut self) -> Option<BiometricMethod> {
        Some(BiometricMethod::TouchId)
    }

    fn clipboard_write(&mut self, text: &str, concealed: bool) -> Option<String> {
        let token = self.id("clipboard");
        self.clipboard = Some(Clipboard {
            token: token.clone(),
            text: Zeroizing::new(text.to_owned()),
            concealed,
        });
        Some(token)
    }

    fn clipboard_clear_if_token(&mut self, token: &str) -> ClipboardClearResult {
        if std::mem::take(&mut self.fail_next_clipboard_clear) {
            self.last_system_error = self.next_system_error.take();
            return ClipboardClearResult::Failed;
        }
        if self
            .clipboard
            .as_ref()
            .is_some_and(|clipboard| clipboard.token == token)
        {
            self.clipboard = None;
            ClipboardClearResult::Cleared
        } else {
            ClipboardClearResult::OwnerChanged
        }
    }

    fn clipboard_read_image(
        &mut self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
        self.clipboard_image_requests.push((max_edge_px, max_bytes));
        let result = self
            .next_clipboard_image
            .take()
            .unwrap_or(Err(ImageReadError::Empty));
        self.finish_image(result)
    }

    fn capture_screen_image(
        &mut self,
        display_id: Option<u32>,
        exclude_self: bool,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
        self.screen_image_requests
            .push((display_id, exclude_self, max_edge_px, max_bytes));
        let result = self
            .next_screen_image
            .take()
            .unwrap_or(Err(ImageReadError::Unavailable));
        self.finish_image(result)
    }

    fn pick_photo_image(
        &mut self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
        self.photo_image_requests.push((max_edge_px, max_bytes));
        let result = self
            .next_photo_image
            .take()
            .unwrap_or(Err(ImageReadError::Cancelled));
        self.finish_image(result)
    }

    fn capture_camera_image(
        &mut self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> Result<Zeroizing<Vec<u8>>, ImageReadError> {
        self.camera_image_requests.push((max_edge_px, max_bytes));
        let result = self
            .next_camera_image
            .take()
            .unwrap_or(Err(ImageReadError::Unavailable));
        self.finish_image(result)
    }

    fn set_status_item(&mut self, item: Option<&StatusItem>) {
        self.status_item = item.cloned();
    }

    fn activate_window(&mut self) {
        self.window_visible = true;
    }

    fn hide_window(&mut self) {
        self.window_visible = false;
    }

    fn request_application_termination(&mut self) {
        self.termination_requested = true;
    }

    fn open_url(&mut self, url: &str) -> bool {
        let allowed = url.split_once("://").is_some_and(|(scheme, location)| {
            !location.is_empty()
                && (scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
        });
        if allowed {
            self.opened_url = Some(url.to_owned());
        }
        allowed
    }

    fn open_web_auth(
        &mut self,
        auth_url: &str,
        callback_scheme: &str,
    ) -> Result<Zeroizing<String>, WebAuthError> {
        self.web_auth_requests
            .push((auth_url.to_owned(), callback_scheme.to_owned()));
        // Include stray success detail to verify dispatcher rejection.
        self.last_system_error = self.next_system_error.take();
        self.next_web_auth
            .take()
            .unwrap_or(Err(WebAuthError::Unsupported))
            .map(Zeroizing::new)
    }

    fn reveal_in_file_manager(&mut self, reference: &str) {
        if let Ok(path) = self.path_for(reference)
            && self.files.contains_key(path)
        {
            self.revealed.push(path.to_owned());
        }
    }

    fn take_system_error(&mut self) -> Option<SystemErrorDetail> {
        self.last_system_error.take()
    }
}
