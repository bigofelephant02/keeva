use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

use keelune_platform::{
    BiometricMethod, CreatedFile, FileError, FileIdentity, FileRead, FileSelection, KeychainError,
    KeychainPolicy, MenuItemState, Platform, SaveGrant,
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

#[derive(Default)]
pub struct FakePlatform {
    files: BTreeMap<String, File>,
    directories: BTreeSet<String>,
    references: BTreeMap<String, String>,
    handles: BTreeMap<String, String>,
    save_grants: BTreeMap<String, String>,
    keychain: BTreeMap<String, Zeroizing<Vec<u8>>>,
    clipboard: Option<Clipboard>,
    next_id: u64,
    pub next_open: Option<String>,
    pub next_save: Option<String>,
    /// The next write that modifies a file reports an uncertain outcome.
    pub write_uncertain: bool,
    pub last_prompt: Option<String>,
    pub menu_items: Vec<MenuItemState>,
    pub termination_requested: bool,
    pub opened_url: Option<String>,
    pub revealed: Vec<String>,
}

impl FakePlatform {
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
        self.keychain.clear();
    }

    pub fn clipboard(&self) -> Option<(&str, bool)> {
        let clipboard = self.clipboard.as_ref()?;
        Some((clipboard.text.as_str(), clipboard.concealed))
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

    fn select_file(&mut self, path: String) -> Result<FileSelection, FileError> {
        let writable = self.file_at(&path)?.writable;
        let (display_name, directory) = file_labels(&path);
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

fn file_labels(path: &str) -> (String, Option<String>) {
    let path = Path::new(path);
    let display_name = path
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or_default()
        .to_owned();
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
        &mut self,
        extensions: &[String],
    ) -> Result<Option<FileSelection>, FileError> {
        let Some(path) = self.next_open.take() else {
            return Ok(None);
        };
        self.file_at(&path)?;
        if !matches_extension(&path, extensions) {
            return Ok(None);
        }
        self.select_file(path).map(Some)
    }

    fn pick_save_file(
        &mut self,
        _suggested_name: &str,
        extensions: &[String],
    ) -> Result<Option<SaveGrant>, FileError> {
        let Some(path) = self.next_save.take() else {
            return Ok(None);
        };
        if !matches_extension(&path, extensions) {
            return Ok(None);
        }
        let (display_name, directory) = file_labels(&path);
        let token = self.id("save-grant");
        self.save_grants.insert(token.clone(), path);
        Ok(Some(SaveGrant {
            token,
            display_name,
            directory,
        }))
    }

    fn application_support_directory(&mut self) -> Result<String, FileError> {
        Ok("/fixture/support".to_owned())
    }

    fn create_reference(&mut self, handle: &str) -> Result<FileSelection, FileError> {
        let path = self
            .handles
            .remove(handle)
            .ok_or(FileError::InvalidReference)?;
        self.select_file(path)
    }

    fn release_reference(&mut self, reference: &str) {
        self.references.remove(reference);
    }

    fn discard_handle(&mut self, handle: &str) {
        self.handles.remove(handle);
    }

    fn read_file(&mut self, reference: &str, max_bytes: u64) -> Result<FileRead, FileError> {
        let file = self.file_at(self.path_for(reference)?)?;
        if file.bytes.len() as u64 > max_bytes {
            return Err(FileError::TooLarge);
        }
        Ok(FileRead {
            bytes: file.bytes.clone(),
            identity: Some(file.identity.clone()),
            writable: Some(file.writable),
        })
    }

    fn atomic_replace(
        &mut self,
        reference: &str,
        bytes: &[u8],
    ) -> Result<Option<FileIdentity>, FileError> {
        let path = self.path_for(reference)?;
        if !self.file_at(path)?.writable {
            return Err(FileError::PermissionDenied);
        }
        let identity = self.insert_file(path.to_owned(), bytes, true);
        self.write_result()?;
        Ok(Some(identity))
    }

    fn write_new_file(&mut self, grant: &str, bytes: &[u8]) -> Result<CreatedFile, FileError> {
        let path = self
            .save_grants
            .remove(grant)
            .ok_or(FileError::InvalidReference)?;
        if self.files.contains_key(&path) || self.directories.contains(&path) {
            return Err(FileError::AlreadyExists);
        }
        let identity = self.insert_file(path.clone(), bytes, true);
        self.write_result()?;
        let (display_name, directory) = file_labels(&path);
        Ok(CreatedFile {
            reference: self.new_reference(path),
            display_name,
            directory,
            identity: Some(identity),
        })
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
        match policy {
            KeychainPolicy::BiometryCurrentSet => {
                self.keychain
                    .insert(account.to_owned(), Zeroizing::new(bytes.to_vec()));
            }
        }
        Ok(())
    }

    fn keychain_get(
        &mut self,
        account: &str,
        prompt: &str,
    ) -> Result<Zeroizing<Vec<u8>>, KeychainError> {
        self.last_prompt = Some(prompt.to_owned());
        self.keychain
            .get(account)
            .cloned()
            .ok_or(KeychainError::NotFound)
    }

    fn keychain_delete(&mut self, account: &str) -> Result<(), KeychainError> {
        self.keychain.remove(account);
        Ok(())
    }

    fn keychain_list(&mut self) -> Result<Vec<String>, KeychainError> {
        Ok(self.keychain.keys().cloned().collect())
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

    fn clipboard_clear_if_token(&mut self, token: &str) -> bool {
        if self
            .clipboard
            .as_ref()
            .is_some_and(|clipboard| clipboard.token == token)
        {
            self.clipboard = None;
            true
        } else {
            false
        }
    }

    fn set_menu_items(&mut self, items: &[MenuItemState]) {
        self.menu_items = items.to_vec();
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

    fn reveal_in_file_manager(&mut self, reference: &str) {
        if let Ok(path) = self.path_for(reference)
            && self.files.contains_key(path)
        {
            self.revealed.push(path.to_owned());
        }
    }
}
