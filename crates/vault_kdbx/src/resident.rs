//! Capacity-based retained-model charges, separate from cache/RSS/KDF memory.
use std::sync::{
    Arc, OnceLock,
    atomic::{AtomicUsize, Ordering},
};
use vault_domain::CoreError;
const IMAGE_BYTES: usize = 256 * 1024 * 1024;
const DOCUMENT_BYTES: usize = 128 * 1024 * 1024;
pub(super) struct Budget {
    used: AtomicUsize,
    image: usize,
    document: usize,
}
impl Budget {
    pub(super) fn new(image: usize, document: usize) -> Self {
        Self {
            used: AtomicUsize::new(0),
            image,
            document,
        }
    }
    fn add(&self, bytes: usize) -> Result<(), CoreError> {
        self.used
            .fetch_update(Ordering::AcqRel, Ordering::Acquire, |used| {
                used.checked_add(bytes).filter(|next| *next <= self.image)
            })
            .map_err(|_| CoreError::ResourceLimit)?;
        Ok(())
    }
    pub(super) fn reserve(self: &Arc<Self>, bytes: usize) -> Result<Lease, CoreError> {
        if bytes > self.document {
            return Err(CoreError::ResourceLimit);
        }
        self.add(bytes)?;
        Ok(Lease {
            budget: self.clone(),
            bytes,
        })
    }
}
pub(super) fn shared() -> Arc<Budget> {
    static BUDGET: OnceLock<Arc<Budget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(Budget::new(IMAGE_BYTES, DOCUMENT_BYTES)))
        .clone()
}
pub(super) struct Lease {
    budget: Arc<Budget>,
    bytes: usize,
}
impl Lease {
    #[cfg(feature = "local-write")]
    pub(super) fn fork(&self) -> Result<Self, CoreError> {
        self.budget.reserve(self.bytes)
    }

    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    pub(super) fn charged(&self) -> usize {
        self.bytes
    }
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    pub(super) fn grow(&mut self, additional: usize) -> Result<(), CoreError> {
        let next = self
            .bytes
            .checked_add(additional)
            .filter(|next| *next <= self.budget.document)
            .ok_or(CoreError::ResourceLimit)?;
        self.budget.add(additional)?;
        self.bytes = next;
        Ok(())
    }
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    pub(super) fn shrink(&mut self, actual: usize) -> Result<(), CoreError> {
        let freed = self.bytes.checked_sub(actual).ok_or(CoreError::Internal)?;
        self.budget.used.fetch_sub(freed, Ordering::AcqRel);
        self.bytes = actual;
        Ok(())
    }
}
impl Drop for Lease {
    fn drop(&mut self) {
        self.budget.used.fetch_sub(self.bytes, Ordering::AcqRel);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn model_leases_refuse_overflow_and_keep_failed_growth_unchanged() {
        let budget = Arc::new(Budget::new(12, 10));
        let mut a = budget.reserve(6).unwrap();
        let b = budget.reserve(6).unwrap();
        assert_eq!(a.grow(1), Err(CoreError::ResourceLimit));
        assert_eq!(a.charged(), 6);
        assert_eq!(
            budget
                .reserve(usize::MAX)
                .err()
                .map(|error| error == CoreError::ResourceLimit),
            Some(true)
        );
        drop(b);
        a.grow(4).unwrap();
        assert_eq!(a.grow(1), Err(CoreError::ResourceLimit));
        a.shrink(3).unwrap();
        assert!(budget.reserve(9).is_ok());
        drop(a);
        assert_eq!(budget.used.load(Ordering::Acquire), 0);
    }
    fn fixture() -> (Vec<u8>, String) {
        fixture_with_protected_title(true)
    }
    fn fixture_with_protected_title(protected: bool) -> (Vec<u8>, String) {
        use keepass::{
            Database, DatabaseKey,
            config::KdfConfig,
            db::{Value, fields},
        };
        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            if protected {
                entry.set_protected(fields::TITLE, "synthetic original");
            } else {
                entry.set_unprotected(fields::TITLE, "synthetic original");
            }
            entry.add_attachment("synthetic", Value::protected(vec![7; 1024]));
            entry.id().uuid().to_string()
        };
        let mut encoded = Vec::new();
        database
            .save(
                &mut encoded,
                DatabaseKey::new().with_password("fixture-only"),
            )
            .unwrap();
        (encoded, id)
    }
    fn credentials() -> vault_application::UnlockCredentials<'static> {
        vault_application::UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        }
    }
    #[test]
    fn real_models_share_budget_and_rejected_admission_leaves_no_charge() {
        let (encoded, _) = fixture();
        let pilot = crate::decode_document(&encoded, credentials()).unwrap();
        let charge = pilot._resident.charged();
        drop(pilot);
        let pool = Arc::new(Budget::new(charge * 2, charge * 2));
        let a = crate::decode_document_with_budget(&encoded, credentials(), pool.clone()).unwrap();
        let b = crate::decode_document_with_budget(&encoded, credentials(), pool.clone()).unwrap();
        assert_eq!(
            crate::decode_document_with_budget(&encoded, credentials(), pool.clone()).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(pool.used.load(Ordering::Acquire), charge * 2);
        drop(a);
        assert!(crate::decode_document_with_budget(&encoded, credentials(), pool.clone()).is_ok());
        drop(b);
        assert_eq!(pool.used.load(Ordering::Acquire), 0);
        let small = Arc::new(Budget::new(charge * 2, charge - 1));
        assert_eq!(
            crate::decode_document_with_budget(&encoded, credentials(), small.clone()).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(small.used.load(Ordering::Acquire), 0);
    }
    #[test]
    fn locking_core_does_not_release_a_real_model_still_used_by_query() {
        use std::sync::{Condvar, Mutex, mpsc};
        use std::time::Duration;
        use vault_application::{CoreHost, VaultCodec, VaultDocument};
        use vault_domain::EntrySummary;
        struct Codec {
            pool: Arc<Budget>,
            entered: mpsc::Sender<()>,
            gate: Arc<(Mutex<bool>, Condvar)>,
        }
        struct Held {
            model: crate::KdbxDocument,
            entered: mpsc::Sender<()>,
            gate: Arc<(Mutex<bool>, Condvar)>,
        }
        impl VaultCodec for Codec {
            fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
                Ok(Box::new(Held {
                    model: crate::decode_document_with_budget(
                        input,
                        credentials(),
                        self.pool.clone(),
                    )?,
                    entered: self.entered.clone(),
                    gate: self.gate.clone(),
                }))
            }
        }
        impl VaultDocument for Held {
            fn page(&self, offset: u64, limit: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
                self.entered.send(()).unwrap();
                let guard = self.gate.0.lock().unwrap();
                drop(
                    self.gate
                        .1
                        .wait_timeout_while(guard, Duration::from_secs(5), |ready| !*ready)
                        .unwrap(),
                );
                self.model.page(offset, limit)
            }
        }
        let (encoded, _) = fixture();
        let pilot = crate::decode_document(&encoded, credentials()).unwrap();
        let charge = pilot._resident.charged();
        drop(pilot);
        let pool = Arc::new(Budget::new(charge, charge));
        let gate = Arc::new((Mutex::new(false), Condvar::new()));
        let (entered, receiving) = mpsc::channel();
        let codec = Codec {
            pool: pool.clone(),
            entered,
            gate: gate.clone(),
        };
        let host = Arc::new(CoreHost::default());
        let token = host.unlock(&codec, &encoded, "fixture-only").unwrap();
        let querying = host.clone();
        let worker = std::thread::spawn(move || querying.page(token, 0, 1));
        let query_entered = receiving.recv_timeout(Duration::from_secs(2)).is_ok();
        let locked = host.lock(token.handle);
        let refused =
            crate::decode_document_with_budget(&encoded, credentials(), pool.clone()).err();
        *gate.0.lock().unwrap() = true;
        gate.1.notify_all();
        assert_eq!(worker.join().unwrap().err(), Some(CoreError::StaleEpoch));
        assert!(query_entered && locked.is_ok());
        assert_eq!(refused, Some(CoreError::ResourceLimit));
        assert_eq!(pool.used.load(Ordering::Acquire), 0);
        assert!(crate::decode_document_with_budget(&encoded, credentials(), pool).is_ok());
    }
    #[cfg(feature = "dev-fixtures")]
    #[test]
    fn editor_reserves_before_mutation_and_returns_excess_after_actual_growth() {
        use vault_application::{
            CoreHost, VaultCodec, VaultDocument,
            save::SavePhase,
            storage::{EncryptedSnapshot, StorageVersion},
        };
        struct Codec(Arc<Budget>);
        impl VaultCodec for Codec {
            fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
                let mut document =
                    crate::decode_document_with_budget(input, credentials(), self.0.clone())?;
                document.fixture_mode = Some(crate::synthetic_edit::FixtureMode::Password);
                Ok(Box::new(document))
            }
        }
        let (encoded, id) = fixture();
        let pilot = crate::decode_document(&encoded, credentials()).unwrap();
        let charge = pilot._resident.charged();
        let entry = pilot.database.entry(pilot.order[0]).unwrap();
        let extra = entry.title_edit_allocation_charge(16).unwrap();
        drop(pilot);
        let pool = Arc::new(Budget::new(charge + extra - 1, charge + extra - 1));
        let host = CoreHost::default();
        let token = host
            .unlock(&Codec(pool.clone()), &encoded, "fixture-only")
            .unwrap();
        let binding = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: encoded.clone(),
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        assert_eq!(
            host.edit_title(token, binding, &id, "synthetic change"),
            Err(CoreError::ResourceLimit)
        );
        assert_eq!(host.page(token, 0, 1).unwrap().revision, 0);
        assert_eq!(host.save_status(binding).unwrap().phase, SavePhase::Clean);
        assert_eq!(pool.used.load(Ordering::Acquire), charge);
        host.shutdown();
        assert_eq!(pool.used.load(Ordering::Acquire), 0);
        {
            // Protected titles intentionally do not enter summary projections;
            // use an explicitly visible synthetic title for this state check.
            let (encoded, id) = fixture_with_protected_title(false);
            let pool = Arc::new(Budget::new(128 * 1024, 128 * 1024));
            let host = CoreHost::default();
            let token = host
                .unlock(&Codec(pool.clone()), &encoded, "fixture-only")
                .unwrap();
            let binding = host
                .save_attach(
                    token,
                    &EncryptedSnapshot {
                        bytes: encoded.clone(),
                        version: StorageVersion(2),
                    },
                )
                .unwrap();
            host.edit_title(token, binding, &id, "first").unwrap();
            let blocker = pool
                .reserve(pool.image - pool.used.load(Ordering::Acquire))
                .unwrap();
            assert_eq!(
                host.edit_title(token, binding, &id, "second"),
                Err(CoreError::ResourceLimit)
            );
            let page = host.page(token, 0, 1).unwrap();
            assert_eq!(page.revision, 1);
            assert!(page.entries[0].title.as_deref() == Some("first"));
            assert_eq!(host.save_status(binding).unwrap().phase, SavePhase::Dirty);
            drop(page);
            drop(blocker);
            host.edit_title(token, binding, &id, "second").unwrap();
            assert_eq!(host.page(token, 0, 1).unwrap().revision, 2);
            host.shutdown();
            assert_eq!(pool.used.load(Ordering::Acquire), 0);
        }
        let pool = Arc::new(Budget::new(128 * 1024, 128 * 1024));
        let mut document =
            crate::decode_document_with_budget(&encoded, credentials(), pool.clone()).unwrap();
        document.fixture_mode = Some(crate::synthetic_edit::FixtureMode::Password);
        let mut successes = 0;
        for index in 0..256 {
            let history_before = document
                .database
                .entry(document.order[0])
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len();
            let charge_before = document._resident.charged();
            match crate::synthetic_edit::edit_title(
                &mut document,
                &id,
                &format!("synthetic-{index}"),
            ) {
                Ok(()) => {
                    successes += 1;
                    assert_eq!(
                        document._resident.charged(),
                        crate::document_charge(&document).unwrap()
                    );
                }
                Err(CoreError::ResourceLimit) => {
                    assert_eq!(document._resident.charged(), charge_before);
                    assert_eq!(
                        document
                            .database
                            .entry(document.order[0])
                            .unwrap()
                            .history
                            .as_ref()
                            .unwrap()
                            .get_entries()
                            .len(),
                        history_before
                    );
                    break;
                }
                Err(_) => panic!("synthetic editor allocation invariant failed"),
            }
        }
        assert!(successes > 4 && successes < 256);
        assert_eq!(
            pool.used.load(Ordering::Acquire),
            document._resident.charged()
        );
        drop(document);
        assert_eq!(pool.used.load(Ordering::Acquire), 0);
    }
}
