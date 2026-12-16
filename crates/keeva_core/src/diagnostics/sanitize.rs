//! Strict field-whitelist sanitization and complete-line JSONL parsing.

use super::model::{DiagnosticMeta, DiagnosticOp, DiagnosticOutcome, DiagnosticRecord};

fn is_canonical_uuid(raw: &str) -> bool {
    uuid::Uuid::parse_str(raw)
        .ok()
        .is_some_and(|u| u.hyphenated().to_string() == raw)
}

fn is_valid_fingerprint(fp: &str) -> bool {
    fp.len() == 8 && fp.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn allows_vault_id(op: DiagnosticOp) -> bool {
    match op {
        DiagnosticOp::StartupRestore
        | DiagnosticOp::OpenVault
        | DiagnosticOp::RetryVault
        | DiagnosticOp::ReauthorizeVault
        | DiagnosticOp::ReloadVault
        | DiagnosticOp::ChooseKeyFile
        | DiagnosticOp::CreateVault
        | DiagnosticOp::UnlockPassword
        | DiagnosticOp::UnlockQuick
        | DiagnosticOp::QuickUnlockEnroll
        | DiagnosticOp::QuickUnlockDisable
        | DiagnosticOp::Lock
        | DiagnosticOp::CloseWindow
        | DiagnosticOp::Quit
        | DiagnosticOp::SafeSave
        | DiagnosticOp::ClipboardWrite
        | DiagnosticOp::ClipboardClear
        | DiagnosticOp::AttachmentExport
        | DiagnosticOp::VaultImport
        | DiagnosticOp::VaultExport => true,
        DiagnosticOp::SettingsSave
        | DiagnosticOp::DiagnosticExport
        | DiagnosticOp::DiagnosticClear => false,
    }
}

fn allows_related_op_id(op: DiagnosticOp) -> bool {
    match op {
        DiagnosticOp::StartupRestore
        | DiagnosticOp::RetryVault
        | DiagnosticOp::ReauthorizeVault
        | DiagnosticOp::ReloadVault
        | DiagnosticOp::UnlockPassword
        | DiagnosticOp::UnlockQuick => true,
        DiagnosticOp::OpenVault
        | DiagnosticOp::ChooseKeyFile
        | DiagnosticOp::CreateVault
        | DiagnosticOp::QuickUnlockEnroll
        | DiagnosticOp::QuickUnlockDisable
        | DiagnosticOp::Lock
        | DiagnosticOp::CloseWindow
        | DiagnosticOp::Quit
        | DiagnosticOp::SafeSave
        | DiagnosticOp::ClipboardWrite
        | DiagnosticOp::ClipboardClear
        | DiagnosticOp::AttachmentExport
        | DiagnosticOp::VaultImport
        | DiagnosticOp::VaultExport
        | DiagnosticOp::SettingsSave
        | DiagnosticOp::DiagnosticExport
        | DiagnosticOp::DiagnosticClear => false,
    }
}

fn allows_identity_fingerprint(op: DiagnosticOp) -> bool {
    match op {
        DiagnosticOp::StartupRestore
        | DiagnosticOp::OpenVault
        | DiagnosticOp::RetryVault
        | DiagnosticOp::ReauthorizeVault
        | DiagnosticOp::ReloadVault
        | DiagnosticOp::CreateVault
        | DiagnosticOp::UnlockPassword
        | DiagnosticOp::UnlockQuick
        | DiagnosticOp::SafeSave => true,
        DiagnosticOp::ChooseKeyFile
        | DiagnosticOp::QuickUnlockEnroll
        | DiagnosticOp::QuickUnlockDisable
        | DiagnosticOp::Lock
        | DiagnosticOp::CloseWindow
        | DiagnosticOp::Quit
        | DiagnosticOp::ClipboardWrite
        | DiagnosticOp::ClipboardClear
        | DiagnosticOp::AttachmentExport
        | DiagnosticOp::VaultImport
        | DiagnosticOp::VaultExport
        | DiagnosticOp::SettingsSave
        | DiagnosticOp::DiagnosticExport
        | DiagnosticOp::DiagnosticClear => false,
    }
}

fn allows_system_error(op: DiagnosticOp, outcome: DiagnosticOutcome) -> bool {
    let op_allowed = match op {
        DiagnosticOp::StartupRestore
        | DiagnosticOp::OpenVault
        | DiagnosticOp::RetryVault
        | DiagnosticOp::ReauthorizeVault
        | DiagnosticOp::ReloadVault
        | DiagnosticOp::ChooseKeyFile
        | DiagnosticOp::CreateVault
        | DiagnosticOp::UnlockPassword
        | DiagnosticOp::UnlockQuick
        | DiagnosticOp::QuickUnlockEnroll
        | DiagnosticOp::QuickUnlockDisable
        | DiagnosticOp::SafeSave
        | DiagnosticOp::ClipboardWrite
        | DiagnosticOp::ClipboardClear
        | DiagnosticOp::AttachmentExport
        | DiagnosticOp::VaultImport
        | DiagnosticOp::VaultExport
        | DiagnosticOp::DiagnosticExport => true,
        DiagnosticOp::Lock
        | DiagnosticOp::CloseWindow
        | DiagnosticOp::Quit
        | DiagnosticOp::SettingsSave
        | DiagnosticOp::DiagnosticClear => false,
    };
    let outcome_allowed = match outcome {
        DiagnosticOutcome::Failed
        | DiagnosticOutcome::Cancelled
        | DiagnosticOutcome::Revoked
        | DiagnosticOutcome::Uncertain
        | DiagnosticOutcome::Unresolved => true,
        DiagnosticOutcome::Started
        | DiagnosticOutcome::Succeeded
        | DiagnosticOutcome::Blocked
        | DiagnosticOutcome::Skipped
        | DiagnosticOutcome::ConfirmRequired
        | DiagnosticOutcome::Waiting
        | DiagnosticOutcome::Allowed => false,
    };
    op_allowed && outcome_allowed
}

fn filter_meta_for_op(op: DiagnosticOp, mut meta: DiagnosticMeta) -> Option<DiagnosticMeta> {
    let (allow_kdbx_kdf, allow_quick, allow_key_file, allow_writable, allow_can_save) = match op {
        DiagnosticOp::StartupRestore
        | DiagnosticOp::OpenVault
        | DiagnosticOp::RetryVault
        | DiagnosticOp::ReauthorizeVault
        | DiagnosticOp::ReloadVault => (true, false, false, true, false),
        DiagnosticOp::CreateVault => (true, false, true, false, false),
        DiagnosticOp::UnlockPassword | DiagnosticOp::UnlockQuick => {
            (false, true, true, true, false)
        }
        DiagnosticOp::CloseWindow | DiagnosticOp::Quit => (false, false, false, false, true),
        DiagnosticOp::ChooseKeyFile
        | DiagnosticOp::QuickUnlockEnroll
        | DiagnosticOp::QuickUnlockDisable
        | DiagnosticOp::Lock
        | DiagnosticOp::SafeSave
        | DiagnosticOp::ClipboardWrite
        | DiagnosticOp::ClipboardClear
        | DiagnosticOp::AttachmentExport
        | DiagnosticOp::VaultImport
        | DiagnosticOp::VaultExport
        | DiagnosticOp::SettingsSave
        | DiagnosticOp::DiagnosticExport
        | DiagnosticOp::DiagnosticClear => (false, false, false, false, false),
    };
    if !allow_kdbx_kdf {
        meta.kdbx_minor = None;
        meta.kdf = None;
    }
    if !allow_quick {
        meta.quick = None;
    }
    if !allow_key_file {
        meta.has_key_file = None;
    }
    if !allow_writable {
        meta.writable = None;
    }
    if !allow_can_save {
        meta.can_save = None;
    }
    (!meta.is_empty()).then_some(meta)
}

pub(super) fn sanitize_record(record: &mut DiagnosticRecord) {
    record.vault_id = record
        .vault_id
        .take()
        .filter(|id| allows_vault_id(record.op) && is_canonical_uuid(id));
    if !allows_related_op_id(record.op) {
        record.related_op_id = None;
    }
    record.identity_fingerprint = record
        .identity_fingerprint
        .take()
        .filter(|fp| allows_identity_fingerprint(record.op) && is_valid_fingerprint(fp));
    if !allows_system_error(record.op, record.outcome) {
        record.system_error = None;
    }
    record.meta = record
        .meta
        .take()
        .and_then(|meta| filter_meta_for_op(record.op, meta));
}

pub(super) fn parse_complete_line(chunk: &[u8]) -> Option<DiagnosticRecord> {
    let without_lf = chunk.strip_suffix(b"\n")?;
    let body = without_lf.strip_suffix(b"\r").unwrap_or(without_lf);
    if body.contains(&b'\n') || body.contains(&b'\r') {
        return None;
    }
    let text = std::str::from_utf8(body).ok()?.trim();
    if text.is_empty() {
        return None;
    }
    let mut record = serde_json::from_str::<DiagnosticRecord>(text).ok()?;
    sanitize_record(&mut record);
    Some(record)
}
