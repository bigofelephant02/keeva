use super::support::{Fixture, PASSWORD};
use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
use keeva_core::workspace::{Order, Page, Query, Scope};
use keeva_core::{
    ClipboardCopyInfo, ClipboardField, ClipboardSource, ClipboardTimeout, Core, Effect, Event,
    OpenError, Outcome, Zeroizing, draft, save, structure,
};

fn read(core: &Core, session: &str, scope: &Scope, text: &str) -> Page {
    core.workspace_browse(
        session,
        Query {
            scope,
            text,
            order: Order::Title,
            descending: false,
            selected: None,
        },
    )
    .unwrap()
}

fn save(db: &Database) -> Vec<u8> {
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    bytes
}

fn model() -> Database {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut parent = db.root().id();
    for n in 1..=4 {
        let mut group = db.group_mut(parent).unwrap();
        let mut child = group.add_group();
        child.name = format!("level{n}");
        parent = child.id();
    }
    {
        let mut g = db.group_mut(parent).unwrap();
        let mut e = g.add_entry();
        e.set_unprotected(fields::TITLE, "中文账号");
        e.set_protected(fields::USERNAME, "hidden-username");
        e.set_protected(fields::NOTES, "hidden-notes");
        e.set_unprotected(fields::PASSWORD, "synthetic-password");
        e.set_unprotected("otp", "synthetic-seed");
        e.set_unprotected("otp-support-contact", "ordinary custom value");
        e.set_unprotected(fields::URL, "https://sample.invalid");
        e.tags.push("private-tag".into());
    }
    {
        let mut root = db.root_mut();
        let mut g = root.add_group();
        g.name = "sibling".into();
        let mut duplicate = g.add_group();
        duplicate.name = "level4".into();
        let mut e = duplicate.add_entry();
        e.set_unprotected(fields::TITLE, "Sibling");
        e.set_unprotected("Keeva.Type", "secureNote");
        e.set_unprotected(fields::NOTES, "synthetic note");
        e.tags.push("private-tag".into());
    }
    let bin = {
        let mut root = db.root_mut();
        let mut g = root.add_group();
        let mut entry = g.add_entry();
        entry.set_unprotected(fields::TITLE, "discarded");
        entry.tags.push("discarded-tag".into());
        g.id()
    };
    db.meta.recyclebin_uuid = Some(bin.uuid());
    db
}

fn open(f: &mut Fixture, db: &Database, path: &str) -> keeva_core::workspace::Start {
    f.platform.rewrite(path, &save(db));
    let id = f.open(path);
    f.unlock(&id, PASSWORD);
    f.core.workspace_start(3).unwrap()
}

#[test]
fn browse_exposes_only_known_unprotected_templates() {
    use keeva_core::draft::Template;
    let cases = [
        (Some("login"), false, Some(Template::Login)),
        (Some("bankCard"), false, Some(Template::BankCard)),
        (Some("secureNote"), false, Some(Template::SecureNote)),
        (Some("server"), false, Some(Template::Server)),
        (Some("identity"), false, Some(Template::Identity)),
        (None, false, None),
        (Some("external"), false, None),
        (Some("secureNote"), true, None),
    ];
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    for (index, (key, protected, _)) in cases.iter().enumerate() {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, index.to_string());
        if let Some(value) = key {
            if *protected {
                entry.set_protected("Keeva.Type", *value);
            } else {
                entry.set_unprotected("Keeva.Type", *value);
            }
        }
    }
    let start = open(&mut f, &db, "/syn/templates.kdbx");
    let rows = read(&f.core, &start.session, &Scope::All, "").entries;
    assert_eq!(rows.len(), cases.len());
    for (row, (_, _, expected)) in rows.iter().zip(cases) {
        assert_eq!(row.template, expected);
        assert_eq!(row.safe_note, expected == Some(Template::SecureNote));
    }
}

#[test]
fn navigate_and_search_the_actual_tree_with_mutually_exclusive_scopes() {
    let mut f = Fixture::new();
    let start = open(&mut f, &model(), "/syn/a.kdbx");
    let session = &start.session;
    assert_eq!(start.tags, ["private-tag"]);
    assert_eq!(read(&f.core, session, &Scope::All, "").total, 2);
    let first = start
        .groups
        .children
        .iter()
        .find(|g| g.name == "level1")
        .unwrap();
    let third = &first.children[0].children[0];
    assert!(third.children.is_empty());
    let fourth = &read(&f.core, session, &Scope::Group(third.id.clone()), "").groups[0];
    let deep_scope = Scope::Group(fourth.id.clone());
    let p = read(&f.core, session, &deep_scope, "");
    assert_eq!(p.parent_scope, Some(Scope::Group(third.id.clone())));
    assert_eq!(p.scope_name.as_deref(), Some("level4"));
    assert_eq!(p.entries[0].title_section, "Z");
    assert!(p.entries[0].username.is_none());
    for q in [
        "hidden-username",
        "synthetic-password",
        "hidden-notes",
        "synthetic-seed",
        "level4",
        "discarded",
    ] {
        assert_eq!(read(&f.core, session, &Scope::All, q).total, 0);
    }
    assert_eq!(
        read(
            &f.core,
            session,
            &Scope::Group(first.id.clone()),
            "sample.invalid"
        )
        .total,
        1
    );
    assert_eq!(
        read(&f.core, session, &Scope::Group(first.id.clone()), "Sibling").total,
        0
    );
    let tagged = read(
        &f.core,
        session,
        &Scope::Tag("private-tag".into()),
        "Sibling",
    );
    assert_eq!(tagged.total, 1);
    assert!(tagged.entries[0].safe_note);
    assert_eq!(read(&f.core, session, &Scope::Recycle, "").total, 1);
    assert_eq!(
        read(&f.core, session, &Scope::Recycle, "discarded").total,
        0
    );
}

#[test]
fn navigation_counts_active_entries_and_favorites_across_scopes() {
    let mut f = Fixture::new();
    let mut db = model();
    let path = "/syn/counts.kdbx";
    let start = open(&mut f, &db, path);
    assert_eq!((start.total_entries, start.favorite_entries), (2, 0));

    let entry = read(&f.core, &start.session, &Scope::All, "sample.invalid")
        .entries
        .remove(0);
    f.core
        .workspace_favorite(&start.session, &entry.id, true)
        .unwrap();
    for (scope, search, matching) in [
        (Scope::Favorites, "", 1),
        (Scope::All, "no matching entry", 0),
        (Scope::Group(entry.group_id), "", 1),
        (Scope::Recycle, "", 1),
    ] {
        let page = read(&f.core, &start.session, &scope, search);
        assert_eq!(page.total, matching);
        assert_eq!((page.total_entries, page.favorite_entries), (2, 1));
    }

    let raw_id = entry.id.rsplit('/').next().unwrap().parse().unwrap();
    let entry_id = keepass::db::EntryId::from_uuid(raw_id);
    let recycle = keepass::db::GroupId::from_uuid(db.meta.recyclebin_uuid.unwrap());
    db.entry_mut(entry_id).unwrap().move_to(recycle).unwrap();
    f.run(f.core.lock());
    let reopened = open(&mut f, &db, path);
    assert_eq!((reopened.total_entries, reopened.favorite_entries), (1, 0));
    let page = read(&f.core, &reopened.session, &Scope::Recycle, "");
    assert_eq!(page.total, 2);
    assert_eq!((page.total_entries, page.favorite_entries), (1, 0));
}

