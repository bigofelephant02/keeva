//! 只读视图：分组树、条目列表、条目详情、显示与复制字段。
//! 回收站内的分组与条目不出现在视图中；受保护字段默认不返回值。

use keepass::Database;
use keepass::db::{EntryRef, GroupId, Value};
use zeroize::Zeroizing;

use crate::session::{Core, OpenError, Reply};

/// 分组树节点。`entry_count` 只计本分组直接包含的条目。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GroupNode {
    pub id: String,
    pub name: String,
    pub children: Vec<GroupNode>,
    pub entry_count: u32,
}

/// 列表行。`username` 受保护时为 None。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntrySummary {
    pub id: String,
    pub title: Option<String>,
    pub username: Option<String>,
    pub url: Option<String>,
}

/// 字段。`protected` 为 true 时 `value` 为 None。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FieldView {
    pub key: String,
    pub protected: bool,
    pub value: Option<String>,
}

/// 条目详情。时间为 UTC Unix 秒。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntryDetail {
    pub id: String,
    pub fields: Vec<FieldView>,
    pub tags: Vec<String>,
    /// 备注明文；受保护或不存在时为 None。
    pub notes: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
}

/// 树深度上限，防止异常结构导致死循环。
const MAX_DEPTH: usize = 100_000;

fn bin(db: &Database) -> Option<GroupId> {
    db.meta
        .recyclebin_uuid
        .map(GroupId::from_uuid)
        .filter(|id| *id != db.root().id() && db.group(*id).is_some())
}

fn recycled(db: &Database, mut id: GroupId) -> bool {
    let Some(bin) = bin(db) else {
        return false;
    };
    for _ in 0..MAX_DEPTH {
        if id == bin {
            return true;
        }
        match db.group(id).and_then(|g| g.parent().map(|p| p.id())) {
            Some(parent) => id = parent,
            None => return false,
        }
    }
    false
}

fn plain(value: Option<&Value<String>>) -> Option<String> {
    match value {
        Some(v) if !v.is_protected() => Some(v.get().clone()),
        _ => None,
    }
}

fn find_group(db: &Database, id: &str) -> Option<GroupId> {
    db.iter_all_groups()
        .map(|g| g.id())
        .find(|g| g.uuid().to_string() == id && !recycled(db, *g))
}

fn find_entry<'a>(db: &'a Database, id: &str) -> Option<EntryRef<'a>> {
    db.iter_all_entries()
        .find(|e| e.id().uuid().to_string() == id && !recycled(db, e.parent().id()))
}

fn node(db: &Database, id: GroupId, depth: usize) -> Option<GroupNode> {
    let group = db.group(id)?;
    let skip = bin(db);
    let children = if depth >= MAX_DEPTH {
        vec![]
    } else {
        group
            .group_ids()
            .filter(|c| Some(*c) != skip)
            .filter_map(|c| node(db, c, depth + 1))
            .collect()
    };
    Some(GroupNode {
        id: id.uuid().to_string(),
        name: group.name.clone(),
        children,
        entry_count: u32::try_from(group.entry_ids().count()).unwrap_or(u32::MAX),
    })
}

fn flatten<T>(r: Result<Result<T, OpenError>, OpenError>) -> Result<T, OpenError> {
    r.and_then(|x| x)
}

impl Core {
    /// 分组树，根节点为库根分组。回收站及其子树不出现。
    pub fn list_groups(&self) -> Result<GroupNode, OpenError> {
        flatten(self.with_database(|db| node(db, db.root().id(), 0).ok_or(OpenError::NoSuchItem)))
    }

    /// 条目列表。`None` 表示全部条目；回收站内条目不返回。
    /// 按标题（不区分大小写）排序，标题相同时按 id 排序。
    pub fn list_entries(&self, group_id: Option<&str>) -> Result<Vec<EntrySummary>, OpenError> {
        flatten(self.with_database(|db| {
            let scope = match group_id {
                Some(id) => Some(find_group(db, id).ok_or(OpenError::NoSuchItem)?),
                None => None,
            };
            let mut list: Vec<EntrySummary> = db
                .iter_all_entries()
                .filter(|e| {
                    let parent = e.parent().id();
                    match scope {
                        Some(g) => parent == g,
                        None => !recycled(db, parent),
                    }
                })
                .map(|e| EntrySummary {
                    id: e.id().uuid().to_string(),
                    title: plain(e.fields.get(keepass::db::fields::TITLE)),
                    username: plain(e.fields.get(keepass::db::fields::USERNAME)),
                    url: plain(e.fields.get(keepass::db::fields::URL)),
                })
                .collect();
            list.sort_by(|a, b| {
                let ka = a.title.as_deref().unwrap_or("").to_lowercase();
                let kb = b.title.as_deref().unwrap_or("").to_lowercase();
                ka.cmp(&kb).then_with(|| a.id.cmp(&b.id))
            });
            Ok(list)
        }))
    }

