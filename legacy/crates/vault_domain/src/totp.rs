//! Minimal RFC 6238 TOTP parsing and code generation.
//!
//! This module is deliberately limited to the `otpauth://totp/` form used by
//! KeePassXC and KeePass OTP fields. It never normalizes or rewrites the source
//! field; callers pass the stored URI untouched. Secrets stay in zeroizing
//! buffers and are redacted from Debug output.
use crate::CoreError;
use hmac::{Hmac, Mac};
use serde::Serialize;
use sha1::Sha1;
use sha2::{Sha256, Sha512};
use zeroize::Zeroizing;

pub const MAX_TOTP_URI_BYTES: usize = 4096;
pub const MAX_TOTP_SECRET_BYTES: usize = 1024;
const MAX_BASE32_BYTES: usize = 2048;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TotpAlgorithm {
    Sha1,
    Sha256,
    Sha512,
}

impl TotpAlgorithm {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Sha1 => "SHA1",
            Self::Sha256 => "SHA256",
            Self::Sha512 => "SHA512",
        }
    }
}

pub struct TotpConfig {
    algorithm: TotpAlgorithm,
    digits: u8,
    period: u32,
    secret: Zeroizing<Vec<u8>>,
}

impl std::fmt::Debug for TotpConfig {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("TotpConfig")
            .field("algorithm", &self.algorithm)
            .field("digits", &self.digits)
            .field("period", &self.period)
            .field("secret", &"[redacted]")
            .finish()
    }
}

/// A generated code. `expires_in` is the number of whole seconds remaining in
/// the current period, including the current second (1..=period).
#[derive(Clone, PartialEq, Eq, Serialize)]
pub struct TotpCode {
    pub code: String,
    pub digits: u8,
    pub period: u32,
    pub expires_in: u32,
}

impl TotpConfig {
    /// Parse a standard `otpauth://totp/` URI. Unknown query parameters are
    /// ignored for forward compatibility; HOTP/counter URIs are refused.
    pub fn parse(uri: &str) -> Result<Self, CoreError> {
        if uri.len() > MAX_TOTP_URI_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let rest = uri
            .strip_prefix("otpauth://totp/")
            .ok_or(CoreError::UnsupportedFormat)?;
        let (label, query) = rest.split_once('?').ok_or(CoreError::InvalidArgument)?;
        let label = percent_decode(label)?;
        if label.is_empty() {
            return Err(CoreError::InvalidArgument);
        }
        let mut secret: Option<Zeroizing<Vec<u8>>> = None;
        let mut algorithm = TotpAlgorithm::Sha1;
        let mut digits = 6;
        let mut period = 30;
        for pair in query.split('&') {
            let (key, value) = pair.split_once('=').unwrap_or((pair, ""));
            match key {
                "secret" => {
                    if secret.is_some() {
                        return Err(CoreError::InvalidArgument);
                    }
                    let encoded = percent_decode(value)?;
                    secret = Some(decode_base32(&encoded)?);
                }
                "algorithm" => algorithm = parse_algorithm(&percent_decode(value)?)?,
                "digits" => {
                    digits = percent_decode(value)?
                        .parse()
                        .map_err(|_| CoreError::InvalidArgument)?;
                }
                "period" => {
                    period = percent_decode(value)?
                        .parse()
                        .map_err(|_| CoreError::InvalidArgument)?;
                }
                "counter" => return Err(CoreError::UnsupportedFormat),
                _ => {}
            }
        }
        if !(6..=8).contains(&digits) || digits % 2 != 0 {
            return Err(CoreError::InvalidArgument);
        }
        if !(1..=300).contains(&period) {
            return Err(CoreError::InvalidArgument);
        }
        let secret = secret.ok_or(CoreError::InvalidArgument)?;
        if secret.is_empty() || secret.len() > MAX_TOTP_SECRET_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        Ok(Self {
            algorithm,
            digits,
            period,
            secret,
        })
    }