#[test]
fn metadata_survives_restart_and_file_changes_without_storing_text_or_crossing_files() {
    let mut f = Fixture::new();
    let mut db = model();
    f.platform.set_writable("/syn/a.kdbx", false);
    let a = open(&mut f, &db, "/syn/a.kdbx");
    assert!(f.core.access_view().target.unwrap().read_only);
    let original = f.platform.file_bytes("/syn/a.kdbx").unwrap().to_vec();
    let ref_a = read(&f.core, &a.session, &Scope::All, "sample.invalid")
        .entries
        .remove(0)
        .id;
    f.core.workspace_favorite(&a.session, &ref_a, true).unwrap();
    assert!(f.platform.file_bytes("/syn/a.kdbx").as_deref() == Some(original.as_slice()));
    let tag = Scope::Tag("private-tag".into());
    f.core.workspace_remember(&a.session, tag.clone()).unwrap();
    let prefs = std::fs::read_to_string(f.dir.path().join("workspace.json")).unwrap();
    for forbidden in [
        "private-tag",
        "sample.invalid",
        "hidden-username",
        "中文账号",
    ] {
        assert!(!prefs.contains(forbidden));
    }
    f.run(f.core.lock());
    let b = open(&mut f, &db, "/syn/copy.kdbx");
    assert_eq!(b.scope, Scope::All);
    assert_eq!(read(&f.core, &b.session, &Scope::Favorites, "").total, 0);
    assert_eq!(
        f.core.workspace_entry(&b.session, &ref_a).err(),
        Some(OpenError::StaleSession)
    );
    assert_eq!(
        f.core.workspace_entry(&a.session, &ref_a).err(),
        Some(OpenError::StaleSession)
    );
    db.root_mut()
        .add_entry()
        .set_unprotected(fields::TITLE, "external edit");
    f.restart();
    let reopened = open(&mut f, &db, "/syn/a.kdbx");
    assert_eq!(reopened.scope, Scope::All);
    assert_eq!(
        read(&f.core, &reopened.session, &Scope::Favorites, "").total,
        1
    );
}

#[test]
fn protect_fields_and_bind_clipboard_handoff_to_the_unlocked_session() {
    let mut f = Fixture::new();
    let start = open(&mut f, &model(), "/syn/a.kdbx");
    let s = &start.session;
    let id = read(&f.core, s, &Scope::All, "sample.invalid")
        .entries
        .remove(0)
        .id;
    let detail = f.core.workspace_entry(s, &id).unwrap();
    assert_eq!(detail.id, id);
    assert!(detail.notes.is_none());
    assert!(detail.fields.iter().all(|f| f.key != "otp"));
    for key in [fields::PASSWORD, fields::USERNAME, fields::NOTES] {
        let f = detail.fields.iter().find(|f| f.key == key).unwrap();
        assert!(f.value.is_none() && f.protected);
    }
    assert!(
        detail
            .fields
            .iter()
            .any(|f| f.key == "otp-support-contact" && f.value.is_some())
    );
    assert!(f.core.workspace_reveal(s, &id, "otp", 500).is_err());
    assert!(f.core.workspace_copy(s, &id, "otp").is_err());
    let (value, deadline) = f
        .core
        .workspace_reveal(s, &id, fields::PASSWORD, 500)
        .unwrap();
    assert!(value.as_str() == "synthetic-password");
    assert_eq!(deadline, 30_500);
    let copy = || match f
        .core
        .workspace_copy(s, &id, fields::PASSWORD)
        .unwrap()
        .effects
        .last()
    {
        Some(Effect::ClipboardWrite { token, .. }) => *token,
        _ => panic!("clipboard write request missing"),
    };
    let old = copy();
    assert!(f.core.claim_effect(old));
    let current = copy();
    assert!(!f.core.claim_effect(old));
    assert!(f.core.claim_effect(current));
    assert!(!f.core.claim_effect(current));
    let report = |token, owner: Option<&str>| {
        f.core.report(
            Outcome::ClipboardWritten {
                token,
                clipboard_token: owner.map(str::to_owned),
            },
            500,
        )
    };
    let stale = report(old, Some("old"));
    assert!(stale.events.is_empty());
    assert!(stale.effects.contains(&Effect::ClipboardClearIfToken {
        token: old,
        clipboard_token: "old".into()
    }));
    assert_eq!(
        report(current, Some("one")).events,
        vec![Event::ClipboardCopied(ClipboardCopyInfo {
            source: ClipboardSource::Entry,
            field: ClipboardField::Password,
            clear_after_ms: 30_000,
        })]
    );
    assert!(report(current, Some("one")).events.is_empty());
    let failed = copy();
    assert!(f.core.claim_effect(failed));
    assert_eq!(
        report(failed, None).events,
        vec![Event::ClipboardCopyFailed]
    );
    assert!(report(failed, None).events.is_empty());
    let canceled = copy();
    f.run(f.core.lock());
    assert!(!f.core.claim_effect(canceled));
    assert_eq!(
        f.core.workspace_reveal(s, &id, fields::PASSWORD, 700).err(),
        Some(OpenError::StaleSession)
    );
}

#[test]
fn clipboard_feedback_uses_field_identity_and_the_policy_at_write_confirmation() {
    let mut f = Fixture::new();
    let start = open(&mut f, &model(), "/syn/feedback.kdbx");
    let session = &start.session;
    let id = read(&f.core, session, &Scope::All, "sample.invalid")
        .entries
        .remove(0)
        .id;
    for (key, field, timeout, duration) in [
        (
            fields::USERNAME,
            ClipboardField::Username,
            ClipboardTimeout::FifteenSeconds,
            15_000,
        ),
        (
            fields::URL,
            ClipboardField::Url,
            ClipboardTimeout::OneMinute,
            60_000,
        ),
        (
            fields::NOTES,
            ClipboardField::Notes,
            ClipboardTimeout::ThirtySeconds,
            30_000,
        ),
        (
            "otp-support-contact",
            ClipboardField::Custom("otp-support-contact".into()),
            ClipboardTimeout::OneMinute,
            60_000,
        ),
    ] {
        let write = f.core.workspace_copy(session, &id, key).unwrap();
        assert!(write.events.is_empty());
        assert!(f.core.set_clipboard_timeout(timeout));
        let (events, wake) = super::support::drive(&f.core, &mut f.platform, write, 500);
        assert_eq!(
            events,
            vec![Event::ClipboardCopied(ClipboardCopyInfo {
                source: ClipboardSource::Entry,
                field,
                clear_after_ms: duration,
            })]
        );
        assert_eq!(wake, Some(500 + duration));
    }
}

#[test]
fn browse_returns_all_matching_entries_in_order_and_keeps_selection() {
    let mut f = Fixture::new();
    let mut db = model();
    for n in (0..104).rev() {
        db.root_mut()
            .add_entry()
            .set_unprotected(fields::TITLE, format!("entry-{n:03}"));
    }
    let start = open(&mut f, &db, "/syn/a.kdbx");
    let get = |descending, selected| {
        f.core
            .workspace_browse(
                &start.session,
                Query {
                    scope: &Scope::All,
                    text: "entry-",
                    order: Order::Title,
                    descending,
                    selected,
                },
            )
            .unwrap()
    };
    let ascending = get(false, None);
    assert_eq!(ascending.total, 104);
    assert_eq!(ascending.entries.len(), 104);
    assert_eq!(
        (ascending.total_entries, ascending.favorite_entries),
        (106, 0)
    );
    assert!(!ascending.selected_matches);
    let titles: Vec<_> = ascending
        .entries
        .iter()
        .map(|entry| entry.title.as_deref().unwrap())
        .collect();
    assert!(titles.windows(2).all(|pair| pair[0] < pair[1]));
    assert!(titles[0] == "entry-000" && titles[103] == "entry-103");

    let selected = &ascending.entries[103].id;
    assert!(get(false, Some(selected)).selected_matches);
    let descending = get(true, Some(selected));
    assert_eq!(descending.entries.len(), 104);
    assert!(descending.selected_matches);
    assert!(descending.entries[0].id == *selected);
    let reverse_ids: Vec<_> = descending.entries.iter().map(|entry| &entry.id).collect();
    let expected_ids: Vec<_> = ascending
        .entries
        .iter()
        .rev()
        .map(|entry| &entry.id)
        .collect();
    assert!(reverse_ids == expected_ids);
    assert!(!get(false, Some("expired/selection")).selected_matches);
    let outside_query = read(&f.core, &start.session, &Scope::All, "Sibling")
        .entries
        .remove(0)
        .id;
    assert!(!get(false, Some(&outside_query)).selected_matches);
}

