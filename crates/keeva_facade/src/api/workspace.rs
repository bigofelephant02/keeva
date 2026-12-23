//! Typed inputs and projections for the unlocked workspace.
use super::session::{OpenErrorView, core};
use super::ui::{CommandResultView, dispatch_reply};
use super::vault::{EntryDetailView, EntryGlyphKindView, GroupNodeView, RemoveMenuKindView};
use super::workspace_draft::DraftTemplateView;
use keeva_core::workspace::{DraftGroup, Order, Query, Row, Scope, WriteRestriction};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScopeKindView {
    All,
    Favorites,
    Totp,
    Group,
    Tag,
    Recycle,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BrowseScopeView {
    pub kind: ScopeKindView,
    pub value: Option<String>,
}
impl From<Scope> for BrowseScopeView {
    fn from(scope: Scope) -> Self {
        let (kind, value) = match scope {
            Scope::All => (ScopeKindView::All, None),
            Scope::Favorites => (ScopeKindView::Favorites, None),
            Scope::Totp => (ScopeKindView::Totp, None),
            Scope::Group(id) => (ScopeKindView::Group, Some(id)),
            Scope::Tag(tag) => (ScopeKindView::Tag, Some(tag)),
            Scope::Recycle => (ScopeKindView::Recycle, None),
        };
        Self { kind, value }
    }
}
impl TryFrom<BrowseScopeView> for Scope {
    type Error = OpenErrorView;
    fn try_from(v: BrowseScopeView) -> Result<Self, Self::Error> {
        match (v.kind, v.value) {
            (ScopeKindView::All, None) => Ok(Self::All),
            (ScopeKindView::Favorites, None) => Ok(Self::Favorites),
            (ScopeKindView::Totp, None) => Ok(Self::Totp),
            (ScopeKindView::Group, Some(id)) => Ok(Self::Group(id)),
            (ScopeKindView::Tag, Some(tag)) => Ok(Self::Tag(tag)),
            (ScopeKindView::Recycle, None) => Ok(Self::Recycle),
            _ => Err(OpenErrorView::NoSuchItem),
        }
    }
}
pub struct WorkspaceStartView {
    pub session: String,
    pub groups: GroupNodeView,
    pub recycle_groups: Vec<GroupNodeView>,
    pub tags: Vec<String>,
    pub scope: BrowseScopeView,
    pub write_restriction: Option<WriteRestrictionView>,
    pub total_entries: u32,
    pub favorite_entries: u32,
    pub totp_entries: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DraftGroupView {
    pub id: String,
    pub name: String,
    pub depth: u32,
    pub is_root: bool,
}

impl From<DraftGroup> for DraftGroupView {
    fn from(group: DraftGroup) -> Self {
        Self {
            id: group.id,
            name: group.name,
            depth: group.depth,
            is_root: group.is_root,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum WriteRestrictionView {
    OfflineCache,
    FilePermission,
    SafePublicationUnavailable,
}

impl From<WriteRestriction> for WriteRestrictionView {
    fn from(value: WriteRestriction) -> Self {
        match value {
            WriteRestriction::OfflineCache => Self::OfflineCache,
            WriteRestriction::FilePermission => Self::FilePermission,
            WriteRestriction::SafePublicationUnavailable => Self::SafePublicationUnavailable,
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BrowseOrderView {
    Title,
    Created,
    Modified,
}
pub struct BrowseEntryView {
    pub id: String,
    pub title: Option<String>,
    pub username: Option<String>,
    pub group_id: String,
    pub group_name: String,
    pub favorite: bool,
    pub safe_note: bool,
    pub template: Option<DraftTemplateView>,
    pub recycled: bool,
    pub icon_id: Option<u32>,
    pub custom_icon_id: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
    pub title_section: String,
    pub glyph: EntryGlyphKindView,
    pub tone_slot: u8,
    pub remove_menu: RemoveMenuKindView,
}
impl From<Row> for BrowseEntryView {
    fn from(r: Row) -> Self {
        Self {
            id: r.id,
            title: r.title,
            username: r.username,
            group_id: r.group_id,
            group_name: r.group_name,
            favorite: r.favorite,
            safe_note: r.safe_note,
            template: r.template.map(Into::into),
            recycled: r.recycled,
            icon_id: r.icon_id,
            custom_icon_id: r.custom_icon_id,
            created_at: r.created_at,
            modified_at: r.modified_at,
            title_section: r.title_section,
            glyph: r.glyph.into(),
            tone_slot: r.tone_slot,
            remove_menu: r.remove_menu.into(),
        }
    }
}
pub struct BrowsePageView {
    pub groups: Vec<GroupNodeView>,
    pub entries: Vec<BrowseEntryView>,
    pub total: u32,
    pub selected_matches: bool,
    pub scope_name: Option<String>,
    pub parent_scope: Option<BrowseScopeView>,
    pub in_recycle: bool,
    pub total_entries: u32,
    pub favorite_entries: u32,
    pub totp_entries: u32,
    pub show_sections: bool,
    pub remove_menu: RemoveMenuKindView,
}
pub struct RevealedFieldView {
    pub value: String,
    pub deadline_ms: i64,
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_start(navigation_depth: Option<u8>) -> Result<WorkspaceStartView, OpenErrorView> {
    let p = core().workspace_start(navigation_depth.unwrap_or(1))?;
    Ok(WorkspaceStartView {
        session: p.session,
        groups: p.groups.into(),
        recycle_groups: p.recycle_groups.into_iter().map(Into::into).collect(),
        tags: p.tags,
        scope: p.scope.into(),
        total_entries: p.total_entries,
        favorite_entries: p.favorite_entries,
        totp_entries: p.totp_entries,
        write_restriction: p.write_restriction.map(Into::into),
    })
}
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_browse(
    session: String,
    scope: BrowseScopeView,
    query: String,
    order: BrowseOrderView,
    descending: bool,
    selected_id: Option<String>,
) -> Result<BrowsePageView, OpenErrorView> {
    let order = match order {
        BrowseOrderView::Title => Order::Title,
        BrowseOrderView::Created => Order::Created,
        BrowseOrderView::Modified => Order::Modified,
    };
    let p = core().workspace_browse(
        &session,
        Query {
            scope: &scope.try_into()?,
            text: &query,
            order,
            descending,
            selected: selected_id.as_deref(),
        },
    )?;
    Ok(BrowsePageView {
        groups: p.groups.into_iter().map(Into::into).collect(),
        entries: p.entries.into_iter().map(Into::into).collect(),
        total: p.total,
        selected_matches: p.selected_matches,
        scope_name: p.scope_name,
        parent_scope: p.parent_scope.map(Into::into),
        in_recycle: p.in_recycle,
        total_entries: p.total_entries,
        favorite_entries: p.favorite_entries,
        totp_entries: p.totp_entries,
        show_sections: p.show_sections,
        remove_menu: p.remove_menu.into(),
    })
}
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_draft_groups(session: String) -> Result<Vec<DraftGroupView>, OpenErrorView> {
    Ok(core()
        .workspace_draft_groups(&session)?
        .into_iter()
        .map(Into::into)
        .collect())
}

pub fn workspace_remember(session: String, scope: BrowseScopeView) -> Result<(), OpenErrorView> {
    Ok(core().workspace_remember(&session, scope.try_into()?)?)
}

pub fn workspace_favorite(
    session: String,
    id: String,
    favorite: bool,
) -> Result<(), OpenErrorView> {
    Ok(core().workspace_favorite(&session, &id, favorite)?)
}
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_entry(session: String, id: String) -> Result<EntryDetailView, OpenErrorView> {
    Ok(core().workspace_entry(&session, &id)?.into())
}
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_reveal(
    session: String,
    id: String,
    key: String,
) -> Result<RevealedFieldView, OpenErrorView> {
    let (value, deadline_ms) = core().workspace_reveal_now(&session, &id, &key)?;
    Ok(RevealedFieldView {
        value: value.as_str().to_owned(),
        deadline_ms,
    })
}
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_copy(
    session: String,
    id: String,
    key: String,
) -> Result<CommandResultView, OpenErrorView> {
    Ok(dispatch_reply(core().workspace_copy(&session, &id, &key)?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_icon(session: String, id: String) -> Result<Option<Vec<u8>>, OpenErrorView> {
    Ok(core().workspace_icon(&session, &id)?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_open_website(
    session: String,
    id: String,
) -> Result<CommandResultView, OpenErrorView> {
    Ok(dispatch_reply(
        core().workspace_open_website(&session, &id)?,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use keeva_core::workspace::{EntryGlyphKind, RemoveMenuKind};

    #[test]
    fn browse_entry_and_draft_group_preserve_core_presentation_metadata() {
        let row = BrowseEntryView::from(Row {
            id: "s/e1".into(),
            title: Some("Server".into()),
            username: None,
            group_id: "g1".into(),
            group_name: "Infra".into(),
            favorite: false,
            safe_note: false,
            template: None,
            recycled: false,
            icon_id: Some(18),
            custom_icon_id: None,
            created_at: None,
            modified_at: None,
            title_section: "S".into(),
            glyph: EntryGlyphKind::Terminal,
            tone_slot: 2,
            remove_menu: RemoveMenuKind::MoveToRecycle,
        });
        assert_eq!(row.glyph, EntryGlyphKindView::Terminal);
        assert_eq!(row.tone_slot, 2);
        assert_eq!(row.remove_menu, RemoveMenuKindView::MoveToRecycle);

        let group = DraftGroupView::from(DraftGroup {
            id: "g-root".into(),
            name: "Root".into(),
            depth: 0,
            is_root: true,
        });
        assert_eq!(group.id, "g-root");
        assert_eq!(group.name, "Root");
        assert_eq!(group.depth, 0);
        assert!(group.is_root);
    }
}
