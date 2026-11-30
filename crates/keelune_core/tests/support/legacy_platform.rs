//! Test-only adapter for Core regression flows.

use std::collections::{BTreeSet, HashMap};
use std::fs::File;
use std::io::{Seek, Write};

use keelune_core::{
    Core, Effect, Event, FileError, FileIdentity, FileRequest, FileResult, FileSelection,
    KeychainError, KeychainPolicy, Outcome, Reply,
};

/// 选中文件：不透明引用与显示路径。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Picked {
    pub reference: String,
    pub path: String,
    /// 选中时系统报告的文件可写性（§2.2 只读标记）。
    writable: bool,
}

impl From<Picked> for FileSelection {
    fn from(pick: Picked) -> Self {
        let path = std::path::Path::new(&pick.path);
        Self {
            file_name: path
                .file_name()
                .map(|name| name.to_string_lossy().into_owned())
                .unwrap_or_default(),
            directory: path.parent().map(|p| p.to_string_lossy().into_owned()),
            reference: pick.reference,
            writable: Some(pick.writable),
        }
    }
}

fn open_file_result(platform: &mut FakePlatform, lease: &str) -> FileResult {
    platform
        .open_fd(lease)
        .and_then(|opened| {
            let identity = platform.file_identity(&opened)?;
            Ok(FileResult::Opened {
                file: opened.into(),
                identity,
            })
        })
        .unwrap_or_else(FileResult::Failed)
}

/// 通用宿主执行器：执行效果，把结果与原 token 交回 Core，直到没有新效果。
/// 返回途中全部事件，以及最后一次请求的唤醒时刻。不比较 token、不决定业务。
pub fn drive(
    core: &Core,
    platform: &mut FakePlatform,
    reply: Reply,
    now_ms: u64,
) -> (Vec<Event>, Option<u64>) {
    let mut events = vec![];
    let mut wake = None;
    let mut queue = vec![reply];
    while let Some(reply) = queue.pop() {
        events.extend(reply.events);
        for effect in reply.effects {
            match effect {
                Effect::Access { token, request } => {
                    let result = match request {
                        FileRequest::PickOpenFile { extensions } => {
                            let filters = extensions.iter().map(String::as_str).collect::<Vec<_>>();
                            FileResult::Selected(platform.pick_open_file(&filters).map(Into::into))
                        }
                        FileRequest::CreateReference { .. } => {
                            unreachable!("file drops are not part of these Core flows")
                        }
                        FileRequest::BeginAccess { reference } => {
                            match platform.begin_access(&reference) {
                                Ok(lease) => FileResult::Lease(lease),
                                Err(error) => FileResult::Failed(error),
                            }
                        }
                        FileRequest::OpenFile { lease } => open_file_result(platform, &lease),
                    };
                    queue.push(core.report(Outcome::Access { token, result }, now_ms));
                }
                Effect::BiometricCapability { token } => queue.push(core.report(
                    Outcome::BiometricCapability {
                        token,
                        method: platform.biometric_capability(),
                    },
                    now_ms,
                )),
                Effect::EndAccess { lease } => platform.end_access(&lease),
                Effect::ContinueSave(_) => {
                    unreachable!("conditional save is not part of these Core flows")
                }
                Effect::ReleaseDrop { .. } => {
                    unreachable!("file drops are not part of these Core flows")
                }
                Effect::ClipboardWrite { token } => {
                    let Some(text) = core.claim_clipboard(token) else {
                        continue;
                    };
                    let owner = platform.clipboard_write(text.as_str());
                    queue.push(core.report(Outcome::ClipboardWritten { token, owner }, now_ms));
                }
                Effect::ClipboardClearIfOwner { owner } => {
                    platform.clipboard_clear_if_owner(&owner);
                }
                Effect::ReleaseReference { reference } => platform.release_reference(&reference),
                Effect::PickNewFile { .. }
                | Effect::StageNewFile { .. }
                | Effect::PublishNewFile { .. }
                | Effect::DiscardNewFile { .. } => {
                    unreachable!("export is not part of these Core flows")
                }
                Effect::OpenUrl { token } => {
                    if let Some(url) = core.claim_open_url(token) {
                        let opened = platform.open_url(&url);
                        queue.push(core.report(Outcome::UrlOpened { token, opened }, now_ms));
                    }
                }
                Effect::RevealInFileManager { reference } => {
                    // 无回执：失败如实被忽略，Rust 不依赖结果。
                    let _ = platform.reveal_in_file_manager(&reference);
                }
                Effect::WriteFile {
                    reference,
                    bytes,
                    token,
                } => {
                    let result = platform.atomic_replace(&reference, &bytes);
                    queue.push(core.report(Outcome::FileWritten { token, result }, now_ms));
                }
                Effect::WakeAt { at_ms } => wake = Some(at_ms),
                Effect::KeychainPut {
                    account,
                    policy,
                    secret: bytes,
                    token,
                } => {
                    let result = platform.keychain_put(&account, &bytes, policy);
                    queue.push(core.report(Outcome::KeychainStored { token, result }, now_ms));
                }
                Effect::KeychainGet { account, token } => {
                    let result = platform.keychain_get(&account).map(zeroize::Zeroizing::new);
                    queue.push(core.report(Outcome::KeychainRead { token, result }, now_ms));
                }
                Effect::KeychainDelete { account } => {
                    if let Err(error) = platform.keychain_delete(&account) {
                        queue.push(
                            core.report(Outcome::KeychainDeleteFailed { account, error }, now_ms),
                        );
                    }
                }
                Effect::KeychainList { token } => {
                    let outcome = match platform.keychain_list() {
                        Ok(accounts) => Outcome::KeychainListed { token, accounts },
                        Err(error) => Outcome::KeychainListFailed { token, error },
                    };
                    queue.push(core.report(outcome, now_ms));
                }
            }
        }
    }
    (events, wake)
}

