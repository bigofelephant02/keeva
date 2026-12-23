use std::fs;
use std::path::Path;

use keepass::{
    Database, DatabaseKey,
    config::KdfConfig,
    db::{Value, fields},
};
use keeva_core::workspace::{Order, Query, Scope};
use keeva_core::{
    AccessIntent, AccessIssueKind, AccessPhase, CloseScope, ColorStyle, Core, DIAGNOSTICS_DIR_NAME,
    DIAGNOSTICS_FILE_NAME, DiagnosticClearError, DiagnosticExportError, DiagnosticExportOutcome,
    DiagnosticOp, DiagnosticOutcome, DiagnosticReason, DiagnosticRecord, DiagnosticStage, Effect,
    FileError, FileIdentity, FileRead, KeychainError, MAX_DATABASE_BYTES, Outcome,
    SystemErrorDetail, SystemErrorDomain, SystemEvent, Zeroizing, close, draft,
};
use keeva_platform::Platform;

use super::support::{FakePlatform, Fixture, PASSWORD, drive, drive_with, synthetic_vault};

fn read_retained_records(app_dir: &Path) -> Vec<DiagnosticRecord> {
    let diag_dir = app_dir.join(DIAGNOSTICS_DIR_NAME);
    let mut records = Vec::new();
    for name in [
        format!("{DIAGNOSTICS_FILE_NAME}.2"),
        format!("{DIAGNOSTICS_FILE_NAME}.1"),
        DIAGNOSTICS_FILE_NAME.to_owned(),
    ] {
        let path = diag_dir.join(name);
        if let Ok(content) = fs::read_to_string(path) {
            for line in content.lines() {
                records.push(serde_json::from_str::<DiagnosticRecord>(line).expect("valid JSONL"));
            }
        }
    }
    records
}

fn read_retained_raw(app_dir: &Path) -> String {
    let diag_dir = app_dir.join(DIAGNOSTICS_DIR_NAME);
    let mut raw = String::new();
    for name in [
        format!("{DIAGNOSTICS_FILE_NAME}.2"),
        format!("{DIAGNOSTICS_FILE_NAME}.1"),
        DIAGNOSTICS_FILE_NAME.to_owned(),
    ] {
        let path = diag_dir.join(name);
        if let Ok(content) = fs::read_to_string(path) {
            raw.push_str(&content);
        }
    }
    raw
}

fn kdbx_31_bytes() -> Vec<u8> {
    let mut bytes = synthetic_vault();
    bytes[8..12].copy_from_slice(&[1, 0, 3, 0]);
    bytes
}

fn kdbx_excessive_aes_bytes() -> Vec<u8> {
    let mut bytes = synthetic_vault();
    let marker = [0x05, 1, 0, 0, 0, b'R', 8, 0, 0, 0];
    let at = bytes
        .windows(marker.len())
        .position(|w| w == marker)
        .expect("AES rounds field")
        + marker.len();
    bytes[at..at + 8].copy_from_slice(&(500_000_001u64).to_le_bytes());
    bytes
}

#[test]
fn lifecycle_fresh_and_legacy_settings_respect_toggle_across_restarts() {
    // 1. Fresh start: default off -> no diagnostics directory or files created.
    let mut f = Fixture::new();
    assert!(!f.core.settings().diagnostic_logging_enabled);
    assert_eq!(f.core.diagnostic_status().has_logs, Some(false));
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    f.run(f.core.lock());
    assert!(!f.dir.path().join(DIAGNOSTICS_DIR_NAME).exists());
    assert_eq!(f.core.diagnostic_status().has_logs, Some(false));

    // 2. Legacy settings without diagnostic_logging_enabled -> default off -> no files created.
    fs::write(
        f.dir.path().join("settings.json"),
        br#"{"appearance_mode":"dark","lock_on_screen_sleep":false}"#,
    )
    .unwrap();
    f.restart();
    assert!(!f.core.settings().diagnostic_logging_enabled);
    assert!(!f.dir.path().join(DIAGNOSTICS_DIR_NAME).exists());

    // 3. Enable logging and restart -> startup recovery is logged (switch read before recovery).
    assert!(f.core.set_diagnostic_logging_enabled(true));
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));
    let before_restart_ops: Vec<u64> = read_retained_records(f.dir.path())
        .into_iter()
        .map(|r| r.op_id)
        .collect();
    f.restart();
    let records = read_retained_records(f.dir.path());
    let startup_restore = records
        .iter()
        .find(|r| {
            r.op == DiagnosticOp::StartupRestore
                && r.stage == DiagnosticStage::Preflight
                && r.outcome == DiagnosticOutcome::Succeeded
                && r.vault_id.as_deref() == Some(id.as_str())
        })
        .expect("startup restore preflight logged");
    assert!(
        !before_restart_ops.contains(&startup_restore.op_id),
        "op_id across restarts must not repeat from 1"
    );

    // 4. Disable logging -> immediately stops new appends while preserving old files across restart.
    assert!(f.core.set_diagnostic_logging_enabled(false));
    let count_after_disable = read_retained_records(f.dir.path()).len();
    f.unlock(&id, PASSWORD);
    f.run(f.core.lock());
    assert_eq!(
        read_retained_records(f.dir.path()).len(),
        count_after_disable
    );

    f.restart();
    assert!(!f.core.settings().diagnostic_logging_enabled);
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));
    assert_eq!(
        read_retained_records(f.dir.path()).len(),
        count_after_disable
    );
}

