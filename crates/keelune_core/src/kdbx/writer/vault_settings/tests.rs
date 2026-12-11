use super::*;
use crate::kdbx::writer::tests::{PASSWORD, digest, save};
use keepass::{
    Database, DatabaseKey,
    config::KdfConfig,
    db::{EntryId, Value, fields},
};

fn fixture() -> (Vec<u8>, EntryId, uuid::Uuid) {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.meta.database_name = Some("synthetic old name".to_owned());
    db.meta.history_max_items = Some(5);
    db.meta.history_max_size = Some(-1);
    db.meta.recyclebin_enabled = Some(true);
    let recycle = db.root_mut().add_group().id().uuid();
    db.meta.recyclebin_uuid = Some(recycle);
    let mut root = db.root_mut();
    let mut entry = root.add_entry();
    entry.set_protected(fields::PASSWORD, "synthetic unchanged protected field");
    for (version, data) in [("one", 1), ("two", 2), ("three", 3)] {
        entry.set_unprotected(fields::TITLE, version);
        entry.add_attachment(version, Value::protected(vec![data]));
        let history = entry.history.take();
        let previous = (*entry).clone();
        entry.history = history;
        entry.history.get_or_insert_default().append_entry(previous);
    }
    entry.set_unprotected(fields::TITLE, "synthetic current");
    let id = entry.id();
    (
        save(&db, DatabaseKey::new().with_password(PASSWORD)),
        id,
        recycle,
    )
}

#[test]
fn preview_exact_pruning_and_preserve_current_data_and_recycle_group() {
    let (encrypted, id, recycle) = fixture();
    let plan = CertifiedSource::open(&encrypted, &digest(), None)
        .unwrap()
        .plan_settings(SettingsEdit {
            name: Some("synthetic revised name"),
            history_max_items: Some(2),
            history_max_size: Some(-1),
            recycle_enabled: Some(false),
        })
        .unwrap();
    assert_eq!(
        plan.impact(),
        PruneImpact {
            entries: 1,
            versions: 1
        }
    );
    let rejected = CertifiedSource::open(&encrypted, &digest(), None)
        .unwrap()
        .prepare_settings(&plan, false);
    assert_eq!(rejected.err(), Some(SettingsError::ConfirmationRequired));
    let candidate = CertifiedSource::open(&encrypted, &digest(), None)
        .unwrap()
        .prepare_settings(&plan, true)
        .unwrap();
    let model = crate::kdbx::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(
        model.meta.database_name.as_deref(),
        Some("synthetic revised name")
    );
    assert_eq!(model.meta.history_max_items, Some(2));
    assert_eq!(model.meta.recyclebin_enabled, Some(false));
    assert_eq!(model.meta.recyclebin_uuid, Some(recycle));
    let entry = model.entry(id).unwrap();
    assert!(entry.fields[fields::PASSWORD].is_protected());
    assert_eq!(entry.get_title(), Some("synthetic current"));
    assert_eq!(entry.historical(0).unwrap().get_title(), Some("two"));
    assert_eq!(entry.historical(1).unwrap().get_title(), Some("three"));
    assert!(entry.historical(2).is_none());
    assert_eq!(
        crate::kdbx::read(&encrypted, PASSWORD)
            .unwrap()
            .meta
            .history_max_items,
        Some(5)
    );
}

#[test]
fn limits_apply_to_the_newest_suffix_and_plans_cannot_cross_file_versions() {
    let (encrypted, id, _) = fixture();
    let open = || CertifiedSource::open(&encrypted, &digest(), None).unwrap();
    let edit = SettingsEdit {
        history_max_size: Some(320),
        ..Default::default()
    };
    let plan = open().plan_settings(edit).unwrap();
    assert_eq!(
        plan.impact(),
        PruneImpact {
            entries: 1,
            versions: 2
        }
    );
    let mut db = crate::kdbx::read(&encrypted, PASSWORD).unwrap();
    db.meta.database_description = Some("synthetic concurrent edit".to_owned());
    let changed = save(&db, DatabaseKey::new().with_password(PASSWORD));
    let changed = CertifiedSource::open(&changed, &digest(), None).unwrap();
    assert_eq!(
        changed.prepare_settings(&plan, true).err(),
        Some(SettingsError::Write(WriteError::SourceChanged))
    );
    let candidate = open().prepare_settings(&plan, true).unwrap();
    let db = crate::kdbx::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(db.meta.history_max_size, Some(320));
    let entry = db.entry(id).unwrap();
    assert_eq!(entry.historical(0).unwrap().get_title(), Some("three"));
    assert!(entry.historical(1).is_none());

    let source = CertifiedSource::open(candidate.encrypted_bytes(), &digest(), None).unwrap();
    let relaxed = source
        .plan_settings(SettingsEdit {
            history_max_size: Some(-1),
            ..Default::default()
        })
        .unwrap();
    assert_eq!(relaxed.impact(), PruneImpact::default());
    let candidate = source.prepare_settings(&relaxed, false).unwrap();
    let db = crate::kdbx::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(db.meta.history_max_size, Some(-1));
    assert_eq!(
        db.entry(id)
            .unwrap()
            .history
            .as_ref()
            .unwrap()
            .get_entries()
            .len(),
        1
    );
}

