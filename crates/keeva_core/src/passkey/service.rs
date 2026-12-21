//! Pure WebAuthn option parsing, vault passkey matching, registration, and assertion signing.

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keepass::{Database, db::fields};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use super::{
    cbor::{encode_es256_cose_key, encode_none_attestation_object},
    crypto::{
        COSE_ALG_ES256, ClientDataKind, build_assertion_auth_data, build_client_data_json,
        build_registration_auth_data, generate_credential_id, generate_p256_keypair,
        sign_es256_der, validate_rp_id, validate_rp_id_for_browser_origin,
    },
    schema::read_summary,
    types::{
        ParsedAssertOptions, ParsedCreateOptions, PasskeyCallerOrigin, PasskeyError, PasskeyMatch,
        PasskeyRecord,
    },
};
use crate::session::workspace::trash_groups;

const MAX_REQUEST_JSON_BYTES: usize = 64 * 1024;
const MAX_DESCRIPTOR_COUNT: usize = 128;
const MAX_USER_ID_BYTES: usize = 64;
const MIN_CHALLENGE_BYTES: usize = 16;

fn decode_b64url_nonempty(raw: &str) -> Result<(Vec<u8>, String), PasskeyError> {
    let trimmed = raw.trim().trim_end_matches('=');
    if trimmed.is_empty() {
        return Err(PasskeyError::InvalidRequest);
    }
    let bytes = URL_SAFE_NO_PAD
        .decode(trimmed)
        .map_err(|_| PasskeyError::InvalidRequest)?;
    if bytes.is_empty() {
        return Err(PasskeyError::InvalidRequest);
    }
    Ok((bytes, trimmed.to_owned()))
}

fn parse_descriptor_ids(value: Option<&Value>) -> Result<Vec<Vec<u8>>, PasskeyError> {
    let Some(list) = value else {
        return Ok(Vec::new());
    };
    let arr = list.as_array().ok_or(PasskeyError::InvalidRequest)?;
    if arr.len() > MAX_DESCRIPTOR_COUNT {
        return Err(PasskeyError::InvalidRequest);
    }
    let mut ids = Vec::with_capacity(arr.len());
    for item in arr {
        let Some(obj) = item.as_object() else {
            return Err(PasskeyError::InvalidRequest);
        };
        if let Some(kind) = obj.get("type").and_then(Value::as_str)
            && kind != "public-key"
        {
            continue;
        }
        let id_str = obj
            .get("id")
            .and_then(Value::as_str)
            .ok_or(PasskeyError::InvalidRequest)?;
        let (bytes, _) = decode_b64url_nonempty(id_str)?;
        ids.push(bytes);
    }
    Ok(ids)
}

fn resolve_and_validate_rp_id(
    raw_rp_id: Option<&str>,
    caller: &PasskeyCallerOrigin,
) -> Result<String, PasskeyError> {
    let candidate = match (raw_rp_id.map(str::trim).filter(|s| !s.is_empty()), caller) {
        (Some(rp), _) => rp,
        (None, PasskeyCallerOrigin::BrowserHttps { host, .. }) => host.as_str(),
        (None, PasskeyCallerOrigin::AndroidApp { .. }) => return Err(PasskeyError::InvalidRequest),
    };
    let rp_id = validate_rp_id(candidate)?;
    if let PasskeyCallerOrigin::BrowserHttps { host, .. } = caller {
        validate_rp_id_for_browser_origin(&rp_id, host)?;
    }
    Ok(rp_id)
}

