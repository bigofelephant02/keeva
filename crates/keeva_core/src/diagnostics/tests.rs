use super::*;
use std::fs;
use std::path::Path;
use std::sync::{Arc, Barrier};

fn sample_event(op_id: u64) -> DiagnosticEvent {
    DiagnosticEvent::new(
        DiagnosticLevel::INFO,
        DiagnosticOp::SafeSave,
        DiagnosticStage::AtomicReplace,
        DiagnosticOutcome::Succeeded,
        op_id,
    )
    .vault(Some("11111111-1111-1111-1111-111111111111".into()))
}

fn write_fixture_0600(path: &Path, bytes: &[u8]) {
    fs::write(path, bytes).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        fs::set_permissions(path, fs::Permissions::from_mode(0o600)).unwrap();
    }
}

#[test]
fn rotation_bounds_file_sizes_and_count_and_sets_unix_0600_perms() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);

    // Write enough events to exceed 3 * 2 MiB and trigger multiple rotations.
    let sample_line = serde_json::to_string(&DiagnosticRecord {
        ts_ms: 1,
        level: DiagnosticLevel::INFO,
        op: DiagnosticOp::SafeSave,
        stage: DiagnosticStage::AtomicReplace,
        outcome: DiagnosticOutcome::Succeeded,
        op_id: 100_000,
        vault_id: Some("11111111-1111-1111-1111-111111111111".into()),
        related_op_id: None,
        identity_fingerprint: None,
        system_error: None,
        reason: None,
        meta: None,
    })
    .unwrap()
    .len()
        + 1;
    let needed = (MAX_DIAGNOSTIC_FILE_BYTES * 3 / sample_line) + 500;
    for op_id in 1..=(needed as u64) {
        logger.record(sample_event(op_id));
    }

    let entries: Vec<_> = fs::read_dir(&diag_dir)
        .unwrap()
        .map(|e| e.unwrap().path())
        .collect();
    assert_eq!(entries.len(), MAX_DIAGNOSTIC_FILES);
    for slot in file_slots_oldest_to_newest(&diag_dir) {
        let meta = fs::metadata(&slot).unwrap();
        assert!(meta.len() <= MAX_DIAGNOSTIC_FILE_BYTES as u64);
        assert!(meta.len() > 0);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt as _;
            assert_eq!(meta.permissions().mode() & 0o777, 0o600);
        }
        let content = fs::read_to_string(&slot).unwrap();
        assert!(content.ends_with('\n'));
        for line in content.lines() {
            let parsed: DiagnosticRecord = serde_json::from_str(line).unwrap();
            assert!(parsed.op_id >= 1);
        }
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let dir_mode = fs::metadata(&diag_dir).unwrap().permissions().mode() & 0o777;
        assert_eq!(dir_mode, 0o700);
    }

    // Export snapshot preserves oldest-to-newest order with no gaps or duplicates.
    let snapshot = logger.export_snapshot().unwrap();
    let text = String::from_utf8(snapshot).unwrap();
    let ids: Vec<u64> = text
        .lines()
        .map(|line| {
            serde_json::from_str::<DiagnosticRecord>(line)
                .unwrap()
                .op_id
        })
        .collect();
    assert!(!ids.is_empty());
    for pair in ids.windows(2) {
        assert_eq!(pair[0] + 1, pair[1]);
    }
}

#[test]
fn concurrent_write_and_export_snapshot_has_no_gaps_or_duplicates() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = Arc::new(DiagnosticLogger::new());
    logger.configure(diag_dir, true);

    let writer_logger = Arc::clone(&logger);
    let stop = Arc::new(AtomicBool::new(false));
    let writer_stop = Arc::clone(&stop);

    let writer = std::thread::spawn(move || {
        let mut seq = 1u64;
        while !writer_stop.load(Ordering::Acquire) || seq < 200 {
            writer_logger.record(sample_event(seq));
            seq += 1;
        }
    });

    for _ in 0..40 {
        if matches!(logger.has_logs_state(), Ok(true)) {
            let snapshot = logger.export_snapshot().unwrap();
            let text = String::from_utf8(snapshot).unwrap();
            let ids: Vec<u64> = text
                .lines()
                .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
                .collect();
            assert!(!ids.is_empty());
            for pair in ids.windows(2) {
                assert_eq!(pair[0] + 1, pair[1]);
            }
        }
        std::thread::yield_now();
    }

    stop.store(true, Ordering::Release);
    writer.join().unwrap();
}

