use super::*;
use crate::{CloseScope, close::CloseReply};

fn main_window() -> Context {
    Context {
        window: "main".into(),
        ..Default::default()
    }
}

#[test]
fn locked_menu_hides_vault_commands_and_status_omits_lock() {
    let core = crate::session::tests::unlocked(0);
    core.lock();
    for window in ["main", "settings", "generator", "background"] {
        let snapshot = core.menu_snapshot(Context {
            window: window.into(),
            ..Default::default()
        });
        for id in [
            "lock",
            "newEntry",
            "editEntry",
            "recycleEntry",
            "save",
            "vaultSettings",
            "importVault",
            "exportVault",
            "search",
            "toggleSidebar",
        ] {
            let item = snapshot.items.iter().find(|item| item.id == id).unwrap();
            assert!(!item.visible, "locked command {id} must be hidden");
            assert!(!item.enabled && item.reference.is_empty());
        }
        if let Some(status) = snapshot.status {
            assert!(
                status
                    .actions
                    .iter()
                    .all(|action| action.action != MenuItemAction::Lock)
            );
        }
    }
}

#[test]
fn unlocked_menu_keeps_vault_commands_visible_during_modal_and_busy() {
    let core = crate::session::tests::unlocked(0);
    for context in [
        main_window(),
        Context {
            modal: true,
            busy: true,
            ..main_window()
        },
    ] {
        let snapshot = core.menu_snapshot(context);
        for id in [
            "lock",
            "newEntry",
            "editEntry",
            "recycleEntry",
            "save",
            "vaultSettings",
            "importVault",
            "exportVault",
            "search",
            "toggleSidebar",
        ] {
            assert!(
                snapshot
                    .items
                    .iter()
                    .find(|item| item.id == id)
                    .unwrap()
                    .visible,
                "{id}"
            );
        }
    }
}

#[test]
fn undo_and_redo_visibility_requires_text_focus_or_unlocked_vault() {
    let core = Core::new();
    let unfocused = core.menu_snapshot(main_window());
    for item in unfocused
        .items
        .iter()
        .filter(|item| matches!(item.action, MenuItemAction::Undo | MenuItemAction::Redo))
    {
        assert!(
            !item.visible,
            "unfocused history command {} must be hidden",
            item.id
        );
    }
    let focused = core.menu_snapshot(Context {
        focus: Some("control".into()),
        ..main_window()
    });
    for item in focused
        .items
        .iter()
        .filter(|item| matches!(item.action, MenuItemAction::Undo | MenuItemAction::Redo))
    {
        assert!(item.visible);
    }
    let unlocked = crate::session::tests::unlocked(0).menu_snapshot(main_window());
    for item in unlocked
        .items
        .iter()
        .filter(|item| matches!(item.action, MenuItemAction::Undo | MenuItemAction::Redo))
    {
        assert!(item.visible);
    }
}

#[test]
fn modal_status_primary_reference_opens_main_once() {
    let core = Core::new();
    let context = Context {
        modal: true,
        busy: true,
        window: "background".into(),
        ..Default::default()
    };
    let snapshot = core.menu_snapshot(context.clone());
    let main = snapshot
        .items
        .iter()
        .find(|item| item.action == MenuItemAction::OpenMain)
        .unwrap();
    assert!(
        main.enabled,
        "opening the main window must remain enabled during a modal"
    );
    let [Effect::SetStatusItem { item: Some(item) }] = snapshot.reply.effects.as_slice() else {
        panic!("status item expected");
    };
    assert!(item.primary_reference == main.reference);
    let result = core.menu_execute(&item.primary_reference, &context);
    assert_eq!(result.command, Some(MenuItemAction::OpenMain));
    assert!(matches!(
        result.reply.effects.as_slice(),
        [Effect::ActivateWindow]
    ));
    assert!(
        core.menu_execute(&item.primary_reference, &context)
            .command
            .is_none()
    );
}

#[test]
fn status_primary_reference_reuses_open_main_binding() {
    let core = Core::new();
    let snapshot = core.menu_snapshot(main_window());
    let main = snapshot
        .items
        .iter()
        .find(|item| item.action == MenuItemAction::OpenMain)
        .unwrap();
    let [Effect::SetStatusItem { item: Some(item) }] = snapshot.reply.effects.as_slice() else {
        panic!("status item expected");
    };
    assert!(
        item.primary_reference == main.reference,
        "primary activation must reuse the Rust-issued binding"
    );
}

