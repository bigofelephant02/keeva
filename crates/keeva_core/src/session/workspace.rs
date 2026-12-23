//! Session-bound reading and device-local library navigation.
mod index;
pub(super) use index::BrowseIndex;

use super::{
    ClipboardField, ClipboardSource, Core, Effect, OpenError, PendingUrl, Reply, State, TokenOwner,
    Unlocked,
};
use crate::storage::write_json;
use crate::template::Template;
use crate::url::website_address;
pub use crate::view::{EntryGlyphKind, FieldRole, RemoveMenuKind};
use crate::view::{bin, entry_detail, field_text};
use crate::{EntryDetail, GroupNode};
use keepass::Database;
use keepass::db::{EntryRef, GroupId, fields};
use pinyin::ToPinyin;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs;
use std::path::PathBuf;
use std::sync::Mutex;

pub(super) const FIELD_REVEAL_MS: i64 = 30_000;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum Scope {
    #[default]
    All,
    Favorites,
    Totp,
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
pub(super) struct Library {
    scope: Scope,
    #[serde(default)]
    recycled_group: bool,
    favorites: BTreeSet<String>,
}

pub(super) struct WorkspaceMetadata {
    file: PathBuf,
    write_lock: Mutex<()>,
    libraries: Mutex<BTreeMap<String, Library>>,
    #[cfg(test)]
    update_hook: Mutex<Option<Box<dyn Fn() + Send + Sync>>>,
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
            write_lock: Mutex::new(()),
            libraries: Mutex::new(libraries),
            #[cfg(test)]
            update_hook: Mutex::new(None),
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
        let _write = self.write_lock.lock().unwrap_or_else(|e| e.into_inner());
        let mut candidate = self
            .libraries
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        change(candidate.entry(id.to_owned()).or_default());
        #[cfg(test)]
        if let Some(hook) = self
            .update_hook
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
        {
            hook();
        }
        write_json(&self.file, &candidate).map_err(|_| OpenError::Io)?;
        *self.libraries.lock().unwrap_or_else(|e| e.into_inner()) = candidate;
        Ok(())
    }

    #[cfg(test)]
    pub(super) fn set_update_hook(&self, hook: Option<Box<dyn Fn() + Send + Sync>>) {
        *self.update_hook.lock().unwrap_or_else(|e| e.into_inner()) = hook;
    }
}

pub struct Start {
    pub session: String,
    pub groups: GroupNode,
    /// Deleted groups inside the recycle bin, nested to the requested depth.
    pub recycle_groups: Vec<GroupNode>,
    pub tags: Vec<String>,
    /// All entries outside the recycle bin.
    pub total_entries: u32,
    /// Device-local favorites outside the recycle bin.
    pub favorite_entries: u32,
    /// Entries with a valid TOTP configuration outside the recycle bin.
    pub totp_entries: u32,
    pub scope: Scope,
    pub write_restriction: Option<WriteRestriction>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DraftGroup {
    pub id: String,
    pub name: String,
    pub depth: u32,
    pub is_root: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WriteRestriction {
    OfflineCache,
    FilePermission,
    SafePublicationUnavailable,
}

pub struct Query<'a> {
    pub scope: &'a Scope,
    pub text: &'a str,
    pub order: Order,
    pub descending: bool,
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
    pub template: Option<Template>,
    pub recycled: bool,
    pub icon_id: Option<u32>,
    pub custom_icon_id: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
    pub title_section: String,
    pub glyph: EntryGlyphKind,
    pub tone_slot: u8,
    pub remove_menu: RemoveMenuKind,
}
pub struct Page {
    pub groups: Vec<GroupNode>,
    pub entries: Vec<Row>,
    /// Entries matching the query.
    pub total: u32,
    /// All entries outside the recycle bin.
    pub total_entries: u32,
    /// Device-local favorites outside the recycle bin.
    pub favorite_entries: u32,
    /// Entries with a valid TOTP configuration outside the recycle bin.
    pub totp_entries: u32,
    pub selected_matches: bool,
    pub scope_name: Option<String>,
    pub parent_scope: Option<Scope>,
    pub in_recycle: bool,
    pub show_sections: bool,
    pub remove_menu: RemoveMenuKind,
}

pub(super) fn group_id(db: &Database, id: &str) -> Result<GroupId, OpenError> {
    let uuid = uuid::Uuid::parse_str(id).map_err(|_| OpenError::NoSuchItem)?;
    let id = GroupId::from_uuid(uuid);
    db.group(id).map(|g| g.id()).ok_or(OpenError::NoSuchItem)
}

pub(super) fn known_tags(unlocked: &mut Unlocked) -> &[String] {
    index::ensure(unlocked).known_tags()
}

// The saved tag identifier must not disclose the label to someone reading app preferences.
fn tag_id(library: &str, tag: &str) -> String {
    let mut hash = Sha256::new();
    hash.update(b"Keeva/workspace/tag/v1");
    hash.update(library.as_bytes());
    hash.update(tag.as_bytes());
    hex::encode(hash.finalize())
}

fn title_key(text: &str) -> String {
    let mut result = String::new();
    for ch in text.trim().chars() {
        if let Some(p) = ch.to_pinyin() {
            for byte in p.plain().bytes() {
                result.push(byte.to_ascii_uppercase() as char);
            }
        } else {
            result.extend(ch.to_uppercase());
        }
    }
    result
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

pub(super) fn unlocked_mut<'a>(
    s: &'a mut State,
    session: &str,
) -> Result<&'a mut Unlocked, OpenError> {
    s.unlocked
        .as_mut()
        .filter(|u| u.workspace == session)
        .ok_or(OpenError::StaleSession)
}

