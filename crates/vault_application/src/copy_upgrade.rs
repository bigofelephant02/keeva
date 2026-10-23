//! Explicit upgrade candidate preparation, without source-write authority.
//! Native does not expose this module until create-only destination qualification.
use crate::{
    CoreHost, SessionToken, byte_budget::ByteReservation, save, storage::MAX_SNAPSHOT_BYTES,
};
use vault_domain::CoreError;

/// Owns ciphertext and quota, never a decrypted model or retained credentials.
/// No Clone/Debug/serialization and no public constructor.
pub struct UpgradeCopyPlan {
    token: SessionToken,
    host_stream: u64,
    generation: u64,
    revision: u64,
    source_epoch: Option<(u64, u64)>,
    encrypted: Vec<u8>,
    // Drop actual bytes before returning their quota, even after host shutdown.
    _reservation: ByteReservation,
    publication: std::sync::Mutex<CopyPublicationState>,
}
struct EncoderPermit<'a>(&'a CoreHost);
impl Drop for EncoderPermit<'_> {
    fn drop(&mut self) {
        let mut state = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        state.encoders_in_flight -= 1;
    }
}
impl CoreHost {
    pub fn prepare_upgrade_copy(&self, token: SessionToken) -> Result<UpgradeCopyPlan, CoreError> {
        let document = self.document(token)?;
        let (generation, revision, source_epoch, reservation, host_stream) = {
            let mut state = self.state()?;
            Self::check_document(&state, token, &document)?;
            if state.encoders_in_flight >= 4 {
                return Err(CoreError::ResourceLimit);
            }
            let revision = state.sessions[&token.handle].revision;
            let source_epoch = save::source_epoch(&state, token)?;
            let reservation = self
                .plan_budget
                .reserve(MAX_SNAPSHOT_BYTES + std::mem::size_of::<UpgradeCopyPlan>())
                .map_err(|_| CoreError::ResourceLimit)?;
            state.encoders_in_flight += 1;
            (
                state.generation,
                revision,
                source_epoch,
                reservation,
                state.journal.stream,
            )
        };
        let _permit = EncoderPermit(self);
        let encrypted = document
            .lock()
            .map_err(|_| CoreError::Internal)?
            .encode_upgrade_copy()?;
        let mut plan = UpgradeCopyPlan {
            token,
            host_stream,
            generation,
            revision,
            source_epoch,
            encrypted,
            _reservation: reservation,
            publication: std::sync::Mutex::new(CopyPublicationState {
                target: None,
                phase: UpgradeCopyPhase::Prepared,
            }),
        };
        if plan.encrypted.is_empty()
            || plan.encrypted.len() > MAX_SNAPSHOT_BYTES
            || plan.encrypted.capacity() > MAX_SNAPSHOT_BYTES
        {
            return Err(CoreError::ResourceLimit);
        }
        plan._reservation
            .shrink_to(plan.encrypted.capacity() + std::mem::size_of::<UpgradeCopyPlan>())
            .map_err(|_| CoreError::Internal)?;
        // Encoding/reopen never hold the lifecycle mutex. Reject late publication.
        let state = self.state()?;
        Self::check_document(&state, token, &document)?;
        if state.generation != generation
            || state.sessions[&token.handle].revision != revision
            || save::source_epoch(&state, token)? != source_epoch
        {
            return Err(CoreError::StaleEpoch);
        }
        Ok(plan)
    }

