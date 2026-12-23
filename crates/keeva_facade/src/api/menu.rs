//! Window facts contain opaque identifiers and native editing capabilities only.
use keeva_core::{Core, menu};

use super::session::core;
use super::ui::{CommandResultView, dispatch_reply};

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

#[cfg(test)]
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

#[cfg(test)]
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
    pub result: CommandResultView,
}

pub struct MenuResultView {
    pub action: Option<String>,
    pub command: Option<MenuItemActionView>,
    pub result: CommandResultView,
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
        result: dispatch_reply(snapshot.reply),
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
        result: dispatch_reply(result.reply),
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
    use keepass::{
        Database, DatabaseKey,
        config::{DatabaseVersion, KdfConfig},
    };
    use keeva_core::{AccessIntent, Core, FileIdentity, FileRead, FileSelection, Outcome};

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
        let lock_item = snapshot
            .items
            .iter()
            .find(|item| item.action == MenuItemActionView::Lock)
            .expect("lock item");
        assert!(!lock_item.visible);
        assert!(!lock_item.enabled);
        let raw_snapshot = local.menu_snapshot(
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
            }
            .into(),
        );
        let [keeva_core::Effect::SetStatusItem { item: Some(item) }] =
            raw_snapshot.reply.effects.as_slice()
        else {
            panic!("expected SetStatusItem effect");
        };
        assert!(
            item.primary_reference
                == raw_snapshot
                    .items
                    .iter()
                    .find(|item| item.action == keeva_core::MenuItemAction::OpenMain)
                    .unwrap()
                    .reference
        );
        assert_eq!(
            StatusTitleKindView::parse_header(&item.header),
            (Some(StatusTitleKindView::NoVault), None)
        );
        for action in &item.actions {
            let bound = raw_snapshot
                .items
                .iter()
                .find(|item| item.id == action.id)
                .unwrap();
            assert_eq!(action.reference, bound.reference);
            let parsed_action = MenuItemActionView::from_core_id(&action.id);
            assert_eq!(
                action.separator_before,
                parsed_action == Some(MenuItemActionView::AppSettings)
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
                .map(|action| MenuItemActionView::from_core_id(&action.id))
                .collect::<Vec<_>>(),
            [
                Some(MenuItemActionView::OpenMain),
                Some(MenuItemActionView::Generator),
                Some(MenuItemActionView::AppSettings),
                Some(MenuItemActionView::Quit),
            ]
        );
        let gen_item = item
            .actions
            .iter()
            .find(|item| {
                MenuItemActionView::from_core_id(&item.id) == Some(MenuItemActionView::Generator)
            })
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

        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(0);
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password("synthetic-pw"))
            .unwrap();
        let dir = tempfile::tempdir().unwrap();
        local.start(dir.path().to_owned());
        let pick = local.submit_access_at(AccessIntent::OpenFile, 1);
        let keeva_core::Effect::PickOpenFile { token, .. } = pick.effects[0] else {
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
        let keeva_core::Effect::ReadFile { token, .. } = picked.effects[0] else {
            panic!("expected inspect read effect");
        };
        local.report(
            Outcome::FileRead {
                token,
                result: Ok(FileRead {
                    bytes: keeva_core::Zeroizing::new(bytes.clone()),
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
                secret: keeva_core::Zeroizing::new("synthetic-pw".into()),
            },
            4,
        );
        let keeva_core::Effect::ReadFile { token, .. } = unlock.effects[0] else {
            panic!("expected unlock read effect");
        };
        local.report(
            Outcome::FileRead {
                token,
                result: Ok(FileRead {
                    bytes: keeva_core::Zeroizing::new(bytes),
                    identity: Some(FileIdentity {
                        scope: "dev".into(),
                        value: "ino-ro".into(),
                    }),
                    writable: Some(false),
                }),
            },
            5,
        );
        let ro_snapshot = local.menu_snapshot(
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
            }
            .into(),
        );
        let [
            keeva_core::Effect::SetStatusItem {
                item: Some(ro_item),
            },
        ] = ro_snapshot.reply.effects.as_slice()
        else {
            panic!("expected SetStatusItem effect");
        };
        assert_eq!(
            StatusTitleKindView::parse_header(&ro_item.header),
            (
                Some(StatusTitleKindView::UnlockedReadOnly),
                Some("work.kdbx".to_owned())
            )
        );
        let lock_action = ro_item
            .actions
            .iter()
            .find(|a| a.id == "lock")
            .expect("lock status action");
        assert_eq!(
            MenuItemActionView::from_core_id(&lock_action.id),
            Some(MenuItemActionView::Lock)
        );
        assert!(lock_action.enabled);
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
