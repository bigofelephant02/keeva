//! Per-snapshot browse index for unlocked workspaces.
use super::{
    EntryGlyphKind, Library, Order, Page, Query, RemoveMenuKind, Row, Scope, WriteRestriction,
    tag_id, title_key, trash_groups,
};
use crate::session::{OpenError, Unlocked};
use crate::template::Template;
use crate::view::{bin, entry_glyph, entry_tone_slot, plain};
use crate::{GroupNode, Token};
use keepass::Database;
use keepass::db::{GroupId, Icon, fields};
use std::collections::{BTreeSet, HashMap, HashSet};
use std::fmt;

#[cfg(test)]
thread_local! {
    static BUILD_COUNT: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[cfg(test)]
pub(super) fn reset_build_count() {
    BUILD_COUNT.with(|count| count.set(0));
}

#[cfg(test)]
pub(super) fn build_count() -> usize {
    BUILD_COUNT.with(std::cell::Cell::get)
}

struct IndexedGroup {
    id: GroupId,
    id_str: String,
    name: String,
    row_group_name: String,
    parent: Option<GroupId>,
    entry_count: u32,
    in_trash: bool,
    sorted_children: Vec<usize>,
    entry_indices: Vec<usize>,
}

struct IndexedEntry {
    row_id: String,
    raw_id_offset: usize,
    title: Option<String>,
    username: Option<String>,
    search_terms: Box<[String]>,
    title_rank: u32,
    title_section: char,
    group_idx: usize,
    in_trash: bool,
    has_valid_totp: bool,
    template: Option<Template>,
    icon_id: Option<u32>,
    custom_icon_id: Option<String>,
    created_at: Option<i64>,
    modified_at: Option<i64>,
    glyph: EntryGlyphKind,
    tone_slot: u8,
}

impl IndexedEntry {
    fn raw_id(&self) -> &str {
        &self.row_id[self.raw_id_offset..]
    }

    fn matches_search(&self, search: &str) -> bool {
        self.search_terms.iter().any(|term| term.contains(search))
    }

    fn to_row(
        &self,
        group: &IndexedGroup,
        favorites: &BTreeSet<String>,
        recycle_enabled: bool,
    ) -> Row {
        Row {
            id: self.row_id.clone(),
            title: self.title.clone(),
            username: self.username.clone(),
            group_id: group.id_str.clone(),
            group_name: group.row_group_name.clone(),
            favorite: !favorites.is_empty() && favorites.contains(self.raw_id()),
            safe_note: self.template == Some(Template::SecureNote),
            template: self.template,
            recycled: self.in_trash,
            icon_id: self.icon_id,
            custom_icon_id: self.custom_icon_id.clone(),
            created_at: self.created_at,
            modified_at: self.modified_at,
            title_section: self.title_section.to_string(),
            glyph: self.glyph,
            tone_slot: self.tone_slot,
            remove_menu: RemoveMenuKind::from_state(self.in_trash, recycle_enabled),
        }
    }
}

/// Cached per-snapshot read projection built lazily from decrypted `Database`.
/// Never caches device-local favorites and omits decrypted fields from `Debug`.
pub(in crate::session) struct BrowseIndex {
    snapshot: Token,
    workspace: String,
    recycle: Option<GroupId>,
    recycle_enabled: bool,
    trash: HashSet<GroupId>,
    root_group_id: GroupId,
    group_index: HashMap<GroupId, usize>,
    groups: Vec<IndexedGroup>,
    tags: Vec<String>,
    tag_entries: HashMap<String, Vec<usize>>,
    total_entries: u32,
    totp_entries: u32,
    entries: Vec<IndexedEntry>,
    active_entry_indices: Vec<usize>,
    totp_entry_indices: Vec<usize>,
    active_by_raw_id: HashMap<String, usize>,
}

impl fmt::Debug for BrowseIndex {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BrowseIndex")
            .field("snapshot", &self.snapshot)
            .field("total_entries", &self.total_entries)
            .field("entry_count", &self.entries.len())
            .field("group_count", &self.groups.len())
            .field("tag_count", &self.tags.len())
            .finish_non_exhaustive()
    }
}

pub(super) fn ensure(u: &mut Unlocked) -> &BrowseIndex {
    let rebuild = u
        .browse_index
        .as_ref()
        .is_none_or(|index| index.snapshot != u.snapshot || index.workspace != u.workspace);
    if rebuild {
        u.browse_index = Some(BrowseIndex::build(u.snapshot, &u.workspace, &u.database));
    }
    u.browse_index.as_ref().expect("browse index built")
}

