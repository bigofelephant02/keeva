//! Bind commands to the window, focused control, selected object and Rust state at display time.
use std::collections::HashMap;

use super::{AccessPhase, Core, Effect, LockReason, Reply, State, Token, draft, workspace};
use keeva_platform::{StatusItem, StatusItemAction};

#[derive(Clone, Default, PartialEq, Eq)]
pub struct Context {
    pub window: String,
    pub modal: bool,
    pub busy: bool,
    pub unsubmitted: bool,
    pub in_recycle: bool,
    pub session: Option<String>,
    pub entry: Option<String>,
    pub group: Option<String>,
    pub focus: Option<String>,
    pub text_actions: Vec<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MenuItemAction {
    OpenMain,
    Generator,
    Lock,
    AppSettings,
    Quit,
    NewVault,
    OpenVault,
    CloseWindow,
    NewEntry,
    EditEntry,
    RecycleEntry,
    Save,
    VaultSettings,
    ImportVault,
    ExportVault,
    Search,
    ToggleSidebar,
    Undo,
    Redo,
    Cut,
    Copy,
    Paste,
    Delete,
    SelectAll,
}

impl MenuItemAction {
    pub const fn id(self) -> &'static str {
        match self {
            Self::OpenMain => "openMain",
            Self::Generator => "generator",
            Self::Lock => "lock",
            Self::AppSettings => "appSettings",
            Self::Quit => "quit",
            Self::NewVault => "newVault",
            Self::OpenVault => "openVault",
            Self::CloseWindow => "closeWindow",
            Self::NewEntry => "newEntry",
            Self::EditEntry => "editEntry",
            Self::RecycleEntry => "recycleEntry",
            Self::Save => "save",
            Self::VaultSettings => "vaultSettings",
            Self::ImportVault => "importVault",
            Self::ExportVault => "exportVault",
            Self::Search => "search",
            Self::ToggleSidebar => "toggleSidebar",
            Self::Undo => "undo",
            Self::Redo => "redo",
            Self::Cut => "cut",
            Self::Copy => "copy",
            Self::Paste => "paste",
            Self::Delete => "delete",
            Self::SelectAll => "selectAll",
        }
    }

    pub const fn requires_unlocked(self) -> bool {
        matches!(
            self,
            Self::Lock
                | Self::NewEntry
                | Self::EditEntry
                | Self::RecycleEntry
                | Self::Save
                | Self::VaultSettings
                | Self::ImportVault
                | Self::ExportVault
                | Self::Search
                | Self::ToggleSidebar
        )
    }

