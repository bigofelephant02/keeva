//! 最近列表（product.md §2.3）。只存文件引用与显示元数据，
//! 文件身份与历史分开。历史最多五条；有效的快速解锁登记可以独立保留。

use crate::remote::{RemoteVersion, VaultSource};
use crate::storage::write_json;
use std::collections::HashSet;
use std::fs;
use std::io;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};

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
    AuthExpired,
    NetworkUnavailable,
}

/// 条目不可用时用户可做的恢复操作（解锁页报错卡片的按钮）。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecoveryAction {
    /// 用记录的路径重新检查。
    Retry,
    /// 重新用系统面板选中同一个文件，签发新的访问授权。
    Reauthorize,
    OpenOfflineCache,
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
            Self::AuthExpired => &[Reauthorize, OpenOfflineCache, ChooseOther],
            Self::NetworkUnavailable => &[Retry, OpenOfflineCache, ChooseOther],
        }
    }
}

/// 最近列表中的一条记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RecentVault {
    /// Rust 签发的稳定库标识。
    pub id: String,
    pub identity: Option<crate::FileIdentity>,
    pub key_file: Option<crate::FileSelection>,
    pub source: VaultSource,
    pub remote_version: Option<RemoteVersion>,
    /// 库名；缺少时 UI 显示 `file_name`。
    pub display_name: Option<String>,
    pub file_name: Option<String>,
    pub directory: String,
    pub kdbx_minor: Option<u16>,
    pub kdf: Option<crate::KdfKind>,
    pub unavailable_reason: Option<UnavailableReason>,
    pub last_opened_ms: Option<u64>,
    pub read_only: bool,
    pub quick_unlock: Option<QuickUnlock>,
}

// An explicit source, including an invalid/null source, never falls back to a legacy grant.
#[derive(Deserialize)]
struct RecentVaultDto {
    id: String,
    #[serde(default)]
    identity: Option<crate::FileIdentity>,
    #[serde(default)]
    key_file: Option<crate::FileSelection>,
    #[serde(default, deserialize_with = "present_source")]
    source: Option<VaultSource>,
    #[serde(default)]
    reference: Option<String>,
    #[serde(default)]
    remote_version: Option<RemoteVersion>,
    display_name: Option<String>,
    #[serde(default)]
    file_name: Option<String>,
    directory: String,
    kdbx_minor: Option<u16>,
    #[serde(default)]
    kdf: Option<crate::KdfKind>,
    #[serde(default)]
    unavailable_reason: Option<UnavailableReason>,
    #[serde(default)]
    last_opened_ms: Option<u64>,
    #[serde(default)]
    read_only: bool,
    #[serde(default)]
    quick_unlock: Option<QuickUnlock>,
}

fn present_source<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<VaultSource>, D::Error> {
    VaultSource::deserialize(deserializer).map(Some)
}

impl<'de> Deserialize<'de> for RecentVault {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let dto = RecentVaultDto::deserialize(deserializer)?;
        let source = match dto.source {
            Some(source) => source,
            None => VaultSource::Local {
                reference: dto
                    .reference
                    .filter(|r| !r.is_empty())
                    .ok_or_else(|| serde::de::Error::custom("missing local source"))?,
            },
        };
        let valid_source = match &source {
            VaultSource::Local { reference } => {
                !reference.is_empty() && dto.remote_version.is_none()
            }
            VaultSource::WebDav {
                connection_id,
                remote_path,
            } => !connection_id.is_empty() && !remote_path.is_empty(),
            VaultSource::Dropbox {
                connection_id,
                file_id,
                path_display,
            } => !connection_id.is_empty() && !file_id.is_empty() && !path_display.is_empty(),
        };
        if !valid_source
            || dto.remote_version.as_ref().is_some_and(|v| v.0.is_empty())
            || dto
                .key_file
                .as_ref()
                .is_some_and(|key| key.reference.is_empty())
        {
            return Err(serde::de::Error::custom("invalid vault source"));
        }
        Ok(Self {
            id: dto.id,
            identity: dto.identity,
            key_file: dto.key_file,
            source,
            remote_version: dto.remote_version,
            display_name: dto.display_name,
            file_name: dto.file_name,
            directory: dto.directory,
            kdbx_minor: dto.kdbx_minor,
            kdf: dto.kdf,
            unavailable_reason: dto.unavailable_reason,
            last_opened_ms: dto.last_opened_ms,
            read_only: dto.read_only,
            quick_unlock: dto.quick_unlock,
        })
    }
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
            v.source
                .local_reference()
                .into_iter()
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