pub fn parse_create_options(
    request_json: &str,
    caller: &PasskeyCallerOrigin,
) -> Result<ParsedCreateOptions, PasskeyError> {
    if request_json.is_empty() || request_json.len() > MAX_REQUEST_JSON_BYTES {
        return Err(PasskeyError::InvalidRequest);
    }
    let root: Value =
        serde_json::from_str(request_json).map_err(|_| PasskeyError::InvalidRequest)?;
    let obj = root.as_object().ok_or(PasskeyError::InvalidRequest)?;

    let rp = obj
        .get("rp")
        .and_then(Value::as_object)
        .ok_or(PasskeyError::InvalidRequest)?;
    let rp_id = resolve_and_validate_rp_id(rp.get("id").and_then(Value::as_str), caller)?;
    let rp_name = rp
        .get("name")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(&rp_id)
        .to_owned();

    let user = obj
        .get("user")
        .and_then(Value::as_object)
        .ok_or(PasskeyError::InvalidRequest)?;
    let (user_id, user_id_b64) = decode_b64url_nonempty(
        user.get("id")
            .and_then(Value::as_str)
            .ok_or(PasskeyError::InvalidRequest)?,
    )?;
    if user_id.len() > MAX_USER_ID_BYTES {
        return Err(PasskeyError::InvalidRequest);
    }
    let user_name = user
        .get("name")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.chars().any(char::is_control))
        .ok_or(PasskeyError::InvalidRequest)?
        .to_owned();
    let user_display_name = user
        .get("displayName")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.chars().any(char::is_control))
        .map(str::to_owned);

    let (challenge_bytes, challenge_b64) = decode_b64url_nonempty(
        obj.get("challenge")
            .and_then(Value::as_str)
            .ok_or(PasskeyError::InvalidRequest)?,
    )?;
    if challenge_bytes.len() < MIN_CHALLENGE_BYTES {
        return Err(PasskeyError::InvalidRequest);
    }

    if let Some(params) = obj.get("pubKeyCredParams") {
        let params = params.as_array().ok_or(PasskeyError::InvalidRequest)?;
        if !params.is_empty() {
            let supports_es256 = params.iter().any(|item| {
                item.get("type").and_then(Value::as_str) == Some("public-key")
                    && item.get("alg").and_then(Value::as_i64) == Some(COSE_ALG_ES256)
            });
            if !supports_es256 {
                return Err(PasskeyError::UnsupportedAlgorithm);
            }
        }
    }

    let exclude_credential_ids = parse_descriptor_ids(obj.get("excludeCredentials"))?;
    let cred_props_requested = obj
        .get("extensions")
        .and_then(Value::as_object)
        .and_then(|ext| ext.get("credProps"))
        .and_then(Value::as_bool)
        .unwrap_or(false);

    Ok(ParsedCreateOptions {
        rp_id,
        rp_name,
        user_id,
        user_id_b64,
        user_name,
        user_display_name,
        challenge_b64,
        exclude_credential_ids,
        cred_props_requested,
    })
}

pub fn parse_assert_options(
    request_json: &str,
    caller: &PasskeyCallerOrigin,
) -> Result<ParsedAssertOptions, PasskeyError> {
    if request_json.is_empty() || request_json.len() > MAX_REQUEST_JSON_BYTES {
        return Err(PasskeyError::InvalidRequest);
    }
    let root: Value =
        serde_json::from_str(request_json).map_err(|_| PasskeyError::InvalidRequest)?;
    let obj = root.as_object().ok_or(PasskeyError::InvalidRequest)?;
    let rp_id = resolve_and_validate_rp_id(obj.get("rpId").and_then(Value::as_str), caller)?;
    let (challenge_bytes, challenge_b64) = decode_b64url_nonempty(
        obj.get("challenge")
            .and_then(Value::as_str)
            .ok_or(PasskeyError::InvalidRequest)?,
    )?;
    if challenge_bytes.len() < MIN_CHALLENGE_BYTES {
        return Err(PasskeyError::InvalidRequest);
    }
    let allow_credential_ids = parse_descriptor_ids(obj.get("allowCredentials"))?;
    Ok(ParsedAssertOptions {
        rp_id,
        challenge_b64,
        allow_credential_ids,
    })
}

/// Finds all non-trashed entries matching `rp_id` (and `allow_credential_ids` when non-empty).
pub fn find_matching_credentials(
    database: &Database,
    rp_id: &str,
    allow_credential_ids: &[Vec<u8>],
) -> Vec<PasskeyMatch> {
    let trash = trash_groups(database);
    let target_rp = rp_id.trim().to_ascii_lowercase();
    let allow_b64: Vec<String> = allow_credential_ids
        .iter()
        .map(|id| URL_SAFE_NO_PAD.encode(id))
        .collect();
    let mut matches = Vec::new();
    for entry in database.iter_all_entries() {
        if trash.contains(&entry.parent().id()) {
            continue;
        }
        let Some(summary) = read_summary(&entry) else {
            continue;
        };
        if !summary.rp_id.eq_ignore_ascii_case(&target_rp) {
            continue;
        }
        if !allow_b64.is_empty() && !allow_b64.iter().any(|id| id == &summary.credential_id) {
            continue;
        }
        let entry_title = entry
            .fields
            .get(fields::TITLE)
            .map(|v| v.get().trim().to_owned())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| summary.rp_id.clone());
        matches.push(PasskeyMatch {
            entry_id: entry.id(),
            entry_title,
            summary,
        });
    }
    matches.sort_by(|a, b| {
        a.summary
            .username
            .to_lowercase()
            .cmp(&b.summary.username.to_lowercase())
            .then_with(|| {
                a.entry_title
                    .to_lowercase()
                    .cmp(&b.entry_title.to_lowercase())
            })
    });
    matches
}

pub fn has_excluded_credential(
    database: &Database,
    rp_id: &str,
    exclude_credential_ids: &[Vec<u8>],
) -> bool {
    if exclude_credential_ids.is_empty() {
        return false;
    }
    !find_matching_credentials(database, rp_id, exclude_credential_ids).is_empty()
}