#[test]
fn failure_stages_and_retry_correlation_distinguish_all_causes() {
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let id = f.open("/syn/a.kdbx");

    // 1. Injected OS read failure (Io with Posix domain & code) on unlock -> sets Unreadable and enables Retry.
    f.platform
        .inject_file_failure(FileError::Io, "NSPOSIXErrorDomain", 5);
    f.run(f.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(PASSWORD.into()),
        },
        0,
    ));

    // 2. Injected identity missing on retry.
    let reply = f.core.submit_access_at(AccessIntent::Retry(id.clone()), 0);
    let read_token = reply
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    f.run(f.core.report(
        Outcome::FileRead {
            token: read_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(synthetic_vault()),
                identity: None,
                writable: Some(true),
            }),
        },
        0,
    ));
    assert_eq!(
        f.core.access_view().issue.as_ref().map(|i| i.kind),
        Some(AccessIssueKind::DifferentFile)
    );

    // 3. Injected identity mismatch on retry.
    let reply = f.core.submit_access_at(AccessIntent::Retry(id.clone()), 0);
    let read_token = reply
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    f.run(f.core.report(
        Outcome::FileRead {
            token: read_token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(synthetic_vault()),
                identity: Some(FileIdentity {
                    scope: "fixture".into(),
                    value: "different-file-id".into(),
                }),
                writable: Some(true),
            }),
        },
        0,
    ));

    // 4. Injected OS read failure on retry, then Retry succeeds and correlates via op_id & vault_id.
    f.platform
        .inject_file_failure(FileError::Io, "NSPOSIXErrorDomain", 5);
    f.run(f.core.submit_access_at(AccessIntent::Retry(id.clone()), 0));
    f.run(f.core.submit_access_at(AccessIntent::Retry(id.clone()), 0));
    assert!(f.core.access_view().issue.is_none());

    // The platform can reject an oversized file before returning any bytes.
    f.platform
        .inject_file_failure(FileError::TooLarge, "NSPOSIXErrorDomain", 27);
    f.run(f.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(PASSWORD.into()),
        },
        0,
    ));
    assert_eq!(
        f.core.access_view().issue.as_ref().map(|issue| issue.kind),
        Some(AccessIssueKind::Open(keeva_core::OpenError::Read(
            keeva_core::ReadError::TooLarge,
        )))
    );

    // 5. KDBX preflight failures: size, header (not kdbx), version (3.1), KDF params.
    f.platform.add_file("/syn/v31.kdbx", &kdbx_31_bytes(), true);
    f.platform
        .add_file("/syn/kdf.kdbx", &kdbx_excessive_aes_bytes(), true);
    f.select("/syn/not.kdbx");
    f.select("/syn/v31.kdbx");
    f.select("/syn/kdf.kdbx");

    // Size > MAX_DATABASE_BYTES via injected oversized FileRead.
    f.platform.set_next_open(Some("/syn/a.kdbx"));
    let pick_reply = f.core.submit_access_at(AccessIntent::OpenFile, 0);
    let (events, _) = drive_with(&f.core, &mut f.platform, pick_reply, 0, |effect| {
        if let Effect::ReadFile { token, .. } = effect {
            Some(Outcome::FileRead {
                token: *token,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(vec![0u8; MAX_DATABASE_BYTES + 1]),
                    identity: Some(FileIdentity {
                        scope: "fixture".into(),
                        value: "oversized".into(),
                    }),
                    writable: Some(true),
                }),
            })
        } else {
            None
        }
    });
    let _ = events;

    let records = read_retained_records(f.dir.path());
    assert!(records.iter().any(|r| {
        r.op == DiagnosticOp::RetryVault
            && r.stage == DiagnosticStage::IdentityCheck
            && r.outcome == DiagnosticOutcome::Failed
            && r.reason == Some(DiagnosticReason::IdentityMissing)
            && r.vault_id.as_deref() == Some(id.as_str())
    }));
    assert!(records.iter().any(|r| {
        r.op == DiagnosticOp::RetryVault
            && r.stage == DiagnosticStage::IdentityCheck
            && r.outcome == DiagnosticOutcome::Failed
            && r.reason == Some(DiagnosticReason::IdentityMismatch)
            && r.identity_fingerprint
                .as_deref()
                .is_some_and(|fp| fp.len() == 8 && fp.chars().all(|c| c.is_ascii_hexdigit()))
            && r.vault_id.as_deref() == Some(id.as_str())
    }));
    let os_fail = records
        .iter()
        .find(|r| {
            r.op == DiagnosticOp::RetryVault
                && r.stage == DiagnosticStage::FileRead
                && r.outcome == DiagnosticOutcome::Failed
                && r.reason == Some(DiagnosticReason::Io)
        })
        .expect("OS read failure logged");
    assert_eq!(
        os_fail.system_error,
        Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 5))
    );
    let retry_ok = records
        .iter()
        .find(|r| {
            r.op == DiagnosticOp::RetryVault
                && r.stage == DiagnosticStage::RustVerify
                && r.outcome == DiagnosticOutcome::Succeeded
                && r.vault_id.as_deref() == Some(id.as_str())
        })
        .expect("retry success logged");
    assert_eq!(retry_ok.related_op_id, Some(os_fail.op_id));
    assert_ne!(retry_ok.op_id, os_fail.op_id);

    assert!(records.iter().any(|r| {
        r.stage == DiagnosticStage::PreflightHeader && r.reason == Some(DiagnosticReason::NotKdbx)
    }));
    assert!(records.iter().any(|r| {
        r.stage == DiagnosticStage::PreflightVersion
            && r.reason == Some(DiagnosticReason::UnsupportedVersion)
    }));
    assert!(records.iter().any(|r| {
        r.stage == DiagnosticStage::PreflightKdf
            && r.reason == Some(DiagnosticReason::ResourceLimit)
    }));
    assert!(records.iter().any(|r| {
        r.op == DiagnosticOp::OpenVault
            && r.stage == DiagnosticStage::PreflightSize
            && r.outcome == DiagnosticOutcome::Failed
            && r.reason == Some(DiagnosticReason::TooLarge)
    }));
    assert!(records.iter().any(|r| {
        r.op == DiagnosticOp::UnlockPassword
            && r.stage == DiagnosticStage::PreflightSize
            && r.outcome == DiagnosticOutcome::Failed
            && r.reason == Some(DiagnosticReason::TooLarge)
            && r.system_error == Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 27))
    }));
}

