//! 假平台跑通阶段 1 全部产品流程：选库、检查、最近列表、解锁、浏览、
//! 显示与复制、剪贴板清除、空闲锁定、手动锁定。只用合成库与合成凭据。

use std::sync::atomic::{AtomicU32, Ordering};

use keelune_core::{Core, Event, LockReason, OpenError, ReadError};
use keelune_platform::{CAPABILITIES, FakePlatform, Platform, drive};
use keepass::db::fields;
use keepass::{Database, DatabaseKey, config::KdfConfig};

const PASSWORD: &str = "synthetic-fixture-only";
const SENTINEL: &str = "SYNTHETIC_SENTINEL";

fn synthetic_vault() -> Vec<u8> {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut e = root.add_entry();
        e.set_unprotected(fields::TITLE, "Synthetic mail");
        e.set_unprotected(fields::USERNAME, "synthetic-user");
        e.set_protected(fields::PASSWORD, SENTINEL);
        let mut g = root.add_group();
        g.name = "Work".into();
        g.add_entry()
            .set_unprotected(fields::TITLE, "Synthetic VPN");
    }
    let mut out = vec![];
    db.save(&mut out, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    out
}

fn app_dir() -> std::path::PathBuf {
    static N: AtomicU32 = AtomicU32::new(0);
    let d = std::env::temp_dir().join(format!(
        "keelune-flow-{}-{}",
        std::process::id(),
        N.fetch_add(1, Ordering::Relaxed)
    ));
    let _ = std::fs::remove_dir_all(&d);
    d
}

fn open(core: &Core, p: &mut FakePlatform, path: &str) -> (String, Vec<Event>) {
    p.next_pick = Some(path.to_owned());
    let picked = p.pick_open_file(&["kdbx"]).expect("picked");
    let (events, _) = drive(
        core,
        p,
        core.inspect_file(&picked.reference, &picked.path),
        0,
    );
    (picked.reference, events)
}

fn setup() -> (Core, FakePlatform) {
    let core = Core::new();
    assert!(!core.init(app_dir()));
    let mut p = FakePlatform::default();
    p.files.insert("/syn/a.kdbx".into(), synthetic_vault());
    p.files
        .insert("/syn/not.kdbx".into(), b"plain text, not kdbx".to_vec());
    (core, p)
}

#[test]
fn capability_list_matches_trait_and_swift_channel() {
    let swift = include_str!("../../../app/macos/Runner/MainFlutterWindow.swift");
    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    for name in CAPABILITIES {
        assert!(
            swift.contains(&format!("case \"{name}\"")),
            "Swift lacks {name}"
        );
        assert!(dart.contains(&format!("'{name}'")), "Dart lacks {name}");
    }
    // 豁免（architecture.md「例外只能登记…并写明原因」）：系统 API 名，不是产品概念。
    // - withEntrypoint：FlutterEngine.run(withEntrypoint:)，附加窗口启动 Dart 入口所必需。
    //   退出计划：无，属 Flutter macOS 嵌入 API。
    let swift = swift.replace("withEntrypoint", "");
    for banned in ["vault", "unlock", "entry", "epoch", "generation", "session"] {
        assert!(
            !swift.to_lowercase().contains(banned),
            "Swift mentions {banned}"
        );
    }
}