    /// 条目详情。字段按 key 排序；受保护字段不带值。
    pub fn get_entry(&self, id: &str) -> Result<EntryDetail, OpenError> {
        flatten(self.with_database(|db| {
            let e = find_entry(db, id).ok_or(OpenError::NoSuchItem)?;
            let mut fields: Vec<FieldView> = e
                .fields
                .iter()
                .map(|(k, v)| FieldView {
                    key: k.clone(),
                    protected: v.is_protected(),
                    value: plain(Some(v)),
                })
                .collect();
            fields.sort_by(|a, b| a.key.cmp(&b.key));
            Ok(EntryDetail {
                id: e.id().uuid().to_string(),
                fields,
                tags: e.tags.clone(),
                notes: plain(e.fields.get(keepass::db::fields::NOTES)),
                created_at: e.times.creation.map(|t| t.and_utc().timestamp()),
                modified_at: e.times.last_modification.map(|t| t.and_utc().timestamp()),
            })
        }))
    }

    /// 返回字段明文（含受保护字段）。
    pub fn reveal_field(&self, id: &str, key: &str) -> Result<Zeroizing<String>, OpenError> {
        flatten(self.with_database(|db| {
            let e = find_entry(db, id).ok_or(OpenError::NoSuchItem)?;
            let v = e.fields.get(key).ok_or(OpenError::NoSuchItem)?;
            Ok(Zeroizing::new(v.get().clone()))
        }))
    }