    const fn execution_id(self, focused: bool) -> &'static str {
        if !focused {
            return self.id();
        }
        match self {
            Self::Undo => "textUndo",
            Self::Redo => "textRedo",
            Self::Cut => "textCut",
            Self::Copy => "textCopy",
            Self::Paste => "textPaste",
            Self::Delete => "textDelete",
            Self::SelectAll => "textSelectAll",
            other => other.id(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StatusTitleKind {
    NoVault,
    Locked,
    Unlocked,
    UnlockedReadOnly,
}

impl StatusTitleKind {
    pub const fn key(self) -> &'static str {
        match self {
            Self::NoVault => "noVault",
            Self::Locked => "locked",
            Self::Unlocked => "unlocked",
            Self::UnlockedReadOnly => "unlockedReadOnly",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusAction {
    pub action: MenuItemAction,
    pub id: &'static str,
    pub enabled: bool,
    pub reference: String,
    pub separator_before: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusProjection {
    pub title_kind: StatusTitleKind,
    pub vault_name: Option<String>,
    pub actions: Vec<StatusAction>,
}

#[derive(Clone)]
pub struct Item {
    pub id: &'static str,
    pub action: MenuItemAction,
    pub visible: bool,
    pub enabled: bool,
    pub reference: String,
}

pub struct Snapshot {
    pub items: Vec<Item>,
    pub status: Option<StatusProjection>,
    pub reply: Reply,
}

#[derive(Default)]
pub struct Execution {
    pub action: Option<&'static str>,
    pub command: Option<MenuItemAction>,
    pub reply: Reply,
}

// Each window retains just its latest projection. A consumed reference never returns.
pub(super) type Bindings = HashMap<String, Binding>;
pub(super) struct Binding {
    context: Context,
    state: Projection,
    items: Vec<Item>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct BoundAction {
    item: MenuItemAction,
    visible: bool,
    enabled: Option<MenuItemAction>,
    focused_text: bool,
}

struct CommandFlags<'a> {
    window: &'a str,
    interactive: bool,
    ready: bool,
    lifecycle: bool,
    may_close: bool,
    may_switch: bool,
    can_search: bool,
    new_entry: bool,
    edit_entry: bool,
    recycle: bool,
    save: bool,
    import_vault: bool,
    has_vault: bool,
    has_session: bool,
    has_workspace: bool,
}

const STATUS_ACTIONS: [MenuItemAction; 5] = [
    MenuItemAction::OpenMain,
    MenuItemAction::Generator,
    MenuItemAction::Lock,
    MenuItemAction::AppSettings,
    MenuItemAction::Quit,
];

#[derive(Default, PartialEq, Eq)]
struct Projection {
    epoch: u64,
    target: Option<String>,
    snapshot: Option<Token>,
    revision: Option<draft::Revision>,
    actions: Vec<BoundAction>,
}

impl Projection {
    fn new(s: &State, ctx: &Context) -> Self {
        let window = ctx.window.as_str();
        let main = window == "main";
        let interactive = !s.access.stopped;
        let front = interactive && !ctx.modal && s.close.pending.is_none();
        let ready = front && !ctx.busy && !ctx.unsubmitted;
        // A main-window save can accept a close request and wait for verified readback.
        let lifecycle = front && (main || (!ctx.busy && !ctx.unsubmitted));
        let may_close = lifecycle && !(ctx.busy && ctx.unsubmitted);
        let vault = s.unlocked.as_ref();
        let session = vault.filter(|v| Some(&v.workspace) == ctx.session.as_ref());
        let workspace = session.filter(|_| main);
        let draft = vault.and_then(|v| v.drafts.menu_history(&v.workspace));
        let writable = ready
            && !s.save_in_progress()
            && s.active_save_block().is_none()
            && workspace.is_some_and(|v| workspace::write_restriction(s, v).is_none());
        let may_switch = Self::may_switch(s, ready, main, vault, workspace, draft.is_some());
        let browse = ready && workspace.is_some() && draft.is_none();
        let edit = writable && browse && !ctx.in_recycle;
        let editable_entry = Self::editable_entry(ctx, workspace, edit);
        let valid_group = Self::valid_group(ctx, workspace);
        let recycle = editable_entry
            && workspace.is_some_and(|v| {
                v.database.meta.recyclebin_enabled != Some(false)
                    && v.database.meta.recyclebin_uuid != Some(v.database.root().id().uuid())
            });
        let save = writable
            && workspace.is_some_and(|v| {
                draft
                    .as_ref()
                    .zip(v.draft_auth.as_ref())
                    .is_some_and(|((revision, _, _), auth)| {
                        v.drafts.save_source(&v.workspace, auth, revision).is_ok()
                    })
            });
        let (undo, redo) = Self::history_flags(s, writable, draft.as_ref(), workspace);
        let mut actions = Self::command_actions(CommandFlags {
            window,
            interactive,
            ready,
            lifecycle,
            may_close,
            may_switch,
            can_search: browse && !ctx.in_recycle,
            new_entry: edit && valid_group,
            edit_entry: editable_entry,
            recycle,
            save,
            import_vault: writable && draft.is_none() && workspace.is_some(),
            has_vault: vault.is_some(),
            has_session: session.is_some(),
            has_workspace: workspace.is_some(),
        });
        Self::push_text_actions(
            &mut actions,
            ctx,
            interactive,
            window != "background",
            vault.is_some(),
            (undo, redo),
        );
        Self {
            epoch: s.epoch,
            target: s.access.target.as_ref().map(|t| t.id.clone()),
            snapshot: vault.map(|v| v.snapshot),
            revision: draft.map(|d| d.0),
            actions,
        }
    }

    fn may_switch(
        s: &State,
        ready: bool,
        main: bool,
        vault: Option<&super::Unlocked>,
        workspace: Option<&super::Unlocked>,
        has_draft: bool,
    ) -> bool {
        ready
            && main
            && !s.save_in_progress()
            && s.active_save_block().is_none()
            && !has_draft
            && matches!(
                s.phase(),
                AccessPhase::Welcome | AccessPhase::Locked | AccessPhase::Unlocked
            )
            && (vault.is_none() || workspace.is_some())
    }

    fn editable_entry(ctx: &Context, workspace: Option<&super::Unlocked>, edit: bool) -> bool {
        edit && ctx.focus.is_none()
            && workspace.is_some_and(|v| {
                ctx.entry
                    .as_deref()
                    .and_then(|e| workspace::entry_ref(v, e).ok())
                    .is_some_and(|entry| {
                        draft::editable_group(&v.database, entry.parent().id().uuid())
                    })
            })
    }

    fn valid_group(ctx: &Context, workspace: Option<&super::Unlocked>) -> bool {
        workspace.is_some_and(|v| {
            ctx.group.as_deref().is_none_or(|id| {
                uuid::Uuid::parse_str(id)
                    .is_ok_and(|group| draft::editable_group(&v.database, group))
            })
        })
    }

    fn history_flags(
        s: &State,
        writable: bool,
        draft: Option<&(draft::Revision, bool, bool)>,
        workspace: Option<&super::Unlocked>,
    ) -> (bool, bool) {
        if !writable {
            (false, false)
        } else if let Some((_, undo, redo)) = draft {
            (*undo, *redo)
        } else if let Some(v) = workspace {
            let history = s.structure_history(v);
            (history.can_undo, history.can_redo)
        } else {
            (false, false)
        }
    }

    fn command_actions(flags: CommandFlags<'_>) -> Vec<BoundAction> {
        [
            (MenuItemAction::OpenMain, flags.interactive),
            (MenuItemAction::Generator, flags.ready),
            (MenuItemAction::Lock, flags.lifecycle && flags.has_vault),
            (MenuItemAction::AppSettings, flags.ready),
            (MenuItemAction::Quit, flags.may_close),
            (MenuItemAction::NewVault, flags.may_switch),
            (MenuItemAction::OpenVault, flags.may_switch),
            (
                MenuItemAction::CloseWindow,
                flags.may_close && flags.window != "background",
            ),
            (MenuItemAction::NewEntry, flags.new_entry),
            (MenuItemAction::EditEntry, flags.edit_entry),
            (MenuItemAction::RecycleEntry, flags.recycle),
            (MenuItemAction::Save, flags.save),
            (
                MenuItemAction::VaultSettings,
                flags.ready && matches!(flags.window, "main" | "settings") && flags.has_session,
            ),
            (MenuItemAction::ImportVault, flags.import_vault),
            (
                MenuItemAction::ExportVault,
                flags.ready && flags.has_workspace,
            ),
            (MenuItemAction::Search, flags.can_search),
            (
                MenuItemAction::ToggleSidebar,
                flags.ready && flags.has_workspace,
            ),
        ]
        .into_iter()
        .map(|(item, enabled)| BoundAction {
            item,
            visible: !item.requires_unlocked() || flags.has_vault,
            enabled: enabled.then_some(item),
            focused_text: false,
        })
        .collect()
    }

    fn push_text_actions(
        actions: &mut Vec<BoundAction>,
        ctx: &Context,
        interactive: bool,
        can_close_window: bool,
        has_vault: bool,
        (undo, redo): (bool, bool),
    ) {
        let focused = ctx.focus.is_some();
        for (item, history) in [
            (MenuItemAction::Undo, undo),
            (MenuItemAction::Redo, redo),
            (MenuItemAction::Cut, false),
            (MenuItemAction::Copy, false),
            (MenuItemAction::Paste, false),
            (MenuItemAction::Delete, false),
            (MenuItemAction::SelectAll, false),
        ] {
            let enabled = if focused {
                (interactive && can_close_window && ctx.text_actions.iter().any(|a| a == item.id()))
                    .then_some(item)
            } else {
                history.then_some(item)
            };
            actions.push(BoundAction {
                item,
                visible: !matches!(item, MenuItemAction::Undo | MenuItemAction::Redo)
                    || focused
                    || has_vault,
                enabled,
                focused_text: focused,
            });
        }
    }
}

fn status_projection(s: &State, items: &[Item]) -> Option<StatusProjection> {
    if s.access.stopped {
        return None;
    }
    let (title_kind, vault_name) = match &s.access.target {
        None => (StatusTitleKind::NoVault, None),
        Some(target) => {
            let name = target
                .display_name
                .as_deref()
                .filter(|n| !n.is_empty())
                .or(target.file_name.as_deref().filter(|n| !n.is_empty()))
                .map(str::to_owned);
            let kind = match &s.unlocked {
                None => StatusTitleKind::Locked,
                Some(v) if workspace::write_restriction(s, v).is_some() => {
                    StatusTitleKind::UnlockedReadOnly
                }
                Some(_) => StatusTitleKind::Unlocked,
            };
            (kind, name)
        }
    };
    let actions = STATUS_ACTIONS
        .into_iter()
        .filter(|action| !action.requires_unlocked() || s.unlocked.is_some())
        .map(|action| {
            let item = items.iter().find(|i| i.action == action && i.enabled);
            StatusAction {
                action,
                id: action.id(),
                enabled: item.is_some(),
                reference: item.map(|i| i.reference.clone()).unwrap_or_default(),
                separator_before: action == MenuItemAction::AppSettings,
            }
        })
        .collect();
    Some(StatusProjection {
        title_kind,
        vault_name,
        actions,
    })
}

fn status_item(status: &StatusProjection) -> StatusItem {
    let header = match status.title_kind {
        StatusTitleKind::NoVault => status.title_kind.key().into(),
        StatusTitleKind::Locked | StatusTitleKind::Unlocked | StatusTitleKind::UnlockedReadOnly => {
            match status.vault_name.as_deref().filter(|n| !n.is_empty()) {
                Some(vault_name) => format!("{vault_name} · {}", status.title_kind.key()),
                None => status.title_kind.key().into(),
            }
        }
    };
    let actions = status
        .actions
        .iter()
        .map(|action| StatusItemAction {
            id: action.id.into(),
            title: action.id.into(),
            enabled: action.enabled,
            reference: action.reference.clone(),
            separator_before: action.separator_before,
        })
        .collect();
    let primary_reference = status
        .actions
        .iter()
        .find(|action| action.action == MenuItemAction::OpenMain)
        .map(|action| action.reference.clone())
        .unwrap_or_default();
    StatusItem {
        header,
        primary_reference,
        actions,
    }
}

impl Core {
    pub fn menu_snapshot(&self, context: Context) -> Snapshot {
        self.with(|s| {
            let key = context.window.clone();
            if !matches!(
                key.as_str(),
                "main" | "settings" | "generator" | "background"
            ) {
                return Snapshot {
                    items: Vec::new(),
                    status: None,
                    reply: Reply::default(),
                };
            }
            let publishes_status = matches!(key.as_str(), "main" | "background");
            let projection = Projection::new(s, &context);
            let refs = s.menus.entry(key).or_insert_with(|| Binding {
                context: context.clone(),
                state: Projection::default(),
                items: Vec::new(),
            });
            if refs.context != context || refs.state != projection {
                refs.items = projection
                    .actions
                    .iter()
                    .map(|bound| Item {
                        id: bound.item.id(),
                        action: bound.item,
                        visible: bound.visible,
                        enabled: bound.enabled.is_some(),
                        reference: String::new(),
                    })
                    .collect();
                refs.state = projection;
                refs.context = context;
            }
            for item in &mut refs.items {
                if item.visible && item.enabled && item.reference.is_empty() {
                    item.reference = uuid::Uuid::new_v4().to_string();
                }
            }
            let items = refs.items.clone();
            let status = publishes_status
                .then(|| status_projection(s, &items))
                .flatten();
            let mut reply = Reply::default();
            if publishes_status {
                reply.effects.push(Effect::SetStatusItem {
                    item: status.as_ref().map(status_item),
                });
            }
            Snapshot {
                items,
                status,
                reply,
            }
        })
    }

    pub fn menu_execute(&self, reference: &str, context: &Context) -> Execution {
        let mut result = self.with(|s| {
            let projection = Projection::new(s, context);
            let mut result = Execution::default();
            if reference.is_empty() {
                return result;
            }
            let Some((binding, index)) = s.menus.values_mut().find_map(|binding| {
                let index = binding
                    .items
                    .iter()
                    .position(|item| item.reference == reference)?;
                Some((binding, index))
            }) else {
                return result;
            };
            binding.items[index].reference.clear();
            if &binding.context != context || binding.state != projection {
                return result;
            }
            let bound = projection.actions[index];
            if !bound.visible {
                return result;
            }
            let Some(command) = bound.enabled else {
                return result;
            };
            result.command = Some(command);
            match command {
                MenuItemAction::Lock => self.lock_state(s, &mut result.reply, LockReason::Manual),
                MenuItemAction::Quit => result
                    .reply
                    .effects
                    .push(Effect::RequestApplicationTermination),
                MenuItemAction::OpenMain => {
                    let before_ready = self.auto_quick_unlock_ready_in(s);
                    let now_ms = self.clock.monotonic_ms();
                    s.quick.auto_unlock.arm_for_external_activation(
                        s.phase(),
                        s.close_coordination_active(),
                        now_ms,
                    );
                    if !before_ready && self.auto_quick_unlock_ready_in(s) {
                        result.reply.events.push(crate::Event::AccessChanged);
                    }
                    result.reply.effects.push(Effect::ActivateWindow);
                }
                MenuItemAction::Generator => {
                    result.reply.effects.push(Effect::ActivateWindow);
                    result.action = Some(command.id());
                }
                MenuItemAction::OpenVault | MenuItemAction::NewVault => {
                    if s.unlocked.is_some() {
                        self.lock_state(s, &mut result.reply, LockReason::Switched);
                    }
                    result.action = Some(command.id());
                }
                _ => result.action = Some(command.execution_id(bound.focused_text)),
            }
            result
        });
        self.autofill_session_changed(&mut result.reply);
        result
    }
}

#[cfg(test)]
mod tests;
