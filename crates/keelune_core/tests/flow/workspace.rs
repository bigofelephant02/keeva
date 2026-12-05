use super::support::{Fixture, PASSWORD};
use keelune_core::workspace::{Order, Page, Query, Scope};
use keelune_core::{
    ClipboardCopyInfo, ClipboardField, ClipboardSource, ClipboardTimeout, Core, Effect, Event,
    OpenError, Outcome,
};
use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};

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
        e.set_unprotected("Keeplune.Type", "secureNote");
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

fn open(f: &mut Fixture, db: &Database, path: &str) -> keelune_core::workspace::Start {
    f.platform.rewrite(path, &save(db));
    let id = f.open(path);
    f.unlock(&id, PASSWORD);
    f.core.workspace_start(3).unwrap()
}

#[test]
fn browse_exposes_only_known_unprotected_templates() {
    use keelune_core::draft::Template;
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
                entry.set_protected("Keeplune.Type", *value);
            } else {
                entry.set_unprotected("Keeplune.Type", *value);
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
    assert!(f.platform.file_bytes("/syn/a.kdbx") == Some(original.as_slice()));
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
    assert_eq!(reopened.scope, tag);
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
        fixture.platform.opened_url.as_deref(),
        Some("https://sample.invalid/")
    );

    fixture.platform.opened_url = None;
    let queued = fixture
        .core
        .workspace_open_website(session, &authorized)
        .unwrap();
    fixture.run(fixture.core.lock());
    fixture.run(queued);
    assert!(fixture.platform.opened_url.is_none());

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
