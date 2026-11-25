//! Real encrypted synthetic TOTP fixtures. Assertions never print URI or codes.
use super::*;
use crate::api::*;
const URI: &str = "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&algorithm=SHA1&digits=8&period=30";
struct Fixture {
    owner: u64,
    host: std::sync::Arc<vault_application::CoreHost>,
    token: SessionToken,
    ids: Vec<String>,
    bytes: Vec<u8>,
}
impl Fixture {
    fn new() -> Self {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut ids = Vec::new();
        for otp in [
            Some(URI),
            None,
            Some(""),
            Some("https://example.invalid/not-totp"),
            Some("otpauth://hotp/Synthetic?secret=JBSWY3DPEHPK3PXP&counter=1"),
            Some("otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP&counter=1"),
        ] {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected("Title", "synthetic TOTP entry");
            if let Some(uri) = otp {
                entry.set_protected("otp", uri);
            }
            ids.push(entry.id().uuid().to_string());
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        #[cfg(feature = "local-product")]
        let codec = vault_kdbx::EditableKdbxCodec;
        #[cfg(not(feature = "local-product"))]
        let codec = vault_kdbx::KdbxCodec;
        let token = host.unlock(&codec, &bytes, "fixture-only").unwrap();
        Self {
            owner,
            host,
            token,
            ids,
            bytes,
        }
    }
    fn query(
        &self,
        index: usize,
        time: Option<u64>,
    ) -> Result<Option<BridgeEntryTotp>, BridgeReadError> {
        crate::api::query_entry_totp(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.ids[index].clone(),
            0,
            time,
        )
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        if let Ok(host) = crate::hosts().remove(self.owner) {
            host.shutdown();
        }
    }
}
#[test]
fn typed_totp_metadata_is_bounded_and_returns_no_source_payload() {
    let valid = crate::api::validate_totp_uri(URI.into()).unwrap().unwrap();
    assert!(matches!(valid.algorithm, BridgeTotpAlgorithm::Sha1));
    assert_eq!(valid.digits, 8);
    assert_eq!(valid.period, 30);
    for (algorithm, expected) in [
        ("SHA256", BridgeTotpAlgorithm::Sha256),
        ("SHA512", BridgeTotpAlgorithm::Sha512),
    ] {
        let uri = URI.replace("SHA1", algorithm);
        let value = crate::api::validate_totp_uri(uri).unwrap().unwrap();
        assert!(matches!(
            (value.algorithm, expected),
            (BridgeTotpAlgorithm::Sha256, BridgeTotpAlgorithm::Sha256)
                | (BridgeTotpAlgorithm::Sha512, BridgeTotpAlgorithm::Sha512)
        ));
    }
    for invalid in [
        "",
        "https://example.invalid/not-totp",
        "otpauth://hotp/Synthetic?secret=JBSWY3DPEHPK3PXP&counter=1",
    ] {
        assert!(
            crate::api::validate_totp_uri(invalid.into())
                .unwrap()
                .is_none()
        );
    }
    assert!(matches!(
        crate::api::validate_totp_uri("x".repeat(4097)),
        Err(BridgeReadError::ResourceLimit)
    ));
}
#[test]
fn typed_totp_real_cipher_rfc_time_zero_deadline_absence_and_errors() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let value = f.query(0, Some(59)).unwrap().unwrap();
    assert!(value.code == "94287082", "RFC synthetic TOTP mismatch");
    assert_eq!(value.epoch, f.token.epoch);
    assert_eq!(value.revision, 0);
    assert_eq!(value.sampled_at, 59);
    assert_eq!(value.valid_until, 60);
    assert_eq!(value.expires_in, 1);
    assert_eq!(value.digits, 8);
    assert_eq!(value.period, 30);
    let zero = f.query(0, Some(0)).unwrap().unwrap();
    assert!(
        zero.code == "84755224",
        "Unix epoch was treated as a clock sentinel"
    );
    assert_eq!(zero.sampled_at, 0);
    assert_eq!(zero.valid_until, 30);
    for index in [1, 2, 3, 4, 5] {
        assert!(f.query(index, Some(59)).unwrap().is_none());
    }
    assert!(matches!(
        f.query(0, Some(u64::MAX)),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        crate::api::query_entry_totp(
            f.owner,
            f.token.handle,
            f.token.epoch,
            "00000000-0000-0000-0000-000000000000".into(),
            0,
            Some(59)
        ),
        Err(BridgeReadError::NotFound)
    ));
    assert!(matches!(
        crate::api::query_entry_totp(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.ids[0].clone(),
            1,
            Some(59)
        ),
        Err(BridgeReadError::Conflict)
    ));
    assert!(matches!(
        crate::api::query_entry_totp(
            f.owner,
            f.token.handle,
            f.token.epoch,
            "x".repeat(257),
            0,
            Some(59)
        ),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        crate::api::query_entry_totp(
            f.owner,
            f.token.handle,
            f.token.epoch,
            "missing".into(),
            0,
            Some(59)
        ),
        Err(BridgeReadError::InvalidArgument)
    ));
    let other = Fixture::new();
    assert!(
        crate::api::query_entry_totp(
            other.owner,
            f.token.handle,
            f.token.epoch,
            f.ids[0].clone(),
            0,
            Some(59)
        )
        .is_err()
    );
    let before = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let live = f.query(0, None).unwrap().unwrap();
    let after = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs();
    assert!(live.sampled_at >= before && live.sampled_at <= after);
    assert!(live.valid_until > live.sampled_at);
    assert_eq!(
        live.valid_until - live.sampled_at,
        u64::from(live.expires_in)
    );
    assert!(!f.bytes.is_empty());
}
#[test]
fn typed_totp_late_lock_close_shutdown_and_removed_host_never_publish_codes_or_absence() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for index in [0, 1] {
        for action in ["lock", "close", "shutdown", "remove"] {
            let f = Fixture::new();
            let host = f.host.clone();
            let session = f.token.handle;
            let owner = f.owner;
            AFTER_QUERY.with(|hook| {
                *hook.borrow_mut() = Some(Box::new(move || match action {
                    "lock" => {
                        host.lock(session).unwrap();
                    }
                    "close" => {
                        host.close(session).unwrap();
                    }
                    "shutdown" => host.shutdown(),
                    "remove" => {
                        crate::hosts().remove(owner).unwrap().shutdown();
                    }
                    _ => unreachable!(),
                }))
            });
            assert!(
                f.query(index, Some(59)).is_err(),
                "late TOTP response escaped lifecycle revocation"
            );
        }
    }
}
#[cfg(feature = "local-product")]
#[test]
fn typed_totp_late_real_candidate_revision_change_rejects_code_and_absence() {
    use vault_application::storage::{EncryptedSnapshot, StorageVersion};
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for index in [0, 1] {
        let f = Fixture::new();
        let binding = f
            .host
            .save_attach(
                f.token,
                &EncryptedSnapshot {
                    bytes: f.bytes.clone(),
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        let host = f.host.clone();
        let token = f.token;
        let entry = f.ids[0].clone();
        AFTER_QUERY.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                host.edit_title(token, binding, &entry, "synthetic newer candidate")
                    .unwrap()
            }))
        });
        assert!(matches!(
            f.query(index, Some(59)),
            Err(BridgeReadError::Conflict)
        ));
        assert_eq!(f.host.session_revision(f.token).unwrap(), 1);
    }
}

