use super::index::{build_count, reset_build_count};
use super::*;
use crate::session::tests::{PASSWORD, unlock_fixture};
use crate::session::{Event, Reply, draft, save};
use crate::{Effect, FileIdentity, FileRead, Outcome};
use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
use std::collections::VecDeque;
use std::path::Path;
use zeroize::Zeroizing;

fn encode_db(configure: impl FnOnce(&mut Database)) -> Vec<u8> {
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    configure(&mut database);
    let mut bytes = Vec::new();
    database
        .save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    bytes
}

fn unlock_custom(bytes: &[u8]) -> (tempfile::TempDir, Core) {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    unlock_fixture(&core, dir.path(), bytes, PASSWORD, 0);
    (dir, core)
}

fn drive_local_save(core: &Core, file: &Path, mut reply: Reply) -> Vec<Event> {
    let mut events = std::mem::take(&mut reply.events);
    let mut queue = VecDeque::from(reply.effects);
    let identity = FileIdentity {
        scope: "test".into(),
        value: "fixture".into(),
    };
    while let Some(effect) = queue.pop_front() {
        let next = match effect {
            Effect::ReadFile { token, .. } => core.report(
                Outcome::FileRead {
                    token,
                    result: Ok(FileRead {
                        bytes: Zeroizing::new(std::fs::read(file).unwrap()),
                        identity: Some(identity.clone()),
                        writable: Some(true),
                    }),
                },
                0,
            ),
            Effect::AtomicReplace { token, bytes, .. } => {
                assert!(core.claim_effect(token));
                std::fs::write(file, &*bytes).unwrap();
                core.report(
                    Outcome::FileReplaced {
                        token,
                        result: Ok(Some(identity.clone())),
                    },
                    0,
                )
            }
            _ => continue,
        };
        events.extend(next.events);
        queue.extend(next.effects);
    }
    events
}

#[test]
fn index_builds_lazily_once_per_snapshot_across_queries_and_pref_updates() {
    let bytes = encode_db(|db| {
        let bin = {
            let mut root = db.root_mut();
            let mut alpha = root.add_entry();
            alpha.set_unprotected(fields::TITLE, "中文条目");
            alpha.set_unprotected(fields::URL, "https://alpha.invalid");
            alpha.tags.push("work".into());

            let mut child = root.add_group();
            child.name = "BetaGroup".into();
            let mut beta = child.add_entry();
            beta.set_unprotected(fields::TITLE, "Beta");
            beta.tags.push("personal".into());

            let mut trash = root.add_group();
            trash.name = "Trash".into();
            trash
                .add_entry()
                .set_unprotected(fields::TITLE, "Discarded");
            trash.id()
        };
        db.meta.recyclebin_uuid = Some(bin.uuid());
    });
    let (_dir, core) = unlock_custom(&bytes);

    core.with(|state| {
        let unlocked = state.unlocked.as_ref().unwrap();
        let index = unlocked.browse_index.as_ref().expect("prebuilt index");
        assert_eq!(index.snapshot(), unlocked.snapshot);
    });

    reset_build_count();
    let start = core.workspace_start(1).unwrap();
    assert_eq!(build_count(), 0);
    let group_id = start.groups.children[0].id.clone();

    let snapshot = core.with(|state| {
        let unlocked = state.unlocked.as_ref().unwrap();
        let index = unlocked.browse_index.as_ref().expect("index built");
        assert_eq!(index.snapshot(), unlocked.snapshot);
        unlocked.snapshot
    });

    let all = core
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
    assert_eq!(all.total, 2);
    let alpha_id = all.entries[0].id.clone();

    // Repeated browse, start, remember, and favorite mutations reuse the same snapshot index.
    let _ = core.workspace_start(3).unwrap();
    let _ = core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::All,
                text: "alpha.invalid",
                order: Order::Title,
                descending: true,
                selected: Some(&alpha_id),
            },
        )
        .unwrap();
    let _ = core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::Group(group_id.clone()),
                text: "beta",
                order: Order::Created,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    let _ = core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::Tag("work".into()),
                text: "",
                order: Order::Modified,
                descending: true,
                selected: None,
            },
        )
        .unwrap();
    let _ = core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::Recycle,
                text: "",
                order: Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    core.workspace_remember(&start.session, Scope::Tag("work".into()))
        .unwrap();
    core.workspace_favorite(&start.session, &alpha_id, true)
        .unwrap();
    let fav_start = core.workspace_start(1).unwrap();
    assert_eq!(
        (fav_start.total_entries, fav_start.favorite_entries),
        (2, 1)
    );
    let fav_page = core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::Favorites,
                text: "",
                order: Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    assert_eq!(fav_page.total, 1);
    assert_eq!(fav_page.entries[0].id, alpha_id);
    core.workspace_favorite(&start.session, &alpha_id, false)
        .unwrap();
    assert_eq!(core.workspace_start(1).unwrap().favorite_entries, 0);
    let draft_groups = core.workspace_draft_groups(&start.session).unwrap();
    assert_eq!(draft_groups.len(), 2);

    assert_eq!(build_count(), 0);
    core.with(|state| {
        let unlocked = state.unlocked.as_ref().unwrap();
        assert_eq!(unlocked.snapshot, snapshot);
        assert!(unlocked.browse_index.is_some());
    });
}

