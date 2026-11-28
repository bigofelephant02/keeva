//! 最近列表（product.md §2.3）。只存文件引用与显示元数据，
//! 文件身份与历史分开。历史最多五条；有效的快速解锁登记可以独立保留。

use std::collections::HashSet;
use std::fs;
use std::io::{self, Write};
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use serde::{Deserialize, Serialize};

/// 最近列表的条目上限。
pub const MAX_RECENT_VAULTS: usize = 5;

const FILE_NAME: &str = "access-v2.json";
const TEMP_NAME: &str = "access-v2.json.tmp";

/// 最近列表条目不可用的原因（解锁页报错卡片据此选文案和可用操作）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UnavailableReason {
    NotFound,
    PermissionDenied,
    /// 读到了文件，但发生 IO 错误或无法作为 KDBX 4 读取。
    Unreadable,
}

/// 条目不可用时用户可做的恢复操作（解锁页报错卡片的按钮）。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecoveryAction {
    /// 用记录的路径重新检查。
    Retry,
    /// 重新用系统面板选中同一个文件，签发新的访问授权。
    Reauthorize,
    ChooseOther,
}

impl UnavailableReason {
    /// 该原因下可用的恢复操作，按界面显示顺序（第一个为主操作）。
    pub fn actions(self) -> &'static [RecoveryAction] {
        use RecoveryAction::*;
        match self {
            // 移除由最近列表每行的移除按钮提供（ui.md「欢迎与解锁」），这里不重复。
            Self::NotFound | Self::Unreadable => &[Retry, ChooseOther],
            Self::PermissionDenied => &[Reauthorize, ChooseOther],
        }
    }
}

/// 最近列表中的一条记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RecentVault {
    /// Rust 签发的稳定库标识。
    pub id: String,
    #[serde(default)]
    pub identity: Option<crate::FileIdentity>,
    #[serde(default)]
    pub key_file: Option<crate::FileSelection>,
    /// 平台给出的不透明文件引用。Rust 只比较相等，不解析。
    pub reference: String,
    /// 库名；缺少时 UI 显示 `file_name`。
    pub display_name: Option<String>,
    pub file_name: String,
    pub directory: String,
    /// 已知的 KDBX 4 次版本号。
    pub kdbx_minor: Option<u16>,
    /// 已知的 KDF 类型。旧文件无该字段，读作 None。
    #[serde(default)]
    pub kdf: Option<crate::KdfKind>,
    /// 文件不可用的原因。可用时为 None。
    #[serde(default)]
    pub unavailable_reason: Option<UnavailableReason>,
    /// 写入列表时的时间（Unix 毫秒）。旧文件无该字段，读作 None。
    #[serde(default)]
    pub last_opened_ms: Option<u64>,
    /// 平台报告文件不可写（§2.2：只读文件可以正常解锁）。旧文件无该字段，按可写读取。
    #[serde(default)]
    pub read_only: bool,
    /// 已开启快速解锁时的 Keychain 登记（§2.5）。旧文件无该字段，读作未开启。
    #[serde(default)]
    pub quick_unlock: Option<QuickUnlock>,
}

/// 快速解锁的 Keychain 登记。`account` 在开启时生成，不随文件引用变化；
/// `version` 每次开启加 1，Keychain 条目版本不一致即视为失效。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct QuickUnlock {
    pub requires_password: bool,
    pub account: String,
    pub version: u32,
}

pub(crate) fn new_vault_id() -> String {
    uuid::Uuid::new_v4().to_string()
}

#[derive(Clone, Serialize, Deserialize)]
struct Stored {
    registrations_complete: bool,
    vaults: Vec<RecentVault>,
    registrations: Vec<RecentVault>,
    /// 启动时恢复最近一个库（§2.3）。旧文件没有该字段，按开启读取。
    #[serde(default = "on")]
    restore_last: bool,
}

fn on() -> bool {
    true
}

impl Stored {
    fn valid(&self) -> bool {
        let mut ids = HashSet::new();
        let mut accounts = HashSet::new();
        self.vaults.len() <= MAX_RECENT_VAULTS
            && self.registrations.iter().all(|v| v.quick_unlock.is_some())
            && self.vaults.iter().chain(&self.registrations).all(|v| {
                !v.id.is_empty()
                    && ids.insert(&v.id)
                    && v.quick_unlock
                        .as_ref()
                        .is_none_or(|q| !q.account.is_empty() && accounts.insert(&q.account))
            })
    }
}
type State = Stored;

/// 线程安全的最近列表和设备登记。
pub struct RecentVaults {
    dir: PathBuf,
    state: Mutex<State>,
}

