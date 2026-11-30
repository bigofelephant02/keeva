//! Session-bound reading and device-local library navigation.
use super::{Core, Effect, OpenError, PendingUrl, Reply, State, Unlocked};
use crate::view::{bin, entry_detail, field_text, plain};
use crate::{EntryDetail, GroupNode};
use keepass::Database;
use keepass::db::{EntryRef, GroupId, fields};
use pinyin::ToPinyin;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs;
use std::io::{self, Write};
use std::path::PathBuf;
use std::sync::Mutex;

pub(super) const FIELD_REVEAL_MS: i64 = 30_000;
const PAGE_SIZE: usize = 50;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum Scope {
    #[default]
    All,
    Favorites,
    Group(String),
    Tag(String),
    Recycle,
}

#[derive(Debug, Clone, Copy)]
pub enum Order {
    Title,
    Created,
    Modified,
}

#[derive(Default, Clone, Serialize, Deserialize)]
struct Library {
    scope: Scope,
    #[serde(default)]
    recycled_group: bool,
    favorites: BTreeSet<String>,
}

pub(super) struct WorkspaceMetadata {
    file: PathBuf,
    libraries: Mutex<BTreeMap<String, Library>>,
}

impl WorkspaceMetadata {
    pub(super) fn load(dir: PathBuf) -> Self {
        let file = dir.join("workspace.json");
        let libraries = fs::read(&file)
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default();
        Self {
            file,
            libraries: Mutex::new(libraries),
        }
    }

    fn read(&self, id: &str) -> Library {
        self.libraries
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .get(id)
            .cloned()
            .unwrap_or_default()
    }

    fn update(&self, id: &str, change: impl FnOnce(&mut Library)) -> Result<(), OpenError> {
        let mut libraries = self.libraries.lock().unwrap_or_else(|e| e.into_inner());
        let mut candidate = libraries.clone();
        change(candidate.entry(id.to_owned()).or_default());
        let save = || -> io::Result<()> {
            let temp = self.file.with_extension("json.tmp");
            fs::create_dir_all(self.file.parent().expect("workspace data directory"))?;
            let mut file = fs::File::create(&temp)?;
            file.write_all(&serde_json::to_vec(&candidate)?)?;
            file.sync_all()?;
            fs::rename(temp, &self.file)
        };
        save().map_err(|_| OpenError::Io)?;
        *libraries = candidate;
        Ok(())
    }
}

pub struct Start {
    pub session: String,
    pub groups: GroupNode,
    pub tags: Vec<String>,
    /// All entries outside the recycle bin.
    pub total_entries: u32,
    /// Device-local favorites outside the recycle bin.
    pub favorite_entries: u32,
    pub scope: Scope,
    pub write_restriction: Option<WriteRestriction>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WriteRestriction {
    FilePermission,
    SafePublicationUnavailable,
}

pub struct Query<'a> {
    pub scope: &'a Scope,
    pub text: &'a str,
    pub order: Order,
    pub descending: bool,
    pub page: u32,
    pub selected: Option<&'a str>,
}
pub struct Row {
    pub id: String,
    pub title: Option<String>,
    pub username: Option<String>,
    pub group_id: String,
    pub group_name: String,
    pub favorite: bool,
    pub safe_note: bool,
    pub recycled: bool,
    pub icon_id: Option<u32>,
    pub custom_icon_id: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
    pub title_section: String,
}
pub struct Page {
    pub groups: Vec<GroupNode>,
    pub entries: Vec<Row>,
    /// Entries matching the query before pagination.
    pub total: u32,
    /// All entries outside the recycle bin.
    pub total_entries: u32,
    /// Device-local favorites outside the recycle bin.
    pub favorite_entries: u32,
    pub pages: u32,
    pub page: u32,
    pub selected_matches: bool,
    pub selected_page: Option<u32>,
    pub scope_name: Option<String>,
    pub parent_scope: Option<Scope>,
    pub in_recycle: bool,
}

pub(super) fn group_id(db: &Database, id: &str) -> Result<GroupId, OpenError> {
    let uuid = uuid::Uuid::parse_str(id).map_err(|_| OpenError::NoSuchItem)?;
    let id = GroupId::from_uuid(uuid);
    db.group(id).map(|g| g.id()).ok_or(OpenError::NoSuchItem)
}