#[test]
fn status_separates_app_settings_without_platform_business_rules() {
    let snapshot = Core::new().menu_snapshot(main_window());
    let [Effect::SetStatusItem { item: Some(item) }] = snapshot.reply.effects.as_slice() else {
        panic!("status item expected");
    };
    for action in &item.actions {
        assert_eq!(
            action.separator_before,
            action.id == "appSettings",
            "{} separation",
            action.id
        );
    }
}

#[test]
fn status_primary_reference_is_revoked_after_lock_and_shutdown() {
    for stop in [false, true] {
        let core = crate::session::tests::unlocked(0);
        let context = main_window();
        let snapshot = core.menu_snapshot(context.clone());
        let [Effect::SetStatusItem { item: Some(item) }] = snapshot.reply.effects.as_slice() else {
            panic!("status item expected");
        };
        if stop {
            core.shutdown();
        } else {
            core.lock();
        }
        let result = core.menu_execute(&item.primary_reference, &context);
        assert!(result.command.is_none());
        assert!(result.reply.effects.is_empty());
        let current = core.menu_snapshot(context);
        if stop {
            assert!(current.status.is_none());
            assert!(current.items.iter().all(|item| !item.enabled));
        } else {
            assert!(
                current
                    .items
                    .iter()
                    .find(|item| item.action == MenuItemAction::OpenMain)
                    .unwrap()
                    .enabled
            );
        }
    }
}

#[test]
fn welcome_menu_opens_generator_once_and_disables_lock() {
    let core = Core::new();
    let context = main_window();
    let snapshot = core.menu_snapshot(context.clone());
    let item = |id| snapshot.items.iter().find(|i| i.id == id).unwrap();
    assert!(!item("lock").enabled);
    assert!(item("generator").enabled);
    let reference = &item("generator").reference;
    assert_eq!(
        core.menu_execute(reference, &context).action,
        Some("generator")
    );
    assert!(core.menu_execute(reference, &context).action.is_none());
}

#[test]
fn status_item_references_execute_once_through_menu_execute() {
    for window in ["main", "background"] {
        for expected in STATUS_ACTIONS
            .into_iter()
            .filter(|action| !action.requires_unlocked())
        {
            let core = Core::new();
            let context = Context {
                window: window.into(),
                ..Default::default()
            };
            let snapshot = core.menu_snapshot(context.clone());
            let [Effect::SetStatusItem { item: Some(item) }] = snapshot.reply.effects.as_slice()
            else {
                panic!("expected status item effect");
            };
            for action in &item.actions {
                let bound = snapshot.items.iter().find(|i| i.id == action.id).unwrap();
                let projected = snapshot
                    .status
                    .as_ref()
                    .unwrap()
                    .actions
                    .iter()
                    .find(|i| i.id == action.id)
                    .unwrap();
                assert_eq!(action.reference, bound.reference);
                assert_eq!(projected.reference, action.reference);
                assert_eq!(action.reference.is_empty(), !action.enabled);
            }
            let action = item.actions.iter().find(|a| a.id == expected.id()).unwrap();
            let result = core.menu_execute(&action.reference, &context);
            assert_eq!(result.command, action.enabled.then_some(expected));
            if action.enabled {
                match expected {
                    MenuItemAction::OpenMain | MenuItemAction::Generator => {
                        assert!(matches!(
                            result.reply.effects.as_slice(),
                            [Effect::ActivateWindow]
                        ));
                    }
                    MenuItemAction::Quit => {
                        assert!(matches!(
                            result.reply.effects.as_slice(),
                            [Effect::RequestApplicationTermination]
                        ));
                    }
                    MenuItemAction::AppSettings => assert_eq!(result.action, Some("appSettings")),
                    _ => unreachable!(),
                }
            } else {
                assert!(result.reply.effects.is_empty());
                assert!(result.action.is_none());
            }
            let consumed = core.menu_execute(&action.reference, &context);
            assert!(consumed.command.is_none());
            assert!(consumed.reply.effects.is_empty());
            assert!(consumed.action.is_none());
        }
    }
}