#[test]
fn concurrent_clear_rejects_duplicate_and_prevents_cleared_records_from_reappearing() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = Arc::new(DiagnosticLogger::new());
    logger.configure(diag_dir.clone(), true);

    // Pre-populate rotated files with pre-clear records (op_id <= 10_000).
    let line_len = 200usize;
    let pre_count = (MAX_DIAGNOSTIC_FILE_BYTES * 2 / line_len) as u64;
    for op_id in 1..=pre_count {
        logger.record(sample_event(op_id));
    }

    // Verify duplicate clear while one clear is in flight is rejected with Busy.
    let entered = Arc::new(Barrier::new(2));
    let proceed = Arc::new(Barrier::new(2));
    let entered_hook = Arc::clone(&entered);
    let proceed_hook = Arc::clone(&proceed);
    logger.set_clear_hook(Some(Box::new(move || {
        entered_hook.wait();
        proceed_hook.wait();
    })));

    let logger_1 = Arc::clone(&logger);
    let t1 = std::thread::spawn(move || logger_1.clear());
    entered.wait();
    assert_eq!(logger.clear(), Err(DiagnosticClearError::Busy));
    proceed.wait();
    assert_eq!(t1.join().unwrap(), Ok(()));
    logger.set_clear_hook(None);
    assert_eq!(logger.has_logs_state(), Ok(false));

    // Now race concurrent clear against continuous writing + rotation.
    for op_id in 1..=500u64 {
        logger.record(sample_event(op_id));
    }
    let logger_w = Arc::clone(&logger);
    let start = Arc::new(Barrier::new(2));
    let start_w = Arc::clone(&start);
    let writer = std::thread::spawn(move || {
        start_w.wait();
        for op_id in 1_000_000..1_000_500u64 {
            logger_w.record(sample_event(op_id));
        }
    });
    start.wait();
    assert_eq!(logger.clear(), Ok(()));
    writer.join().unwrap();

    if matches!(logger.has_logs_state(), Ok(true)) {
        let snapshot = logger.export_snapshot().unwrap();
        let text = String::from_utf8(snapshot).unwrap();
        for line in text.lines() {
            let record: DiagnosticRecord = serde_json::from_str(line).unwrap();
            assert!(
                record.op_id >= 1_000_000,
                "pre-clear record {} reappeared",
                record.op_id
            );
        }
    }
}

#[test]
fn corrupt_half_lines_are_ignored_and_never_stitched_on_append() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    fs::create_dir_all(&diag_dir).unwrap();
    let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);
    // Simulate crash mid-line without trailing newline.
    write_fixture_0600(&file_path, br#"{"ts_ms":1,"level":"INFO""#);

    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);
    assert_eq!(logger.has_logs_state(), Ok(false));
    assert_eq!(logger.export_snapshot(), Err(DiagnosticExportError::NoLogs));

    // Next append must not stitch onto the half-line.
    logger.record(sample_event(42));
    assert_eq!(logger.has_logs_state(), Ok(true));
    let snapshot = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
    let lines: Vec<_> = snapshot.lines().collect();
    assert_eq!(lines.len(), 1);
    let parsed: DiagnosticRecord = serde_json::from_str(lines[0]).unwrap();
    assert_eq!(parsed.op_id, 42);
}

#[test]
fn export_rejects_and_never_copies_unknown_fields() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    fs::create_dir_all(&diag_dir).unwrap();
    let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);

    let lines = [
        // Unknown top-level field
        r#"{"ts_ms":1,"level":"INFO","op":"safe_save","stage":"atomic_replace","outcome":"succeeded","op_id":1,"unknown_secret":"SYNTH_UNKNOWN_TOP"}"#,
        // Unknown field in meta
        r#"{"ts_ms":2,"level":"INFO","op":"safe_save","stage":"atomic_replace","outcome":"succeeded","op_id":2,"meta":{"writable":true,"secret_path":"SYNTH_UNKNOWN_META"}}"#,
        // Unknown field in system_error
        r#"{"ts_ms":3,"level":"ERROR","op":"safe_save","stage":"atomic_replace","outcome":"failed","op_id":3,"system_error":{"domain":"posix","code":13,"raw":"SYNTH_UNKNOWN_SYS"}}"#,
    ];
    write_fixture_0600(&file_path, format!("{}\n", lines.join("\n")).as_bytes());

    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);
    assert_eq!(logger.has_logs_state(), Ok(false));
    assert_eq!(logger.export_snapshot(), Err(DiagnosticExportError::NoLogs));

    // Append a real valid event; export must include ONLY the valid event and zero unknown fields.
    logger.record(sample_event(99));
    assert_eq!(logger.has_logs_state(), Ok(true));
    let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
    assert!(!exported.contains("SYNTH_UNKNOWN_TOP"));
    assert!(!exported.contains("SYNTH_UNKNOWN_META"));
    assert!(!exported.contains("SYNTH_UNKNOWN_SYS"));
    let exported_lines: Vec<_> = exported.lines().collect();
    assert_eq!(exported_lines.len(), 1);
    let parsed: DiagnosticRecord = serde_json::from_str(exported_lines[0]).unwrap();
    assert_eq!(parsed.op_id, 99);
}

