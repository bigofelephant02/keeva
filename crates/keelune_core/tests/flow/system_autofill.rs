use super::support::{Fixture, PASSWORD, SENTINEL};
use keelune_core::{
    Clock, Core, CoreConfig, OWN_ANDROID_PACKAGE, SystemAssistNode, SystemFieldHint,
    SystemFillConfirmedRelease, SystemFillFieldSet, SystemFillMatchLevel, SystemFillQuery,
    SystemFillQueryResult, SystemFillReleaseError, SystemFillTarget, Zeroizing,
    classify_assist_form, draft,
};

#[test]
fn system_autofill_enforces_lock_draft_isolation_save_generation_and_release() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");

    let query = SystemFillQuery {
        target: SystemFillTarget {
            app_id: Some("com.android.chrome".into()),
            web_domain: Some("mail.example".into()),
            web_scheme: Some("https".into()),
            web_origin_verified_by_os: false,
        },
        field_set: SystemFillFieldSet::UsernamePassword,
        search: None,
        require_username_and_password: false,
    };

    // Locked vault returns Locked { has_target_vault: true }.
    assert_eq!(
        f.core.system_autofill_query(&query, 1000),
        SystemFillQueryResult::Locked {
            has_target_vault: true
        }
    );

    f.unlock(&id, PASSWORD);

    // Commit a new login entry with URL = https://mail.example.
    let session = f.core.workspace_start(3).unwrap().session;
    let d_new = f
        .core
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            1,
            draft::Change::SetValue {
                field: "Title".into(),
                value: Zeroizing::new("Flow Mail".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            2,
            draft::Change::SetValue {
                field: "UserName".into(),
                value: Zeroizing::new("flow@mail.example".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            3,
            draft::Change::SetValue {
                field: "Password".into(),
                value: Zeroizing::new(SENTINEL.into()),
                edit_group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            4,
            draft::Change::SetValue {
                field: "URL".into(),
                value: Zeroizing::new("https://mail.example".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let save_new = f
        .core
        .request_draft_save(&session, &d_new.revision)
        .unwrap();
    f.run(save_new);

    // Query committed snapshot and hold one token across a subsequent save.
    let SystemFillQueryResult::Candidates {
        show_app_search,
        items,
        ..
    } = f.core.system_autofill_query(&query, 1500)
    else {
        panic!("expected candidates");
    };
    assert!(show_app_search);
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].primary_display.as_deref(), Some("Flow Mail"));
    assert_eq!(
        items[0].secondary_display.as_deref(),
        Some("flow@mail.example")
    );
    let token_before_save = items[0].entry_token.clone();

    // Uncommitted draft changes must NOT be visible to system autofill.
    let entry_id = super::support::entries(&f.core, &session, &keelune_core::workspace::Scope::All)
        .unwrap()
        .into_iter()
        .find(|e| e.title.as_deref() == Some("Flow Mail"))
        .unwrap()
        .id;
    let d_pw = f
        .core
        .begin_draft(&session, draft::Target::Existing(entry_id))
        .unwrap();
    let d_pw = f
        .core
        .update_draft(
            &session,
            &d_pw.revision,
            1,
            draft::Change::SetValue {
                field: "Password".into(),
                value: Zeroizing::new("uncommitted-draft-secret".into()),
                edit_group: None,
            },
        )
        .unwrap();

    let SystemFillQueryResult::Candidates { items, .. } =
        f.core.system_autofill_query(&query, 2000)
    else {
        panic!("expected candidates");
    };
    assert_eq!(items.len(), 1);
    assert!(items[0].match_level == SystemFillMatchLevel::Host);
    let Ok(SystemFillConfirmedRelease::Released(released)) = f
        .core
        .system_autofill_release_with_confirmation(&items[0].entry_token, None, 2100)
    else {
        panic!("committed credential must release");
    };
    assert!(released.password.as_deref().map(String::as_str) == Some(SENTINEL));

    // Committing a save increments snapshot generation and invalidates old tokens.
    let save_pw = f.core.request_draft_save(&session, &d_pw.revision).unwrap();
    f.run(save_pw);
    assert!(matches!(
        f.core
            .system_autofill_release_with_confirmation(&token_before_save, None, 2200),
        Err(SystemFillReleaseError::Expired)
    ));

    // Locking revokes any outstanding system autofill tokens.
    let SystemFillQueryResult::Candidates { items, .. } =
        f.core.system_autofill_query(&query, 3000)
    else {
        panic!("expected candidates");
    };
    let stale_token = items[0].entry_token.clone();
    f.run(f.core.lock());
    assert!(matches!(
        f.core
            .system_autofill_release_with_confirmation(&stale_token, None, 3100),
        Err(SystemFillReleaseError::Locked)
    ));

    // Unlocking again increments epoch, so old token still cannot be used.
    f.unlock(&id, PASSWORD);
    assert!(matches!(
        f.core
            .system_autofill_release_with_confirmation(&stale_token, None, 3200),
        Err(SystemFillReleaseError::InvalidToken)
    ));
}

#[test]
fn system_autofill_requires_opaque_confirmation_and_clock_expiry() {
    use std::sync::{
        Arc,
        atomic::{AtomicU64, Ordering},
    };

    struct FakeClock(AtomicU64);
    impl keelune_core::Clock for FakeClock {
        fn wall_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
        fn monotonic_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
    }

    let clock = Arc::new(FakeClock(AtomicU64::new(59_000)));
    let mut f = Fixture::new();
    f.core = Core::with_config_and_clock(CoreConfig::default(), clock.clone());
    f.run(f.core.start(f.dir.path().into()));
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);

    let session = f.core.workspace_start(1).unwrap().session;
    let d_new = f
        .core
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            1,
            draft::Change::SetValue {
                field: "Title".into(),
                value: Zeroizing::new("Manual Match".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            2,
            draft::Change::SetValue {
                field: "UserName".into(),
                value: Zeroizing::new("manual@example.invalid".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            3,
            draft::Change::SetValue {
                field: "Password".into(),
                value: Zeroizing::new(SENTINEL.into()),
                edit_group: None,
            },
        )
        .unwrap();
    let d_new = f
        .core
        .update_draft(
            &session,
            &d_new.revision,
            4,
            draft::Change::SetValue {
                field: "URL".into(),
                value: Zeroizing::new("https://other.invalid".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let save_new = f
        .core
        .request_draft_save(&session, &d_new.revision)
        .unwrap();
    f.run(save_new);

    let manual_query = SystemFillQuery {
        target: SystemFillTarget {
            app_id: Some("com.example.bank".into()),
            web_domain: None,
            web_scheme: None,
            web_origin_verified_by_os: false,
        },
        field_set: SystemFillFieldSet::UsernamePassword,
        search: Some("Manual".into()),
        require_username_and_password: false,
    };
    let SystemFillQueryResult::Candidates {
        show_app_search,
        items,
        ..
    } = f.core.system_autofill_query(&manual_query, clock.wall_ms())
    else {
        panic!("expected manual candidate");
    };
    assert!(show_app_search);
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].primary_display.as_deref(), Some("Manual Match"));
    assert_eq!(
        items[0].secondary_display.as_deref(),
        Some("manual@example.invalid")
    );
    assert!(items[0].requires_confirmation);
    let entry_token = items[0].entry_token.clone();

    assert!(matches!(
        f.core
            .system_autofill_release_with_confirmation(&entry_token, None, clock.wall_ms()),
        Ok(SystemFillConfirmedRelease::NeedsConfirmation { .. })
    ));
    assert!(matches!(
        f.core.system_autofill_release_with_confirmation(
            &entry_token,
            Some("true"),
            clock.wall_ms()
        ),
        Err(SystemFillReleaseError::InvalidToken)
    ));

    let SystemFillQueryResult::Candidates { items, .. } =
        f.core.system_autofill_query(&manual_query, clock.wall_ms())
    else {
        panic!("expected manual candidate on re-query");
    };
    let entry_token = items[0].entry_token.clone();
    let confirm_token = f
        .core
        .system_autofill_confirm_candidate(&entry_token, clock.wall_ms())
        .unwrap();
    assert!(!confirm_token.is_empty());
    let Ok(SystemFillConfirmedRelease::Released(released)) =
        f.core.system_autofill_release_with_confirmation(
            &entry_token,
            Some(&confirm_token),
            clock.wall_ms(),
        )
    else {
        panic!("opaque confirmation token must release credential");
    };
    assert!(released.password.as_deref().map(String::as_str) == Some(SENTINEL));
    assert!(matches!(
        f.core.system_autofill_release_with_confirmation(
            &entry_token,
            Some(&confirm_token),
            clock.wall_ms(),
        ),
        Err(SystemFillReleaseError::InvalidToken)
    ));

    // Clock rollback/expiry via Core::clock revokes confirmed offers cleanly.
    let SystemFillQueryResult::Candidates { items, .. } =
        f.core.system_autofill_query(&manual_query, clock.wall_ms())
    else {
        panic!("expected candidate");
    };
    let exp_entry = items[0].entry_token.clone();
    let exp_confirm = f
        .core
        .system_autofill_confirm_candidate(&exp_entry, clock.wall_ms())
        .unwrap();
    clock.0.fetch_add(60_000, Ordering::SeqCst);
    assert!(matches!(
        f.core
            .system_autofill_release_with_confirmation(&exp_entry, Some(&exp_confirm), 59_000),
        Err(SystemFillReleaseError::Expired)
    ));
}

// 补测试，未先失败
#[test]
fn system_autofill_classifies_assist_form_with_field_hints_and_display_fallbacks() {
    use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut user_only = root.add_entry();
        user_only.set_unprotected(fields::USERNAME, "user-only@example.invalid");
        user_only.set_protected(fields::PASSWORD, SENTINEL);
        user_only.set_unprotected(fields::URL, "androidapp://com.example.useronly");

        let mut title_only = root.add_entry();
        title_only.set_unprotected(fields::TITLE, "Title Only");
        title_only.set_protected(fields::PASSWORD, SENTINEL);
        title_only.set_unprotected(fields::URL, "androidapp://com.example.titleonly");
    }
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();

    let mut f = Fixture::new();
    f.platform
        .add_file("/syn/system_display.kdbx", &bytes, true);
    let id = f.open("/syn/system_display.kdbx");
    f.unlock(&id, PASSWORD);

    let nodes = vec![
        SystemAssistNode {
            field_hint: SystemFieldHint {
                focusable_input: true,
                is_email: true,
                autofill_hints: vec!["username".into()],
                ..Default::default()
            },
            web_domain: Some("ignored.example".into()),
            web_scheme: Some("https".into()),
            is_focused: true,
            ..Default::default()
        },
        SystemAssistNode {
            field_hint: SystemFieldHint {
                focusable_input: true,
                is_password: true,
                html_input_type: Some("password".into()),
                ..Default::default()
            },
            ..Default::default()
        },
        SystemAssistNode {
            field_hint: SystemFieldHint {
                focusable_input: true,
                is_multiline: true,
                is_password: true,
                ..Default::default()
            },
            ..Default::default()
        },
    ];
    assert!(classify_assist_form(OWN_ANDROID_PACKAGE, &nodes).is_none());

    let parsed = classify_assist_form("com.example.useronly", &nodes)
        .expect("valid assist form must classify via SystemFieldHint");
    assert_eq!(parsed.field_set, SystemFillFieldSet::UsernamePassword);
    assert_eq!(parsed.username_node, Some(0));
    assert_eq!(parsed.password_node, Some(1));

    let user_only_query = SystemFillQuery {
        target: SystemFillTarget {
            app_id: Some(parsed.app_id),
            web_domain: parsed.web_domain,
            web_scheme: parsed.web_scheme,
            web_origin_verified_by_os: false,
        },
        field_set: parsed.field_set,
        search: None,
        require_username_and_password: false,
    };
    let SystemFillQueryResult::Candidates {
        show_app_search,
        items,
        ..
    } = f.core.system_autofill_query(&user_only_query, 10_000)
    else {
        panic!("expected user-only candidates");
    };
    assert!(show_app_search);
    assert_eq!(items.len(), 1);
    assert_eq!(
        items[0].primary_display.as_deref(),
        Some("user-only@example.invalid")
    );
    assert_eq!(items[0].secondary_display, None);

    let title_only_query = SystemFillQuery {
        target: SystemFillTarget {
            app_id: Some("com.example.titleonly".into()),
            ..Default::default()
        },
        field_set: SystemFillFieldSet::UsernamePassword,
        search: None,
        require_username_and_password: false,
    };
    let SystemFillQueryResult::Candidates {
        show_app_search,
        items,
        ..
    } = f.core.system_autofill_query(&title_only_query, 10_100)
    else {
        panic!("expected title-only candidates");
    };
    assert!(show_app_search);
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].primary_display.as_deref(), Some("Title Only"));
    assert_eq!(items[0].secondary_display, None);

    let empty_target_query = SystemFillQuery {
        target: SystemFillTarget::default(),
        field_set: SystemFillFieldSet::UsernamePassword,
        search: None,
        require_username_and_password: false,
    };
    assert!(matches!(
        f.core.system_autofill_query(&empty_target_query, 10_200),
        SystemFillQueryResult::Candidates {
            show_app_search: false,
            items,
            ..
        } if items.is_empty()
    ));
}
