//! Community KDBX 4.0/4.1 `KPEX_PASSKEY_*` field mapping.

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keepass::db::{Entry, EntryRef};
use zeroize::Zeroizing;

use super::types::{PasskeyError, PasskeyRecord, PasskeySummary};

pub const FIELD_PREFIX: &str = "KPEX_PASSKEY_";
pub const FIELD_CREDENTIAL_ID: &str = "KPEX_PASSKEY_CREDENTIAL_ID";
pub const FIELD_PRIVATE_KEY_PEM: &str = "KPEX_PASSKEY_PRIVATE_KEY_PEM";
pub const FIELD_RELYING_PARTY: &str = "KPEX_PASSKEY_RELYING_PARTY";
pub const FIELD_USER_HANDLE: &str = "KPEX_PASSKEY_USER_HANDLE";
pub const FIELD_USERNAME: &str = "KPEX_PASSKEY_USERNAME";
pub const FIELD_USER_DISPLAY_NAME: &str = "KPEX_PASSKEY_USER_DISPLAY_NAME";

pub fn is_passkey_field(name: &str) -> bool {
    name.get(..FIELD_PREFIX.len())
        .is_some_and(|prefix| prefix.eq_ignore_ascii_case(FIELD_PREFIX))
}

fn decode_b64url_flexible(raw: &str) -> Option<Vec<u8>> {
    let trimmed = raw.trim().trim_end_matches('=');
    if trimmed.is_empty() {
        return None;
    }
    URL_SAFE_NO_PAD.decode(trimmed).ok()
}

/// Reads non-secret passkey metadata from an entry without copying private key bytes.
pub fn read_summary(entry: &EntryRef<'_>) -> Option<PasskeySummary> {
    let cred_raw = entry.fields.get(FIELD_CREDENTIAL_ID)?.get().trim();
    let rp_id = entry.fields.get(FIELD_RELYING_PARTY)?.get().trim();
    let user_handle_raw = entry.fields.get(FIELD_USER_HANDLE)?.get().trim();
    let username = entry.fields.get(FIELD_USERNAME)?.get().trim();
    let pem_present = entry
        .fields
        .get(FIELD_PRIVATE_KEY_PEM)
        .is_some_and(|v| !v.get().trim().is_empty());

    if !pem_present || rp_id.is_empty() || username.is_empty() {
        return None;
    }
    let cred_bytes = decode_b64url_flexible(cred_raw)?;
    let _user_handle_bytes = decode_b64url_flexible(user_handle_raw)?;
    let user_display_name = entry
        .fields
        .get(FIELD_USER_DISPLAY_NAME)
        .map(|v| v.get().trim())
        .filter(|s| !s.is_empty())
        .map(str::to_owned);

    Some(PasskeySummary {
        rp_id: rp_id.to_ascii_lowercase(),
        username: username.to_owned(),
        user_display_name,
        credential_id: URL_SAFE_NO_PAD.encode(cred_bytes),
    })
}

/// Reads the full passkey record including the `Zeroizing` private key PEM.
pub fn read_record(entry: &EntryRef<'_>) -> Result<Option<PasskeyRecord>, PasskeyError> {
    let has_any = entry.fields.keys().any(|k| is_passkey_field(k));
    if !has_any {
        return Ok(None);
    }
    let cred_raw = entry
        .fields
        .get(FIELD_CREDENTIAL_ID)
        .map(|v| v.get().trim())
        .unwrap_or_default();
    let rp_id = entry
        .fields
        .get(FIELD_RELYING_PARTY)
        .map(|v| v.get().trim())
        .unwrap_or_default();
    let user_handle_raw = entry
        .fields
        .get(FIELD_USER_HANDLE)
        .map(|v| v.get().trim())
        .unwrap_or_default();
    let username = entry
        .fields
        .get(FIELD_USERNAME)
        .map(|v| v.get().trim())
        .unwrap_or_default();
    let pem = entry
        .fields
        .get(FIELD_PRIVATE_KEY_PEM)
        .map(|v| Zeroizing::new(v.get().clone()))
        .ok_or(PasskeyError::InvalidKeyMaterial)?;

    if rp_id.is_empty() || username.is_empty() || pem.trim().is_empty() {
        return Err(PasskeyError::InvalidKeyMaterial);
    }
    let credential_id = decode_b64url_flexible(cred_raw).ok_or(PasskeyError::InvalidKeyMaterial)?;
    let user_handle =
        decode_b64url_flexible(user_handle_raw).ok_or(PasskeyError::InvalidKeyMaterial)?;
    let user_display_name = entry
        .fields
        .get(FIELD_USER_DISPLAY_NAME)
        .map(|v| v.get().trim())
        .filter(|s| !s.is_empty())
        .map(str::to_owned);

    Ok(Some(PasskeyRecord {
        credential_id_b64: URL_SAFE_NO_PAD.encode(&credential_id),
        credential_id,
        rp_id: rp_id.to_ascii_lowercase(),
        user_handle_b64: URL_SAFE_NO_PAD.encode(&user_handle),
        user_handle,
        username: username.to_owned(),
        user_display_name,
        private_key_pem: pem,
    }))
}

/// Writes all `KPEX_PASSKEY_*` fields into an entry.
/// `KPEX_PASSKEY_PRIVATE_KEY_PEM` is always written with `Protected="True"`.
pub fn write_record(entry: &mut Entry, record: &PasskeyRecord) {
    remove_passkey_fields(entry);
    entry.set_unprotected(FIELD_CREDENTIAL_ID, record.credential_id_b64.as_str());
    entry.set_protected(FIELD_PRIVATE_KEY_PEM, record.private_key_pem.as_str());
    entry.set_unprotected(FIELD_RELYING_PARTY, record.rp_id.as_str());
    entry.set_unprotected(FIELD_USER_HANDLE, record.user_handle_b64.as_str());
    entry.set_unprotected(FIELD_USERNAME, record.username.as_str());
    if let Some(display_name) = record
        .user_display_name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        entry.set_unprotected(FIELD_USER_DISPLAY_NAME, display_name);
    }
}

/// Removes all `KPEX_PASSKEY_*` fields (case-insensitive prefix) from an entry.
pub fn remove_passkey_fields(entry: &mut Entry) {
    entry.fields.retain(|name, _| !is_passkey_field(name));
}