pub(super) fn write_restriction(state: &State, vault: &Unlocked) -> Option<WriteRestriction> {
    if vault.source_mode == crate::remote::SourceMode::OfflineCache {
        return Some(WriteRestriction::OfflineCache);
    }
    if let Some(target) = state.access.target.as_ref()
        && target.read_only
    {
        return Some(
            if target.source.kind() == crate::remote::VaultSourceKind::WebDav {
                WriteRestriction::SafePublicationUnavailable
            } else {
                WriteRestriction::FilePermission
            },
        );
    }
    if vault.draft_auth.is_none() {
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

pub(crate) fn trash_groups(db: &Database) -> HashSet<GroupId> {
    bin(db)
        .map(|root| subtree(db, root, None))
        .unwrap_or_default()
}

impl Core {
    fn workspace_settings<'a>(
        &'a self,
        s: &'a State,
    ) -> Result<(&'a WorkspaceMetadata, &'a str), OpenError> {
        let data = self.local_data.get().ok_or(OpenError::StaleSession)?;
        let target = s.access.target.as_ref().ok_or(OpenError::StaleSession)?;
        Ok((&data.workspace, &target.id))
    }

    pub fn workspace_start(&self, navigation_depth: u8) -> Result<Start, OpenError> {
        self.with(|s| {
            let data = self.local_data.get().ok_or(OpenError::StaleSession)?;
            let (saved, restriction, active_scope) = {
                let u = s.unlocked.as_ref().ok_or(OpenError::StaleSession)?;
                let target = s.access.target.as_ref().ok_or(OpenError::StaleSession)?;
                (
                    data.workspace.read(&target.id),
                    write_restriction(s, u),
                    u.active_scope.clone(),
                )
            };
            let u = s.unlocked.as_mut().ok_or(OpenError::StaleSession)?;
            index::ensure(u).start(&saved, &active_scope, navigation_depth, restriction)
        })
    }

    pub fn workspace_browse(&self, session: &str, q: Query<'_>) -> Result<Page, OpenError> {
        self.with(|s| {
            let _ = unlocked(s, session)?;
            let (store, key) = self.workspace_settings(s)?;
            let prefs = store.read(key);
            let u = unlocked_mut(s, session)?;
            index::ensure(u).browse(&prefs, q)
        })
    }

    pub fn workspace_draft_groups(&self, session: &str) -> Result<Vec<DraftGroup>, OpenError> {
        self.with(|s| {
            let u = unlocked_mut(s, session)?;
            Ok(index::ensure(u).draft_groups())
        })
    }
    pub fn workspace_remember(&self, session: &str, scope: Scope) -> Result<(), OpenError> {
        let stable = match &scope {
            Scope::All => Some(crate::StableSection::All),
            Scope::Favorites => Some(crate::StableSection::Favorites),
            Scope::Totp => Some(crate::StableSection::Totp),
            Scope::Recycle | Scope::Group(_) | Scope::Tag(_) => None,
        };
        let (store, key, stored_scope, recycled_group) = self.with(|s| {
            let _ = unlocked(s, session)?;
            let data = self.local_data.get().ok_or(OpenError::StaleSession)?;
            let target = s.access.target.as_ref().ok_or(OpenError::StaleSession)?;
            let u = s
                .unlocked
                .as_mut()
                .filter(|u| u.workspace == session)
                .ok_or(OpenError::StaleSession)?;
            let (stored_scope, recycled_group) =
                index::ensure(u).scope_for_storage(&target.id, scope.clone())?;
            Ok((
                &data.workspace,
                target.id.clone(),
                stored_scope,
                recycled_group,
            ))
        })?;
        store.update(&key, |p| {
            p.scope = stored_scope;
            p.recycled_group = recycled_group;
        })?;
        self.with(|s| {
            if let Some(u) = s.unlocked.as_mut().filter(|u| u.workspace == session) {
                u.active_scope = scope;
            }
        });
        if let Some(section) = stable
            && self.settings().last_stable_section != section
        {
            let _ = self.update_settings_then(|s| s.last_stable_section = section, || {});
        }
        Ok(())
    }

    pub fn workspace_favorite(
        &self,
        session: &str,
        id: &str,
        favorite: bool,
    ) -> Result<(), OpenError> {
        let (store, key, raw) = self.with(|s| {
            let (raw, parent_group) = {
                let u = unlocked(s, session)?;
                let e = entry_ref(u, id)?;
                (e.id().uuid().to_string(), e.parent().id())
            };
            let u = unlocked_mut(s, session)?;
            if index::ensure(u).is_in_trash(parent_group) {
                return Err(OpenError::NoSuchItem);
            }
            let data = self.local_data.get().ok_or(OpenError::StaleSession)?;
            let target = s.access.target.as_ref().ok_or(OpenError::StaleSession)?;
            Ok((&data.workspace, target.id.clone(), raw))
        })?;
        store.update(&key, |p| {
            if favorite {
                p.favorites.insert(raw);
            } else {
                p.favorites.remove(&raw);
            }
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
            if u.pending_url.is_some() {
                return Err(OpenError::Busy);
            }
            let entry = entry_ref(u, id)?;
            let in_trash = u
                .browse_index
                .as_ref()
                .filter(|idx| idx.snapshot() == u.snapshot)
                .map_or_else(
                    || trash_groups(&u.database).contains(&entry.parent().id()),
                    |idx| idx.is_in_trash(entry.parent().id()),
                );
            if in_trash {
                return Err(OpenError::NoSuchItem);
            }
            let address = field_text(&entry, fields::URL).map_err(|_| OpenError::InvalidWebsite)?;
            let address = website_address(&address)?;
            let token = s.tokens.issue(TokenOwner::WebsiteOpen);
            unlocked_mut(s, session)?.pending_url = Some(PendingUrl {
                token,
                claimed: false,
            });
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::OpenUrl {
                    token,
                    url: address.into(),
                }],
                events: vec![],
            })
        })
    }

    pub fn workspace_copy(&self, session: &str, id: &str, key: &str) -> Result<Reply, OpenError> {
        self.with(|s| {
            let u = unlocked(s, session)?;
            let text = field_text(&entry_ref(u, id)?, key)?;
            s.copy_text(text, ClipboardSource::Entry, ClipboardField::from_key(key))
        })
    }
}

