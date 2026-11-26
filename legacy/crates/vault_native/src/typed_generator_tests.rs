//! Real encrypted sessions and the production CSPRNG; no generated value logging.
use super::*;
use crate::api::*;
struct Fixture {
    owner: u64,
    host: std::sync::Arc<vault_application::CoreHost>,
    token: SessionToken,
    id: String,
    bytes: Vec<u8>,
}
impl Fixture {
    fn new() -> Self {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected("Title", "synthetic generator session");
            entry.id().uuid().to_string()
        };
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
            id,
            bytes,
        }
    }
    fn random(
        &self,
        options: BridgePasswordOptions,
    ) -> Result<BridgeGeneratedPassword, BridgeReadError> {
        crate::api::generate_password(self.owner, self.token.handle, self.token.epoch, options)
    }
    fn phrase(&self, words: u32) -> Result<BridgeGeneratedPassword, BridgeReadError> {
        crate::api::generate_passphrase(self.owner, self.token.handle, self.token.epoch, words)
    }
    fn generate(&self, phrase: bool) -> Result<BridgeGeneratedPassword, BridgeReadError> {
        if phrase {
            self.phrase(6)
        } else {
            self.random(options(24, 15, true, "!@"))
        }
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        if let Ok(host) = crate::hosts().remove(self.owner) {
            host.shutdown();
        }
    }
}
fn options(
    length: u32,
    classes: u32,
    exclude_similar: bool,
    excluded: &str,
) -> BridgePasswordOptions {
    BridgePasswordOptions {
        length,
        classes,
        exclude_similar,
        excluded: excluded.into(),
    }
}

#[test]
fn generated_password_copy_invalidates_a_locked_sessions_receipt() {
    use BridgeClipboardCopyOutcome::*;
    use futures::executor::block_on;
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let session = || BridgeEditingSessionIdentity {
        host: f.owner,
        session: f.token.handle,
        epoch: f.token.epoch,
    };
    let invalidated = block_on(copy_generated_password(
        session(),
        "synthetic generated".into(),
        || Box::pin(std::future::ready(false)),
        |_| panic!("a retired preview must not write"),
    ));
    assert!(matches!(invalidated, Ok(Revoked)));
    let rejected = block_on(copy_generated_password(
        session(),
        "synthetic generated".into(),
        || Box::pin(std::future::ready(true)),
        |_| Box::pin(std::future::ready(false)),
    ));
    assert!(matches!(rejected, Ok(Unavailable)));
    let late = block_on(copy_generated_password(
        session(),
        "synthetic generated".into(),
        || Box::pin(std::future::ready(true)),
        |value| {
            assert!(value == "synthetic generated");
            f.host.lock(f.token.handle).unwrap();
            Box::pin(std::future::ready(true))
        },
    ));
    assert!(matches!(
        late,
        Err(BridgeReadError::StaleEpoch | BridgeReadError::Locked)
    ));
}