#[test]
fn open_unlock_browse_copy_lock() {
    let (core, mut p) = setup();
    let (reference, events) = open(&core, &mut p, "/syn/a.kdbx");
    assert_eq!(events, vec![Event::Inspected(1)]);
    assert_eq!(core.recent_vaults()[0].file_name, "a.kdbx");

    let (events, _) = drive(&core, &mut p, core.unlock(&reference, "wrong").unwrap(), 0);
    assert_eq!(
        events,
        vec![Event::UnlockFailed(OpenError::Read(
            ReadError::WrongPassword
        ))]
    );
    let (events, wake) = drive(&core, &mut p, core.unlock(&reference, PASSWORD).unwrap(), 0);
    assert_eq!(events, vec![Event::Unlocked]);
    assert!(wake.is_some());

    let root = core.list_groups().unwrap();
    assert_eq!(root.children.len(), 1);
    assert_eq!(root.children[0].name, "Work");
    assert_eq!(core.list_entries(None).unwrap().len(), 2);
    let work = core.list_entries(Some(&root.children[0].id)).unwrap();
    assert_eq!(work[0].title.as_deref(), Some("Synthetic VPN"));

    let mail = core
        .list_entries(Some(&root.id))
        .unwrap()
        .into_iter()
        .find(|e| e.title.as_deref() == Some("Synthetic mail"))
        .unwrap();
    let detail = core.get_entry(&mail.id).unwrap();
    let pw = detail
        .fields
        .iter()
        .find(|f| f.key == fields::PASSWORD)
        .unwrap();
    assert!(pw.protected && pw.value.is_none());
    assert_eq!(
        core.reveal_field(&mail.id, fields::PASSWORD)
            .unwrap()
            .as_str(),
        SENTINEL
    );

    drive(
        &core,
        &mut p,
        core.copy_field(&mail.id, fields::PASSWORD).unwrap(),
        0,
    );
    assert_eq!(p.clipboard_text(), Some(SENTINEL));

    let (events, _) = drive(&core, &mut p, core.lock(), 0);
    assert_eq!(events, vec![Event::Locked(LockReason::Manual)]);
    assert_eq!(p.clipboard_text(), None, "lock clears own clipboard copy");
    assert!(core.list_groups().is_err(), "locked: list_groups rejected");
    assert!(
        core.list_entries(None).is_err(),
        "locked: list_entries rejected"
    );
    assert!(
        core.get_entry(&mail.id).is_err(),
        "locked: get_entry rejected"
    );
    assert!(
        core.reveal_field(&mail.id, fields::PASSWORD).is_err(),
        "locked: reveal_field rejected"
    );
    assert!(
        core.copy_field(&mail.id, fields::PASSWORD).is_err(),
        "locked: copy_field rejected"
    );
    assert_eq!(p.clipboard_text(), None, "locked: clipboard untouched");
    assert!(p.released.is_empty(), "recent reference stays held");
}

#[test]
fn clipboard_and_idle_deadlines_follow_rust() {
    let (core, mut p) = setup();
    let (reference, _) = open(&core, &mut p, "/syn/a.kdbx");
    drive(&core, &mut p, core.unlock(&reference, PASSWORD).unwrap(), 0);
    core.configure(60_000, 1_000);
    let id = core.list_entries(None).unwrap()[0].id.clone();
    let (_, wake) = drive(
        &core,
        &mut p,
        core.copy_field(&id, fields::TITLE).unwrap(),
        0,
    );
    assert_eq!(wake, Some(1_000));
    assert!(p.clipboard_text().is_some());
    // 宿主被唤醒：剪贴板到期清除，库仍解锁。
    let (events, _) = drive(
        &core,
        &mut p,
        core.report(keelune_core::Outcome::Woke, 1_000),
        1_000,
    );
    assert!(events.contains(&Event::ClipboardCleared));
    assert_eq!(p.clipboard_text(), None);
    assert!(core.list_groups().is_ok());
    // 用户复制别的内容后，Rust 不清除别人的剪贴板。
    p.clipboard_write("user text");
    let (events, _) = drive(
        &core,
        &mut p,
        core.report(keelune_core::Outcome::Woke, 10_000_000),
        10_000_000,
    );
    assert!(events.contains(&Event::Locked(LockReason::Idle)));
    assert_eq!(p.clipboard_text(), Some("user text"));
}

#[test]
fn rejected_file_is_released_and_never_listed() {
    let (core, mut p) = setup();
    let (reference, events) = open(&core, &mut p, "/syn/not.kdbx");
    assert_eq!(
        events,
        vec![Event::InspectFailed(OpenError::Read(ReadError::NotKdbx))]
    );
    assert!(p.released.contains(&reference));
    assert!(core.recent_vaults().is_empty());
}