/// Generates a new passkey record and its WebAuthn `registrationResponseJson`.
/// When `client_data_hash` is `Some`, emits empty `clientDataJSON` per Chromium override contract.
pub fn create_passkey_artifact(
    parsed: &ParsedCreateOptions,
    caller: &PasskeyCallerOrigin,
    client_data_hash: Option<[u8; 32]>,
) -> Result<(PasskeyRecord, Zeroizing<String>), PasskeyError> {
    let keypair = generate_p256_keypair()?;
    let credential_id = generate_credential_id()?;
    let credential_id_b64 = URL_SAFE_NO_PAD.encode(&credential_id);
    let cose_key = encode_es256_cose_key(&keypair.public_x, &keypair.public_y);
    let auth_data = build_registration_auth_data(&parsed.rp_id, &credential_id, &cose_key)?;
    let attestation_object = encode_none_attestation_object(&auth_data);

    let client_data_json_b64 = if client_data_hash.is_some() {
        String::new()
    } else {
        let client_data = build_client_data_json(
            ClientDataKind::Create,
            &parsed.challenge_b64,
            caller.origin_str(),
            caller.android_package_for_client_data(),
        );
        URL_SAFE_NO_PAD.encode(&client_data)
    };

    let client_extension_results = if parsed.cred_props_requested {
        json!({ "credProps": { "rk": true } })
    } else {
        json!({})
    };

    let response = json!({
        "id": credential_id_b64,
        "rawId": credential_id_b64,
        "type": "public-key",
        "authenticatorAttachment": "platform",
        "response": {
            "clientDataJSON": client_data_json_b64,
            "attestationObject": URL_SAFE_NO_PAD.encode(&attestation_object),
            "transports": ["internal", "hybrid"],
            "authenticatorData": URL_SAFE_NO_PAD.encode(&auth_data),
            "publicKeyAlgorithm": COSE_ALG_ES256,
            "publicKey": URL_SAFE_NO_PAD.encode(&keypair.spki_der),
        },
        "clientExtensionResults": client_extension_results,
    });
    let response_json =
        Zeroizing::new(serde_json::to_string(&response).map_err(|_| PasskeyError::CryptoError)?);

    let record = PasskeyRecord {
        credential_id,
        credential_id_b64,
        rp_id: parsed.rp_id.clone(),
        user_handle: parsed.user_id.clone(),
        user_handle_b64: parsed.user_id_b64.clone(),
        username: parsed.user_name.clone(),
        user_display_name: parsed.user_display_name.clone(),
        private_key_pem: keypair.private_key_pem,
    };
    Ok((record, response_json))
}

/// Signs a WebAuthn assertion and returns `authenticationResponseJson`.
/// When `client_data_hash` is `Some`, signs `authData || client_data_hash` and emits empty `clientDataJSON`.
pub fn sign_passkey_assertion(
    record: &PasskeyRecord,
    parsed: &ParsedAssertOptions,
    caller: &PasskeyCallerOrigin,
    client_data_hash: Option<[u8; 32]>,
) -> Result<Zeroizing<String>, PasskeyError> {
    if !record.rp_id.eq_ignore_ascii_case(&parsed.rp_id) {
        return Err(PasskeyError::RpIdMismatch);
    }
    let auth_data = build_assertion_auth_data(&parsed.rp_id);
    let (cd_hash, client_data_json_b64) = match client_data_hash {
        Some(hash) => (hash, String::new()),
        None => {
            let client_data = build_client_data_json(
                ClientDataKind::Get,
                &parsed.challenge_b64,
                caller.origin_str(),
                caller.android_package_for_client_data(),
            );
            let hash: [u8; 32] = Sha256::digest(&client_data).into();
            (hash, URL_SAFE_NO_PAD.encode(&client_data))
        }
    };
    let signature_der = sign_es256_der(record.private_key_pem.as_str(), &auth_data, &cd_hash)?;

    let mut response_fields = serde_json::Map::new();
    response_fields.insert("clientDataJSON".into(), Value::String(client_data_json_b64));
    response_fields.insert(
        "authenticatorData".into(),
        Value::String(URL_SAFE_NO_PAD.encode(&auth_data)),
    );
    response_fields.insert(
        "signature".into(),
        Value::String(URL_SAFE_NO_PAD.encode(&signature_der)),
    );
    if !record.user_handle_b64.is_empty() {
        response_fields.insert(
            "userHandle".into(),
            Value::String(record.user_handle_b64.clone()),
        );
    }

    let payload = json!({
        "id": record.credential_id_b64,
        "rawId": record.credential_id_b64,
        "type": "public-key",
        "authenticatorAttachment": "platform",
        "response": Value::Object(response_fields),
        "clientExtensionResults": {},
    });
    serde_json::to_string(&payload)
        .map(Zeroizing::new)
        .map_err(|_| PasskeyError::CryptoError)
}