#[test]
fn verified_save_clears_browse_index_and_stale_snapshot_rebuilds() {
    let bytes = encode_db(|db| {
        db.root_mut()
            .add_entry()
            .set_unprotected(fields::TITLE, "Before Save");
    });
    let (dir, core) = unlock_custom(&bytes);

    reset_build_count();
    let start = core.workspace_start(1).unwrap();
    let entry = core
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
        .unwrap()
        .entries
        .remove(0);
    assert_eq!(build_count(), 0);

    let old_snapshot = core.with(|state| {
        let unlocked = state.unlocked.as_ref().unwrap();
        assert!(unlocked.browse_index.is_some());
        unlocked.snapshot
    });

    let draft = core
        .begin_draft(&start.session, draft::Target::Existing(entry.id))
        .unwrap();
    let rev = core
        .update_draft(
            &start.session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("After Verified Save".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;
    let reply = core.request_draft_save(&start.session, &rev).unwrap();
    let events = drive_local_save(&core, &dir.path().join("fixture.kdbx"), reply);
    assert!(
        events
            .iter()
            .any(|event| matches!(event, Event::Save(save::Event::Saved { .. })))
    );

    // Verified commit immediately clears browse_index to None before any browse call.
    let saved_snapshot = core.with(|state| {
        let unlocked = state.unlocked.as_ref().unwrap();
        assert_ne!(unlocked.snapshot, old_snapshot);
        assert!(unlocked.browse_index.is_none());
        unlocked.snapshot
    });
    assert_eq!(build_count(), 0);

    let after_save = core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::All,
                text: "After Verified Save",
                order: Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    assert_eq!(after_save.total, 1);
    assert_eq!(build_count(), 1);

    // Direct unit mutation of database + snapshot without clearing browse_index still triggers rebuild.
    core.with(|state| {
        let unlocked = state.unlocked.as_mut().unwrap();
        assert_eq!(
            unlocked.browse_index.as_ref().unwrap().snapshot(),
            saved_snapshot
        );
        unlocked
            .database
            .root_mut()
            .add_entry()
            .set_unprotected(fields::TITLE, "Direct Mutation Entry");
        unlocked.snapshot += 1;
    });

    let after_mutation = core
        .workspace_browse(
            &start.session,
            Query {
                scope: &Scope::All,
                text: "Direct Mutation Entry",
                order: Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    assert_eq!(after_mutation.total, 1);
    assert_eq!(build_count(), 2);

    // Second query on same mutated snapshot does not rebuild again.
    let start_after = core.workspace_start(1).unwrap();
    assert_eq!(start_after.total_entries, 2);
    assert_eq!(build_count(), 2);
}

#[test]
fn browse_index_debug_and_search_terms_never_expose_decrypted_or_protected_secrets() {
    let bytes = encode_db(|db| {
        let mut root = db.root_mut();
        let mut group = root.add_group();
        group.name = "secret-group-sentinel".into();
        let mut entry = group.add_entry();
        entry.set_unprotected(fields::TITLE, "secret-title-sentinel");
        entry.set_unprotected(fields::USERNAME, "secret-user-sentinel");
        entry.set_unprotected(fields::URL, "https://secret-url-sentinel.invalid");
        entry.set_unprotected(fields::PASSWORD, "secret-password-sentinel");
        entry.set_unprotected(fields::NOTES, "secret-notes-sentinel");
        entry.set_unprotected("Custom", "secret-custom-sentinel");
        entry.tags.push("secret-tag-sentinel".into());

        let mut protected = group.add_entry();
        protected.set_protected(fields::TITLE, "secret-protected-title-sentinel");
        protected.set_protected(fields::USERNAME, "secret-protected-user-sentinel");
        protected.set_protected(fields::URL, "https://secret-protected-url-sentinel.invalid");
    });
    let (_dir, core) = unlock_custom(&bytes);

    let _ = core.workspace_start(1).unwrap();
    core.with(|state| {
        let unlocked = state.unlocked.as_ref().unwrap();
        let index = unlocked.browse_index.as_ref().expect("index built");
        let debug_text = format!("{index:?}");
        assert!(!debug_text.contains("secret-"));
        assert!(!debug_text.contains("sentinel"));
        assert!(!index.search_contains_for_test("secret-password-sentinel"));
        assert!(!index.search_contains_for_test("secret-notes-sentinel"));
        assert!(!index.search_contains_for_test("secret-custom-sentinel"));
        assert!(!index.search_contains_for_test("secret-protected-title-sentinel"));
        assert!(!index.search_contains_for_test("secret-protected-user-sentinel"));
        assert!(!index.search_contains_for_test("secret-protected-url-sentinel.invalid"));
        assert!(index.search_contains_for_test("secret-title-sentinel"));
        assert!(index.search_contains_for_test("secret-user-sentinel"));
        assert!(index.search_contains_for_test("secret-url-sentinel.invalid"));
    });

    let _ = core.lock();
    core.with(|state| {
        assert!(state.unlocked.is_none());
    });
}

#[test]
fn workspace_remember_and_favorite_release_state_lock_before_metadata_write() {
    use std::sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    };

    let bytes = encode_db(|db| {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Alpha");
        entry.tags.push("work".into());
    });
    let (_dir, core) = unlock_custom(&bytes);
    let core = Arc::new(core);
    let start = core.workspace_start(1).unwrap();
    let entry_id = core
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
        .unwrap()
        .entries
        .remove(0)
        .id;

    let observed_unlocked = Arc::new(AtomicUsize::new(0));
    let observed_clone = Arc::clone(&observed_unlocked);
    let core_for_hook = Arc::clone(&core);
    let session_for_hook = start.session.clone();
    core.local_data
        .get()
        .unwrap()
        .workspace
        .set_update_hook(Some(Box::new(move || {
            assert!(
                core_for_hook.state.try_lock().is_ok(),
                "Core::state mutex must be released before WorkspaceMetadata::update writes JSON"
            );
            assert!(
                core_for_hook
                    .local_data
                    .get()
                    .unwrap()
                    .workspace
                    .libraries
                    .try_lock()
                    .is_ok(),
                "WorkspaceMetadata::libraries mutex must be released before write_json"
            );
            let page = core_for_hook
                .workspace_browse(
                    &session_for_hook,
                    Query {
                        scope: &Scope::All,
                        text: "",
                        order: Order::Title,
                        descending: false,
                        selected: None,
                    },
                )
                .expect("workspace_browse must not block while metadata write is in flight");
            assert!(page.total == 1);
            observed_clone.fetch_add(1, Ordering::SeqCst);
        })));

    core.workspace_remember(&start.session, Scope::Tag("work".into()))
        .unwrap();
    core.workspace_favorite(&start.session, &entry_id, true)
        .unwrap();
    assert!(observed_unlocked.load(Ordering::SeqCst) == 2);

    core.local_data
        .get()
        .unwrap()
        .workspace
        .set_update_hook(None);
    let reloaded = core.workspace_start(1).unwrap();
    assert!(reloaded.scope == Scope::Tag("work".into()));
    assert!(reloaded.favorite_entries == 1);
}

#[test]
fn workspace_metadata_read_does_not_block_while_update_is_in_flight() {
    use std::sync::{Arc, mpsc};
    use std::time::Duration;

    let dir = tempfile::tempdir().unwrap();
    let store = Arc::new(WorkspaceMetadata::load(dir.path().to_owned()));
    store
        .update("vault-1", |lib| {
            lib.scope = Scope::All;
        })
        .unwrap();

    let (entered_tx, entered_rx) = mpsc::sync_channel::<()>(1);
    let (release_tx, release_rx) = mpsc::sync_channel::<()>(1);
    let writer_store = Arc::clone(&store);
    let writer = std::thread::spawn(move || {
        writer_store.update("vault-1", |lib| {
            lib.scope = Scope::Favorites;
            entered_tx.send(()).unwrap();
            let _ = release_rx.recv_timeout(Duration::from_secs(2));
        })
    });

    entered_rx
        .recv_timeout(Duration::from_secs(2))
        .expect("writer must enter change closure");

    let (read_tx, read_rx) = mpsc::sync_channel::<Library>(1);
    let reader_store = Arc::clone(&store);
    let reader = std::thread::spawn(move || {
        let _ = read_tx.send(reader_store.read("vault-1"));
    });
    let during_update = read_rx.recv_timeout(Duration::from_secs(1));

    let _ = release_tx.send(());
    writer.join().unwrap().unwrap();
    let _ = reader.join();

    let during_snapshot = during_update.expect("metadata read must not block while update runs");
    assert!(during_snapshot.scope == Scope::All);
    assert!(store.read("vault-1").scope == Scope::Favorites);
}

#[test]
fn workspace_metadata_failed_write_keeps_previous_snapshot() {
    let dir = tempfile::tempdir().unwrap();
    let store = WorkspaceMetadata::load(dir.path().to_owned());
    store
        .update("vault-1", |lib| {
            lib.scope = Scope::Tag("initial".into());
            lib.favorites.insert("entry-0".into());
        })
        .unwrap();

    let json_path = dir.path().join("workspace.json");
    std::fs::remove_file(&json_path).unwrap();
    std::fs::create_dir_all(json_path.join("blocker")).unwrap();

    let failed = store.update("vault-1", |lib| {
        lib.scope = Scope::Favorites;
        lib.favorites.insert("entry-1".into());
    });
    assert!(matches!(failed, Err(OpenError::Io)));

    let preserved = store.read("vault-1");
    assert!(preserved.scope == Scope::Tag("initial".into()));
    assert!(preserved.favorites.len() == 1 && preserved.favorites.contains("entry-0"));
}

#[test]
fn workspace_metadata_concurrent_updates_serialize_without_losing_writes() {
    use std::sync::{Arc, mpsc};
    use std::time::Duration;

    let dir = tempfile::tempdir().unwrap();
    let store = Arc::new(WorkspaceMetadata::load(dir.path().to_owned()));

    let (t1_entered_tx, t1_entered_rx) = mpsc::sync_channel::<()>(1);
    let (t1_release_tx, t1_release_rx) = mpsc::sync_channel::<()>(1);
    let store1 = Arc::clone(&store);
    let t1 = std::thread::spawn(move || {
        store1.update("vault-1", |lib| {
            lib.scope = Scope::Favorites;
            t1_entered_tx.send(()).unwrap();
            let _ = t1_release_rx.recv_timeout(Duration::from_secs(2));
        })
    });

    t1_entered_rx
        .recv_timeout(Duration::from_secs(2))
        .expect("writer 1 must hold write lock");

    let (t2_started_tx, t2_started_rx) = mpsc::sync_channel::<()>(1);
    let (t2_done_tx, t2_done_rx) = mpsc::sync_channel::<Result<(), OpenError>>(1);
    let store2 = Arc::clone(&store);
    let t2 = std::thread::spawn(move || {
        t2_started_tx.send(()).unwrap();
        let res = store2.update("vault-1", |lib| {
            lib.favorites.insert("entry-1".into());
        });
        let _ = t2_done_tx.send(res);
    });

    t2_started_rx
        .recv_timeout(Duration::from_secs(2))
        .expect("writer 2 must start");
    assert!(
        t2_done_rx.try_recv().is_err(),
        "writer 2 must wait while writer 1 holds write lock"
    );

    let _ = t1_release_tx.send(());
    t1.join().unwrap().unwrap();
    t2_done_rx
        .recv_timeout(Duration::from_secs(2))
        .expect("writer 2 must finish after writer 1 releases")
        .unwrap();
    t2.join().unwrap();

    let in_memory = store.read("vault-1");
    assert!(in_memory.scope == Scope::Favorites);
    assert!(in_memory.favorites.contains("entry-1"));

    let reloaded = WorkspaceMetadata::load(dir.path().to_owned()).read("vault-1");
    assert!(reloaded.scope == Scope::Favorites);
    assert!(reloaded.favorites.contains("entry-1"));
}
