//! 平台原子能力清单（docs/dev/architecture.md「能力清单」）、`Platform` trait、
//! 通用执行器 [`drive`] 与只实现清单的 [`FakePlatform`]。
//! 只用系统名词；实现只持有系统句柄并如实返回结果。仅供测试与新平台对照。

use std::collections::{BTreeSet, HashMap};
use std::fs::File;
use std::io::{Seek, Write};

use keelune_core::{
    Core, Effect, Event, FileError, FileIdentity, FileRequest, FileResult, FileSelection,
    KeychainError, KeychainPolicy, Outcome, OutputError, Reply,
};

mod conditional;
pub use conditional::{ConditionalFilePlatform, drive_save, run_save_effect};

/// 原子操作的通道名称。平台可明确回报不支持。
pub const CAPABILITIES: &[&str] = &[
    "pickOpenFile",
    "createReference",
    "beginAccess",
    "endAccess",
    "openFd",
    "fileIdentity",
    "closeFd",
    "discardHandle",
    "resolveReference",
    "releaseReference",
    "applicationSupportDirectory",
    "clipboardWrite",
    "clipboardClearIfOwner",
    "pickSaveFile",
    "atomicReplace",
    "openURL",
    "pickNewFile",
    "stageNewFile",
    "publishNewFile",
    "discardNewFile",
    "planSiblingStage",
    "stageSiblingFile",
    "inspectSiblingStage",
    "discardSiblingStage",
    "publishFileIfUnchanged",
    "revealInFileManager",
    "keychainPut",
    "keychainGet",
    "keychainDelete",
    "keychainList",
    "biometricCapability",
    "openWindow",
    "stateChanged",
    "setMenuItems",
    "requestApplicationTermination",
];

/// 选中文件：不透明引用与显示路径。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Picked {
    pub reference: String,
    pub path: String,
    /// 选中时系统报告的文件可写性（§2.2 只读标记）。
    pub writable: bool,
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

/// 平台原子能力。每个方法一次系统操作，如实返回。
pub trait Platform {
    type OpenFile: Into<File>;
    fn pick_open_file(&mut self, allowed_extensions: &[&str]) -> Option<Picked>;
    fn create_reference(&mut self, handle: &str) -> Result<Picked, FileError>;
    fn discard_handle(&mut self, handle: &str);
    fn begin_access(&mut self, reference: &str) -> Result<String, FileError>;
    fn end_access(&mut self, lease: &str);
    fn open_fd(&mut self, lease: &str) -> Result<Self::OpenFile, FileError>;
    fn file_identity(&self, opened: &Self::OpenFile) -> Result<Option<FileIdentity>, FileError>;
    /// 返回当前路径与是否过期。
    fn resolve_reference(&mut self, reference: &str) -> Result<(String, bool), FileError>;
    fn release_reference(&mut self, reference: &str);
    /// 系统保存面板；返回新签发的可写引用。取消为 None。
    fn pick_save_file(&mut self, suggested_name: &str) -> Option<Picked>;
    /// 先写同目录临时文件并 sync，再原子替换目标。
    fn atomic_replace(&mut self, reference: &str, bytes: &[u8]) -> Result<(), FileError>;
    /// 返回系统剪贴板所有权标识；失败为 None。
    fn clipboard_write(&mut self, text: &str) -> Option<String>;
    fn clipboard_clear_if_owner(&mut self, owner: &str) -> bool;
    fn pick_new_file(&mut self, name: &str) -> Result<Option<String>, OutputError>;
    fn stage_new_file(&mut self, reference: &str, bytes: &[u8]) -> Result<(), OutputError>;
    fn publish_new_file(&mut self, reference: &str) -> Result<(), OutputError>;
    fn discard_new_file(&mut self, reference: &str);
    /// 将 URL 交给系统打开，返回系统是否受理。
    fn open_url(&mut self, url: &str) -> bool;
    /// 在系统文件管理器中显示并选中文件。
    fn reveal_in_file_manager(&mut self, reference: &str) -> Result<(), FileError>;
    /// 写入本机 Keychain，访问策略由调用方指定，同 account 覆盖。
    fn keychain_put(
        &mut self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
    ) -> Result<(), KeychainError>;
    /// 读取；系统按访问策略要求生物识别。
    fn keychain_get(&mut self, account: &str) -> Result<Vec<u8>, KeychainError>;
    /// 删除；不存在也算成功。失败如实返回，不重试。
    fn keychain_delete(&mut self, account: &str) -> Result<(), KeychainError>;
    /// 列出本应用条目的 account，不读内容、不触发验证。
    fn keychain_list(&mut self) -> Result<Vec<String>, KeychainError>;
    fn biometric_capability(&self) -> Option<keelune_core::BiometricMethod>;
}

