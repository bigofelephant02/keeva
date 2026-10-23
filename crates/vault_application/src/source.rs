//! Read-only external snapshots. Native URLs/authorizations never enter Application.
use crate::cache_budget::{CacheBudget, CacheReservation, shared_cache_budget};
use crate::storage::*;
use std::sync::{Arc, Mutex};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SourceReadTicket {
    pub source: u64,
    pub request: u64,
}

pub(crate) struct ReadOnlySource {
    locator: String,
    snapshot: Mutex<Option<Arc<CachedSnapshot>>>,
    budget: Arc<CacheBudget>,
}
// Fields drop in declaration order: release the actual Vec before returning
// its byte reservation to other threads.
pub(crate) struct CachedSnapshot {
    snapshot: EncryptedSnapshot,
    _reservation: CacheReservation,
}

impl CachedSnapshot {
    pub(crate) fn bytes(&self) -> &[u8] {
        &self.snapshot.bytes
    }
}

impl ReadOnlySource {
    pub(crate) fn new(id: u64) -> Self {
        Self {
            locator: id.to_string(),
            snapshot: Mutex::new(None),
            budget: shared_cache_budget(),
        }
    }
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    pub(crate) fn clear(&self) -> Result<(), StorageError> {
        *self
            .snapshot
            .lock()
            .map_err(|_| StorageError::Unavailable)? = None;
        Ok(())
    }
    // Immutable, budget-owned ciphertext. The Core decoder holds this Arc
    // across expensive work, without holding either source or host mutex.
    pub(crate) fn borrow_snapshot(
        &self,
        locator: &str,
    ) -> Result<Arc<CachedSnapshot>, StorageError> {
        if locator != self.locator {
            return Err(StorageError::InvalidLocator);
        }
        self.snapshot
            .lock()
            .map_err(|_| StorageError::Unavailable)?
            .as_ref()
            .cloned()
            .ok_or(StorageError::NotFound)
    }
    pub(crate) fn reserve(&self, bytes: usize) -> Result<CacheReservation, StorageError> {
        self.budget.reserve(bytes)
    }
    #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
    pub(crate) fn replace(&self, snapshot: EncryptedSnapshot) -> Result<(), StorageError> {
        let reservation = self.reserve(snapshot.bytes.capacity())?;
        self.replace_reserved(snapshot, reservation)
    }
    pub(crate) fn replace_reserved(
        &self,
        snapshot: EncryptedSnapshot,
        reservation: CacheReservation,
    ) -> Result<(), StorageError> {
        if !reservation.covers(&self.budget, snapshot.bytes.capacity()) {
            drop(snapshot);
            drop(reservation);
            return Err(StorageError::ResourceLimit);
        }
        let cached = Arc::new(CachedSnapshot {
            snapshot,
            _reservation: reservation,
        });
        let old = self
            .snapshot
            .lock()
            .map_err(|_| StorageError::Unavailable)?
            .replace(cached);
        drop(old);
        Ok(())
    }
}

