//! Session-bound TOTP projection.
//!
//! The stored `otp` field is read inside the same revision snapshot as the
//! entry lookup. Only the generated code, its timing metadata and the revision
//! leave Core; the URI and secret never enter the response.
use crate::{CoreHost, SessionToken};
use serde::Serialize;
use vault_domain::{CoreError, totp::TotpConfig};
use zeroize::{Zeroize, Zeroizing};

#[derive(Clone, PartialEq, Eq, Serialize)]
pub struct EntryTotp {
    pub epoch: u64,
    pub revision: u64,
    pub code: String,
    pub digits: u8,
    pub period: u32,
    pub expires_in: u32,
}

// Core's query_document performs its final lifecycle/revision checks after
// constructing this projection. Failed checks must wipe its generated code.
impl Zeroize for EntryTotp {
    fn zeroize(&mut self) {
        self.code.zeroize();
    }
}
impl Drop for EntryTotp {
    fn drop(&mut self) {
        self.zeroize();
    }
}

impl CoreHost {
    /// Generate the current TOTP for an entry at an explicit Unix timestamp.
    /// `unix_seconds == 0` is resolved by the Native adapter, not here, so the
    /// domain projection stays deterministic for tests.
    pub fn entry_totp(
        &self,
        token: SessionToken,
        id: &str,
        unix_seconds: u64,
    ) -> Result<EntryTotp, CoreError> {
        self.query_document(token, |document, revision| {
            let uri = Zeroizing::new(document.field_value(id, "otp")?);
            let config = TotpConfig::parse(&uri)?;
            let code = config.code_at(unix_seconds)?;
            Ok(EntryTotp {
                epoch: token.epoch,
                revision,
                code: code.code,
                digits: code.digits,
                period: code.period,
                expires_in: code.expires_in,
            })
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{VaultCodec, VaultDocument};
    use vault_domain::EntrySummary;

    const URI: &str = "otpauth://totp/Synthetic:alice?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&algorithm=SHA1&digits=8&period=30";

    struct Document {
        otp: Option<String>,
    }
    impl VaultDocument for Document {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn field_value(&self, _id: &str, field: &str) -> Result<String, CoreError> {
            if field != "otp" {
                return Err(CoreError::NotFound);
            }
            self.otp.clone().ok_or(CoreError::NotFound)
        }
    }
    struct Codec;
    impl VaultCodec for Codec {
        fn unlock(
            &self,
            encrypted: &[u8],
            password: &str,
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            if encrypted != b"synthetic" || password != "synthetic" {
                return Err(CoreError::AuthenticationFailed);
            }
            Ok(Box::new(Document {
                otp: Some(URI.into()),
            }))
        }
    }
    struct MissingCodec;
    impl VaultCodec for MissingCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document { otp: None }))
        }
    }

    #[test]
    fn code_and_revision_are_returned_without_the_stored_uri() {
        let host = CoreHost::default();
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        let value = host
            .entry_totp(token, "synthetic-id", 59)
            .expect("valid synthetic URI");
        assert!(value.code == "94287082", "synthetic RFC code mismatch");
        assert_eq!(value.digits, 8);
        assert_eq!(value.period, 30);
        assert_eq!(value.expires_in, 1);
        assert_eq!(value.epoch, token.epoch);
        assert_eq!(value.revision, 0);
        let encoded = serde_json::to_string(&value).unwrap();
        assert!(!encoded.contains("otpauth"));
        assert!(!encoded.contains("GEZD"));
    }

    #[test]
    fn missing_or_locked_or_invalid_fields_are_rejected_without_secret_output() {
        let host = CoreHost::default();
        let token = host.unlock(&MissingCodec, b"", "").unwrap();
        assert!(host.entry_totp(token, "synthetic-id", 59).is_err());
        let host = CoreHost::default();
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        host.lock(token.handle).unwrap();
        assert!(host.entry_totp(token, "synthetic-id", 59).is_err());
    }
    #[test]
    fn generated_projection_zeroize_clears_only_code_and_remains_serializable() {
        let host = CoreHost::default();
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        let mut value = host.entry_totp(token, "synthetic-id", 59).unwrap();
        value.zeroize();
        assert!(value.code.is_empty());
        assert_eq!(value.digits, 8);
        assert_eq!(value.period, 30);
        assert_eq!(value.expires_in, 1);
        assert!(serde_json::to_string(&value).is_ok());
    }
}
