//! 最近列表（product.md §2.3）。只存文件引用与显示元数据，
//! 不存密码、字段内容或库内容。按 reference 去重，最多 5 条，最新在前。

use std::collections::HashSet;
use std::fs;
use std::io::{self, Write};
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use serde::{Deserialize, Serialize};

/// 最近列表的条目上限。
pub const MAX_RECENT_VAULTS: usize = 5;

const FILE_NAME: &str = "recent.json";
const TEMP_NAME: &str = "recent.json.tmp";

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
    /// 文件失效时为 true；记录保留，允许重试。
    pub unavailable: bool,
    /// 不可用的原因。`unavailable` 为 false 时总是 None；旧文件无该字段，读作 None。
    #[serde(default)]
    pub unavailable_reason: Option<UnavailableReason>,
    /// 写入列表时的时间（Unix 毫秒）。旧文件无该字段，读作 None。
    #[serde(default)]
    pub last_opened_ms: Option<u64>,
    /// 平台报告文件不可写（§2.2：只读文件可以正常解锁）。旧文件无该字段，按可写读取。
    #[serde(default)]
    pub read_only: bool,
    /// 已开启快速解锁时的 Keychain 登记（§2.5）。旧文件无该字段，读作未开启。
    /// 重新打开同一文件时由 [`RecentVaults::record`] 保留。
    #[serde(default)]
    pub quick_unlock: Option<QuickUnlock>,
}

/// 快速解锁的 Keychain 登记。`account` 在开启时生成，不随文件引用变化；
/// `version` 每次开启加 1，Keychain 条目版本不一致即视为失效。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct QuickUnlock {
    pub account: String,
    pub version: u32,
}

#[derive(Serialize, Deserialize)]
struct Stored {
    vaults: Vec<RecentVault>,
    /// 启动时恢复最近一个库（§2.3）。旧文件没有该字段，按开启读取。
    #[serde(default = "on")]
    restore_last: bool,
}

fn on() -> bool {
    true
}

struct State {
    vaults: Vec<RecentVault>,
    restore_last: bool,
}

/// 线程安全的最近列表，持久化到 `dir/recent.json`。
pub struct RecentVaults {
    dir: PathBuf,
    state: Mutex<State>,
}

impl RecentVaults {
    /// 读取 `dir/recent.json`。文件不存在时返回空列表；
    /// 文件损坏时返回空列表，并让第二个值为 true。
    pub fn load(dir: PathBuf) -> (Self, bool) {
        let (vaults, restore_last, corrupted) = match fs::read(dir.join(FILE_NAME)) {
            Ok(bytes) => match serde_json::from_slice::<Stored>(&bytes) {
                Ok(stored) => {
                    let mut vaults = stored.vaults;
                    let mut seen = HashSet::new();
                    vaults.retain(|v| seen.insert(v.reference.clone()));
                    vaults.truncate(MAX_RECENT_VAULTS);
                    (vaults, stored.restore_last, false)
                }
                Err(_) => (Vec::new(), true, true),
            },
            Err(e) if e.kind() == io::ErrorKind::NotFound => (Vec::new(), true, false),
            Err(_) => (Vec::new(), true, true),
        };
        let recent = Self {
            dir,
            state: Mutex::new(State {
                vaults,
                restore_last,
            }),
        };
        (recent, corrupted)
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
        let mut state = self.lock();
        state.restore_last = on;
        self.save(&state)
    }

    /// 启动时预选的库：开启恢复时为最近一个，否则不预选。不跳过主密码。
    pub fn startup_selection(&self) -> Option<String> {
        let state = self.lock();
        state
            .restore_last
            .then(|| state.vaults.first().map(|v| v.reference.clone()))
            .flatten()
    }