impl BrowseIndex {
    pub(in crate::session) fn build(snapshot: Token, workspace: &str, db: &Database) -> Self {
        #[cfg(test)]
        BUILD_COUNT.with(|count| count.set(count.get() + 1));

        let recycle = bin(db);
        let recycle_enabled = db.meta.recyclebin_enabled != Some(false);
        let trash = trash_groups(db);
        let root_group_id = db.root().id();

        let mut groups = Vec::new();
        let mut group_keys = Vec::new();
        let mut group_index = HashMap::new();
        for g in db.iter_all_groups() {
            let id = g.id();
            let idx = groups.len();
            group_index.insert(id, idx);
            let id_str = id.uuid().to_string();
            let row_group_name = if id == root_group_id {
                String::new()
            } else {
                g.name.clone()
            };
            group_keys.push(title_key(&g.name));
            groups.push(IndexedGroup {
                id,
                id_str,
                name: g.name.clone(),
                row_group_name,
                parent: g.parent().map(|parent| parent.id()),
                entry_count: g.entry_ids().count() as u32,
                in_trash: trash.contains(&id),
                sorted_children: Vec::new(),
                entry_indices: Vec::new(),
            });
        }

        for g in db.iter_all_groups() {
            let idx = group_index[&g.id()];
            let mut children: Vec<usize> = g
                .group_ids()
                .filter_map(|child_id| group_index.get(&child_id).copied())
                .collect();
            children.sort_by(|&ia, &ib| {
                group_keys[ia]
                    .cmp(&group_keys[ib])
                    .then_with(|| groups[ia].id_str.cmp(&groups[ib].id_str))
            });
            groups[idx].sorted_children = children;
        }
        drop(group_keys);

        let raw_id_offset = workspace.len() + 1;
        let mut staged: Vec<(IndexedEntry, String, Vec<String>)> = Vec::new();
        for e in db.iter_all_entries() {
            let group_id = e.parent().id();
            let group_idx = group_index[&group_id];
            let in_trash = groups[group_idx].in_trash;
            let has_valid_totp = !in_trash
                && e.fields
                    .get(crate::session::totp::FIELD)
                    .is_some_and(|v| crate::totp::accepts_configuration(v.get()));
            let raw_id = e.id().uuid().to_string();
            let row_id = format!("{workspace}/{raw_id}");
            let title = plain(e.fields.get(fields::TITLE));
            let username = plain(e.fields.get(fields::USERNAME));
            let url = plain(e.fields.get(fields::URL));
            let search_terms = [title.as_deref(), username.as_deref(), url.as_deref()]
                .into_iter()
                .flatten()
                .filter(|value| !value.is_empty())
                .map(str::to_lowercase)
                .collect::<Vec<_>>()
                .into_boxed_slice();
            let key = title_key(title.as_deref().unwrap_or_default());
            let title_section = key
                .chars()
                .next()
                .filter(char::is_ascii_uppercase)
                .unwrap_or('#');
            let template = Template::from_entry(&e);
            let icon_id = match e.icon() {
                Some(Icon::BuiltIn(id)) => u32::try_from(*id).ok(),
                _ => None,
            };
            let custom_icon_id = match e.icon() {
                Some(Icon::Custom(id)) => Some(id.uuid().to_string()),
                _ => None,
            };
            let glyph = entry_glyph(template, template == Some(Template::SecureNote), icon_id);
            let tone_slot = entry_tone_slot(&raw_id);
            let entry_tags = if in_trash { Vec::new() } else { e.tags.clone() };
            staged.push((
                IndexedEntry {
                    row_id,
                    raw_id_offset,
                    title,
                    username,
                    search_terms,
                    title_rank: 0,
                    title_section,
                    group_idx,
                    in_trash,
                    has_valid_totp,
                    template,
                    icon_id,
                    custom_icon_id,
                    created_at: e.times.creation.map(|t| t.and_utc().timestamp()),
                    modified_at: e.times.last_modification.map(|t| t.and_utc().timestamp()),
                    glyph,
                    tone_slot,
                },
                key,
                entry_tags,
            ));
        }

        staged.sort_by(|(a, ka, _), (b, kb, _)| ka.cmp(kb).then_with(|| a.row_id.cmp(&b.row_id)));

        let mut entries: Vec<IndexedEntry> = Vec::with_capacity(staged.len());
        let mut active_entry_indices = Vec::new();
        let mut totp_entry_indices = Vec::new();
        let mut active_by_raw_id = HashMap::new();
        let mut active_tags = BTreeSet::new();
        let mut tag_entries: HashMap<String, Vec<usize>> = HashMap::new();
        let mut rank: u32 = 0;
        let mut prev_key: Option<String> = None;

        for (idx, (mut entry, key, entry_tags)) in staged.into_iter().enumerate() {
            if let Some(prev) = prev_key.as_deref()
                && prev != key
            {
                rank += 1;
            }
            prev_key = Some(key);
            entry.title_rank = rank;
            groups[entry.group_idx].entry_indices.push(idx);
            if !entry.in_trash {
                active_entry_indices.push(idx);
                if entry.has_valid_totp {
                    totp_entry_indices.push(idx);
                }
                active_by_raw_id.insert(entry.raw_id().to_owned(), idx);
                for tag in entry_tags {
                    active_tags.insert(tag.clone());
                    let list = tag_entries.entry(tag).or_default();
                    if list.last() != Some(&idx) {
                        list.push(idx);
                    }
                }
            }
            entries.push(entry);
        }

        let total_entries = active_entry_indices.len() as u32;
        let totp_entries = totp_entry_indices.len() as u32;
        let tags = active_tags.into_iter().collect();

        Self {
            snapshot,
            workspace: workspace.to_owned(),
            recycle,
            recycle_enabled,
            trash,
            root_group_id,
            group_index,
            groups,
            tags,
            tag_entries,
            total_entries,
            totp_entries,
            entries,
            active_entry_indices,
            totp_entry_indices,
            active_by_raw_id,
        }
    }