#[test]
fn read_icons_only_for_the_requested_entry_and_limit_image_dimensions() {
    let mut db = model();
    let png: &[u8] = &[
        137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 4,
        0, 0, 0, 181, 28, 12, 2, 0, 0, 0, 11, 73, 68, 65, 84, 120, 218, 99, 252, 255, 31, 0, 3, 3,
        2, 0, 239, 191, 107, 217, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
    ];
    let mut large = png.to_vec();
    large[16..20].copy_from_slice(&2048_u32.to_be_bytes());
    let too_many = vec![0; 256 * 1024 + 1];
    {
        let mut root = db.root_mut();
        for (title, image) in [
            ("small", png),
            ("high-res", large.as_slice()),
            ("too-many", too_many.as_slice()),
            ("foreign", b"not a png".as_slice()),
        ] {
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, title);
            e.set_icon_custom_new(image.to_vec());
        }
        let mut e = root.add_entry();
        e.set_unprotected(fields::TITLE, "builtin");
        e.set_icon_builtin(22);
    }
    let mut f = Fixture::new();
    let s = open(&mut f, &db, "/syn/a.kdbx").session;
    let one = |name| read(&f.core, &s, &Scope::All, name).entries.remove(0);
    let small = one("small");
    assert!(small.icon_id.is_none() && small.custom_icon_id.is_some());
    assert_eq!(
        f.core.workspace_icon(&s, &small.id).unwrap().as_deref(),
        Some(png)
    );
    let builtin = one("builtin");
    assert_eq!(builtin.icon_id, Some(22));
    for name in ["builtin", "high-res", "too-many", "foreign"] {
        assert!(f.core.workspace_icon(&s, &one(name).id).unwrap().is_none());
    }
    f.run(f.core.lock());
    assert_eq!(
        f.core.workspace_icon(&s, &small.id).err(),
        Some(OpenError::StaleSession)
    );
}

#[test]
fn date_sorting_and_scope_recovery_handle_deleted_groups() {
    let mut db = model();
    {
        let mut root = db.root_mut();
        for (name, created, updated) in [
            ("date-one", "2023-06-01T00:00:00", "2024-10-01T00:02:00"),
            ("date-two", "2024-04-01T00:00:00", "2024-02-01T00:00:00"),
        ] {
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, name);
            e.times.creation = Some(created.parse().unwrap());
            e.times.last_modification = Some(updated.parse().unwrap());
        }
    }
    let mut f = Fixture::new();
    let a = open(&mut f, &db, "/syn/a.kdbx");
    for (order, descending, name) in [
        (Order::Created, false, "date-one"),
        (Order::Modified, false, "date-two"),
        (Order::Created, true, "date-two"),
        (Order::Modified, true, "date-one"),
    ] {
        let page = f
            .core
            .workspace_browse(
                &a.session,
                Query {
                    scope: &Scope::All,
                    text: "date-",
                    order,
                    descending,
                    selected: None,
                },
            )
            .unwrap();
        assert_eq!(page.entries[0].title.as_deref(), Some(name));
    }
    let group = a
        .groups
        .children
        .iter()
        .find(|g| g.name == "level1")
        .unwrap();
    f.core
        .workspace_remember(&a.session, Scope::Group(group.id.clone()))
        .unwrap();
    assert_eq!(
        f.core.workspace_start(1).unwrap().scope,
        Scope::Group(group.id.clone())
    );
    f.run(f.core.lock());
    let b = open(&mut f, &model(), "/syn/a.kdbx");
    assert_eq!(b.scope, Scope::All);
}

#[test]
fn website_launch_uses_the_current_entry_and_revokes_unclaimed_work() {
    let mut fixture = Fixture::new();
    let mut db = model();
    {
        let mut group = db.root_mut();
        let mut entry = group.add_entry();
        entry.set_unprotected(fields::TITLE, "unsupported website");
        entry.set_unprotected(fields::URL, "file:///synthetic");
    }
    let start = open(&mut fixture, &db, "/syn/a.kdbx");
    let session = &start.session;
    let matching = |text| {
        read(&fixture.core, session, &Scope::All, text).entries[0]
            .id
            .clone()
    };
    let authorized = matching("sample.invalid");
    let rejected = matching("unsupported website");
    assert_eq!(
        fixture
            .core
            .workspace_open_website(session, &rejected)
            .err(),
        Some(OpenError::InvalidWebsite)
    );

    let reply = fixture
        .core
        .workspace_open_website(session, &authorized)
        .unwrap();
    fixture.run(reply);
    assert_eq!(
        fixture.platform.opened_url().as_deref(),
        Some("https://sample.invalid/")
    );

    fixture.platform.set_opened_url(None);
    let queued = fixture
        .core
        .workspace_open_website(session, &authorized)
        .unwrap();
    fixture.run(fixture.core.lock());
    fixture.run(queued);
    assert!(fixture.platform.opened_url().is_none());

    let next = open(&mut fixture, &db, "/syn/b.kdbx");
    assert_ne!(next.session, *session);
    assert_eq!(
        fixture
            .core
            .workspace_open_website(session, &authorized)
            .err(),
        Some(OpenError::StaleSession)
    );
}

#[test]
fn website_failure_only_reports_the_active_claimed_request() {
    let mut fixture = Fixture::new();
    let start = open(&mut fixture, &model(), "/syn/a.kdbx");
    let session = &start.session;
    let entry = read(&fixture.core, session, &Scope::All, "sample.invalid")
        .entries
        .remove(0);
    let request = fixture
        .core
        .workspace_open_website(session, &entry.id)
        .unwrap();
    let [Effect::OpenUrl { token, .. }] = request.effects.as_slice() else {
        panic!("expected one native URL effect");
    };
    let token = *token;
    let outcome = || Outcome::UrlOpened {
        token,
        opened: false,
    };
    assert!(fixture.core.report(outcome(), 0).events.is_empty());
    let request_again = || fixture.core.workspace_open_website(session, &entry.id);
    assert_eq!(request_again().err(), Some(OpenError::Busy));
    assert!(fixture.core.claim_effect(token));
    assert_eq!(request_again().err(), Some(OpenError::Busy));
    assert!(!fixture.core.claim_effect(token));
    assert_eq!(
        fixture.core.report(outcome(), 0).events,
        [Event::WebsiteOpenFailed]
    );
    assert!(fixture.core.report(outcome(), 0).events.is_empty());

    let request = fixture
        .core
        .workspace_open_website(session, &entry.id)
        .unwrap();
    let [Effect::OpenUrl { token, .. }] = request.effects.as_slice() else {
        panic!("expected one native URL effect");
    };
    assert!(fixture.core.claim_effect(*token));
    fixture.run(fixture.core.lock());
    assert!(
        fixture
            .core
            .report(
                Outcome::UrlOpened {
                    token: *token,
                    opened: false
                },
                0
            )
            .events
            .is_empty()
    );
}

#[test]
fn totp_uses_the_current_period_and_invalidates_old_sessions() {
    const RFC_VECTOR: &str =
        "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8";

    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut e = root.add_entry();
        e.set_unprotected(fields::TITLE, "Synthetic TOTP");
        e.set_unprotected("otp", RFC_VECTOR);
        let mut invalid = root.add_entry();
        invalid.set_unprotected(fields::TITLE, "Synthetic invalid TOTP");
        invalid.set_unprotected("otp", "not a TOTP configuration");
    }
    let start = open(&mut f, &db, "/syn/totp-a.kdbx");
    let session = &start.session;
    let entry = &read(&f.core, session, &Scope::All, "Synthetic TOTP").entries[0].id;
    let invalid = &read(&f.core, session, &Scope::All, "invalid").entries[0].id;

    let view = f.core.workspace_entry(session, entry).unwrap();
    assert!(view.fields.iter().all(|field| field.key != "otp"));
    assert!(f.core.workspace_copy(session, entry, "otp").is_err());
    assert!(f.core.workspace_reveal(session, entry, "otp", 0).is_err());
    assert!(
        f.core
            .workspace_read_totp(session, invalid, 59_990)
            .unwrap()
            .is_none()
    );
    assert!(
        f.core
            .workspace_copy_totp(session, invalid, 59_990)
            .is_err()
    );

    let previous = f
        .core
        .workspace_read_totp(session, entry, 59_990)
        .unwrap()
        .unwrap();
    assert!(previous.code.as_str() == "94287082");
    assert_eq!(previous.valid_until_ms, 60_000);
    let current = f
        .core
        .workspace_read_totp(session, entry, 60_000)
        .unwrap()
        .unwrap();
    assert_eq!(current.valid_until_ms, 90_000);
    assert!(current.code.as_str() != previous.code.as_str());

    let copy_at = |core: &Core, sampled_at| {
        let reply = core
            .workspace_copy_totp(session, entry, sampled_at)
            .unwrap();
        let Some(Effect::ClipboardWrite {
            token,
            text,
            concealed,
        }) = reply.effects.last()
        else {
            panic!("copy should request a single clipboard write");
        };
        assert!(*concealed);
        assert!(text.as_str() == current.code.as_str());
        *token
    };
    let token = copy_at(&f.core, 60_000);
    assert!(f.core.claim_effect(token));
    assert!(!f.core.claim_effect(token));
    let receipt = f.core.report(
        Outcome::ClipboardWritten {
            token,
            clipboard_token: Some("otp-copy".into()),
        },
        60_001,
    );
    assert_eq!(
        receipt.events,
        vec![Event::ClipboardCopied(ClipboardCopyInfo {
            source: ClipboardSource::Entry,
            field: ClipboardField::Totp,
            clear_after_ms: 30_000,
        })]
    );
    let late = copy_at(&f.core, 60_001);
    f.run(f.core.lock());
    assert!(!f.core.claim_effect(late));
    let new = open(&mut f, &db, "/syn/totp-b.kdbx");
    assert!(
        f.core
            .workspace_read_totp(&new.session, entry, 60_001)
            .err()
            == Some(OpenError::StaleSession)
    );
    assert!(
        f.core.workspace_copy_totp(session, entry, 60_001).err() == Some(OpenError::StaleSession)
    );
}