#[test]
fn settings_bounds_reject_invalid_values_and_allow_disabling_history() {
    let (encrypted, id, _) = fixture();
    let source = CertifiedSource::open(&encrypted, &digest(), None).unwrap();
    let too_long = "a".repeat(4097);
    for name in ["", " \t", "invalid\nline", &too_long] {
        assert_eq!(
            source
                .plan_settings(SettingsEdit {
                    name: Some(name),
                    ..Default::default()
                })
                .err(),
            Some(SettingsError::InvalidName)
        );
    }
    assert_eq!(
        source
            .plan_settings(SettingsEdit {
                history_max_items: Some(-2),
                ..Default::default()
            })
            .err(),
        Some(SettingsError::InvalidHistoryLimit)
    );
    let plan = source
        .plan_settings(SettingsEdit {
            history_max_items: Some(0),
            ..Default::default()
        })
        .unwrap();
    assert_eq!(
        plan.impact(),
        PruneImpact {
            entries: 1,
            versions: 3
        }
    );
    let candidate = source.prepare_settings(&plan, true).unwrap();
    let db = crate::kdbx::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(db.meta.history_max_items, Some(0));
    assert!(db.entry(id).unwrap().historical(0).is_none());
}

#[test]
fn renaming_trims_before_validation_and_change_detection() {
    let (encrypted, _, _) = fixture();
    let source = CertifiedSource::open(&encrypted, &digest(), None).unwrap();
    assert_eq!(
        source
            .plan_settings(SettingsEdit {
                name: Some(" \tsynthetic old name "),
                ..Default::default()
            })
            .err(),
        Some(SettingsError::NoChanges)
    );
    let plan = source
        .plan_settings(SettingsEdit {
            name: Some(" synthetic new name "),
            ..Default::default()
        })
        .unwrap();
    assert_eq!(plan.name_change(), Some("synthetic new name"));
}

#[test]
fn repairing_an_invalid_history_limit_requires_confirmation_when_it_prunes() {
    let (encrypted, _, _) = fixture();
    let mut db = crate::kdbx::read(&encrypted, PASSWORD).unwrap();
    db.meta.history_max_items = Some(-2);
    let encrypted = save(&db, DatabaseKey::new().with_password(PASSWORD));
    let source = CertifiedSource::open(&encrypted, &digest(), None).unwrap();
    let plan = source
        .plan_settings(SettingsEdit {
            history_max_items: Some(2),
            ..Default::default()
        })
        .unwrap();
    assert_eq!(
        plan.impact(),
        PruneImpact {
            entries: 1,
            versions: 1
        }
    );
    assert_eq!(
        source.prepare_settings(&plan, false).err(),
        Some(SettingsError::ConfirmationRequired)
    );
    let source = CertifiedSource::open(&encrypted, &digest(), None).unwrap();
    let plan = source
        .plan_settings(SettingsEdit {
            history_max_items: Some(-1),
            ..Default::default()
        })
        .unwrap();
    let candidate = source.prepare_settings(&plan, false).unwrap();
    let repaired = crate::kdbx::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(repaired.meta.history_max_items, Some(-1));
    assert_eq!(
        repaired
            .iter_all_entries()
            .next()
            .unwrap()
            .history
            .as_ref()
            .unwrap()
            .get_entries()
            .len(),
        3
    );
}

#[test]
fn history_size_mib_roundtrips_and_rejects_invalid_limits() {
    use super::{format_history_size_mib, parse_history_size_mib};
    assert_eq!(format_history_size_mib(0), "");
    assert_eq!(format_history_size_mib(-1), "");
    assert_eq!(format_history_size_mib(6 * 1024 * 1024), "6");
    assert_eq!(format_history_size_mib(1_572_864), "1.5");
    assert_eq!(parse_history_size_mib("6"), Some(6 * 1024 * 1024));
    assert_eq!(parse_history_size_mib(" 1.5 "), Some(1_572_864));
    assert_eq!(parse_history_size_mib("1e1"), Some(10 * 1024 * 1024));
    assert!(parse_history_size_mib("0").is_none());
    assert!(parse_history_size_mib("-1").is_none());
    assert!(parse_history_size_mib("abc").is_none());
    assert!(parse_history_size_mib("1e14").is_none());
}

#[test]
fn history_count_roundtrips_and_rejects_invalid_limits() {
    use super::{format_history_count, parse_history_count};
    assert_eq!(format_history_count(0), "");
    assert_eq!(format_history_count(-1), "");
    assert_eq!(format_history_count(-2), "");
    assert_eq!(format_history_count(10), "10");
    assert_eq!(parse_history_count("10"), Some(10));
    assert_eq!(parse_history_count(" 007 "), Some(7));
    assert_eq!(parse_history_count("+1"), Some(1));
    assert_eq!(parse_history_count("9223372036854775807"), Some(i64::MAX));
    for invalid in [
        "",
        " ",
        "+",
        "0",
        "-1",
        "1.5",
        "1e2",
        "1_0",
        "9223372036854775808",
    ] {
        assert!(parse_history_count(invalid).is_none(), "{invalid:?}");
    }
}