    /// 把字段明文交给 [`Core::copy_text`]，返回剪贴板效果指令。
    pub fn copy_field(&self, id: &str, key: &str) -> Result<Reply, OpenError> {
        let text = self.reveal_field(id, key)?;
        self.copy_text(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{Effect, Event, Outcome};
    use keepass::{DatabaseKey, config::KdfConfig, db::fields};

    const MASTER: &str = "synthetic-view-only";

    struct Ids {
        work: String,
        bin: String,
        alpha: String,
        trashed: String,
    }

    fn fixture() -> (Vec<u8>, Ids) {
        let mut db = Database::new();
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let mut root = db.root_mut();
        let alpha = {
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, "alpha");
            e.set_unprotected(fields::USERNAME, "synthetic-user");
            e.set_unprotected(fields::URL, "https://example.invalid");
            e.set_protected(fields::PASSWORD, "SYNTHETIC_SENTINEL");
            e.set_unprotected(fields::NOTES, "n");
            e.tags.push("t1".into());
            e.id().uuid().to_string()
        };
        {
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, "Beta");
            e.set_protected(fields::USERNAME, "hidden-user");
        }
        {
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, "ALPHA");
        }
        let work = {
            let mut g = root.add_group();
            g.name = "Work".into();
            g.add_entry().set_unprotected(fields::TITLE, "gamma");
            g.id()
        };
        let (bin, trashed) = {
            let mut g = root.add_group();
            g.name = "Recycle Bin".into();
            let t = {
                let mut e = g.add_entry();
                e.set_unprotected(fields::TITLE, "aaa-trashed");
                e.id().uuid().to_string()
            };
            g.add_group().name = "Old".into();
            (g.id(), t)
        };
        db.meta.recyclebin_uuid = Some(bin.uuid());
        let mut out = vec![];
        db.save(&mut out, DatabaseKey::new().with_password(MASTER))
            .unwrap();
        let ids = Ids {
            work: work.uuid().to_string(),
            bin: bin.uuid().to_string(),
            alpha,
            trashed,
        };
        (out, ids)
    }

    fn unlocked() -> (Core, Ids) {
        let (bytes, ids) = fixture();
        let core = Core::new();
        let reply = core.unlock("ref-view", MASTER).unwrap();
        let token = match reply.effects.last() {
            Some(Effect::ReadFile { token, .. }) => *token,
            other => panic!("expected ReadFile, got {other:?}"),
        };
        let r = core.report(
            Outcome::FileRead {
                token,
                result: Ok(bytes),
            },
            0,
        );
        assert_eq!(r.events, vec![Event::Unlocked]);
        (core, ids)
    }

    #[test]
    fn group_tree_hides_recycle_bin() {
        let (core, ids) = unlocked();
        let root = core.list_groups().unwrap();
        assert_eq!(root.entry_count, 3);
        assert_eq!(root.children.len(), 1);
        assert_eq!(root.children[0].id, ids.work);
        assert_eq!(root.children[0].name, "Work");
        assert_eq!(root.children[0].entry_count, 1);
        assert!(root.children.iter().all(|c| c.id != ids.bin));
    }

    #[test]
    fn entries_are_sorted_and_skip_recycled_and_protected_username() {
        let (core, ids) = unlocked();
        let all = core.list_entries(None).unwrap();
        let titles: Vec<_> = all.iter().map(|e| e.title.clone().unwrap()).collect();
        assert_eq!(titles.len(), 4);
        assert_eq!(titles[0].to_lowercase(), "alpha");
        assert_eq!(titles[1].to_lowercase(), "alpha");
        assert!(all[0].id < all[1].id);
        assert_eq!(&titles[2..], ["Beta", "gamma"]);
        assert!(all.iter().all(|e| e.id != ids.trashed));
        let beta = all
            .iter()
            .find(|e| e.title.as_deref() == Some("Beta"))
            .unwrap();
        assert_eq!(beta.username, None);
        let alpha = all.iter().find(|e| e.id == ids.alpha).unwrap();
        assert_eq!(alpha.username.as_deref(), Some("synthetic-user"));
        assert_eq!(alpha.url.as_deref(), Some("https://example.invalid"));

        let work = core.list_entries(Some(&ids.work)).unwrap();
        assert_eq!(work.len(), 1);
        assert_eq!(
            core.list_entries(Some(&ids.bin)),
            Err(OpenError::NoSuchItem)
        );
        assert_eq!(core.list_entries(Some("nope")), Err(OpenError::NoSuchItem));
    }

    #[test]
    fn entry_detail_hides_protected_values_and_reveal_returns_them() {
        let (core, ids) = unlocked();
        let d = core.get_entry(&ids.alpha).unwrap();
        let pw = d.fields.iter().find(|f| f.key == fields::PASSWORD).unwrap();
        assert!(pw.protected);
        assert_eq!(pw.value, None);
        assert_eq!(d.tags, vec!["t1".to_string()]);
        assert_eq!(d.notes.as_deref(), Some("n"));
        assert!(d.created_at.is_some() && d.modified_at.is_some());
        // 比较不打印明文。
        assert!(*core.reveal_field(&ids.alpha, fields::PASSWORD).unwrap() == "SYNTHETIC_SENTINEL");
        assert_eq!(
            core.reveal_field(&ids.alpha, "missing").err(),
            Some(OpenError::NoSuchItem)
        );
        assert_eq!(
            core.get_entry(&ids.trashed).err(),
            Some(OpenError::NoSuchItem)
        );
        assert_eq!(core.get_entry("nope").err(), Some(OpenError::NoSuchItem));
    }

    #[test]
    fn copy_field_emits_clipboard_write() {
        let (core, ids) = unlocked();
        let r = core.copy_field(&ids.alpha, fields::PASSWORD).unwrap();
        assert!(matches!(
            r.effects.last(),
            Some(Effect::ClipboardWrite { .. })
        ));
    }

    #[test]
    fn locked_core_returns_stale_session() {
        let (core, ids) = unlocked();
        core.lock();
        assert_eq!(core.list_groups().err(), Some(OpenError::StaleSession));
        assert_eq!(core.list_entries(None).err(), Some(OpenError::StaleSession));
        assert_eq!(
            core.get_entry(&ids.alpha).err(),
            Some(OpenError::StaleSession)
        );
        assert_eq!(
            core.reveal_field(&ids.alpha, fields::PASSWORD).err(),
            Some(OpenError::StaleSession)
        );
        assert_eq!(
            core.copy_field(&ids.alpha, fields::PASSWORD).err(),
            Some(OpenError::StaleSession)
        );
    }
}
