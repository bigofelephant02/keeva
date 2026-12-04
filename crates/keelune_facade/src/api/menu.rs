//! Window facts contain opaque identifiers and native editing capabilities only.
use keelune_core::menu;

use super::session::{ReplyView, core};

pub struct MenuContextView {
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

impl From<MenuContextView> for menu::Context {
    fn from(context: MenuContextView) -> Self {
        Self {
            window: context.window,
            modal: context.modal,
            busy: context.busy,
            unsubmitted: context.unsubmitted,
            in_recycle: context.in_recycle,
            session: context.session,
            entry: context.entry,
            group: context.group,
            focus: context.focus,
            text_actions: context.text_actions,
        }
    }
}

pub struct BoundMenuItemView {
    pub id: String,
    pub enabled: bool,
    pub reference: String,
}

pub struct MenuSnapshotView {
    pub items: Vec<BoundMenuItemView>,
    pub reply: ReplyView,
}

pub struct MenuResultView {
    pub action: Option<String>,
    pub reply: ReplyView,
}

#[flutter_rust_bridge::frb(sync)]
pub fn menu_snapshot(context: MenuContextView) -> MenuSnapshotView {
    let snapshot = core().menu_snapshot(context.into());
    MenuSnapshotView {
        items: snapshot
            .items
            .into_iter()
            .map(|item| BoundMenuItemView {
                id: item.id.into(),
                enabled: item.enabled,
                reference: item.reference,
            })
            .collect(),
        reply: snapshot.reply.into(),
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn menu_execute(reference: String, context: MenuContextView) -> MenuResultView {
    let result = core().menu_execute(&reference, &context.into());
    MenuResultView {
        action: result.action.map(str::to_owned),
        reply: result.reply.into(),
    }
}