/// 模拟回归测试使用的系统操作。
#[derive(Default)]
pub struct FakePlatform {
    leases: HashMap<String, String>,
    pub identities: HashMap<String, FileIdentity>,
    pub list_error: Option<KeychainError>,
    /// 为 Some 时 keychain_delete 返回该错误，不删除。
    pub delete_error: Option<KeychainError>,
    /// 路径 → 文件字节。
    pub files: HashMap<String, Vec<u8>>,
    /// 下一次 pick_open_file 返回的路径。
    pub next_pick: Option<String>,
    /// 未释放的引用 → 路径。
    pub references: HashMap<String, String>,
    pub released: BTreeSet<String>,
    clipboard: Option<(String, String)>,
    pub opened_url: Option<String>,
    /// 为 true 时 atomic_replace 返回 PermissionDenied，不写入。
    pub fail_writes: bool,
    /// 系统报告为不可写的路径。
    pub read_only: BTreeSet<String>,
    /// 已在文件管理器中显示的路径，按调用顺序。
    pub revealed: Vec<String>,
    /// account → 条目字节。
    pub keychain: std::collections::BTreeMap<String, Vec<u8>>,
    /// 下一次 keychain_get 的验证结果（取消、不可用等）；None 表示验证通过。
    pub next_auth_error: Option<KeychainError>,
    next_id: u64,
}

impl FakePlatform {
    /// 模拟增删指纹：biometryCurrentSet 条目全部失效。
    pub fn change_biometry(&mut self) {
        self.keychain.clear();
    }

    pub fn clipboard_text(&self) -> Option<&str> {
        self.clipboard.as_ref().map(|(_, t)| t.as_str())
    }

    fn id(&mut self, prefix: &str) -> String {
        self.next_id += 1;
        format!("{prefix}-{}", self.next_id)
    }

    fn grant_location(&mut self, prefix: &str, path: &str) -> String {
        let reference = self.id(prefix);
        self.references.insert(reference.clone(), path.into());
        reference
    }

    fn pick_open_file(&mut self, allowed_extensions: &[&str]) -> Option<Picked> {
        let path = self.next_pick.take()?;
        if !allowed_extensions.is_empty()
            && !allowed_extensions
                .iter()
                .any(|e| path.ends_with(&format!(".{e}")))
        {
            return None;
        }
        let reference = self.grant_location("ref", &path);
        let writable = !self.read_only.contains(&path);
        Some(Picked {
            reference,
            path,
            writable,
        })
    }

