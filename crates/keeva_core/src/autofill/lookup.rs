//! Per-snapshot autofill lookup cache shared across Chrome requests, web TOTP bind,
//! and Android system autofill. Stores only non-secret trash group IDs and parsed URL/domain
//! match keys; keyed by authoritative `(epoch, generation, library)` and cleared on lock.

use std::collections::{HashMap, HashSet};
use std::fmt;

use keepass::Database;
use keepass::db::{EntryId, EntryRef, GroupId, fields};

use super::OTP_FIELD;
use super::matching::{MatchLevel, ParsedWebUrl, Target};
use super::requests::Vault;
use crate::session::workspace::trash_groups;

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum CachedUrl {
    Empty,
    Invalid,
    AndroidApp(String),
    Web(ParsedWebUrl),
}

impl CachedUrl {
    pub(crate) fn parse(raw: &str) -> Self {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Self::Empty;
        }
        if let Some(pkg) = extract_android_app_package(trimmed) {
            return Self::AndroidApp(pkg.to_owned());
        }
        match ParsedWebUrl::parse(trimmed) {
            Some(web) => Self::Web(web),
            None => Self::Invalid,
        }
    }

    pub(crate) fn classify_web(&self, target: &Target) -> Option<MatchLevel> {
        match self {
            Self::Empty => Some(MatchLevel::Manual),
            Self::Web(web) => target.classify_parsed(web),
            Self::AndroidApp(_) | Self::Invalid => None,
        }
    }
}

pub(crate) struct CachedEntry {
    pub(crate) entry_id: EntryId,
    pub(crate) standard_url: CachedUrl,
    pub(crate) standard_url_protected: bool,
    pub(crate) extra_system_urls: Box<[CachedUrl]>,
}

#[derive(Clone, PartialEq, Eq)]
struct SnapshotKey {
    epoch: u64,
    generation: u64,
    library: String,
}

pub(crate) struct SnapshotLookup {
    trash: HashSet<GroupId>,
    entries: Vec<CachedEntry>,
    by_id: HashMap<EntryId, usize>,
}

impl SnapshotLookup {
    fn build(db: &Database) -> Self {
        let trash = trash_groups(db);
        let mut entries = Vec::new();
        let mut by_id = HashMap::new();

        for entry in db.iter_all_entries() {
            if trash.contains(&entry.parent().id()) {
                continue;
            }
            let entry_id = entry.id();
            let (standard_url, standard_url_protected) = match entry.fields.get(fields::URL) {
                Some(value) => (CachedUrl::parse(value.get().as_str()), value.is_protected()),
                None => (CachedUrl::Empty, false),
            };
            let extra_system_urls = collect_extra_system_urls(&entry);
            let idx = entries.len();
            entries.push(CachedEntry {
                entry_id,
                standard_url,
                standard_url_protected,
                extra_system_urls,
            });
            by_id.insert(entry_id, idx);
        }

        Self {
            trash,
            entries,
            by_id,
        }
    }

    pub(crate) fn entries(&self) -> &[CachedEntry] {
        &self.entries
    }

    pub(crate) fn entry(&self, entry_id: EntryId) -> Option<&CachedEntry> {
        self.by_id.get(&entry_id).map(|&idx| &self.entries[idx])
    }

    #[cfg(test)]
    pub(crate) fn is_trashed_group(&self, group_id: GroupId) -> bool {
        self.trash.contains(&group_id)
    }
}

#[derive(Default)]
pub(crate) struct AutofillLookupCache {
    snapshot: Option<SnapshotKey>,
    lookup: Option<SnapshotLookup>,
    #[cfg(test)]
    build_count: usize,
}

impl fmt::Debug for AutofillLookupCache {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AutofillLookupCache")
            .field("cached", &self.lookup.is_some())
            .field(
                "trash_groups",
                &self.lookup.as_ref().map_or(0, |l| l.trash.len()),
            )
            .field(
                "active_entries",
                &self.lookup.as_ref().map_or(0, |l| l.entries.len()),
            )
            .finish_non_exhaustive()
    }
}

impl AutofillLookupCache {
    pub(crate) fn clear(&mut self) {
        self.snapshot = None;
        self.lookup = None;
    }