#[test]
fn recent_list_caps_at_five_and_releases_evicted_and_forgotten() {
    let (core, mut p) = setup();
    let mut refs = vec![];
    for i in 0..6 {
        let path = format!("/syn/v{i}.kdbx");
        p.files.insert(path.clone(), synthetic_vault());
        refs.push(open(&core, &mut p, &path).0);
    }
    assert_eq!(core.recent_vaults().len(), 5);
    assert!(p.released.contains(&refs[0]));
    assert!(!p.references.contains_key(&refs[0]));
    drive(&core, &mut p, core.forget_recent(&refs[3]), 0);
    assert!(p.released.contains(&refs[3]));
    assert_eq!(core.recent_vaults().len(), 4);
}

#[test]
fn reveal_recent_shows_listed_file_only() {
    let (core, mut p) = setup();
    p.files.insert("/syn/a.kdbx".into(), synthetic_vault());
    let (reference, _) = open(&core, &mut p, "/syn/a.kdbx");
    drive(&core, &mut p, core.reveal_recent(&reference), 0);
    assert_eq!(p.revealed, vec!["/syn/a.kdbx".to_owned()]);
    drive(&core, &mut p, core.reveal_recent("not-listed"), 0);
    assert_eq!(p.revealed.len(), 1);
}

#[test]
fn screen_lock_and_sleep_lock_by_setting_and_clear_clipboard() {
    use keelune_core::SystemEvent;
    let (core, mut p) = setup();
    let (reference, _) = open(&core, &mut p, "/syn/a.kdbx");
    let unlock = |core: &Core, p: &mut FakePlatform| {
        drive(core, p, core.unlock(&reference, PASSWORD).unwrap(), 0);
    };
    unlock(&core, &mut p);
    let id = core.list_entries(None).unwrap()[0].id.clone();
    drive(
        &core,
        &mut p,
        core.copy_field(&id, fields::TITLE).unwrap(),
        0,
    );
    let (events, _) = drive(
        &core,
        &mut p,
        core.system_event(SystemEvent::AppDeactivated),
        0,
    );
    assert!(events.is_empty());
    let (events, _) = drive(
        &core,
        &mut p,
        core.system_event(SystemEvent::ScreenLocked),
        0,
    );
    assert_eq!(events, vec![Event::Locked(LockReason::ScreenLocked)]);
    assert_eq!(p.clipboard_text(), None);

    unlock(&core, &mut p);
    let (events, _) = drive(&core, &mut p, core.system_event(SystemEvent::WillSleep), 0);
    assert_eq!(events, vec![Event::Locked(LockReason::Sleep)]);

    core.set_lock_on_system(false);
    unlock(&core, &mut p);
    let (events, _) = drive(
        &core,
        &mut p,
        core.system_event(SystemEvent::ScreenLocked),
        0,
    );
    assert!(events.is_empty());
    assert!(core.list_groups().is_ok());
}

#[test]
fn reopening_same_file_replaces_record_and_releases_old_reference() {
    let (core, mut p) = setup();
    let (first, _) = open(&core, &mut p, "/syn/a.kdbx");
    let (second, _) = open(&core, &mut p, "/syn/a.kdbx");
    assert_ne!(first, second);
    let list = core.recent_vaults();
    assert_eq!(list.len(), 1);
    assert_eq!(list[0].reference, second);
    assert!(p.released.contains(&first));
}

#[test]
fn missing_file_marks_recent_unavailable_and_lock_revokes_in_flight_unlock() {
    let (core, mut p) = setup();
    let (reference, _) = open(&core, &mut p, "/syn/a.kdbx");
    let bytes = p.files.remove("/syn/a.kdbx").unwrap();
    let (events, _) = drive(&core, &mut p, core.unlock(&reference, PASSWORD).unwrap(), 0);
    assert_eq!(events, vec![Event::UnlockFailed(OpenError::NotFound)]);
    assert!(core.recent_vaults()[0].unavailable);
    p.files.insert("/syn/a.kdbx".into(), bytes);

    // 在途解锁被 lock 撤销：迟到的读结果不解锁。
    let pending = core.unlock(&reference, PASSWORD).unwrap();
    core.lock();
    let (events, _) = drive(&core, &mut p, pending, 0);
    assert!(events.is_empty());
    assert!(core.list_groups().is_err());

    let (events, _) = drive(&core, &mut p, core.unlock(&reference, PASSWORD).unwrap(), 0);
    assert_eq!(events, vec![Event::Unlocked]);
    assert!(!core.recent_vaults()[0].unavailable);
}