    pub(super) fn snapshot(&self) -> Token {
        self.snapshot
    }

    pub(super) fn is_in_trash(&self, group_id: GroupId) -> bool {
        self.trash.contains(&group_id)
    }

    pub(super) fn known_tags(&self) -> &[String] {
        &self.tags
    }

    pub(super) fn draft_groups(&self) -> Vec<super::DraftGroup> {
        let Some(&root_idx) = self.group_index.get(&self.root_group_id) else {
            return Vec::new();
        };
        let mut visited = HashSet::new();
        let mut out = Vec::new();
        self.collect_draft_groups(root_idx, 0, &mut visited, &mut out);
        out
    }

    fn collect_draft_groups(
        &self,
        group_idx: usize,
        depth: u32,
        visited: &mut HashSet<usize>,
        out: &mut Vec<super::DraftGroup>,
    ) {
        let group = &self.groups[group_idx];
        if Some(group.id) == self.recycle || group.in_trash || !visited.insert(group_idx) {
            return;
        }
        out.push(super::DraftGroup {
            id: group.id_str.clone(),
            name: group.name.clone(),
            depth,
            is_root: group.id == self.root_group_id,
        });
        for &child_idx in &group.sorted_children {
            self.collect_draft_groups(child_idx, depth + 1, visited, out);
        }
    }

    fn group_idx_by_str(&self, id: &str) -> Result<usize, OpenError> {
        let uuid = uuid::Uuid::parse_str(id).map_err(|_| OpenError::NoSuchItem)?;
        let id = GroupId::from_uuid(uuid);
        self.group_index
            .get(&id)
            .copied()
            .ok_or(OpenError::NoSuchItem)
    }

    fn group_node(&self, group_idx: usize, levels: u8, skip: Option<GroupId>) -> GroupNode {
        let group = &self.groups[group_idx];
        let children = if levels == 0 {
            Vec::new()
        } else {
            group
                .sorted_children
                .iter()
                .copied()
                .filter(|&child_idx| Some(self.groups[child_idx].id) != skip)
                .map(|child_idx| self.group_node(child_idx, levels - 1, skip))
                .collect()
        };
        GroupNode {
            id: group.id_str.clone(),
            name: group.name.clone(),
            entry_count: group.entry_count,
            children,
            remove_menu: RemoveMenuKind::from_state(group.in_trash, self.recycle_enabled),
        }
    }

    fn favorite_count(&self, favorites: &BTreeSet<String>) -> u32 {
        if favorites.is_empty() {
            return 0;
        }
        favorites
            .iter()
            .filter(|id| self.active_by_raw_id.contains_key(id.as_str()))
            .count() as u32
    }

