//! 最近列表（product.md §2.3）。只存文件引用与显示元数据，
//! 文件身份与历史分开。历史最多五条；有效的快速解锁登记可以独立保留。

use crate::storage::write_json;
use std::collections::HashSet;
use std::fs;
use std::io;
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use serde::{Deserialize, Serialize};

/// 最近列表的条目上限。
pub const MAX_RECENT_VAULTS: usize = 5;

const FILE_NAME: &str = "access-v2.json";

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
}

impl Stored {
    fn references(&self) -> impl Iterator<Item = &str> {
        self.vaults.iter().chain(&self.registrations).flat_map(|v| {
            std::iter::once(v.reference.as_str())
                .chain(v.key_file.iter().map(|key| key.reference.as_str()))
        })
    }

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

    /// 启动时预选最近使用的库，保持锁定。
    pub fn startup_selection(&self) -> Option<RecentVault> {
        self.lock().vaults.first().cloned()
    }

    /// Commit to disk before publishing a change or returning any superseded grants.
    fn update<T>(&self, change: impl FnOnce(&mut Stored) -> T) -> io::Result<T> {
        let mut state = self.lock();
        let mut next = state.clone();
        let result = change(&mut next);
        write_json(&self.dir.join(FILE_NAME), &next)?;
        *state = next;
        Ok(result)
    }

    pub(crate) fn store_entry(&self, entry: RecentVault, promote: bool) -> io::Result<Vec<String>> {
        self.update(|state| {
            let previous: Vec<_> = state.references().map(str::to_owned).collect();
            if let Some(index) = state.vaults.iter().position(|v| v.id == entry.id) {
                if promote {
                    state.vaults.remove(index);
                    state.vaults.insert(0, entry);
                } else {
                    state.vaults[index] = entry;
                }
            } else if promote {
                state.registrations.retain(|v| v.id != entry.id);
                state.vaults.insert(0, entry);
            } else if let Some(old) = state.registrations.iter_mut().find(|v| v.id == entry.id) {
                *old = entry;
            }
            while state.vaults.len() > MAX_RECENT_VAULTS {
                let old = state.vaults.pop().expect("nonempty");
                if old.quick_unlock.is_some() {
                    state.registrations.push(old);
                }
            }
            state.registrations.retain(|v| v.quick_unlock.is_some());
            let retained: HashSet<_> = state.references().collect();
            let mut seen = HashSet::new();
            previous
                .into_iter()
                .filter(|r| !retained.contains(r.as_str()) && seen.insert(r.clone()))
                .collect()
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
    fn startup_selection_persists_and_incomplete_catalog_fails_closed() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        assert_eq!(recent.startup_selection(), None);
        recent.store_entry(vault("a"), true).unwrap();
        assert_eq!(recent.startup_selection().unwrap().id, "a");
        let (reloaded, corrupted) = RecentVaults::load(dir.clone());
        assert!(!corrupted);
        assert_eq!(reloaded.startup_selection().unwrap().id, "a");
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
    fn evicted_registration_retains_its_database_and_key_file_references() {
        let dir = tempfile::tempdir().unwrap();
        let (recent, _) = RecentVaults::load(dir.path().to_owned());
        let mut registered = vault("registered");
        registered.key_file = Some(crate::FileSelection {
            reference: "synthetic-key-grant".into(),
            display_name: "synthetic.keyx".into(),
            directory: None,
            writable: None,
        });
        registered.quick_unlock = Some(QuickUnlock {
            requires_password: true,
            account: "synthetic-account".into(),
            version: 1,
        });
        recent.store_entry(registered.clone(), true).unwrap();
        for n in 0..MAX_RECENT_VAULTS {
            assert!(
                recent
                    .store_entry(vault(&n.to_string()), true)
                    .unwrap()
                    .is_empty()
            );
        }
        let (reloaded, corrupt) = RecentVaults::load(dir.path().to_owned());
        assert!(!corrupt);
        assert!(!reloaded.list().contains(&registered));
        assert!(reloaded.all_entries().contains(&registered));
    }

    #[test]
    fn removing_an_evicted_registration_returns_only_unretained_references() {
        let dir = tempfile::tempdir().unwrap();
        let (recent, _) = RecentVaults::load(dir.path().to_owned());
        let mut registered = vault("registered");
        registered.key_file = Some(crate::FileSelection {
            reference: "shared-key-grant".into(),
            display_name: "synthetic.keyx".into(),
            directory: None,
            writable: None,
        });
        registered.quick_unlock = Some(QuickUnlock {
            requires_password: true,
            account: "synthetic-account".into(),
            version: 1,
        });
        recent.store_entry(registered.clone(), true).unwrap();
        assert!(recent.forget_id(&registered.id).unwrap());
        let mut another = vault("another");
        another.key_file = registered.key_file.clone();
        recent.store_entry(another, true).unwrap();

        registered.quick_unlock = None;
        assert_eq!(
            recent.store_entry(registered, false).unwrap(),
            ["registered"]
        );
        let (reloaded, corrupt) = RecentVaults::load(dir.path().to_owned());
        assert!(!corrupt);
        assert!(reloaded.registrations_complete());
        assert_eq!(reloaded.all_entries().len(), 1);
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
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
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