#[test]
fn clipboard_receipts_keep_the_original_copy_and_vault_after_switching() {
    use super::support::{entries, run_effect};

    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(0).unwrap().session;
    let entry = entries(&f.core, &session, &Scope::All).unwrap()[0]
        .id
        .clone();
    let copy = f
        .core
        .workspace_copy(&session, &entry, fields::TITLE)
        .unwrap();
    let (_, wake) = f.run(copy);
    let timeout = f.core.report(Outcome::Woke, wake.unwrap());
    let copy = f
        .core
        .workspace_copy(&session, &entry, fields::TITLE)
        .unwrap();
    let late = run_effect(
        &f.core,
        &mut f.platform,
        copy.effects.into_iter().next().unwrap(),
    )
    .0
    .unwrap();

    f.run(f.core.lock());
    f.platform.add_file("/syn/b.kdbx", &synthetic_vault(), true);
    assert_ne!(f.open("/syn/b.kdbx"), id);
    f.run(timeout); // Another copy now owns the clipboard.
    f.run(f.core.report(late, 40_000));

    let records = read_retained_records(f.dir.path());
    let copies: Vec<_> = records
        .iter()
        .filter(|r| r.op == DiagnosticOp::ClipboardWrite && r.stage == DiagnosticStage::Request)
        .collect();
    assert_eq!(copies.len(), 2);
    for (request, outcome) in [
        (copies[0], DiagnosticOutcome::Skipped),
        (copies[1], DiagnosticOutcome::Succeeded),
    ] {
        for (stage, result) in [
            (DiagnosticStage::Request, DiagnosticOutcome::Started),
            (DiagnosticStage::OsOutcome, outcome),
            (DiagnosticStage::RustDecision, outcome),
        ] {
            assert!(
                records.iter().any(|r| r.op == DiagnosticOp::ClipboardClear
                    && r.op_id == request.op_id
                    && r.vault_id.as_deref() == Some(&id)
                    && r.stage == stage
                    && r.outcome == result),
                "missing {stage:?} for {outcome:?}"
            );
        }
    }
    assert!(records.iter().any(|r| r.op == DiagnosticOp::ClipboardWrite
        && r.op_id == copies[1].op_id
        && r.stage == DiagnosticStage::LateReceipt
        && r.outcome == DiagnosticOutcome::Revoked
        && r.vault_id.as_deref() == Some(&id)));
}

#[test]
fn late_copy_still_clears_its_owner_after_receipt_history_expires() {
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(0).unwrap().session;
    let entry = &super::support::entries(&f.core, &session, &Scope::All).unwrap()[0].id;
    let claim_copy = || {
        let reply = f
            .core
            .workspace_copy(&session, entry, fields::TITLE)
            .unwrap();
        let [effect] = reply.effects.try_into().expect("one clipboard write");
        let Effect::ClipboardWrite { token, .. } = &effect else {
            panic!("expected write")
        };
        assert!(f.core.claim_effect(*token));
        effect
    };
    let first = claim_copy();
    for _ in 0..128 {
        claim_copy();
    }
    f.run(f.core.lock());
    let before = read_retained_records(f.dir.path()).len();
    let receipt = keeva_platform::execute_effect(&f.platform, first)
        .0
        .unwrap();
    assert!(f.platform.clipboard_text().is_some());
    let (events, _) = f.run(f.core.report(receipt, 1));
    assert!(events.is_empty());
    assert!(f.platform.clipboard_text().is_none());
    assert_eq!(read_retained_records(f.dir.path()).len(), before);
}

#[test]
fn failed_timeout_clear_reports_failure_and_never_confirms_clearance() {
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(0).unwrap().session;
    let entry = &super::support::entries(&f.core, &session, &Scope::All).unwrap()[0].id;
    let (_, wake) = f.run(
        f.core
            .workspace_copy(&session, entry, fields::TITLE)
            .unwrap(),
    );
    f.platform.set_fail_next_clipboard_clear(true);
    let detail = SystemErrorDetail::new(SystemErrorDomain::Posix, 5);
    f.platform.set_next_system_error(Some(detail));
    let (events, _) = f.run(f.core.report(Outcome::Woke, wake.unwrap()));
    assert!(!events.contains(&keeva_core::Event::ClipboardCleared));
    assert!(f.platform.clipboard_text().is_some());
    let records = read_retained_records(f.dir.path());
    let request = records
        .iter()
        .find(|r| r.op == DiagnosticOp::ClipboardClear && r.stage == DiagnosticStage::Request)
        .unwrap();
    for stage in [DiagnosticStage::OsOutcome, DiagnosticStage::RustDecision] {
        assert!(records.iter().any(|r| r.op_id == request.op_id
            && r.op == DiagnosticOp::ClipboardClear
            && r.stage == stage
            && r.outcome == DiagnosticOutcome::Failed
            && r.reason == Some(DiagnosticReason::ClipboardClearFailed)
            && r.vault_id.as_deref() == Some(&id)));
    }
    assert!(records.iter().any(|r| r.op_id == request.op_id
        && r.stage == DiagnosticStage::OsOutcome
        && r.system_error == Some(detail)));
}