#[cfg(unix)]
#[test]
fn export_snapshot_fails_on_unreadable_retained_file_instead_of_partial_success() {
    use std::os::unix::fs::PermissionsExt as _;

    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);

    logger.record(sample_event(1));
    let p1 = diag_dir.join(format!("{DIAGNOSTICS_FILE_NAME}.1"));
    fs::write(&p1, b"not-even-reached").unwrap();
    fs::set_permissions(&p1, fs::Permissions::from_mode(0o000)).unwrap();

    let res = logger.export_snapshot();
    fs::set_permissions(&p1, fs::Permissions::from_mode(0o600)).unwrap();
    assert_eq!(
        res,
        Err(DiagnosticExportError::File(FileError::PermissionDenied))
    );
}

#[test]
fn non_uuid_vault_id_is_stripped_on_record_and_parse_and_optional_fields_restricted() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);

    // 1. On record: non-UUID vault_id and disallowed optional fields for SettingsSave are stripped.
    logger.record(
        DiagnosticEvent::new(
            DiagnosticLevel::INFO,
            DiagnosticOp::SettingsSave,
            DiagnosticStage::RustDecision,
            DiagnosticOutcome::Succeeded,
            10,
        )
        .vault(Some("/secret/vault/name.kdbx".into()))
        .related_op(Some(99))
        .fingerprint(Some("abcdef01".into()))
        .meta(DiagnosticMeta {
            kdbx_minor: Some(1),
            writable: Some(true),
            ..DiagnosticMeta::default()
        }),
    );

    let retained = fs::read_to_string(diag_dir.join(DIAGNOSTICS_FILE_NAME)).unwrap();
    assert!(!retained.contains("/secret/vault/name.kdbx"));
    assert!(!retained.contains("abcdef01"));
    assert!(!retained.contains("related_op_id"));
    let parsed: DiagnosticRecord = serde_json::from_str(retained.lines().next().unwrap()).unwrap();
    assert_eq!(parsed.vault_id, None);
    assert_eq!(parsed.related_op_id, None);
    assert_eq!(parsed.identity_fingerprint, None);
    assert_eq!(parsed.meta, None);

    // 2. On parse/export: non-UUID vault_id and disallowed optional fields on disk are stripped.
    let legacy_line = r#"{"ts_ms":5,"level":"INFO","op":"clipboard_write","stage":"request","outcome":"started","op_id":11,"vault_id":"legacy-name-leak","related_op_id":7,"identity_fingerprint":"01234567","meta":{"kdbx_minor":1}}"#;
    write_fixture_0600(
        &diag_dir.join(DIAGNOSTICS_FILE_NAME),
        format!("{legacy_line}\n").as_bytes(),
    );
    let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
    assert!(!exported.contains("legacy-name-leak"));
    assert!(!exported.contains("01234567"));
    assert!(!exported.contains("related_op_id"));
    assert!(!exported.contains("kdbx_minor"));
    let exp_record: DiagnosticRecord =
        serde_json::from_str(exported.lines().next().unwrap()).unwrap();
    assert_eq!(exp_record.op_id, 11);
    assert_eq!(exp_record.vault_id, None);
}

