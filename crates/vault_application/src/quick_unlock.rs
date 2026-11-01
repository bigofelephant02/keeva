//! Core-owned provisional OS records. No product configured flag is published.
//! Record IDs use 256 bits from a trusted entropy port, never process counters.
//! Process-owned cleanup obligations survive host shutdown and destruction.
//! A persistent crash-recovery journal is deliberately not implemented here.
use super::*;
use std::sync::{OnceLock, Weak, atomic::AtomicBool};

const MAX_RECORDS: usize = 64;
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EnrollmentRequest(u64);
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EnrollmentRecord([u8; 32]);
impl EnrollmentRecord {
    /// Rust/platform-only locator; no authentication material is encoded here.
    pub fn identifier(self) -> [u8; 32] {
        self.0
    }
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EnrollmentBinding {
    pub source: u64,
    pub token: SessionToken,
    pub revision: u64,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EnrollmentStoreOutcome {
    /// Provider proves this exact record does not exist.
    NotStored,
    /// User canceled; existence may be uncertain and Core still requests cleanup.
    Cancelled,
    /// Add-only store (or existing identical record) plus interactive protected
    /// readback matched the borrowed material. Never overwrite another record.
    Verified,
    /// Includes interrupted/lost replies; same-record retry must reconcile first.
    Uncertain,
    /// Existing mismatched record. Proves this invocation did not create it;
    /// does not erase responsibility established by an earlier uncertain call.
    Foreign,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EnrollmentCleanupOutcome {
    Removed,
    Uncertain,
    /// Foreign item left untouched; prior uncertain ownership remains unresolved.
    Foreign,
}
/// Trusted Rust adapter only, never supplied through DTOs or UI booleans.
/// Must not retain borrowed material. All operations target exactly `record`.
/// Existing record: protected readback/constant-time equality, never overwrite.
pub trait EnrollmentProvider: Send + Sync {
    fn store_and_verify(
        &self,
        record: EnrollmentRecord,
        material: &dyn QuickUnlockMaterial,
    ) -> EnrollmentStoreOutcome;
    /// Must verify retained per-request creation/ownership evidence before delete.
    /// Locator equality alone never authorizes deleting a mismatched foreign item.
    /// Removed proves all possible writes by this request resolved/absent; Foreign
    /// preserves uncertainty rather than deleting or pretending cleanup succeeded.
    fn remove(&self, record: EnrollmentRecord) -> EnrollmentCleanupOutcome;
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EnrollmentProgress {
    Prepared,
    Running,
    Verified,
    Revoked,
    CleanupRunning,
    CleanupRequired,
    Removed,
    Transferred,
}
/// Opaque process-local proof and ownership anchor. Finish ACK loss returns the
/// same record again. Core retains an anchor until explicit retirement; dropping
/// a caller's receipt never deletes a legitimately transferred OS record.
#[derive(Clone)]
pub struct VerifiedEnrollmentReceipt(Arc<Entry>);
impl VerifiedEnrollmentReceipt {
    pub fn record(&self) -> EnrollmentRecord {
        self.0.record
    }
}
struct State {
    material: Option<Box<dyn QuickUnlockMaterial>>,
    provider: Option<Arc<dyn EnrollmentProvider>>,
    may_own: bool,
    phase: EnrollmentProgress,
}
struct Entry {
    request: u64,
    record: EnrollmentRecord,
    binding: EnrollmentBinding,
    generation: u64,
    source_epoch: u64,
    document: Weak<Mutex<Box<dyn VaultDocument>>>,
    revoked: AtomicBool,
    state: Mutex<State>,
}
#[derive(Default)]
pub(super) struct Ledger(BTreeMap<u64, Arc<Entry>>);
// Process-owned anchor prevents a failed deletion or lost ownership receipt
// from becoming an unowned OS record when its host is destroyed. Reserve before
// any provider call, with a process-wide bound rather than an unbounded backlog.
static RECORDS: OnceLock<Mutex<BTreeMap<u64, Arc<Entry>>>> = OnceLock::new();
fn records() -> &'static Mutex<BTreeMap<u64, Arc<Entry>>> {
    RECORDS.get_or_init(Mutex::default)
}
impl Drop for Ledger {
    fn drop(&mut self) {
        for entry in self.0.values() {
            revoke(entry);
        }
    }
}
/// Trusted maintenance hook for exact revoked records, including destroyed hosts.
/// Never touches transferred records or returns authentication material.
pub fn retry_revoked_cleanup() -> Result<usize, CoreError> {
    let entries: Vec<_> = records()
        .lock()
        .map_err(|_| CoreError::Internal)?
        .values()
        .filter(|e| e.revoked.load(Ordering::SeqCst))
        .cloned()
        .collect();
    for entry in &entries {
        cleanup(entry);
    }
    Ok(entries.len())
}

fn valid(state: &HostState, entry: &Entry) -> bool {
    !state.closed
        && state.generation == entry.generation
        && state
            .sources
            .get(&entry.binding.source)
            .is_some_and(|s| s.epoch == entry.source_epoch && s.pending.is_none() && s.has_snapshot)
        && state
            .sessions
            .get(&entry.binding.token.handle)
            .is_some_and(|s| {
                s.epoch == entry.binding.token.epoch
                    && s.source == Some(entry.binding.source)
                    && s.revision == entry.binding.revision
                    && s.document
                        .as_ref()
                        .is_some_and(|d| Weak::ptr_eq(&Arc::downgrade(d), &entry.document))
            })
}
fn revoke(entry: &Arc<Entry>) {
    let Ok(mut pending) = entry.state.lock() else {
        return;
    };
    if matches!(
        pending.phase,
        EnrollmentProgress::Transferred | EnrollmentProgress::Removed
    ) {
        return;
    }
    if entry.revoked.swap(true, Ordering::SeqCst) {
        return;
    }
    if pending.phase == EnrollmentProgress::Running {
        // Store may still create the item. Its returning worker owns cleanup.
        return;
    }
    pending.material.take();
    pending.phase = EnrollmentProgress::Revoked;
    drop(pending);
    let entry = entry.clone();
    // No OS callback under the host mutex; bounded to one initial worker/record.
    std::thread::spawn(move || cleanup(&entry));
}
fn cleanup(entry: &Arc<Entry>) {
    let provider = {
        let Ok(mut pending) = entry.state.lock() else {
            return;
        };
        if !entry.revoked.load(Ordering::SeqCst)
            || matches!(
                pending.phase,
                EnrollmentProgress::Running
                    | EnrollmentProgress::CleanupRunning
                    | EnrollmentProgress::Removed
                    | EnrollmentProgress::Transferred
            )
        {
            return;
        }
        pending.material.take();
        let provider = if pending.may_own {
            pending.provider.clone()
        } else {
            None
        };
        let Some(provider) = provider else {
            pending.phase = EnrollmentProgress::Removed;
            drop(pending);
            if let Ok(mut records) = records().lock() {
                records.remove(&entry.request);
            }
            return;
        };
        pending.phase = EnrollmentProgress::CleanupRunning;
        provider
    };
    // Panics/failures cannot be represented as deletion. Leave a retryable debt.
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        provider.remove(entry.record)
    }));
    let removed = matches!(result, Ok(EnrollmentCleanupOutcome::Removed));
    if let Ok(mut pending) = entry.state.lock() {
        pending.phase = if removed {
            pending.provider = None;
            EnrollmentProgress::Removed
        } else {
            EnrollmentProgress::CleanupRequired
        };
    }
    if removed && let Ok(mut records) = records().lock() {
        records.remove(&entry.request);
    }
}
pub(super) fn prune(state: &mut HostState) {
    let mut ledger = std::mem::take(&mut state.enrollments);
    ledger.0.retain(|_, entry| {
        if !valid(state, entry) {
            revoke(entry);
        }
        entry
            .state
            .lock()
            .map(|s| s.phase != EnrollmentProgress::Removed)
            .unwrap_or(true)
    });
    state.enrollments = ledger;
}
pub(super) fn clear(state: &mut HostState) {
    // Preserve failed cleanup obligations, including after shutdown.
    for entry in state.enrollments.0.values() {
        revoke(entry);
    }
}
fn witness(
    state: &HostState,
    binding: EnrollmentBinding,
) -> Result<(u64, u64, SharedDocument), CoreError> {
    let source = state
        .sources
        .get(&binding.source)
        .ok_or(CoreError::InvalidHandle)?;
    if source.pending.is_some() || !source.has_snapshot {
        return Err(CoreError::StaleEpoch);
    }
    let session = state
        .sessions
        .get(&binding.token.handle)
        .ok_or(CoreError::InvalidHandle)?;
    if session.epoch != binding.token.epoch {
        return Err(CoreError::StaleEpoch);
    }
    if session.source != Some(binding.source) || session.revision != binding.revision {
        return Err(CoreError::Conflict);
    }
    Ok((
        state.generation,
        source.epoch,
        session.document.clone().ok_or(CoreError::Locked)?,
    ))
}
impl CoreHost {
    /// One-shot primary material extraction. A failed provider operation can be
    /// retried on this same record; canceled extraction requires primary auth again.
    pub fn enrollment_prepare(
        &self,
        binding: EnrollmentBinding,
        entropy: &dyn password::PasswordEntropy,
    ) -> Result<EnrollmentRequest, CoreError> {
        let (generation, source_epoch, document) = {
            let state = self.state()?;
            if let Some((&id, _)) = state
                .enrollments
                .0
                .iter()
                .find(|(_, e)| e.binding == binding && !e.revoked.load(Ordering::SeqCst))
            {
                return Ok(EnrollmentRequest(id));
            }
            if state.enrollments.0.len() >= MAX_RECORDS {
                return Err(CoreError::ResourceLimit);
            }
            if state
                .enrollments
                .0
                .values()
                .any(|e| e.binding.source == binding.source)
            {
                return Err(CoreError::Conflict);
            }
            witness(&state, binding)?
        };
        // No host mutex across OS-backed entropy. Reject broken entropy/all-zero
        // IDs and a bounded number of in-process collisions before taking secrets.
        let mut candidate = None;
        for _ in 0..4 {
            let mut bytes = [0; 32];
            entropy.fill(&mut bytes)?;
            if bytes == [0; 32] {
                continue;
            }
            let registry = records().lock().map_err(|_| CoreError::Internal)?;
            if registry.len() >= MAX_RECORDS {
                return Err(CoreError::ResourceLimit);
            }
            if !registry.values().any(|e| e.record.0 == bytes) {
                candidate = Some(EnrollmentRecord(bytes));
                break;
            }
        }
        let record = candidate.ok_or(CoreError::ResourceLimit)?;
        let mut model = document.lock().map_err(|_| CoreError::Internal)?;
        if model.authentication_origin() != AuthenticationOrigin::MasterPassword {
            return Err(CoreError::UnsupportedFormat);
        }
        let material = model
            .take_quick_unlock_material()
            .ok_or(CoreError::UnsupportedFormat)?;
        let id = allocate_handle()?;
        let entry = Arc::new(Entry {
            request: id,
            record,
            binding,
            generation,
            source_epoch,
            document: Arc::downgrade(&document),
            revoked: AtomicBool::new(false),
            state: Mutex::new(State {
                material: Some(material),
                provider: None,
                may_own: false,
                phase: EnrollmentProgress::Prepared,
            }),
        });
        let mut state = self.state()?;
        if !valid(&state, &entry) {
            return Err(CoreError::StaleEpoch);
        }
        if state.enrollments.0.len() >= MAX_RECORDS {
            return Err(CoreError::ResourceLimit);
        }
        if state
            .enrollments
            .0
            .values()
            .any(|e| e.binding.source == binding.source)
        {
            return Err(CoreError::Conflict);
        }
        {
            let mut registry = records().lock().map_err(|_| CoreError::Internal)?;
            if registry.len() >= MAX_RECORDS {
                return Err(CoreError::ResourceLimit);
            }
            if registry.values().any(|old| old.record == entry.record) {
                return Err(CoreError::Conflict);
            }
            registry.insert(id, entry.clone());
        }
        state.enrollments.0.insert(id, entry);
        Ok(EnrollmentRequest(id))
    }
    pub fn enrollment_dispatch(
        &self,
        request: EnrollmentRequest,
        provider: Arc<dyn EnrollmentProvider>,
    ) -> Result<EnrollmentStoreOutcome, CoreError> {
        let (entry, material, previously_may_own) = {
            let state = self.state()?;
            let entry = state
                .enrollments
                .0
                .get(&request.0)
                .ok_or(CoreError::InvalidHandle)?
                .clone();
            if entry.revoked.load(Ordering::SeqCst) {
                return Err(CoreError::StaleEpoch);
            }
            let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
            if let Some(old) = &pending.provider
                && !Arc::ptr_eq(old, &provider)
            {
                return Err(CoreError::Conflict);
            }
            if matches!(
                pending.phase,
                EnrollmentProgress::Verified | EnrollmentProgress::Transferred
            ) {
                return Ok(EnrollmentStoreOutcome::Verified);
            }
            if pending.phase != EnrollmentProgress::Prepared {
                return Err(CoreError::Conflict);
            }
            // Establish exact record cleanup ownership BEFORE calling the provider.
            pending.provider = Some(provider.clone());
            let previously_may_own = pending.may_own;
            pending.may_own = true; // Includes an interrupted/unknown provider reply.
            pending.phase = EnrollmentProgress::Running;
            let material = pending.material.take().ok_or(CoreError::Internal)?;
            drop(pending);
            (entry, material, previously_may_own)
        };
        let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            provider.store_and_verify(entry.record, material.as_ref())
        }))
        .unwrap_or(EnrollmentStoreOutcome::Uncertain);
        // Recheck and publish under one lifecycle fence. No provider under it.
        let live = {
            let (state, poisoned) = match self.state.lock() {
                Ok(state) => (state, false),
                Err(error) => (error.into_inner(), true),
            };
            let live = !poisoned && valid(&state, &entry) && !entry.revoked.load(Ordering::SeqCst);
            let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
            if matches!(
                outcome,
                EnrollmentStoreOutcome::Foreign | EnrollmentStoreOutcome::NotStored
            ) {
                pending.may_own = previously_may_own;
            }
            if live
                && !matches!(
                    outcome,
                    EnrollmentStoreOutcome::Cancelled | EnrollmentStoreOutcome::Foreign
                )
            {
                pending.material = Some(material);
                pending.phase = if outcome == EnrollmentStoreOutcome::Verified {
                    EnrollmentProgress::Verified
                } else {
                    EnrollmentProgress::Prepared
                };
            } else {
                entry.revoked.store(true, Ordering::SeqCst);
                pending.phase = EnrollmentProgress::Revoked;
                drop(material);
            }
            live
        };
        if !live
            || matches!(
                outcome,
                EnrollmentStoreOutcome::Cancelled | EnrollmentStoreOutcome::Foreign
            )
        {
            cleanup(&entry);
        }
        if !live {
            Err(CoreError::StaleEpoch)
        } else {
            Ok(outcome)
        }
    }
    /// Transfers the verified record to an opaque ownership receipt. Core keeps
    /// the same receipt anchor for lost replies. This never sets configured state.
    pub fn enrollment_finish(
        &self,
        request: EnrollmentRequest,
    ) -> Result<VerifiedEnrollmentReceipt, CoreError> {
        let state = self.state.lock().map_err(|_| CoreError::Internal)?;
        let entry = state
            .enrollments
            .0
            .get(&request.0)
            .ok_or(CoreError::InvalidHandle)?;
        if entry.revoked.load(Ordering::SeqCst) {
            return Err(CoreError::StaleEpoch);
        }
        let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
        if !matches!(
            pending.phase,
            EnrollmentProgress::Verified | EnrollmentProgress::Transferred
        ) {
            return Err(CoreError::Conflict);
        }
        if pending.phase != EnrollmentProgress::Transferred && !valid(&state, entry) {
            drop(pending);
            revoke(entry);
            return Err(CoreError::StaleEpoch);
        }
        pending.material.take();
        pending.phase = EnrollmentProgress::Transferred;
        Ok(VerifiedEnrollmentReceipt(entry.clone()))
    }
    /// Also works after shutdown. Inflight store completes before exact removal.
    pub fn enrollment_cancel(&self, request: EnrollmentRequest) -> Result<(), CoreError> {
        let state = self.state.lock().map_err(|_| CoreError::Internal)?;
        let entry = state
            .enrollments
            .0
            .get(&request.0)
            .ok_or(CoreError::InvalidHandle)?
            .clone();
        if entry.state.lock().map_err(|_| CoreError::Internal)?.phase
            == EnrollmentProgress::Transferred
        {
            return Err(CoreError::Conflict);
        }
        revoke(&entry);
        drop(state);
        cleanup(&entry);
        Ok(())
    }
    /// Exact retirement of an owned receipt; foreign hosts cannot remove its item.
    pub fn enrollment_retire(&self, receipt: &VerifiedEnrollmentReceipt) -> Result<(), CoreError> {
        let state = self.state.lock().map_err(|_| CoreError::Internal)?;
        let entry = state
            .enrollments
            .0
            .get(&receipt.0.request)
            .ok_or(CoreError::InvalidHandle)?;
        if !Arc::ptr_eq(entry, &receipt.0) {
            return Err(CoreError::InvalidHandle);
        }
        let entry = entry.clone();
        let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
        if pending.phase == EnrollmentProgress::Transferred {
            pending.phase = EnrollmentProgress::Verified;
        }
        drop(pending);
        revoke(&entry);
        drop(state);
        cleanup(&entry);
        Ok(())
    }
    /// Query/retry cleanup remains usable on a closed host. No success flag is
    /// returned until provider proves this exact record absent.
    pub fn enrollment_progress(
        &self,
        request: EnrollmentRequest,
    ) -> Result<EnrollmentProgress, CoreError> {
        let state = self.state.lock().map_err(|_| CoreError::Internal)?;
        let entry = state
            .enrollments
            .0
            .get(&request.0)
            .ok_or(CoreError::InvalidHandle)?;
        let phase = entry.state.lock().map_err(|_| CoreError::Internal)?.phase;
        Ok(phase)
    }
    pub fn enrollment_retry_cleanup(
        &self,
        request: EnrollmentRequest,
    ) -> Result<EnrollmentProgress, CoreError> {
        let entry = self
            .state
            .lock()
            .map_err(|_| CoreError::Internal)?
            .enrollments
            .0
            .get(&request.0)
            .ok_or(CoreError::InvalidHandle)?
            .clone();
        cleanup(&entry);
        let phase = entry.state.lock().map_err(|_| CoreError::Internal)?.phase;
        Ok(phase)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{
        atomic::{AtomicU8, AtomicUsize},
        mpsc,
    };
    struct Entropy;
    impl password::PasswordEntropy for Entropy {
        fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
            bytes.fill(1);
            bytes[..8].copy_from_slice(&allocate_handle()?.to_le_bytes());
            Ok(())
        }
    }
    struct Material(Arc<AtomicUsize>, zeroize::Zeroizing<[u8; 32]>);
    impl Drop for Material {
        fn drop(&mut self) {
            self.0.fetch_add(1, Ordering::SeqCst);
        }
    }
    impl QuickUnlockMaterial for Material {
        fn with_bytes(&self, f: &mut dyn FnMut(&[u8])) {
            f(self.1.as_ref());
        }
    }
    struct Document {
        origin: AuthenticationOrigin,
        material: Option<Box<dyn QuickUnlockMaterial>>,
    }
    impl VaultDocument for Document {
        fn authentication_origin(&self) -> AuthenticationOrigin {
            self.origin
        }
        fn take_quick_unlock_material(&mut self) -> Option<Box<dyn QuickUnlockMaterial>> {
            self.material.take()
        }
        fn format_restrictions(&self) -> Vec<ReadOnlyReason> {
            vec![ReadOnlyReason::FormatNotFullyValidated]
        }
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
    }
    struct Codec {
        drops: Arc<AtomicUsize>,
        origin: AuthenticationOrigin,
    }
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document {
                origin: self.origin,
                material: Some(Box::new(Material(
                    self.drops.clone(),
                    zeroize::Zeroizing::new([17; 32]),
                ))),
            }))
        }
    }
    fn setup(origin: AuthenticationOrigin) -> (Arc<CoreHost>, EnrollmentBinding, Arc<AtomicUsize>) {
        let host = Arc::new(CoreHost::default());
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic-ciphertext")
            .unwrap();
        let drops = Arc::new(AtomicUsize::new(0));
        let token = host
            .unlock_source(
                &Codec {
                    drops: drops.clone(),
                    origin,
                },
                source,
                UnlockCredentials {
                    password: Some("synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        (
            host,
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            drops,
        )
    }
    #[derive(Default)]
    struct Provider {
        records: Mutex<BTreeMap<[u8; 32], zeroize::Zeroizing<[u8; 32]>>>,
        calls: AtomicUsize,
        removes: AtomicUsize,
        outcome: AtomicU8,
        fail_cleanup: AtomicBool,
    }
    impl EnrollmentProvider for Provider {
        fn store_and_verify(
            &self,
            record: EnrollmentRecord,
            material: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.calls.fetch_add(1, Ordering::SeqCst);
            if self.outcome.load(Ordering::SeqCst) == 3 {
                return EnrollmentStoreOutcome::NotStored;
            }
            if self.outcome.load(Ordering::SeqCst) == 4 {
                return EnrollmentStoreOutcome::Foreign;
            }
            material.with_bytes(&mut |bytes| {
                let mut records = self.records.lock().unwrap();
                if let Some(old) = records.get(&record.identifier()) {
                    assert!(old.as_ref() == bytes);
                } else {
                    let mut value = zeroize::Zeroizing::new([0; 32]);
                    value.copy_from_slice(bytes);
                    records.insert(record.identifier(), value);
                }
            });
            match self.outcome.load(Ordering::SeqCst) {
                1 => EnrollmentStoreOutcome::Uncertain,
                2 => EnrollmentStoreOutcome::Cancelled,
                _ => EnrollmentStoreOutcome::Verified,
            }
        }
        fn remove(&self, record: EnrollmentRecord) -> EnrollmentCleanupOutcome {
            self.removes.fetch_add(1, Ordering::SeqCst);
            if self.outcome.load(Ordering::SeqCst) == 4 {
                return EnrollmentCleanupOutcome::Foreign;
            }
            if self.fail_cleanup.load(Ordering::SeqCst) {
                return EnrollmentCleanupOutcome::Uncertain;
            }
            self.records.lock().unwrap().remove(&record.identifier());
            EnrollmentCleanupOutcome::Removed
        }
    }
    fn settle(host: &CoreHost, request: EnrollmentRequest) -> EnrollmentProgress {
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
        loop {
            let phase = host
                .enrollment_progress(request)
                .unwrap_or(EnrollmentProgress::Removed);
            if !matches!(
                phase,
                EnrollmentProgress::Revoked | EnrollmentProgress::CleanupRunning
            ) {
                return phase;
            }
            assert!(std::time::Instant::now() < deadline);
            std::thread::yield_now();
        }
    }
    #[test]
    fn verified_receipt_lost_responses_and_foreign_host_retirement() {
        let (host, binding, drops) = setup(AuthenticationOrigin::MasterPassword);
        let request = host.enrollment_prepare(binding, &Entropy).unwrap();
        assert!(host.enrollment_prepare(binding, &Entropy).unwrap() == request);
        let provider = Arc::new(Provider::default());
        assert!(
            host.enrollment_dispatch(request, provider.clone()).unwrap()
                == EnrollmentStoreOutcome::Verified
        );
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        assert!(provider.calls.load(Ordering::SeqCst) == 1);
        let receipt = host.enrollment_finish(request).unwrap();
        assert!(host.enrollment_finish(request).unwrap().record() == receipt.record());
        assert!(drops.load(Ordering::SeqCst) == 1);
        let (foreign, _, _) = setup(AuthenticationOrigin::MasterPassword);
        assert!(foreign.enrollment_retire(&receipt).is_err());
        host.lock_all().unwrap();
        host.shutdown();
        assert!(host.enrollment_finish(request).unwrap().record() == receipt.record());
        assert!(provider.records.lock().unwrap().len() == 1);
        host.enrollment_retire(&receipt).unwrap();
        assert!(settle(&host, request) == EnrollmentProgress::Removed);
        assert!(provider.records.lock().unwrap().is_empty());
    }
    #[test]
    fn uncertain_retry_reconciles_same_record_and_cannot_swap_provider() {
        let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
        let request = host.enrollment_prepare(binding, &Entropy).unwrap();
        let provider = Arc::new(Provider::default());
        provider.outcome.store(1, Ordering::SeqCst);
        assert!(
            host.enrollment_dispatch(request, provider.clone()).unwrap()
                == EnrollmentStoreOutcome::Uncertain
        );
        assert!(host.enrollment_finish(request).is_err());
        assert!(
            host.enrollment_dispatch(request, Arc::new(Provider::default()))
                .is_err()
        );
        provider.outcome.store(0, Ordering::SeqCst);
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        assert!(provider.records.lock().unwrap().len() == 1);
        host.enrollment_cancel(request).unwrap();
        assert!(settle(&host, request) == EnrollmentProgress::Removed);
    }
    #[test]
    fn cleanup_failure_survives_shutdown_and_is_explicitly_retryable() {
        let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
        let request = host.enrollment_prepare(binding, &Entropy).unwrap();
        let provider = Arc::new(Provider::default());
        provider.fail_cleanup.store(true, Ordering::SeqCst);
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        host.shutdown();
        assert!(settle(&host, request) == EnrollmentProgress::CleanupRequired);
        assert!(provider.records.lock().unwrap().len() == 1);
        provider.fail_cleanup.store(false, Ordering::SeqCst);
        assert!(host.enrollment_retry_cleanup(request).unwrap() == EnrollmentProgress::Removed);
        assert!(provider.records.lock().unwrap().is_empty());
    }
    #[test]
    fn source_tuple_and_primary_authentication_are_required() {
        for origin in [
            AuthenticationOrigin::OtherCredentials,
            AuthenticationOrigin::QuickUnlock,
        ] {
            let (host, binding, _) = setup(origin);
            assert!(host.enrollment_prepare(binding, &Entropy).is_err());
        }
        let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
        for bad in [
            EnrollmentBinding {
                source: binding.source + 100,
                ..binding
            },
            EnrollmentBinding {
                revision: 1,
                ..binding
            },
            EnrollmentBinding {
                token: SessionToken {
                    epoch: binding.token.epoch + 1,
                    ..binding.token
                },
                ..binding
            },
        ] {
            assert!(host.enrollment_prepare(bad, &Entropy).is_err());
        }
    }
    #[test]
    fn every_untransferred_lifecycle_revocation_removes_exact_record() {
        for case in 0..7 {
            let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
            let request = host.enrollment_prepare(binding, &Entropy).unwrap();
            let provider = Arc::new(Provider::default());
            host.enrollment_dispatch(request, provider.clone()).unwrap();
            match case {
                0 => {
                    host.lock_all().unwrap();
                }
                1 => {
                    host.lock_sessions().unwrap();
                }
                2 => host.shutdown(),
                3 => {
                    host.close_token(binding.token).unwrap();
                }
                4 => {
                    host.source_revoke(binding.source).unwrap();
                }
                5 => {
                    host.source_read_begin(binding.source).unwrap();
                }
                _ => {
                    let mut state = host.state().unwrap();
                    state
                        .sessions
                        .get_mut(&binding.token.handle)
                        .unwrap()
                        .revision += 1;
                    state.changed().unwrap();
                }
            }
            assert!(settle(&host, request) == EnrollmentProgress::Removed);
            assert!(provider.records.lock().unwrap().is_empty());
            assert!(host.enrollment_finish(request).is_err());
        }
    }
    struct Blocking {
        inner: Provider,
        started: mpsc::Sender<()>,
        release: Mutex<mpsc::Receiver<()>>,
    }
    impl EnrollmentProvider for Blocking {
        fn store_and_verify(
            &self,
            record: EnrollmentRecord,
            material: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.started.send(()).unwrap();
            self.release.lock().unwrap().recv().unwrap();
            self.inner.store_and_verify(record, material)
        }
        fn remove(&self, record: EnrollmentRecord) -> EnrollmentCleanupOutcome {
            self.inner.remove(record)
        }
    }
    #[test]
    fn inflight_cancel_lock_and_shutdown_wait_to_delete_until_late_store_returns() {
        for action in 0..3 {
            let (host, binding, drops) = setup(AuthenticationOrigin::MasterPassword);
            let request = host.enrollment_prepare(binding, &Entropy).unwrap();
            let (started, wait) = mpsc::channel();
            let (release, gate) = mpsc::channel();
            let provider = Arc::new(Blocking {
                inner: Provider::default(),
                started,
                release: Mutex::new(gate),
            });
            let worker_host = host.clone();
            let worker_provider = provider.clone();
            let worker = std::thread::spawn(move || {
                worker_host.enrollment_dispatch(request, worker_provider)
            });
            wait.recv_timeout(std::time::Duration::from_secs(3))
                .unwrap();
            assert!(host.enrollment_dispatch(request, provider.clone()).is_err());
            match action {
                0 => host.enrollment_cancel(request).unwrap(),
                1 => host.lock_sessions().unwrap(),
                _ => host.shutdown(),
            }
            assert!(provider.inner.removes.load(Ordering::SeqCst) == 0);
            release.send(()).unwrap();
            assert!(worker.join().unwrap().is_err());
            assert!(settle(&host, request) == EnrollmentProgress::Removed);
            assert!(provider.inner.records.lock().unwrap().is_empty());
            assert!(drops.load(Ordering::SeqCst) == 1);
        }
    }
    #[test]
    fn canceled_and_notstored_outcomes_do_not_produce_receipts() {
        for outcome in [2, 3] {
            let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
            let request = host.enrollment_prepare(binding, &Entropy).unwrap();
            let provider = Arc::new(Provider::default());
            provider.outcome.store(outcome, Ordering::SeqCst);
            host.enrollment_dispatch(request, provider.clone()).unwrap();
            assert!(host.enrollment_finish(request).is_err());
            if outcome == 3 {
                host.enrollment_cancel(request).unwrap();
            }
            assert!(settle(&host, request) == EnrollmentProgress::Removed);
            assert!(provider.records.lock().unwrap().is_empty());
        }
    }
    #[test]
    fn host_destruction_preserves_failed_cleanup_for_process_maintenance() {
        let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
        let request = host.enrollment_prepare(binding, &Entropy).unwrap();
        let provider = Arc::new(Provider::default());
        provider.fail_cleanup.store(true, Ordering::SeqCst);
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        host.shutdown();
        assert!(settle(&host, request) == EnrollmentProgress::CleanupRequired);
        drop(host);
        assert!(provider.records.lock().unwrap().len() == 1);
        provider.fail_cleanup.store(false, Ordering::SeqCst);
        retry_revoked_cleanup().unwrap();
        assert!(provider.records.lock().unwrap().is_empty());
    }
    struct ZeroEntropy;
    impl password::PasswordEntropy for ZeroEntropy {
        fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
            bytes.fill(0);
            Ok(())
        }
    }
    #[test]
    fn broken_entropy_does_not_consume_primary_material() {
        let (host, binding, drops) = setup(AuthenticationOrigin::MasterPassword);
        assert!(host.enrollment_prepare(binding, &ZeroEntropy).is_err());
        assert!(drops.load(Ordering::SeqCst) == 0);
        let request = host.enrollment_prepare(binding, &Entropy).unwrap();
        host.enrollment_cancel(request).unwrap();
        assert!(settle(&host, request) == EnrollmentProgress::Removed);
    }
    #[test]
    fn first_foreign_record_is_never_deleted_or_claimed() {
        let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
        let request = host.enrollment_prepare(binding, &Entropy).unwrap();
        let provider = Arc::new(Provider::default());
        let record = host
            .state
            .lock()
            .unwrap()
            .enrollments
            .0
            .get(&request.0)
            .unwrap()
            .record;
        provider
            .records
            .lock()
            .unwrap()
            .insert(record.identifier(), zeroize::Zeroizing::new([99; 32]));
        provider.outcome.store(4, Ordering::SeqCst);
        assert!(
            host.enrollment_dispatch(request, provider.clone()).unwrap()
                == EnrollmentStoreOutcome::Foreign
        );
        assert!(host.enrollment_finish(request).is_err());
        assert!(settle(&host, request) == EnrollmentProgress::Removed);
        assert!(provider.removes.load(Ordering::SeqCst) == 0);
        assert!(provider.records.lock().unwrap().len() == 1);
        host.lock_all().unwrap();
        assert!(provider.removes.load(Ordering::SeqCst) == 0);
    }
    #[test]
    fn foreign_after_uncertain_keeps_ownership_debt_without_deleting_foreign_item() {
        let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
        let request = host.enrollment_prepare(binding, &Entropy).unwrap();
        let provider = Arc::new(Provider::default());
        provider.outcome.store(1, Ordering::SeqCst);
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        provider.outcome.store(4, Ordering::SeqCst);
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        assert!(host.enrollment_finish(request).is_err());
        assert!(settle(&host, request) == EnrollmentProgress::CleanupRequired);
        assert!(provider.records.lock().unwrap().len() == 1);
        // Later exact provider reconciliation proves/cleans its own publication.
        provider.outcome.store(0, Ordering::SeqCst);
        assert!(host.enrollment_retry_cleanup(request).unwrap() == EnrollmentProgress::Removed);
        assert!(provider.records.lock().unwrap().is_empty());
    }
}