    fn begin_access(&mut self, reference: &str) -> Result<String, FileError> {
        let path = self
            .references
            .get(reference)
            .cloned()
            .ok_or(FileError::NotFound)?;
        let lease = self.id("lease");
        self.leases.insert(lease.clone(), path);
        Ok(lease)
    }
    fn end_access(&mut self, lease: &str) {
        assert!(
            self.leases.remove(lease).is_some(),
            "unknown or already released lease"
        );
    }
    fn open_fd(&mut self, lease: &str) -> Result<FakeOpenFile, FileError> {
        let path = self.leases.get(lease).ok_or(FileError::NotFound)?.clone();
        let bytes = self.files.get(&path).ok_or(FileError::NotFound)?;
        let mut file = tempfile::tempfile().map_err(|_| FileError::Io)?;
        file.write_all(bytes)
            .and_then(|()| file.rewind())
            .map_err(|_| FileError::Io)?;
        if !self.identities.contains_key(&path) {
            let value = self.id("object");
            self.identities.insert(
                path.clone(),
                FileIdentity {
                    scope: "fixture".into(),
                    value,
                },
            );
        }
        Ok(FakeOpenFile {
            file,
            identity: self.identities[&path].clone(),
        })
    }

    fn file_identity(&self, opened: &FakeOpenFile) -> Result<Option<FileIdentity>, FileError> {
        Ok(Some(opened.identity.clone()))
    }

    fn release_reference(&mut self, reference: &str) {
        self.references.remove(reference);
        self.released.insert(reference.to_owned());
    }

    pub fn pick_save_file(&mut self, _suggested_name: &str) -> Option<Picked> {
        let path = self.next_pick.take()?;
        let reference = self.grant_location("ref", &path);
        Some(Picked {
            reference,
            path,
            writable: true,
        })
    }

    fn atomic_replace(&mut self, reference: &str, bytes: &[u8]) -> Result<(), FileError> {
        if self.fail_writes {
            return Err(FileError::PermissionDenied);
        }
        let path = self
            .references
            .get(reference)
            .ok_or(FileError::PermissionDenied)?
            .clone();
        self.files.insert(path, bytes.to_vec());
        Ok(())
    }

    pub fn clipboard_write(&mut self, text: &str) -> Option<String> {
        let owner = self.id("clip");
        self.clipboard = Some((owner.clone(), text.to_owned()));
        Some(owner)
    }

    fn clipboard_clear_if_owner(&mut self, owner: &str) -> bool {
        if self.clipboard.as_ref().is_some_and(|(o, _)| o == owner) {
            self.clipboard = None;
            return true;
        }
        false
    }

    fn open_url(&mut self, url: &str) -> bool {
        self.opened_url = Some(url.to_owned());
        true
    }

    fn reveal_in_file_manager(&mut self, reference: &str) -> Result<(), FileError> {
        let path = self.references.get(reference).ok_or(FileError::NotFound)?;
        self.revealed.push(path.clone());
        Ok(())
    }

    fn keychain_put(
        &mut self,
        account: &str,
        bytes: &[u8],
        _policy: KeychainPolicy,
    ) -> Result<(), KeychainError> {
        self.keychain.insert(account.to_owned(), bytes.to_vec());
        Ok(())
    }

    fn keychain_get(&mut self, account: &str) -> Result<Vec<u8>, KeychainError> {
        if let Some(e) = self.next_auth_error.take() {
            return Err(e);
        }
        self.keychain
            .get(account)
            .cloned()
            .ok_or(KeychainError::NotFound)
    }

    fn keychain_delete(&mut self, account: &str) -> Result<(), KeychainError> {
        if let Some(error) = self.delete_error {
            return Err(error);
        }
        self.keychain.remove(account);
        Ok(())
    }

    fn biometric_capability(&self) -> Option<keelune_core::BiometricMethod> {
        Some(keelune_core::BiometricMethod::TouchId)
    }
    fn keychain_list(&mut self) -> Result<Vec<String>, KeychainError> {
        if let Some(error) = self.list_error {
            return Err(error);
        }
        Ok(self.keychain.keys().cloned().collect())
    }
}

struct FakeOpenFile {
    file: File,
    identity: FileIdentity,
}

impl From<FakeOpenFile> for File {
    fn from(opened: FakeOpenFile) -> Self {
        opened.file
    }
}