#[test]
fn leak_sentinel_and_unknown_domain_never_appear_in_retained_or_exported_logs() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    let mut platform = FakePlatform::default();
    core.start(dir.path().to_owned());
    assert!(core.set_diagnostic_logging_enabled(true));

    let markers = [
        "SYNTH_MARKER_FILENAME",
        "SYNTH_MARKER_PATH_SEGMENT",
        "SYNTH_MARKER_VAULT_NAME",
        "SYNTH_MARKER_RAW_ID_SCOPE",
        "SYNTH_MARKER_RAW_ID_VALUE",
        "SYNTH_MARKER_MASTER_PW",
        "SYNTH_MARKER_ENTRY_TITLE",
        "SYNTH_MARKER_USERNAME",
        "SYNTH_MARKER_SECRET_PW",
        "SYNTH_MARKER_URL_HOST",
        "SYNTH_MARKER_NOTES",
        "SYNTH_MARKER_QUERY",
        "SYNTH_MARKER_ATTACHMENT_NAME",
        "SYNTH_MARKER_ATTACHMENT_BODY",
        "SYNTH_MARKER_UNKNOWN_DOMAIN",
    ];
    let unknown_code = 987654321i32;

    // Build synthetic vault containing sensitive markers in fields, URL, notes, attachment.
    let master_pw = "SYNTH_MARKER_MASTER_PW";
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.meta.database_name = Some("SYNTH_MARKER_VAULT_NAME".into());
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "SYNTH_MARKER_ENTRY_TITLE");
        entry.set_unprotected(fields::USERNAME, "SYNTH_MARKER_USERNAME");
        entry.set_protected(fields::PASSWORD, "SYNTH_MARKER_SECRET_PW");
        entry.set_unprotected(fields::URL, "https://SYNTH_MARKER_URL_HOST.invalid");
        entry.set_unprotected(fields::NOTES, "SYNTH_MARKER_NOTES");
        entry.add_attachment(
            "SYNTH_MARKER_ATTACHMENT_NAME.bin",
            Value::unprotected(b"SYNTH_MARKER_ATTACHMENT_BODY".to_vec()),
        );
    }
    let mut vault_bytes = Vec::new();
    db.save(
        &mut vault_bytes,
        DatabaseKey::new().with_password(master_pw),
    )
    .unwrap();

    // Create vault with generated key file using marker names/paths.
    platform.set_next_save(Some(
        "/SYNTH_MARKER_PATH_SEGMENT/SYNTH_MARKER_FILENAME.keyx",
    ));
    let created = core.create_vault("SYNTH_MARKER_VAULT_NAME", master_pw, true);
    let reply_pick = drive(&core, &mut platform, created, 10);
    let _ = reply_pick;
    // Actually create_vault needs second SaveFilePicked for .kdbx: restart a clean sequence for both.
    let _ = core.lock();
    let mut p2 = FakePlatform::default();
    p2.set_next_save(Some(
        "/SYNTH_MARKER_PATH_SEGMENT/SYNTH_MARKER_FILENAME.keyx",
    ));
    let create_reply = core.create_vault("SYNTH_MARKER_VAULT_NAME", master_pw, true);
    let mut queue = std::collections::VecDeque::from(create_reply.effects);
    while let Some(effect) = queue.pop_front() {
        if matches!(effect, Effect::PickSaveFile { ref suggested_name, .. } if suggested_name.ends_with(".kdbx"))
        {
            p2.set_next_save(Some(
                "/SYNTH_MARKER_PATH_SEGMENT/SYNTH_MARKER_FILENAME.kdbx",
            ));
        }
        let (outcome, _) = super::support::run_effect(&core, &mut p2, effect);
        if let Some(outcome) = outcome {
            let next = core.report(outcome, 20);
            queue.extend(next.effects);
        }
    }

    // Also add a file with synthetic raw FileIdentity and open + unlock it.
    let vault_path = "/SYNTH_MARKER_PATH_SEGMENT/direct_SYNTH_MARKER_FILENAME.kdbx";
    platform.add_file(vault_path, &vault_bytes, true);
    platform.set_next_open(Some(vault_path));
    let open_reply = core.submit_access_at(AccessIntent::OpenFile, 30);
    let mut q = std::collections::VecDeque::from(open_reply.effects);
    while let Some(eff) = q.pop_front() {
        let (out, _) = match eff {
            Effect::ReadFile { token, .. } => (
                Some(Outcome::FileRead {
                    token,
                    result: Ok(FileRead {
                        bytes: Zeroizing::new(vault_bytes.clone()),
                        identity: Some(FileIdentity {
                            scope: "SYNTH_MARKER_RAW_ID_SCOPE".into(),
                            value: "SYNTH_MARKER_RAW_ID_VALUE".into(),
                        }),
                        writable: Some(true),
                    }),
                }),
                None,
            ),
            other => super::support::run_effect(&core, &mut platform, other),
        };
        if let Some(out) = out {
            q.extend(core.report(out, 30).effects);
        }
    }
    let id = core.access_view().target.unwrap().id;

    // Inject an unknown error domain on a failed unlock -> sets Unreadable & enables Retry; neither domain nor code may appear on disk.
    let fail_unlock = core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(master_pw.into()),
        },
        35,
    );
    let retry_tok = fail_unlock
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    let unknown_detail =
        SystemErrorDetail::from_whitelisted("SYNTH_MARKER_UNKNOWN_DOMAIN", unknown_code);
    assert!(unknown_detail.is_none());
    drive(
        &core,
        &mut platform,
        core.report(
            Outcome::FileRead {
                token: retry_tok,
                result: Err(FileError::Io),
            }
            .with_system_error(unknown_detail),
            35,
        ),
        35,
    );

    // Succeed retry with matching raw identity, then unlock with master password.
    let retry_ok = core.submit_access_at(AccessIntent::Retry(id.clone()), 40);
    let retry_ok_tok = retry_ok
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    drive(
        &core,
        &mut platform,
        core.report(
            Outcome::FileRead {
                token: retry_ok_tok,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(vault_bytes.clone()),
                    identity: Some(FileIdentity {
                        scope: "SYNTH_MARKER_RAW_ID_SCOPE".into(),
                        value: "SYNTH_MARKER_RAW_ID_VALUE".into(),
                    }),
                    writable: Some(true),
                }),
            },
            40,
        ),
        40,
    );

    let unlock_reply = core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(master_pw.into()),
        },
        45,
    );
    let unlock_tok = unlock_reply
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    drive(
        &core,
        &mut platform,
        core.report(
            Outcome::FileRead {
                token: unlock_tok,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(vault_bytes.clone()),
                    identity: Some(FileIdentity {
                        scope: "SYNTH_MARKER_RAW_ID_SCOPE".into(),
                        value: "SYNTH_MARKER_RAW_ID_VALUE".into(),
                    }),
                    writable: Some(true),
                }),
            },
            50,
        ),
        50,
    );

    // Browse, search, focus changes -> must NOT produce diagnostic records.
    let session = core.workspace_start(1).unwrap().session;
    let before_browse = read_retained_records(dir.path()).len();
    let list = core
        .workspace_browse(
            &session,
            Query {
                scope: &Scope::All,
                text: "SYNTH_MARKER_QUERY",
                order: Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    assert!(list.entries.is_empty());
    let all_entries = core
        .workspace_browse(
            &session,
            Query {
                scope: &Scope::All,
                text: "",
                order: Order::Title,
                descending: false,
                selected: None,
            },
        )
        .unwrap();
    let entry_id = all_entries.entries[0].id.clone();
    let _ = core.workspace_entry(&session, &entry_id).unwrap();
    let _ = core.system_event(SystemEvent::AppDeactivated);
    let _ = core.system_event(SystemEvent::AppActivated);
    assert_eq!(read_retained_records(dir.path()).len(), before_browse);

    // Copy password, export attachment, change setting, save draft, export diagnostics.
    let copy_reply = core
        .workspace_copy(&session, &entry_id, fields::PASSWORD)
        .unwrap();
    let (_, wake) = drive(&core, &mut platform, copy_reply, 60);
    platform.clipboard_write("synthetic replacement", false);
    let due = wake.unwrap();
    let (events, _) = drive(&core, &mut platform, core.report(Outcome::Woke, due), due);
    assert!(!events.contains(&keeva_core::Event::ClipboardCleared));

    let att_id = &core
        .workspace_attachments(&session, &entry_id, None)
        .unwrap()[0]
        .id;
    platform.set_next_save(Some(
        "/SYNTH_MARKER_PATH_SEGMENT/export_SYNTH_MARKER_ATTACHMENT_NAME.bin",
    ));
    let exp_reply = core
        .workspace_export_attachment(&session, &entry_id, None, att_id)
        .unwrap();
    drive(&core, &mut platform, exp_reply, 70);

    assert!(core.set_color_style(ColorStyle::Emerald));

    // Export diagnostics to synthetic destination and inspect every line.
    platform.set_next_save(Some("/SYNTH_MARKER_PATH_SEGMENT/exported.jsonl"));
    let diag_export = core.export_diagnostic_logs().unwrap();
    drive(&core, &mut platform, diag_export, 80);
    assert_eq!(
        core.diagnostic_status().last_export,
        Some(DiagnosticExportOutcome::Succeeded)
    );

    let retained_raw = read_retained_raw(dir.path());
    let export_handle = platform.drop_handle("/SYNTH_MARKER_PATH_SEGMENT/exported.jsonl");
    let export_ref = platform.create_reference(&export_handle).unwrap().reference;
    let exported_bytes = platform.read_file(&export_ref, 1024 * 1024).unwrap().bytes;
    let exported_raw = String::from_utf8(exported_bytes.to_vec()).unwrap();

    for payload in [&retained_raw, &exported_raw] {
        assert!(!payload.is_empty());
        for line in payload.lines() {
            let _: DiagnosticRecord =
                serde_json::from_str(line).expect("every line must parse as DiagnosticRecord");
        }
        for marker in markers {
            assert!(
                !payload.contains(marker),
                "leak sentinel `{marker}` found in diagnostics"
            );
        }
        assert!(
            !payload.contains(&unknown_code.to_string()),
            "unknown error code `{unknown_code}` leaked to diagnostics"
        );
    }

    // Verify clipboard skip was logged.
    let records = read_retained_records(dir.path());
    assert!(records.iter().any(|r| {
        r.op == DiagnosticOp::ClipboardClear
            && r.outcome == DiagnosticOutcome::Skipped
            && r.reason == Some(DiagnosticReason::ClipboardTokenChanged)
    }));
}

#[test]
fn status_export_failures_and_clear_preserve_logs_and_toggle() {
    let mut f = Fixture::new();
    assert_eq!(f.core.diagnostic_status().has_logs, Some(false));
    assert_eq!(
        f.core.export_diagnostic_logs().err(),
        Some(DiagnosticExportError::NoLogs)
    );

    assert!(f.core.set_diagnostic_logging_enabled(true));
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    // Lock and verify diagnostic status/export/clear work while locked AND while disabled.
    f.run(f.core.lock());
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));

    assert!(f.core.set_diagnostic_logging_enabled(false));
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));

    // 1. Export cancel preserves source logs.
    f.platform.set_next_save(None);
    let reply = f.core.export_diagnostic_logs().unwrap();
    f.run(reply);
    assert_eq!(
        f.core.diagnostic_status().last_export,
        Some(DiagnosticExportOutcome::Cancelled)
    );
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));

    // 2. Export AlreadyExists preserves source logs and reports failure.
    f.platform
        .add_file("/syn/existing.jsonl", b"existing", true);
    f.platform.set_next_save(Some("/syn/existing.jsonl"));
    let reply = f.core.export_diagnostic_logs().unwrap();
    f.run(reply);
    assert_eq!(
        f.core.diagnostic_status().last_export,
        Some(DiagnosticExportOutcome::Failed(
            DiagnosticExportError::File(FileError::AlreadyExists)
        ))
    );
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));

    // 3. Export OutcomeUncertain handled honestly without claiming success.
    f.platform.set_write_uncertain(true);
    f.platform.set_next_save(Some("/syn/uncertain.jsonl"));
    let reply = f.core.export_diagnostic_logs().unwrap();
    f.run(reply);
    assert_eq!(
        f.core.diagnostic_status().last_export,
        Some(DiagnosticExportOutcome::OutcomeUncertain)
    );
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));

    // 4. Export success works while disabled and preserves source logs.
    f.platform.set_next_save(Some("/syn/ok-export.jsonl"));
    let reply = f.core.export_diagnostic_logs().unwrap();
    f.run(reply);
    assert_eq!(
        f.core.diagnostic_status().last_export,
        Some(DiagnosticExportOutcome::Succeeded)
    );
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));

    // 5. Clear removes logs while keeping toggle unchanged (currently false).
    assert_eq!(f.core.clear_diagnostic_logs(), Ok(()));
    assert_eq!(f.core.diagnostic_status().has_logs, Some(false));
    assert!(!f.core.settings().diagnostic_logging_enabled);
    assert_eq!(
        f.core.export_diagnostic_logs().err(),
        Some(DiagnosticExportError::NoLogs)
    );

    // 6. Enable again, write, clear -> toggle remains true, next eligible event starts fresh file.
    assert!(f.core.set_diagnostic_logging_enabled(true));
    assert_eq!(f.core.clear_diagnostic_logs(), Ok(()));
    assert_eq!(f.core.diagnostic_status().has_logs, Some(false));
    assert!(f.core.settings().diagnostic_logging_enabled);
    assert!(f.core.set_color_style(ColorStyle::Amber));
    assert_eq!(f.core.diagnostic_status().has_logs, Some(true));
}

