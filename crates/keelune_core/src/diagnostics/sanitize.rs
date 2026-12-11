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
    !matches!(
        op,
        DiagnosticOp::SettingsSave | DiagnosticOp::DiagnosticExport | DiagnosticOp::DiagnosticClear
    )
}

fn allows_related_op_id(op: DiagnosticOp) -> bool {
    matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::UnlockPassword
            | DiagnosticOp::UnlockQuick
    )
}

fn allows_identity_fingerprint(op: DiagnosticOp) -> bool {
    matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::OpenVault
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::CreateVault
            | DiagnosticOp::UnlockPassword
            | DiagnosticOp::UnlockQuick
            | DiagnosticOp::SafeSave
    )
}

fn allows_system_error(op: DiagnosticOp, outcome: DiagnosticOutcome) -> bool {
    !matches!(
        op,
        DiagnosticOp::Lock
            | DiagnosticOp::CloseWindow
            | DiagnosticOp::Quit
            | DiagnosticOp::SettingsSave
            | DiagnosticOp::DiagnosticClear
    ) && matches!(
        outcome,
        DiagnosticOutcome::Failed
            | DiagnosticOutcome::Cancelled
            | DiagnosticOutcome::Revoked
            | DiagnosticOutcome::Uncertain
            | DiagnosticOutcome::Unresolved
    )
}

fn filter_meta_for_op(op: DiagnosticOp, mut meta: DiagnosticMeta) -> Option<DiagnosticMeta> {
    if !matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::OpenVault
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::CreateVault
    ) {
        meta.kdbx_minor = None;
        meta.kdf = None;
    }
    if !matches!(op, DiagnosticOp::UnlockPassword | DiagnosticOp::UnlockQuick) {
        meta.quick = None;
    }
    if !matches!(
        op,
        DiagnosticOp::UnlockPassword | DiagnosticOp::UnlockQuick | DiagnosticOp::CreateVault
    ) {
        meta.has_key_file = None;
    }
    if !matches!(
        op,
        DiagnosticOp::StartupRestore
            | DiagnosticOp::OpenVault
            | DiagnosticOp::RetryVault
            | DiagnosticOp::ReauthorizeVault
            | DiagnosticOp::ReloadVault
            | DiagnosticOp::UnlockPassword
            | DiagnosticOp::UnlockQuick
    ) {
        meta.writable = None;
    }
    if !matches!(op, DiagnosticOp::CloseWindow | DiagnosticOp::Quit) {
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
    if !chunk.ends_with(b"\n") {
        return None;
    }
    let body = chunk
        .strip_suffix(b"\n")?
        .strip_suffix(b"\r")
        .unwrap_or_else(|| chunk.strip_suffix(b"\n").unwrap_or(chunk));
    let text = std::str::from_utf8(body).ok()?.trim();
    if text.is_empty() {
        return None;
    }
    let mut record = serde_json::from_str::<DiagnosticRecord>(text).ok()?;
    sanitize_record(&mut record);
    Some(record)
}