#[test]
fn setup_normalizes_base32_and_rejects_injected_parameters() {
    let uri = crate::api::prepare_totp_setup("  jbsw y3dp\nfqqh e3de  ".into())
        .unwrap()
        .unwrap();
    assert_eq!(uri, "otpauth://totp/Keelune?secret=JBSWY3DPFQQHE3DE");
    assert_eq!(crate::api::prepare_totp_setup(uri.clone()), Ok(Some(uri)));
    assert_eq!(
        crate::api::prepare_totp_setup("JBSWY3DPFQQHE3DE&period=10".into()),
        Ok(None)
    );
    assert_eq!(
        crate::api::prepare_totp_setup("otpauth://hotp/Synthetic?secret=JBSWY3DP".into()),
        Ok(None)
    );
}

#[test]
fn copy_revoked_while_sampling_time_never_requests_a_clipboard_write() {
    use crate::api::{BridgeTotpCopyResult, copy_entry_totp};
    use std::future::ready;

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let result = futures::executor::block_on(copy_entry_totp(
        f.owner,
        f.token.handle,
        f.token.epoch,
        f.ids[0].clone(),
        0,
        || {
            f.host.lock(f.token.handle).unwrap();
            Box::pin(ready(59))
        },
        |_| panic!("a revoked code must not reach the clipboard"),
        || Box::pin(ready(true)),
    ));
    assert!(matches!(result, Ok(BridgeTotpCopyResult::Revoked)));
}

#[test]
fn revoked_totp_copy_does_not_request_another_clock_sample() {
    use crate::api::{BridgeTotpCopyResult, copy_entry_totp};
    use std::{cell::Cell, future::ready};

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let samples = Cell::new(0);
    let result = futures::executor::block_on(copy_entry_totp(
        f.owner,
        f.token.handle,
        f.token.epoch,
        f.ids[0].clone(),
        0,
        || {
            let count = samples.get();
            assert!(count < 2, "the command has already been revoked");
            samples.set(count + 1);
            Box::pin(ready(59))
        },
        |_| {
            f.host.lock(f.token.handle).unwrap();
            Box::pin(ready(false))
        },
        || Box::pin(ready(true)),
    ));
    assert!(matches!(result, Ok(BridgeTotpCopyResult::Revoked)));
    assert_eq!(samples.get(), 2);
}

#[test]
fn current_read_resamples_once_when_the_clock_crosses_a_period() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::new();
    for (times, expected) in [([59, 60, 60, 61], Some(60)), ([60, 59, 59, 60], None)] {
        let mut times = times.into_iter();
        let result = current_code(
            |time| fixture.query(0, Some(time)),
            || Ok(times.next().unwrap()),
        )
        .unwrap();
        assert_eq!(result.as_ref().map(|code| code.sampled_at), expected);
        assert!(times.next().is_none());
    }
}
