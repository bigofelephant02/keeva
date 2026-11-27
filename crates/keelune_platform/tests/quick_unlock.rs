//! 假平台跑通快速解锁（§2.5）：开启、Touch ID 解锁、取消、指纹变更失效、
//! 重新选择同一文件、关闭、启动清理孤立条目。只用合成库与合成凭据。

use std::sync::atomic::{AtomicU32, Ordering};

use keelune_core::{Core, Event, KeychainError, QuickUnlockError};
use keelune_platform::{FakePlatform, Platform, drive};
use keepass::db::fields;
use keepass::{Database, DatabaseKey, config::KdfConfig};

const FIXTURE_KEY: &str = "synthetic-fixture-only";
const SENTINEL: &str = "SYNTHETIC_SENTINEL";

fn synthetic_vault() -> Vec<u8> {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.root_mut()
        .add_entry()
        .set_protected(fields::PASSWORD, SENTINEL);
    let mut out = vec![];
    db.save(&mut out, DatabaseKey::new().with_password(FIXTURE_KEY))
        .unwrap();
    out
}

fn setup() -> (Core, FakePlatform) {
    static N: AtomicU32 = AtomicU32::new(0);
    let dir = std::env::temp_dir().join(format!(
        "keelune-quick-{}-{}",
        std::process::id(),
        N.fetch_add(1, Ordering::Relaxed)
    ));
    let _ = std::fs::remove_dir_all(&dir);
    let core = Core::new();
    assert!(!core.init(dir));
    let mut p = FakePlatform::default();
    p.files.insert("/syn/a.kdbx".into(), synthetic_vault());
    (core, p)
}

fn open(core: &Core, p: &mut FakePlatform) -> String {
    p.next_pick = Some("/syn/a.kdbx".into());
    let picked = p.pick_open_file(&["kdbx"]).expect("picked");
    drive(
        core,
        p,
        core.inspect_file(&picked.reference, &picked.path),
        0,
    );
    picked.reference
}

/// 选库、主密码解锁、开启快速解锁、锁定。返回 reference。
fn enrolled(core: &Core, p: &mut FakePlatform) -> String {
    let reference = open(core, p);
    let (events, _) = drive(core, p, core.unlock(&reference, FIXTURE_KEY).unwrap(), 0);
    assert!(events.contains(&Event::Unlocked));
    assert!(!core.quick_unlock_configured(&reference));
    let (events, _) = drive(core, p, core.enable_quick_unlock(0), 0);
    assert_eq!(events, vec![Event::QuickUnlockEnabled]);
    assert!(core.quick_unlock_configured(&reference));
    assert_eq!(p.keychain.len(), 1);
    drive(core, p, core.lock(), 0);
    reference
}

fn sentinel_visible(core: &Core) -> bool {
    core.with_database(|db| {
        db.root()
            .entries()
            .any(|e| e.get(fields::PASSWORD) == Some(SENTINEL))
    })
    .unwrap_or(false)
}

#[test]
fn quick_unlock_opens_vault_without_master_key() {
    let (core, mut p) = setup();
    let reference = enrolled(&core, &mut p);
    // Keychain 里不含主密码明文。
    let stored = p.keychain.values().next().unwrap().clone();
    assert!(
        !stored
            .windows(FIXTURE_KEY.len())
            .any(|w| w == FIXTURE_KEY.as_bytes())
    );
    let (events, _) = drive(&core, &mut p, core.quick_unlock(&reference), 0);
    assert!(events.contains(&Event::Unlocked), "{events:?}");
    assert!(sentinel_visible(&core));
}

#[test]
fn cancel_keeps_enrollment() {
    let (core, mut p) = setup();
    let reference = enrolled(&core, &mut p);
    p.next_auth_error = Some(KeychainError::Cancelled);
    let (events, _) = drive(&core, &mut p, core.quick_unlock(&reference), 0);
    assert_eq!(
        events,
        vec![Event::QuickUnlockFailed(QuickUnlockError::Keychain(
            KeychainError::Cancelled
        ))]
    );
    assert!(!core.status().is_some_and(|s| s.unlocked));
    assert!(core.quick_unlock_configured(&reference));
    assert_eq!(p.keychain.len(), 1);
}

#[test]
fn biometry_change_invalidates_enrollment() {
    let (core, mut p) = setup();
    let reference = enrolled(&core, &mut p);
    p.change_biometry();
    let (events, _) = drive(&core, &mut p, core.quick_unlock(&reference), 0);
    assert!(events.contains(&Event::QuickUnlockFailed(QuickUnlockError::Invalidated)));
    assert!(events.contains(&Event::QuickUnlockDisabled));
    assert!(!core.quick_unlock_configured(&reference));
    // 主密码入口不受影响。
    let (events, _) = drive(
        &core,
        &mut p,
        core.unlock(&reference, FIXTURE_KEY).unwrap(),
        0,
    );
    assert!(events.contains(&Event::Unlocked));
}

#[test]
fn reopening_same_file_keeps_enrollment() {
    let (core, mut p) = setup();
    enrolled(&core, &mut p);
    let reference = open(&core, &mut p);
    assert!(core.quick_unlock_configured(&reference));
    let (events, _) = drive(&core, &mut p, core.quick_unlock(&reference), 0);
    assert!(events.contains(&Event::Unlocked), "{events:?}");
}

#[test]
fn disable_removes_enrollment_and_keychain_item() {
    let (core, mut p) = setup();
    let reference = enrolled(&core, &mut p);
    let (events, _) = drive(&core, &mut p, core.disable_quick_unlock(&reference), 0);
    assert_eq!(events, vec![Event::QuickUnlockDisabled]);
    assert!(!core.quick_unlock_configured(&reference));
    assert!(p.keychain.is_empty());
}

#[test]
fn sweep_deletes_orphans_and_keeps_enrolled() {
    let (core, mut p) = setup();
    enrolled(&core, &mut p);
    p.keychain.insert("orphan".into(), vec![1, 2, 3]);
    drive(&core, &mut p, core.sweep_quick_unlock(), 0);
    assert_eq!(p.keychain.len(), 1);
    assert!(!p.keychain.contains_key("orphan"));
}
