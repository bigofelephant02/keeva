//! A paid, per-query group-path index. No field contents or persistent cache.
use super::*;
use keepass::db::GroupId;
use std::collections::HashSet;
pub(super) struct Matches {
    ids: HashSet<GroupId>,
    _lease: resident::Lease,
}
impl Matches {
    pub(super) fn contains(&self, id: GroupId) -> bool {
        self.ids.contains(&id)
    }
}
pub(super) fn matching(database: &Database, query: &str) -> Result<Matches, CoreError> {
    // Pay before allocating traversal/index buckets or Unicode case conversions.
    // Factor four covers case expansion; 256/node covers simultaneous vector
    // growth and HashSet bucket rehashing with GroupId and traversal metadata.
    let charge = database
        .iter_all_groups()
        .try_fold(65536usize, |n, group| {
            n.checked_add(256)
                .and_then(|n| {
                    group
                        .name
                        .len()
                        .checked_mul(4)
                        .and_then(|s| n.checked_add(s))
                })
                .ok_or(CoreError::ResourceLimit)
        })?;
    let lease = resident::shared().reserve(charge)?;
    let mut ids = HashSet::new();
    let mut stack = vec![(database.root().id(), false)];
    let mut visited = 0u64;
    let bin = recycle::bin(database);
    while let Some((id, ancestor_matches)) = stack.pop() {
        visited += 1;
        if visited > 100_000 {
            return Err(CoreError::ResourceLimit);
        }
        if bin == Some(id) {
            continue;
        }
        let group = database.group(id).ok_or(CoreError::Internal)?;
        let matched = ancestor_matches || group.name.to_lowercase().contains(query);
        if matched {
            ids.insert(id);
        }
        stack.extend(group.group_ids().map(|child| (child, matched)));
    }
    Ok(Matches { ids, _lease: lease })
}

/// Search only the selected group's ancestry, stopping at the recycle root
/// where the browsing scope starts a separate tree.
pub(super) fn selected_path_matches(
    database: &Database,
    mut id: GroupId,
    query: &str,
) -> Result<bool, CoreError> {
    let bin = recycle::bin(database);
    for _ in 0..100_000 {
        let group = database.group(id).ok_or(CoreError::Internal)?;
        let bytes = group
            .name
            .len()
            .checked_mul(4)
            .ok_or(CoreError::ResourceLimit)?;
        let _lease = resident::shared().reserve(bytes)?;
        if group.name.to_lowercase().contains(query) {
            return Ok(true);
        }
        if bin == Some(id) {
            return Ok(false);
        }
        let Some(parent) = group.parent() else {
            return Ok(false);
        };
        id = parent.id();
    }
    Err(CoreError::ResourceLimit)
}

#[cfg(test)]
mod tests {
    use super::*;
    use vault_application::workspace_entries::{EntryOrder, WorkspaceEntryQuery};

