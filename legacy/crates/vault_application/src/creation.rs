//! New empty vault creation. Portable codec/storage ports; no platform paths or
//! vendor models. The file becomes a normal source only after verified creation.
use crate::{
    CoreHost, UnlockCredentials,
    byte_budget::ByteReservation,
    storage::{EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageError},
};
use std::sync::atomic::{AtomicU8, Ordering};
use vault_domain::CoreError;

pub struct NewVaultTicket {
    owner: u64,
    generation: u64,
    state: AtomicU8,
}
struct Attempt<'a>(&'a NewVaultTicket);
impl Drop for Attempt<'_> {
    fn drop(&mut self) {
        let _ = self
            .0
            .state
            .compare_exchange(1, 3, Ordering::SeqCst, Ordering::SeqCst);
    }
}

pub trait NewVaultCodec: Send + Sync {
    fn create(&self, name: &str, credentials: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError>;
}
pub trait NewVaultStore: Send + Sync {
    /// Create only; the adapter must perform each namespace mutation in the
    /// publication fence and its own grant fence, in that order. Return the
    /// complete freshly read encrypted snapshot, not a synthetic success token.
    fn create(
        &self,
        encrypted: &[u8],
        publication: &NewVaultPublication<'_>,
    ) -> Result<EncryptedSnapshot, StorageError>;
    /// Reconcile only this exact candidate at its sealed create-only target.
    /// Missing permits an explicit retry; an unrelated file is a conflict.
    fn reconcile(
        &self,
        _encrypted: &[u8],
        _publication: &NewVaultPublication<'_>,
    ) -> Result<Option<EncryptedSnapshot>, StorageError> {
        Err(StorageError::Unavailable)
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CreationError {
    Core(CoreError),
    Storage(StorageError),
}
impl From<CoreError> for CreationError {
    fn from(e: CoreError) -> Self {
        Self::Core(e)
    }
}
impl From<StorageError> for CreationError {
    fn from(e: StorageError) -> Self {
        Self::Storage(e)
    }
}
impl std::fmt::Display for CreationError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for CreationError {}
struct Candidate {
    bytes: Vec<u8>,
    // Last owner: bytes must be destroyed before their quota is returned.
    _reservation: ByteReservation,
}
pub struct NewVaultPublication<'a> {
    host: &'a CoreHost,
    ticket: &'a NewVaultTicket,
}
impl NewVaultPublication<'_> {
    /// Only a short sealed namespace action may run here; no IO staging, KDF,
    /// sync, hash, registry reentry or waiting for a UI answer inside the fence.
    pub fn with_fence<T>(&self, action: impl FnOnce() -> T) -> Result<T, CoreError> {
        let state = self.host.state()?;
        if state.journal.stream != self.ticket.owner
            || state.generation != self.ticket.generation
            || self.ticket.state.load(Ordering::SeqCst) != 1
        {
            return Err(CoreError::StaleEpoch);
        }
        Ok(action())
    }
}
impl CoreHost {
    /// Capture BEFORE dispatching async work. A queued creation cannot acquire
    /// a newer generation after the user has already locked or canceled it.
    pub fn new_vault_ticket(&self) -> Result<NewVaultTicket, CoreError> {
        let state = self.state()?;
        Ok(NewVaultTicket {
            owner: state.journal.stream,
            generation: state.generation,
            state: AtomicU8::new(0),
        })
    }
    pub fn check_new_vault_ticket(&self, ticket: &NewVaultTicket) -> Result<(), CoreError> {
        let state = self.state()?;
        if state.journal.stream != ticket.owner
            || state.generation != ticket.generation
            || ticket.state.load(Ordering::SeqCst) > 1
        {
            return Err(CoreError::StaleEpoch);
        }
        Ok(())
    }
    pub fn cancel_new_vault(&self, ticket: &NewVaultTicket) -> Result<(), CoreError> {
        let state = self.state.lock().map_err(|_| CoreError::Internal)?;
        if state.journal.stream != ticket.owner {
            return Err(CoreError::InvalidHandle);
        }
        ticket.state.store(2, Ordering::SeqCst);
        Ok(())
    }
    pub fn create_vault(
        &self,
        ticket: &NewVaultTicket,
        codec: &dyn NewVaultCodec,
        name: &str,
        credentials: UnlockCredentials<'_>,
        store: &dyn NewVaultStore,
    ) -> Result<(), CreationError> {
        if vault_domain::input_policy::vault_name(name) != vault_domain::input_policy::Check::Valid
        {
            return Err(CoreError::InvalidArgument.into());
        }
        {
            let state = self.state()?;
            if state.journal.stream != ticket.owner || state.generation != ticket.generation {
                return Err(CoreError::StaleEpoch.into());
            }
            ticket
                .state
                .compare_exchange(0, 1, Ordering::SeqCst, Ordering::SeqCst)
                .map_err(|_| CreationError::Core(CoreError::StaleEpoch))?;
        }
        let _attempt = Attempt(ticket);
        let _permit = self.begin_unlock()?;
        let publication = NewVaultPublication { host: self, ticket };
        // Pay maximum actual candidate and verification snapshot BEFORE either
        // encoder or store can allocate. Adapters bound their own intermediates.
        let reservation = self
            .plan_budget
            .reserve(
                2 * MAX_SNAPSHOT_BYTES
                    + std::mem::size_of::<Candidate>()
                    + std::mem::size_of::<EncryptedSnapshot>(),
            )
            .map_err(CreationError::Storage)?;
        let mut candidate = Candidate {
            bytes: codec.create(name, credentials)?,
            _reservation: reservation,
        };
        if candidate.bytes.is_empty() || candidate.bytes.capacity() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit.into());
        }
        candidate
            ._reservation
            .shrink_to(
                candidate.bytes.capacity()
                    + MAX_SNAPSHOT_BYTES
                    + std::mem::size_of::<Candidate>()
                    + std::mem::size_of::<EncryptedSnapshot>(),
            )
            .map_err(CreationError::Storage)?;
        publication.with_fence(|| ())?;
        let snapshot = store.create(&candidate.bytes, &publication)?;
        if snapshot.version.0 == 0
            || snapshot.bytes.capacity() > MAX_SNAPSHOT_BYTES
            || snapshot.bytes != candidate.bytes
        {
            return Err(StorageError::CommitUncertain.into());
        }
        // Compare complete bytes outside lifecycle locks, then destroy the
        // verification owner before its prepaid reservation can leave scope.
        drop(snapshot);
        publication
            .with_fence(|| ())
            .map_err(|_| CreationError::Storage(StorageError::CommitUncertain))?;
        Ok(())
    }
}

