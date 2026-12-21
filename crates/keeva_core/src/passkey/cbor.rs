//! Self-contained CTAP2 canonical CBOR encoder (RFC 8949 + FIDO2 §6).

/// Subset of CBOR values required for COSE keys and WebAuthn attestation objects.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CborValue {
    Unsigned(u64),
    Negative(i64),
    Bytes(Vec<u8>),
    Text(String),
    Map(Vec<(CborValue, CborValue)>),
}

fn encode_head(out: &mut Vec<u8>, major: u8, value: u64) {
    let prefix = major << 5;
    match value {
        0..=23 => out.push(prefix | (value as u8)),
        24..=0xff => {
            out.push(prefix | 24);
            out.push(value as u8);
        }
        0x100..=0xffff => {
            out.push(prefix | 25);
            out.extend_from_slice(&(value as u16).to_be_bytes());
        }
        0x1_0000..=0xffff_ffff => {
            out.push(prefix | 26);
            out.extend_from_slice(&(value as u32).to_be_bytes());
        }
        _ => {
            out.push(prefix | 27);
            out.extend_from_slice(&value.to_be_bytes());
        }
    }
}

fn encode_into(out: &mut Vec<u8>, value: &CborValue) {
    match value {
        CborValue::Unsigned(n) => encode_head(out, 0, *n),
        CborValue::Negative(n) => {
            debug_assert!(*n < 0);
            let encoded = (-1i128 - i128::from(*n)) as u64;
            encode_head(out, 1, encoded);
        }
        CborValue::Bytes(bytes) => {
            encode_head(out, 2, bytes.len() as u64);
            out.extend_from_slice(bytes);
        }
        CborValue::Text(text) => {
            encode_head(out, 3, text.len() as u64);
            out.extend_from_slice(text.as_bytes());
        }
        CborValue::Map(entries) => {
            // CTAP2 canonical map key ordering:
            // 1. Major type ascending
            // 2. Encoded key byte length ascending
            // 3. Lexicographical byte order of encoded key bytes
            let mut encoded_entries: Vec<(Vec<u8>, &CborValue)> =
                entries.iter().map(|(k, v)| (encode_cbor(k), v)).collect();
            encoded_entries.sort_by(|(a, _), (b, _)| {
                let major_a = a.first().map_or(0, |byte| byte >> 5);
                let major_b = b.first().map_or(0, |byte| byte >> 5);
                major_a
                    .cmp(&major_b)
                    .then_with(|| a.len().cmp(&b.len()))
                    .then_with(|| a.cmp(b))
            });
            encode_head(out, 5, encoded_entries.len() as u64);
            for (encoded_key, val) in encoded_entries {
                out.extend_from_slice(&encoded_key);
                encode_into(out, val);
            }
        }
    }
}

pub fn encode_cbor(value: &CborValue) -> Vec<u8> {
    let mut out = Vec::new();
    encode_into(&mut out, value);
    out
}

/// Encodes an ES256 (P-256) COSE_Key in CTAP2 canonical CBOR.
/// Map entries in canonical order: `1: 2` (EC2), `3: -7` (ES256), `-1: 1` (P-256), `-2: x`, `-3: y`.
pub fn encode_es256_cose_key(x: &[u8; 32], y: &[u8; 32]) -> Vec<u8> {
    encode_cbor(&CborValue::Map(vec![
        (CborValue::Unsigned(1), CborValue::Unsigned(2)),
        (CborValue::Unsigned(3), CborValue::Negative(-7)),
        (CborValue::Negative(-1), CborValue::Unsigned(1)),
        (CborValue::Negative(-2), CborValue::Bytes(x.to_vec())),
        (CborValue::Negative(-3), CborValue::Bytes(y.to_vec())),
    ]))
}

/// Encodes a WebAuthn `"none"` attestationObject in CTAP2 canonical CBOR.
/// Map entries in canonical order: `"fmt": "none"`, `"attStmt": {}`, `"authData": auth_data`.
pub fn encode_none_attestation_object(auth_data: &[u8]) -> Vec<u8> {
    encode_cbor(&CborValue::Map(vec![
        (
            CborValue::Text("fmt".into()),
            CborValue::Text("none".into()),
        ),
        (
            CborValue::Text("attStmt".into()),
            CborValue::Map(Vec::new()),
        ),
        (
            CborValue::Text("authData".into()),
            CborValue::Bytes(auth_data.to_vec()),
        ),
    ]))
}