#[test]
fn browse_index_reflects_live_favorite_changes_without_stale_counts() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        root.add_entry()
            .set_unprotected(fields::TITLE, "Alpha Favorite");
        let mut work = root.add_group();
        work.name = "Work".into();
        let mut beta = work.add_entry();
        beta.set_unprotected(fields::TITLE, "Beta Favorite");
        beta.set_unprotected(fields::URL, "https://beta.invalid");
        root.add_entry()
            .set_unprotected(fields::TITLE, "Gamma Regular");
    }
    let bin = {
        let mut root = db.root_mut();
        let mut g = root.add_group();
        g.add_entry()
            .set_unprotected(fields::TITLE, "Trashed Entry");
        g.id()
    };
    db.meta.recyclebin_uuid = Some(bin.uuid());

    let mut f = Fixture::new();
    let start = open(&mut f, &db, "/syn/fav-live.kdbx");
    let session = &start.session;
    assert_eq!((start.total_entries, start.favorite_entries), (3, 0));

    let all_before = read(&f.core, session, &Scope::All, "");
    let alpha = all_before
        .entries
        .iter()
        .find(|row| row.title.as_deref() == Some("Alpha Favorite"))
        .unwrap();
    let beta = all_before
        .entries
        .iter()
        .find(|row| row.title.as_deref() == Some("Beta Favorite"))
        .unwrap();
    assert_eq!(read(&f.core, session, &Scope::Favorites, "").total, 0);
    assert_eq!(
        read(&f.core, session, &Scope::Group(beta.group_id.clone()), "").total,
        1
    );
    assert_eq!(read(&f.core, session, &Scope::Recycle, "").total, 1);

    f.core.workspace_favorite(session, &alpha.id, true).unwrap();
    f.core.workspace_favorite(session, &beta.id, true).unwrap();

    let after_add = f.core.workspace_start(1).unwrap();
    assert_eq!(
        (after_add.total_entries, after_add.favorite_entries),
        (3, 2)
    );
    let fav_page = read(&f.core, session, &Scope::Favorites, "");
    assert_eq!(fav_page.total, 2);
    assert_eq!((fav_page.total_entries, fav_page.favorite_entries), (3, 2));
    assert_eq!(
        fav_page
            .entries
            .iter()
            .map(|row| row.id.as_str())
            .collect::<Vec<_>>(),
        vec![alpha.id.as_str(), beta.id.as_str()]
    );
    assert!(fav_page.entries.iter().all(|row| row.favorite));
    let fav_filtered = read(&f.core, session, &Scope::Favorites, "beta.invalid");
    assert_eq!(fav_filtered.total, 1);
    assert_eq!(fav_filtered.entries[0].id, beta.id);
    assert_eq!(
        (fav_filtered.total_entries, fav_filtered.favorite_entries),
        (3, 2)
    );

    let all_after_add = read(&f.core, session, &Scope::All, "");
    assert_eq!(
        all_after_add
            .entries
            .iter()
            .filter(|row| row.favorite)
            .count(),
        2
    );

    f.core
        .workspace_favorite(session, &alpha.id, false)
        .unwrap();
    let after_remove = f.core.workspace_start(1).unwrap();
    assert_eq!(
        (after_remove.total_entries, after_remove.favorite_entries),
        (3, 1)
    );
    let fav_after_remove = read(&f.core, session, &Scope::Favorites, "");
    assert_eq!(fav_after_remove.total, 1);
    assert_eq!(fav_after_remove.entries[0].id, beta.id);
    let all_after_remove = read(&f.core, session, &Scope::All, "");
    assert!(
        !all_after_remove
            .entries
            .iter()
            .find(|row| row.id == alpha.id)
            .unwrap()
            .favorite
    );
    assert!(
        all_after_remove
            .entries
            .iter()
            .find(|row| row.id == beta.id)
            .unwrap()
            .favorite
    );
}

#[test]
fn pinyin_sorting_and_duplicate_keys_keep_id_ascending_on_descending_title_sort() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        for title in ["123", "阿", "博", "same", "Same", "张", "章"] {
            let mut e = root.add_entry();
            e.set_unprotected(fields::TITLE, title);
            if title == "阿" {
                e.tags.push("dup-tag".into());
                e.tags.push("dup-tag".into());
            }
        }
        let mut g_z = root.add_group();
        g_z.name = "中组".into();
        let mut g_a = root.add_group();
        g_a.name = "阿组".into();
    }

    let mut f = Fixture::new();
    let start = open(&mut f, &db, "/syn/pinyin-dup.kdbx");
    assert_eq!(start.tags, vec!["dup-tag"]);
    assert_eq!(
        start
            .groups
            .children
            .iter()
            .map(|g| g.name.as_str())
            .collect::<Vec<_>>(),
        vec!["阿组", "中组"]
    );
    assert_eq!(
        read(&f.core, &start.session, &Scope::Tag("dup-tag".into()), "").total,
        1
    );

    let asc = f
        .core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::All,
                text: "",
                order: Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    assert_eq!(asc.entries.len(), 7);
    assert_eq!(asc.entries[0].title.as_deref(), Some("123"));
    assert_eq!(asc.entries[0].title_section, "#");
    assert_eq!(asc.entries[1].title.as_deref(), Some("阿"));
    assert_eq!(asc.entries[1].title_section, "A");
    assert_eq!(asc.entries[2].title.as_deref(), Some("博"));
    assert_eq!(asc.entries[2].title_section, "B");
    let same_asc: Vec<_> = asc.entries[3..5].iter().map(|row| row.id.clone()).collect();
    assert!(same_asc[0] < same_asc[1]);
    assert_eq!(asc.entries[3].title_section, "S");
    let zhang_asc: Vec<_> = asc.entries[5..7].iter().map(|row| row.id.clone()).collect();
    assert!(zhang_asc[0] < zhang_asc[1]);
    assert_eq!(asc.entries[5].title_section, "Z");

    let desc = f
        .core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::All,
                text: "",
                order: Order::Title,
                descending: true,
                selected: None,
            },
        )
        .unwrap();
    assert_eq!(desc.entries.len(), 7);
    let zhang_desc: Vec<_> = desc.entries[0..2]
        .iter()
        .map(|row| row.id.clone())
        .collect();
    assert_eq!(zhang_desc, zhang_asc);
    let same_desc: Vec<_> = desc.entries[2..4]
        .iter()
        .map(|row| row.id.clone())
        .collect();
    assert_eq!(same_desc, same_asc);
    assert_eq!(desc.entries[4].title.as_deref(), Some("博"));
    assert_eq!(desc.entries[5].title.as_deref(), Some("阿"));
    assert_eq!(desc.entries[6].title.as_deref(), Some("123"));
}