    pub(super) fn scope_for_storage(
        &self,
        library: &str,
        scope: Scope,
    ) -> Result<(Scope, bool), OpenError> {
        match scope {
            Scope::Tag(tag) => {
                if self.tags.binary_search(&tag).is_err() {
                    return Err(OpenError::NoSuchItem);
                }
                Ok((Scope::Tag(tag_id(library, &tag)), false))
            }
            Scope::Group(ref id) => {
                let idx = self.group_idx_by_str(id)?;
                let recycled_group = self.groups[idx].in_trash;
                Ok((scope, recycled_group))
            }
            other => Ok((other, false)),
        }
    }

    pub(super) fn start(
        &self,
        prefs: &Library,
        active_scope: &Scope,
        navigation_depth: u8,
        write_restriction: Option<WriteRestriction>,
    ) -> Result<super::Start, OpenError> {
        let groups = self
            .group_index
            .get(&self.root_group_id)
            .copied()
            .map(|idx| self.group_node(idx, navigation_depth, self.recycle))
            .ok_or(OpenError::NoSuchItem)?;
        let recycle_groups = self
            .recycle
            .and_then(|id| self.group_index.get(&id).copied())
            .map(|idx| self.group_node(idx, navigation_depth, None).children)
            .unwrap_or_default();
        let scope = match active_scope {
            Scope::Tag(tag) => {
                if self.tags.binary_search(tag).is_ok() {
                    Scope::Tag(tag.clone())
                } else {
                    Scope::All
                }
            }
            Scope::Group(id) => match self.group_idx_by_str(id) {
                Ok(idx) if self.groups[idx].in_trash == prefs.recycled_group => {
                    Scope::Group(id.clone())
                }
                _ => Scope::All,
            },
            scope => scope.clone(),
        };
        Ok(super::Start {
            session: self.workspace.clone(),
            groups,
            recycle_groups,
            tags: self.tags.clone(),
            total_entries: self.total_entries,
            favorite_entries: self.favorite_count(&prefs.favorites),
            totp_entries: self.totp_entries,
            scope,
            write_restriction,
        })
    }

    fn filter_indices(&self, indices: &[usize], searching: bool, search: &str) -> Vec<usize> {
        if !searching {
            return indices.to_vec();
        }
        indices
            .iter()
            .copied()
            .filter(|&idx| self.entries[idx].matches_search(search))
            .collect()
    }

    fn search_group_subtree(&self, root_idx: usize, search: &str) -> Vec<usize> {
        let mut visited = HashSet::new();
        let mut stack = vec![root_idx];
        let mut matched = Vec::new();
        while let Some(idx) = stack.pop() {
            let group = &self.groups[idx];
            if Some(group.id) == self.recycle || !visited.insert(idx) {
                continue;
            }
            for &entry_idx in &group.entry_indices {
                let entry = &self.entries[entry_idx];
                if !entry.in_trash && entry.matches_search(search) {
                    matched.push(entry_idx);
                }
            }
            for &child_idx in &group.sorted_children {
                if Some(self.groups[child_idx].id) != self.recycle {
                    stack.push(child_idx);
                }
            }
        }
        matched
    }