    /// Generate the code for an absolute Unix timestamp in seconds. Callers own
    /// the clock boundary so the UI can count down without re-reading secrets.
    pub fn code_at(&self, unix_seconds: u64) -> Result<TotpCode, CoreError> {
        let counter = unix_seconds / u64::from(self.period);
        let message = counter.to_be_bytes();
        let digest = match self.algorithm {
            TotpAlgorithm::Sha1 => hmac_sha1(&self.secret, &message)?,
            TotpAlgorithm::Sha256 => hmac_sha256(&self.secret, &message)?,
            TotpAlgorithm::Sha512 => hmac_sha512(&self.secret, &message)?,
        };
        let offset = usize::from(digest[digest.len() - 1] & 0x0f);
        let binary = (u32::from(digest[offset] & 0x7f) << 24)
            | (u32::from(digest[offset + 1]) << 16)
            | (u32::from(digest[offset + 2]) << 8)
            | u32::from(digest[offset + 3]);
        let modulus = 10u32.pow(u32::from(self.digits));
        let elapsed = (unix_seconds % u64::from(self.period)) as u32;
        Ok(TotpCode {
            code: format!(
                "{:0width$}",
                binary % modulus,
                width = usize::from(self.digits)
            ),
            digits: self.digits,
            period: self.period,
            expires_in: self.period - elapsed,
        })
    }

    pub fn algorithm(&self) -> TotpAlgorithm {
        self.algorithm
    }

    pub fn digits(&self) -> u8 {
        self.digits
    }

    pub fn period(&self) -> u32 {
        self.period
    }
}

fn parse_algorithm(value: &str) -> Result<TotpAlgorithm, CoreError> {
    let normalized = value.trim().to_ascii_uppercase().replace('-', "");
    match normalized.as_str() {
        "SHA1" => Ok(TotpAlgorithm::Sha1),
        "SHA256" => Ok(TotpAlgorithm::Sha256),
        "SHA512" => Ok(TotpAlgorithm::Sha512),
        _ => Err(CoreError::InvalidArgument),
    }
}

fn percent_decode(value: &str) -> Result<String, CoreError> {
    let bytes = value.as_bytes();
    let mut output = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%' {
            if index + 2 >= bytes.len() {
                return Err(CoreError::InvalidArgument);
            }
            let high = hex(bytes[index + 1])?;
            let low = hex(bytes[index + 2])?;
            output.push((high << 4) | low);
            index += 3;
        } else {
            output.push(bytes[index]);
            index += 1;
        }
    }
    String::from_utf8(output).map_err(|_| CoreError::InvalidArgument)
}

fn hex(byte: u8) -> Result<u8, CoreError> {
    match byte {
        b'0'..=b'9' => Ok(byte - b'0'),
        b'a'..=b'f' => Ok(byte - b'a' + 10),
        b'A'..=b'F' => Ok(byte - b'A' + 10),
        _ => Err(CoreError::InvalidArgument),
    }
}

fn decode_base32(input: &str) -> Result<Zeroizing<Vec<u8>>, CoreError> {
    if input.len() > MAX_BASE32_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    let mut output = Vec::with_capacity(input.len() * 5 / 8);
    let mut buffer = 0u32;
    let mut bits = 0u32;
    let mut padded = false;
    for byte in input.bytes() {
        if byte.is_ascii_whitespace() {
            continue;
        }
        if byte == b'=' {
            padded = true;
            continue;
        }
        if padded {
            return Err(CoreError::InvalidArgument);
        }
        let value = match byte.to_ascii_uppercase() {
            b'A'..=b'Z' => byte.to_ascii_uppercase() - b'A',
            b'2'..=b'7' => byte - b'2' + 26,
            _ => return Err(CoreError::InvalidArgument),
        };
        buffer = (buffer << 5) | u32::from(value);
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            output.push((buffer >> bits) as u8);
            buffer &= (1 << bits) - 1;
        }
    }
    // Unpadded Base32 leaves at most four unused bits, and they must be zero.
    if bits > 4 || buffer != 0 || output.is_empty() {
        return Err(CoreError::InvalidArgument);
    }
    Ok(Zeroizing::new(output))
}

fn hmac_sha1(key: &[u8], message: &[u8]) -> Result<Vec<u8>, CoreError> {
    use hmac::digest::KeyInit;
    let mut mac = Hmac::<Sha1>::new_from_slice(key).map_err(|_| CoreError::Internal)?;
    mac.update(message);
    Ok(mac.finalize().into_bytes().to_vec())
}

fn hmac_sha256(key: &[u8], message: &[u8]) -> Result<Vec<u8>, CoreError> {
    use hmac::digest::KeyInit;
    let mut mac = Hmac::<Sha256>::new_from_slice(key).map_err(|_| CoreError::Internal)?;
    mac.update(message);
    Ok(mac.finalize().into_bytes().to_vec())
}

