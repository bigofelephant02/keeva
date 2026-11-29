use super::*;
use crate::session::tests::{PASSWORD, unlock_fixture};
use keepass::{
    Database, DatabaseKey,
    config::KdfConfig,
    db::{Value, fields},
};

#[test]
fn exact_version_is_removed_and_a_stale_plan_cannot_remove_the_next_version() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let id = {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        for title in ["synthetic oldest", "synthetic targeted", "synthetic latest"] {
            entry.set_protected(fields::PASSWORD, title);
            let history = entry.history.take();
            let snapshot = (*entry).clone();
            entry.history = history;
            entry.history.get_or_insert_default().append_entry(snapshot);
        }
        entry.set_protected(fields::PASSWORD, "synthetic current");
        entry.add_attachment("current.bin", Value::protected(vec![1, 2]));
        entry.id()
    };
    let mut encrypted = Vec::new();
    db.save(&mut encrypted, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    let dir = crate::recent::tests::temp_dir();
    let core = Core::with_conditional_publication();
    core.start(dir.clone());
    unlock_fixture(&core, &dir, &encrypted, PASSWORD, 0);
    std::fs::remove_dir_all(dir).unwrap();
    let session = core.workspace_start(0).unwrap().session;
    let entry = format!("{session}/{}", id.uuid());
    let versions = core.workspace_history(&session, &entry).unwrap();
    let selection = core
        .plan_history_deletion(&session, &entry, &versions[1].id)
        .unwrap();
    let identity = FileIdentity {
        scope: "test".to_owned(),
        value: "fixture".to_owned(),
    };
    assert_eq!(
        core.prepare_history_deletion(&selection, false, &identity, &encrypted)
            .err(),
        Some(HistoryWriteError::ConfirmationRequired)
    );
    let different_file = FileIdentity {
        scope: identity.scope.clone(),
        value: "synthetic replacement".to_owned(),
    };
    assert_eq!(
        core.prepare_history_deletion(&selection, true, &different_file, &encrypted)
            .err(),
        Some(HistoryWriteError::Write(WriteError::SourceChanged))
    );
    let candidate = core
        .prepare_history_deletion(&selection, true, &identity, &encrypted)
        .unwrap();
    let updated = crate::kdbx::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    let entry = updated.entry(id).unwrap();
    assert!(entry.fields[fields::PASSWORD].get() == "synthetic current");
    assert!(entry.historical(0).unwrap().fields[fields::PASSWORD].get() == "synthetic oldest");
    assert!(entry.historical(1).unwrap().fields[fields::PASSWORD].get() == "synthetic latest");
    assert!(entry.historical(2).is_none());
    assert_eq!(
        entry.attachment_data_by_name("current.bin").unwrap().len(),
        2
    );
    core.with(|state| {
        let vault = state.unlocked.as_mut().unwrap();
        vault.database = updated;
        vault.snapshot += 1;
    });
    assert_eq!(
        core.prepare_history_deletion(&selection, true, &identity, &encrypted)
            .err(),
        Some(HistoryWriteError::Access(OpenError::NoSuchItem))
    );
}