    pub(super) fn browse(&self, prefs: &Library, q: Query<'_>) -> Result<Page, OpenError> {
        let scope_group_idx = match q.scope {
            Scope::Group(id) => Some(self.group_idx_by_str(id)?),
            Scope::Recycle => self
                .recycle
                .and_then(|id| self.group_index.get(&id).copied()),
            _ => None,
        };
        let search = q.text.trim().to_lowercase();
        let searching = !search.is_empty();
        let groups = if !searching && let Some(idx) = scope_group_idx {
            self.groups[idx]
                .sorted_children
                .iter()
                .copied()
                .filter(|&child_idx| Some(self.groups[child_idx].id) != self.recycle)
                .map(|child_idx| self.group_node(child_idx, 0, self.recycle))
                .collect()
        } else {
            Vec::new()
        };

        let (mut matched, already_title_asc) = match q.scope {
            Scope::All => (
                self.filter_indices(&self.active_entry_indices, searching, &search),
                true,
            ),
            Scope::Favorites => {
                let matched = if prefs.favorites.is_empty() {
                    Vec::new()
                } else {
                    prefs
                        .favorites
                        .iter()
                        .filter_map(|raw_id| self.active_by_raw_id.get(raw_id).copied())
                        .filter(|&idx| !searching || self.entries[idx].matches_search(&search))
                        .collect()
                };
                (matched, false)
            }
            Scope::Totp => (
                self.filter_indices(&self.totp_entry_indices, searching, &search),
                true,
            ),
            Scope::Tag(tag) => {
                let matched = self
                    .tag_entries
                    .get(tag)
                    .map(|indices| self.filter_indices(indices, searching, &search))
                    .unwrap_or_default();
                (matched, true)
            }
            Scope::Recycle => {
                let matched = if !searching && let Some(idx) = scope_group_idx {
                    self.groups[idx].entry_indices.clone()
                } else {
                    Vec::new()
                };
                (matched, true)
            }
            Scope::Group(_) if searching => {
                let root_idx = scope_group_idx.expect("resolved group");
                let matched = if self.groups[root_idx].in_trash {
                    Vec::new()
                } else {
                    self.search_group_subtree(root_idx, &search)
                };
                (matched, false)
            }
            Scope::Group(_) => {
                let idx = scope_group_idx.expect("resolved group");
                (self.groups[idx].entry_indices.clone(), true)
            }
        };

        let pin_favorites = matches!(q.scope, Scope::Totp) && !searching;
        if pin_favorites {
            matched.sort_unstable_by(|&ia, &ib| {
                let a = &self.entries[ia];
                let b = &self.entries[ib];
                let a_fav = !prefs.favorites.is_empty() && prefs.favorites.contains(a.raw_id());
                let b_fav = !prefs.favorites.is_empty() && prefs.favorites.contains(b.raw_id());
                let value = match q.order {
                    Order::Title => a.title_rank.cmp(&b.title_rank),
                    Order::Created => a.created_at.cmp(&b.created_at),
                    Order::Modified => a.modified_at.cmp(&b.modified_at),
                };
                b_fav
                    .cmp(&a_fav)
                    .then_with(|| if q.descending { value.reverse() } else { value })
                    .then_with(|| a.row_id.cmp(&b.row_id))
            });
        } else if !already_title_asc || !matches!(q.order, Order::Title) || q.descending {
            matched.sort_unstable_by(|&ia, &ib| {
                let a = &self.entries[ia];
                let b = &self.entries[ib];
                let value = match q.order {
                    Order::Title => a.title_rank.cmp(&b.title_rank),
                    Order::Created => a.created_at.cmp(&b.created_at),
                    Order::Modified => a.modified_at.cmp(&b.modified_at),
                };
                (if q.descending { value.reverse() } else { value })
                    .then_with(|| a.row_id.cmp(&b.row_id))
            });
        }

        let total = matched.len() as u32;
        let selected_matches = q
            .selected
            .is_some_and(|id| matched.iter().any(|&idx| self.entries[idx].row_id == id));
        let entries = matched
            .into_iter()
            .map(|idx| {
                let entry = &self.entries[idx];
                entry.to_row(
                    &self.groups[entry.group_idx],
                    &prefs.favorites,
                    self.recycle_enabled,
                )
            })
            .collect();
        let scope_name = scope_group_idx.map(|idx| self.groups[idx].name.clone());
        let parent_scope = if let Scope::Group(_) = q.scope {
            scope_group_idx
                .and_then(|idx| self.groups[idx].parent)
                .and_then(|parent_id| {
                    self.group_index
                        .get(&parent_id)
                        .copied()
                        .map(|parent_idx| (parent_id, parent_idx))
                })
                .map(|(parent_id, parent_idx)| {
                    if Some(parent_id) == self.recycle {
                        Scope::Recycle
                    } else if parent_id == self.root_group_id {
                        Scope::All
                    } else {
                        Scope::Group(self.groups[parent_idx].id_str.clone())
                    }
                })
        } else {
            None
        };
        let in_recycle = matches!(q.scope, Scope::Recycle)
            || scope_group_idx.is_some_and(|idx| self.groups[idx].in_trash);

        Ok(Page {
            groups,
            entries,
            total,
            total_entries: self.total_entries,
            favorite_entries: self.favorite_count(&prefs.favorites),
            totp_entries: self.totp_entries,
            selected_matches,
            scope_name,
            parent_scope,
            in_recycle,
            show_sections: !matches!(q.scope, Scope::Group(_) | Scope::Totp) && !in_recycle,
            remove_menu: RemoveMenuKind::from_state(in_recycle, self.recycle_enabled),
        })
    }

    #[cfg(test)]
    pub(super) fn search_contains_for_test(&self, needle: &str) -> bool {
        let needle = needle.to_lowercase();
        self.entries
            .iter()
            .any(|entry| entry.matches_search(&needle))
    }
}