    #[test]
    fn group_path_search_covers_descendants_and_all_pages_but_never_recycle_or_secrets() {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let root = db.root().id();
        db.root_mut().name = "合成ROOT".into();
        let parent = {
            let mut parent = db.root_mut();
            let mut group = parent.add_group();
            group.name = "Finance 合成".into();
            group.id()
        };
        let child = {
            let mut parent = db.group_mut(parent).unwrap();
            let mut group = parent.add_group();
            group.name = "Web".into();
            group.id()
        };
        let bin = {
            let mut parent = db.root_mut();
            let mut group = parent.add_group();
            group.name = "Finance deleted".into();
            group.id()
        };
        db.meta.recyclebin_uuid = Some(bin.uuid());
        db.meta.recyclebin_enabled = Some(true);
        for index in 0..205 {
            let mut group = db.group_mut(child).unwrap();
            let mut entry = group.add_entry();
            entry.set_unprotected(fields::TITLE, format!("Synthetic item {index}"));
            entry.set_protected(fields::PASSWORD, "synthetic secret query");
            entry.set_protected(fields::USERNAME, "synthetic protected username");
            entry.set_unprotected(fields::NOTES, "synthetic private note");
        }
        let (deleted_entry, recycled_child, child_entry) = {
            let mut bin = db.group_mut(bin).unwrap();
            let mut entry = bin.add_entry();
            entry.set_unprotected(fields::TITLE, "Finance deleted item");
            entry.tags = vec!["shared".into(), "deleted-only".into()];
            let deleted_entry = entry.id().uuid().to_string();
            let mut child = bin.add_group();
            child.name = "Synthetic archive".into();
            let recycled_child = child.id().uuid().to_string();
            let mut entry = child.add_entry();
            entry.set_unprotected(fields::TITLE, "Finance deleted child item");
            entry.tags = vec!["shared".into()];
            entry.set_protected(fields::USERNAME, "synthetic protected username");
            entry.set_protected(fields::PASSWORD, "synthetic secret query");
            (deleted_entry, recycled_child, entry.id().uuid().to_string())
        };
        let active_entry = {
            let mut group = db.group_mut(root).unwrap();
            let mut entry = group.add_entry();
            entry.set_unprotected(fields::TITLE, "Synthetic outside");
            entry.tags = vec!["shared".into()];
            entry.id().uuid().to_string()
        };
        let mut encrypted = Vec::new();
        db.save(
            &mut encrypted,
            DatabaseKey::new().with_password("synthetic search only"),
        )
        .unwrap();
        let host = vault_application::CoreHost::default();
        let token = host
            .unlock(&KdbxCodec, &encrypted, "synthetic search only")
            .unwrap();
        let page = host.search(token, "FINANCE 合成", 200, 100).unwrap();
        assert_eq!((page.total, page.entries.len()), (205, 5));
        assert_eq!(host.search(token, "web", 0, 100).unwrap().total, 205);
        assert_eq!(host.search(token, "合成root", 0, 100).unwrap().total, 206);
        assert_eq!(host.search(token, "deleted", 0, 100).unwrap().total, 0);
        for query in [
            "synthetic secret query",
            "synthetic protected username",
            "synthetic private note",
        ] {
            assert_eq!(host.search(token, query, 0, 100).unwrap().total, 0);
        }
        let bin = bin.uuid().to_string();
        let active_group = child.uuid().to_string();
        let workspace_search = |group, search| {
            host.workspace_entries(
                token,
                0,
                WorkspaceEntryQuery {
                    search,
                    group: Some(group),
                    tag: None,
                    favorites: None,
                    order: EntryOrder::Title,
                    descending: false,
                },
            )
        };
        let top = workspace_search(&bin, "DELETED").unwrap();
        assert_eq!(top.total, 1);
        assert_eq!(top.entries[0].id, deleted_entry);
        let nested = workspace_search(&recycled_child, "Finance deleted").unwrap();
        assert_eq!(nested.total, 1);
        assert_eq!(nested.entries[0].id, child_entry);
        assert!(nested.entries[0].recycle_origin.is_some());
        assert!(workspace_search(&bin, "").unwrap().entries == top.entries);
        assert!(workspace_search(&recycled_child, "").unwrap().entries == nested.entries);
        assert_eq!(workspace_search(&bin, "合成root").unwrap().total, 0);
        assert_eq!(
            workspace_search(&recycled_child, "合成root").unwrap().total,
            0
        );
        assert_eq!(
            workspace_search(&active_group, "合成root").unwrap().total,
            205
        );
        assert_eq!(workspace_search(&active_group, "web").unwrap().total, 205);
        assert_eq!(host.tag_catalog(token).unwrap(), ["shared"]);
        let tagged = host.page_by_tag(token, "shared", 0, 100).unwrap();
        assert_eq!(tagged.total, 1);
        assert_eq!(tagged.entries[0].id, active_entry);
        let workspace_tag = |group: Option<&str>, search: &str, tag: &str| {
            host.workspace_entries(
                token,
                0,
                WorkspaceEntryQuery {
                    search,
                    group,
                    tag: Some(tag),
                    favorites: None,
                    order: EntryOrder::Title,
                    descending: false,
                },
            )
        };
        let live = workspace_tag(None, "", "shared").unwrap();
        assert_eq!(live.total, 1);
        assert_eq!(live.entries[0].id, active_entry);
        assert_eq!(workspace_tag(None, "deleted", "shared").unwrap().total, 0);
        assert!(workspace_tag(Some(&bin), "", "shared").unwrap().entries == top.entries);
        assert!(
            workspace_tag(Some(&recycled_child), "deleted", "shared")
                .unwrap()
                .entries
                == nested.entries
        );
        assert_eq!(
            workspace_tag(Some(&recycled_child), "deleted", "deleted-only")
                .unwrap()
                .total,
            0
        );
        assert_eq!(
            workspace_tag(Some(&recycled_child), "unmatched", "shared")
                .unwrap()
                .total,
            0
        );
        for query in ["synthetic secret query", "synthetic protected username"] {
            assert_eq!(workspace_search(&recycled_child, query).unwrap().total, 0);
        }
        host.lock(token.handle).unwrap();
        assert!(host.search(token, "finance", 0, 100).is_err());
        assert!(matches!(
            workspace_search(&bin, "deleted"),
            Err(CoreError::StaleEpoch)
        ));
    }
}