#[test]
fn verified_save_updates_browse_and_start_while_uncommitted_draft_does_not() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut alpha = root.add_entry();
        alpha.set_unprotected(fields::TITLE, "Original Alpha");
        alpha.set_unprotected(fields::URL, "https://before.invalid");
        alpha.tags.push("old-tag".into());
        root.add_entry()
            .set_unprotected(fields::TITLE, "Second Beta");
    }
    let bin = {
        let mut root = db.root_mut();
        root.add_group().id()
    };
    db.meta.recyclebin_uuid = Some(bin.uuid());

    let mut f = Fixture::new();
    let start = open(&mut f, &db, "/syn/save-refresh.kdbx");
    let session = &start.session;
    assert_eq!(start.tags, vec!["old-tag"]);
    assert_eq!((start.total_entries, start.favorite_entries), (2, 0));

    let alpha = read(&f.core, session, &Scope::All, "Original Alpha")
        .entries
        .remove(0);
    let beta = read(&f.core, session, &Scope::All, "Second Beta")
        .entries
        .remove(0);
    f.core.workspace_favorite(session, &beta.id, true).unwrap();

    let draft = f
        .core
        .begin_draft(session, draft::Target::Existing(alpha.id.clone()))
        .unwrap();
    let rev = f
        .core
        .update_draft(
            session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Updated Omega".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;
    let rev = f
        .core
        .update_draft(
            session,
            &rev,
            2,
            draft::Change::SetValue {
                field: fields::URL.into(),
                value: Zeroizing::new("https://after.invalid".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;
    let rev = f
        .core
        .update_draft(
            session,
            &rev,
            3,
            draft::Change::SetTags(vec![Zeroizing::new("new-tag".into())]),
        )
        .unwrap()
        .revision;

    // Uncommitted draft edits must not leak into the browse index before verified commit.
    assert_eq!(f.core.workspace_start(1).unwrap().tags, vec!["old-tag"]);
    assert_eq!(
        read(&f.core, session, &Scope::All, "Original Alpha").total,
        1
    );
    assert_eq!(
        read(&f.core, session, &Scope::All, "Updated Omega").total,
        0
    );
    assert_eq!(
        read(&f.core, session, &Scope::All, "after.invalid").total,
        0
    );

    let save_reply = f.core.request_draft_save(session, &rev).unwrap();
    let (events, _) = f.run(save_reply);
    assert!(
        events
            .iter()
            .any(|event| matches!(event, Event::Save(save::Event::Saved { .. })))
    );

    let after_draft_save = f.core.workspace_start(1).unwrap();
    assert_eq!(after_draft_save.tags, vec!["new-tag"]);
    assert_eq!(
        (
            after_draft_save.total_entries,
            after_draft_save.favorite_entries
        ),
        (2, 1)
    );
    let omega = read(&f.core, session, &Scope::All, "Updated Omega");
    assert_eq!(omega.total, 1);
    assert_eq!(omega.entries[0].title_section, "U");
    assert_eq!(
        read(&f.core, session, &Scope::All, "after.invalid").total,
        1
    );
    assert_eq!(
        read(&f.core, session, &Scope::All, "Original Alpha").total,
        0
    );
    assert_eq!(
        read(&f.core, session, &Scope::All, "before.invalid").total,
        0
    );
    assert_eq!(
        read(&f.core, session, &Scope::Tag("old-tag".into()), "").total,
        0
    );
    assert_eq!(
        read(&f.core, session, &Scope::Tag("new-tag".into()), "").total,
        1
    );

    // Verified structure save moving a favorited entry into recycle bin must invalidate index.
    let preview = f
        .core
        .preview_structure(
            session,
            structure::Intent::Remove(structure::ObjectRef::Entry(&beta.id)),
        )
        .unwrap();
    let trash_reply = f
        .core
        .request_structure_save(session, preview.reference, structure::Decision::default())
        .unwrap();
    let (events, _) = f.run(trash_reply);
    assert!(events.iter().any(|event| matches!(
        event,
        Event::Save(save::Event::StructureSaved {
            action: structure::Action::Trash,
            ..
        })
    )));

    let after_trash = f.core.workspace_start(1).unwrap();
    assert_eq!(
        (after_trash.total_entries, after_trash.favorite_entries),
        (1, 0)
    );
    assert_eq!(read(&f.core, session, &Scope::Favorites, "").total, 0);
    let recycled = read(&f.core, session, &Scope::Recycle, "");
    assert_eq!(recycled.total, 1);
    assert_eq!(recycled.entries[0].id, beta.id);
    assert!(recycled.entries[0].recycled);
    assert_eq!((recycled.total_entries, recycled.favorite_entries), (1, 0));
}

#[test]
fn browse_index_never_matches_or_exposes_protected_or_non_search_fields() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut protected_entry = root.add_entry();
        protected_entry.set_protected(fields::TITLE, "protected-title-secret");
        protected_entry.set_protected(fields::USERNAME, "protected-user-secret");
        protected_entry.set_protected(fields::URL, "https://protected-url.invalid");
        protected_entry.set_unprotected(fields::PASSWORD, "unprotected-password-secret");
        protected_entry.set_unprotected(fields::NOTES, "unprotected-notes-secret");
        protected_entry.set_unprotected("CustomField", "unprotected-custom-secret");

        let mut visible = root.add_entry();
        visible.set_unprotected(fields::TITLE, "Visible Entry");
        visible.set_unprotected(fields::USERNAME, "visible-user");
        visible.set_unprotected(fields::URL, "https://visible.invalid");
        visible.set_protected(fields::PASSWORD, "protected-pw-secret");
        visible.set_protected(fields::NOTES, "protected-notes-secret");
    }

    let mut f = Fixture::new();
    let start = open(&mut f, &db, "/syn/mem-sec.kdbx");
    let session = &start.session;

    let all = read(&f.core, session, &Scope::All, "");
    assert_eq!(all.total, 2);
    let redacted_row = all
        .entries
        .iter()
        .find(|row| row.title.is_none())
        .expect("protected-title entry row");
    assert!(redacted_row.username.is_none());
    assert_eq!(redacted_row.title_section, "#");

    for forbidden in [
        "protected-title-secret",
        "protected-user-secret",
        "protected-url.invalid",
        "unprotected-password-secret",
        "unprotected-notes-secret",
        "unprotected-custom-secret",
        "protected-pw-secret",
        "protected-notes-secret",
    ] {
        assert_eq!(read(&f.core, session, &Scope::All, forbidden).total, 0);
    }

    for allowed in ["Visible", "visible-user", "visible.invalid"] {
        let hit = read(&f.core, session, &Scope::All, allowed);
        assert_eq!(hit.total, 1);
        assert_eq!(hit.entries[0].title.as_deref(), Some("Visible Entry"));
    }
}

#[test]
fn entry_detail_history_and_draft_share_field_roles_and_canonical_order() {
    use keeva_core::draft::FieldRole;
    use keeva_core::workspace::FieldRole as WorkspaceFieldRole;
    let _: WorkspaceFieldRole = FieldRole::Title;

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic Role Entry");
        entry.set_unprotected(fields::USERNAME, "user@example.invalid");
        entry.set_protected(fields::PASSWORD, "pw-secret");
        entry.set_unprotected(fields::URL, "https://example.invalid");
        entry.set_unprotected(fields::NOTES, "synthetic note");
        entry.set_unprotected("Zeta", "z-val");
        entry.set_unprotected("Alpha", "a-val");
        let previous = (*entry).clone();
        entry.history.get_or_insert_default().append_entry(previous);
    }

    let mut f = Fixture::new();
    let start = open(&mut f, &db, "/syn/field-roles.kdbx");
    let session = &start.session;
    let row = read(&f.core, session, &Scope::All, "Synthetic Role Entry")
        .entries
        .remove(0);

    let expected_order = [
        ("Title", FieldRole::Title),
        ("UserName", FieldRole::Username),
        ("Password", FieldRole::Password),
        ("URL", FieldRole::Url),
        ("Alpha", FieldRole::Custom),
        ("Zeta", FieldRole::Custom),
        ("Notes", FieldRole::Notes),
    ];

    let detail = f.core.workspace_entry(session, &row.id).unwrap();
    let actual_detail: Vec<_> = detail
        .fields
        .iter()
        .map(|field| (field.key.as_str(), field.role()))
        .collect();
    assert!(actual_detail == expected_order);

    let history = f.core.workspace_history(session, &row.id).unwrap();
    let history_detail = f
        .core
        .workspace_history_entry(session, &row.id, &history[0].id)
        .unwrap();
    let actual_history: Vec<_> = history_detail
        .fields
        .iter()
        .map(|field| (field.key.as_str(), field.role()))
        .collect();
    assert!(actual_history == expected_order);

    let edit = f
        .core
        .begin_draft(session, draft::Target::Existing(row.id))
        .unwrap();
    let edit = f
        .core
        .update_draft(
            session,
            &edit.revision,
            1,
            draft::Change::RemoveField {
                field: fields::URL.into(),
            },
        )
        .unwrap();
    let edit = f
        .core
        .update_draft(
            session,
            &edit.revision,
            2,
            draft::Change::RemoveField {
                field: "Zeta".into(),
            },
        )
        .unwrap();
    let edit = f
        .core
        .update_draft(
            session,
            &edit.revision,
            3,
            draft::Change::AddField {
                name: Zeroizing::new("Beta".into()),
                value: Zeroizing::new("b-val".into()),
                protected: false,
            },
        )
        .unwrap();

    assert!(
        edit.removed_fields
            .iter()
            .map(|field| (field.name.as_str(), field.role()))
            .collect::<Vec<_>>()
            == vec![("URL", FieldRole::Url), ("Zeta", FieldRole::Custom)]
    );
    let ordered: Vec<_> = edit
        .ordered_fields()
        .into_iter()
        .map(|item| (item.name(), item.role(), item.is_removed()))
        .collect();
    assert!(
        ordered
            == vec![
                ("Title", FieldRole::Title, false),
                ("UserName", FieldRole::Username, false),
                ("Password", FieldRole::Password, false),
                ("URL", FieldRole::Url, true),
                ("Alpha", FieldRole::Custom, false),
                ("Beta", FieldRole::Custom, false),
                ("Zeta", FieldRole::Custom, true),
                ("Notes", FieldRole::Notes, false),
            ]
    );
}