    /// Revalidate before borrowing encrypted bytes. A future destination adapter
    /// must additionally check lifecycle inside its atomic publication fence;
    /// this borrow alone is not permission to write or a guarantee across IO.
    pub fn upgrade_copy_candidate<'a>(
        &self,
        plan: &'a UpgradeCopyPlan,
    ) -> Result<&'a [u8], CoreError> {
        let state = self.state()?;
        if state.journal.stream != plan.host_stream {
            return Err(CoreError::InvalidHandle);
        }
        let session = state
            .sessions
            .get(&plan.token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != plan.token.epoch || state.generation != plan.generation {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        if session.revision != plan.revision
            || save::source_epoch(&state, plan.token)? != plan.source_epoch
        {
            return Err(CoreError::Conflict);
        }
        if !plan._reservation.covers(
            &self.plan_budget,
            plan.encrypted.capacity() + std::mem::size_of::<UpgradeCopyPlan>(),
        ) {
            return Err(CoreError::InvalidHandle);
        }
        Ok(&plan.encrypted)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{VaultCodec, VaultDocument, byte_budget::ByteBudget};
    use std::sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    };
    use std::time::Duration;
    struct Codec {
        entered: Option<mpsc::Sender<()>>,
        resume: Arc<(Mutex<bool>, Condvar)>,
        dropped: Arc<AtomicUsize>,
        oversized: bool,
    }
    struct Document {
        entered: Option<mpsc::Sender<()>>,
        resume: Arc<(Mutex<bool>, Condvar)>,
        dropped: Arc<AtomicUsize>,
        oversized: bool,
    }
    impl Drop for Document {
        fn drop(&mut self) {
            self.dropped.fetch_add(1, Ordering::SeqCst);
        }
    }
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document {
                entered: self.entered.clone(),
                resume: self.resume.clone(),
                dropped: self.dropped.clone(),
                oversized: self.oversized,
            }))
        }
    }
    impl VaultDocument for Document {
        fn page(
            &self,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn encode_upgrade_copy(&self) -> Result<Vec<u8>, CoreError> {
            if let Some(entered) = &self.entered {
                entered.send(()).unwrap();
                let mut ready = self.resume.0.lock().unwrap();
                while !*ready {
                    ready = self.resume.1.wait(ready).unwrap();
                }
            }
            let mut output = Vec::with_capacity(if self.oversized {
                MAX_SNAPSHOT_BYTES + 1
            } else {
                32
            });
            output.extend_from_slice(b"synthetic encrypted copy");
            Ok(output)
        }
    }
    fn codec() -> Codec {
        Codec {
            entered: None,
            resume: Arc::new((Mutex::new(true), Condvar::new())),
            dropped: Arc::new(AtomicUsize::new(0)),
            oversized: false,
        }
    }
    #[test]
    fn copy_plan_never_pins_decrypted_model_and_cannot_cross_hosts_or_lock() {
        let host = CoreHost::default();
        let codec = codec();
        let token = host
            .unlock(&codec, b"synthetic ciphertext", "synthetic password")
            .unwrap();
        let plan = host.prepare_upgrade_copy(token).unwrap();
        assert!(host.upgrade_copy_candidate(&plan).is_ok());
        assert!(CoreHost::default().upgrade_copy_candidate(&plan).is_err());
        host.lock_all().unwrap();
        assert_eq!(codec.dropped.load(Ordering::SeqCst), 1);
        assert!(host.upgrade_copy_candidate(&plan).is_err());
    }
    #[test]
    fn copy_reserves_before_encoder_and_retains_exact_output_quota_until_drop() {
        let bytes = MAX_SNAPSHOT_BYTES + std::mem::size_of::<UpgradeCopyPlan>();
        let pool = Arc::new(ByteBudget::new(bytes));
        let host = CoreHost {
            plan_budget: pool.clone(),
            ..CoreHost::default()
        };
        let token = host
            .unlock(&codec(), b"synthetic ciphertext", "synthetic password")
            .unwrap();
        let blocker = pool.reserve(1).unwrap();
        assert_eq!(
            host.prepare_upgrade_copy(token).err(),
            Some(CoreError::ResourceLimit)
        );
        drop(blocker);
        let plan = host.prepare_upgrade_copy(token).unwrap();
        let retained = plan.encrypted.capacity() + std::mem::size_of::<UpgradeCopyPlan>();
        assert!(pool.reserve(bytes - retained).is_ok());
        host.lock_all().unwrap();
        assert!(pool.reserve(bytes).is_err());
        drop(plan);
        assert!(pool.reserve(bytes).is_ok());
    }
    #[test]
    fn excessive_capacity_is_rejected_and_quota_is_returned() {
        let bytes = MAX_SNAPSHOT_BYTES + std::mem::size_of::<UpgradeCopyPlan>();
        let pool = Arc::new(ByteBudget::new(bytes));
        let host = CoreHost {
            plan_budget: pool.clone(),
            ..CoreHost::default()
        };
        let mut codec = codec();
        codec.oversized = true;
        let token = host
            .unlock(&codec, b"synthetic ciphertext", "synthetic password")
            .unwrap();
        assert_eq!(
            host.prepare_upgrade_copy(token).err(),
            Some(CoreError::ResourceLimit)
        );
        assert!(pool.reserve(bytes).is_ok());
    }
    #[test]
    fn source_refresh_rejects_previously_prepared_copy() {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        host.source_read_publish(host.source_read_begin(source).unwrap(), b"synthetic old")
            .unwrap();
        let token = host
            .unlock_source(
                &codec(),
                source,
                crate::UnlockCredentials {
                    password: Some("synthetic password"),
                    keyfile: None,
                },
            )
            .unwrap();
        let plan = host.prepare_upgrade_copy(token).unwrap();
        host.source_read_begin(source).unwrap();
        assert!(host.upgrade_copy_candidate(&plan).is_err());
    }
    #[test]
    fn in_flight_lock_source_revoke_shutdown_do_not_wait_or_publish_late_copy() {
        for control in 0..3 {
            let (entered, notified) = mpsc::channel();
            let mut codec = codec();
            codec.entered = Some(entered);
            *codec.resume.0.lock().unwrap() = false;
            let host = Arc::new(CoreHost::default());
            let source = host.source_create().unwrap();
            host.source_read_publish(host.source_read_begin(source).unwrap(), b"synthetic source")
                .unwrap();
            let token = host
                .unlock_source(
                    &codec,
                    source,
                    crate::UnlockCredentials {
                        password: Some("synthetic password"),
                        keyfile: None,
                    },
                )
                .unwrap();
            let working = host.clone();
            let worker = std::thread::spawn(move || working.prepare_upgrade_copy(token).err());
            notified.recv_timeout(Duration::from_secs(5)).unwrap();
            let lifecycle = host.clone();
            let (finished, done) = mpsc::channel();
            let controller = std::thread::spawn(move || {
                match control {
                    0 => lifecycle.lock_all().unwrap(),
                    1 => lifecycle.source_revoke(source).unwrap(),
                    _ => lifecycle.shutdown(),
                }
                finished.send(()).unwrap();
            });
            let immediate = done.recv_timeout(Duration::from_secs(5)).is_ok();
            *codec.resume.0.lock().unwrap() = true;
            codec.resume.1.notify_all();
            assert!(immediate);
            controller.join().unwrap();
            assert!(worker.join().unwrap().is_some());
            assert_eq!(codec.dropped.load(Ordering::SeqCst), 1);
        }
    }
    #[test]
    fn dropped_or_unknown_copy_requires_same_target_reconciliation() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_upgrade_copy(token).unwrap();
        let target = crate::allocate_handle().unwrap();
        drop(host.begin_upgrade_copy(&plan, target).unwrap());
        assert_eq!(
            host.upgrade_copy_phase(&plan).unwrap(),
            UpgradeCopyPhase::NeedsReconciliation
        );
        assert!(host.begin_upgrade_copy(&plan, target).is_err());
        assert!(
            host.begin_upgrade_copy_reconciliation(&plan, target + 1)
                .is_err()
        );
        let reconcile = host
            .begin_upgrade_copy_reconciliation(&plan, target)
            .unwrap();
        assert_eq!(
            reconcile.complete(None).unwrap(),
            UpgradeCopyPhase::Prepared
        );
        let create = host.begin_upgrade_copy(&plan, target).unwrap();
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: b"synthetic foreign".to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        assert_eq!(
            create.complete(Some(snapshot)).err(),
            Some(CoreError::Conflict)
        );
        assert_eq!(
            host.upgrade_copy_phase(&plan).unwrap(),
            UpgradeCopyPhase::NeedsReconciliation
        );
    }
    #[test]
    fn lock_after_namespace_publication_cannot_publish_created_status() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_upgrade_copy(token).unwrap();
        let create = host
            .begin_upgrade_copy(&plan, crate::allocate_handle().unwrap())
            .unwrap();
        create.with_fence(|| ()).unwrap();
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: create.encrypted().to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        host.lock_all().unwrap();
        assert!(create.complete(Some(snapshot)).is_err());
        assert_eq!(
            host.upgrade_copy_phase(&plan).unwrap(),
            UpgradeCopyPhase::NeedsReconciliation
        );
        assert!(CoreHost::default().upgrade_copy_phase(&plan).is_err());
    }
    #[test]
    fn verification_snapshot_is_prepaid_before_io_and_released_after_consumption() {
        let maximum = 2 * MAX_SNAPSHOT_BYTES + 1024;
        let pool = Arc::new(ByteBudget::new(maximum));
        let host = CoreHost {
            plan_budget: pool.clone(),
            ..CoreHost::default()
        };
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_upgrade_copy(token).unwrap();
        let held = plan.encrypted.capacity() + std::mem::size_of::<UpgradeCopyPlan>();
        let blocker = pool.reserve(maximum - held).unwrap();
        let target = crate::allocate_handle().unwrap();
        assert_eq!(
            host.begin_upgrade_copy(&plan, target).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(
            host.upgrade_copy_phase(&plan).unwrap(),
            UpgradeCopyPhase::Prepared
        );
        drop(blocker);
        let create = host.begin_upgrade_copy(&plan, target).unwrap();
        assert!(pool.reserve(maximum - held).is_err());
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: create.encrypted().to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        assert_eq!(
            create.complete(Some(snapshot)).unwrap(),
            UpgradeCopyPhase::Created
        );
        assert!(pool.reserve(maximum - held).is_ok());
    }
}