#[test]
fn status_item_references_fail_closed_after_projection_changes_and_lock() {
    let core = Core::new();
    let context = Context {
        window: "background".into(),
        ..Default::default()
    };
    let initial = core.menu_snapshot(context.clone());
    let [Effect::SetStatusItem { item: Some(item) }] = initial.reply.effects.as_slice() else {
        panic!("expected status item effect");
    };
    let generator = item.actions.iter().find(|a| a.id == "generator").unwrap();
    let modal = Context {
        modal: true,
        ..context.clone()
    };
    let disabled = core.menu_snapshot(modal.clone());
    let [Effect::SetStatusItem { item: Some(item) }] = disabled.reply.effects.as_slice() else {
        panic!("expected disabled status item effect");
    };
    assert!(
        item.actions
            .iter()
            .filter(|action| action.id != "openMain")
            .all(|a| !a.enabled && a.reference.is_empty())
    );
    for (reference, current) in [
        (generator.reference.as_str(), &context),
        (generator.reference.as_str(), &modal),
        ("", &modal),
    ] {
        let result = core.menu_execute(reference, current);
        assert!(result.command.is_none());
        assert!(result.action.is_none());
        assert!(result.reply.effects.is_empty());
    }
    let fresh = core.menu_snapshot(context.clone());
    let [Effect::SetStatusItem { item: Some(item) }] = fresh.reply.effects.as_slice() else {
        panic!("expected refreshed status item effect");
    };
    let generator = item.actions.iter().find(|a| a.id == "generator").unwrap();
    assert!(generator.enabled && !generator.reference.is_empty());
    assert_eq!(
        core.menu_execute(&generator.reference, &context).command,
        Some(MenuItemAction::Generator)
    );

    let unlocked = crate::session::tests::unlocked(0);
    let snapshot = unlocked.menu_snapshot(main_window());
    let [Effect::SetStatusItem { item: Some(item) }] = snapshot.reply.effects.as_slice() else {
        panic!("expected unlocked status item effect");
    };
    let lock = item.actions.iter().find(|a| a.id == "lock").unwrap();
    assert!(lock.enabled && !lock.reference.is_empty());
    assert_eq!(
        unlocked
            .menu_execute(&lock.reference, &main_window())
            .command,
        Some(MenuItemAction::Lock)
    );
    let generator = item.actions.iter().find(|a| a.id == "generator").unwrap();
    let stale = unlocked.menu_execute(&generator.reference, &main_window());
    assert!(stale.command.is_none());
    assert!(stale.action.is_none());
    assert!(stale.reply.effects.is_empty());
    let locked = unlocked.menu_snapshot(main_window());
    assert!(
        locked
            .status
            .unwrap()
            .actions
            .into_iter()
            .all(|action| action.action != MenuItemAction::Lock)
    );
}

#[test]
fn menu_projection_does_not_expose_save_block_reload() {
    for core in [Core::new(), crate::session::tests::unlocked(0)] {
        for window in ["main", "settings", "generator", "background"] {
            let menu = core.menu_snapshot(Context {
                window: window.into(),
                ..Default::default()
            });
            assert!(
                menu.items.iter().all(|item| item.id != "reload"),
                "{window} must not expose the save-block recovery command"
            );
        }
    }
}

#[test]
fn approved_main_close_locks_before_hiding_and_reopen_only_activates() {
    let core = crate::session::tests::unlocked(0);
    let CloseReply::Allow(reply) = core.request_close("main-close".into(), CloseScope::Window)
    else {
        panic!("expected approval")
    };
    assert!(matches!(reply.effects.last(), Some(Effect::HideWindow)));
    assert!(core.workspace_start(1).is_err());
    let context = Context {
        window: "background".into(),
        ..Default::default()
    };
    let snapshot = core.menu_snapshot(context.clone());
    let item = snapshot.items.iter().find(|i| i.id == "openMain").unwrap();
    assert!(matches!(
        core.menu_execute(&item.reference, &context)
            .reply
            .effects
            .as_slice(),
        [Effect::ActivateWindow]
    ));
}

#[test]
fn closing_welcome_clears_the_form_and_quit_waits_for_shutdown() {
    use crate::{Event, LockReason};
    let core = Core::new();
    let CloseReply::Allow(reply) = core.request_close("welcome".into(), CloseScope::Window) else {
        panic!("welcome close")
    };
    assert_eq!(reply.events, [Event::Locked(LockReason::Manual)]);
    assert!(matches!(reply.effects.last(), Some(Effect::HideWindow)));
    let context = main_window();
    let menu = core.menu_snapshot(context.clone());
    let quit = menu.items.iter().find(|i| i.id == "quit").unwrap();
    assert!(matches!(
        core.menu_execute(&quit.reference, &context)
            .reply
            .effects
            .as_slice(),
        [Effect::RequestApplicationTermination]
    ));
    let CloseReply::Allow(allow) = core.request_close("quit".into(), CloseScope::Process) else {
        panic!("quit approval")
    };
    assert!(allow.effects.is_empty());
    assert!(matches!(
        core.shutdown().effects.last(),
        Some(Effect::SetStatusItem { item: None })
    ));
}