#[test]
fn workspace_projections_include_entry_glyph_stable_tone_sections_remove_menu_and_attachment_warning()
 {
    use keeva_core::workspace::{EntryGlyphKind, RemoveMenuKind};

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.meta.recyclebin_enabled = Some(true);
    let bin = {
        let mut root = db.root_mut();
        let mut g = root.add_group();
        g.name = "Trash".into();
        let mut trashed = g.add_entry();
        trashed.set_unprotected(fields::TITLE, "In Trash");
        g.id()
    };
    db.meta.recyclebin_uuid = Some(bin.uuid());
    {
        let mut root = db.root_mut();
        let mut work = root.add_group();
        work.name = "Work".into();
        work.add_entry().set_unprotected(fields::TITLE, "In Work");

        let mut card = root.add_entry();
        card.set_unprotected(fields::TITLE, "Template Card");
        card.set_unprotected("Keeva.Type", "bankCard");
        card.set_icon_builtin(0);

        let mut server = root.add_entry();
        server.set_unprotected(fields::TITLE, "Template Server");
        server.set_unprotected("Keeva.Type", "server");

        let mut identity = root.add_entry();
        identity.set_unprotected(fields::TITLE, "Template Identity");
        identity.set_unprotected("Keeva.Type", "identity");
        identity.set_icon_builtin(44);

        let mut note = root.add_entry();
        note.set_unprotected(fields::TITLE, "Template Note");
        note.set_unprotected("Keeva.Type", "secureNote");

        let mut wifi = root.add_entry();
        wifi.set_unprotected(fields::TITLE, "Icon Wifi");
        wifi.set_icon_builtin(8);

        let mut fallback = root.add_entry();
        fallback.set_unprotected(fields::TITLE, "Default Key");
        fallback.tags.push("tagged".into());
    }

    let mut f = Fixture::new();
    let start = open(&mut f, &db, "/syn/proj.kdbx");
    let session = &start.session;
    let work_group = start
        .groups
        .children
        .iter()
        .find(|group| group.name == "Work")
        .unwrap();
    assert_eq!(work_group.remove_menu, RemoveMenuKind::MoveToRecycle);

    let all = read(&f.core, session, &Scope::All, "");
    assert!(all.show_sections);
    assert_eq!(all.remove_menu, RemoveMenuKind::MoveToRecycle);

    let glyph_of = |title: &str| {
        all.entries
            .iter()
            .find(|row| row.title.as_deref() == Some(title))
            .unwrap()
            .glyph
    };
    assert_eq!(glyph_of("Template Card"), EntryGlyphKind::Card);
    assert_eq!(glyph_of("Template Server"), EntryGlyphKind::Terminal);
    assert_eq!(glyph_of("Template Identity"), EntryGlyphKind::Identity);
    assert_eq!(glyph_of("Template Note"), EntryGlyphKind::Note);
    assert_eq!(glyph_of("Icon Wifi"), EntryGlyphKind::Wifi);
    assert_eq!(glyph_of("Default Key"), EntryGlyphKind::Key);

    let default_row = all
        .entries
        .iter()
        .find(|row| row.title.as_deref() == Some("Default Key"))
        .unwrap();
    assert!(default_row.tone_slot < 3);
    assert_eq!(default_row.remove_menu, RemoveMenuKind::MoveToRecycle);
    let tone_before_reopen = default_row.tone_slot;

    f.core
        .workspace_favorite(session, &default_row.id, true)
        .unwrap();
    assert!(read(&f.core, session, &Scope::Favorites, "").show_sections);
    assert!(read(&f.core, session, &Scope::Tag("tagged".into()), "").show_sections);

    let group_page = read(&f.core, session, &Scope::Group(work_group.id.clone()), "");
    assert!(!group_page.show_sections);
    assert_eq!(group_page.remove_menu, RemoveMenuKind::MoveToRecycle);

    let recycle_page = read(&f.core, session, &Scope::Recycle, "");
    assert!(!recycle_page.show_sections);
    assert_eq!(recycle_page.remove_menu, RemoveMenuKind::DeletePermanently);
    assert_eq!(
        recycle_page.entries[0].remove_menu,
        RemoveMenuKind::DeletePermanently
    );

    // Re-unlocking issues a fresh session prefix; tone_slot stays identical for the entry UUID.
    f.run(f.core.lock());
    let reopened = open(&mut f, &db, "/syn/proj.kdbx");
    let reopened_row = read(&f.core, &reopened.session, &Scope::All, "Default Key")
        .entries
        .remove(0);
    assert_ne!(reopened.session, *session);
    assert_eq!(reopened_row.tone_slot, tone_before_reopen);

    // Disabling recycle bin switches active entry/group remove_menu to DeletePermanently.
    let mut disabled_recycle = db.clone();
    disabled_recycle.meta.recyclebin_enabled = Some(false);
    f.run(f.core.lock());
    let no_bin = open(&mut f, &disabled_recycle, "/syn/proj-nobin.kdbx");
    let no_bin_work = no_bin
        .groups
        .children
        .iter()
        .find(|group| group.name == "Work")
        .unwrap();
    assert_eq!(no_bin_work.remove_menu, RemoveMenuKind::DeletePermanently);
    let no_bin_all = read(&f.core, &no_bin.session, &Scope::All, "");
    assert_eq!(no_bin_all.remove_menu, RemoveMenuKind::DeletePermanently);
    assert_eq!(
        no_bin_all.entries[0].remove_menu,
        RemoveMenuKind::DeletePermanently
    );

    // Slow save attachment warning matches the 10 MiB threshold used by reader/draft UI.
    assert!(!draft::slow_save_warning_for_bytes(10 * 1024 * 1024 - 1));
    assert!(draft::slow_save_warning_for_bytes(10 * 1024 * 1024));

    let new_draft = f
        .core
        .begin_draft(
            &no_bin.session,
            draft::Target::New {
                template: draft::Template::BankCard,
                group: None,
            },
        )
        .unwrap();
    assert_eq!(new_draft.entry_glyph(), EntryGlyphKind::Card);
    assert!(new_draft.tone_slot() < 3);
}

