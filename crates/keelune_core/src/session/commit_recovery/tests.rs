use super::*;

fn record(library: &str, original: FileVersion, staged: FileVersion) -> Record {
    Record {
        library: library.to_owned(),
        location_reference: "synthetic destination".to_owned(),
        original,
        staged_reference: "synthetic staged file".to_owned(),
        staged,
        changes_credentials: false,
        discarding: false,
    }
}

fn version(name: &str, value: u8) -> FileVersion {
    FileVersion {
        identity: FileIdentity {
            scope: "synthetic-volume".to_owned(),
            value: name.to_owned(),
        },
        digest: [value; 32],
    }
}

fn submission(library: &str) -> Record {
    record(
        library,
        version("synthetic original", 1),
        version("synthetic stage", 2),
    )
}

#[test]
fn reconciles_only_the_authenticated_original_or_the_same_staged_file() {
    fn file(name: &str, value: u8) -> FileVersion {
        FileVersion {
            identity: FileIdentity {
                scope: "synthetic-volume".into(),
                value: name.into(),
            },
            digest: [value; 32],
        }
    }

    let original = file("original", 1);
    let staged = file("staged", 2);
    let submission = record("synthetic library", original.clone(), staged.clone());
    assert_eq!(
        submission.reconcile(Some(&original), Some(&staged)),
        Decision::RetryConditionally
    );
    assert_eq!(
        submission.reconcile(Some(&staged), Some(&staged)),
        Decision::Finish
    );
    assert_eq!(submission.reconcile(Some(&staged), None), Decision::Finish);
    assert_eq!(
        submission.reconcile(Some(&file("original", 3)), Some(&staged)),
        Decision::StopConflict
    );
    assert_eq!(
        submission.reconcile(Some(&file("replacement", 2)), None),
        Decision::StopConflict
    );
    assert_eq!(
        submission.reconcile(Some(&original), Some(&file("staged", 3))),
        Decision::StageUnavailable
    );
    assert_eq!(
        submission.reconcile(None, Some(&staged)),
        Decision::WaitForReadableSource
    );
}

#[test]
fn stored_record_survives_reopen_and_only_the_exact_record_can_be_cleared() {
    let directory = crate::recent::tests::temp_dir();
    let make_version = |value: &str, digest| FileVersion {
        identity: FileIdentity {
            scope: "synthetic volume".to_owned(),
            value: value.to_owned(),
        },
        digest: [digest; 32],
    };
    let submission = Record {
        library: "synthetic library".to_owned(),
        location_reference: "synthetic destination".to_owned(),
        original: make_version("synthetic original", 1),
        staged_reference: "synthetic staged file".to_owned(),
        staged: make_version("synthetic prepared", 2),
        changes_credentials: false,
        discarding: false,
    };
    Store::new(directory.clone()).remember(&submission).unwrap();
    let reopened = Store::new(directory.clone());
    assert!(
        reopened
            .get(&submission.library)
            .is_ok_and(|record| record == Some(submission.clone()))
    );
    let distinct = Record {
        staged: make_version("another prepared", 3),
        ..submission.clone()
    };
    assert_eq!(reopened.remember(&distinct), Err(Error::Conflict));
    assert_eq!(reopened.clear(&distinct), Err(Error::Conflict));
    reopened.clear(&submission).unwrap();
    reopened.clear(&submission).unwrap();
    assert!(
        Store::new(directory.clone())
            .get(&submission.library)
            .unwrap()
            .is_none()
    );
    std::fs::remove_dir_all(directory).unwrap();
}