#[test]
fn typed_generator_uses_existing_random_policy_phrase_wordlist_and_entropy_without_mutating_session()
 {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    for length in [8, 24, 128] {
        let mut generated = f.random(options(length, 15, true, "!@")).unwrap();
        assert_eq!(generated.epoch, f.token.epoch);
        assert_eq!(generated.revision, 0);
        assert_eq!(generated.value.len(), length as usize);
        assert!(generated.value.is_ascii());
        assert!(
            !generated.value.bytes().any(|b| b"IlOo01!@".contains(&b)),
            "excluded symbols entered generated output"
        );
        assert!(generated.value.bytes().any(|b| b.is_ascii_uppercase()));
        assert!(generated.value.bytes().any(|b| b.is_ascii_lowercase()));
        assert!(generated.value.bytes().any(|b| b.is_ascii_digit()));
        assert!(generated.value.bytes().any(|b| b.is_ascii_punctuation()));
        assert_eq!(
            generated.entropy_bits,
            random_entropy_floor(
                vault_domain::PasswordOptions {
                    length,
                    classes: 15,
                    exclude_similar: true
                },
                "!@"
            )
            .unwrap()
        );
        zeroize::Zeroize::zeroize(&mut generated);
        assert!(generated.value.is_empty());
    }
    for words in [6, 12] {
        let mut generated = f.phrase(words).unwrap();
        assert_eq!(generated.epoch, f.token.epoch);
        assert_eq!(generated.revision, 0);
        assert_eq!(generated.value.split(' ').count(), words as usize);
        assert_eq!(generated.entropy_bits, phrase_entropy_floor(words).unwrap());
        zeroize::Zeroize::zeroize(&mut generated);
        assert!(generated.value.is_empty());
    }
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
    assert!(!f.bytes.is_empty());
    assert!(!f.id.is_empty());
}
#[test]
fn typed_generator_rejects_existing_policy_bounds_invalid_identity_and_cross_host_requests() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    for (length, classes) in [(0, 15), (7, 15), (129, 15), (24, 0), (24, 16)] {
        assert!(matches!(
            f.random(options(length, classes, false, "")),
            Err(BridgeReadError::InvalidArgument)
        ));
    }
    for excluded in ["é".into(), "x".repeat(97), "\n".into()] {
        assert!(matches!(
            f.random(options(24, 15, false, &excluded)),
            Err(BridgeReadError::InvalidArgument)
        ));
    }
    assert!(matches!(
        f.random(options(8, 4, false, "0123456789")),
        Err(BridgeReadError::InvalidArgument)
    ));
    for words in [0, 5, 13, u32::MAX] {
        assert!(matches!(
            f.phrase(words),
            Err(BridgeReadError::InvalidArgument)
        ));
    }
    assert!(matches!(
        crate::api::generate_passphrase(0, f.token.handle, f.token.epoch, 6),
        Err(BridgeReadError::InvalidHandle)
    ));
    assert!(matches!(
        crate::api::generate_passphrase(f.owner, f.token.handle, f.token.epoch + 1, 6),
        Err(BridgeReadError::StaleEpoch)
    ));
    let other = Fixture::new();
    assert!(
        crate::api::generate_passphrase(other.owner, f.token.handle, f.token.epoch, 6).is_err()
    );
}
#[test]
fn typed_generator_clears_late_results_after_lock_close_shutdown_and_host_removal() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for phrase in [false, true] {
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
                f.generate(phrase).is_err(),
                "generated value escaped lifecycle revocation"
            );
        }
    }
}
#[cfg(feature = "local-product")]
#[test]
fn typed_generator_rejects_real_candidate_revision_changes_after_generation() {
    use vault_application::storage::{EncryptedSnapshot, StorageVersion};
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for phrase in [false, true] {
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
        let entry = f.id.clone();
        AFTER_QUERY.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                host.edit_title(token, binding, &entry, "synthetic candidate")
                    .unwrap()
            }))
        });
        assert!(matches!(f.generate(phrase), Err(BridgeReadError::Conflict)));
        assert_eq!(f.host.session_revision(f.token).unwrap(), 1);
    }
}

#[test]
fn draft_generation_owns_revision_and_mode_validation() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    assert!(matches!(
        draft(
            f.owner,
            f.token.handle,
            f.token.epoch,
            1,
            Some(options(24, 15, true, "")),
            None
        ),
        Err(BridgeReadError::Conflict)
    ));
    assert!(matches!(
        draft(f.owner, f.token.handle, f.token.epoch, 0, None, None),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        draft(
            f.owner,
            f.token.handle,
            f.token.epoch,
            0,
            Some(options(24, 15, true, "")),
            Some(6)
        ),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        draft(
            f.owner,
            f.token.handle,
            f.token.epoch,
            0,
            Some(options(7, 15, true, "")),
            None
        ),
        Err(BridgeReadError::InvalidArgument)
    ));
    let mut value = draft(f.owner, f.token.handle, f.token.epoch, 0, None, Some(6)).unwrap();
    assert_eq!(value.revision, 0);
    zeroize::Zeroize::zeroize(&mut value);
}
