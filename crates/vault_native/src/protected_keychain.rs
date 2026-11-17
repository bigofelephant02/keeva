//! Raw OS adapter protocol. No material/packet is exported through C or FRB here.
//! The eventual OS bridge must honor atomic owner-conditioned deletion.
pub mod callbacks;
#[cfg(any(
    all(unix, feature = "local-product"),
    all(windows, feature = "windows-local-write")
))]
pub mod cold_recovery;
#[cfg(all(test, target_os = "macos", feature = "local-product"))]
mod joint_tests;
pub mod registration;
#[cfg(any(
    all(unix, feature = "local-product"),
    all(windows, feature = "windows-local-write")
))]
pub mod workspace;
use ctutils::CtEq;
use sha2::{Digest, Sha256};
use std::sync::Arc;
use vault_application::{
    QuickUnlockMaterial,
    quick_unlock::{
        EnrollmentCleanupOutcome, EnrollmentIntent, EnrollmentProvider, EnrollmentRecord,
        EnrollmentStoreOutcome,
    },
};
use zeroize::Zeroizing;

pub const LOCATOR_BYTES: usize = 64;
pub const OWNERSHIP_BYTES: usize = 32;
pub const PAYLOAD_BYTES: usize = 144;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum KeychainAdd {
    Created,
    Exists,
    Cancelled,
    Uncertain,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum KeychainRead {
    Unavailable,
    Delivered,
    Missing,
    Cancelled,
    Uncertain,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum KeychainDelete {
    Removed,
    Missing,
    Uncertain,
}

/// Trusted synchronous OS capability, not a caller-supplied UI callback.
/// Locator/tag contain no secrets. Payload/value borrow must not escape the call.
/// `with_value` queries the expected ownership attribute, prompts only for the
/// explicitly authorized read, and calls visitor exactly once on Delivered.
/// `delete_owned` must match locator AND ownership in one OS deletion operation;
/// a read followed by an unconditional delete does not satisfy this contract.
pub trait ProtectedKeychain: Send + Sync {
    fn publish_configuration_if_current(
        &self,
        publish: &mut dyn FnMut() -> Result<(), vault_domain::CoreError>,
    ) -> Result<(), vault_domain::CoreError> {
        publish()
    }
    /// Core calls this only under its source/config gates for bounded session
    /// insertion. No OS calls or Core reentry are permitted here.
    fn publish_if_current(
        &self,
        publish: &mut dyn FnMut()
            -> Result<vault_application::SessionToken, vault_domain::CoreError>,
    ) -> Result<vault_application::SessionToken, vault_domain::CoreError> {
        publish()
    }
    fn add(
        &self,
        locator: &[u8; LOCATOR_BYTES],
        ownership: &[u8; OWNERSHIP_BYTES],
        payload: &[u8],
    ) -> KeychainAdd;
    fn with_value(
        &self,
        locator: &[u8; LOCATOR_BYTES],
        ownership: &[u8; OWNERSHIP_BYTES],
        visitor: &mut dyn FnMut(&[u8]),
    ) -> KeychainRead;
    fn delete_owned(
        &self,
        locator: &[u8; LOCATOR_BYTES],
        ownership: &[u8; OWNERSHIP_BYTES],
    ) -> KeychainDelete;
}

fn metadata(intent: EnrollmentIntent) -> [u8; 112] {
    let mut result = [0; 112];
    result[..8].copy_from_slice(b"KLKEY001");
    result[8..40].copy_from_slice(&intent.source().bytes());
    result[40..72].copy_from_slice(&intent.record().identifier());
    result[72..104].copy_from_slice(&intent.ownership());
    result[104..].copy_from_slice(&intent.credential_version().to_le_bytes());
    result
}
fn locator(intent: EnrollmentIntent) -> [u8; LOCATOR_BYTES] {
    let mut locator = [0; LOCATOR_BYTES];
    locator[..32].copy_from_slice(&intent.source().bytes());
    locator[32..].copy_from_slice(&intent.record().identifier());
    locator
}
fn ownership(intent: EnrollmentIntent) -> [u8; OWNERSHIP_BYTES] {
    Sha256::digest(metadata(intent)).into()
}

/// Persistent provider for Core's owned enrollment protocol. It does not decide
/// session eligibility, configured state, retry policy or journal publication.
pub struct ProtectedKeychainProvider<P: ProtectedKeychain>(Arc<P>);
impl<P: ProtectedKeychain> ProtectedKeychainProvider<P> {
    pub fn new(port: Arc<P>) -> Self {
        Self(port)
    }
}
impl<P: ProtectedKeychain> EnrollmentProvider for ProtectedKeychainProvider<P> {
    fn publish_configuration_if_current(
        &self,
        publish: &mut dyn FnMut() -> Result<(), vault_domain::CoreError>,
    ) -> Result<(), vault_domain::CoreError> {
        self.0.publish_configuration_if_current(publish)
    }
    // Unjournaled legacy calls cannot reach a durable OS capability.
    fn store_and_verify(
        &self,
        _: EnrollmentRecord,
        _: &dyn QuickUnlockMaterial,
    ) -> EnrollmentStoreOutcome {
        EnrollmentStoreOutcome::Uncertain
    }
    fn remove(&self, _: EnrollmentRecord) -> EnrollmentCleanupOutcome {
        EnrollmentCleanupOutcome::Uncertain
    }
    fn store_and_verify_persistent(
        &self,
        intent: EnrollmentIntent,
        material: &dyn QuickUnlockMaterial,
    ) -> EnrollmentStoreOutcome {
        let mut payload = Zeroizing::new([0; PAYLOAD_BYTES]);
        payload[..112].copy_from_slice(&metadata(intent));
        let mut visits = 0usize;
        let mut valid = true;
        material.with_bytes(&mut |bytes| {
            visits = visits.saturating_add(1);
            if bytes.len() == 32 {
                payload[112..].copy_from_slice(bytes);
            } else {
                valid = false;
            }
        });
        if visits != 1 || !valid {
            return EnrollmentStoreOutcome::Uncertain;
        }
        let locator = locator(intent);
        let ownership = ownership(intent);
        let added = self.0.add(&locator, &ownership, payload.as_ref());
        match added {
            KeychainAdd::Cancelled => return EnrollmentStoreOutcome::Cancelled,
            KeychainAdd::Uncertain => return EnrollmentStoreOutcome::Uncertain,
            _ => {}
        }
        let mut reads = 0usize;
        let mut matches = false;
        let outcome = self.0.with_value(&locator, &ownership, &mut |bytes| {
            reads = reads.saturating_add(1);
            // Length is public framing metadata. Secret equality uses ctutils.
            matches = bytes.len() == PAYLOAD_BYTES && bytes.ct_eq(payload.as_slice()).to_bool();
        });
        match outcome {
            KeychainRead::Delivered if reads == 1 && matches => EnrollmentStoreOutcome::Verified,
            KeychainRead::Cancelled => EnrollmentStoreOutcome::Cancelled,
            KeychainRead::Missing if added == KeychainAdd::Exists => {
                EnrollmentStoreOutcome::Foreign
            }
            KeychainRead::Delivered if reads == 1 && added == KeychainAdd::Exists => {
                EnrollmentStoreOutcome::Foreign
            }
            _ => EnrollmentStoreOutcome::Uncertain,
        }
    }
    fn remove_persistent(&self, intent: EnrollmentIntent) -> EnrollmentCleanupOutcome {
        match self.0.delete_owned(&locator(intent), &ownership(intent)) {
            // Missing means no record matching this complete ownership tuple;
            // a foreign account at the same locator is deliberately untouched.
            KeychainDelete::Removed | KeychainDelete::Missing => EnrollmentCleanupOutcome::Removed,
            KeychainDelete::Uncertain => EnrollmentCleanupOutcome::Uncertain,
        }
    }
}

impl<P: ProtectedKeychain> vault_application::quick_unlock::QuickUnlockReadProvider
    for ProtectedKeychainProvider<P>
{
    fn publish_if_current(
        &self,
        publish: &mut dyn FnMut()
            -> Result<vault_application::SessionToken, vault_domain::CoreError>,
    ) -> Result<vault_application::SessionToken, vault_domain::CoreError> {
        self.0.publish_if_current(publish)
    }
    fn read_protected(
        &self,
        intent: EnrollmentIntent,
        receive: &mut dyn FnMut(&[u8]) -> Result<(), vault_domain::CoreError>,
    ) -> vault_application::quick_unlock::QuickUnlockReadOutcome {
        use vault_application::quick_unlock::QuickUnlockReadOutcome as Outcome;
        let mut reads = 0usize;
        let mut valid = false;
        let mut factor = Zeroizing::new([0; 32]);
        let outcome = self
            .0
            .with_value(&locator(intent), &ownership(intent), &mut |bytes| {
                reads = reads.saturating_add(1);
                valid =
                    bytes.len() == PAYLOAD_BYTES && bytes[..112].ct_eq(&metadata(intent)).to_bool();
                if valid {
                    factor.copy_from_slice(&bytes[112..]);
                }
            });
        match outcome {
            KeychainRead::Delivered if reads == 1 && valid => {
                if receive(factor.as_ref()).is_ok() {
                    Outcome::Delivered
                } else {
                    Outcome::Uncertain
                }
            }
            KeychainRead::Delivered if reads == 1 => Outcome::Foreign,
            KeychainRead::Missing => Outcome::Foreign,
            KeychainRead::Cancelled => Outcome::Cancelled,
            KeychainRead::Unavailable => Outcome::Unavailable,
            _ => Outcome::Uncertain,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        collections::BTreeMap,
        sync::{
            Mutex,
            atomic::{AtomicUsize, Ordering},
        },
    };
    use vault_application::quick_unlock::{
        EnrollmentJournal, EnrollmentJournalPhase, EnrollmentJournalPublication,
        EnrollmentJournalRecord,
    };
    use vault_domain::CoreError;

    type Item = ([u8; 32], Zeroizing<Vec<u8>>);
    #[derive(Default)]
    struct Port {
        items: Mutex<BTreeMap<[u8; 64], Item>>,
        read_mode: AtomicUsize,
        add_calls: AtomicUsize,
    }
    impl ProtectedKeychain for Port {
        fn add(&self, locator: &[u8; 64], ownership: &[u8; 32], payload: &[u8]) -> KeychainAdd {
            self.add_calls.fetch_add(1, Ordering::SeqCst);
            let mut items = self.items.lock().unwrap();
            match items.entry(*locator) {
                std::collections::btree_map::Entry::Occupied(_) => KeychainAdd::Exists,
                std::collections::btree_map::Entry::Vacant(entry) => {
                    entry.insert((*ownership, Zeroizing::new(payload.to_vec())));
                    KeychainAdd::Created
                }
            }
        }
        fn with_value(
            &self,
            locator: &[u8; 64],
            ownership: &[u8; 32],
            visitor: &mut dyn FnMut(&[u8]),
        ) -> KeychainRead {
            let items = self.items.lock().unwrap();
            let Some((owner, value)) = items.get(locator) else {
                return KeychainRead::Missing;
            };
            if owner != ownership {
                return KeychainRead::Missing;
            }
            match self.read_mode.load(Ordering::SeqCst) {
                1 => KeychainRead::Cancelled,
                2 => KeychainRead::Uncertain,
                3 => {
                    visitor(value);
                    visitor(value);
                    KeychainRead::Delivered
                }
                4 => {
                    let mut wrong = Zeroizing::new(value.to_vec());
                    wrong[143] ^= 1;
                    visitor(&wrong);
                    KeychainRead::Delivered
                }
                5 => KeychainRead::Delivered,
                6 | 7 => {
                    let mut wrong = Zeroizing::new(value.to_vec());
                    wrong[if self.read_mode.load(Ordering::SeqCst) == 6 {
                        8
                    } else {
                        104
                    }] ^= 1;
                    visitor(&wrong);
                    KeychainRead::Delivered
                }
                _ => {
                    visitor(value);
                    KeychainRead::Delivered
                }
            }
        }
        fn delete_owned(&self, locator: &[u8; 64], ownership: &[u8; 32]) -> KeychainDelete {
            let mut items = self.items.lock().unwrap();
            if items
                .get(locator)
                .is_some_and(|(owner, _)| owner == ownership)
            {
                items.remove(locator);
                KeychainDelete::Removed
            } else {
                KeychainDelete::Missing
            }
        }
    }
    struct Material(usize);
    impl QuickUnlockMaterial for Material {
        fn with_bytes(&self, visit: &mut dyn FnMut(&[u8])) {
            visit(&[17; 32]);
            if self.0 > 1 {
                visit(&[17; 32]);
            }
        }
    }
    fn intent(nonce: u8, version: u64) -> EnrollmentIntent {
        let mut bytes = [0; 152];
        bytes[..8].copy_from_slice(b"KLENRL01");
        bytes[8] = 1;
        bytes[16..48].fill(41);
        bytes[48..80].fill(42);
        bytes[80..112].fill(nonce);
        bytes[112..120].copy_from_slice(&version.to_le_bytes());
        let hash = Sha256::digest(&bytes[..120]);
        bytes[120..].copy_from_slice(&hash);
        EnrollmentJournalRecord::decode(&bytes).unwrap().intent()
    }
    #[test]
    fn framed_readback_is_required_and_exact_retries_do_not_overwrite() {
        let port = Arc::new(Port::default());
        let provider = ProtectedKeychainProvider::new(port.clone());
        let intent = intent(43, 1);
        assert!(
            provider.store_and_verify_persistent(intent, &Material(1))
                == EnrollmentStoreOutcome::Verified
        );
        assert!(
            provider.store_and_verify_persistent(intent, &Material(1))
                == EnrollmentStoreOutcome::Verified
        );
        assert!(port.items.lock().unwrap().len() == 1);
        assert!(provider.remove_persistent(intent) == EnrollmentCleanupOutcome::Removed);
        assert!(port.items.lock().unwrap().is_empty());
    }
    #[test]
    fn mismatched_nonce_or_credential_version_never_deletes_foreign_record() {
        for other in [intent(44, 1), intent(43, 2)] {
            let port = Arc::new(Port::default());
            let provider = ProtectedKeychainProvider::new(port.clone());
            let original = intent(43, 1);
            assert!(
                provider.store_and_verify_persistent(original, &Material(1))
                    == EnrollmentStoreOutcome::Verified
            );
            assert!(
                provider.store_and_verify_persistent(other, &Material(1))
                    == EnrollmentStoreOutcome::Foreign
            );
            assert!(provider.remove_persistent(other) == EnrollmentCleanupOutcome::Removed);
            assert!(port.items.lock().unwrap().len() == 1);
            assert!(provider.remove_persistent(original) == EnrollmentCleanupOutcome::Removed);
        }
    }
    #[test]
    fn malformed_or_unconfirmed_readback_cannot_verify_and_cancel_is_distinct() {
        for mode in 1..=7 {
            let port = Arc::new(Port::default());
            port.read_mode.store(mode, Ordering::SeqCst);
            let provider = ProtectedKeychainProvider::new(port);
            let outcome = provider.store_and_verify_persistent(intent(43, 1), &Material(1));
            assert!(outcome != EnrollmentStoreOutcome::Verified);
            if mode == 1 {
                assert!(outcome == EnrollmentStoreOutcome::Cancelled);
            }
        }
    }
    #[test]
    fn invalid_material_and_legacy_calls_never_reach_os_port() {
        struct Short;
        impl QuickUnlockMaterial for Short {
            fn with_bytes(&self, visit: &mut dyn FnMut(&[u8])) {
                visit(&[17; 31]);
            }
        }
        let port = Arc::new(Port::default());
        let provider = ProtectedKeychainProvider::new(port.clone());
        let intent = intent(43, 1);
        assert!(
            provider.store_and_verify_persistent(intent, &Material(2))
                == EnrollmentStoreOutcome::Uncertain
        );
        assert!(
            provider.store_and_verify_persistent(intent, &Short)
                == EnrollmentStoreOutcome::Uncertain
        );
        assert!(
            provider.store_and_verify(intent.record(), &Material(1))
                == EnrollmentStoreOutcome::Uncertain
        );
        assert!(provider.remove(intent.record()) == EnrollmentCleanupOutcome::Uncertain);
        assert!(port.add_calls.load(Ordering::SeqCst) == 0);
    }
    #[derive(Default)]
    struct Journal(Mutex<Vec<EnrollmentJournalRecord>>);
    impl EnrollmentJournal for Journal {
        fn persist(
            &self,
            row: EnrollmentJournalRecord,
            publication: &EnrollmentJournalPublication<'_>,
        ) -> Result<(), CoreError> {
            publication.publish(|| {
                let mut rows = self.0.lock().map_err(|_| CoreError::Internal)?;
                rows.retain(|old| old.intent().record() != row.intent().record());
                if row.phase() != EnrollmentJournalPhase::Retired {
                    rows.push(row);
                }
                Ok(())
            })
        }
        fn load(&self) -> Result<Vec<EnrollmentJournalRecord>, CoreError> {
            Ok(self.0.lock().unwrap().clone())
        }
    }
    pub(super) struct Entropy;
    impl vault_application::password::PasswordEntropy for Entropy {
        fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
            getrandom::fill(bytes).map_err(|_| CoreError::Internal)
        }
    }
    #[test]
    fn authenticated_kdbx_material_drives_core_journal_and_os_adapter_without_dart() {
        use vault_application::{
            CoreHost, UnlockCredentials,
            quick_unlock::{EnrollmentBinding, EnrollmentSourceIdentity},
        };
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 }; // Explicit synthetic fixture only.
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("synthetic-enroll-only"),
        )
        .unwrap();
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, &bytes).unwrap();
        let stable = EnrollmentSourceIdentity::new([67; 32]).unwrap();
        let owner = vault_application::quick_unlock::EnrollmentConfigurationOwner::load(Arc::new(
            ConfigurationStore::default(),
        ))
        .unwrap();
        host.attach_enrollment_configuration(source, stable, owner.clone())
            .unwrap();
        let token = host
            .unlock_source(
                &vault_kdbx::KdbxCodec,
                source,
                UnlockCredentials {
                    password: Some("synthetic-enroll-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        host.bind_enrollment_configuration(source, token, stable, owner)
            .unwrap();
        let journal = Arc::new(Journal::default());
        let port = Arc::new(Port::default());
        let provider = Arc::new(ProtectedKeychainProvider::new(port.clone()));
        let request = host
            .enrollment_prepare_persistent(
                EnrollmentBinding {
                    source,
                    token,
                    revision: 0,
                },
                EnrollmentSourceIdentity::new([67; 32]).unwrap(),
                1,
                &Entropy,
                journal.clone(),
            )
            .unwrap();
        assert!(
            host.enrollment_dispatch(request, provider).unwrap()
                == EnrollmentStoreOutcome::Verified
        );
        let receipt = host.enrollment_finish(request).unwrap();
        assert!(journal.load().unwrap()[0].phase() == EnrollmentJournalPhase::Committed);
        host.lock_sessions().unwrap();
        assert!(port.items.lock().unwrap().len() == 1);
        host.enrollment_retire(&receipt).unwrap();
        assert!(port.items.lock().unwrap().is_empty());
        assert!(journal.load().unwrap().is_empty());
    }
    #[derive(Default)]
    struct ConfigurationStore {
        rows: Mutex<Vec<vault_application::quick_unlock::EnrollmentConfigurationRecord>>,
        fail_pending: AtomicUsize,
    }
    impl vault_application::quick_unlock::EnrollmentConfigurationStore for ConfigurationStore {
        fn with_exact_current(
            &self,
            expected: vault_application::quick_unlock::EnrollmentConfigurationRecord,
            publication: &vault_application::quick_unlock::QuickUnlockConfigurationPublication<'_>,
        ) -> Result<vault_application::SessionToken, CoreError> {
            let rows = self.rows.lock().map_err(|_| CoreError::Internal)?;
            if rows
                .iter()
                .find(|row| row.source() == expected.source())
                .copied()
                != Some(expected)
            {
                return Err(CoreError::Conflict);
            }
            publication.publish()
        }
        fn load(
            &self,
        ) -> Result<Vec<vault_application::quick_unlock::EnrollmentConfigurationRecord>, CoreError>
        {
            Ok(self.rows.lock().unwrap().clone())
        }
        fn persist(
            &self,
            expected: Option<vault_application::quick_unlock::EnrollmentConfigurationRecord>,
            next: vault_application::quick_unlock::EnrollmentConfigurationRecord,
            publication: &vault_application::quick_unlock::EnrollmentConfigurationPublication<'_>,
        ) -> Result<(), CoreError> {
            use vault_application::quick_unlock::EnrollmentConfigurationPhase;
            let failure = if next.phase() == EnrollmentConfigurationPhase::RevocationPending {
                self.fail_pending.swap(0, Ordering::SeqCst)
            } else {
                0
            };
            if failure == 1 {
                return Err(CoreError::Internal);
            }
            let mut rows = self.rows.lock().map_err(|_| CoreError::Internal)?;
            let current = rows
                .iter()
                .find(|row| row.source() == next.source())
                .copied();
            if current != expected && current != Some(next) {
                return Err(CoreError::Conflict);
            }
            publication.publish(|| {
                rows.retain(|r| r.source() != next.source());
                rows.push(next);
                Ok(())
            })?;
            if failure == 2 {
                return Err(CoreError::Internal);
            }
            Ok(())
        }
    }
    #[cfg(feature = "local-product")]
    #[test]
    fn real_kdbx_credential_acceptance_revokes_config_before_recovery_and_preserves_failure() {
        use vault_application::{
            CoreHost, UnlockCredentials, VaultCodec,
            quick_unlock::{
                EnrollmentBinding, EnrollmentConfigurationOwner, EnrollmentConfigurationPhase,
                EnrollmentSourceIdentity,
            },
            save::{RecoveryDraft, RecoveryId, RecoveryPublication, RecoveryStore},
            storage::{EncryptedSnapshot, StorageError, StorageVersion},
        };
        struct Recovery {
            fail: bool,
            bytes: Mutex<Vec<u8>>,
        }
        impl RecoveryStore for Recovery {
            fn persist(
                &self,
                draft: RecoveryDraft<'_>,
                publication: &RecoveryPublication<'_>,
            ) -> Result<(), StorageError> {
                if self.fail {
                    return Err(StorageError::Unavailable);
                }
                publication
                    .publish(|| *self.bytes.lock().unwrap() = draft.encrypted().to_vec())
                    .map_err(|_| StorageError::Unavailable)
            }
        }
        // All passwords and low-cost KDF parameters belong to synthetic fixtures.
        for mode in 0..6 {
            let mut db = keepass::db::Database::new();
            db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
            let mut original = Vec::new();
            db.save(
                &mut original,
                keepass::DatabaseKey::new().with_password("synthetic-before-only"),
            )
            .unwrap();
            let host = CoreHost::default();
            let source = host.source_create().unwrap();
            let ticket = host.source_read_begin(source).unwrap();
            host.source_read_publish(ticket, &original).unwrap();
            let stable = EnrollmentSourceIdentity::new([72; 32]).unwrap();
            let config_store = Arc::new(ConfigurationStore::default());
            let owner = EnrollmentConfigurationOwner::load(config_store.clone()).unwrap();
            host.attach_enrollment_configuration(source, stable, owner.clone())
                .unwrap();
            let token = host
                .unlock_source(
                    &vault_kdbx::EditableKdbxCodec,
                    source,
                    UnlockCredentials {
                        password: Some("synthetic-before-only"),
                        keyfile: None,
                    },
                )
                .unwrap();
            let binding = host
                .save_attach_formal(
                    token,
                    &EncryptedSnapshot {
                        bytes: original.clone(),
                        version: StorageVersion(1),
                    },
                )
                .unwrap();
            host.bind_enrollment_configuration(source, token, stable, owner.clone())
                .unwrap();
            if mode < 4 {
                let journal = Arc::new(Journal::default());
                let port = Arc::new(Port::default());
                let request = host
                    .enrollment_prepare_persistent(
                        EnrollmentBinding {
                            source,
                            token,
                            revision: 0,
                        },
                        stable,
                        1,
                        &Entropy,
                        journal,
                    )
                    .unwrap();
                host.enrollment_dispatch(
                    request,
                    Arc::new(ProtectedKeychainProvider::new(port.clone())),
                )
                .unwrap();
                host.enrollment_finish(request).unwrap();
                host.configuration_enable(request).unwrap();
                assert!(
                    owner.current(stable).unwrap().unwrap().phase()
                        == EnrollmentConfigurationPhase::Enabled
                );
            } else if mode == 5 {
                host.configuration_disable(source, token).unwrap();
            }
            // An independently authenticated old session cannot relabel its old
            // password factor with the new configuration version after change.
            let older_host = CoreHost::default();
            let older_source = older_host.source_create().unwrap();
            let read = older_host.source_read_begin(older_source).unwrap();
            older_host.source_read_publish(read, &original).unwrap();
            older_host
                .attach_enrollment_configuration(older_source, stable, owner.clone())
                .unwrap();
            let older_token = older_host
                .unlock_source(
                    &vault_kdbx::EditableKdbxCodec,
                    older_source,
                    UnlockCredentials {
                        password: Some("synthetic-before-only"),
                        keyfile: None,
                    },
                )
                .unwrap();
            older_host
                .bind_enrollment_configuration(older_source, older_token, stable, owner.clone())
                .unwrap();
            config_store
                .fail_pending
                .store(if mode < 3 { mode } else { 0 }, Ordering::SeqCst);
            let recovery = Recovery {
                fail: mode == 3,
                bytes: Mutex::new(Vec::new()),
            };
            let result = host.change_credentials_recoverable(
                token,
                binding,
                UnlockCredentials {
                    password: Some("synthetic-after-only"),
                    keyfile: None,
                },
                0,
                RecoveryId::new(stable.bytes()).unwrap(),
                &recovery,
            );
            let current = owner.current(stable).unwrap().unwrap();
            if mode == 0 || mode >= 4 {
                let plan = result.unwrap();
                assert!(current.phase() == EnrollmentConfigurationPhase::Disabled);
                assert!(current.credential_version() == 2);
                assert!(
                    vault_kdbx::KdbxCodec
                        .unlock(plan.encrypted(), "synthetic-after-only")
                        .is_ok()
                );
                assert!(
                    vault_kdbx::KdbxCodec
                        .unlock(plan.encrypted(), "synthetic-before-only")
                        .is_err()
                );
                assert!(
                    keepass::Database::open(
                        &mut std::io::Cursor::new(plan.encrypted()),
                        keepass::DatabaseKey::new().with_password("synthetic-after-only"),
                    )
                    .is_ok()
                );
                assert!(
                    keepass::Database::open(
                        &mut std::io::Cursor::new(plan.encrypted()),
                        keepass::DatabaseKey::new().with_password("synthetic-before-only"),
                    )
                    .is_err()
                );
                assert!(recovery.bytes.lock().unwrap().as_slice() == plan.encrypted());
                assert!(host.save_status(binding).unwrap().revision == 1);
                assert!(
                    older_host
                        .enrollment_prepare_persistent(
                            EnrollmentBinding {
                                source: older_source,
                                token: older_token,
                                revision: 0
                            },
                            stable,
                            2,
                            &Entropy,
                            Arc::new(Journal::default()),
                        )
                        .is_err()
                );
            } else {
                assert!(result.is_err());
                assert!(host.save_status(binding).unwrap().revision == 0);
                assert!(recovery.bytes.lock().unwrap().is_empty());
                assert!(
                    current.phase()
                        == if mode == 1 {
                            EnrollmentConfigurationPhase::Enabled
                        } else {
                            EnrollmentConfigurationPhase::RevocationPending
                        }
                );
            }
            assert!(owner.is_enabled(stable).unwrap() == (mode == 1));
            assert!(
                vault_kdbx::KdbxCodec
                    .unlock(&original, "synthetic-before-only")
                    .is_ok()
            );
            assert!(
                vault_kdbx::KdbxCodec
                    .unlock(&original, "synthetic-after-only")
                    .is_err()
            );
        }
    }
}