#[test]
fn modal_text_commands_bind_to_the_control_and_require_its_capabilities() {
    let core = Core::new();
    let mut context = Context {
        modal: true,
        focus: Some("first".into()),
        text_actions: vec!["undo".into(), "paste".into()],
        ..main_window()
    };
    let menu = core.menu_snapshot(context.clone());
    let item = |id| menu.items.iter().find(|i| i.id == id).unwrap();
    for id in [
        "openVault",
        "quit",
        "closeWindow",
        "generator",
        "copy",
        "redo",
    ] {
        assert!(!item(id).enabled, "{id}");
    }
    let undo = &item("undo").reference;
    let paste = &item("paste").reference;
    assert_eq!(core.menu_execute(undo, &context).action, Some("textUndo"));
    context.focus = Some("second".into());
    assert_eq!(core.menu_execute(paste, &context).action, None);
    context.focus = Some("first".into());
    assert_eq!(core.menu_execute(paste, &context).action, None);
}

#[test]
fn auxiliary_windows_keep_the_main_status_menu_and_background_generator_activates() {
    let core = Core::new();
    let background = Context {
        window: "background".into(),
        ..Default::default()
    };
    let resident = core.menu_snapshot(background.clone());
    let generator = resident.items.iter().find(|i| i.id == "generator").unwrap();
    for window in ["settings", "generator"] {
        let auxiliary = core.menu_snapshot(Context {
            window: window.into(),
            ..Default::default()
        });
        assert!(auxiliary.reply.effects.is_empty());
    }
    let result = core.menu_execute(&generator.reference, &background);
    assert!(matches!(
        result.reply.effects.as_slice(),
        [Effect::ActivateWindow]
    ));
    assert_eq!(result.action, Some("generator"));
}

#[test]
fn busy_settings_window_suppresses_window_and_resident_actions() {
    let core = crate::session::tests::unlocked(0);
    let menu = core.menu_snapshot(Context {
        window: "settings".into(),
        busy: true,
        focus: Some("name".into()),
        text_actions: vec!["copy".into()],
        ..Default::default()
    });
    let enabled: Vec<_> = menu
        .items
        .iter()
        .filter(|item| item.enabled)
        .map(|item| item.id)
        .collect();
    assert_eq!(enabled, ["openMain", "copy"]);
}

#[test]
fn unsubmitted_editor_input_requires_discard_even_when_the_rust_draft_is_clean() {
    use crate::close::Decision;
    let core = crate::session::tests::unlocked(0);
    let session = core.workspace_start(1).unwrap().session;
    core.begin_draft(
        &session,
        draft::Target::New {
            template: draft::Template::Login,
            group: None,
        },
    )
    .unwrap();
    for composing in [true, false] {
        let context = Context {
            unsubmitted: true,
            busy: composing,
            session: Some(session.clone()),
            ..main_window()
        };
        let menu = core.menu_snapshot(context);
        for id in ["closeWindow", "quit"] {
            assert_eq!(
                menu.items.iter().find(|i| i.id == id).unwrap().enabled,
                !composing
            );
        }
    }
    for (id, decision) in [
        ("continue", Decision::Continue),
        ("save", Decision::Save),
        ("discard", Decision::Discard),
    ] {
        assert!(matches!(
            core.request_close_with_input(id.into(), CloseScope::Window, true),
            CloseReply::Confirm { can_save: false }
        ));
        let result = core.choose_close(id, decision);
        if decision == Decision::Discard {
            assert!(matches!(result, CloseReply::Allow(_)));
        } else {
            assert!(matches!(result, CloseReply::Cancel));
            assert!(core.resume_draft(&session).unwrap().is_some());
        }
    }
}

