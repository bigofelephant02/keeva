//! 平台原子能力清单（docs/dev/architecture.md「能力清单」）、`Platform` trait、
//! 通用执行器 [`drive`] 与只实现清单的 [`FakePlatform`]。
//! 只用系统名词；实现只持有系统句柄并如实返回结果。仅供测试与新平台对照。

use std::collections::{BTreeSet, HashMap};

use keelune_core::{Core, Effect, Event, FileError, KeychainError, Outcome, Reply};

/// 阶段 1 已接入的原子操作，与 Swift 通道方法名一致。
pub const CAPABILITIES: &[&str] = &[
    "pickOpenFile",
    "resolveReference",
    "releaseReference",
    "readFile",
    "clipboardWrite",
    "clipboardClearIfOwner",
    "pickSaveFile",
    "atomicReplace",
    "revealInFileManager",
    "keychainPut",
    "keychainGet",
    "keychainDelete",
    "keychainList",
    "biometricCapability",
    "openWindow",
];

/// 选中文件：不透明引用与显示路径。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Picked {
    pub reference: String,
    pub path: String,
    /// 选中时系统报告的文件可写性（§2.2 只读标记）。
    pub writable: bool,
}

/// 平台原子能力。每个方法一次系统操作，如实返回。
pub trait Platform {
    fn pick_open_file(&mut self, allowed_extensions: &[&str]) -> Option<Picked>;
    /// 返回当前路径与是否过期。
    fn resolve_reference(&mut self, reference: &str) -> Result<(String, bool), FileError>;
    fn release_reference(&mut self, reference: &str);
    fn read_file(&mut self, reference: &str) -> Result<Vec<u8>, FileError>;
    /// 系统保存面板；返回新签发的可写引用。取消为 None。
    fn pick_save_file(&mut self, suggested_name: &str) -> Option<Picked>;
    /// 先写同目录临时文件并 sync，再原子替换目标。
    fn atomic_replace(&mut self, reference: &str, bytes: &[u8]) -> Result<(), FileError>;
    /// 返回系统剪贴板所有权标识；失败为 None。
    fn clipboard_write(&mut self, text: &str) -> Option<String>;
    fn clipboard_clear_if_owner(&mut self, owner: &str) -> bool;
    /// 在系统文件管理器中显示并选中文件。
    fn reveal_in_file_manager(&mut self, reference: &str) -> Result<(), FileError>;
    /// 写入本机 Keychain（生物识别访问策略），同 account 覆盖。
    fn keychain_put(&mut self, account: &str, bytes: &[u8]) -> Result<(), KeychainError>;
    /// 读取；系统按访问策略要求生物识别。
    fn keychain_get(&mut self, account: &str) -> Result<Vec<u8>, KeychainError>;
    /// 删除；不存在也算成功。
    fn keychain_delete(&mut self, account: &str);
    /// 列出本应用条目的 account，不读内容、不触发验证。
    fn keychain_list(&mut self) -> Vec<String>;
}

/// 通用宿主执行器：执行效果，把结果与原 token 交回 Core，直到没有新效果。
/// 返回途中全部事件，以及最后一次请求的唤醒时刻。不比较 token、不决定业务。
pub fn drive(
    core: &Core,
    platform: &mut impl Platform,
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
                Effect::ReadFile { reference, token } => {
                    let result = platform.read_file(&reference);
                    queue.push(core.report(Outcome::FileRead { token, result }, now_ms));
                }
                Effect::ClipboardWrite { text, token } => {
                    let owner = platform.clipboard_write(text.as_str());
                    queue.push(core.report(Outcome::ClipboardWritten { token, owner }, now_ms));
                }
                Effect::ClipboardClearIfOwner { owner } => {
                    platform.clipboard_clear_if_owner(&owner);
                }
                Effect::ReleaseReference { reference } => platform.release_reference(&reference),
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
                    secret: bytes,
                    token,
                } => {
                    let result = platform.keychain_put(&account, &bytes);
                    queue.push(core.report(Outcome::KeychainStored { token, result }, now_ms));
                }
                Effect::KeychainGet { account, token } => {
                    let result = platform.keychain_get(&account).map(zeroize::Zeroizing::new);
                    queue.push(core.report(Outcome::KeychainRead { token, result }, now_ms));
                }
                Effect::KeychainDelete { account } => platform.keychain_delete(&account),
                Effect::KeychainList { token } => {
                    let accounts = platform.keychain_list();
                    queue.push(core.report(Outcome::KeychainListed { token, accounts }, now_ms));
                }
            }
        }
    }
    (events, wake)
}

/// 只实现能力清单的内存平台。
#[derive(Default)]
pub struct FakePlatform {
    /// 路径 → 文件字节。
    pub files: HashMap<String, Vec<u8>>,
    /// 下一次 pick_open_file 返回的路径。
    pub next_pick: Option<String>,
    /// 未释放的引用 → 路径。
    pub references: HashMap<String, String>,
    pub released: BTreeSet<String>,
    pub clipboard: Option<(String, String)>,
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
}

impl Platform for FakePlatform {
    fn pick_open_file(&mut self, allowed_extensions: &[&str]) -> Option<Picked> {
        let path = self.next_pick.take()?;
        if !allowed_extensions
            .iter()
            .any(|e| path.ends_with(&format!(".{e}")))
        {
            return None;
        }
        let reference = self.id("ref");
        self.references.insert(reference.clone(), path.clone());
        let writable = !self.read_only.contains(&path);
        Some(Picked {
            reference,
            path,
            writable,
        })
    }

    fn resolve_reference(&mut self, reference: &str) -> Result<(String, bool), FileError> {
        let path = self.references.get(reference).ok_or(FileError::NotFound)?;
        Ok((path.clone(), false))
    }

    fn release_reference(&mut self, reference: &str) {
        self.references.remove(reference);
        self.released.insert(reference.to_owned());
    }

    fn read_file(&mut self, reference: &str) -> Result<Vec<u8>, FileError> {
        let path = self
            .references
            .get(reference)
            .ok_or(FileError::PermissionDenied)?;
        self.files.get(path).cloned().ok_or(FileError::NotFound)
    }

    fn pick_save_file(&mut self, _suggested_name: &str) -> Option<Picked> {
        let path = self.next_pick.take()?;
        let reference = self.id("ref");
        self.references.insert(reference.clone(), path.clone());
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

    fn reveal_in_file_manager(&mut self, reference: &str) -> Result<(), FileError> {
        let path = self.references.get(reference).ok_or(FileError::NotFound)?;
        self.revealed.push(path.clone());
        Ok(())
    }

    fn keychain_put(&mut self, account: &str, bytes: &[u8]) -> Result<(), KeychainError> {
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

    fn keychain_delete(&mut self, account: &str) {
        self.keychain.remove(account);
    }

    fn keychain_list(&mut self) -> Vec<String> {
        self.keychain.keys().cloned().collect()
    }
}