#[test]
fn create_writes_file_lists_it_and_unlocks_with_same_password() {
    let (core, mut p) = setup();
    p.next_pick = Some("/synthetic/New.kdbx".into());
    let picked = p.pick_save_file("New.kdbx").unwrap();
    let reply = core.create_vault(&picked.reference, &picked.path, "New", PASSWORD);
    let (events, _) = drive(&core, &mut p, reply, 0);
    assert_eq!(events, vec![Event::Created]);
    assert!(p.files.contains_key("/synthetic/New.kdbx"));
    let recent = core.recent_vaults();
    assert_eq!(recent[0].display_name.as_deref(), Some("New"));
    let reply = core.unlock(&picked.reference, PASSWORD).unwrap();
    let (events, _) = drive(&core, &mut p, reply, 0);
    assert_eq!(events, vec![Event::Unlocked]);
}

#[test]
fn create_write_failure_leaves_no_file_and_no_recent() {
    let (core, mut p) = setup();
    p.next_pick = Some("/synthetic/New.kdbx".into());
    let picked = p.pick_save_file("New.kdbx").unwrap();
    p.fail_writes = true;
    let reply = core.create_vault(&picked.reference, &picked.path, "New", PASSWORD);
    let (events, _) = drive(&core, &mut p, reply, 0);
    assert_eq!(
        events,
        vec![Event::CreateFailed(OpenError::PermissionDenied)]
    );
    assert!(!p.files.contains_key("/synthetic/New.kdbx"));
    assert!(core.recent_vaults().is_empty());
}

#[test]
fn read_only_file_is_marked_in_recent_and_still_unlocks() {
    let (core, mut p) = setup();
    p.read_only.insert("/syn/a.kdbx".into());
    p.next_pick = Some("/syn/a.kdbx".into());
    let picked = p.pick_open_file(&["kdbx"]).expect("picked");
    assert!(!picked.writable);
    drive(
        &core,
        &mut p,
        core.inspect_file_with(&picked.reference, &picked.path, picked.writable),
        0,
    );
    let recent = core.recent_vaults();
    assert!(recent[0].read_only);
    assert!(core.unlock(&picked.reference, PASSWORD).is_ok());
}

#[test]
fn unavailable_recent_can_be_retried_after_file_returns() {
    let (core, mut p) = setup();
    let (reference, _) = open(&core, &mut p, "/syn/a.kdbx");
    let bytes = p.files.remove("/syn/a.kdbx").unwrap();
    let (events, _) = drive(&core, &mut p, core.retry_recent(&reference), 0);
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::InspectFailed(OpenError::NotFound)))
    );
    assert!(core.recent_vaults()[0].unavailable);
    p.files.insert("/syn/a.kdbx".into(), bytes);
    drive(&core, &mut p, core.retry_recent(&reference), 0);
    assert!(!core.recent_vaults()[0].unavailable);
    assert!(core.unlock(&reference, PASSWORD).is_ok());
}

#[test]
fn startup_restore_reads_preselected_vault_then_unlocks() {
    let dir = app_dir();
    let (core, mut p) = {
        let core = Core::new();
        assert!(!core.init(dir.clone()));
        let mut p = FakePlatform::default();
        p.files.insert("/syn/a.kdbx".into(), synthetic_vault());
        (core, p)
    };
    let (reference, _) = open(&core, &mut p, "/syn/a.kdbx");
    // 重启：同一目录，新 Core。
    let core = Core::new();
    assert!(!core.init(dir));
    assert_eq!(
        core.startup_selection().as_deref(),
        Some(reference.as_str())
    );
    let (events, _) = drive(&core, &mut p, core.restore_startup(), 0);
    assert!(events.iter().any(|e| matches!(e, Event::Inspected(_))));
    assert!(core.unlock(&reference, PASSWORD).is_ok());
}