#[test]
fn draft_groups_project_flat_non_recycle_tree_with_depth_and_full_nest_reachability() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut parent = db.root().id();
    for depth in 1..=5 {
        let mut g = db.group_mut(parent).unwrap();
        let mut child = g.add_group();
        child.name = format!("深度{depth}");
        parent = child.id();
    }
    let bin = {
        let mut root = db.root_mut();
        let mut a = root.add_group();
        a.name = "阿组".into();
        let mut trash = root.add_group();
        trash.name = "Trash".into();
        let mut sub_trash = trash.add_group();
        sub_trash.name = "TrashChild".into();
        trash.id()
    };
    db.meta.recyclebin_uuid = Some(bin.uuid());

    let mut f = Fixture::new();
    assert_eq!(
        f.core.workspace_draft_groups("missing-session").err(),
        Some(OpenError::StaleSession)
    );
    let start = open(&mut f, &db, "/syn/draft-groups.kdbx");
    assert!(start.groups.children.iter().all(|c| c.name != "Trash"));

    let groups = f.core.workspace_draft_groups(&start.session).unwrap();
    // Root + 5 nested levels + "阿组" = 7 groups; Trash and TrashChild must be excluded.
    assert_eq!(groups.len(), 7);
    assert!(groups[0].is_root && groups[0].depth == 0 && groups[0].id == start.groups.id);
    // Pinyin order at depth 1: "阿组" (A) precedes "深度1" (S).
    let summary: Vec<_> = groups
        .iter()
        .map(|g| (g.name.as_str(), g.depth, g.is_root))
        .collect();
    assert!(
        summary
            == vec![
                ("", 0, true),
                ("阿组", 1, false),
                ("深度1", 1, false),
                ("深度2", 2, false),
                ("深度3", 3, false),
                ("深度4", 4, false),
                ("深度5", 5, false),
            ]
    );
    assert!(
        groups
            .iter()
            .all(|g| g.name != "Trash" && g.name != "TrashChild")
    );

    // Deep level-5 group is selectable in a draft even beyond sidebar navigation_depth.
    let deep_id: uuid::Uuid = groups.last().unwrap().id.parse().unwrap();
    let draft = f
        .core
        .begin_draft(
            &start.session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let moved = f
        .core
        .update_draft(
            &start.session,
            &draft.revision,
            1,
            draft::Change::SetGroup(deep_id),
        )
        .unwrap();
    assert_eq!(moved.form.group, deep_id);

    f.run(f.core.lock());
    assert_eq!(
        f.core.workspace_draft_groups(&start.session).err(),
        Some(OpenError::StaleSession)
    );
}

#[test]
fn generator_character_classes_enforce_toggle_and_bitmask_rules() {
    use keeva_core::generator::{CharacterClass, CharacterClasses, Error, LIMITS};

    let all = CharacterClasses::ALL;
    assert_eq!(all.bits(), Ok(LIMITS.default_classes));
    for class in CharacterClass::ALL {
        assert!(all.contains(class));
    }

    let without_symbols = all.toggle(CharacterClass::Symbols, false).unwrap();
    assert_eq!(without_symbols.bits(), Ok(7));
    assert!(!without_symbols.contains(CharacterClass::Symbols));

    let only_upper = without_symbols
        .toggle(CharacterClass::Lowercase, false)
        .unwrap()
        .toggle(CharacterClass::Digits, false)
        .unwrap();
    assert_eq!(only_upper.bits(), Ok(1));

    // Removing the last remaining enabled class must be rejected.
    assert_eq!(
        only_upper.toggle(CharacterClass::Uppercase, false),
        Err(Error::InvalidOptions)
    );

    // Re-enabling a class succeeds and validates.
    let reenabled = only_upper.toggle(CharacterClass::Digits, true).unwrap();
    assert_eq!(reenabled.bits(), Ok(5));

    assert_eq!(CharacterClasses::from_bits(0), Err(Error::InvalidOptions));
    assert_eq!(CharacterClasses::from_bits(16), Err(Error::InvalidOptions));
    assert_eq!(CharacterClasses::from_bits(7), Ok(without_symbols));

    let empty = CharacterClasses {
        uppercase: false,
        lowercase: false,
        digits: false,
        symbols: false,
    };
    assert_eq!(empty.validate(), Err(Error::InvalidOptions));
    assert_eq!(empty.bits(), Err(Error::InvalidOptions));
}

#[test]
fn crate_root_reexports_slice14_types_and_history_helpers() {
    use keeva_core::{
        CharacterClass, CharacterClasses, DraftGroup, EntryGlyphKind, FieldRole, RemoveMenuKind,
        format_history_count, parse_history_count,
    };

    assert!(FieldRole::from_name("Title") == FieldRole::Title);
    assert!(matches!(EntryGlyphKind::Key, EntryGlyphKind::Key));
    assert!(matches!(
        RemoveMenuKind::MoveToRecycle,
        RemoveMenuKind::MoveToRecycle
    ));
    let group = DraftGroup {
        id: "synthetic-group".into(),
        name: "Synthetic".into(),
        depth: 0,
        is_root: true,
    };
    assert!(group.is_root);
    assert!(CharacterClasses::ALL.contains(CharacterClass::Uppercase));
    assert!(format_history_count(0).is_empty());
    assert!(format_history_count(10) == "10");
    assert!(parse_history_count("10") == Some(10));
    assert!(parse_history_count("0").is_none());
}

#[test]
fn start_returns_full_active_tree_and_nested_recycle_groups() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut parent = db.root().id();
    for n in 1..=8 {
        let mut group = db.group_mut(parent).unwrap();
        let mut child = group.add_group();
        child.name = format!("deep{n}");
        parent = child.id();
    }
    let bin = {
        let mut root = db.root_mut();
        let mut bin = root.add_group();
        bin.name = "bin".into();
        let mut first = bin.add_group();
        first.name = "deleted-a".into();
        let mut nested = first.add_group();
        nested.name = "deleted-a1".into();
        let mut second = bin.add_group();
        second.name = "deleted-b".into();
        bin.id()
    };
    db.meta.recyclebin_uuid = Some(bin.uuid());

    let mut f = Fixture::new();
    let path = "/syn/deep-tree.kdbx";
    f.platform.rewrite(path, &save(&db));
    let id = f.open(path);
    f.unlock(&id, PASSWORD);
    let start = f.core.workspace_start(255).unwrap();

    let mut node = start.groups.children.iter().find(|g| g.name == "deep1");
    let mut depth = 0;
    while let Some(group) = node {
        depth += 1;
        node = group.children.first();
    }
    assert_eq!(depth, 8);
    assert!(start.groups.children.iter().all(|g| g.name != "bin"));

    let names: Vec<_> = start
        .recycle_groups
        .iter()
        .map(|g| g.name.as_str())
        .collect();
    assert_eq!(names, ["deleted-a", "deleted-b"]);
    assert_eq!(start.recycle_groups[0].children[0].name, "deleted-a1");

    let shallow = f.core.workspace_start(0).unwrap();
    assert!(shallow.recycle_groups.iter().all(|g| g.children.is_empty()));
}

#[test]
fn start_has_no_recycle_groups_without_a_recycle_bin() {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.root_mut().add_group().name = "plain".into();
    let start = open(&mut f, &db, "/syn/no-bin.kdbx");
    assert!(start.recycle_groups.is_empty());
}