/// Only encrypted-copy progress; never a source save or dirty-model transition.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum UpgradeCopyPhase {
    Prepared,
    Creating,
    Reconciling,
    NeedsReconciliation,
    Created,
}
struct CopyPublicationState {
    target: Option<u64>,
    phase: UpgradeCopyPhase,
}
/// Synchronous borrow of a specific plan and destination. Extra quota pays for
/// the actual verification snapshot before IO; no plaintext or file capability.
pub struct UpgradeCopyPublication<'a> {
    host: &'a CoreHost,
    plan: &'a UpgradeCopyPlan,
    target: u64,
    reconciliation: bool,
    finished: bool,
    _verification: ByteReservation,
}
impl Drop for UpgradeCopyPublication<'_> {
    fn drop(&mut self) {
        if !self.finished {
            let mut state = self
                .plan
                .publication
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            state.phase = UpgradeCopyPhase::NeedsReconciliation;
        }
    }
}
impl CoreHost {
    fn copy_begin<'a>(
        &'a self,
        plan: &'a UpgradeCopyPlan,
        target: u64,
        reconciliation: bool,
    ) -> Result<UpgradeCopyPublication<'a>, CoreError> {
        if target == 0 {
            return Err(CoreError::InvalidArgument);
        }
        // The scope is intentionally short. No staging/hash/sync under Core.
        let state = self.state()?;
        self.copy_check_locked(&state, plan)?;
        let mut publication = plan.publication.lock().map_err(|_| CoreError::Internal)?;
        let required = if reconciliation {
            UpgradeCopyPhase::NeedsReconciliation
        } else {
            UpgradeCopyPhase::Prepared
        };
        if publication.phase != required || publication.target.is_some_and(|old| old != target) {
            return Err(CoreError::Conflict);
        }
        let verification = self
            .plan_budget
            .reserve(MAX_SNAPSHOT_BYTES + std::mem::size_of::<crate::storage::EncryptedSnapshot>())
            .map_err(|_| CoreError::ResourceLimit)?;
        publication.target = Some(target);
        publication.phase = if reconciliation {
            UpgradeCopyPhase::Reconciling
        } else {
            UpgradeCopyPhase::Creating
        };
        Ok(UpgradeCopyPublication {
            host: self,
            plan,
            target,
            reconciliation,
            finished: false,
            _verification: verification,
        })
    }
    pub fn begin_upgrade_copy<'a>(
        &'a self,
        plan: &'a UpgradeCopyPlan,
        target: u64,
    ) -> Result<UpgradeCopyPublication<'a>, CoreError> {
        self.copy_begin(plan, target, false)
    }
    pub fn begin_upgrade_copy_reconciliation<'a>(
        &'a self,
        plan: &'a UpgradeCopyPlan,
        target: u64,
    ) -> Result<UpgradeCopyPublication<'a>, CoreError> {
        self.copy_begin(plan, target, true)
    }
    pub fn upgrade_copy_phase(
        &self,
        plan: &UpgradeCopyPlan,
    ) -> Result<UpgradeCopyPhase, CoreError> {
        // Progress remains observable after lock; ciphertext access does not.
        let owner = self.state.lock().map_err(|_| CoreError::Internal)?;
        if owner.journal.stream != plan.host_stream {
            return Err(CoreError::InvalidHandle);
        }
        drop(owner);
        if !plan._reservation.covers(
            &self.plan_budget,
            plan.encrypted.capacity() + std::mem::size_of::<UpgradeCopyPlan>(),
        ) {
            return Err(CoreError::InvalidHandle);
        }
        Ok(plan
            .publication
            .lock()
            .map_err(|_| CoreError::Internal)?
            .phase)
    }
    fn copy_check_locked(
        &self,
        state: &crate::HostState,
        plan: &UpgradeCopyPlan,
    ) -> Result<(), CoreError> {
        if state.journal.stream != plan.host_stream {
            return Err(CoreError::InvalidHandle);
        }
        let session = state
            .sessions
            .get(&plan.token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != plan.token.epoch || state.generation != plan.generation {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        if session.revision != plan.revision
            || save::source_epoch(state, plan.token)? != plan.source_epoch
        {
            return Err(CoreError::Conflict);
        }
        if !plan._reservation.covers(
            &self.plan_budget,
            plan.encrypted.capacity() + std::mem::size_of::<UpgradeCopyPlan>(),
        ) {
            return Err(CoreError::InvalidHandle);
        }
        Ok(())
    }
}
impl UpgradeCopyPublication<'_> {
    /// Check lifecycle around exactly one short namespace action. The caller's
    /// platform grant fence must be entered inside this closure, in that order.
    pub fn with_fence<T>(&self, action: impl FnOnce() -> T) -> Result<T, CoreError> {
        let state = self.host.state()?;
        self.host.copy_check_locked(&state, self.plan)?;
        let publication = self
            .plan
            .publication
            .lock()
            .map_err(|_| CoreError::Internal)?;
        let required = if self.reconciliation {
            UpgradeCopyPhase::Reconciling
        } else {
            UpgradeCopyPhase::Creating
        };
        if publication.target != Some(self.target) || publication.phase != required {
            return Err(CoreError::Conflict);
        }
        Ok(action())
    }
    pub fn encrypted(&self) -> &[u8] {
        &self.plan.encrypted
    }
    /// Caller must have finished all IO/accessor authorization checks. Unknown
    /// outcomes leave NeedsReconciliation on Drop, never report a created copy.
    pub fn complete(
        mut self,
        observed: Option<crate::storage::EncryptedSnapshot>,
    ) -> Result<UpgradeCopyPhase, CoreError> {
        if let Some(snapshot) = &observed {
            if snapshot.bytes.capacity() > MAX_SNAPSHOT_BYTES
                || snapshot.version.0 == 0
                || snapshot.bytes != self.plan.encrypted
            {
                return Err(CoreError::Conflict);
            }
        } else if !self.reconciliation {
            return Err(CoreError::NotFound);
        }
        // Byte comparison above is deliberately outside the lifecycle lock.
        let next = if observed.is_some() {
            UpgradeCopyPhase::Created
        } else {
            UpgradeCopyPhase::Prepared
        };
        drop(observed);
        self.with_fence(|| ())?;
        // Recheck under the same Core lock as state publication: a lock between
        // the preceding observation and here cannot publish success.
        let state = self.host.state()?;
        self.host.copy_check_locked(&state, self.plan)?;
        let mut publication = self
            .plan
            .publication
            .lock()
            .map_err(|_| CoreError::Internal)?;
        let expected = if self.reconciliation {
            UpgradeCopyPhase::Reconciling
        } else {
            UpgradeCopyPhase::Creating
        };
        if publication.phase != expected || publication.target != Some(self.target) {
            return Err(CoreError::Conflict);
        }
        publication.phase = next;
        self.finished = true;
        Ok(next)
    }
}

impl UpgradeCopyPlan {
    /// The complete native accessor may reject authorization after the inner
    /// create returned. Preserve uncertainty without requiring a live session.
    /// Caller must own the exact destination and invoke only after accessor exit.
    pub fn require_copy_reconciliation(&self, target: u64) -> Result<(), CoreError> {
        let mut state = self.publication.lock().map_err(|_| CoreError::Internal)?;
        if target == 0 {
            return Err(CoreError::InvalidArgument);
        }
        if state.target.is_none() && state.phase == UpgradeCopyPhase::Prepared {
            state.target = Some(target);
        }
        if state.target != Some(target) {
            return Err(CoreError::InvalidHandle);
        }
        state.phase = UpgradeCopyPhase::NeedsReconciliation;
        Ok(())
    }
}
