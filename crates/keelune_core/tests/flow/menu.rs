use super::support::{Fixture, PASSWORD, entries, synthetic_vault};
use keelune_core::{
    AccessPhase, Effect, Zeroizing, draft,
    menu::{Context, Snapshot, StatusTitleKind},
    workspace::Scope,
};
use keepass::db::fields;

fn workspace(writable: bool) -> (Fixture, Context) {
    let mut f = Fixture::new();
    f.platform
        .add_file("/syn/menu.kdbx", &synthetic_vault(), writable);
    let id = f.open("/syn/menu.kdbx");
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(1).unwrap().session;
    let entry = entries(&f.core, &session, &Scope::All)
        .unwrap()
        .remove(0)
        .id;
    (
        f,
        Context {
            window: "main".into(),
            session: Some(session),
            entry: Some(entry),
            ..Default::default()
        },
    )
}

fn item<'a>(snapshot: &'a Snapshot, id: &str) -> &'a keelune_core::menu::Item {
    snapshot.items.iter().find(|i| i.id == id).unwrap()
}

#[test]
fn readonly_library_exposes_its_state_and_only_browsing_commands() {
    let (f, ctx) = workspace(false);
    let menu = f.core.menu_snapshot(ctx.clone());
    for id in ["lock", "vaultSettings", "search", "toggleSidebar"] {
        assert!(item(&menu, id).visible, "{id}");
        assert!(item(&menu, id).enabled, "{id}");
    }
    for id in [
        "newEntry",
        "save",
        "editEntry",
        "recycleEntry",
        "undo",
        "redo",
    ] {
        assert!(item(&menu, id).visible, "{id}");
        assert!(!item(&menu, id).enabled, "{id}");
    }
    let status = menu.status.as_ref().expect("expected status projection");
    assert_eq!(status.title_kind, StatusTitleKind::UnlockedReadOnly);
    assert_eq!(status.vault_name.as_deref(), Some("menu.kdbx"));
    let projection_actions: Vec<_> = status.actions.iter().map(|a| a.id).collect();
    assert_eq!(
        projection_actions,
        ["openMain", "generator", "lock", "appSettings", "quit"]
    );
    let [
        Effect::SetStatusItem {
            item: Some(status_item),
        },
    ] = menu.reply.effects.as_slice()
    else {
        panic!("expected status item")
    };
    assert_eq!(status_item.header, "menu.kdbx · unlockedReadOnly");
    assert!(status_item.primary_reference == item(&menu, "openMain").reference);
    for action in &status_item.actions {
        assert_eq!(action.separator_before, action.id == "appSettings");
    }
    let actions: Vec<_> = status_item.actions.iter().map(|a| a.id.as_str()).collect();
    assert_eq!(
        actions,
        ["openMain", "generator", "lock", "appSettings", "quit"]
    );
    assert!(!menu.reply.changed());
    f.core.lock();
    let locked = f.core.menu_snapshot(ctx.clone());
    for id in [
        "lock",
        "vaultSettings",
        "search",
        "toggleSidebar",
        "newEntry",
        "save",
        "editEntry",
        "recycleEntry",
    ] {
        assert!(!item(&locked, id).visible, "{id}");
    }
    assert!(
        locked
            .status
            .as_ref()
            .unwrap()
            .actions
            .iter()
            .all(|action| action.id != "lock")
    );
    assert!(
        f.core
            .menu_execute(&status_item.primary_reference, &ctx)
            .command
            .is_none()
    );
}

#[test]
fn entry_references_reject_reselection_draft_changes_lock_and_library_switch() {
    let (mut f, mut ctx) = workspace(true);
    let menu = f.core.menu_snapshot(ctx.clone());
    let old = &item(&menu, "editEntry").reference;
    let refreshed = f.core.menu_snapshot(ctx.clone());
    assert!(!old.is_empty());
    assert_eq!(old, &item(&refreshed, "editEntry").reference);
    let session = ctx.session.clone().unwrap();
    let entries = entries(&f.core, &session, &Scope::All).unwrap();
    ctx.entry = Some(entries[1].id.clone());
    assert!(f.core.menu_execute(old, &ctx).action.is_none());
    let selected = f.core.menu_snapshot(ctx.clone());
    let pending = f
        .core
        .begin_draft(&session, draft::Target::Existing(entries[1].id.clone()))
        .unwrap();
    assert!(
        f.core
            .menu_execute(&item(&selected, "newVault").reference, &ctx)
            .action
            .is_none()
    );
    let clean = f.core.menu_snapshot(ctx.clone());
    for id in [
        "save",
        "editEntry",
        "newEntry",
        "openVault",
        "newVault",
        "recycleEntry",
    ] {
        assert!(!item(&clean, id).enabled, "{id}");
    }
    let changed = f
        .core
        .update_draft(
            &session,
            &pending.revision,
            1,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("synthetic updated".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let dirty = f.core.menu_snapshot(ctx.clone());
    assert!(item(&dirty, "save").enabled);
    assert!(item(&dirty, "undo").enabled);
    f.core.discard_draft(&session, &changed.revision).unwrap();
    assert!(
        f.core
            .menu_execute(&item(&dirty, "save").reference, &ctx)
            .action
            .is_none()
    );
    let before_switch = f.core.menu_snapshot(ctx.clone());
    let switch = f
        .core
        .menu_execute(&item(&before_switch, "openVault").reference, &ctx);
    assert_eq!(switch.action, Some("openVault"));
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    let stale = f
        .core
        .menu_execute(&item(&before_switch, "lock").reference, &ctx);
    assert!(stale.reply.effects.is_empty());
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn text_focus_blocks_entry_edits_and_settings_bind_the_authenticated_library() {
    let (f, mut context) = workspace(true);
    context.focus = Some("search".into());
    let snapshot = f.core.menu_snapshot(context.clone());
    for id in ["editEntry", "recycleEntry"] {
        assert!(!item(&snapshot, id).enabled, "{id}");
    }
    let session = context.session.as_deref().unwrap();
    f.core
        .begin_draft(
            session,
            draft::Target::Existing(context.entry.clone().unwrap()),
        )
        .unwrap();
    for window in ["main", "settings"] {
        context.window = window.into();
        let projection = f.core.menu_snapshot(context.clone());
        assert!(item(&projection, "vaultSettings").enabled, "{window}");
        let stale = Context {
            session: Some("revoked-session".into()),
            ..context.clone()
        };
        assert!(
            f.core
                .menu_execute(&item(&projection, "vaultSettings").reference, &stale)
                .action
                .is_none()
        );
        assert!(!item(&f.core.menu_snapshot(stale), "vaultSettings").enabled);
    }
}