fn group_node(db: &Database, id: GroupId, levels: u8, skip: Option<GroupId>) -> Option<GroupNode> {
    let g = db.group(id)?;
    let mut children: Vec<_> = if levels == 0 {
        Vec::new()
    } else {
        g.group_ids()
            .filter(|id| Some(*id) != skip)
            .filter_map(|id| group_node(db, id, levels - 1, skip))
            .collect()
    };
    children.sort_by_cached_key(|g| (title_key(&g.name), g.id.clone()));
    Some(GroupNode {
        id: id.uuid().to_string(),
        name: g.name.clone(),
        entry_count: g.entry_ids().count() as u32,
        children,
    })
}

pub(super) fn tags(db: &Database) -> BTreeSet<String> {
    active_entries(db, &trash_groups(db))
        .flat_map(|e| e.tags.clone())
        .collect()
}

// The saved tag identifier must not disclose the label to someone reading app preferences.
fn tag_id(library: &str, tag: &str) -> String {
    let mut hash = Sha256::new();
    hash.update(b"Keelune/workspace/tag/v1");
    hash.update(library.as_bytes());
    hash.update(tag.as_bytes());
    hex::encode(hash.finalize())
}

fn scope_for_storage(u: &Unlocked, library: &str, scope: Scope) -> Result<Scope, OpenError> {
    match scope {
        Scope::Tag(tag) => {
            if !tags(&u.database).contains(&tag) {
                return Err(OpenError::NoSuchItem);
            }
            Ok(Scope::Tag(tag_id(library, &tag)))
        }
        Scope::Group(ref id) => {
            group_id(&u.database, id)?;
            Ok(scope)
        }
        _ => Ok(scope),
    }
}

fn title_key(text: &str) -> String {
    let mut result = String::new();
    for ch in text.trim().chars() {
        if let Some(p) = ch.to_pinyin() {
            result.push_str(&p.plain().to_ascii_uppercase());
        } else {
            result.extend(ch.to_uppercase());
        }
    }
    result
}

fn note(e: &EntryRef<'_>) -> bool {
    e.fields
        .get("Keeplune.Type")
        .is_some_and(|v| !v.is_protected() && v.get() == "secureNote")
}

pub(super) fn entry_ref<'a>(u: &'a Unlocked, source: &str) -> Result<EntryRef<'a>, OpenError> {
    let (token, raw) = source.split_once('/').ok_or(OpenError::NoSuchItem)?;
    if u.workspace != token {
        return Err(OpenError::StaleSession);
    }
    let id = uuid::Uuid::parse_str(raw).map_err(|_| OpenError::NoSuchItem)?;
    u.database
        .entry(keepass::db::EntryId::from_uuid(id))
        .ok_or(OpenError::NoSuchItem)
}

pub(super) fn unlocked<'a>(s: &'a State, session: &str) -> Result<&'a Unlocked, OpenError> {
    s.unlocked
        .as_ref()
        .filter(|u| u.workspace == session)
        .ok_or(OpenError::StaleSession)
}

pub(super) fn write_restriction(state: &State, vault: &Unlocked) -> Option<WriteRestriction> {
    if state
        .access
        .target
        .as_ref()
        .is_some_and(|target| target.read_only)
    {
        Some(WriteRestriction::FilePermission)
    } else if vault.draft_auth.is_none() {
        Some(WriteRestriction::SafePublicationUnavailable)
    } else {
        None
    }
}

fn subtree(db: &Database, root: GroupId, skip: Option<GroupId>) -> HashSet<GroupId> {
    let mut result = HashSet::new();
    let mut stack = vec![root];
    while let Some(id) = stack.pop() {
        if Some(id) != skip
            && result.insert(id)
            && let Some(g) = db.group(id)
        {
            stack.extend(g.group_ids());
        }
    }
    result
}

fn trash_groups(db: &Database) -> HashSet<GroupId> {
    bin(db)
        .map(|root| subtree(db, root, None))
        .unwrap_or_default()
}

fn active_entries<'a>(
    db: &'a Database,
    trash: &'a HashSet<GroupId>,
) -> impl Iterator<Item = EntryRef<'a>> {
    db.iter_all_entries()
        .filter(|e| !trash.contains(&e.parent().id()))
}

