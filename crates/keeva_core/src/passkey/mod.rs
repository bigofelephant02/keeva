//! Transport-agnostic WebAuthn / FIDO2 syncable passkeys domain.
//! Compatible with community KDBX 4.0/4.1 `KPEX_PASSKEY_*` entry fields.

pub mod cbor;
pub mod crypto;
pub mod schema;
pub mod service;
pub mod types;

#[cfg(test)]
mod tests;

pub use schema::{
    FIELD_CREDENTIAL_ID, FIELD_PREFIX, FIELD_PRIVATE_KEY_PEM, FIELD_RELYING_PARTY,
    FIELD_USER_DISPLAY_NAME, FIELD_USER_HANDLE, FIELD_USERNAME, is_passkey_field, read_record,
    read_summary, remove_passkey_fields, write_record,
};
pub use service::{
    create_passkey_artifact, find_matching_credentials, has_excluded_credential,
    parse_assert_options, parse_create_options, sign_passkey_assertion,
};
pub use types::{
    ParsedAssertOptions, ParsedCreateOptions, PasskeyCallerOrigin, PasskeyError, PasskeyMatch,
    PasskeyRecord, PasskeySummary,
};