impl StorageProvider for ReadOnlySource {
    fn capabilities(&self) -> StorageCapabilities {
        StorageCapabilities {
            read_only: true,
            atomic_publish: false,
            create_no_replace: false,
            conditional_replace: ConditionalReplace::Unsupported,
            file_and_directory_sync: false,
            power_loss_durability_verified: false,
        }
    }
    fn read_snapshot(&self, locator: &str) -> Result<EncryptedSnapshot, StorageError> {
        // The general owned StorageProvider port retains its copy semantics.
        // Production Core source unlock uses borrow_snapshot instead; this
        // private adapter is never handed to an external caller.
        let view = self.borrow_snapshot(locator)?;
        let snapshot = &view.snapshot;
        Ok(EncryptedSnapshot {
            bytes: snapshot.bytes.clone(),
            version: snapshot.version,
        })
    }
    fn commit(
        &self,
        _: &str,
        _: &[u8],
        _: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        Err(StorageError::ReadOnly)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn source_declares_and_enforces_read_only_storage() {
        let source = ReadOnlySource::new(42);
        assert!(source.capabilities().read_only);
        assert_eq!(
            source.capabilities().conditional_replace,
            ConditionalReplace::Unsupported
        );
        assert_eq!(
            source.commit("42", b"fixture", None),
            Err(StorageError::ReadOnly)
        );
        assert_eq!(
            source.read_snapshot("43").err(),
            Some(StorageError::InvalidLocator)
        );
        assert_eq!(
            source.read_snapshot("42").err(),
            Some(StorageError::NotFound)
        );
        source
            .replace(EncryptedSnapshot {
                bytes: b"fixture".to_vec(),
                version: StorageVersion(1),
            })
            .unwrap();
        assert_eq!(
            source.read_snapshot("42").unwrap().version,
            StorageVersion(1)
        );
    }
    #[test]
    fn shared_cache_capacity_counts_replacement_and_late_provider_ownership() {
        let budget = Arc::new(CacheBudget::new(6));
        let make = |id: u64| {
            Arc::new(ReadOnlySource {
                locator: id.to_string(),
                snapshot: Mutex::new(None),
                budget: budget.clone(),
            })
        };
        let first = make(1);
        let second = make(2);
        let bytes = |value: &[u8]| EncryptedSnapshot {
            bytes: value.to_vec(),
            version: StorageVersion(1),
        };
        first.replace(bytes(b"one")).unwrap();
        second.replace(bytes(b"two")).unwrap();
        // A replacement cannot spend the old buffer's bytes before that old
        // buffer has actually gone away. Failure leaves the old cache intact.
        assert_eq!(
            first.replace(bytes(b"new")),
            Err(StorageError::ResourceLimit)
        );
        assert_eq!(first.read_snapshot("1").unwrap().bytes, b"one");
        let late_worker = second.clone();
        drop(second);
        assert_eq!(first.reserve(1).err(), Some(StorageError::ResourceLimit));
        drop(late_worker);
        first.replace(bytes(b"new")).unwrap();
        first.clear().unwrap();
        // Buffer capacity, not only logical length, is charged.
        let mut overallocated = Vec::with_capacity(7);
        overallocated.push(0);
        assert_eq!(
            first.replace(EncryptedSnapshot {
                bytes: overallocated,
                version: StorageVersion(2)
            }),
            Err(StorageError::ResourceLimit)
        );
        assert!(first.reserve(6).is_ok());
        let defaults = [ReadOnlySource::new(3), ReadOnlySource::new(4)];
        assert!(Arc::ptr_eq(&defaults[0].budget, &defaults[1].budget));
    }
    #[test]
    fn core_cache_budget_refusal_retains_original_and_recovers_after_other_host_revoke() {
        use crate::CoreHost;
        use vault_domain::CoreError;
        let budget = Arc::new(CacheBudget::new(6));
        let make = || {
            let host = CoreHost::default();
            let id = host.source_create().unwrap();
            host.state().unwrap().sources.get_mut(&id).unwrap().provider =
                Arc::new(ReadOnlySource {
                    locator: id.to_string(),
                    snapshot: Mutex::new(None),
                    budget: budget.clone(),
                });
            (host, id)
        };
        let (first, a) = make();
        let (second, b) = make();
        let ticket = first.source_read_begin(a).unwrap();
        let original_version = first.source_read_publish(ticket, b"old").unwrap();
        let ticket = second.source_read_begin(b).unwrap();
        second.source_read_publish(ticket, b"two").unwrap();
        let refused = first.source_read_begin(a).unwrap();
        assert_eq!(
            first.source_read_publish(refused, b"new"),
            Err(CoreError::ResourceLimit)
        );
        first.source_read_cancel(refused).unwrap();
        let provider = first.state().unwrap().sources[&a].provider.clone();
        let original = provider.read_snapshot(&a.to_string()).unwrap();
        assert_eq!(original.bytes, b"old");
        assert_eq!(original.version, original_version);
        // Keep an actual in-flight provider owner, as unlock_source does.
        let late_worker = second.state().unwrap().sources[&b].provider.clone();
        second.source_revoke(b).unwrap();
        let retry = first.source_read_begin(a).unwrap();
        assert_eq!(
            first.source_read_publish(retry, b"new"),
            Err(CoreError::ResourceLimit)
        );
        drop(late_worker);
        assert!(first.source_read_publish(retry, b"new").is_ok());
        assert_eq!(
            provider.read_snapshot(&a.to_string()).unwrap().bytes,
            b"new"
        );
        first.shutdown();
        // The same actual-lifetime rule applies after shutdown.
        assert_eq!(budget.reserve(6).err(), Some(StorageError::ResourceLimit));
        drop(provider);
        assert!(budget.reserve(6).is_ok());
    }
    #[test]
    fn committed_save_cache_exhaustion_retains_attempt_until_observed_recovery() {
        use crate::save::{CommitOutcome, SavePhase, SaveResolution};
        use crate::{CoreHost, UnlockCredentials, VaultCodec, VaultDocument};
        use vault_domain::{CoreError, EntrySummary};
        struct Codec;
        struct Model(Vec<u8>);
        impl VaultCodec for Codec {
            fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
                Ok(Box::new(Model(input.to_vec())))
            }
        }
        impl VaultDocument for Model {
            fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
                Ok((0, vec![]))
            }
            fn edit_title(&mut self, _: &str, title: &str) -> Result<(), CoreError> {
                self.0 = title.as_bytes().to_vec();
                Ok(())
            }
            fn encode(&self, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
                Ok(self.0.clone())
            }
        }
        let budget = Arc::new(CacheBudget::new(6));
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        host.state()
            .unwrap()
            .sources
            .get_mut(&source)
            .unwrap()
            .provider = Arc::new(ReadOnlySource {
            locator: source.to_string(),
            snapshot: Mutex::new(None),
            budget: budget.clone(),
        });
        let pending = host.source_read_begin(source).unwrap();
        let version = host.source_read_publish(pending, b"old").unwrap();
        let creds = || UnlockCredentials {
            password: Some("synthetic"),
            keyfile: None,
        };
        let token = host.unlock_source(&Codec, source, creds()).unwrap();
        let binding = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: b"old".to_vec(),
                    version,
                },
            )
            .unwrap();
        // A different provider owns the remaining pool bytes; a completed IO
        // result cannot be marked saved merely because its disk version is new.
        let other = ReadOnlySource {
            locator: "other".into(),
            snapshot: Mutex::new(None),
            budget,
        };
        other
            .replace(EncryptedSnapshot {
                bytes: b"two".to_vec(),
                version: StorageVersion(2),
            })
            .unwrap();
        host.edit_title(token, binding, "synthetic", "new").unwrap();
        let plan = host.save_prepare(token, binding, creds()).unwrap();
        host.save_begin(plan.ticket).unwrap();
        let result = host
            .save_complete(
                plan.ticket,
                CommitOutcome::Committed(EncryptedSnapshot {
                    bytes: plan.encrypted().to_vec(),
                    version: StorageVersion(3),
                }),
            )
            .unwrap();
        assert_eq!(result.phase, SavePhase::Uncertain);
        let attempt = result.attempt.unwrap();
        assert_eq!(
            host.unlock_source(&Codec, source, creds()).err(),
            Some(CoreError::NotFound)
        );
        assert_eq!(host.page(token, 0, 1).err(), Some(CoreError::InvalidHandle));
        // Invalidating the old cache really freed its bytes. A separate observed
        // recovery can now populate the candidate without reviving the old token.
        assert_eq!(
            host.save_reconcile(
                binding,
                attempt,
                &EncryptedSnapshot {
                    bytes: plan.encrypted().to_vec(),
                    version: StorageVersion(4)
                }
            )
            .unwrap(),
            SaveResolution::CandidatePresent
        );
        assert_eq!(
            host.save_status(binding).unwrap().phase,
            SavePhase::ReopenRequired
        );
        assert!(host.unlock_source(&Codec, source, creds()).is_ok());
    }
    #[test]
    fn immutable_decoder_views_share_one_buffer_and_retain_old_byte_reservation() {
        let budget = Arc::new(CacheBudget::new(6));
        let source = ReadOnlySource {
            locator: "1".into(),
            snapshot: Mutex::new(None),
            budget: budget.clone(),
        };
        let snap = |bytes: &[u8]| EncryptedSnapshot {
            bytes: bytes.to_vec(),
            version: StorageVersion(1),
        };
        source.replace(snap(b"old")).unwrap();
        let a = source.borrow_snapshot("1").unwrap();
        let b = source.borrow_snapshot("1").unwrap();
        assert!(Arc::ptr_eq(&a, &b));
        assert_eq!(a.bytes().as_ptr(), b.bytes().as_ptr());
        assert_eq!(
            source
                .borrow_snapshot("2")
                .err()
                .map(|error| error == StorageError::InvalidLocator),
            Some(true)
        );
        source.replace(snap(b"new")).unwrap();
        assert_eq!(a.bytes(), b"old");
        let current = source.borrow_snapshot("1").unwrap();
        assert!(!Arc::ptr_eq(&a, &current));
        assert_eq!(current.bytes(), b"new");
        assert_eq!(budget.reserve(1).err(), Some(StorageError::ResourceLimit));
        drop(a);
        assert_eq!(budget.reserve(1).err(), Some(StorageError::ResourceLimit));
        drop(b);
        assert!(budget.reserve(3).is_ok());
        source.clear().unwrap();
        assert_eq!(
            source
                .borrow_snapshot("1")
                .err()
                .map(|error| error == StorageError::NotFound),
            Some(true)
        );
        assert_eq!(budget.reserve(6).err(), Some(StorageError::ResourceLimit));
        assert_eq!(current.bytes(), b"new");
        drop(current);
        assert!(budget.reserve(6).is_ok());
    }
    #[test]
    fn core_decoders_share_budgeted_ciphertext_and_revoke_does_not_wait_for_them() {
        use crate::{CoreHost, UnlockCredentials, VaultCodec, VaultDocument};
        use std::sync::{Condvar, mpsc};
        use std::time::Duration;
        use vault_domain::{CoreError, EntrySummary};
        struct Empty;
        impl VaultDocument for Empty {
            fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
                Ok((0, vec![]))
            }
        }
        struct Paused {
            entered: mpsc::Sender<usize>,
            gate: Arc<(Mutex<bool>, Condvar)>,
        }
        impl VaultCodec for Paused {
            fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
                self.entered.send(input.as_ptr() as usize).unwrap();
                let (mutex, signal) = &*self.gate;
                let guard = mutex.lock().unwrap();
                let _ = signal
                    .wait_timeout_while(guard, Duration::from_secs(5), |ready| !*ready)
                    .unwrap();
                Ok(Box::new(Empty))
            }
        }
        let budget = Arc::new(CacheBudget::new(6));
        let host = Arc::new(CoreHost::default());
        let source = host.source_create().unwrap();
        let provider = Arc::new(ReadOnlySource {
            locator: source.to_string(),
            snapshot: Mutex::new(None),
            budget: budget.clone(),
        });
        host.state()
            .unwrap()
            .sources
            .get_mut(&source)
            .unwrap()
            .provider = provider.clone();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, b"old").unwrap();
        let address = provider
            .borrow_snapshot(&source.to_string())
            .unwrap()
            .bytes()
            .as_ptr() as usize;
        let gate = Arc::new((Mutex::new(false), Condvar::new()));
        let (entered, receiving) = mpsc::channel();
        let mut workers = vec![];
        for _ in 0..4 {
            let host = host.clone();
            let codec = Paused {
                entered: entered.clone(),
                gate: gate.clone(),
            };
            workers.push(std::thread::spawn(move || {
                host.unlock_source(
                    &codec,
                    source,
                    UnlockCredentials {
                        password: Some("synthetic"),
                        keyfile: None,
                    },
                )
            }));
        }
        let addresses: Vec<_> = (0..4)
            .filter_map(|_| receiving.recv_timeout(Duration::from_secs(2)).ok())
            .collect();
        // An old decode should retain its view, not the provider's future cache.
        drop(provider);
        let revoking = host.clone();
        let (done, waiting) = mpsc::channel();
        let cleanup = std::thread::spawn(move || {
            let refreshed = revoking
                .source_read_begin(source)
                .and_then(|ticket| revoking.source_read_publish(ticket, b"new"));
            let revoked = revoking.source_revoke(source);
            let _ = done.send((refreshed.is_ok(), revoked));
        });
        let cleared_before_decode_exit = waiting.recv_timeout(Duration::from_secs(2));
        let new_cache_released = budget.reserve(3).is_ok();
        let bytes_still_owned = budget.reserve(4).err();
        // Always release before assertions, including a source-mutex regression.
        *gate.0.lock().unwrap() = true;
        gate.1.notify_all();
        cleanup.join().unwrap();
        for worker in workers {
            assert_eq!(worker.join().unwrap().err(), Some(CoreError::StaleEpoch));
        }
        assert_eq!(addresses.len(), 4);
        assert!(addresses.iter().all(|pointer| *pointer == address));
        assert_eq!(cleared_before_decode_exit.unwrap(), (true, Ok(())));
        assert!(new_cache_released);
        assert_eq!(bytes_still_owned, Some(StorageError::ResourceLimit));
        assert!(budget.reserve(6).is_ok());
    }
}