#[cfg(test)]
mod tests;

#[cfg(test)]
mod metadata_tests {
    use super::*;
    use crate::session::tests::{PASSWORD, fixture, unlock_fixture};

    #[test]
    fn favorites_and_scope_follow_a_vault_after_its_file_identity_changes() {
        let dir = tempfile::tempdir().unwrap();
        let core = Core::new();
        core.start(dir.path().to_owned());
        unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 0);
        let start = core.workspace_start(1).unwrap();
        let entry = core
            .workspace_browse(
                &start.session,
                Query {
                    scope: &Scope::All,
                    text: "",
                    order: Order::Title,
                    descending: false,
                    selected: None,
                },
            )
            .unwrap()
            .entries
            .remove(0);
        core.workspace_favorite(&start.session, &entry.id, true)
            .unwrap();
        core.workspace_remember(&start.session, Scope::Favorites)
            .unwrap();

        core.with(|state| {
            let target = state.access.target.as_mut().unwrap();
            target.identity.as_mut().unwrap().value = "published-file".into();
        });

        let after_save = core.workspace_start(1).unwrap();
        assert_eq!(after_save.scope, Scope::Favorites);
        assert_eq!(after_save.favorite_entries, 1);
    }

    #[test]
    fn root_group_entries_omit_group_name_while_child_groups_keep_theirs() {
        let mut database = keepass::db::Database::new();
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        {
            let mut root = database.root_mut();
            root.name = "Root".into();
            let mut root_entry = root.add_entry();
            root_entry.set_unprotected(fields::TITLE, "In Root");
            let mut child = root.add_group();
            child.name = "Work".into();
            let mut child_entry = child.add_entry();
            child_entry.set_unprotected(fields::TITLE, "In Child");
        }
        let mut bytes = vec![];
        database
            .save(
                &mut bytes,
                keepass::DatabaseKey::new().with_password(PASSWORD),
            )
            .unwrap();

        let dir = tempfile::tempdir().unwrap();
        let core = Core::new();
        core.start(dir.path().to_owned());
        unlock_fixture(&core, dir.path(), &bytes, PASSWORD, 0);
        let start = core.workspace_start(1).unwrap();
        let page = core
            .workspace_browse(
                &start.session,
                Query {
                    scope: &Scope::All,
                    text: "",
                    order: Order::Title,
                    descending: false,
                    selected: None,
                },
            )
            .unwrap();
        let root_row = page
            .entries
            .iter()
            .find(|e| e.title.as_deref() == Some("In Root"))
            .unwrap();
        let child_row = page
            .entries
            .iter()
            .find(|e| e.title.as_deref() == Some("In Child"))
            .unwrap();
        assert_eq!(root_row.group_name, "");
        assert_eq!(child_row.group_name, "Work");
    }

    #[test]
    fn draft_set_tags_reuses_browse_index_and_stays_consistent_after_save_and_lock() {
        use super::index::{build_count, reset_build_count};
        use crate::session::{Event, Reply, draft, save};
        use crate::{Effect, FileIdentity, FileRead, Outcome};
        use keepass::{Database, DatabaseKey, config::KdfConfig};
        use std::collections::VecDeque;
        use zeroize::Zeroizing;

        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let trash_uuid = {
            let mut root = database.root_mut();
            let mut active = root.add_entry();
            active.set_unprotected(fields::TITLE, "Alpha");
            active.tags.push("Work".into());

            let mut trash = root.add_group();
            trash.name = "Trash".into();
            let mut discarded = trash.add_entry();
            discarded.set_unprotected(fields::TITLE, "Trashed");
            discarded.tags.push("TrashedTag".into());
            trash.id().uuid()
        };
        database.meta.recyclebin_uuid = Some(trash_uuid);
        let mut bytes = Vec::new();
        database
            .save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
            .unwrap();

        let dir = tempfile::tempdir().unwrap();
        let core = Core::new();
        core.start(dir.path().to_owned());
        unlock_fixture(&core, dir.path(), &bytes, PASSWORD, 0);

        let session = core.with(|s| s.unlocked.as_ref().unwrap().workspace.clone());
        let draft_view = core
            .begin_draft(
                &session,
                draft::Target::New {
                    template: draft::Template::Login,
                    group: None,
                },
            )
            .unwrap();
        let rev0 = core
            .update_draft(
                &session,
                &draft_view.revision,
                1,
                draft::Change::SetValue {
                    field: fields::TITLE.into(),
                    value: Zeroizing::new("Tagged Entry".into()),
                    edit_group: None,
                },
            )
            .unwrap()
            .revision;

        reset_build_count();
        let rev1 = core
            .update_draft(
                &session,
                &rev0,
                2,
                draft::Change::SetTags(vec![
                    Zeroizing::new("work".into()),
                    Zeroizing::new("trashedtag".into()),
                ]),
            )
            .unwrap();
        assert_eq!(build_count(), 0);
        assert!(core.with(|s| s.unlocked.as_ref().unwrap().browse_index.is_some()));
        assert_eq!(
            rev1.form
                .tags
                .iter()
                .map(|tag| tag.as_str())
                .collect::<Vec<_>>(),
            vec!["Work", "trashedtag"]
        );

        let rev2 = core
            .update_draft(
                &session,
                &rev1.revision,
                3,
                draft::Change::SetTags(vec![
                    Zeroizing::new("work".into()),
                    Zeroizing::new("Urgent".into()),
                ]),
            )
            .unwrap();
        let _ = core.workspace_start(1).unwrap();
        assert_eq!(build_count(), 0);

        let file = dir.path().join("fixture.kdbx");
        let reply = core.request_draft_save(&session, &rev2.revision).unwrap();
        let identity = FileIdentity {
            scope: "test".into(),
            value: "fixture".into(),
        };
        let mut events = reply.events;
        let mut queue = VecDeque::from(reply.effects);
        while let Some(effect) = queue.pop_front() {
            let next: Reply = match effect {
                Effect::ReadFile { token, .. } => core.report(
                    Outcome::FileRead {
                        token,
                        result: Ok(FileRead {
                            bytes: Zeroizing::new(std::fs::read(&file).unwrap()),
                            identity: Some(identity.clone()),
                            writable: Some(true),
                        }),
                    },
                    1,
                ),
                Effect::AtomicReplace { token, bytes, .. } => {
                    assert!(core.claim_effect(token));
                    std::fs::write(&file, &*bytes).unwrap();
                    core.report(
                        Outcome::FileReplaced {
                            token,
                            result: Ok(Some(identity.clone())),
                        },
                        1,
                    )
                }
                _ => continue,
            };
            events.extend(next.events);
            queue.extend(next.effects);
        }
        assert!(
            events
                .iter()
                .any(|e| matches!(e, Event::Save(save::Event::Saved { .. })))
        );

        let second_draft = core
            .begin_draft(
                &session,
                draft::Target::New {
                    template: draft::Template::Login,
                    group: None,
                },
            )
            .unwrap();
        let second_tags = core
            .update_draft(
                &session,
                &second_draft.revision,
                1,
                draft::Change::SetTags(vec![Zeroizing::new("urgent".into())]),
            )
            .unwrap();
        assert_eq!(build_count(), 1);
        assert_eq!(
            second_tags
                .form
                .tags
                .iter()
                .map(|tag| tag.as_str())
                .collect::<Vec<_>>(),
            vec!["Urgent"]
        );

        core.lock();
        assert!(core.with(|s| s.unlocked.is_none()));
        let saved_bytes = std::fs::read(&file).unwrap();
        let unlocked_reply = {
            let id = core.access_view().target.unwrap().id;
            let unlock_req = core.submit_access_at(
                crate::session::access::AccessIntent::UnlockWithPassword {
                    id,
                    secret: Zeroizing::new(PASSWORD.into()),
                },
                2,
            );
            let read_token = unlock_req
                .effects
                .into_iter()
                .find_map(|e| match e {
                    Effect::ReadFile { token, .. } => Some(token),
                    _ => None,
                })
                .unwrap();
            core.report(
                Outcome::FileRead {
                    token: read_token,
                    result: Ok(FileRead {
                        bytes: Zeroizing::new(saved_bytes),
                        identity: Some(identity),
                        writable: Some(true),
                    }),
                },
                2,
            )
        };
        assert!(unlocked_reply.events.contains(&Event::Unlocked));
        let third_session = core.with(|s| s.unlocked.as_ref().unwrap().workspace.clone());
        let third_draft = core
            .begin_draft(
                &third_session,
                draft::Target::New {
                    template: draft::Template::Login,
                    group: None,
                },
            )
            .unwrap();
        let third_tags = core
            .update_draft(
                &third_session,
                &third_draft.revision,
                1,
                draft::Change::SetTags(vec![Zeroizing::new("urgent".into())]),
            )
            .unwrap();
        assert_eq!(build_count(), 2);
        assert_eq!(
            third_tags
                .form
                .tags
                .iter()
                .map(|tag| tag.as_str())
                .collect::<Vec<_>>(),
            vec!["Urgent"]
        );
    }
}