fn browse(u: &Unlocked, prefs: &Library, q: Query<'_>) -> Result<Page, OpenError> {
    let db = &u.database;
    let recycle = bin(db);
    let trash = trash_groups(db);
    let search = q.text.trim().to_lowercase();
    let scope_group = match q.scope {
        Scope::Group(id) => Some(group_id(db, id)?),
        Scope::Recycle => recycle,
        _ => None,
    };
    let searching = !search.is_empty();
    let descendants = scope_group
        .filter(|_| searching)
        .map(|root| subtree(db, root, recycle));
    let mut groups = Vec::new();
    if !searching
        && let Some(id) = scope_group
        && let Some(node) = group_node(db, id, 1, recycle)
    {
        groups = node.children;
    }
    let mut rows = Vec::new();
    let mut total_entries = 0;
    let mut favorite_entries = 0;
    for e in db.iter_all_entries() {
        let g = e.parent();
        let group = g.id();
        let in_trash = trash.contains(&group);
        let raw_id = e.id().uuid().to_string();
        let favorite = prefs.favorites.contains(&raw_id);
        if !in_trash {
            total_entries += 1;
            favorite_entries += u32::from(favorite);
        }
        let matches_scope = match q.scope {
            Scope::All => !in_trash,
            Scope::Favorites => !in_trash && favorite,
            Scope::Tag(tag) => !in_trash && e.tags.iter().any(|t| t == tag),
            Scope::Recycle => !searching && Some(group) == scope_group,
            Scope::Group(_) if searching => {
                !in_trash && descendants.as_ref().is_some_and(|s| s.contains(&group))
            }
            Scope::Group(_) => Some(group) == scope_group,
        };
        if !matches_scope {
            continue;
        }
        let title = plain(e.fields.get(fields::TITLE));
        let username = plain(e.fields.get(fields::USERNAME));
        if searching
            && ![
                title.as_ref(),
                username.as_ref(),
                plain(e.fields.get(fields::URL)).as_ref(),
            ]
            .into_iter()
            .flatten()
            .any(|val| val.to_lowercase().contains(&search))
        {
            continue;
        }
        let key = title_key(title.as_deref().unwrap_or_default());
        let title_section = key
            .chars()
            .next()
            .filter(char::is_ascii_uppercase)
            .unwrap_or('#')
            .to_string();
        rows.push((
            key,
            Row {
                id: format!("{}/{}", u.workspace, raw_id),
                title,
                username,
                favorite,
                safe_note: note(&e),
                recycled: in_trash,
                custom_icon_id: match e.icon() {
                    Some(keepass::db::Icon::Custom(id)) => Some(id.uuid().to_string()),
                    _ => None,
                },
                icon_id: match e.icon() {
                    Some(keepass::db::Icon::BuiltIn(id)) => u32::try_from(*id).ok(),
                    _ => None,
                },
                group_id: group.uuid().to_string(),
                group_name: g.name.clone(),
                title_section,
                created_at: e.times.creation.map(|t| t.and_utc().timestamp()),
                modified_at: e.times.last_modification.map(|t| t.and_utc().timestamp()),
            },
        ));
    }
    rows.sort_by(|(ka, a), (kb, b)| {
        let value = match q.order {
            Order::Title => ka.cmp(kb),
            Order::Created => a.created_at.cmp(&b.created_at),
            Order::Modified => a.modified_at.cmp(&b.modified_at),
        };
        (if q.descending { value.reverse() } else { value }).then_with(|| a.id.cmp(&b.id))
    });
    let total = rows.len() as u32;
    let pages = (rows.len().div_ceil(PAGE_SIZE) as u32).max(1);
    let page = q.page.min(pages - 1);
    let selected_page = q
        .selected
        .and_then(|id| rows.iter().position(|(_, entry)| entry.id == id))
        .map(|offset| (offset / PAGE_SIZE) as u32);
    let group = scope_group.and_then(|id| db.group(id));
    let scope_name = group.as_ref().map(|g| g.name.clone());
    let parent_scope = if let Scope::Group(_) = q.scope {
        group.as_ref().and_then(|g| g.parent()).map(|g| {
            if Some(g.id()) == recycle {
                Scope::Recycle
            } else if g.id() == db.root().id() {
                Scope::All
            } else {
                Scope::Group(g.id().uuid().to_string())
            }
        })
    } else {
        None
    };
    Ok(Page {
        in_recycle: matches!(q.scope, Scope::Recycle)
            || scope_group.is_some_and(|id| trash.contains(&id)),
        scope_name,
        parent_scope,
        groups,
        entries: rows
            .into_iter()
            .skip(page as usize * PAGE_SIZE)
            .take(PAGE_SIZE)
            .map(|(_, r)| r)
            .collect(),
        total,
        total_entries,
        favorite_entries,
        pages,
        page,
        selected_matches: selected_page.is_some(),
        selected_page,
    })
}

