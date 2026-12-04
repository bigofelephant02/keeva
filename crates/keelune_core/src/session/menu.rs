//! Bind commands to the window, focused control, selected object and Rust state at display time.
use std::collections::HashMap;

use super::{AccessPhase, Core, Effect, LockReason, Reply, State, Token, draft, workspace};
use keelune_platform::{StatusItem, StatusItemAction};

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

#[derive(Clone)]
pub struct Item {
    pub id: &'static str,
    pub enabled: bool,
    pub reference: String,
}

pub struct Snapshot {
    pub items: Vec<Item>,
    pub reply: Reply,
}

#[derive(Default)]
pub struct Execution {
    pub action: Option<&'static str>,
    pub reply: Reply,
}

// Each window retains just its latest projection. A consumed reference never returns.
pub(super) type Bindings = HashMap<String, Binding>;
pub(super) struct Binding {
    context: Context,
    state: Projection,
    items: Vec<Item>,
}

type Action = Option<&'static str>;
const STATUS_ACTIONS: [(&str, &str); 5] = [
    ("openMain", "打开主窗口"),
    ("generator", "生成密码"),
    ("lock", "锁定密码库"),
    ("appSettings", "设置…"),
    ("quit", "退出 Keelune"),
];

#[derive(Default, PartialEq, Eq)]
struct Projection {
    epoch: u64,
    target: Option<String>,
    snapshot: Option<Token>,
    revision: Option<draft::Revision>,
    actions: Vec<(&'static str, Action)>,
}

impl Projection {
    fn new(s: &State, ctx: &Context) -> Self {
        let window = ctx.window.as_str();
        let main = window == "main";
        let interactive = !s.access.stopped;
        let front = interactive && !ctx.modal && s.close_request.is_none();
        let ready = front && !ctx.busy && !ctx.unsubmitted;
        // A main-window save can accept a close request and wait for verified readback.
        let lifecycle = front && (main || (!ctx.busy && !ctx.unsubmitted));
        let may_close = lifecycle && !(ctx.busy && ctx.unsubmitted);
        let vault = s.unlocked.as_ref();
        let session = vault.filter(|v| Some(&v.workspace) == ctx.session.as_ref());
        let workspace = session.filter(|_| main);
        let draft = vault.and_then(|v| v.drafts.menu_history(&v.workspace));
        let blocked = s.active_save_block().is_some();
        let idle = !s.save_in_progress();
        let browse = ready && workspace.is_some() && draft.is_none();
        let writable = ready
            && idle
            && !blocked
            && workspace.is_some_and(|v| workspace::write_restriction(s, v).is_none());
        let may_switch = ready
            && main
            && idle
            && !blocked
            && draft.is_none()
            && matches!(
                s.phase(),
                AccessPhase::Welcome | AccessPhase::Locked | AccessPhase::Unlocked
            )
            && (vault.is_none() || workspace.is_some());
        let edit = writable && browse && !ctx.in_recycle;
        let editable_entry = edit
            && ctx.focus.is_none()
            && workspace.is_some_and(|v| {
                ctx.entry
                    .as_deref()
                    .and_then(|e| workspace::entry_ref(v, e).ok())
                    .is_some_and(|entry| {
                        draft::editable_group(&v.database, entry.parent().id().uuid())
                    })
            });
        let valid_group = workspace.is_some_and(|v| {
            ctx.group.as_deref().is_none_or(|id| {
                uuid::Uuid::parse_str(id)
                    .is_ok_and(|group| draft::editable_group(&v.database, group))
            })
        });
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
        let (undo, redo) = if !writable {
            (false, false)
        } else if let Some((_, undo, redo)) = &draft {
            (*undo, *redo)
        } else if let Some(v) = workspace {
            let history = s.structure_history(v);
            (history.can_undo, history.can_redo)
        } else {
            (false, false)
        };
        let mut actions = Vec::new();
        for (id, enabled) in [
            ("openMain", ready),
            ("generator", ready),
            ("lock", lifecycle && vault.is_some()),
            ("appSettings", ready),
            ("quit", may_close),
            ("newVault", may_switch),
            ("openVault", may_switch),
            ("closeWindow", may_close && window != "background"),
            ("newEntry", edit && valid_group),
            ("editEntry", editable_entry),
            ("recycleEntry", recycle),
            ("save", save),
            (
                "vaultSettings",
                ready && matches!(window, "main" | "settings") && session.is_some(),
            ),
            ("reload", ready && workspace.is_some() && blocked && idle),
            ("search", browse && !ctx.in_recycle),
            ("toggleSidebar", ready && workspace.is_some()),
        ] {
            actions.push((id, enabled.then_some(id)));
        }
        for (id, text, history) in [
            ("undo", "textUndo", undo),
            ("redo", "textRedo", redo),
            ("cut", "textCut", false),
            ("copy", "textCopy", false),
            ("paste", "textPaste", false),
            ("delete", "textDelete", false),
            ("selectAll", "textSelectAll", false),
        ] {
            let action = if ctx.focus.is_some() {
                (interactive && window != "background" && ctx.text_actions.iter().any(|a| a == id))
                    .then_some(text)
            } else {
                history.then_some(id)
            };
            actions.push((id, action));
        }
        Self {
            epoch: s.epoch,
            target: s.access.target.as_ref().map(|t| t.id.clone()),
            snapshot: vault.map(|v| v.snapshot),
            revision: draft.map(|d| d.0),
            actions,
        }
    }
}

fn status_item(s: &State, items: &[Item]) -> Option<StatusItem> {
    if s.access.stopped {
        return None;
    }
    let header = s.access.target.as_ref().map_or_else(
        || "未选择密码库".into(),
        |target| {
            let name = target
                .display_name
                .as_deref()
                .filter(|n| !n.is_empty())
                .unwrap_or(&target.file_name);
            let status = match &s.unlocked {
                None => "已锁定",
                Some(v) if workspace::write_restriction(s, v).is_some() => "已解锁 · 只读",
                Some(_) => "已解锁",
            };
            format!("{name} · {status}")
        },
    );
    let actions = STATUS_ACTIONS
        .into_iter()
        .map(|(id, title)| StatusItemAction {
            id: id.into(),
            title: title.into(),
            enabled: items.iter().any(|i| i.id == id && i.enabled),
        })
        .collect();
    Some(StatusItem { header, actions })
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
                    .map(|(id, a)| Item {
                        id,
                        enabled: a.is_some(),
                        reference: String::new(),
                    })
                    .collect();
                refs.state = projection;
                refs.context = context;
            }
            for item in &mut refs.items {
                if item.enabled && item.reference.is_empty() {
                    item.reference = uuid::Uuid::new_v4().to_string();
                }
            }
            let items = refs.items.clone();
            let mut reply = Reply::default();
            if publishes_status {
                reply.effects.push(Effect::SetStatusItem {
                    item: status_item(s, &items),
                });
            }
            Snapshot { items, reply }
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
            match projection.actions[index].1 {
                Some("lock") => self.lock_state(s, &mut result.reply, LockReason::Manual),
                Some("quit") => result
                    .reply
                    .effects
                    .push(Effect::RequestApplicationTermination),
                Some("openMain") => result.reply.effects.push(Effect::ActivateWindow),
                Some("generator") => {
                    result.reply.effects.push(Effect::ActivateWindow);
                    result.action = Some("generator");
                }
                action @ Some("openVault" | "newVault") => {
                    if s.unlocked.is_some() {
                        self.lock_state(s, &mut result.reply, LockReason::Switched);
                    }
                    result.action = action;
                }
                action => result.action = action,
            }
            result
        });
        self.autofill_session_changed(&mut result.reply);
        result
    }
}

#[cfg(test)]
mod tests;