    /// 把条目放到最前。返回被挤出的 reference，调用方须释放这些文件引用。
    /// 写盘失败时内存列表仍已更新，下次写盘会补上。
    pub fn record(&self, mut entry: RecentVault) -> io::Result<Vec<String>> {
        let mut state = self.lock();
        let vaults = &mut state.vaults;
        // 按文件来源去重：同一引用，或同一目录下的同名文件（每次选择都会签发新引用）。
        // 被替换记录的旧引用与被挤出的一起返回，由调用方释放。
        // 被替换记录的快速解锁登记保留到新记录（§2.5）。
        let mut evicted: Vec<String> = vec![];
        let mut kept_quick = None;
        vaults.retain(|v| {
            let same_ref = v.reference == entry.reference;
            let same_file = v.directory == entry.directory && v.file_name == entry.file_name;
            if same_file && !same_ref {
                evicted.push(v.reference.clone());
            }
            if (same_ref || same_file) && kept_quick.is_none() {
                kept_quick = v.quick_unlock.clone();
            }
            !(same_ref || same_file)
        });
        if entry.quick_unlock.is_none() {
            entry.quick_unlock = kept_quick;
        }
        vaults.insert(0, entry);
        let cut = MAX_RECENT_VAULTS.min(vaults.len());
        evicted.extend(vaults.drain(cut..).map(|v| v.reference));
        self.save(&state)?;
        Ok(evicted)
    }

    /// 删除一条记录。记录存在时返回 true。
    pub fn forget(&self, reference: &str) -> io::Result<bool> {
        let mut state = self.lock();
        let vaults = &mut state.vaults;
        let before = vaults.len();
        vaults.retain(|v| v.reference != reference);
        if vaults.len() == before {
            return Ok(false);
        }
        self.save(&state)?;
        Ok(true)
    }

    /// 设置不可用原因；None 表示可用。记录不存在或没有变化时不写盘。
    pub fn mark_unavailable(
        &self,
        reference: &str,
        reason: Option<UnavailableReason>,
    ) -> io::Result<()> {
        let mut state = self.lock();
        let vaults = &mut state.vaults;
        let Some(vault) = vaults.iter_mut().find(|v| v.reference == reference) else {
            return Ok(());
        };
        let unavailable = reason.is_some();
        if vault.unavailable == unavailable && vault.unavailable_reason == reason {
            return Ok(());
        }
        vault.unavailable = unavailable;
        vault.unavailable_reason = reason;
        self.save(&state)
    }

    /// 该库的快速解锁登记；记录不存在或未开启时为 None。
    pub fn quick_unlock(&self, reference: &str) -> Option<QuickUnlock> {
        self.lock()
            .vaults
            .iter()
            .find(|v| v.reference == reference)
            .and_then(|v| v.quick_unlock.clone())
    }

    /// 设置或清除快速解锁登记。记录不存在时返回 Ok(false)，不写盘。
    pub fn set_quick_unlock(
        &self,
        reference: &str,
        quick: Option<QuickUnlock>,
    ) -> io::Result<bool> {
        let mut state = self.lock();
        let Some(vault) = state.vaults.iter_mut().find(|v| v.reference == reference) else {
            return Ok(false);
        };
        if vault.quick_unlock == quick {
            return Ok(true);
        }
        vault.quick_unlock = quick;
        self.save(&state)?;
        Ok(true)
    }

