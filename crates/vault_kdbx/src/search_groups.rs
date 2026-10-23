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
    let mut stack = vec![(database.root().id(), false, 0u32)];
    let mut visited = 0u64;
    let bin = recycle::bin(database);
    while let Some((id, ancestor_matches, depth)) = stack.pop() {
        visited += 1;
        if visited > 100_000 || depth > 64 {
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
        stack.extend(group.group_ids().map(|child| (child, matched, depth + 1)));
    }
    Ok(Matches { ids, _lease: lease })
}

#[cfg(test)]
mod tests {
    use super::*;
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
        db.group_mut(bin)
            .unwrap()
            .add_entry()
            .set_unprotected(fields::TITLE, "Finance deleted item");
        db.group_mut(root)
            .unwrap()
            .add_entry()
            .set_unprotected(fields::TITLE, "Synthetic outside");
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
        host.lock(token.handle).unwrap();
        assert!(host.search(token, "finance", 0, 100).is_err());
    }
}