fn hmac_sha512(key: &[u8], message: &[u8]) -> Result<Vec<u8>, CoreError> {
    use hmac::digest::KeyInit;
    let mut mac = Hmac::<Sha512>::new_from_slice(key).map_err(|_| CoreError::Internal)?;
    mac.update(message);
    Ok(mac.finalize().into_bytes().to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;

    const SHA1_URI: &str = "otpauth://totp/Synthetic:alice?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Synthetic&algorithm=SHA1&digits=8&period=30";
    const SHA256_URI: &str = "otpauth://totp/Synthetic:alice?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA====&algorithm=SHA256&digits=8&period=30";
    const SHA512_URI: &str = "otpauth://totp/Synthetic:alice?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNA=&algorithm=SHA512&digits=8&period=30";

    fn config(uri: &str) -> TotpConfig {
        TotpConfig::parse(uri).unwrap()
    }

    #[test]
    fn rfc6238_vectors_are_exact() {
        let vectors = [
            (59u64, "94287082", "46119246", "90693936"),
            (1111111109, "07081804", "68084774", "25091201"),
            (1111111111, "14050471", "67062674", "99943326"),
            (1234567890, "89005924", "91819424", "93441116"),
            (2000000000, "69279037", "90698825", "38618901"),
            (20000000000, "65353130", "77737706", "47863826"),
        ];
        let sha1 = config(SHA1_URI);
        let sha256 = config(SHA256_URI);
        let sha512 = config(SHA512_URI);
        for (time, one, two, five) in vectors {
            assert_eq!(sha1.code_at(time).unwrap().code, one);
            assert_eq!(sha256.code_at(time).unwrap().code, two);
            assert_eq!(sha512.code_at(time).unwrap().code, five);
        }
    }

    #[test]
    fn six_digit_default_is_the_low_six_digits() {
        let uri = SHA1_URI.replace("digits=8", "digits=6");
        let code = config(&uri).code_at(59).unwrap();
        assert_eq!(code.code, "287082");
        assert_eq!(code.digits, 6);
        assert_eq!(code.expires_in, 1);
        assert_eq!(config(&uri).digits(), 6);
    }

    #[test]
    fn expiry_counts_down_inside_the_period() {
        let config = config(SHA1_URI);
        assert_eq!(config.code_at(0).unwrap().expires_in, 30);
        assert_eq!(config.code_at(1).unwrap().expires_in, 29);
        assert_eq!(config.code_at(29).unwrap().expires_in, 1);
        assert_eq!(config.code_at(30).unwrap().expires_in, 30);
        assert_eq!(config.code_at(31).unwrap().expires_in, 29);
    }

    #[test]
    fn parser_accepts_common_uri_variants_and_redacts_secret() {
        let config = TotpConfig::parse(
            "otpauth://totp/Example%20Vault?secret=JBSWY3DPEHPK3PXP&issuer=Example",
        )
        .unwrap();
        assert_eq!(config.algorithm(), TotpAlgorithm::Sha1);
        assert_eq!(config.digits(), 6);
        assert_eq!(config.period(), 30);
        let debug = format!("{config:?}");
        assert!(!debug.contains("JBSWY3DPEHPK3PXP"));
        assert!(debug.contains("[redacted]"));
        assert!(TotpConfig::parse(
            "otpauth://totp/Example?secret=jbswy3dpehpk3pxp&algorithm=sha-256&digits=8&period=60"
        )
        .is_ok());
    }

    #[test]
    fn parser_refuses_hotp_missing_or_invalid_secrets_and_bounds() {
        for uri in [
            "otpauth://hotp/Example?secret=JBSWY3DPEHPK3PXP&counter=1",
            "https://example.invalid/totp?secret=JBSWY3DPEHPK3PXP",
            "otpauth://totp/Example?issuer=Example",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&counter=1",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&secret=JBSWY3DPEHPK3PXP",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&digits=7",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&digits=5",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&period=0",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&period=301",
            "otpauth://totp/Example?secret=not-base32!",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&algorithm=MD5",
            "otpauth://totp/Example?secret=JBSWY3DPEHPK3PXP&digits=8&period=30&counter=2",
        ] {
            assert!(
                TotpConfig::parse(uri).is_err(),
                "accepted invalid URI without leaking values"
            );
        }
    }
}