impl Core {
    fn workspace_settings<'a>(
        &'a self,
        s: &'a State,
    ) -> Result<(&'a WorkspaceMetadata, String), OpenError> {
        let data = self.local_data.get().ok_or(OpenError::StaleSession)?;
        let target = s.access.target.as_ref().ok_or(OpenError::StaleSession)?;
        let key = if let Some(identity) = &target.identity {
            let mut h = Sha256::new();
            h.update((identity.scope.len() as u64).to_be_bytes());
            h.update(identity.scope.as_bytes());
            h.update(identity.value.as_bytes());
            hex::encode(h.finalize())
        } else {
            target.id.clone()
        };
        Ok((&data.workspace, key))
    }

    pub fn workspace_start(&self, navigation_depth: u8) -> Result<Start, OpenError> {
        self.with(|s| {
            let u = s.unlocked.as_ref().ok_or(OpenError::StaleSession)?;
            let (store, key) = self.workspace_settings(s)?;
            let saved = store.read(&key);
            let trash = trash_groups(&u.database);
            let mut tags = BTreeSet::new();
            let mut total_entries = 0;
            let mut favorite_entries = 0;
            for entry in active_entries(&u.database, &trash) {
                tags.extend(entry.tags.iter().cloned());
                total_entries += 1;
                if !saved.favorites.is_empty()
                    && saved.favorites.contains(&entry.id().uuid().to_string())
                {
                    favorite_entries += 1;
                }
            }
            let scope = match saved.scope {
                Scope::Tag(hash) => tags
                    .iter()
                    .find(|t| tag_id(&key, t) == hash)
                    .cloned()
                    .map(Scope::Tag)
                    .unwrap_or_default(),
                Scope::Group(id) => match group_id(&u.database, &id) {
                    Ok(group) if trash.contains(&group) == saved.recycled_group => Scope::Group(id),
                    _ => Scope::All,
                },
                scope => scope,
            };
            Ok(Start {
                session: u.workspace.clone(),
                groups: group_node(
                    &u.database,
                    u.database.root().id(),
                    navigation_depth,
                    bin(&u.database),
                )
                .ok_or(OpenError::NoSuchItem)?,
                tags: tags.into_iter().collect(),
                total_entries,
                favorite_entries,
                write_restriction: write_restriction(s, u),
                scope,
            })
        })
    }

    pub fn workspace_browse(&self, session: &str, q: Query<'_>) -> Result<Page, OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            let (store, key) = self.workspace_settings(s)?;
            browse(u, &store.read(&key), q)
        })
    }
    pub fn workspace_remember(&self, session: &str, scope: Scope) -> Result<(), OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            let (store, key) = self.workspace_settings(s)?;
            let scope = scope_for_storage(u, &key, scope)?;
            let recycled_group = if let Scope::Group(id) = &scope {
                trash_groups(&u.database).contains(&group_id(&u.database, id)?)
            } else {
                false
            };
            store.update(&key, |p| {
                p.scope = scope;
                p.recycled_group = recycled_group;
            })
        })
    }
    pub fn workspace_favorite(
        &self,
        session: &str,
        id: &str,
        favorite: bool,
    ) -> Result<(), OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            let e = entry_ref(u, id)?;
            if trash_groups(&u.database).contains(&e.parent().id()) {
                return Err(OpenError::NoSuchItem);
            }
            let raw = e.id().uuid().to_string();
            let (store, key) = self.workspace_settings(s)?;
            store.update(&key, |p| {
                if favorite {
                    p.favorites.insert(raw);
                } else {
                    p.favorites.remove(&raw);
                }
            })
        })
    }
    /// Read only a visible entry's custom PNG. Keep image payloads out of list projections.
    pub fn workspace_icon(&self, session: &str, id: &str) -> Result<Option<Vec<u8>>, OpenError> {
        self.with(|s| {
            let entry = entry_ref(unlocked(s, session)?, id)?;
            Ok(entry.custom_icon().and_then(|icon| {
                let png = &icon.data;
                if png.len() > 256 * 1024
                    || png.len() < 33
                    || &png[0..8] != b"\x89PNG\r\n\x1a\n"
                    || png[8..16] != *b"\0\0\0\rIHDR"
                {
                    return None;
                }
                let width = u32::from_be_bytes(png[16..20].try_into().ok()?);
                let height = u32::from_be_bytes(png[20..24].try_into().ok()?);
                if (1..=1024).contains(&width) && (1..=1024).contains(&height) {
                    Some(png.clone())
                } else {
                    None
                }
            }))
        })
    }

    pub fn workspace_entry(&self, session: &str, id: &str) -> Result<EntryDetail, OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            let mut detail = entry_detail(&entry_ref(u, id)?);
            detail.id = id.to_owned();
            Ok(detail)
        })
    }
    pub fn workspace_reveal(
        &self,
        session: &str,
        id: &str,
        key: &str,
        now_ms: i64,
    ) -> Result<(zeroize::Zeroizing<String>, i64), OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            Ok((
                field_text(&entry_ref(u, id)?, key)?,
                now_ms.saturating_add(FIELD_REVEAL_MS),
            ))
        })
    }
    pub fn workspace_open_website(&self, session: &str, id: &str) -> Result<Reply, OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            let entry = entry_ref(u, id)?;
            if trash_groups(&u.database).contains(&entry.parent().id()) {
                return Err(OpenError::NoSuchItem);
            }
            let address = field_text(&entry, fields::URL).map_err(|_| OpenError::InvalidWebsite)?;
            let address = website_address(&address)?;
            let token = s.token();
            s.pending_url = Some(PendingUrl {
                token,
                address: Some(zeroize::Zeroizing::new(address.into())),
            });
            Ok(Reply {
                effects: vec![Effect::OpenUrl { token }],
                events: vec![],
            })
        })
    }

    pub fn workspace_copy(&self, session: &str, id: &str, key: &str) -> Result<Reply, OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            let text = field_text(&entry_ref(u, id)?, key)?;
            s.copy_text(text)
        })
    }
}