impl RecentVaults {
    /// 加载当前格式。文件不存在时返回空列表；
    /// 文件损坏时返回空列表，并让第二个值为 true。
    pub fn load(dir: PathBuf) -> (Self, bool) {
        let empty = |complete| Stored {
            vaults: Vec::new(),
            registrations: Vec::new(),
            registrations_complete: complete,
            restore_last: true,
        };
        let (state, corrupted) = match fs::read(dir.join(FILE_NAME)) {
            Ok(bytes) => match serde_json::from_slice::<Stored>(&bytes) {
                Ok(stored) if stored.valid() => (stored, false),
                _ => (empty(false), true),
            },
            Err(e) if e.kind() == io::ErrorKind::NotFound => (empty(true), false),
            Err(_) => (empty(false), true),
        };
        (
            Self {
                dir,
                state: Mutex::new(state),
            },
            corrupted,
        )
    }

    /// A newly populated history cannot reconstruct registrations lost to catalog damage.
    pub(crate) fn registrations_complete(&self) -> bool {
        self.lock().registrations_complete
    }

    /// 当前列表，最新在前。
    pub fn list(&self) -> Vec<RecentVault> {
        self.lock().vaults.clone()
    }

    /// 启动时是否恢复最近一个库。
    pub fn restore_last(&self) -> bool {
        self.lock().restore_last
    }

    pub fn set_restore_last(&self, on: bool) -> io::Result<()> {
        self.update(|state| state.restore_last = on)
    }

    /// 启动时预选的库：开启恢复时为最近一个，否则不预选。不跳过主密码。
    pub fn startup_selection(&self) -> Option<RecentVault> {
        let state = self.lock();
        state
            .restore_last
            .then(|| state.vaults.first().cloned())
            .flatten()
    }

    /// Commit to disk before publishing a change or returning any superseded grants.
    fn update<T>(&self, change: impl FnOnce(&mut Stored) -> T) -> io::Result<T> {
        let mut state = self.lock();
        let mut next = state.clone();
        let result = change(&mut next);
        self.save(&next)?;
        *state = next;
        Ok(result)
    }

    pub(crate) fn store_entry(&self, entry: RecentVault, promote: bool) -> io::Result<Vec<String>> {
        self.update(|state| {
            let mut released = Vec::new();
            if let Some(index) = state.vaults.iter().position(|v| v.id == entry.id) {
                let old = state.vaults.remove(index);
                if old.reference != entry.reference {
                    released.push(old.reference);
                }
                if promote {
                    state.vaults.insert(0, entry);
                } else {
                    state.vaults.insert(index, entry);
                }
            } else if promote {
                state.registrations.retain(|v| v.id != entry.id);
                state.vaults.insert(0, entry);
            } else if let Some(old) = state.registrations.iter_mut().find(|v| v.id == entry.id) {
                *old = entry;
            }
            while state.vaults.len() > MAX_RECENT_VAULTS {
                let old = state.vaults.pop().expect("nonempty");
                released.push(old.reference.clone());
                if old.quick_unlock.is_some() {
                    state.registrations.push(old);
                } else if let Some(key) = old.key_file {
                    released.push(key.reference);
                }
            }
            released
        })
    }

    pub(crate) fn all_entries(&self) -> Vec<RecentVault> {
        let state = self.lock();
        state
            .vaults
            .iter()
            .chain(&state.registrations)
            .cloned()
            .collect()
    }

    pub(crate) fn forget_id(&self, id: &str) -> io::Result<bool> {
        self.update(|state| {
            let Some(i) = state.vaults.iter().position(|v| v.id == id) else {
                return false;
            };
            let old = state.vaults.remove(i);
            if old.quick_unlock.is_some() {
                state.registrations.push(old);
            }
            true
        })
    }

    pub(crate) fn mark_unavailable(
        &self,
        id: &str,
        reason: Option<UnavailableReason>,
    ) -> io::Result<()> {
        self.update(|state| {
            if let Some(v) = state
                .vaults
                .iter_mut()
                .chain(&mut state.registrations)
                .find(|v| v.id == id)
            {
                v.unavailable_reason = reason;
            }
        })
    }

    /// 该库的快速解锁登记；记录不存在或未开启时为 None。
    pub(crate) fn registration(&self, id: &str) -> Option<QuickUnlock> {
        let s = self.lock();
        s.vaults
            .iter()
            .chain(&s.registrations)
            .find(|v| v.id == id)
            .and_then(|v| v.quick_unlock.clone())
    }

    pub(crate) fn register(
        &self,
        vault: &RecentVault,
        quick: Option<QuickUnlock>,
    ) -> io::Result<()> {
        self.update(|s| {
            if let Some(v) = s
                .vaults
                .iter_mut()
                .chain(&mut s.registrations)
                .find(|v| v.id == vault.id)
            {
                v.quick_unlock = quick;
            } else if quick.is_some() {
                let mut v = vault.clone();
                v.quick_unlock = quick;
                s.registrations.push(v);
            }
            s.registrations.retain(|v| v.quick_unlock.is_some());
        })
    }

