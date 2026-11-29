use super::support::{Fixture, PASSWORD};
use keelune_core::workspace::{Order, Page, Query, Scope};
use keelune_core::{Core, Effect, Event, OpenError, Outcome};
use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};

fn read(core: &Core, session: &str, scope: &Scope, text: &str) -> Page {
    core.workspace_browse(
        session,
        Query {
            scope,
            text,
            order: Order::Title,
            descending: false,
            page: 0,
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
    f.platform.files.insert(path.into(), save(db));
    let id = f.open(path);
    f.unlock(&id, PASSWORD);
    f.core.workspace_start(3).unwrap()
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
fn metadata_survives_restart_and_file_changes_without_storing_text_or_crossing_files() {
    let mut f = Fixture::new();
    let mut db = model();
    f.platform.read_only.insert("/syn/a.kdbx".into());
    let a = open(&mut f, &db, "/syn/a.kdbx");
    assert!(f.core.access_view().target.unwrap().read_only);
    let original = f.platform.files["/syn/a.kdbx"].clone();
    let ref_a = read(&f.core, &a.session, &Scope::All, "sample.invalid")
        .entries
        .remove(0)
        .id;
    f.core.workspace_favorite(&a.session, &ref_a, true).unwrap();
    assert!(f.platform.files["/syn/a.kdbx"] == original);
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
        Some(Effect::ClipboardWrite { token }) => *token,
        _ => panic!("clipboard write request missing"),
    };
    let old = copy();
    let current = copy();
    assert!(f.core.claim_clipboard(old).is_none());
    assert!(f.core.claim_clipboard(current).is_some());
    assert!(f.core.claim_clipboard(current).is_none());
    assert!(
        f.core
            .report(
                Outcome::ClipboardWritten {
                    token: current,
                    owner: Some("one".into())
                },
                500
            )
            .events
            .contains(&Event::ClipboardCopied)
    );
    let canceled = copy();
    f.run(f.core.lock());
    assert!(f.core.claim_clipboard(canceled).is_none());
    assert_eq!(
        f.core.workspace_reveal(s, &id, fields::PASSWORD, 700).err(),
        Some(OpenError::StaleSession)
    );
}

#[test]
fn sort_before_paging_and_keep_selection_across_pages() {
    let mut f = Fixture::new();
    let mut db = model();
    for n in (0..104).rev() {
        db.root_mut()
            .add_entry()
            .set_unprotected(fields::TITLE, format!("page-{n:03}"));
    }
    let start = open(&mut f, &db, "/syn/a.kdbx");
    let get = |page, descending, selected| {
        f.core
            .workspace_browse(
                &start.session,
                Query {
                    scope: &Scope::All,
                    text: "page-",
                    order: Order::Title,
                    descending,
                    page,
                    selected,
                },
            )
            .unwrap()
    };
    let first = get(0, false, None);
    let selected = &first.entries[0].id;
    let middle = get(1, false, Some(selected));
    let last = get(2, false, Some(selected));
    assert_eq!((first.total, first.pages, last.entries.len()), (104, 3, 4));
    assert!(last.selected_matches);
    let titles: Vec<_> = first
        .entries
        .iter()
        .chain(&middle.entries)
        .chain(&last.entries)
        .map(|e| e.title.as_deref().unwrap())
        .collect();
    assert!(titles.windows(2).all(|s| s[0] < s[1]));
    assert_eq!(
        get(0, true, None).entries[0].title.as_ref().unwrap(),
        "page-103"
    );
    assert_eq!(get(100, false, None).page, 2);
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
fn date_sorting_precedes_pagination_and_scope_recovery_handles_deleted_groups() {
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
                    page: 0,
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
