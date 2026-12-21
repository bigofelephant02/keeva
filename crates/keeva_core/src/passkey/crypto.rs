//! Pure-Rust ES256 (P-256) key generation, PEM codecs, signing, and RP ID/origin validation.

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use p256::{
    SecretKey,
    ecdsa::{Signature, SigningKey, signature::Signer},
    pkcs8::{DecodePrivateKey, EncodePrivateKey, EncodePublicKey, LineEnding},
};
use serde_json::{Map, Value};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use super::types::{PasskeyCallerOrigin, PasskeyError};
use crate::autofill::system::parse_calling_origin;

/// Flags for syncable passkey registration: UP (0x01) | UV (0x04) | BE (0x08) | BS (0x10) | AT (0x40).
pub const FLAGS_CREATE: u8 = 0x5d;
/// Flags for syncable passkey assertion: UP (0x01) | UV (0x04) | BE (0x08) | BS (0x10).
pub const FLAGS_ASSERT: u8 = 0x1d;
/// All-zero AAGUID for `"none"` attestation.
pub const AAGUID_NONE: [u8; 16] = [0u8; 16];
pub const COSE_ALG_ES256: i64 = -7;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClientDataKind {
    Create,
    Get,
}

impl ClientDataKind {
    fn as_str(self) -> &'static str {
        match self {
            Self::Create => "webauthn.create",
            Self::Get => "webauthn.get",
        }
    }
}

pub struct GeneratedKeyPair {
    pub private_key_pem: Zeroizing<String>,
    pub public_x: [u8; 32],
    pub public_y: [u8; 32],
    pub spki_der: Vec<u8>,
}

/// Generates a new NIST P-256 keypair using OS CSPRNG (`getrandom`) and rejection sampling.
pub fn generate_p256_keypair() -> Result<GeneratedKeyPair, PasskeyError> {
    let mut scalar = Zeroizing::new([0u8; 32]);
    let secret = loop {
        getrandom::fill(&mut *scalar).map_err(|_| PasskeyError::CryptoError)?;
        if let Ok(key) = SecretKey::from_slice(&*scalar) {
            break key;
        }
    };
    let pem = secret
        .to_pkcs8_pem(LineEnding::LF)
        .map_err(|_| PasskeyError::CryptoError)?;
    let private_key_pem = Zeroizing::new(pem.to_string());
    let public = secret.public_key();
    let uncompressed = public.to_sec1_bytes();
    if uncompressed.len() != 65 || uncompressed[0] != 0x04 {
        return Err(PasskeyError::CryptoError);
    }
    let mut public_x = [0u8; 32];
    let mut public_y = [0u8; 32];
    public_x.copy_from_slice(&uncompressed[1..33]);
    public_y.copy_from_slice(&uncompressed[33..65]);
    let spki_der = public
        .to_public_key_der()
        .map_err(|_| PasskeyError::CryptoError)?
        .as_bytes()
        .to_vec();
    Ok(GeneratedKeyPair {
        private_key_pem,
        public_x,
        public_y,
        spki_der,
    })
}

pub fn generate_credential_id() -> Result<Vec<u8>, PasskeyError> {
    let mut bytes = vec![0u8; 32];
    getrandom::fill(&mut bytes).map_err(|_| PasskeyError::CryptoError)?;
    Ok(bytes)
}

/// Parses a PKCS#8 PEM P-256 private key, falling back to SEC1 PEM for third-party KDBX interop.
pub fn decode_private_key_pem(pem: &str) -> Result<SecretKey, PasskeyError> {
    let trimmed = pem.trim();
    if let Ok(key) = SecretKey::from_pkcs8_pem(trimmed) {
        return Ok(key);
    }
    SecretKey::from_sec1_pem(trimmed).map_err(|_| PasskeyError::InvalidKeyMaterial)
}

/// Signs `auth_data || client_data_hash` with ES256 and returns low-S normalized ASN.1 DER bytes.
pub fn sign_es256_der(
    private_key_pem: &str,
    auth_data: &[u8],
    client_data_hash: &[u8; 32],
) -> Result<Vec<u8>, PasskeyError> {
    let secret = decode_private_key_pem(private_key_pem)?;
    let signing_key = SigningKey::from(secret);
    let mut message = Vec::with_capacity(auth_data.len() + 32);
    message.extend_from_slice(auth_data);
    message.extend_from_slice(client_data_hash);
    let signature: Signature = signing_key.sign(&message);
    let normalized = signature.normalize_s().unwrap_or(signature);
    Ok(normalized.to_der().as_bytes().to_vec())
}

pub fn build_registration_auth_data(
    rp_id: &str,
    credential_id: &[u8],
    cose_key_cbor: &[u8],
) -> Result<Vec<u8>, PasskeyError> {
    let cred_len = u16::try_from(credential_id.len()).map_err(|_| PasskeyError::InvalidRequest)?;
    let mut out =
        Vec::with_capacity(32 + 1 + 4 + 16 + 2 + credential_id.len() + cose_key_cbor.len());
    out.extend_from_slice(&Sha256::digest(rp_id.as_bytes()));
    out.push(FLAGS_CREATE);
    out.extend_from_slice(&0u32.to_be_bytes());
    out.extend_from_slice(&AAGUID_NONE);
    out.extend_from_slice(&cred_len.to_be_bytes());
    out.extend_from_slice(credential_id);
    out.extend_from_slice(cose_key_cbor);
    Ok(out)
}

