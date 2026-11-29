//! 假平台跑通阶段 1 全部产品流程：选库、检查、最近列表、解锁、浏览、
//! 显示与复制、剪贴板清除、空闲锁定、手动锁定。只用合成库与合成凭据。

mod support;
use keelune_core::workspace::Scope;
use keelune_core::{
    AccessIntent, AccessIssueKind, AccessPhase, ClipboardTimeout, Event, IdleTimeout, LockReason,
    OpenError, ReadError, SystemEvent, Zeroizing,
};
use keelune_platform::{CAPABILITIES, Platform, drive};
use keepass::db::fields;
use support::entries;
use support::{Fixture, PASSWORD, SENTINEL, synthetic_vault};

#[test]
fn capability_list_matches_trait_and_swift_channel() {
    let swift = include_str!("../../../app/macos/Runner/MainFlutterWindow.swift");
    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    let swift_cases = swift
        .lines()
        .filter_map(|line| line.trim().strip_prefix("case "))
        .filter_map(|line| line.split_once(':').map(|(patterns, _)| patterns))
        .flat_map(|patterns| patterns.split(',').map(str::trim))
        .collect::<std::collections::HashSet<_>>();
    for name in CAPABILITIES {
        assert!(
            swift_cases.contains(format!("\"{name}\"").as_str()),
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
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    assert_eq!(f.core.access_view().recent[0].file_name, "a.kdbx");
    f.unlock(&id, "incorrect");
    assert_eq!(
        f.core.access_view().issue.unwrap().kind,
        AccessIssueKind::Password(OpenError::Read(ReadError::WrongPassword))
    );
    let (_, wake) = f.unlock(&id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    assert!(wake.is_some());
    let core = &f.core;
    let mut p = f.platform;

    let start = core.workspace_start(3).unwrap();
    let session = start.session;
    let root = start.groups;
    assert_eq!(root.children.len(), 1);
    assert_eq!(root.children[0].name, "Work");
    assert_eq!(entries(core, &session, &Scope::All).unwrap().len(), 2);
    let work = entries(core, &session, &Scope::Group(root.children[0].id.clone())).unwrap();
    assert_eq!(work[0].title.as_deref(), Some("Synthetic VPN"));

    let mail = entries(core, &session, &Scope::Group(root.id))
        .unwrap()
        .into_iter()
        .find(|e| e.title.as_deref() == Some("Synthetic mail"))
        .unwrap();
    let detail = core.workspace_entry(&session, &mail.id).unwrap();
    let pw = detail
        .fields
        .iter()
        .find(|f| f.key == fields::PASSWORD)
        .unwrap();
    assert!(pw.protected && pw.value.is_none());
    assert_eq!(
        core.workspace_reveal(&session, &mail.id, fields::PASSWORD, 0)
            .unwrap()
            .0
            .as_str(),
        SENTINEL
    );

    drive(
        core,
        &mut p,
        core.workspace_copy(&session, &mail.id, fields::PASSWORD)
            .unwrap(),
        0,
    );
    assert_eq!(p.clipboard_text(), Some(SENTINEL));

    let (events, _) = drive(core, &mut p, core.lock(), 0);
    assert_eq!(events, vec![Event::Locked(LockReason::Manual)]);
    assert_eq!(p.clipboard_text(), None, "lock clears own clipboard copy");
    assert!(
        core.workspace_start(3).is_err(),
        "locked: list_groups rejected"
    );
    assert!(
        entries(core, &session, &Scope::All).is_err(),
        "locked: list_entries rejected"
    );
    assert!(
        core.workspace_entry(&session, &mail.id).is_err(),
        "locked: get_entry rejected"
    );
    assert!(
        core.workspace_reveal(&session, &mail.id, fields::PASSWORD, 0)
            .is_err(),
        "locked: reveal_field rejected"
    );
    assert!(
        core.workspace_copy(&session, &mail.id, fields::PASSWORD)
            .is_err(),
        "locked: copy_field rejected"
    );
    assert_eq!(p.clipboard_text(), None, "locked: clipboard untouched");
    assert!(p.released.is_empty(), "recent reference stays held");
}

#[test]
fn clipboard_and_idle_deadlines_follow_rust() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    f.core.set_idle_timeout(IdleTimeout::OneMinute);
    f.core
        .set_clipboard_timeout(ClipboardTimeout::FifteenSeconds);
    f.run(f.core.reschedule_settings_timers());
    let core = &f.core;
    let mut p = f.platform;
    let session = core.workspace_start(3).unwrap().session;
    let id = entries(core, &session, &Scope::All).unwrap()[0].id.clone();
    let (_, wake) = drive(
        core,
        &mut p,
        core.workspace_copy(&session, &id, fields::TITLE).unwrap(),
        0,
    );
    assert_eq!(wake, Some(15_000));
    assert!(p.clipboard_text().is_some());
    // 宿主被唤醒：剪贴板到期清除，库仍解锁。
    let (events, _) = drive(
        core,
        &mut p,
        core.report(keelune_core::Outcome::Woke, 15_000),
        15_000,
    );
    assert!(events.contains(&Event::ClipboardCleared));
    assert_eq!(p.clipboard_text(), None);
    assert!(core.workspace_start(3).is_ok());
    // 用户复制别的内容后，Rust 不清除别人的剪贴板。
    p.clipboard_write("user text");
    let (events, _) = drive(
        core,
        &mut p,
        core.report(keelune_core::Outcome::Woke, 10_000_000),
        10_000_000,
    );
    assert!(events.contains(&Event::Locked(LockReason::Idle)));
    assert_eq!(p.clipboard_text(), Some("user text"));
}

#[test]
fn rejected_file_is_released_and_never_listed() {
    let mut f = Fixture::new();
    f.select("/syn/not.kdbx");
    assert_eq!(
        f.core.access_view().issue.unwrap().kind,
        AccessIssueKind::Open(OpenError::Read(ReadError::NotKdbx))
    );
    assert_eq!(f.platform.released.len(), 1);
    assert!(f.platform.references.is_empty());
    assert!(f.core.access_view().recent.is_empty());
}

#[test]
fn recent_list_caps_at_five_and_releases_evicted_and_forgotten() {
    let mut f = Fixture::new();
    let mut ids = Vec::new();
    for n in 0..6 {
        let path = format!("/syn/v{n}.kdbx");
        f.platform.files.insert(path.clone(), synthetic_vault());
        ids.push(f.open(&path));
    }
    assert_eq!(f.core.access_view().recent.len(), 5);
    assert!(f.platform.references.values().all(|p| p != "/syn/v0.kdbx"));
    f.run(
        f.core
            .submit_access(AccessIntent::ForgetRecent(ids[3].clone())),
    );
    assert_eq!(f.platform.references.len(), 4);
    assert!(f.platform.references.values().all(|p| p != "/syn/v3.kdbx"));
    assert_eq!(f.core.access_view().recent.len(), 4);
}

#[test]
fn reveal_recent_shows_listed_file_only() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    for id in [id, "not-listed".into()] {
        f.run(f.core.submit_access(AccessIntent::RevealRecent(id)));
    }
    assert_eq!(f.platform.revealed, vec!["/syn/a.kdbx"]);
}

#[test]
fn screen_lock_and_sleep_lock_by_setting_and_clear_clipboard() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    for (event, reason) in [
        (SystemEvent::ScreenLocked, LockReason::ScreenLocked),
        (SystemEvent::WillSleep, LockReason::Sleep),
    ] {
        f.unlock(&id, PASSWORD);
        let session = f.core.workspace_start(3).unwrap().session;
        let entry = entries(&f.core, &session, &Scope::All).unwrap()[0]
            .id
            .clone();
        f.run(
            f.core
                .workspace_copy(&session, &entry, fields::TITLE)
                .unwrap(),
        );
        f.run(f.core.system_event(SystemEvent::AppDeactivated));
        assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
        let (events, _) = f.run(f.core.system_event(event));
        assert!(events.contains(&Event::Locked(reason)));
        assert!(f.platform.clipboard_text().is_none());
    }
    f.core.set_lock_on_screen_sleep(false);
    f.unlock(&id, PASSWORD);
    f.run(f.core.system_event(SystemEvent::ScreenLocked));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn reopening_same_file_retains_id_and_releases_first_reference() {
    let mut f = Fixture::new();
    let first = f.open("/syn/a.kdbx");
    let binding = f.platform.references.keys().next().unwrap().clone();
    assert_eq!(first, f.open("/syn/a.kdbx"));
    assert_eq!(f.core.access_view().recent.len(), 1);
    assert!(f.platform.released.contains(&binding));
}

#[test]
fn missing_file_marks_recent_unavailable_and_lock_revokes_in_flight_unlock() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    let bytes = f.platform.files.remove("/syn/a.kdbx").unwrap();
    f.unlock(&id, PASSWORD);
    assert!(
        f.core
            .access_view()
            .target
            .unwrap()
            .unavailable_reason
            .is_some()
    );
    f.platform.files.insert("/syn/a.kdbx".into(), bytes);
    f.run(f.core.submit_access(AccessIntent::Retry(id.clone())));
    let pending = f.core.submit_access(AccessIntent::UnlockWithPassword {
        id: id.clone(),
        secret: Zeroizing::new(PASSWORD.into()),
    });
    f.run(f.core.lock());
    f.run(pending);
    assert!(f.core.workspace_start(3).is_err());
    f.unlock(&id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn create_writes_file_lists_it_and_unlocks_with_same_password() {
    let mut f = Fixture::new();
    f.platform.next_pick = Some("/synthetic/New.kdbx".into());
    let pick = f.platform.pick_save_file("New.kdbx").unwrap();
    let (events, _) = f.run(
        f.core
            .create_vault(&pick.reference, &pick.path, "New", PASSWORD),
    );
    assert!(events.contains(&Event::Created));
    assert!(f.platform.files.contains_key("/synthetic/New.kdbx"));
    let target = f.core.access_view().target.unwrap();
    assert_eq!(target.display_name.as_deref(), Some("New"));
    f.unlock(&target.id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn create_write_failure_leaves_no_file_and_no_recent() {
    let mut f = Fixture::new();
    f.platform.next_pick = Some("/synthetic/New.kdbx".into());
    let pick = f.platform.pick_save_file("New.kdbx").unwrap();
    f.platform.fail_writes = true;
    let (events, _) = f.run(
        f.core
            .create_vault(&pick.reference, &pick.path, "New", PASSWORD),
    );
    assert!(events.contains(&Event::CreateFailed(OpenError::PermissionDenied)));
    assert!(!f.platform.files.contains_key("/synthetic/New.kdbx"));
    assert!(f.core.access_view().recent.is_empty());
}

#[test]
fn read_only_file_is_marked_in_recent_and_still_unlocks() {
    let mut f = Fixture::new();
    f.platform.read_only.insert("/syn/a.kdbx".into());
    let id = f.open("/syn/a.kdbx");
    assert!(f.core.access_view().target.unwrap().read_only);
    f.unlock(&id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn startup_restore_reads_preselected_vault_then_unlocks() {
    let mut f = Fixture::new();
    let id = f.open("/syn/a.kdbx");
    f.restart();
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert_eq!(f.core.access_view().target.unwrap().id, id);
    f.unlock(&id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[path = "flow/workspace.rs"]
mod workspace;
