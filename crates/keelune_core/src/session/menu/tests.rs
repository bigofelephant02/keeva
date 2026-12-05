use super::*;
use crate::{CloseScope, close::CloseReply};

fn main_window() -> Context {
    Context {
        window: "main".into(),
        ..Default::default()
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
    assert_eq!(enabled, ["copy"]);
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