/// A single production-encoded candidate retained across uncertain receipts.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NewVaultPhase {
    ReadyToCreate,
    NeedsReconciliation,
    Created,
}
pub struct PreparedNewVault {
    ticket: std::sync::Arc<NewVaultTicket>,
    candidate: Candidate,
    phase: NewVaultPhase,
}
impl PreparedNewVault {
    pub fn phase(&self) -> NewVaultPhase {
        self.phase
    }
    pub fn check(&self, host: &CoreHost) -> Result<(), CoreError> {
        NewVaultPublication {
            host,
            ticket: &self.ticket,
        }
        .with_fence(|| ())
    }
    pub fn execute(
        &mut self,
        host: &CoreHost,
        store: &dyn NewVaultStore,
        reconcile: bool,
    ) -> Result<NewVaultPhase, CreationError> {
        let publication = NewVaultPublication {
            host,
            ticket: &self.ticket,
        };
        publication.with_fence(|| ())?;
        let snapshot = if reconcile {
            let already_created = self.phase == NewVaultPhase::Created;
            if !already_created {
                self.phase = NewVaultPhase::NeedsReconciliation;
            }
            match store.reconcile(&self.candidate.bytes, &publication)? {
                Some(snapshot) => snapshot,
                None if already_created => return Err(StorageError::NotFound.into()),
                None => {
                    publication.with_fence(|| ())?;
                    self.phase = NewVaultPhase::ReadyToCreate;
                    return Ok(self.phase);
                }
            }
        } else {
            if self.phase != NewVaultPhase::ReadyToCreate {
                return Err(CoreError::Conflict.into());
            }
            self.phase = NewVaultPhase::NeedsReconciliation;
            store.create(&self.candidate.bytes, &publication)?
        };
        if snapshot.version.0 == 0
            || snapshot.bytes.capacity() > MAX_SNAPSHOT_BYTES
            || snapshot.bytes != self.candidate.bytes
        {
            return Err(StorageError::CommitUncertain.into());
        }
        drop(snapshot);
        publication
            .with_fence(|| ())
            .map_err(|_| CreationError::Storage(StorageError::CommitUncertain))?;
        self.phase = NewVaultPhase::Created;
        Ok(self.phase)
    }
}
impl CoreHost {
    pub fn prepare_new_vault(
        &self,
        ticket: std::sync::Arc<NewVaultTicket>,
        codec: &dyn NewVaultCodec,
        name: &str,
        credentials: UnlockCredentials<'_>,
    ) -> Result<PreparedNewVault, CreationError> {
        if vault_domain::input_policy::vault_name(name) != vault_domain::input_policy::Check::Valid
        {
            return Err(CoreError::InvalidArgument.into());
        }
        {
            let state = self.state()?;
            if state.journal.stream != ticket.owner || state.generation != ticket.generation {
                return Err(CoreError::StaleEpoch.into());
            }
            ticket
                .state
                .compare_exchange(0, 1, Ordering::SeqCst, Ordering::SeqCst)
                .map_err(|_| CoreError::StaleEpoch)?;
        }
        let result = (|| {
            let _permit = self.begin_unlock()?;
            let reservation = self.plan_budget.reserve(
                2 * MAX_SNAPSHOT_BYTES
                    + std::mem::size_of::<Candidate>()
                    + std::mem::size_of::<EncryptedSnapshot>(),
            )?;
            let mut candidate = Candidate {
                bytes: codec.create(name, credentials)?,
                _reservation: reservation,
            };
            if candidate.bytes.is_empty() || candidate.bytes.capacity() > MAX_SNAPSHOT_BYTES {
                return Err(CoreError::ResourceLimit.into());
            }
            candidate._reservation.shrink_to(
                candidate.bytes.capacity()
                    + MAX_SNAPSHOT_BYTES
                    + std::mem::size_of::<Candidate>()
                    + std::mem::size_of::<EncryptedSnapshot>(),
            )?;
            NewVaultPublication {
                host: self,
                ticket: &ticket,
            }
            .with_fence(|| ())?;
            Ok(PreparedNewVault {
                ticket: ticket.clone(),
                candidate,
                phase: NewVaultPhase::ReadyToCreate,
            })
        })();
        if result.is_err() {
            let _ = ticket
                .state
                .compare_exchange(1, 3, Ordering::SeqCst, Ordering::SeqCst);
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    };
    use std::time::Duration;
    struct Codec(Arc<AtomicUsize>);
    impl NewVaultCodec for Codec {
        fn create(&self, _: &str, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
            self.0.fetch_add(1, Ordering::SeqCst);
            Ok(b"synthetic encrypted new vault".to_vec())
        }
    }
    struct Store;
    impl NewVaultStore for Store {
        fn create(
            &self,
            bytes: &[u8],
            publication: &NewVaultPublication<'_>,
        ) -> Result<EncryptedSnapshot, StorageError> {
            publication
                .with_fence(|| ())
                .map_err(|_| StorageError::Unavailable)?;
            Ok(EncryptedSnapshot {
                bytes: bytes.to_vec(),
                version: crate::storage::StorageVersion(1),
            })
        }
    }
    fn credentials() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("synthetic only"),
            keyfile: None,
        }
    }
    #[test]
    fn ticket_is_one_use_and_cannot_cross_hosts_or_survive_queued_lock_or_cancel() {
        let count = Arc::new(AtomicUsize::new(0));
        let codec = Codec(count.clone());
        let host = CoreHost::default();
        let other = CoreHost::default();
        let ticket = host.new_vault_ticket().unwrap();
        assert!(
            other
                .create_vault(&ticket, &codec, "synthetic", credentials(), &Store)
                .is_err()
        );
        host.cancel_new_vault(&ticket).unwrap();
        assert!(
            host.create_vault(&ticket, &codec, "synthetic", credentials(), &Store)
                .is_err()
        );
        let ticket = host.new_vault_ticket().unwrap();
        host.lock_all().unwrap();
        assert!(
            host.create_vault(&ticket, &codec, "synthetic", credentials(), &Store)
                .is_err()
        );
        assert_eq!(count.load(Ordering::SeqCst), 0);
        let ticket = host.new_vault_ticket().unwrap();
        host.create_vault(&ticket, &codec, "synthetic", credentials(), &Store)
            .unwrap();
        assert!(
            host.create_vault(&ticket, &codec, "synthetic", credentials(), &Store)
                .is_err()
        );
        assert_eq!(count.load(Ordering::SeqCst), 1);
    }
    #[test]
    fn snapshot_mismatch_or_revoked_completion_never_report_success() {
        struct Wrong;
        impl NewVaultStore for Wrong {
            fn create(
                &self,
                _: &[u8],
                _: &NewVaultPublication<'_>,
            ) -> Result<EncryptedSnapshot, StorageError> {
                Ok(EncryptedSnapshot {
                    bytes: b"synthetic foreign".to_vec(),
                    version: crate::storage::StorageVersion(1),
                })
            }
        }
        struct LockAfter(Arc<CoreHost>);
        impl NewVaultStore for LockAfter {
            fn create(
                &self,
                bytes: &[u8],
                p: &NewVaultPublication<'_>,
            ) -> Result<EncryptedSnapshot, StorageError> {
                p.with_fence(|| ()).unwrap();
                self.0.lock_all().unwrap();
                Ok(EncryptedSnapshot {
                    bytes: bytes.to_vec(),
                    version: crate::storage::StorageVersion(1),
                })
            }
        }
        let host = Arc::new(CoreHost::default());
        let codec = Codec(Arc::new(AtomicUsize::new(0)));
        assert_eq!(
            host.create_vault(
                &host.new_vault_ticket().unwrap(),
                &codec,
                "synthetic",
                credentials(),
                &Wrong
            ),
            Err(CreationError::Storage(StorageError::CommitUncertain))
        );
        assert_eq!(
            host.create_vault(
                &host.new_vault_ticket().unwrap(),
                &codec,
                "synthetic",
                credentials(),
                &LockAfter(host.clone())
            ),
            Err(CreationError::Storage(StorageError::CommitUncertain))
        );
    }
    #[test]
    fn quota_is_paid_before_codec_and_returned_on_all_failed_and_completed_attempts() {
        use crate::byte_budget::ByteBudget;
        let maximum = 2 * MAX_SNAPSHOT_BYTES + 1024;
        let pool = Arc::new(ByteBudget::new(maximum));
        let host = CoreHost {
            plan_budget: pool.clone(),
            ..CoreHost::default()
        };
        let calls = Arc::new(AtomicUsize::new(0));
        let codec = Codec(calls.clone());
        let block = pool.reserve(maximum).unwrap();
        assert_eq!(
            host.create_vault(
                &host.new_vault_ticket().unwrap(),
                &codec,
                "synthetic",
                credentials(),
                &Store
            ),
            Err(CreationError::Storage(StorageError::ResourceLimit))
        );
        assert_eq!(calls.load(Ordering::SeqCst), 0);
        drop(block);
        host.create_vault(
            &host.new_vault_ticket().unwrap(),
            &codec,
            "synthetic",
            credentials(),
            &Store,
        )
        .unwrap();
        assert!(pool.reserve(maximum).is_ok());
    }
    #[test]
    fn in_flight_bulk_io_never_blocks_cancel_lock_or_shutdown_and_cannot_publish_late() {
        struct Paused {
            entered: mpsc::Sender<()>,
            resume: Arc<(Mutex<bool>, Condvar)>,
        }
        impl NewVaultStore for Paused {
            fn create(
                &self,
                bytes: &[u8],
                p: &NewVaultPublication<'_>,
            ) -> Result<EncryptedSnapshot, StorageError> {
                self.entered.send(()).unwrap();
                let mut ready = self.resume.0.lock().unwrap();
                while !*ready {
                    ready = self.resume.1.wait(ready).unwrap();
                }
                drop(ready);
                p.with_fence(|| ()).map_err(|_| StorageError::Unavailable)?;
                Ok(EncryptedSnapshot {
                    bytes: bytes.to_vec(),
                    version: crate::storage::StorageVersion(1),
                })
            }
        }
        for action in 0..3 {
            let host = Arc::new(CoreHost::default());
            let ticket = Arc::new(host.new_vault_ticket().unwrap());
            let (entered, notified) = mpsc::channel();
            let resume = Arc::new((Mutex::new(false), Condvar::new()));
            let worker_host = host.clone();
            let worker_ticket = ticket.clone();
            let wait = resume.clone();
            let worker = std::thread::spawn(move || {
                worker_host.create_vault(
                    &worker_ticket,
                    &Codec(Arc::new(AtomicUsize::new(0))),
                    "synthetic",
                    credentials(),
                    &Paused {
                        entered,
                        resume: wait,
                    },
                )
            });
            notified.recv_timeout(Duration::from_secs(5)).unwrap();
            let controller = host.clone();
            let control_ticket = ticket.clone();
            let (done, completed) = mpsc::channel();
            let control = std::thread::spawn(move || {
                match action {
                    0 => controller.cancel_new_vault(&control_ticket).unwrap(),
                    1 => controller.lock_all().unwrap(),
                    _ => controller.shutdown(),
                };
                done.send(()).unwrap();
            });
            let immediate = completed.recv_timeout(Duration::from_secs(2)).is_ok();
            *resume.0.lock().unwrap() = true;
            resume.1.notify_all();
            assert!(immediate);
            control.join().unwrap();
            assert!(worker.join().unwrap().is_err());
        }
    }
}