#[test]
fn close_save_late_receipts_and_fault_resilience_never_block_main_flows() {
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(1).unwrap().session;

    // 1. Safe save with OutcomeUncertain and late receipt after lock still follows original rules,
    //    and close decision flow logs request/decision/allow.
    let d = f
        .core
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let rev = f
        .core
        .update_draft(
            &session,
            &d.revision,
            1,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Synthetic entry".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;

    // Request close while dirty -> Confirm, Continue -> Cancel, then Discard -> Allow (keep unlocked + HideWindow).
    assert!(matches!(
        f.core.request_close("c1".into(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    assert!(matches!(
        f.core.choose_close("c1", close::Decision::Continue),
        close::CloseReply::Cancel
    ));
    assert!(matches!(
        f.core.request_close("c2".into(), CloseScope::Window),
        close::CloseReply::Confirm { can_save: true }
    ));
    let close::CloseReply::Allow(allow_reply) = f.core.choose_close("c2", close::Decision::Discard)
    else {
        panic!("expected Allow after Discard");
    };
    assert!(
        allow_reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::HideWindow))
    );
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    f.run(f.core.lock());
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);

    // Re-unlock, enroll quick unlock, test quick unlock cancel & success & late receipt,
    // and test safe save ExternalModification & OutcomeUncertain.
    f.unlock(&id, PASSWORD);
    let enroll = f.core.set_quick_unlock(&id, true, 10);
    f.run(enroll);
    f.run(f.core.lock());

    // Quick unlock cancelled with LocalAuthentication error detail.
    f.platform
        .inject_keychain_failure(KeychainError::Cancelled, "LAErrorDomain", -2);
    f.run(
        f.core
            .submit_access_at(AccessIntent::QuickUnlock(id.clone()), 0),
    );

    // Quick unlock succeeds.
    f.run(
        f.core
            .submit_access_at(AccessIntent::QuickUnlock(id.clone()), 0),
    );
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);

    // Safe save OutcomeUncertain -> PostUncertainCheck verifies candidate.
    let session = f.core.workspace_start(11).unwrap().session;
    let d_u = f
        .core
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let rev_u = f
        .core
        .update_draft(
            &session,
            &d_u.revision,
            12,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Synthetic uncertain".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;
    f.platform.set_write_uncertain(true);
    let save_u = f.core.request_draft_save(&session, &rev_u).unwrap();
    f.run(save_u);
    f.run(f.core.reload_after_save_block(&session).unwrap());
    f.unlock(&id, PASSWORD);
    f.run(f.core.lock());

    // Start a password unlock in flight and lock before FileRead arrives -> late receipt logged as Revoked.
    let reply = f.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id: id.clone(),
            secret: Zeroizing::new(PASSWORD.into()),
        },
        0,
    );
    let tok = reply
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    f.run(f.core.lock());
    f.run(f.core.report(
        Outcome::FileRead {
            token: tok,
            result: Err(FileError::Io),
        },
        20,
    ));

    // 2. Unwritable diagnostics path (regular file & read-only dir):
    //    unlock, safe save, lock, and quit MUST all complete normally without blocking!
    let records_before = read_retained_records(f.dir.path());
    assert!(records_before.iter().any(|r| {
        r.op == DiagnosticOp::UnlockQuick
            && r.stage == DiagnosticStage::DeviceAuth
            && r.outcome == DiagnosticOutcome::Cancelled
            && r.system_error
                == Some(SystemErrorDetail::new(
                    SystemErrorDomain::LocalAuthentication,
                    -2,
                ))
    }));
    assert!(records_before.iter().any(|r| {
        r.op == DiagnosticOp::SafeSave
            && r.stage == DiagnosticStage::AtomicReplace
            && r.outcome == DiagnosticOutcome::Uncertain
    }));
    assert!(records_before.iter().any(|r| {
        r.op == DiagnosticOp::SafeSave
            && r.stage == DiagnosticStage::PostUncertainCheck
            && r.outcome == DiagnosticOutcome::Blocked
            && r.reason == Some(DiagnosticReason::UncertainCandidate)
    }));
    assert!(records_before.iter().any(|r| {
        r.op == DiagnosticOp::CloseWindow
            && r.stage == DiagnosticStage::DraftDecision
            && r.outcome == DiagnosticOutcome::ConfirmRequired
    }));
    assert!(records_before.iter().any(|r| {
        r.op == DiagnosticOp::CloseWindow
            && r.stage == DiagnosticStage::FinalAllow
            && r.outcome == DiagnosticOutcome::Allowed
    }));
    assert!(records_before.iter().any(|r| {
        r.stage == DiagnosticStage::LateReceipt && r.outcome == DiagnosticOutcome::Revoked
    }));

    assert_eq!(f.core.clear_diagnostic_logs(), Ok(()));
    let diag_path = f.dir.path().join(DIAGNOSTICS_DIR_NAME);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        fs::set_permissions(&diag_path, fs::Permissions::from_mode(0o500)).unwrap();
        f.unlock(&id, PASSWORD);
        assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
        f.run(f.core.lock());
        fs::set_permissions(&diag_path, fs::Permissions::from_mode(0o700)).unwrap();
    }
    fs::remove_dir_all(&diag_path).unwrap();
    // Create a regular file at diagnostics path so dir creation / writes always fail.
    fs::write(&diag_path, b"not a directory").unwrap();

    f.unlock(&id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    let session = f.core.workspace_start(30).unwrap().session;
    let d = f
        .core
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let rev2 = f
        .core
        .update_draft(
            &session,
            &d.revision,
            31,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Synthetic entry 2".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision;
    let save_reply = f.core.request_draft_save(&session, &rev2).unwrap();
    let (save_events, _) = f.run(save_reply);
    assert!(save_events.iter().any(|e| matches!(
        e,
        keeva_core::Event::Save(keeva_core::save::Event::Saved { .. })
    )));
    f.run(f.core.lock());
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    let _ = f.core.shutdown();
    let _ = rev;
    assert_eq!(
        f.core.clear_diagnostic_logs(),
        Err(DiagnosticClearError::Io)
    );
}

#[test]
fn locked_attachment_export_retains_receipt_owner_and_returns_handles() {
    use super::support::{entries, run_effect};

    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.root_mut().add_entry().add_attachment(
        "note.txt",
        Value::unprotected(b"synthetic attachment".to_vec()),
    );
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    f.platform.add_file("/syn/attachments.kdbx", &bytes, true);
    let vault_id = f.open("/syn/attachments.kdbx");
    for write_started in [false, true] {
        f.unlock(&vault_id, PASSWORD);
        let session = f.core.workspace_start(1).unwrap().session;
        let entry = &entries(&f.core, &session, &Scope::All).unwrap()[0].id;
        let attachment = &f.core.workspace_attachments(&session, entry, None).unwrap()[0].id;
        let mut request = f
            .core
            .workspace_export_attachment(&session, entry, None, attachment)
            .unwrap();
        f.platform.set_next_save(Some("/syn/export.txt"));
        let picked = run_effect(&f.core, &mut f.platform, request.effects.pop().unwrap())
            .0
            .unwrap();
        let receipt = if write_started {
            let mut chosen = f.core.report(picked, 0);
            run_effect(&f.core, &mut f.platform, chosen.effects.pop().unwrap())
                .0
                .unwrap()
        } else {
            picked
        };
        f.run(f.core.lock());
        let late = f.core.report(receipt, 0);
        assert!(late.events.is_empty());
        f.run(late);
        assert!(f.platform.save_grants_are_empty());
        assert_eq!(
            f.platform.references().len(),
            1,
            "only the vault reference remains"
        );
        let records = read_retained_records(f.dir.path());
        let started = records
            .iter()
            .rfind(|r| {
                r.op == DiagnosticOp::AttachmentExport && r.stage == DiagnosticStage::Request
            })
            .unwrap();
        assert_eq!(started.vault_id.as_deref(), Some(vault_id.as_str()));
        let late = records
            .iter()
            .rfind(|r| r.stage == DiagnosticStage::LateReceipt)
            .expect("revoked receipt recorded");
        assert_eq!(late.op, DiagnosticOp::AttachmentExport);
        assert_eq!(late.op_id, started.op_id);
        assert_eq!(late.vault_id, started.vault_id);
        assert_eq!(late.outcome, DiagnosticOutcome::Revoked);
    }
}

#[test]
fn shared_save_picker_retains_creator_and_diagnostic_export_requests() {
    use super::support::run_effect;

    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    for op in [DiagnosticOp::CreateVault, DiagnosticOp::DiagnosticExport] {
        let mut started = match op {
            DiagnosticOp::CreateVault => f.core.create_vault("Synthetic", PASSWORD, false),
            DiagnosticOp::DiagnosticExport => f.core.export_diagnostic_logs().unwrap(),
            _ => unreachable!(),
        };
        f.platform.set_next_save(Some("/syn/export.txt"));
        let picked = run_effect(&f.core, &mut f.platform, started.effects.pop().unwrap())
            .0
            .unwrap();
        if op == DiagnosticOp::CreateVault {
            f.run(f.core.lock());
        } else {
            f.run(f.core.shutdown());
        }
        let late = f.core.report(picked, 0);
        assert!(late.events.is_empty());
        f.run(late);
        assert!(f.platform.save_grants_are_empty());
        let records = read_retained_records(f.dir.path());
        let started = records
            .iter()
            .rfind(|r| r.op == op && r.outcome == DiagnosticOutcome::Started)
            .unwrap();
        let late = records
            .iter()
            .rfind(|r| r.stage == DiagnosticStage::LateReceipt)
            .unwrap();
        assert_eq!(late.op, op);
        assert_eq!(late.op_id, started.op_id);
    }
}

#[test]
fn lock_correlates_late_safe_save_source_read() {
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let vault_id = f.open("/syn/a.kdbx");
    f.unlock(&vault_id, PASSWORD);
    let session = f.core.workspace_start(1).unwrap().session;
    let edit = keeva_core::save::LibrarySettingsEdit {
        name: Some("Synthetic renamed vault".into()),
        history_enabled: None,
        history_max_items: None,
        history_max_size: None,
        recycle_enabled: None,
    };
    let preview = f.core.preview_library_settings(&session, edit).unwrap();
    let save = f
        .core
        .request_library_settings_save(&session, preview.reference, true)
        .unwrap();
    let [effect] = save.effects.try_into().expect("one source read");
    let receipt = super::support::run_effect(&f.core, &mut f.platform, effect)
        .0
        .unwrap();
    f.run(f.core.lock());
    let late = f.core.report(receipt, 0);
    assert!(late.events.is_empty());
    assert!(late.effects.is_empty());
    let records = read_retained_records(f.dir.path());
    let started = records
        .iter()
        .find(|r| r.op == DiagnosticOp::SafeSave && r.outcome == DiagnosticOutcome::Started)
        .unwrap();
    let late = records
        .iter()
        .find(|r| r.op == DiagnosticOp::SafeSave && r.stage == DiagnosticStage::LateReceipt)
        .expect("revoked source read recorded");
    assert_eq!(late.op_id, started.op_id);
    assert_eq!(late.vault_id.as_deref(), Some(vault_id.as_str()));
}

fn revoked_keychain_receipt(op: DiagnosticOp) {
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let vault_id = f.open("/syn/a.kdbx");
    f.unlock(&vault_id, PASSWORD);
    let enroll = f.core.set_quick_unlock(&vault_id, true, 0);
    let action = if op == DiagnosticOp::QuickUnlockEnroll {
        enroll
    } else {
        f.run(enroll);
        f.run(f.core.lock());
        f.core
            .submit_access_at(AccessIntent::QuickUnlock(vault_id.clone()), 0)
    };
    let effect = action
        .effects
        .into_iter()
        .find(|e| {
            matches!(
                e,
                Effect::KeychainPut { .. }
                    | Effect::KeychainGet {
                        interactive: true,
                        ..
                    }
            )
        })
        .unwrap();
    let receipt = super::support::run_effect(&f.core, &mut f.platform, effect)
        .0
        .unwrap();
    f.run(f.core.lock());
    f.platform
        .add_file("/syn/other.kdbx", &synthetic_vault(), true);
    let other = f.open("/syn/other.kdbx");
    assert_ne!(other, vault_id);
    let late = f.core.report(receipt, 0);
    assert!(late.events.is_empty());
    f.run(late);
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert_eq!(
        f.platform.keychain().len(),
        usize::from(op == DiagnosticOp::UnlockQuick)
    );
    let records = read_retained_records(f.dir.path());
    let started = records
        .iter()
        .find(|r| {
            r.op == op
                && r.stage == DiagnosticStage::DeviceAuth
                && r.outcome == DiagnosticOutcome::Started
        })
        .unwrap();
    let late = records
        .iter()
        .rfind(|r| r.stage == DiagnosticStage::LateReceipt)
        .expect("revoked keychain receipt recorded");
    assert_eq!(late.op, op);
    assert_eq!(late.op_id, started.op_id);
    assert_eq!(late.vault_id.as_deref(), Some(vault_id.as_str()));
    assert_eq!(late.outcome, DiagnosticOutcome::Revoked);
}

#[test]
fn revoked_keychain_store_retains_enrollment_request() {
    revoked_keychain_receipt(DiagnosticOp::QuickUnlockEnroll);
}

#[test]
fn revoked_keychain_read_retains_unlock_request() {
    revoked_keychain_receipt(DiagnosticOp::UnlockQuick);
}

#[test]
fn android_biometric_and_keystore_system_errors_are_persisted_without_leaks() {
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    let vault_id = f.open("/syn/a.kdbx");
    f.unlock(&vault_id, PASSWORD);

    // KeychainPut failure with android_keystore domain and numeric code.
    f.platform
        .inject_keychain_failure(KeychainError::Unavailable, "android_keystore", 2);
    f.run(f.core.set_quick_unlock(&vault_id, true, 10));

    // Re-enroll via FakePlatform so QuickUnlock -> KeychainGet failure can run.
    f.run(f.core.set_quick_unlock(&vault_id, true, 11));
    f.run(f.core.lock());
    f.platform
        .inject_keychain_failure(KeychainError::Cancelled, "android_biometric", 7);
    f.run(
        f.core
            .submit_access_at(AccessIntent::QuickUnlock(vault_id), 11),
    );

    let records = read_retained_records(f.dir.path());
    assert!(records.iter().any(|r| {
        r.op == DiagnosticOp::QuickUnlockEnroll
            && r.stage == DiagnosticStage::DeviceAuth
            && r.system_error
                == Some(SystemErrorDetail::new(
                    SystemErrorDomain::AndroidKeystore,
                    2,
                ))
    }));
    assert!(records.iter().any(|r| {
        r.op == DiagnosticOp::UnlockQuick
            && r.stage == DiagnosticStage::DeviceAuth
            && r.system_error
                == Some(SystemErrorDetail::new(
                    SystemErrorDomain::AndroidBiometric,
                    7,
                ))
    }));
    let raw = read_retained_raw(f.dir.path());
    assert!(raw.contains("\"domain\":\"android_keystore\""));
    assert!(raw.contains("\"domain\":\"android_biometric\""));
    assert!(!raw.contains(PASSWORD));
}

#[test]
fn diagnostic_status_exposes_authoritative_export_and_clear_flags() {
    let unstarted = Core::new().diagnostic_status();
    assert!(!unstarted.can_export);
    assert!(!unstarted.can_clear);

    let mut f = Fixture::new();
    let fresh = f.core.diagnostic_status();
    assert!(fresh.has_logs == Some(false));
    assert!(!fresh.can_export);
    assert!(!fresh.can_clear);

    assert!(f.core.set_diagnostic_logging_enabled(true));
    let ready = f.core.diagnostic_status();
    assert!(ready.has_logs == Some(true));
    assert!(ready.can_export);
    assert!(ready.can_clear);

    f.platform.set_next_save(None);
    let export = f.core.export_diagnostic_logs().unwrap();
    let busy = f.core.diagnostic_status();
    assert!(busy.export_in_progress);
    assert!(!busy.can_export);
    assert!(!busy.can_clear);
    f.run(export);

    let after_cancel = f.core.diagnostic_status();
    assert!(!after_cancel.export_in_progress);
    assert!(after_cancel.can_export);
    assert!(after_cancel.can_clear);

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let log_path = f
            .dir
            .path()
            .join(DIAGNOSTICS_DIR_NAME)
            .join(DIAGNOSTICS_FILE_NAME);
        fs::set_permissions(&log_path, fs::Permissions::from_mode(0o000)).unwrap();
        let unreadable = f.core.diagnostic_status();
        assert!(unreadable.has_logs.is_none());
        assert!(unreadable.can_export);
        assert!(unreadable.can_clear);
        fs::set_permissions(&log_path, fs::Permissions::from_mode(0o600)).unwrap();
    }

    assert!(f.core.clear_diagnostic_logs().is_ok());
    let cleared = f.core.diagnostic_status();
    assert!(cleared.has_logs == Some(false));
    assert!(!cleared.can_export);
    assert!(!cleared.can_clear);

    assert!(f.core.set_color_style(ColorStyle::Ocean));
    assert!(f.core.diagnostic_status().can_export);
    f.run(f.core.shutdown());
    let stopped = f.core.diagnostic_status();
    assert!(!stopped.can_export);
    assert!(!stopped.can_clear);
}