    pub fn quick_unlock_accounts(&self) -> Vec<String> {
        self.all_entries()
            .into_iter()
            .filter_map(|v| v.quick_unlock.map(|q| q.account))
            .collect()
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        // 每次修改后列表都完整，中毒后继续使用是安全的。
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// 先写临时文件并 sync，再 rename 覆盖。
    fn save(&self, state: &State) -> io::Result<()> {
        fs::create_dir_all(&self.dir)?;
        let bytes = serde_json::to_vec_pretty(state).map_err(io::Error::other)?;
        let temp = self.dir.join(TEMP_NAME);
        {
            let mut file = fs::File::create(&temp)?;
            file.write_all(&bytes)?;
            file.sync_all()?;
        }
        fs::rename(&temp, self.dir.join(FILE_NAME))
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::{ReadError, inspect_header};
    use std::sync::atomic::{AtomicU32, Ordering};

    pub(crate) fn temp_dir() -> PathBuf {
        static COUNTER: AtomicU32 = AtomicU32::new(0);
        let nanos = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "keelune-recent-{}-{}-{nanos}",
            std::process::id(),
            COUNTER.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn vault(reference: &str) -> RecentVault {
        RecentVault {
            id: reference.to_owned(),
            identity: None,
            key_file: None,
            reference: reference.into(),
            display_name: Some(format!("Synthetic {reference}")),
            file_name: format!("{reference}.kdbx"),
            directory: "/synthetic".into(),
            kdbx_minor: Some(1),
            kdf: None,
            unavailable_reason: None,
            last_opened_ms: Some(1_700_000_000_000),
            read_only: false,
            quick_unlock: None,
        }
    }

    fn references(recent: &RecentVaults) -> Vec<String> {
        recent.list().into_iter().map(|v| v.reference).collect()
    }

    #[test]
    fn restore_last_persists_and_incomplete_catalog_fails_closed() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        assert!(recent.restore_last());
        assert_eq!(recent.startup_selection(), None);
        recent.store_entry(vault("a"), true).unwrap();
        assert_eq!(recent.startup_selection().unwrap().id, "a");
        recent.set_restore_last(false).unwrap();
        let (reloaded, corrupted) = RecentVaults::load(dir.clone());
        assert!(!corrupted);
        assert!(!reloaded.restore_last());
        assert_eq!(reloaded.startup_selection(), None);
        // A missing registration table must not authorize a secure-storage sweep.
        fs::write(dir.join(FILE_NAME), br#"{"vaults":[]}"#).unwrap();
        let (_, corrupted) = RecentVaults::load(dir.clone());
        assert!(corrupted);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn missing_file_loads_empty_without_corruption() {
        let dir = temp_dir();
        let (recent, corrupted) = RecentVaults::load(dir.clone());
        assert!(recent.list().is_empty());
        assert!(!corrupted);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn record_deduplicates_by_id_and_moves_to_front() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        recent.store_entry(vault("a"), true).unwrap();
        recent.store_entry(vault("b"), true).unwrap();
        assert!(recent.store_entry(vault("a"), true).unwrap().is_empty());
        assert_eq!(references(&recent), ["a", "b"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn unrelated_grants_at_the_same_path_do_not_share_identity() {
        let (r, _) = RecentVaults::load(temp_dir());
        r.store_entry(vault("a"), true).unwrap();
        r.store_entry(vault("b"), true).unwrap();
        let mut again = vault("a");
        again.id = "new-object".into();
        again.reference = "a-new".into();
        assert!(r.store_entry(again, true).unwrap().is_empty());
        let refs: Vec<_> = r.list().into_iter().map(|v| v.reference).collect();
        assert_eq!(refs, ["a-new", "b", "a"]);
    }

    #[test]
    fn record_keeps_five_and_returns_evicted_reference() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        for r in ["1", "2", "3", "4", "5"] {
            assert!(recent.store_entry(vault(r), true).unwrap().is_empty());
        }
        assert_eq!(recent.store_entry(vault("6"), true).unwrap(), ["1"]);
        assert_eq!(references(&recent), ["6", "5", "4", "3", "2"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn forget_removes_entry_and_persists() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        recent.store_entry(vault("a"), true).unwrap();
        recent.store_entry(vault("b"), true).unwrap();
        assert!(recent.forget_id("a").unwrap());
        assert!(!recent.forget_id("a").unwrap());
        assert_eq!(references(&recent), ["b"]);
        let (reloaded, _) = RecentVaults::load(dir.clone());
        assert_eq!(references(&reloaded), ["b"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn retrying_the_same_restore_preference_persists_after_save_failure() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        let blocked_path = dir.join(FILE_NAME);
        fs::create_dir_all(&blocked_path).unwrap();
        assert!(recent.set_restore_last(false).is_err());
        assert!(recent.restore_last());

        fs::remove_dir(blocked_path).unwrap();
        recent.set_restore_last(false).unwrap();
        let (reloaded, corrupted) = RecentVaults::load(dir.clone());
        assert!(!corrupted);
        assert!(!reloaded.restore_last());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn mark_unavailable_persists_and_keeps_record() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        recent.store_entry(vault("a"), true).unwrap();
        recent
            .mark_unavailable("a", Some(UnavailableReason::PermissionDenied))
            .unwrap();
        let (reloaded, _) = RecentVaults::load(dir.clone());
        assert_eq!(
            reloaded.list()[0].unavailable_reason,
            Some(UnavailableReason::PermissionDenied)
        );
        reloaded
            .mark_unavailable("a", Some(UnavailableReason::NotFound))
            .unwrap();
        assert_eq!(
            RecentVaults::load(dir.clone()).0.list()[0].unavailable_reason,
            Some(UnavailableReason::NotFound)
        );
        reloaded.mark_unavailable("a", None).unwrap();
        assert_eq!(reloaded.list()[0].unavailable_reason, None);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn recovery_actions_follow_reason() {
        use RecoveryAction::*;
        assert_eq!(UnavailableReason::NotFound.actions(), [Retry, ChooseOther]);
        assert_eq!(
            UnavailableReason::PermissionDenied.actions(),
            [Reauthorize, ChooseOther]
        );
        assert_eq!(
            UnavailableReason::Unreadable.actions(),
            [Retry, ChooseOther]
        );
    }

    #[test]
    fn records_missing_a_stable_id_cannot_authorize_registry_cleanup() {
        let dir = temp_dir();
        let old = br#"{"vaults":[{"reference":"a","display_name":null,"file_name":"a.kdbx","directory":"/synthetic","kdbx_minor":1,"unavailable":true}],"registrations":[],"restore_last":true}"#;
        fs::write(dir.join(FILE_NAME), old).unwrap();
        let (recent, corrupted) = RecentVaults::load(dir.clone());
        assert!(corrupted);
        assert!(recent.list().is_empty());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn corrupted_file_loads_empty_and_reports_corruption() {
        let dir = temp_dir();
        fs::write(dir.join(FILE_NAME), b"{ not json").unwrap();
        let (recent, corrupted) = RecentVaults::load(dir.clone());
        assert!(recent.list().is_empty());
        assert!(corrupted);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn reload_keeps_order_and_leaves_no_temp_file() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        for r in ["a", "b", "c"] {
            recent.store_entry(vault(r), true).unwrap();
        }
        let (reloaded, corrupted) = RecentVaults::load(dir.clone());
        assert!(!corrupted);
        assert_eq!(reloaded.list(), recent.list());
        assert_eq!(references(&reloaded), ["c", "b", "a"]);
        assert!(!dir.join(TEMP_NAME).exists());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn concurrent_records_stay_within_limit() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        let recent = std::sync::Arc::new(recent);
        let handles: Vec<_> = (0..8)
            .map(|i| {
                let recent = recent.clone();
                std::thread::spawn(move || recent.store_entry(vault(&i.to_string()), true).unwrap())
            })
            .collect();
        let evicted: usize = handles.into_iter().map(|h| h.join().unwrap().len()).sum();
        assert_eq!(recent.list().len(), MAX_RECENT_VAULTS);
        assert_eq!(evicted, 8 - MAX_RECENT_VAULTS);
        fs::remove_dir_all(dir).unwrap();
    }

    /// 合成 KDBX 4 文件，低成本 KDF，只用于测试。
    fn synthetic_kdbx() -> Vec<u8> {
        let mut database = keepass::Database::new();
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut bytes = vec![];
        database
            .save(
                &mut bytes,
                keepass::DatabaseKey::new().with_password("synthetic-fixture-only"),
            )
            .unwrap();
        bytes
    }

    #[test]
    fn inspect_header_returns_minor_version() {
        let mut bytes = synthetic_kdbx();
        // 字节 8..12：次版本号 u16 LE，主版本号 u16 LE。
        bytes[8..12].copy_from_slice(&[1, 0, 4, 0]);
        assert_eq!(inspect_header(&bytes), Ok(1));
        bytes[8..12].copy_from_slice(&[0, 0, 4, 0]);
        assert_eq!(inspect_header(&bytes), Ok(0));
    }

    #[test]
    fn inspect_header_rejects_non_kdbx() {
        assert_eq!(inspect_header(b"short"), Err(ReadError::NotKdbx));
        assert_eq!(
            inspect_header(b"this is plainly not a keepass file"),
            Err(ReadError::NotKdbx)
        );
    }
}