fn open_file_result(platform: &mut impl Platform, lease: &str) -> FileResult {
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
    platform: &mut impl ConditionalFilePlatform,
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
                        FileRequest::CreateReference { handle } => {
                            match platform.create_reference(&handle) {
                                Ok(file) => FileResult::Selected(Some(file.into())),
                                Err(error) => FileResult::Failed(error),
                            }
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
                Effect::ContinueSave(effect) => {
                    let reply = run_save_effect(core, platform, effect);
                    for event in drive_save(core, platform, reply) {
                        if let keelune_core::save::Event::RecoveryCompleted { access } = event {
                            queue.push(access);
                        }
                    }
                }
                Effect::ReleaseDrop { handle } => platform.discard_handle(&handle),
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
                Effect::PickNewFile { token, name } => {
                    let result = platform.pick_new_file(&name);
                    queue.push(core.report(Outcome::NewFilePicked { token, result }, now_ms));
                }
                Effect::StageNewFile { token, reference } => {
                    if let Some(bytes) = core.claim_export_bytes(token) {
                        let result = platform.stage_new_file(&reference, &bytes);
                        queue.push(core.report(Outcome::NewFileStaged { token, result }, now_ms));
                    }
                }
                Effect::PublishNewFile { token, reference } => {
                    if core.claim_export_publication(token) {
                        let result = platform.publish_new_file(&reference);
                        queue
                            .push(core.report(Outcome::NewFilePublished { token, result }, now_ms));
                    }
                }
                Effect::DiscardNewFile { reference } => platform.discard_new_file(&reference),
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

/// 只实现能力清单的内存平台。
#[derive(Default)]
pub struct FakePlatform {
    pub dropped_files: HashMap<String, String>,
    pub leases: HashMap<String, String>,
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
    /// 签发时选定的位置。普通引用随后可能跟着文件对象移动。
    reference_locations: HashMap<String, String>,
    pub released: BTreeSet<String>,
    pub clipboard: Option<(String, String)>,
    pub opened_url: Option<String>,
    pub next_output: Option<String>,
    pub outputs: HashMap<String, Option<zeroize::Zeroizing<Vec<u8>>>>,
    /// 为 true 时 atomic_replace 返回 PermissionDenied，不写入。
    pub fail_writes: bool,
    pub fail_staging: bool,
    pub conditional_unsupported: bool,
    pub conditional_result_unknown: bool,
    staged_siblings: HashMap<String, conditional::Staged>,
    publish_attempts: usize,
    /// 系统报告为不可写的路径。
    pub read_only: BTreeSet<String>,
    /// 已在文件管理器中显示的路径，按调用顺序。
    pub revealed: Vec<String>,
    /// account → 条目字节。
    pub keychain: std::collections::BTreeMap<String, Vec<u8>>,
    /// 下一次 keychain_get 的验证结果（取消、不可用等）；None 表示验证通过。
    pub next_auth_error: Option<KeychainError>,
    /// 为 true 时 keychain_put 返回 Unavailable（设备不具备能力）。
    pub keychain_unavailable: bool,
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
        self.reference_locations
            .insert(reference.clone(), path.into());
        reference
    }
}

pub struct FakeOpenFile {
    file: File,
    identity: FileIdentity,
}

impl From<FakeOpenFile> for File {
    fn from(opened: FakeOpenFile) -> Self {
        opened.file
    }
}

impl Platform for FakePlatform {
    type OpenFile = FakeOpenFile;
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

    fn create_reference(&mut self, handle: &str) -> Result<Picked, FileError> {
        let path = self
            .dropped_files
            .remove(handle)
            .ok_or(FileError::NotFound)?;
        let reference = self.grant_location("ref", &path);
        Ok(Picked {
            reference,
            writable: !self.read_only.contains(&path),
            path,
        })
    }
    fn discard_handle(&mut self, handle: &str) {
        self.dropped_files.remove(handle);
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
    fn open_fd(&mut self, lease: &str) -> Result<Self::OpenFile, FileError> {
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

    fn file_identity(&self, opened: &Self::OpenFile) -> Result<Option<FileIdentity>, FileError> {
        Ok(Some(opened.identity.clone()))
    }

    fn resolve_reference(&mut self, reference: &str) -> Result<(String, bool), FileError> {
        let path = self.references.get(reference).ok_or(FileError::NotFound)?;
        Ok((path.clone(), false))
    }

    fn release_reference(&mut self, reference: &str) {
        self.references.remove(reference);
        self.reference_locations.remove(reference);
        self.released.insert(reference.to_owned());
    }

    fn pick_save_file(&mut self, _suggested_name: &str) -> Option<Picked> {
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

    fn clipboard_write(&mut self, text: &str) -> Option<String> {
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

    fn pick_new_file(&mut self, _: &str) -> Result<Option<String>, OutputError> {
        let Some(path) = self.next_output.take() else {
            return Ok(None);
        };
        if self.files.contains_key(&path) {
            return Err(OutputError::AlreadyExists);
        }
        self.outputs.insert(path.clone(), None);
        Ok(Some(path))
    }

    fn stage_new_file(&mut self, reference: &str, bytes: &[u8]) -> Result<(), OutputError> {
        let output = self.outputs.get_mut(reference).ok_or(OutputError::Io)?;
        *output = Some(zeroize::Zeroizing::new(bytes.to_vec()));
        Ok(())
    }

    fn publish_new_file(&mut self, reference: &str) -> Result<(), OutputError> {
        if self.files.contains_key(reference) {
            return Err(OutputError::AlreadyExists);
        }
        let bytes = self
            .outputs
            .remove(reference)
            .flatten()
            .ok_or(OutputError::Io)?;
        self.files.insert(reference.to_owned(), bytes.to_vec());
        Ok(())
    }

    fn discard_new_file(&mut self, reference: &str) {
        self.outputs.remove(reference);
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
        if self.keychain_unavailable {
            return Err(KeychainError::Unavailable);
        }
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
        (!self.keychain_unavailable).then_some(keelune_core::BiometricMethod::TouchId)
    }
    fn keychain_list(&mut self) -> Result<Vec<String>, KeychainError> {
        if let Some(error) = self.list_error {
            return Err(error);
        }
        Ok(self.keychain.keys().cloned().collect())
    }
}