#[test]
fn export_and_attachment_new_file_written_unexpected_promotes_to_outcome_uncertain() {
    use super::support::{entries, run_effect};

    // 1. Diagnostic export NewFileWritten Unexpected -> DiagnosticExportOutcome::OutcomeUncertain.
    let mut f = Fixture::new();
    assert!(f.core.set_diagnostic_logging_enabled(true));
    f.platform.set_next_save(Some("/syn/diag-unexpected.jsonl"));
    let mut start = f.core.export_diagnostic_logs().unwrap();
    let picked = run_effect(&f.core, &mut f.platform, start.effects.pop().unwrap())
        .0
        .unwrap();
    let write_reply = f.core.report(picked, 10);
    let [Effect::WriteNewFile { token, .. }] = write_reply.effects.as_slice() else {
        panic!("expected WriteNewFile for diagnostic export");
    };
    assert!(f.core.claim_effect(*token));
    let _ = f.core.report(
        Outcome::NewFileWritten {
            token: *token,
            result: Err(FileError::Unexpected),
        },
        11,
    );
    assert!(matches!(
        f.core.diagnostic_status().last_export,
        Some(DiagnosticExportOutcome::OutcomeUncertain)
    ));

    // 2. Attachment export NewFileWritten Unexpected -> AttachmentExportFailed(FileError::OutcomeUncertain).
    let mut f = Fixture::new();
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.root_mut().add_entry().add_attachment(
        "note.txt",
        Value::unprotected(b"synthetic attachment".to_vec()),
    );
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    f.platform.add_file("/syn/attachments.kdbx", &bytes, true);
    let vault_id = f.open("/syn/attachments.kdbx");
    f.unlock(&vault_id, PASSWORD);
    let session = f.core.workspace_start(1).unwrap().session;
    let entry = &entries(&f.core, &session, &Scope::All).unwrap()[0].id;
    let attachment = &f.core.workspace_attachments(&session, entry, None).unwrap()[0].id;
    f.platform.set_next_save(Some("/syn/att-unexpected.txt"));
    let mut start = f
        .core
        .workspace_export_attachment(&session, entry, None, attachment)
        .unwrap();
    let picked = run_effect(&f.core, &mut f.platform, start.effects.pop().unwrap())
        .0
        .unwrap();
    let write_reply = f.core.report(picked, 12);
    let [Effect::WriteNewFile { token, .. }] = write_reply.effects.as_slice() else {
        panic!("expected WriteNewFile for attachment export");
    };
    assert!(f.core.claim_effect(*token));
    let failed = f.core.report(
        Outcome::NewFileWritten {
            token: *token,
            result: Err(FileError::Unexpected),
        },
        13,
    );
    assert!(matches!(
        failed.events.as_slice(),
        [keeva_core::Event::AttachmentExportFailed(
            FileError::OutcomeUncertain
        )]
    ));
}