/// Resources whose ownership ends after a connection's recent records commit.
pub(crate) struct RemovedConnectionVaults {
    pub(crate) vault_ids: Vec<String>,
    pub(crate) retired_refs: Vec<String>,
    pub(crate) quick_unlock_accounts: Vec<String>,
}

/// 线程安全的最近列表和设备登记。
pub struct RecentVaults {
    dir: PathBuf,
    clock: Arc<dyn crate::Clock>,
    state: Mutex<State>,
}

impl RecentVaults {
    /// 加载当前格式。文件不存在时返回空列表；
    /// 文件损坏时返回空列表，并让第二个值为 true。
    pub fn load_with_clock(dir: PathBuf, clock: Arc<dyn crate::Clock>) -> (Self, bool) {
        let empty = |complete| Stored {
            vaults: Vec::new(),
            registrations: Vec::new(),
            registrations_complete: complete,
        };
        let (state, corrupted) = match fs::read(dir.join(FILE_NAME)) {
            Ok(bytes) => match serde_json::from_slice::<Stored>(&bytes) {
                Ok(stored) if stored.valid() => {
                    let legacy = serde_json::from_slice::<serde_json::Value>(&bytes)
                        .ok()
                        .is_some_and(|value| {
                            ["vaults", "registrations"].into_iter().any(|table| {
                                value[table].as_array().is_some_and(|entries| {
                                    entries.iter().any(|entry| entry.get("source").is_none())
                                })
                            })
                        });
                    if legacy && write_json(&dir.join(FILE_NAME), &stored).is_err() {
                        (empty(false), true)
                    } else {
                        (stored, false)
                    }
                }
                _ => (empty(false), true),
            },
            Err(e) if e.kind() == io::ErrorKind::NotFound => (empty(true), false),
            Err(_) => (empty(false), true),
        };
        (
            Self {
                dir,
                clock,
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

    pub(crate) fn store_entry(
        &self,
        mut entry: RecentVault,
        promote: bool,
    ) -> io::Result<Vec<String>> {
        if promote && entry.last_opened_ms.is_none() {
            entry.last_opened_ms = Some(self.clock.wall_ms());
        }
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

    /// Persist removal before returning local grants that no remaining record owns.
    pub(crate) fn remove_by_connection(
        &self,
        connection_id: &str,
    ) -> io::Result<RemovedConnectionVaults> {
        self.update(|state| {
            let removed: Vec<_> = state
                .vaults
                .iter()
                .chain(&state.registrations)
                .filter(|vault| vault.source.connection_id() == Some(connection_id))
                .cloned()
                .collect();
            state
                .vaults
                .retain(|vault| vault.source.connection_id() != Some(connection_id));
            state
                .registrations
                .retain(|vault| vault.source.connection_id() != Some(connection_id));
            let retained: HashSet<_> = state.references().collect();
            let mut seen = HashSet::new();
            let retired = removed
                .iter()
                .filter_map(|vault| vault.key_file.as_ref())
                .map(|key| key.reference.clone())
                .filter(|reference| {
                    !retained.contains(reference.as_str()) && seen.insert(reference.clone())
                })
                .collect();
            let retained_accounts: HashSet<_> = state
                .vaults
                .iter()
                .chain(&state.registrations)
                .filter_map(|vault| vault.quick_unlock.as_ref())
                .map(|quick| quick.account.as_str())
                .collect();
            let mut seen_accounts = HashSet::new();
            let quick_unlock_accounts = removed
                .iter()
                .filter_map(|vault| vault.quick_unlock.as_ref())
                .map(|quick| quick.account.clone())
                .filter(|account| {
                    !retained_accounts.contains(account.as_str())
                        && seen_accounts.insert(account.clone())
                })
                .collect();
            RemovedConnectionVaults {
                vault_ids: removed.into_iter().map(|vault| vault.id).collect(),
                retired_refs: retired,
                quick_unlock_accounts,
            }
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

    fn load_recent(dir: PathBuf) -> (RecentVaults, bool) {
        RecentVaults::load_with_clock(dir, Arc::new(crate::SystemClock::default()))
    }

    pub(crate) fn temp_dir() -> PathBuf {
        static COUNTER: AtomicU32 = AtomicU32::new(0);
        let dir = std::env::temp_dir().join(format!(
            "keelune-recent-{}-{}-{}",
            std::process::id(),
            COUNTER.fetch_add(1, Ordering::Relaxed),
            uuid::Uuid::new_v4(),
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn vault(reference: &str) -> RecentVault {
        RecentVault {
            id: reference.to_owned(),
            identity: None,
            key_file: None,
            source: VaultSource::Local {
                reference: reference.into(),
            },
            remote_version: None,
            display_name: Some(format!("Synthetic {reference}")),
            file_name: Some(format!("{reference}.kdbx")),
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
        recent
            .list()
            .into_iter()
            .filter_map(|v| v.source.local_reference().map(str::to_owned))
            .collect()
    }

    #[test]
    fn startup_selection_persists_and_incomplete_catalog_fails_closed() {
        let dir = temp_dir();
        let (recent, _) = load_recent(dir.clone());
        assert_eq!(recent.startup_selection(), None);
        recent.store_entry(vault("a"), true).unwrap();
        assert_eq!(recent.startup_selection().unwrap().id, "a");
        let (reloaded, corrupted) = load_recent(dir.clone());
        assert!(!corrupted);
        assert_eq!(reloaded.startup_selection().unwrap().id, "a");
        // A missing registration table must not authorize a secure-storage sweep.
        fs::write(dir.join(FILE_NAME), br#"{"vaults":[]}"#).unwrap();
        let (_, corrupted) = load_recent(dir.clone());
        assert!(corrupted);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn legacy_local_source_is_persisted_before_startup_selection() {
        let dir = tempfile::tempdir().unwrap();
        let old = br#"{"registrations_complete":true,"vaults":[{"id":"synthetic-id","reference":"synthetic-grant","display_name":null,"file_name":"synthetic.kdbx","directory":"/synthetic","kdbx_minor":1}],"registrations":[]}"#;
        fs::write(dir.path().join(FILE_NAME), old).unwrap();
        let (recent, corrupted) = load_recent(dir.path().to_owned());
        assert!(!corrupted);
        assert!(recent.startup_selection().is_some());
        let persisted: serde_json::Value =
            serde_json::from_slice(&fs::read(dir.path().join(FILE_NAME)).unwrap()).unwrap();
        assert!(persisted["vaults"][0].get("source").is_some());
        assert!(persisted["vaults"][0].get("reference").is_none());
    }

    #[test]
    fn legacy_migration_preserves_identity_keys_and_nonempty_registrations() {
        let dir = tempfile::tempdir().unwrap();
        let old = br#"{
            "registrations_complete":true,
            "vaults":[{
                "id":"synthetic-legacy-vault","reference":"synthetic-legacy-grant",
                "identity":{"scope":"synthetic-volume","value":"synthetic-file"},
                "key_file":{"reference":"synthetic-local-key","display_name":"synthetic.keyx","directory":"/synthetic","writable":false},
                "display_name":"Synthetic legacy vault","file_name":"legacy.kdbx","directory":"/synthetic","kdbx_minor":1,
                "last_opened_ms":1700000000000,"read_only":true,
                "quick_unlock":{"requires_password":true,"account":"synthetic-legacy-quick","version":7}
            }],
            "registrations":[{
                "id":"synthetic-legacy-registered","reference":"synthetic-registered-grant",
                "identity":{"scope":"synthetic-volume","value":"synthetic-registered-file"},
                "key_file":{"reference":"synthetic-registered-key","display_name":"registered.keyx","directory":"/synthetic","writable":true},
                "display_name":"Synthetic registered vault","file_name":"registered.kdbx","directory":"/synthetic","kdbx_minor":0,
                "last_opened_ms":1700000000001,"read_only":false,
                "quick_unlock":{"requires_password":false,"account":"synthetic-registered-quick","version":3}
            }]
        }"#;
        fs::write(dir.path().join(FILE_NAME), old).unwrap();
        let (recent, corrupted) = load_recent(dir.path().to_owned());
        assert!(!corrupted, "valid legacy catalog must migrate");
        assert!(
            recent.registrations_complete(),
            "migration must retain the complete registration inventory"
        );
        let selected = recent.startup_selection().unwrap();
        assert!(
            selected.id == "synthetic-legacy-vault",
            "migration must retain the selected vault ID"
        );
        assert!(
            selected.source.local_reference() == Some("synthetic-legacy-grant"),
            "migration must retain the local vault grant"
        );
        assert!(
            selected.identity
                == Some(crate::FileIdentity {
                    scope: "synthetic-volume".into(),
                    value: "synthetic-file".into()
                }),
            "migration must retain the vault identity"
        );
        assert!(
            selected.key_file
                == Some(crate::FileSelection {
                    reference: "synthetic-local-key".into(),
                    display_name: Some("synthetic.keyx".into()),
                    directory: Some("/synthetic".into()),
                    writable: Some(false)
                }),
            "migration must retain the local key grant and metadata"
        );
        assert!(
            selected.quick_unlock
                == Some(QuickUnlock {
                    requires_password: true,
                    account: "synthetic-legacy-quick".into(),
                    version: 7
                }),
            "migration must retain the visible vault quick registration"
        );
        assert!(
            selected.last_opened_ms == Some(1_700_000_000_000) && selected.read_only,
            "migration must retain vault history and write restriction"
        );
        let registered = recent
            .all_entries()
            .into_iter()
            .find(|vault| vault.id == "synthetic-legacy-registered")
            .unwrap();
        assert!(
            registered.source.local_reference() == Some("synthetic-registered-grant"),
            "migration must retain the independent registration vault grant"
        );
        assert!(
            registered.identity
                == Some(crate::FileIdentity {
                    scope: "synthetic-volume".into(),
                    value: "synthetic-registered-file".into()
                }),
            "migration must retain independent registration identity"
        );
        assert!(
            registered.key_file.as_ref().is_some_and(|key| key.reference
                == "synthetic-registered-key"
                && key.writable == Some(true)),
            "migration must retain independent registration key grants"
        );
        assert!(
            registered.quick_unlock
                == Some(QuickUnlock {
                    requires_password: false,
                    account: "synthetic-registered-quick".into(),
                    version: 3
                }),
            "migration must retain independent quick credentials and version"
        );
        let (reloaded, corrupted) = load_recent(dir.path().to_owned());
        assert!(!corrupted, "migrated catalog must reload");
        assert!(
            reloaded.all_entries() == recent.all_entries(),
            "migration must persist all retained metadata before publication"
        );
    }

    #[test]
    fn explicit_source_wins_and_damaged_source_never_falls_back() {
        let dir = tempfile::tempdir().unwrap();
        let mut record = serde_json::to_value(vault("synthetic-vault")).unwrap();
        record["reference"] = serde_json::json!("synthetic-legacy-grant");
        record["source"] = serde_json::json!({"kind":"web_dav","connection_id":"synthetic-connection","remote_path":"/synthetic.kdbx"});
        let stored = |record: serde_json::Value| {
            serde_json::json!({
                "registrations_complete": true, "vaults": [record], "registrations": []
            })
        };
        fs::write(
            dir.path().join(FILE_NAME),
            serde_json::to_vec(&stored(record.clone())).unwrap(),
        )
        .unwrap();
        let (recent, corrupted) = load_recent(dir.path().to_owned());
        assert!(!corrupted);
        assert!(matches!(
            recent.startup_selection().unwrap().source,
            VaultSource::WebDav { .. }
        ));
        for source in [
            serde_json::Value::Null,
            serde_json::json!({"kind":"local","reference":""}),
            serde_json::json!({"kind":"unknown"}),
        ] {
            record["source"] = source;
            fs::write(
                dir.path().join(FILE_NAME),
                serde_json::to_vec(&stored(record.clone())).unwrap(),
            )
            .unwrap();
            let (recent, corrupted) = load_recent(dir.path().to_owned());
            assert!(corrupted);
            assert!(recent.startup_selection().is_none());
            assert!(!recent.registrations_complete());
        }
        record.as_object_mut().unwrap().remove("source");
        record["reference"] = serde_json::json!("");
        fs::write(
            dir.path().join(FILE_NAME),
            serde_json::to_vec(&stored(record)).unwrap(),
        )
        .unwrap();
        let (recent, corrupted) = load_recent(dir.path().to_owned());
        assert!(corrupted);
        assert!(recent.list().is_empty());
    }

    #[cfg(unix)]
    #[test]
    fn failed_legacy_migration_does_not_publish_access_records() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        let old = br#"{"registrations_complete":true,"vaults":[{"id":"synthetic-id","reference":"synthetic-grant","display_name":null,"file_name":"synthetic.kdbx","directory":"/synthetic","kdbx_minor":1}],"registrations":[]}"#;
        fs::write(dir.path().join(FILE_NAME), old).unwrap();
        let permissions = fs::metadata(dir.path()).unwrap().permissions();
        fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o500)).unwrap();
        let (recent, corrupted) = load_recent(dir.path().to_owned());
        fs::set_permissions(dir.path(), permissions).unwrap();
        assert!(corrupted);
        assert!(recent.startup_selection().is_none());
        assert!(!recent.registrations_complete());
        assert!(fs::read(dir.path().join(FILE_NAME)).unwrap() == old);
    }

    #[test]
    fn removing_connection_retires_only_unretained_local_key_grants() {
        let dir = tempfile::tempdir().unwrap();
        let (recent, _) = load_recent(dir.path().to_owned());
        let mut remote = vault("synthetic-remote-registered");
        remote.source = VaultSource::WebDav {
            connection_id: "synthetic-connection".into(),
            remote_path: "/synthetic.kdbx".into(),
        };
        remote.key_file = Some(crate::FileSelection {
            reference: "synthetic-shared-key".into(),
            display_name: Some("synthetic.keyx".into()),
            directory: None,
            writable: None,
        });
        remote.quick_unlock = Some(QuickUnlock {
            requires_password: true,
            account: "synthetic-quick".into(),
            version: 1,
        });
        recent.store_entry(remote.clone(), true).unwrap();
        assert!(recent.forget_id(&remote.id).unwrap());
        let mut local = vault("synthetic-local");
        local.key_file = remote.key_file.clone();
        recent.store_entry(local.clone(), true).unwrap();
        let mut other_remote = vault("synthetic-remote-exclusive");
        other_remote.source = remote.source.clone();
        other_remote.key_file = Some(crate::FileSelection {
            reference: "synthetic-exclusive-key".into(),
            ..remote.key_file.unwrap()
        });
        recent.store_entry(other_remote, true).unwrap();
        let removed = recent.remove_by_connection("synthetic-connection").unwrap();
        assert!(removed.vault_ids.len() == 2);
        assert!(
            removed.retired_refs.len() == 1 && removed.retired_refs[0] == "synthetic-exclusive-key"
        );
        assert!(removed.quick_unlock_accounts == ["synthetic-quick"]);
        let (reloaded, corrupted) = load_recent(dir.path().to_owned());
        assert!(!corrupted);
        assert!(reloaded.all_entries().len() == 1);
        assert!(reloaded.startup_selection().unwrap() == local);
    }

    #[test]
    fn missing_file_loads_empty_without_corruption() {
        let dir = temp_dir();
        let (recent, corrupted) = load_recent(dir.clone());
        assert!(recent.list().is_empty());
        assert!(!corrupted);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn record_deduplicates_by_id_and_moves_to_front() {
        let dir = temp_dir();
        let (recent, _) = load_recent(dir.clone());
        recent.store_entry(vault("a"), true).unwrap();
        recent.store_entry(vault("b"), true).unwrap();
        assert!(recent.store_entry(vault("a"), true).unwrap().is_empty());
        assert_eq!(references(&recent), ["a", "b"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn unrelated_grants_at_the_same_path_do_not_share_identity() {
        let (r, _) = load_recent(temp_dir());
        r.store_entry(vault("a"), true).unwrap();
        r.store_entry(vault("b"), true).unwrap();
        let mut again = vault("a");
        again.id = "new-object".into();
        again.source = VaultSource::Local {
            reference: "a-new".into(),
        };
        assert!(r.store_entry(again, true).unwrap().is_empty());
        let refs: Vec<_> = r
            .list()
            .into_iter()
            .filter_map(|v| v.source.local_reference().map(str::to_owned))
            .collect();
        assert_eq!(refs, ["a-new", "b", "a"]);
    }

    #[test]
    fn record_keeps_five_and_returns_evicted_reference() {
        let dir = temp_dir();
        let (recent, _) = load_recent(dir.clone());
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
        let (recent, _) = load_recent(dir.path().to_owned());
        let mut registered = vault("registered");
        registered.key_file = Some(crate::FileSelection {
            reference: "synthetic-key-grant".into(),
            display_name: Some("synthetic.keyx".into()),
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
        let (reloaded, corrupt) = load_recent(dir.path().to_owned());
        assert!(!corrupt);
        assert!(!reloaded.list().contains(&registered));
        assert!(reloaded.all_entries().contains(&registered));
    }

    #[test]
    fn removing_an_evicted_registration_returns_only_unretained_references() {
        let dir = tempfile::tempdir().unwrap();
        let (recent, _) = load_recent(dir.path().to_owned());
        let mut registered = vault("registered");
        registered.key_file = Some(crate::FileSelection {
            reference: "shared-key-grant".into(),
            display_name: Some("synthetic.keyx".into()),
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
        let (reloaded, corrupt) = load_recent(dir.path().to_owned());
        assert!(!corrupt);
        assert!(reloaded.registrations_complete());
        assert_eq!(reloaded.all_entries().len(), 1);
    }

    #[test]
    fn forget_removes_entry_and_persists() {
        let dir = temp_dir();
        let (recent, _) = load_recent(dir.clone());
        recent.store_entry(vault("a"), true).unwrap();
        recent.store_entry(vault("b"), true).unwrap();
        assert!(recent.forget_id("a").unwrap());
        assert!(!recent.forget_id("a").unwrap());
        assert_eq!(references(&recent), ["b"]);
        let (reloaded, _) = load_recent(dir.clone());
        assert_eq!(references(&reloaded), ["b"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn mark_unavailable_persists_and_keeps_record() {
        let dir = temp_dir();
        let (recent, _) = load_recent(dir.clone());
        recent.store_entry(vault("a"), true).unwrap();
        recent
            .mark_unavailable("a", Some(UnavailableReason::PermissionDenied))
            .unwrap();
        let (reloaded, _) = load_recent(dir.clone());
        assert_eq!(
            reloaded.list()[0].unavailable_reason,
            Some(UnavailableReason::PermissionDenied)
        );
        reloaded
            .mark_unavailable("a", Some(UnavailableReason::NotFound))
            .unwrap();
        assert_eq!(
            load_recent(dir.clone()).0.list()[0].unavailable_reason,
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
        let (recent, corrupted) = load_recent(dir.clone());
        assert!(corrupted);
        assert!(recent.list().is_empty());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn corrupted_file_loads_empty_and_reports_corruption() {
        let dir = temp_dir();
        fs::write(dir.join(FILE_NAME), b"{ not json").unwrap();
        let (recent, corrupted) = load_recent(dir.clone());
        assert!(recent.list().is_empty());
        assert!(corrupted);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn reload_keeps_order_and_leaves_no_temp_file() {
        let dir = temp_dir();
        let (recent, _) = load_recent(dir.clone());
        for r in ["a", "b", "c"] {
            recent.store_entry(vault(r), true).unwrap();
        }
        let (reloaded, corrupted) = load_recent(dir.clone());
        assert!(!corrupted);
        assert_eq!(reloaded.list(), recent.list());
        assert_eq!(references(&reloaded), ["c", "b", "a"]);
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn concurrent_records_stay_within_limit() {
        let dir = temp_dir();
        let (recent, _) = load_recent(dir.clone());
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

    #[test]
    fn store_entry_uses_injected_clock_fallback_only_when_promoted_without_timestamp() {
        use std::sync::atomic::AtomicU64;

        struct FakeClock(AtomicU64);
        impl crate::Clock for FakeClock {
            fn wall_ms(&self) -> u64 {
                self.0.load(Ordering::SeqCst)
            }
            fn monotonic_ms(&self) -> u64 {
                self.0.load(Ordering::SeqCst)
            }
        }

        let dir = tempfile::tempdir().unwrap();
        let clock = Arc::new(FakeClock(AtomicU64::new(1_700_000_123_000)));
        let (recent, corrupted) =
            RecentVaults::load_with_clock(dir.path().to_owned(), clock.clone());
        assert!(!corrupted);

        let mut missing = vault("missing-ts");
        missing.last_opened_ms = None;
        recent.store_entry(missing, true).unwrap();
        assert_eq!(recent.list()[0].last_opened_ms, Some(1_700_000_123_000));

        clock.0.store(1_700_000_999_000, Ordering::SeqCst);
        let mut explicit = vault("explicit-ts");
        explicit.last_opened_ms = Some(42);
        recent.store_entry(explicit, true).unwrap();
        assert_eq!(recent.list()[0].last_opened_ms, Some(42));

        let mut unpromoted = vault("unpromoted");
        unpromoted.last_opened_ms = None;
        recent.store_entry(unpromoted.clone(), true).unwrap();
        assert_eq!(recent.list()[0].last_opened_ms, Some(1_700_000_999_000));
        recent.store_entry(unpromoted, false).unwrap();
        assert_eq!(recent.list()[0].last_opened_ms, None);
    }

    #[test]
    fn legacy_records_with_string_file_name_and_key_file_display_name_load_as_some_while_missing_names_persist_none()
     {
        let dir = tempfile::tempdir().unwrap();
        let legacy = br#"{
            "registrations_complete":true,
            "vaults":[{
                "id":"legacy-1",
                "source":{"kind":"local","reference":"ref-1"},
                "key_file":{"reference":"key-1","display_name":"legacy.keyx","directory":"/syn","writable":false},
                "display_name":null,
                "file_name":"legacy.kdbx",
                "directory":"/syn",
                "kdbx_minor":1
            }],
            "registrations":[]
        }"#;
        fs::write(dir.path().join(FILE_NAME), legacy).unwrap();
        let (recent, corrupted) = load_recent(dir.path().to_owned());
        assert!(!corrupted);
        let first = recent.startup_selection().unwrap();
        assert_eq!(first.file_name.as_deref(), Some("legacy.kdbx"));
        assert_eq!(
            first
                .key_file
                .as_ref()
                .and_then(|k| k.display_name.as_deref()),
            Some("legacy.keyx")
        );

        let mut missing = vault("missing-names");
        missing.display_name = None;
        missing.file_name = None;
        missing.key_file = Some(crate::FileSelection {
            reference: "key-missing".into(),
            display_name: None,
            directory: None,
            writable: Some(true),
        });
        recent.store_entry(missing, true).unwrap();

        let (reloaded, corrupted) = load_recent(dir.path().to_owned());
        assert!(!corrupted);
        let loaded = reloaded.startup_selection().unwrap();
        assert_eq!(loaded.id, "missing-names");
        assert_eq!(loaded.display_name, None);
        assert_eq!(loaded.file_name, None);
        assert_eq!(
            loaded
                .key_file
                .as_ref()
                .and_then(|k| k.display_name.as_deref()),
            None
        );
    }
}