    /// 所有登记的 Keychain account，启动时据此清理孤立条目。
    pub fn quick_unlock_accounts(&self) -> Vec<String> {
        self.lock()
            .vaults
            .iter()
            .filter_map(|v| v.quick_unlock.as_ref().map(|q| q.account.clone()))
            .collect()
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        // 每次修改后列表都完整，中毒后继续使用是安全的。
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// 先写临时文件并 sync，再 rename 覆盖。
    fn save(&self, state: &State) -> io::Result<()> {
        fs::create_dir_all(&self.dir)?;
        let stored = Stored {
            vaults: state.vaults.clone(),
            restore_last: state.restore_last,
        };
        let bytes = serde_json::to_vec_pretty(&stored).map_err(io::Error::other)?;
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
            reference: reference.into(),
            display_name: Some(format!("Synthetic {reference}")),
            file_name: format!("{reference}.kdbx"),
            directory: "/synthetic".into(),
            kdbx_minor: Some(1),
            kdf: None,
            unavailable: false,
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
    fn restore_last_defaults_on_persists_and_reads_old_files() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        assert!(recent.restore_last());
        assert_eq!(recent.startup_selection(), None);
        recent.record(vault("a")).unwrap();
        assert_eq!(recent.startup_selection().as_deref(), Some("a"));
        recent.set_restore_last(false).unwrap();
        let (reloaded, corrupted) = RecentVaults::load(dir.clone());
        assert!(!corrupted);
        assert!(!reloaded.restore_last());
        assert_eq!(reloaded.startup_selection(), None);
        // 旧格式没有该字段，按默认开启读取。
        fs::write(dir.join(FILE_NAME), br#"{"vaults":[]}"#).unwrap();
        let (old, corrupted) = RecentVaults::load(dir.clone());
        assert!(!corrupted);
        assert!(old.restore_last());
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
    fn record_deduplicates_by_reference_and_moves_to_front() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        recent.record(vault("a")).unwrap();
        recent.record(vault("b")).unwrap();
        assert!(recent.record(vault("a")).unwrap().is_empty());
        assert_eq!(references(&recent), ["a", "b"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn record_deduplicates_same_file_with_new_reference_and_returns_old() {
        let (r, _) = RecentVaults::load(temp_dir());
        r.record(vault("a")).unwrap();
        r.record(vault("b")).unwrap();
        let mut again = vault("a");
        again.reference = "a-new".into();
        assert_eq!(r.record(again).unwrap(), vec!["a".to_owned()]);
        let refs: Vec<_> = r.list().into_iter().map(|v| v.reference).collect();
        assert_eq!(refs, ["a-new", "b"]);
    }

    #[test]
    fn record_keeps_five_and_returns_evicted_reference() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        for r in ["1", "2", "3", "4", "5"] {
            assert!(recent.record(vault(r)).unwrap().is_empty());
        }
        assert_eq!(recent.record(vault("6")).unwrap(), ["1"]);
        assert_eq!(references(&recent), ["6", "5", "4", "3", "2"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn forget_removes_entry_and_persists() {
        let dir = temp_dir();
        let (recent, _) = RecentVaults::load(dir.clone());
        recent.record(vault("a")).unwrap();
        recent.record(vault("b")).unwrap();
        assert!(recent.forget("a").unwrap());
        assert!(!recent.forget("a").unwrap());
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
        assert!(!recent.restore_last());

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
        recent.record(vault("a")).unwrap();
        recent
            .mark_unavailable("a", Some(UnavailableReason::PermissionDenied))
            .unwrap();
        let (reloaded, _) = RecentVaults::load(dir.clone());
        assert!(reloaded.list()[0].unavailable);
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
        assert!(!reloaded.list()[0].unavailable);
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
    fn old_records_without_reason_or_time_still_load() {
        let dir = temp_dir();
        let old = br#"{"vaults":[{"reference":"a","display_name":null,"file_name":"a.kdbx","directory":"/synthetic","kdbx_minor":1,"unavailable":true}],"restore_last":true}"#;
        fs::write(dir.join(FILE_NAME), old).unwrap();
        let (recent, corrupted) = RecentVaults::load(dir.clone());
        assert!(!corrupted);
        let v = &recent.list()[0];
        assert!(v.unavailable);
        assert_eq!(v.unavailable_reason, None);
        assert_eq!(v.last_opened_ms, None);
        assert!(!v.read_only);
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
            recent.record(vault(r)).unwrap();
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
                std::thread::spawn(move || recent.record(vault(&i.to_string())).unwrap())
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