    pub(crate) fn sync_vault(&mut self, vault: Vault<'_>) -> Option<&SnapshotLookup> {
        let Vault::Open {
            epoch,
            generation,
            library,
            database,
        } = vault
        else {
            self.clear();
            return None;
        };

        let matches = self.lookup.is_some()
            && self.snapshot.as_ref().is_some_and(|k| {
                k.epoch == epoch && k.generation == generation && k.library == library
            });
        if !matches {
            let built = SnapshotLookup::build(database);
            self.snapshot = Some(SnapshotKey {
                epoch,
                generation,
                library: library.to_owned(),
            });
            self.lookup = Some(built);
            #[cfg(test)]
            {
                self.build_count += 1;
            }
        }
        self.lookup.as_ref()
    }

    #[cfg(test)]
    pub(crate) fn build_count(&self) -> usize {
        self.build_count
    }

    #[cfg(test)]
    pub(crate) fn is_populated(&self) -> bool {
        self.lookup.is_some()
    }
}

pub(crate) fn is_entry_in_recycle_bin(db: &Database, entry: &EntryRef<'_>) -> bool {
    crate::view::is_group_in_recycle_bin(db, entry.parent().id())
}

fn extract_android_app_package(raw: &str) -> Option<&str> {
    let trimmed = raw.trim();
    let prefix = trimmed.get(..13)?;
    if !prefix.eq_ignore_ascii_case("androidapp://") {
        return None;
    }
    let rest = trimmed.get(13..)?.trim();
    let pkg = rest.split(['/', '?', '#']).next()?.trim();
    (!pkg.is_empty()).then_some(pkg)
}

const KEEPASSXC_BROWSER_SETTINGS_KEY: &str = "KeePassXC-Browser Settings";

fn collect_keepassxc_additional_urls(entry: &EntryRef<'_>, urls: &mut Vec<CachedUrl>) {
    let Some(keepass::db::CustomDataValue::String(raw)) = entry
        .custom_data
        .get(KEEPASSXC_BROWSER_SETTINGS_KEY)
        .and_then(|item| item.value.as_ref())
    else {
        return;
    };
    let Ok(value) = serde_json::from_str::<serde_json::Value>(raw) else {
        return;
    };
    let Some(list) = value
        .get("additional_urls")
        .or_else(|| value.get("additionalUrls"))
        .and_then(serde_json::Value::as_array)
    else {
        return;
    };
    for item in list {
        if let Some(raw_url) = item.as_str() {
            let trimmed = raw_url.trim();
            if !trimmed.is_empty() {
                urls.push(CachedUrl::parse(trimmed));
            }
        }
    }
}

fn collect_extra_system_urls(entry: &EntryRef<'_>) -> Box<[CachedUrl]> {
    let mut urls = Vec::new();
    for (name, value) in &entry.fields {
        if value.is_protected()
            || matches!(
                name.as_str(),
                fields::TITLE
                    | fields::USERNAME
                    | fields::PASSWORD
                    | fields::URL
                    | fields::NOTES
                    | OTP_FIELD
            )
        {
            continue;
        }
        let trimmed = value.get().as_str().trim();
        if trimmed.is_empty() {
            continue;
        }
        let is_url_like = trimmed
            .get(..13)
            .is_some_and(|s| s.eq_ignore_ascii_case("androidapp://"))
            || trimmed
                .get(..8)
                .is_some_and(|s| s.eq_ignore_ascii_case("https://"))
            || trimmed
                .get(..7)
                .is_some_and(|s| s.eq_ignore_ascii_case("http://"))
            || name.starts_with("KP2A_URL")
            || name.eq_ignore_ascii_case("AndroidApp");
        if is_url_like {
            urls.push(CachedUrl::parse(trimmed));
        }
    }
    collect_keepassxc_additional_urls(entry, &mut urls);
    urls.into_boxed_slice()
}

#[cfg(test)]
mod tests {
    use super::*;
    use keepass::db::GroupMut;

    fn add_entry(
        group: &mut GroupMut<'_>,
        title: &str,
        url: &str,
        url_protected: bool,
        extra: &[(&str, &str, bool)],
    ) -> EntryId {
        let mut entry = group.add_entry();
        entry.set_unprotected(fields::TITLE, title);
        if url_protected {
            entry.set_protected(fields::URL, url);
        } else {
            entry.set_unprotected(fields::URL, url);
        }
        for (k, v, prot) in extra {
            if *prot {
                entry.set_protected(*k, *v);
            } else {
                entry.set_unprotected(*k, *v);
            }
        }
        entry.id()
    }

