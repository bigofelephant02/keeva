//! Typed inputs and projections for the unlocked workspace.
use super::session::{OpenErrorView, ReplyView, core};
use super::vault::{EntryDetailView, GroupNodeView};
use super::workspace_draft::DraftTemplateView;
use keelune_core::workspace::{Order, Query, Row, Scope, WriteRestriction};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScopeKindView {
    All,
    Favorites,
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
    pub tags: Vec<String>,
    pub scope: BrowseScopeView,
    pub write_restriction: Option<WriteRestrictionView>,
    pub total_entries: u32,
    pub favorite_entries: u32,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum WriteRestrictionView {
    FilePermission,
    SafePublicationUnavailable,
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
        }
    }
}
pub struct BrowsePageView {
    pub groups: Vec<GroupNodeView>,
    pub entries: Vec<BrowseEntryView>,
    pub total: u32,
    pub pages: u32,
    pub page: u32,
    pub selected_matches: bool,
    pub selected_page: Option<u32>,
    pub scope_name: Option<String>,
    pub parent_scope: Option<BrowseScopeView>,
    pub in_recycle: bool,
    pub total_entries: u32,
    pub favorite_entries: u32,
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
        tags: p.tags,
        scope: p.scope.into(),
        total_entries: p.total_entries,
        favorite_entries: p.favorite_entries,
        write_restriction: p.write_restriction.map(|restriction| match restriction {
            WriteRestriction::FilePermission => WriteRestrictionView::FilePermission,
            WriteRestriction::SafePublicationUnavailable => {
                WriteRestrictionView::SafePublicationUnavailable
            }
        }),
    })
}
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_browse(
    session: String,
    scope: BrowseScopeView,
    query: String,
    order: BrowseOrderView,
    descending: bool,
    page: u32,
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
            page,
            selected: selected_id.as_deref(),
        },
    )?;
    Ok(BrowsePageView {
        groups: p.groups.into_iter().map(Into::into).collect(),
        entries: p.entries.into_iter().map(Into::into).collect(),
        total: p.total,
        pages: p.pages,
        page: p.page,
        selected_matches: p.selected_matches,
        selected_page: p.selected_page,
        scope_name: p.scope_name,
        parent_scope: p.parent_scope.map(Into::into),
        in_recycle: p.in_recycle,
        total_entries: p.total_entries,
        favorite_entries: p.favorite_entries,
    })
}
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_remember(session: String, scope: BrowseScopeView) -> Result<(), OpenErrorView> {
    Ok(core().workspace_remember(&session, scope.try_into()?)?)
}
#[flutter_rust_bridge::frb(sync)]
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
    let now_ms = super::session::now_ms_i64()?;
    let (value, deadline_ms) = core().workspace_reveal(&session, &id, &key, now_ms)?;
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
) -> Result<ReplyView, OpenErrorView> {
    Ok(core().workspace_copy(&session, &id, &key)?.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_icon(session: String, id: String) -> Result<Option<Vec<u8>>, OpenErrorView> {
    Ok(core().workspace_icon(&session, &id)?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_open_website(session: String, id: String) -> Result<ReplyView, OpenErrorView> {
    Ok(core().workspace_open_website(&session, &id)?.into())
}