#[test]
fn missing_trailing_newline_tail_is_truncated_instead_of_promoted_on_append() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    fs::create_dir_all(&diag_dir).unwrap();
    let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);

    // Case A: Entire file has valid JSON shape except missing trailing '\n'.
    let un_terminated = r#"{"ts_ms":1,"level":"INFO","op":"safe_save","stage":"atomic_replace","outcome":"succeeded","op_id":77}"#;
    write_fixture_0600(&file_path, un_terminated.as_bytes());

    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);
    assert_eq!(logger.has_logs_state(), Ok(false));

    logger.record(sample_event(88));
    let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
    let ids: Vec<u64> = exported
        .lines()
        .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
        .collect();
    assert_eq!(ids, vec![88]);

    // Case B: One complete line + one un-terminated complete-JSON tail -> preserve first, drop tail.
    let complete = serde_json::to_string(&DiagnosticRecord {
        ts_ms: 2,
        level: DiagnosticLevel::INFO,
        op: DiagnosticOp::SafeSave,
        stage: DiagnosticStage::AtomicReplace,
        outcome: DiagnosticOutcome::Succeeded,
        op_id: 55,
        vault_id: None,
        related_op_id: None,
        identity_fingerprint: None,
        system_error: None,
        reason: None,
        meta: None,
    })
    .unwrap();
    write_fixture_0600(
        &file_path,
        format!("{complete}\n{un_terminated}").as_bytes(),
    );

    logger.record(sample_event(99));
    let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
    let ids: Vec<u64> = exported
        .lines()
        .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
        .collect();
    assert_eq!(ids, vec![55, 99]);
}

#[cfg(unix)]
#[test]
fn unreadable_log_file_reports_none_has_logs_and_remains_clearable() {
    use std::os::unix::fs::PermissionsExt as _;

    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    fs::create_dir_all(&diag_dir).unwrap();
    let file_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);
    fs::write(&file_path, b"placeholder\n").unwrap();
    fs::set_permissions(&file_path, fs::Permissions::from_mode(0o000)).unwrap();

    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), false);
    assert_eq!(logger.has_logs_state(), Err(FileError::PermissionDenied));
    assert_eq!(
        logger.export_snapshot(),
        Err(DiagnosticExportError::File(FileError::PermissionDenied))
    );
    assert_eq!(logger.clear(), Ok(()));
    assert!(!file_path.exists());
    assert_eq!(logger.has_logs_state(), Ok(false));
}

#[test]
fn record_uses_injected_clock_wall_time() {
    struct FakeClock(AtomicU64);

    impl crate::Clock for FakeClock {
        fn wall_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
        fn monotonic_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
    }

    let dir = tempfile::tempdir().unwrap();
    let clock = Arc::new(FakeClock(AtomicU64::new(1_700_000_000_123)));
    let logger = DiagnosticLogger::with_clock(clock.clone());
    logger.configure(dir.path().join(DIAGNOSTICS_DIR_NAME), true);

    logger.record(sample_event(1));
    clock.0.store(1_700_000_005_456, Ordering::SeqCst);
    logger.record(sample_event(2));

    let exported = String::from_utf8(logger.export_snapshot().unwrap()).unwrap();
    let records: Vec<DiagnosticRecord> = exported
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert_eq!(records.len(), 2);
    assert_eq!(records[0].ts_ms, 1_700_000_000_123);
    assert_eq!(records[1].ts_ms, 1_700_000_005_456);
}

#[cfg(unix)]
#[test]
fn illegal_log_permissions_are_rejected_without_repairing_mode() {
    use std::os::unix::fs::{PermissionsExt as _, symlink};

    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);

    logger.record(sample_event(1));
    let log_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);
    assert_eq!(
        fs::metadata(&log_path).unwrap().permissions().mode() & 0o777,
        0o600
    );

    // Tamper permissions to overly permissive 0o644; record, has_logs_state, and export must refuse
    // and never chmod back to 0o600.
    fs::set_permissions(&log_path, fs::Permissions::from_mode(0o644)).unwrap();
    logger.record(sample_event(2));

    assert_eq!(
        fs::metadata(&log_path).unwrap().permissions().mode() & 0o777,
        0o644,
        "illegal permissions must never be silently repaired to 0600"
    );
    let content = fs::read_to_string(&log_path).unwrap();
    let ids: Vec<u64> = content
        .lines()
        .map(|line| {
            serde_json::from_str::<DiagnosticRecord>(line)
                .unwrap()
                .op_id
        })
        .collect();
    assert_eq!(
        ids,
        vec![1],
        "logger must refuse appending to a log file with illegal permissions"
    );
    assert_eq!(logger.has_logs_state(), Err(FileError::PermissionDenied));
    assert_eq!(
        logger.export_snapshot(),
        Err(DiagnosticExportError::File(FileError::PermissionDenied))
    );

    // Symlink target must never be read, appended, or chmodded.
    let outside = dir.path().join("outside.jsonl");
    write_fixture_0600(&outside, b"outside-sentinel\n");
    fs::set_permissions(&outside, fs::Permissions::from_mode(0o644)).unwrap();
    fs::remove_file(&log_path).unwrap();
    symlink(&outside, &log_path).unwrap();
    logger.record(sample_event(3));
    assert_eq!(fs::read(&outside).unwrap(), b"outside-sentinel\n");
    assert_eq!(
        fs::metadata(&outside).unwrap().permissions().mode() & 0o777,
        0o644
    );
}