    #[test]
    fn lookup_cache_tracks_snapshot_eviction_and_redacts_debug() {
        let mut db = Database::new();
        let active_id;
        let trash_id;
        {
            let mut root = db.root_mut();
            active_id = add_entry(
                &mut root,
                "Active",
                "https://login.example.com/auth",
                false,
                &[("KP2A_URL", "androidapp://com.example.shop", false)],
            );
            let mut bin = root.add_group();
            let mut nested = bin.add_group();
            let trashed_id = add_entry(
                &mut nested,
                "Trashed",
                "https://trash.example.com",
                false,
                &[],
            );
            let _ = trashed_id;
            trash_id = bin.id();
        }
        db.meta.recyclebin_enabled = Some(true);
        db.meta.recyclebin_uuid = Some(trash_id.uuid());

        let mut cache = AutofillLookupCache::default();
        let v1 = Vault::Open {
            epoch: 1,
            generation: 1,
            library: "lib-a",
            database: &db,
        };
        let lookup = cache.sync_vault(v1).expect("open vault builds cache");
        assert_eq!(lookup.entries().len(), 1);
        assert!(lookup.is_trashed_group(trash_id));
        assert!(lookup.entry(active_id).is_some());
        assert_eq!(
            lookup.entry(active_id).unwrap().extra_system_urls.as_ref(),
            &[CachedUrl::AndroidApp("com.example.shop".into())]
        );
        assert_eq!(cache.build_count(), 1);
        let debug = format!("{cache:?}");
        assert!(!debug.contains("lib-a"));
        assert!(!debug.contains("example.com"));

        assert!(cache.sync_vault(v1).is_some());
        assert_eq!(cache.build_count(), 1);

        assert!(
            cache
                .sync_vault(Vault::Open {
                    epoch: 1,
                    generation: 2,
                    library: "lib-a",
                    database: &db,
                })
                .is_some()
        );
        assert_eq!(cache.build_count(), 2);

        assert!(
            cache
                .sync_vault(Vault::Open {
                    epoch: 2,
                    generation: 2,
                    library: "lib-a",
                    database: &db,
                })
                .is_some()
        );
        assert_eq!(cache.build_count(), 3);

        assert!(
            cache
                .sync_vault(Vault::Open {
                    epoch: 2,
                    generation: 2,
                    library: "lib-b",
                    database: &db,
                })
                .is_some()
        );
        assert_eq!(cache.build_count(), 4);

        assert!(
            cache
                .sync_vault(Vault::Locked {
                    epoch: 2,
                    library: "lib-b"
                })
                .is_none()
        );
        assert!(!cache.is_populated());
        assert!(cache.sync_vault(Vault::Unavailable).is_none());
        assert!(!cache.is_populated());

        let active_ref = db.entry(active_id).unwrap();
        assert!(!is_entry_in_recycle_bin(&db, &active_ref));
    }

    #[test]
    fn lookup_cache_reads_keepassxc_additional_urls_and_bare_domains() {
        let mut db = Database::new();
        let entry_id;
        {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "Synthetic Portal");
            entry.set_unprotected(fields::URL, "baidu.com");
            entry.custom_data.insert(
                KEEPASSXC_BROWSER_SETTINGS_KEY.to_owned(),
                keepass::db::CustomDataItem {
                    value: Some(keepass::db::CustomDataValue::String(
                        r#"{"additional_urls":["https://passport.baidu.com","sso.example.test"]}"#
                            .to_owned(),
                    )),
                    last_modification_time: None,
                },
            );
            entry_id = entry.id();
        }
        let mut cache = AutofillLookupCache::default();
        let lookup = cache
            .sync_vault(Vault::Open {
                epoch: 1,
                generation: 1,
                library: "lib-extra",
                database: &db,
            })
            .expect("open vault builds cache");
        let cached = lookup.entry(entry_id).expect("cached entry exists");
        let passport = Target::new("https://passport.baidu.com", "https://passport.baidu.com")
            .expect("valid target");
        let sso =
            Target::new("https://sso.example.test", "https://sso.example.test").expect("valid");
        assert_eq!(
            cached.standard_url.classify_web(&passport),
            Some(MatchLevel::Domain)
        );
        assert_eq!(cached.extra_system_urls.len(), 2);
        assert_eq!(
            cached.extra_system_urls[0].classify_web(&passport),
            Some(MatchLevel::Exact)
        );
        assert_eq!(
            cached.extra_system_urls[1].classify_web(&sso),
            Some(MatchLevel::Exact)
        );
    }
}
