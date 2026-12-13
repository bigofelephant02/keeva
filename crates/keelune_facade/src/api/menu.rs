//! Window facts contain opaque identifiers and native editing capabilities only.
use keelune_core::{Core, menu};

use super::session::{ReplyView, core};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MenuItemActionView {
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

impl From<menu::MenuItemAction> for MenuItemActionView {
    fn from(value: menu::MenuItemAction) -> Self {
        use menu::MenuItemAction as A;
        match value {
            A::OpenMain => Self::OpenMain,
            A::Generator => Self::Generator,
            A::Lock => Self::Lock,
            A::AppSettings => Self::AppSettings,
            A::Quit => Self::Quit,
            A::NewVault => Self::NewVault,
            A::OpenVault => Self::OpenVault,
            A::CloseWindow => Self::CloseWindow,
            A::NewEntry => Self::NewEntry,
            A::EditEntry => Self::EditEntry,
            A::RecycleEntry => Self::RecycleEntry,
            A::Save => Self::Save,
            A::VaultSettings => Self::VaultSettings,
            A::ImportVault => Self::ImportVault,
            A::ExportVault => Self::ExportVault,
            A::Search => Self::Search,
            A::ToggleSidebar => Self::ToggleSidebar,
            A::Undo => Self::Undo,
            A::Redo => Self::Redo,
            A::Cut => Self::Cut,
            A::Copy => Self::Copy,
            A::Paste => Self::Paste,
            A::Delete => Self::Delete,
            A::SelectAll => Self::SelectAll,
        }
    }
}

impl MenuItemActionView {
    const ALL_CORE: [menu::MenuItemAction; 24] = [
        menu::MenuItemAction::OpenMain,
        menu::MenuItemAction::Generator,
        menu::MenuItemAction::Lock,
        menu::MenuItemAction::AppSettings,
        menu::MenuItemAction::Quit,
        menu::MenuItemAction::NewVault,
        menu::MenuItemAction::OpenVault,
        menu::MenuItemAction::CloseWindow,
        menu::MenuItemAction::NewEntry,
        menu::MenuItemAction::EditEntry,
        menu::MenuItemAction::RecycleEntry,
        menu::MenuItemAction::Save,
        menu::MenuItemAction::VaultSettings,
        menu::MenuItemAction::ImportVault,
        menu::MenuItemAction::ExportVault,
        menu::MenuItemAction::Search,
        menu::MenuItemAction::ToggleSidebar,
        menu::MenuItemAction::Undo,
        menu::MenuItemAction::Redo,
        menu::MenuItemAction::Cut,
        menu::MenuItemAction::Copy,
        menu::MenuItemAction::Paste,
        menu::MenuItemAction::Delete,
        menu::MenuItemAction::SelectAll,
    ];

    pub(crate) fn from_core_id(id: &str) -> Option<Self> {
        Self::ALL_CORE
            .into_iter()
            .find(|action| action.id() == id)
            .map(Into::into)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StatusTitleKindView {
    NoVault,
    Locked,
    Unlocked,
    UnlockedReadOnly,
}

impl From<menu::StatusTitleKind> for StatusTitleKindView {
    fn from(value: menu::StatusTitleKind) -> Self {
        match value {
            menu::StatusTitleKind::NoVault => Self::NoVault,
            menu::StatusTitleKind::Locked => Self::Locked,
            menu::StatusTitleKind::Unlocked => Self::Unlocked,
            menu::StatusTitleKind::UnlockedReadOnly => Self::UnlockedReadOnly,
        }
    }
}

impl StatusTitleKindView {
    pub(crate) fn parse_header(header: &str) -> (Option<Self>, Option<String>) {
        if header == menu::StatusTitleKind::NoVault.key() {
            return (Some(Self::NoVault), None);
        }
        if let Some(kind) = [
            menu::StatusTitleKind::Locked,
            menu::StatusTitleKind::Unlocked,
            menu::StatusTitleKind::UnlockedReadOnly,
        ]
        .into_iter()
        .find(|kind| kind.key() == header)
        {
            return (Some(kind.into()), None);
        }
        let Some((vault_name, suffix)) = header.rsplit_once(" · ") else {
            return (None, None);
        };
        let kind = [
            menu::StatusTitleKind::Locked,
            menu::StatusTitleKind::Unlocked,
            menu::StatusTitleKind::UnlockedReadOnly,
        ]
        .into_iter()
        .find(|kind| kind.key() == suffix)
        .map(Into::into);
        (kind, kind.map(|_| vault_name.to_owned()))
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusActionView {
    pub action: MenuItemActionView,
    pub id: String,
    pub enabled: bool,
    pub reference: String,
    pub separator_before: bool,
}

impl From<menu::StatusAction> for StatusActionView {
    fn from(value: menu::StatusAction) -> Self {
        Self {
            action: value.action.into(),
            id: value.id.into(),
            enabled: value.enabled,
            reference: value.reference,
            separator_before: value.separator_before,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusProjectionView {
    pub title_kind: StatusTitleKindView,
    pub vault_name: Option<String>,
    pub actions: Vec<StatusActionView>,
}

impl From<menu::StatusProjection> for StatusProjectionView {
    fn from(value: menu::StatusProjection) -> Self {
        Self {
            title_kind: value.title_kind.into(),
            vault_name: value.vault_name,
            actions: value.actions.into_iter().map(Into::into).collect(),
        }
    }
}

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
    pub action: MenuItemActionView,
    pub visible: bool,
    pub enabled: bool,
    pub reference: String,
}

pub struct MenuSnapshotView {
    pub items: Vec<BoundMenuItemView>,
    pub status: Option<StatusProjectionView>,
    pub reply: ReplyView,
}

pub struct MenuResultView {
    pub action: Option<String>,
    pub command: Option<MenuItemActionView>,
    pub reply: ReplyView,
}

pub(crate) fn menu_snapshot_with(target: &Core, context: MenuContextView) -> MenuSnapshotView {
    let snapshot = target.menu_snapshot(context.into());
    MenuSnapshotView {
        items: snapshot
            .items
            .into_iter()
            .map(|item| BoundMenuItemView {
                id: item.id.into(),
                action: item.action.into(),
                visible: item.visible,
                enabled: item.enabled,
                reference: item.reference,
            })
            .collect(),
        status: snapshot.status.map(Into::into),
        reply: snapshot.reply.into(),
    }
}

pub(crate) fn menu_execute_with(
    target: &Core,
    reference: &str,
    context: &MenuContextView,
) -> MenuResultView {
    let result = target.menu_execute(reference, &context.clone_to_core());
    MenuResultView {
        action: result.action.map(str::to_owned),
        command: result.command.map(Into::into),
        reply: result.reply.into(),
    }
}

impl MenuContextView {
    fn clone_to_core(&self) -> menu::Context {
        menu::Context {
            window: self.window.clone(),
            modal: self.modal,
            busy: self.busy,
            unsubmitted: self.unsubmitted,
            in_recycle: self.in_recycle,
            session: self.session.clone(),
            entry: self.entry.clone(),
            group: self.group.clone(),
            focus: self.focus.clone(),
            text_actions: self.text_actions.clone(),
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn menu_snapshot(context: MenuContextView) -> MenuSnapshotView {
    menu_snapshot_with(core(), context)
}

#[flutter_rust_bridge::frb(sync)]
pub fn menu_execute(reference: String, context: MenuContextView) -> MenuResultView {
    menu_execute_with(core(), &reference, &context)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::session_views::{EffectView, StatusItemActionView, StatusItemView};
    use keelune_core::{AccessIntent, Core, FileIdentity, FileRead, FileSelection, Outcome};
    use keepass::{
        Database, DatabaseKey,
        config::{DatabaseVersion, KdfConfig},
    };

    #[test]
    fn semantic_menu_projection_and_status_item_preserve_enums_without_chinese() {
        let local = Core::new();
        let snapshot = menu_snapshot_with(
            &local,
            MenuContextView {
                window: "background".into(),
                modal: false,
                busy: false,
                unsubmitted: false,
                in_recycle: false,
                session: None,
                entry: None,
                group: None,
                focus: None,
                text_actions: Vec::new(),
            },
        );
        let status = snapshot
            .status
            .as_ref()
            .expect("status projection expected");
        assert_eq!(status.title_kind, StatusTitleKindView::NoVault);
        assert_eq!(status.vault_name, None);
        assert_eq!(
            status.actions.iter().map(|a| a.action).collect::<Vec<_>>(),
            [
                MenuItemActionView::OpenMain,
                MenuItemActionView::Generator,
                MenuItemActionView::AppSettings,
                MenuItemActionView::Quit,
            ]
        );
        assert!(
            status
                .actions
                .iter()
                .all(|action| action.action != MenuItemActionView::Lock)
        );
        for action in &status.actions {
            let bound = snapshot
                .items
                .iter()
                .find(|item| item.id == action.id)
                .unwrap();
            assert_eq!(action.reference, bound.reference);
            assert_eq!(action.reference.is_empty(), !action.enabled);
        }
        let lock_item = snapshot
            .items
            .iter()
            .find(|item| item.action == MenuItemActionView::Lock)
            .expect("lock item");
        assert!(!lock_item.visible);
        assert!(!lock_item.enabled);
        let gen_item = status
            .actions
            .iter()
            .find(|item| item.action == MenuItemActionView::Generator)
            .expect("generator item");
        let exec = menu_execute_with(
            &local,
            &gen_item.reference,
            &MenuContextView {
                window: "background".into(),
                modal: false,
                busy: false,
                unsubmitted: false,
                in_recycle: false,
                session: None,
                entry: None,
                group: None,
                focus: None,
                text_actions: Vec::new(),
            },
        );
        assert_eq!(exec.command, Some(MenuItemActionView::Generator));
        assert_eq!(exec.action.as_deref(), Some("generator"));

        let [EffectView::SetStatusItem { item: Some(item) }] = snapshot.reply.effects.as_slice()
        else {
            panic!("expected SetStatusItem effect");
        };
        assert!(
            item.primary_reference
                == snapshot
                    .items
                    .iter()
                    .find(|item| item.action == MenuItemActionView::OpenMain)
                    .unwrap()
                    .reference
        );
        assert_eq!(item.title_kind, Some(StatusTitleKindView::NoVault));
        assert_eq!(item.vault_name, None);
        for action in &item.actions {
            let projected = status.actions.iter().find(|a| a.id == action.id).unwrap();
            assert_eq!(action.reference, projected.reference);
            assert_eq!(action.separator_before, projected.separator_before);
            assert_eq!(
                action.separator_before,
                action.action == Some(MenuItemActionView::AppSettings)
            );
            assert_eq!(action.reference.is_empty(), !action.enabled);
        }
        assert!(
            !item
                .header
                .chars()
                .any(|c| ('\u{4e00}'..='\u{9fff}').contains(&c))
        );
        assert_eq!(
            item.actions
                .iter()
                .map(|action| action.action)
                .collect::<Vec<_>>(),
            [
                Some(MenuItemActionView::OpenMain),
                Some(MenuItemActionView::Generator),
                Some(MenuItemActionView::AppSettings),
                Some(MenuItemActionView::Quit),
            ]
        );

        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(0);
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password("synthetic-pw"))
            .unwrap();
        let dir = tempfile::tempdir().unwrap();
        local.start(dir.path().to_owned());
        let pick = local.submit_access_at(AccessIntent::OpenFile, 1);
        let keelune_core::Effect::PickOpenFile { token, .. } = pick.effects[0] else {
            panic!("expected pick effect");
        };
        let picked = local.report(
            Outcome::OpenFilePicked {
                token,
                result: Ok(Some(FileSelection {
                    reference: "ref-1".into(),
                    display_name: Some("work.kdbx".into()),
                    directory: None,
                    writable: Some(false),
                })),
            },
            2,
        );
        let keelune_core::Effect::ReadFile { token, .. } = picked.effects[0] else {
            panic!("expected inspect read effect");
        };
        local.report(
            Outcome::FileRead {
                token,
                result: Ok(FileRead {
                    bytes: keelune_core::Zeroizing::new(bytes.clone()),
                    identity: Some(FileIdentity {
                        scope: "dev".into(),
                        value: "ino-ro".into(),
                    }),
                    writable: Some(false),
                }),
            },
            3,
        );
        let vault_id = local.access_view().target.unwrap().id;
        let unlock = local.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: vault_id,
                secret: keelune_core::Zeroizing::new("synthetic-pw".into()),
            },
            4,
        );
        let keelune_core::Effect::ReadFile { token, .. } = unlock.effects[0] else {
            panic!("expected unlock read effect");
        };
        local.report(
            Outcome::FileRead {
                token,
                result: Ok(FileRead {
                    bytes: keelune_core::Zeroizing::new(bytes),
                    identity: Some(FileIdentity {
                        scope: "dev".into(),
                        value: "ino-ro".into(),
                    }),
                    writable: Some(false),
                }),
            },
            5,
        );
        let ro_snapshot = menu_snapshot_with(
            &local,
            MenuContextView {
                window: "main".into(),
                modal: false,
                busy: false,
                unsubmitted: false,
                in_recycle: false,
                session: None,
                entry: None,
                group: None,
                focus: None,
                text_actions: Vec::new(),
            },
        );
        assert!(matches!(
            ro_snapshot.reply.effects.as_slice(),
            [EffectView::SetStatusItem {
                item: Some(StatusItemView {
                    title_kind: Some(StatusTitleKindView::UnlockedReadOnly),
                    vault_name: Some(name),
                    actions,
                    ..
                })
            }] if name == "work.kdbx"
                && matches!(
                    actions.iter().find(|a| a.id == "lock"),
                    Some(StatusItemActionView {
                        action: Some(MenuItemActionView::Lock),
                        enabled: true,
                        ..
                    })
                )
        ));
        assert_eq!(
            StatusTitleKindView::parse_header("locked"),
            (Some(StatusTitleKindView::Locked), None)
        );
        assert_eq!(
            MenuItemActionView::from_core_id("importVault"),
            Some(MenuItemActionView::ImportVault)
        );
        assert_eq!(
            MenuItemActionView::from_core_id("exportVault"),
            Some(MenuItemActionView::ExportVault)
        );
    }
}