#[cfg(unix)]
#[test]
fn cached_append_handle_reopens_on_inode_replacement_external_delete_rotation_and_clear() {
    use std::os::unix::fs::{MetadataExt as _, PermissionsExt as _};

    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), true);

    logger.record(sample_event(1));
    logger.record(sample_event(2));
    let log_path = diag_dir.join(DIAGNOSTICS_FILE_NAME);
    let ino_1 = fs::metadata(&log_path).unwrap().ino();
    assert_eq!(
        fs::metadata(&log_path).unwrap().permissions().mode() & 0o777,
        0o600
    );

    // 1. External replacement swaps inode while keeping a valid 0600 file on disk.
    let replacement_line = serde_json::to_string(&DiagnosticRecord {
        ts_ms: 10,
        level: DiagnosticLevel::INFO,
        op: DiagnosticOp::SafeSave,
        stage: DiagnosticStage::AtomicReplace,
        outcome: DiagnosticOutcome::Succeeded,
        op_id: 50,
        vault_id: None,
        related_op_id: None,
        identity_fingerprint: None,
        system_error: None,
        reason: None,
        meta: None,
    })
    .unwrap();
    let replacement = diag_dir.join("external.tmp");
    write_fixture_0600(&replacement, format!("{replacement_line}\n").as_bytes());
    fs::rename(&replacement, &log_path).unwrap();
    let ino_2 = fs::metadata(&log_path).unwrap().ino();
    assert_ne!(ino_1, ino_2);

    logger.record(sample_event(51));
    assert_eq!(
        fs::metadata(&log_path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    let ids: Vec<u64> = String::from_utf8(logger.export_snapshot().unwrap())
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
        .collect();
    assert_eq!(ids, vec![50, 51]);

    // 2. External removal drops the old unlinked inode handle and recreates 0600 on next write.
    fs::remove_file(&log_path).unwrap();
    logger.record(sample_event(60));
    assert_eq!(
        fs::metadata(&log_path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    let ids: Vec<u64> = String::from_utf8(logger.export_snapshot().unwrap())
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
        .collect();
    assert_eq!(ids, vec![60]);

    // 3. Clear drops the cached handle and next write starts fresh with 0600.
    logger.clear().unwrap();
    assert!(!log_path.exists());
    logger.record(sample_event(70));
    assert_eq!(
        fs::metadata(&log_path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    let ids: Vec<u64> = String::from_utf8(logger.export_snapshot().unwrap())
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str::<DiagnosticRecord>(l).unwrap().op_id)
        .collect();
    assert_eq!(ids, vec![70]);
}

#[test]
fn clear_rejects_regular_file_at_diagnostics_dir_and_accepts_missing_dir() {
    let dir = tempfile::tempdir().unwrap();
    let diag_dir = dir.path().join(DIAGNOSTICS_DIR_NAME);
    let logger = DiagnosticLogger::new();
    logger.configure(diag_dir.clone(), false);

    assert_eq!(logger.clear(), Ok(()));

    fs::write(&diag_dir, b"not a directory").unwrap();
    assert_eq!(logger.clear(), Err(DiagnosticClearError::Io));
}

#[test]
fn parse_complete_line_rejects_embedded_newlines_and_blank_lines() {
    let valid_json = serde_json::to_string(&DiagnosticRecord {
        ts_ms: 1,
        level: DiagnosticLevel::INFO,
        op: DiagnosticOp::SafeSave,
        stage: DiagnosticStage::AtomicReplace,
        outcome: DiagnosticOutcome::Succeeded,
        op_id: 7,
        vault_id: Some("11111111-1111-1111-1111-111111111111".into()),
        related_op_id: None,
        identity_fingerprint: None,
        system_error: None,
        reason: None,
        meta: None,
    })
    .unwrap();
    assert!(sanitize::parse_complete_line(format!("{valid_json}\n").as_bytes()).is_some());
    assert!(sanitize::parse_complete_line(format!("{valid_json}\r\n").as_bytes()).is_some());
    assert!(sanitize::parse_complete_line(format!("\n{valid_json}\n").as_bytes()).is_none());
    assert!(
        sanitize::parse_complete_line(format!("{valid_json}\n{valid_json}\n").as_bytes()).is_none()
    );
    assert!(
        sanitize::parse_complete_line(format!("{valid_json}\r{valid_json}\n").as_bytes()).is_none()
    );
}