#[test]
fn menu_snapshot_exposes_semantic_status_title_and_actions_without_hardcoded_chinese() {
    let core = Core::new();
    let background = Context {
        window: "background".into(),
        ..Default::default()
    };
    let no_vault = core.menu_snapshot(background);
    let status = no_vault
        .status
        .as_ref()
        .expect("background emits semantic status");
    assert_eq!(status.title_kind, StatusTitleKind::NoVault);
    assert_eq!(status.vault_name, None);
    let action_kinds: Vec<_> = status.actions.iter().map(|a| a.action).collect();
    assert_eq!(
        action_kinds,
        [
            MenuItemAction::OpenMain,
            MenuItemAction::Generator,
            MenuItemAction::AppSettings,
            MenuItemAction::Quit,
        ]
    );
    assert!(
        status
            .actions
            .iter()
            .all(|action| action.action != MenuItemAction::Lock)
    );
    assert!(status.actions[1].enabled);

    let [Effect::SetStatusItem { item: Some(item) }] = no_vault.reply.effects.as_slice() else {
        panic!("expected status item effect");
    };
    assert!(
        !item
            .header
            .chars()
            .any(|c| ('\u{4e00}'..='\u{9fff}').contains(&c))
    );
    for action in &item.actions {
        assert!(
            !action
                .title
                .chars()
                .any(|c| ('\u{4e00}'..='\u{9fff}').contains(&c)),
            "status action {} must not contain hardcoded Chinese",
            action.id
        );
    }

    let unlocked = crate::session::tests::unlocked(0);
    let unlocked_snapshot = unlocked.menu_snapshot(main_window());
    let unlocked_status = unlocked_snapshot.status.as_ref().unwrap();
    assert_eq!(unlocked_status.title_kind, StatusTitleKind::Unlocked);
    assert!(unlocked_status.vault_name.is_some());
    assert!(unlocked_status.actions[2].enabled);
    let exec = unlocked.menu_execute(
        &unlocked_snapshot
            .items
            .iter()
            .find(|i| i.action == MenuItemAction::Lock)
            .unwrap()
            .reference,
        &main_window(),
    );
    assert_eq!(exec.command, Some(MenuItemAction::Lock));
}

#[test]
fn import_and_export_vault_menu_permissions_match_session_and_writability() {
    let core = Core::new();
    let welcome = core.menu_snapshot(main_window());
    assert!(
        !welcome
            .items
            .iter()
            .find(|i| i.id == "importVault")
            .unwrap()
            .enabled
    );
    assert!(
        !welcome
            .items
            .iter()
            .find(|i| i.id == "exportVault")
            .unwrap()
            .enabled
    );

    let unlocked = crate::session::tests::unlocked(0);
    let session = unlocked.workspace_start(1).unwrap().session;
    let ctx = Context {
        session: Some(session.clone()),
        ..main_window()
    };
    let writable = unlocked.menu_snapshot(ctx.clone());
    assert!(
        writable
            .items
            .iter()
            .find(|i| i.id == "importVault")
            .unwrap()
            .enabled
    );
    assert!(
        writable
            .items
            .iter()
            .find(|i| i.id == "exportVault")
            .unwrap()
            .enabled
    );

    // Settings window disables workspace import/export.
    let settings = unlocked.menu_snapshot(Context {
        window: "settings".into(),
        session: Some(session.clone()),
        ..Default::default()
    });
    assert!(
        !settings
            .items
            .iter()
            .find(|i| i.id == "importVault")
            .unwrap()
            .enabled
    );
    assert!(
        !settings
            .items
            .iter()
            .find(|i| i.id == "exportVault")
            .unwrap()
            .enabled
    );

    // Draft open disables importVault, leaves exportVault enabled.
    let draft_view = unlocked
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let with_draft = unlocked.menu_snapshot(ctx.clone());
    assert!(
        !with_draft
            .items
            .iter()
            .find(|i| i.id == "importVault")
            .unwrap()
            .enabled
    );
    assert!(
        with_draft
            .items
            .iter()
            .find(|i| i.id == "exportVault")
            .unwrap()
            .enabled
    );
    unlocked
        .discard_draft(&session, &draft_view.revision)
        .unwrap();

    // Read-only vault disables importVault, keeps exportVault enabled.
    unlocked.with(|s| {
        s.access.target.as_mut().unwrap().read_only = true;
    });
    let readonly = unlocked.menu_snapshot(ctx);
    assert!(
        !readonly
            .items
            .iter()
            .find(|i| i.id == "importVault")
            .unwrap()
            .enabled
    );
    assert!(
        readonly
            .items
            .iter()
            .find(|i| i.id == "exportVault")
            .unwrap()
            .enabled
    );
}