#[test]
fn different_libraries_use_separate_records_and_missing_directories_are_created() {
    let directory = crate::recent::tests::temp_dir();
    let data = directory.join("synthetic").join("app-data");
    let store = Store::new(data.clone());
    let first = submission("synthetic library A");
    let second = submission("synthetic library B");
    assert!(store.get(&first.library).unwrap().is_none());
    assert!(!data.exists());
    store.remember(&first).unwrap();
    store.remember(&first).unwrap();
    store.remember(&second).unwrap();
    store.clear(&first).unwrap();
    let reopened = Store::new(data);
    assert!(reopened.get(&first.library).unwrap().is_none());
    assert!(
        reopened
            .get(&second.library)
            .unwrap()
            .is_some_and(|stored| stored == second)
    );
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn damaged_or_mismatched_record_never_becomes_an_empty_slot() {
    let directory = crate::recent::tests::temp_dir();
    let store = Store::new(directory.clone());
    let expected = submission("synthetic library");
    let path = store.path(&expected.library).unwrap();
    let mut unknown_field = serde_json::to_value(&expected).unwrap();
    unknown_field["staged"]["identity"]["unexpected"] = true.into();
    for corrupt in [
        b"{".to_vec(),
        serde_json::to_vec(&unknown_field).unwrap(),
        serde_json::to_vec(&submission("different library")).unwrap(),
        vec![b' '; MAX_RECORD_BYTES + 1],
    ] {
        fs::write(&path, &corrupt).unwrap();
        assert!(matches!(store.get(&expected.library), Err(Error::Corrupt)));
        assert_eq!(store.remember(&expected), Err(Error::Corrupt));
        assert_eq!(store.clear(&expected), Err(Error::Corrupt));
        assert!(fs::read(&path).unwrap() == corrupt);
    }
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn oversized_submissions_and_same_descriptor_are_rejected_before_writing() {
    let directory = crate::recent::tests::temp_dir();
    let store = Store::new(directory.clone());
    let mut record = submission("synthetic library");
    record.staged_reference = "x".repeat(MAX_REFERENCE_BYTES + 1);
    assert_eq!(store.remember(&record), Err(Error::Limit));
    let mut record = submission("synthetic library");
    record.staged.identity = record.original.identity.clone();
    assert_eq!(store.remember(&record), Err(Error::Invalid));
    assert!(store.get(&record.library).unwrap().is_none());
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn a_second_store_cannot_read_replace_or_remove_through_the_same_lock() {
    let directory = crate::recent::tests::temp_dir();
    let writer = Store::new(directory.clone());
    let record = submission("synthetic library");
    writer.remember(&record).unwrap();
    let held = writer.lock().unwrap().unwrap();
    let reader = Store::new(directory.clone());
    assert!(matches!(reader.get(&record.library), Err(Error::Busy)));
    assert_eq!(reader.remember(&record), Err(Error::Busy));
    assert_eq!(reader.clear(&record), Err(Error::Busy));
    drop(held);
    assert!(
        reader
            .get(&record.library)
            .unwrap()
            .is_some_and(|stored| stored == record)
    );
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn a_crash_left_temporary_file_is_not_a_published_record() {
    let directory = crate::recent::tests::temp_dir();
    let store = Store::new(directory.clone());
    let record = submission("synthetic library");
    let temporary = store.path(&record.library).unwrap().with_extension("tmp");
    fs::write(&temporary, serde_json::to_vec(&record).unwrap()).unwrap();
    assert!(store.get(&record.library).unwrap().is_none());
    store.remember(&record).unwrap();
    assert!(!temporary.exists());
    assert!(
        store
            .get(&record.library)
            .unwrap()
            .is_some_and(|stored| stored == record)
    );
    fs::remove_dir_all(directory).unwrap();
}

#[test]
fn a_fresh_process_reads_and_clears_the_durable_record() {
    const CHILD_ID: &str = "KEELUNE_TEST_RECOVERY_CHILD_ID";
    let path = |id| std::env::temp_dir().join(format!("keelune-recovery-test-{id}"));
    let record = submission("synthetic restart");
    if let Ok(id) = std::env::var(CHILD_ID) {
        let store = Store::new(path(uuid::Uuid::parse_str(&id).unwrap()));
        assert!(
            store
                .get(&record.library)
                .unwrap()
                .is_some_and(|stored| stored == record)
        );
        store.clear(&record).unwrap();
        return;
    }

    let id = uuid::Uuid::new_v4();
    let directory = path(id);
    fs::create_dir(&directory).unwrap();
    let store = Store::new(directory.clone());
    store.remember(&record).unwrap();
    let name = concat!(
        module_path!(),
        "::a_fresh_process_reads_and_clears_the_durable_record"
    );
    let (_, test) = name.split_once("::").unwrap();
    let output = std::process::Command::new(std::env::current_exe().unwrap())
        .args(["--exact", test])
        .env(CHILD_ID, id.to_string())
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "fresh process could not load and clear the record"
    );
    assert!(store.get(&record.library).unwrap().is_none());
    fs::remove_dir_all(directory).unwrap();
}