pub fn build_assertion_auth_data(rp_id: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(37);
    out.extend_from_slice(&Sha256::digest(rp_id.as_bytes()));
    out.push(FLAGS_ASSERT);
    out.extend_from_slice(&0u32.to_be_bytes());
    out
}

pub fn android_apk_origin(apk_cert_sha256: &[u8; 32]) -> String {
    format!(
        "android:apk-key-hash:{}",
        URL_SAFE_NO_PAD.encode(apk_cert_sha256)
    )
}

pub fn resolve_caller_origin(
    package_name: Option<&str>,
    raw_verified_origin: Option<&str>,
    apk_cert_sha256: Option<[u8; 32]>,
) -> Result<PasskeyCallerOrigin, PasskeyError> {
    let pkg = package_name
        .map(str::trim)
        .filter(|s| !s.is_empty() && s.len() <= 128 && !s.chars().any(char::is_control))
        .map(str::to_owned);

    if let Some(raw) = raw_verified_origin.map(str::trim).filter(|s| !s.is_empty()) {
        let parsed = parse_calling_origin(raw).ok_or(PasskeyError::InvalidOrigin)?;
        let host = extract_host_from_origin(&parsed.origin)?;
        if parsed.web_scheme != "https" && host != "localhost" {
            return Err(PasskeyError::InvalidOrigin);
        }
        return Ok(PasskeyCallerOrigin::BrowserHttps {
            package_name: pkg,
            origin: parsed.origin,
            host,
        });
    }

    let Some(package_name) = pkg else {
        return Err(PasskeyError::InvalidOrigin);
    };
    let Some(cert_sha256) = apk_cert_sha256 else {
        return Err(PasskeyError::InvalidOrigin);
    };
    let origin = android_apk_origin(&cert_sha256);
    Ok(PasskeyCallerOrigin::AndroidApp {
        package_name,
        apk_cert_sha256: cert_sha256,
        origin,
    })
}

fn extract_host_from_origin(origin: &str) -> Result<String, PasskeyError> {
    let parsed = url::Url::parse(origin).map_err(|_| PasskeyError::InvalidOrigin)?;
    let host = parsed
        .host_str()
        .ok_or(PasskeyError::InvalidOrigin)?
        .trim_end_matches('.')
        .to_ascii_lowercase();
    if host.is_empty() {
        return Err(PasskeyError::InvalidOrigin);
    }
    Ok(host)
}

/// Validates and canonicalizes a WebAuthn RP ID (lowercase hostname, non-public-suffix).
pub fn validate_rp_id(raw_rp_id: &str) -> Result<String, PasskeyError> {
    let trimmed = raw_rp_id.trim().trim_end_matches('.');
    if trimmed.is_empty()
        || trimmed.len() > 253
        || trimmed.contains("://")
        || trimmed.contains('/')
        || trimmed.contains(':')
        || trimmed.contains('?')
        || trimmed.contains('#')
        || trimmed.chars().any(|c| c.is_control() || c.is_whitespace())
    {
        return Err(PasskeyError::RpIdMismatch);
    }
    let parsed =
        url::Url::parse(&format!("https://{trimmed}")).map_err(|_| PasskeyError::RpIdMismatch)?;
    if parsed.port().is_some() || parsed.path() != "/" {
        return Err(PasskeyError::RpIdMismatch);
    }
    match parsed.host() {
        Some(url::Host::Domain(domain)) => {
            let normalized = domain.trim_end_matches('.').to_ascii_lowercase();
            if normalized.is_empty() {
                return Err(PasskeyError::RpIdMismatch);
            }
            if normalized == "localhost" {
                return Ok(normalized);
            }
            if psl::domain_str(&normalized).is_none() {
                return Err(PasskeyError::RpIdMismatch);
            }
            Ok(normalized)
        }
        _ => Err(PasskeyError::RpIdMismatch),
    }
}

/// Validates that `rp_id` is a valid registrable domain suffix of `origin_host`.
pub fn validate_rp_id_for_browser_origin(
    rp_id: &str,
    origin_host: &str,
) -> Result<(), PasskeyError> {
    let origin = origin_host.trim_end_matches('.').to_ascii_lowercase();
    if origin == rp_id {
        return Ok(());
    }
    if rp_id == "localhost" {
        return Err(PasskeyError::RpIdMismatch);
    }
    if origin.ends_with(&format!(".{rp_id}")) && psl::domain_str(rp_id).is_some() {
        return Ok(());
    }
    Err(PasskeyError::RpIdMismatch)
}

pub fn build_client_data_json(
    kind: ClientDataKind,
    challenge_b64: &str,
    origin: &str,
    android_package_name: Option<&str>,
) -> Vec<u8> {
    let mut map = Map::new();
    map.insert("type".into(), Value::String(kind.as_str().into()));
    map.insert("challenge".into(), Value::String(challenge_b64.into()));
    map.insert("origin".into(), Value::String(origin.into()));
    map.insert("crossOrigin".into(), Value::Bool(false));
    if let Some(pkg) = android_package_name {
        map.insert("androidPackageName".into(), Value::String(pkg.into()));
    }
    serde_json::to_vec(&Value::Object(map)).unwrap_or_default()
}