/// Accept the original HTTP(S) authority before WHATWG normalization. Reject credentials,
/// control characters, and inputs that normalize from a different-looking host.
fn website_address(address: &str) -> Result<url::Url, OpenError> {
    const MAX_URL_BYTES: usize = 16 * 1024;
    if address.len() > MAX_URL_BYTES || address.chars().any(char::is_control) {
        return Err(OpenError::InvalidWebsite);
    }
    let address = address.trim();
    let (scheme, rest) = address.split_once("://").ok_or(OpenError::InvalidWebsite)?;
    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
    if !(scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
        || authority.is_empty()
        || authority.contains(['@', '\\'])
        || authority.chars().any(char::is_whitespace)
    {
        return Err(OpenError::InvalidWebsite);
    }
    let url = url::Url::parse(address).map_err(|_| OpenError::InvalidWebsite)?;
    if !url.has_host()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.port() == Some(0)
    {
        return Err(OpenError::InvalidWebsite);
    }
    Ok(url)
}

#[cfg(test)]
mod website_tests {
    use super::website_address;

    #[test]
    fn it_accepts_http_and_https_with_a_host_only() {
        for address in [
            " file:///tmp/fixture ",
            "https:///example.invalid",
            "https://a@b.invalid/",
            "https://a:b@c.invalid/",
            "https://ex ample.invalid/",
            "https://example.invalid:0/",
            "https://example.invalid:65536/",
            "https://example.invalid/\n",
            "https://example.invalid\\other.invalid",
        ] {
            assert!(website_address(address).is_err());
        }
        for address in [
            " HTTP://localhost:8080/ ",
            "https://[::1]:443/path",
            "https://example.invalid/a?b=c#section",
        ] {
            assert!(website_address(address).is_ok());
        }
    }
}