#[cfg(test)]
mod prepared_tests {
    use super::*;
    use std::sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicUsize},
    };
    struct Codec(AtomicUsize);
    impl NewVaultCodec for Codec {
        fn create(&self, _: &str, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
            self.0.fetch_add(1, Ordering::SeqCst);
            Ok(b"synthetic prepared encrypted bytes".to_vec())
        }
    }
    struct Store {
        file: Mutex<Option<Vec<u8>>>,
        lose: AtomicBool,
    }
    impl NewVaultStore for Store {
        fn create(
            &self,
            bytes: &[u8],
            p: &NewVaultPublication<'_>,
        ) -> Result<EncryptedSnapshot, StorageError> {
            p.with_fence(|| {
                let mut file = self.file.lock().unwrap();
                if file.is_some() {
                    return Err(StorageError::Conflict);
                }
                *file = Some(bytes.to_vec());
                Ok(())
            })
            .map_err(|_| StorageError::Unavailable)??;
            if self.lose.swap(false, Ordering::SeqCst) {
                return Err(StorageError::CommitUncertain);
            }
            self.reconcile(bytes, p)?.ok_or(StorageError::NotFound)
        }
        fn reconcile(
            &self,
            bytes: &[u8],
            p: &NewVaultPublication<'_>,
        ) -> Result<Option<EncryptedSnapshot>, StorageError> {
            p.with_fence(|| ()).map_err(|_| StorageError::Unavailable)?;
            match self.file.lock().unwrap().as_ref() {
                None => Ok(None),
                Some(file) if file == bytes => Ok(Some(EncryptedSnapshot {
                    bytes: file.clone(),
                    version: crate::storage::StorageVersion(1),
                })),
                Some(_) => Err(StorageError::Conflict),
            }
        }
    }
    fn credentials() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("synthetic-only"),
            keyfile: None,
        }
    }
    #[test]
    fn prepared_new_vault_retains_one_candidate_for_success_and_lost_result_reconciliation() {
        let host = CoreHost::default();
        let codec = Codec(AtomicUsize::new(0));
        let ticket = Arc::new(host.new_vault_ticket().unwrap());
        let mut plan = host
            .prepare_new_vault(ticket, &codec, "Synthetic", credentials())
            .unwrap();
        let store = Store {
            file: Mutex::new(None),
            lose: AtomicBool::new(true),
        };
        assert_eq!(
            plan.execute(&host, &store, false),
            Err(CreationError::Storage(StorageError::CommitUncertain))
        );
        assert_eq!(plan.phase(), NewVaultPhase::NeedsReconciliation);
        assert!(plan.execute(&host, &store, false).is_err());
        assert_eq!(
            plan.execute(&host, &store, true),
            Ok(NewVaultPhase::Created)
        );
        assert_eq!(
            plan.execute(&host, &store, true),
            Ok(NewVaultPhase::Created)
        );
        assert_eq!(codec.0.load(Ordering::SeqCst), 1);
        *store.file.lock().unwrap() = Some(b"foreign encrypted bytes".to_vec());
        assert_eq!(
            plan.execute(&host, &store, true),
            Err(CreationError::Storage(StorageError::Conflict))
        );
        assert_eq!(plan.phase(), NewVaultPhase::Created);
        *store.file.lock().unwrap() = None;
        assert_eq!(
            plan.execute(&host, &store, true),
            Err(CreationError::Storage(StorageError::NotFound))
        );
        assert_eq!(plan.phase(), NewVaultPhase::Created);
        assert!(plan.execute(&host, &store, false).is_err());
        assert!(store.file.lock().unwrap().is_none());
    }
    #[test]
    fn prepared_new_vault_missing_requires_explicit_create_and_cancel_lock_revoke() {
        let host = CoreHost::default();
        let codec = Codec(AtomicUsize::new(0));
        let ticket = Arc::new(host.new_vault_ticket().unwrap());
        let mut plan = host
            .prepare_new_vault(ticket.clone(), &codec, "Synthetic", credentials())
            .unwrap();
        let store = Store {
            file: Mutex::new(None),
            lose: AtomicBool::new(false),
        };
        assert_eq!(
            plan.execute(&host, &store, true),
            Ok(NewVaultPhase::ReadyToCreate)
        );
        assert!(store.file.lock().unwrap().is_none());
        host.cancel_new_vault(&ticket).unwrap();
        assert!(plan.execute(&host, &store, false).is_err());
        let ticket = Arc::new(host.new_vault_ticket().unwrap());
        let mut plan = host
            .prepare_new_vault(ticket, &codec, "Synthetic", credentials())
            .unwrap();
        host.lock_all().unwrap();
        assert!(plan.execute(&host, &store, false).is_err());
        assert!(store.file.lock().unwrap().is_none());
    }
}