#[test]
fn totp_scope_filters_pins_favorites_reads_batch_codes_and_tracks_totp_only() {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let bin_id = {
        let mut root = db.root_mut();
        let mut bin = root.add_group();
        bin.name = "Recycle Bin".into();
        bin.id()
    };
    db.meta.recyclebin_uuid = Some(bin_id.uuid());

    {
        let mut root = db.root_mut();
        let mut gh = root.add_entry();
        gh.set_unprotected(fields::TITLE, "GitHub");
        gh.set_unprotected(fields::USERNAME, "alice@dev.invalid");
        gh.set_protected(fields::PASSWORD, "synthetic-pass");
        gh.set_unprotected(fields::URL, "https://github.invalid");
        gh.set_protected(
            "otp",
            "otpauth://totp/GitHub:alice?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8&period=15",
        );

        let mut only = root.add_entry();
        only.set_unprotected(fields::TITLE, "Alpha 2FA");
        only.set_unprotected(fields::USERNAME, "ops@alpha.invalid");
        only.set_protected(
            "otp",
            "otpauth://totp/Alpha:ops?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=6&period=30",
        );

        let mut broken = root.add_entry();
        broken.set_unprotected(fields::TITLE, "Broken OTP");
        broken.set_protected("otp", "not-an-otpauth-uri");

        let mut plain = root.add_entry();
        plain.set_unprotected(fields::TITLE, "Plain Login");
        plain.set_protected(fields::PASSWORD, "synthetic-pass");

        let mut custom = root.add_entry();
        custom.set_unprotected(fields::TITLE, "Custom 2FA");
        custom.set_protected("RecoveryCode", "synthetic-code");
        custom.set_protected(
            "otp",
            "otpauth://totp/Custom:x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        );

        let mut lower_pw = root.add_entry();
        lower_pw.set_unprotected(fields::TITLE, "Lowercase Pw 2FA");
        lower_pw.set_protected("password", "synthetic-pass");
        lower_pw.set_protected(
            "otp",
            "otpauth://totp/Lower:x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        );

        let mut noted = root.add_entry();
        noted.set_unprotected(fields::TITLE, "Noted 2FA");
        noted.set_unprotected(fields::NOTES, "synthetic note");
        noted.set_protected(
            "otp",
            "otpauth://totp/Noted:x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        );

        let mut attached = root.add_entry();
        attached.set_unprotected(fields::TITLE, "Attached 2FA");
        attached.set_protected(
            "otp",
            "otpauth://totp/Attach:x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        );
        attached.add_attachment(
            "codes.txt",
            keepass::db::Value::Unprotected(b"synthetic".to_vec()),
        );
    }
    {
        let mut bin = db.group_mut(bin_id).unwrap();
        let mut trashed = bin.add_entry();
        trashed.set_unprotected(fields::TITLE, "Trashed OTP");
        trashed.set_protected(
            "otp",
            "otpauth://totp/Trash:x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        );
    }

    let start = open(&mut f, &db, "/syn/totp.kdbx");
    assert_eq!(start.totp_entries, 6);
    let page = read(&f.core, &start.session, &Scope::Totp, "");
    assert_eq!(page.total, 6);
    assert_eq!(page.totp_entries, 6);
    assert!(!page.show_sections);
    assert_eq!(
        page.entries
            .iter()
            .filter_map(|e| e.title.as_deref())
            .collect::<Vec<_>>(),
        [
            "Alpha 2FA",
            "Attached 2FA",
            "Custom 2FA",
            "GitHub",
            "Lowercase Pw 2FA",
            "Noted 2FA"
        ]
    );

    let alpha_id = page.entries[0].id.clone();
    let attached_id = page.entries[1].id.clone();
    let custom_id = page.entries[2].id.clone();
    let github_id = page.entries[3].id.clone();
    let lower_pw_id = page.entries[4].id.clone();
    let noted_id = page.entries[5].id.clone();
    assert!(
        f.core
            .workspace_entry(&start.session, &alpha_id)
            .unwrap()
            .totp_only
    );
    for id in [
        &github_id,
        &attached_id,
        &custom_id,
        &lower_pw_id,
        &noted_id,
    ] {
        assert!(
            !f.core
                .workspace_entry(&start.session, id)
                .unwrap()
                .totp_only,
            "entry {id} must not be marked totp_only"
        );
    }

    f.core
        .workspace_favorite(&start.session, &github_id, true)
        .unwrap();
    let pinned = read(&f.core, &start.session, &Scope::Totp, "");
    assert_eq!(pinned.entries[0].id, github_id);
    assert_eq!(pinned.entries[1].id, alpha_id);

    let searched = read(&f.core, &start.session, &Scope::Totp, "github.invalid");
    assert_eq!(searched.total, 1);
    assert_eq!(searched.entries[0].id, github_id);

    let trashed_id = read(&f.core, &start.session, &Scope::Recycle, "").entries[0]
        .id
        .clone();
    let batch = f
        .core
        .workspace_read_totp_codes(
            &start.session,
            &[
                github_id.clone(),
                github_id.clone(),
                alpha_id.clone(),
                trashed_id,
            ],
            14_000,
        )
        .unwrap();
    assert_eq!(batch.len(), 2);
    assert_eq!(batch[0].id, github_id);
    assert_eq!(batch[0].code.digits, 8);
    assert_eq!(batch[0].code.period, 15);
    assert_eq!(batch[1].id, alpha_id);
    assert_eq!(batch[1].code.digits, 6);
    assert_eq!(batch[1].code.period, 30);

    // Unlock landing respects All / Totp / LastSection, and LastSection ignores Recycle/Group/Tag.
    f.core
        .workspace_remember(&start.session, Scope::Totp)
        .unwrap();
    f.core
        .workspace_remember(&start.session, Scope::Recycle)
        .unwrap();
    assert!(
        f.core
            .set_unlock_landing(keeva_core::UnlockLanding::LastSection)
    );
    f.run(f.core.lock());
    let reopened = open(&mut f, &db, "/syn/totp.kdbx");
    assert_eq!(reopened.scope, Scope::Totp);

    assert!(f.core.set_unlock_landing(keeva_core::UnlockLanding::Totp));
    f.core
        .workspace_remember(&reopened.session, Scope::Favorites)
        .unwrap();
    f.run(f.core.lock());
    let forced_totp = open(&mut f, &db, "/syn/totp.kdbx");
    assert_eq!(forced_totp.scope, Scope::Totp);

    assert!(f.core.set_unlock_landing(keeva_core::UnlockLanding::All));
    f.run(f.core.lock());
    let forced_all = open(&mut f, &db, "/syn/totp.kdbx");
    assert_eq!(forced_all.scope, Scope::All);
}

#[test]
fn save_outcome_in_totp_scope_stays_in_totp_even_when_removing_totp() {
    let created = keeva_core::draft::SaveOutcome::resolve(
        "s/e1".into(),
        "g1".into(),
        true,
        None,
        &Scope::Totp,
        true,
    );
    assert_eq!(created.target_scope, Scope::Totp);
    assert!(created.clear_search);
    assert!(!created.remember_scope);

    let removed = keeva_core::draft::SaveOutcome::resolve(
        "s/e1".into(),
        "g1".into(),
        false,
        Some(uuid::Uuid::nil()),
        &Scope::Totp,
        false,
    );
    assert_eq!(removed.target_scope, Scope::Totp);
    assert!(!removed.clear_search);
    assert!(!removed.remember_scope);
}

#[test]
fn workspace_remember_io_failure_preserves_active_scope() {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let start = open(&mut f, &db, "/syn/remember-io.kdbx");
    assert_eq!(start.scope, Scope::All);

    let prefs_path = f.dir.path().join("workspace.json");
    let _ = std::fs::remove_file(&prefs_path);
    std::fs::create_dir(&prefs_path).unwrap();

    assert_eq!(
        f.core.workspace_remember(&start.session, Scope::Totp).err(),
        Some(OpenError::Io)
    );
    assert_eq!(f.core.workspace_start(2).unwrap().scope, Scope::All);
}

#[test]
fn moving_active_group_to_recycle_falls_back_to_all() {
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let (bin_id, work_id) = {
        let mut root = db.root_mut();
        let mut bin = root.add_group();
        bin.name = "Recycle Bin".into();
        let bin_id = bin.id();
        let mut work = root.add_group();
        work.name = "Work".into();
        let work_id = work.id();
        (bin_id, work_id)
    };
    db.meta.recyclebin_uuid = Some(bin_id.uuid());

    let start = open(&mut f, &db, "/syn/group-trash.kdbx");
    let gid = work_id.uuid().to_string();
    f.core
        .workspace_remember(&start.session, Scope::Group(gid.clone()))
        .unwrap();
    assert_eq!(
        f.core.workspace_start(2).unwrap().scope,
        Scope::Group(gid.clone())
    );

    let preview = f
        .core
        .preview_structure(
            &start.session,
            structure::Intent::Remove(structure::ObjectRef::Group(&gid)),
        )
        .unwrap();
    f.run(
        f.core
            .request_structure_save(
                &start.session,
                preview.reference,
                structure::Decision::default(),
            )
            .unwrap(),
    );
    assert_eq!(f.core.workspace_start(2).unwrap().scope, Scope::All);
}
