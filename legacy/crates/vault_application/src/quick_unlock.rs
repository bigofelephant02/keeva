//! Core-owned provisional OS records. No product configured flag is published.
//! Record IDs use 256 bits from a trusted entropy port, never process counters.
//! Process-owned cleanup obligations survive host shutdown and destruction.
//! Persistent journals contain only source/record/ownership/version metadata.
use super::*;
mod authentication;
pub(crate) mod configuration;
mod journal;
pub use authentication::{
    QuickUnlockConfigurationPublication, QuickUnlockError, QuickUnlockReadOutcome,
    QuickUnlockReadProvider, QuickUnlockRevocation,
};
pub use configuration::{
    CONFIGURATION_RECORD_BYTES, EnrollmentConfigurationOwner, EnrollmentConfigurationPhase,
    EnrollmentConfigurationPublication, EnrollmentConfigurationRecord,
    EnrollmentConfigurationStore,
};
pub use journal::{
    ColdEnrollmentDisposition, EnrollmentIntent, EnrollmentJournal, EnrollmentJournalPhase,
    EnrollmentJournalPublication, EnrollmentJournalRecord, EnrollmentRetirementPublication,
    EnrollmentSourceIdentity, JOURNAL_RECORD_BYTES, RecoveredEnrollment,
    recover_enrollment_journal,
};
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
    /// Called inside Core/config publication locks, for one bounded namespace
    /// publication only. Cancellation shares this delivery gate; no OS/reentry.
    fn publish_configuration_if_current(
        &self,
        publish: &mut dyn FnMut() -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        publish()
    }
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
    /// Persistent adapters must validate ownership/version metadata as well as
    /// protected material. Legacy record-only providers cannot service this path.
    fn store_and_verify_persistent(
        &self,
        _intent: EnrollmentIntent,
        _material: &dyn QuickUnlockMaterial,
    ) -> EnrollmentStoreOutcome {
        EnrollmentStoreOutcome::Uncertain
    }
    fn remove_persistent(&self, _intent: EnrollmentIntent) -> EnrollmentCleanupOutcome {
        EnrollmentCleanupOutcome::Uncertain
    }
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
    intent_published: bool,
    retired_published: bool,
    commit_durable: bool,
    phase: EnrollmentProgress,
}
struct Entry {
    request: u64,
    persistent: Option<journal::Persistent>,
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
        && configuration::persistent_auth_valid(state, entry)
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
    // Keep the revoked record available to the retry path if the worker cannot
    // start. Running cleanup here would call the provider under the host mutex.
    let _ = std::thread::Builder::new().spawn(move || cleanup(&entry));
}
fn cleanup(entry: &Arc<Entry>) {
    let (provider, journaled) = {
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
        pending.phase = EnrollmentProgress::CleanupRunning;
        (provider, pending.intent_published)
    };
    let removed = provider.is_none_or(|provider| {
        matches!(
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                if let Some(persistent) = &entry.persistent {
                    provider.remove_persistent(persistent.intent)
                } else {
                    provider.remove(entry.record)
                }
            })),
            Ok(EnrollmentCleanupOutcome::Removed)
        )
    });
    let retired = removed
        && (!journaled || journal::persist(entry, None, EnrollmentJournalPhase::Retired).is_ok());
    if let Ok(mut pending) = entry.state.lock() {
        if removed {
            pending.may_own = false;
        }
        pending.phase = if retired {
            pending.provider = None;
            EnrollmentProgress::Removed
        } else {
            EnrollmentProgress::CleanupRequired
        };
    }
    if retired && let Ok(mut records) = records().lock() {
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
    #[cfg(any(test, feature = "dev-fixtures"))]
    pub fn enrollment_prepare(
        &self,
        binding: EnrollmentBinding,
        entropy: &dyn password::PasswordEntropy,
    ) -> Result<EnrollmentRequest, CoreError> {
        self.enrollment_prepare_inner(binding, entropy, None)
    }
    pub fn enrollment_prepare_persistent(
        &self,
        binding: EnrollmentBinding,
        source: EnrollmentSourceIdentity,
        credential_version: u64,
        entropy: &dyn password::PasswordEntropy,
        journal: Arc<dyn EnrollmentJournal>,
    ) -> Result<EnrollmentRequest, CoreError> {
        if credential_version == 0 {
            return Err(CoreError::InvalidArgument);
        }
        self.enrollment_prepare_inner(
            binding,
            entropy,
            Some(journal::Setup {
                source,
                credential_version,
                journal,
            }),
        )
    }
    fn enrollment_prepare_inner(
        &self,
        binding: EnrollmentBinding,
        entropy: &dyn password::PasswordEntropy,
        setup: Option<journal::Setup>,
    ) -> Result<EnrollmentRequest, CoreError> {
        let (generation, source_epoch, document) =
            {
                let state = self.state()?;
                if let Some(setup) = &setup {
                    configuration::check_prepare(
                        &state,
                        binding,
                        setup.source,
                        setup.credential_version,
                    )?;
                }
                if let Some((&id, existing)) = state
                    .enrollments
                    .0
                    .iter()
                    .find(|(_, e)| e.binding == binding && !e.revoked.load(Ordering::SeqCst))
                {
                    let same = match (&setup, &existing.persistent) {
                        (None, None) => true,
                        (Some(setup), Some(old)) => {
                            setup.source == old.intent.source()
                                && setup.credential_version == old.intent.credential_version()
                                && Arc::ptr_eq(&setup.journal, &old.journal)
                        }
                        _ => false,
                    };
                    return if same {
                        Ok(EnrollmentRequest(id))
                    } else {
                        Err(CoreError::Conflict)
                    };
                }
                if state.enrollments.0.len() >= MAX_RECORDS {
                    return Err(CoreError::ResourceLimit);
                }
                if state.enrollments.0.values().any(|e| {
                    e.binding.source == binding.source && !e.revoked.load(Ordering::SeqCst)
                }) {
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
        let persistent = setup
            .map(|setup| {
                let mut ownership = [0; 32];
                entropy.fill(&mut ownership)?;
                if ownership == [0; 32] {
                    return Err(CoreError::ResourceLimit);
                }
                Ok(journal::Persistent {
                    intent: EnrollmentIntent {
                        source: setup.source,
                        record,
                        ownership,
                        credential_version: setup.credential_version,
                    },
                    journal: setup.journal,
                })
            })
            .transpose()?;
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
            persistent,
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
                intent_published: false,
                retired_published: false,
                commit_durable: false,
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
            .any(|e| e.binding.source == binding.source && !e.revoked.load(Ordering::SeqCst))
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
            pending.phase = EnrollmentProgress::Running;
            let material = pending.material.take().ok_or(CoreError::Internal)?;
            drop(pending);
            (entry, material, previously_may_own)
        };
        // Durable intent precedes every potentially publishing provider call.
        let intent_result = journal::persist(&entry, Some(self), EnrollmentJournalPhase::Intent);
        if let Err(error) = intent_result {
            let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
            if entry.revoked.load(Ordering::SeqCst) {
                pending.phase = EnrollmentProgress::Revoked;
                drop(material);
                drop(pending);
                cleanup(&entry);
            } else {
                pending.material = Some(material);
                pending.phase = EnrollmentProgress::Prepared;
            }
            return Err(error);
        }
        let can_start = {
            let state = self.state.lock().map_err(|_| CoreError::Internal)?;
            let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
            let live = valid(&state, &entry) && !entry.revoked.load(Ordering::SeqCst);
            if live {
                pending.may_own = true;
            } else {
                entry.revoked.store(true, Ordering::SeqCst);
                pending.phase = EnrollmentProgress::Revoked;
            }
            live
        };
        if !can_start {
            drop(material);
            cleanup(&entry);
            return Err(CoreError::StaleEpoch);
        }
        let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            if let Some(persistent) = &entry.persistent {
                provider.store_and_verify_persistent(persistent.intent, material.as_ref())
            } else {
                provider.store_and_verify(entry.record, material.as_ref())
            }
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
        let entry = {
            let state = self.state.lock().map_err(|_| CoreError::Internal)?;
            let entry = state
                .enrollments
                .0
                .get(&request.0)
                .ok_or(CoreError::InvalidHandle)?
                .clone();
            let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
            if entry.revoked.load(Ordering::SeqCst) {
                return Err(CoreError::StaleEpoch);
            }
            if !matches!(
                pending.phase,
                EnrollmentProgress::Verified | EnrollmentProgress::Transferred
            ) {
                return Err(CoreError::Conflict);
            }
            if pending.phase != EnrollmentProgress::Transferred && !valid(&state, &entry) {
                drop(pending);
                revoke(&entry);
                return Err(CoreError::StaleEpoch);
            }
            if entry.persistent.is_none() {
                pending.material.take();
                pending.phase = EnrollmentProgress::Transferred;
            }
            drop(pending);
            entry
        };
        if entry.persistent.is_some() {
            let durable = entry
                .state
                .lock()
                .map_err(|_| CoreError::Internal)?
                .commit_durable;
            if !durable {
                journal::persist(&entry, Some(self), EnrollmentJournalPhase::Committed)?;
            }
        }
        Ok(VerifiedEnrollmentReceipt(entry))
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
        {
            let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
            if pending.phase == EnrollmentProgress::Transferred {
                if pending.commit_durable {
                    return Err(CoreError::Conflict);
                }
                pending.phase = EnrollmentProgress::Verified;
            }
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
        fn has_quick_unlock_material(&self) -> bool {
            self.material.is_some()
        }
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
        fn store_and_verify_persistent(
            &self,
            intent: EnrollmentIntent,
            material: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.store_and_verify(intent.record(), material)
        }
        fn remove_persistent(&self, intent: EnrollmentIntent) -> EnrollmentCleanupOutcome {
            self.remove(intent.record())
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
        fn store_and_verify_persistent(
            &self,
            intent: EnrollmentIntent,
            material: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.store_and_verify(intent.record(), material)
        }
        fn remove_persistent(&self, intent: EnrollmentIntent) -> EnrollmentCleanupOutcome {
            self.remove(intent.record())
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
    #[derive(Default)]
    struct Journal {
        rows: Mutex<BTreeMap<[u8; 32], Vec<u8>>>,
        fault: AtomicU8,
        revoke_before_gate: Mutex<Option<Arc<CoreHost>>>,
    }
    impl EnrollmentJournal for Journal {
        fn persist(
            &self,
            row: EnrollmentJournalRecord,
            publication: &EnrollmentJournalPublication<'_>,
        ) -> Result<(), CoreError> {
            let fault = self.fault.load(Ordering::SeqCst);
            if fault == 1 {
                return Err(CoreError::Conflict);
            }
            if fault == 3 {
                return Ok(());
            }
            if let Some(host) = self.revoke_before_gate.lock().unwrap().take() {
                host.lock_sessions()?;
            }
            let encoded = row.encode().to_vec();
            let mut rows = self.rows.lock().unwrap();
            if let Some(old) = rows.get(&row.intent().record().identifier()) {
                let old = EnrollmentJournalRecord::decode(old)?;
                if old.intent() != row.intent()
                    || (old.phase() == EnrollmentJournalPhase::Committed
                        && row.phase() == EnrollmentJournalPhase::Intent)
                {
                    return Err(CoreError::Conflict);
                }
            }
            if fault == 4 {
                let _ = publication.publish(|| Err::<(), _>(CoreError::Conflict));
                return Ok(());
            }
            publication.publish(|| {
                if row.phase() == EnrollmentJournalPhase::Retired {
                    rows.remove(&row.intent().record().identifier());
                } else {
                    rows.insert(row.intent().record().identifier(), encoded);
                }
                Ok(())
            })?;
            if fault == 2 {
                return Err(CoreError::Conflict);
            }
            Ok(())
        }
        fn load(&self) -> Result<Vec<EnrollmentJournalRecord>, CoreError> {
            self.rows
                .lock()
                .unwrap()
                .values()
                .map(|v| EnrollmentJournalRecord::decode(v))
                .collect()
        }
    }
    fn bound_setup(
        stable: EnrollmentSourceIdentity,
        owner: Arc<EnrollmentConfigurationOwner>,
    ) -> (Arc<CoreHost>, EnrollmentBinding, Arc<AtomicUsize>) {
        let host = Arc::new(CoreHost::default());
        let source = host.source_create().unwrap();
        host.attach_enrollment_configuration(source, stable, owner.clone())
            .unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic-ciphertext")
            .unwrap();
        let drops = Arc::new(AtomicUsize::new(0));
        let token = host
            .unlock_source(
                &Codec {
                    drops: drops.clone(),
                    origin: AuthenticationOrigin::MasterPassword,
                },
                source,
                UnlockCredentials {
                    password: Some("synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        host.bind_enrollment_configuration(source, token, stable, owner)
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
    fn journal_setup() -> (Arc<CoreHost>, EnrollmentBinding, Arc<AtomicUsize>) {
        let mut id = [0; 32];
        password::PasswordEntropy::fill(&Entropy, &mut id).unwrap();
        bound_setup(
            EnrollmentSourceIdentity::new(id).unwrap(),
            EnrollmentConfigurationOwner::load(Arc::new(ConfigStore::default())).unwrap(),
        )
    }
    fn persistent(
        host: &CoreHost,
        binding: EnrollmentBinding,
        journal: Arc<Journal>,
    ) -> EnrollmentRequest {
        host.enrollment_prepare_persistent(
            binding,
            configuration::stable_for_test(host, binding.source),
            1,
            &Entropy,
            journal,
        )
        .unwrap()
    }
    #[test]
    fn durable_intent_precedes_provider_and_commit_receipt_uses_publication() {
        let (host, binding, _) = journal_setup();
        let journal = Arc::new(Journal::default());
        let provider = Arc::new(Provider::default());
        let request = persistent(&host, binding, journal.clone());
        assert!(journal.load().unwrap().is_empty());
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        assert!(journal.load().unwrap()[0].phase() == EnrollmentJournalPhase::Intent);
        let receipt = host.enrollment_finish(request).unwrap();
        assert!(journal.load().unwrap()[0].phase() == EnrollmentJournalPhase::Committed);
        assert!(host.enrollment_finish(request).unwrap().record() == receipt.record());
        host.enrollment_retire(&receipt).unwrap();
        assert!(settle(&host, request) == EnrollmentProgress::Removed);
        assert!(journal.load().unwrap().is_empty());
        assert!(provider.records.lock().unwrap().is_empty());
    }
    #[test]
    fn journal_failures_cannot_publish_or_create_and_lost_commit_is_recoverable() {
        for fault in [1, 3, 4] {
            let (host, binding, _) = journal_setup();
            let journal = Arc::new(Journal::default());
            let provider = Arc::new(Provider::default());
            let request = persistent(&host, binding, journal.clone());
            journal.fault.store(fault, Ordering::SeqCst);
            assert!(host.enrollment_dispatch(request, provider.clone()).is_err());
            assert!(provider.calls.load(Ordering::SeqCst) == 0);
            journal.fault.store(0, Ordering::SeqCst);
            host.enrollment_dispatch(request, provider.clone()).unwrap();
            journal.fault.store(2, Ordering::SeqCst);
            assert!(host.enrollment_finish(request).is_err());
            host.shutdown();
            journal.fault.store(0, Ordering::SeqCst);
            let receipt = host.enrollment_finish(request).unwrap();
            host.enrollment_retire(&receipt).unwrap();
            assert!(settle(&host, request) == EnrollmentProgress::Removed);
            assert!(journal.load().unwrap().is_empty());
        }
    }
    #[test]
    fn revoke_during_journal_preparation_blocks_sealed_intent_and_provider() {
        let (host, binding, _) = journal_setup();
        let journal = Arc::new(Journal::default());
        let provider = Arc::new(Provider::default());
        let request = persistent(&host, binding, journal.clone());
        *journal.revoke_before_gate.lock().unwrap() = Some(host.clone());
        assert!(host.enrollment_dispatch(request, provider.clone()).is_err());
        assert!(provider.calls.load(Ordering::SeqCst) == 0);
        assert!(journal.load().unwrap().is_empty());
        assert!(settle(&host, request) == EnrollmentProgress::Removed);
    }
    // Simulates process loss after durable journal/OS operations, not a normal
    // lifecycle operation. No product reset or hidden bypass is exposed.
    fn crash_fixture(host: &CoreHost, request: EnrollmentRequest) {
        host.state.lock().unwrap().enrollments.0.remove(&request.0);
        records().lock().unwrap().remove(&request.0);
    }
    #[test]
    fn cold_pending_rebuilds_only_cleanup_and_committed_only_metadata() {
        for committed in [false, true] {
            let (host, binding, drops) = journal_setup();
            let journal = Arc::new(Journal::default());
            let provider = Arc::new(Provider::default());
            let request = persistent(&host, binding, journal.clone());
            host.enrollment_dispatch(request, provider.clone()).unwrap();
            if committed {
                let _ = host.enrollment_finish(request).unwrap();
            }
            let row = journal.load().unwrap()[0];
            let encoded = row.encode();
            assert!(EnrollmentJournalRecord::decode(&encoded).unwrap().intent() == row.intent());
            crash_fixture(&host, request);
            assert!(drops.load(Ordering::SeqCst) == 1);
            let recovered = recover_enrollment_journal(journal.clone(), provider.clone()).unwrap();
            assert!(recovered.len() == 1);
            assert!(provider.calls.load(Ordering::SeqCst) == 1);
            if committed {
                assert!(recovered[0].journal_phase() == EnrollmentJournalPhase::Committed);
                assert!(recovered[0].retry_cleanup().unwrap() == EnrollmentProgress::Transferred);
                // Explicit test teardown; a real committed row awaits the later
                // authenticated configuration-index reconciliation slice.
                let entry = &recovered[0].entry;
                entry.state.lock().unwrap().phase = EnrollmentProgress::Verified;
                revoke(entry);
                cleanup(entry);
                assert!(settle_entry(entry) == EnrollmentProgress::Removed);
            } else {
                assert!(recovered[0].journal_phase() == EnrollmentJournalPhase::Intent);
                assert!(recovered[0].retry_cleanup().unwrap() == EnrollmentProgress::Removed);
            }
            assert!(journal.load().unwrap().is_empty());
            assert!(provider.records.lock().unwrap().is_empty());
        }
    }
    fn settle_entry(entry: &Arc<Entry>) -> EnrollmentProgress {
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
        loop {
            let phase = entry.state.lock().unwrap().phase;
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
    fn cold_corruption_is_rejected_before_touching_provider_and_foreign_debt_retained() {
        let (host, binding, _) = journal_setup();
        let journal = Arc::new(Journal::default());
        let provider = Arc::new(Provider::default());
        let request = persistent(&host, binding, journal.clone());
        host.enrollment_dispatch(request, provider.clone()).unwrap();
        crash_fixture(&host, request);
        let original = journal.rows.lock().unwrap().clone();
        journal.rows.lock().unwrap().values_mut().next().unwrap()[20] ^= 1;
        assert!(recover_enrollment_journal(journal.clone(), provider.clone()).is_err());
        assert!(provider.removes.load(Ordering::SeqCst) == 0);
        *journal.rows.lock().unwrap() = original;
        provider.outcome.store(4, Ordering::SeqCst);
        let recovered = recover_enrollment_journal(journal.clone(), provider.clone()).unwrap();
        assert!(recovered[0].retry_cleanup().unwrap() == EnrollmentProgress::CleanupRequired);
        assert!(journal.load().unwrap().len() == 1);
        assert!(provider.records.lock().unwrap().len() == 1);
        provider.outcome.store(0, Ordering::SeqCst);
        assert!(recovered[0].retry_cleanup().unwrap() == EnrollmentProgress::Removed);
    }
    #[derive(Default)]
    struct ConfigStore {
        rows: Mutex<BTreeMap<[u8; 32], EnrollmentConfigurationRecord>>,
        fault: AtomicU8,
        calls: AtomicUsize,
        exact_calls: AtomicUsize,
        exact_fault: AtomicU8,
        revoke: Mutex<Option<Arc<CoreHost>>>,
    }
    impl EnrollmentConfigurationStore for ConfigStore {
        fn with_exact_current(
            &self,
            expected: EnrollmentConfigurationRecord,
            publication: &QuickUnlockConfigurationPublication<'_>,
        ) -> Result<SessionToken, CoreError> {
            self.exact_calls.fetch_add(1, Ordering::SeqCst);
            // Mirrors filesystem lock -> complete read/check -> Core gate. No
            // Core mutex is held while taking this authoritative store lock.
            let rows = self.rows.lock().unwrap();
            if rows.get(&expected.source().bytes()) != Some(&expected) {
                return Err(CoreError::Conflict);
            }
            match self.exact_fault.load(Ordering::SeqCst) {
                1 => Ok(SessionToken {
                    handle: 0,
                    epoch: 0,
                }),
                2 => {
                    let token = publication.publish()?;
                    let _ = publication.publish();
                    Ok(token)
                }
                3 => {
                    let _ = publication.publish()?;
                    Err(CoreError::Conflict)
                }
                4 => {
                    let _ = publication.publish()?;
                    drop(rows);
                    panic!("synthetic exact-current tail failure")
                }
                5 => std::thread::scope(|scope| {
                    scope.spawn(|| publication.publish()).join().unwrap()
                }),
                6 => {
                    let token = publication.publish()?;
                    Ok(SessionToken {
                        handle: token.handle,
                        epoch: token.epoch + 1,
                    })
                }
                _ => publication.publish(),
            }
        }
        fn load(&self) -> Result<Vec<EnrollmentConfigurationRecord>, CoreError> {
            Ok(self.rows.lock().unwrap().values().copied().collect())
        }
        fn persist(
            &self,
            expected: Option<EnrollmentConfigurationRecord>,
            next: EnrollmentConfigurationRecord,
            publication: &EnrollmentConfigurationPublication<'_>,
        ) -> Result<(), CoreError> {
            self.calls.fetch_add(1, Ordering::SeqCst);
            let fault = self.fault.load(Ordering::SeqCst);
            if fault == 1 {
                return Err(CoreError::Conflict);
            }
            if fault == 3 {
                return Ok(());
            }
            if let Some(host) = self.revoke.lock().unwrap().take() {
                host.lock_sessions()?;
            }
            let encoded = next.encode();
            let next = EnrollmentConfigurationRecord::decode(&encoded)?;
            let mut rows = self.rows.lock().unwrap();
            let current = rows.get(&next.source().bytes()).copied();
            if current != expected && current != Some(next) {
                return Err(CoreError::Conflict);
            }
            if fault == 4 {
                let _ = publication.publish(|| Err::<(), _>(CoreError::Conflict));
                return Ok(());
            }
            publication.publish(|| {
                rows.insert(next.source().bytes(), next);
                Ok(())
            })?;
            if fault == 2 {
                return Err(CoreError::Conflict);
            }
            Ok(())
        }
    }
    struct ConfigFixture {
        host: Arc<CoreHost>,
        binding: EnrollmentBinding,
        stable: EnrollmentSourceIdentity,
        store: Arc<ConfigStore>,
        owner: Arc<EnrollmentConfigurationOwner>,
        request: EnrollmentRequest,
        journal: Arc<Journal>,
    }
    fn config_fixture() -> ConfigFixture {
        let mut id = [0; 32];
        password::PasswordEntropy::fill(&Entropy, &mut id).unwrap();
        let stable = EnrollmentSourceIdentity::new(id).unwrap();
        let store = Arc::new(ConfigStore::default());
        let owner = EnrollmentConfigurationOwner::load(store.clone()).unwrap();
        let (host, binding, _) = bound_setup(stable, owner.clone());
        host.bind_enrollment_configuration(binding.source, binding.token, stable, owner.clone())
            .unwrap();
        let journal = Arc::new(Journal::default());
        let request = host
            .enrollment_prepare_persistent(binding, stable, 1, &Entropy, journal.clone())
            .unwrap();
        host.enrollment_dispatch(request, Arc::new(Provider::default()))
            .unwrap();
        ConfigFixture {
            host,
            binding,
            stable,
            store,
            owner,
            request,
            journal,
        }
    }
    #[test]
    fn receipt_is_not_enabled_and_configuration_ack_loss_requires_durable_replay() {
        let f = config_fixture();
        assert!(!f.owner.is_enabled(f.stable).unwrap());
        assert!(f.host.configuration_enable(f.request).is_err());
        let receipt = f.host.enrollment_finish(f.request).unwrap();
        assert!(!f.owner.is_enabled(f.stable).unwrap());
        f.store.fault.store(2, Ordering::SeqCst);
        assert!(f.host.configuration_enable(f.request).is_err());
        assert!(
            f.owner.current(f.stable).unwrap().unwrap().phase()
                == EnrollmentConfigurationPhase::Enabled
        );
        assert!(!f.owner.is_enabled(f.stable).unwrap());
        let calls = f.store.calls.load(Ordering::SeqCst);
        f.store.fault.store(0, Ordering::SeqCst);
        let enabled = f.host.configuration_enable(f.request).unwrap();
        assert!(f.store.calls.load(Ordering::SeqCst) == calls + 1);
        assert!(f.owner.is_enabled(f.stable).unwrap());
        assert!(enabled.record() == Some(receipt.record()));
        f.store.fault.store(2, Ordering::SeqCst);
        assert!(
            f.host
                .configuration_disable(f.binding.source, f.binding.token)
                .is_err()
        );
        assert!(!f.owner.is_enabled(f.stable).unwrap());
        let calls = f.store.calls.load(Ordering::SeqCst);
        f.store.fault.store(0, Ordering::SeqCst);
        let disabled = f
            .host
            .configuration_disable(f.binding.source, f.binding.token)
            .unwrap();
        assert!(f.store.calls.load(Ordering::SeqCst) == calls + 1);
        assert!(
            disabled.phase() == EnrollmentConfigurationPhase::Disabled
                && disabled.credential_version() == 2
        );
        let cold = EnrollmentConfigurationOwner::load(f.store.clone()).unwrap();
        assert!(!cold.is_enabled(f.stable).unwrap());
        assert!(cold.current(f.stable).unwrap() == Some(disabled));
    }
    #[test]
    fn configuration_gate_failure_and_stale_session_never_enable() {
        for fault in [1, 3, 4] {
            let f = config_fixture();
            let receipt = f.host.enrollment_finish(f.request).unwrap();
            f.store.fault.store(fault, Ordering::SeqCst);
            assert!(f.host.configuration_enable(f.request).is_err());
            assert!(!f.owner.is_enabled(f.stable).unwrap());
            f.store.fault.store(0, Ordering::SeqCst);
            f.host.enrollment_retire(&receipt).unwrap();
        }
        let f = config_fixture();
        let receipt = f.host.enrollment_finish(f.request).unwrap();
        *f.store.revoke.lock().unwrap() = Some(f.host.clone());
        assert!(f.host.configuration_enable(f.request).is_err());
        assert!(!f.owner.is_enabled(f.stable).unwrap());
        f.host.enrollment_retire(&receipt).unwrap();
    }
    #[cfg(feature = "local-write")]
    #[test]
    fn credential_admission_blocks_other_host_enable_and_unique_stable_source_owner() {
        let first = config_fixture();
        let first_receipt = first.host.enrollment_finish(first.request).unwrap();
        let (second, binding, _) = bound_setup(first.stable, first.owner.clone());
        second
            .bind_enrollment_configuration(
                binding.source,
                binding.token,
                first.stable,
                first.owner.clone(),
            )
            .unwrap();
        let request = second
            .enrollment_prepare_persistent(
                binding,
                first.stable,
                1,
                &Entropy,
                Arc::new(Journal::default()),
            )
            .unwrap();
        second
            .enrollment_dispatch(request, Arc::new(Provider::default()))
            .unwrap();
        let second_receipt = second.enrollment_finish(request).unwrap();
        let admission = {
            let state = first.host.state().unwrap();
            configuration::begin_credentials(&state, first.binding.token).unwrap()
        };
        assert!(second.configuration_enable(request).is_err());
        drop(admission);
        first.host.configuration_enable(first.request).unwrap();
        assert!(second.configuration_enable(request).is_err());
        let foreign = EnrollmentConfigurationOwner::load(Arc::new(ConfigStore::default())).unwrap();
        assert!(
            second
                .bind_enrollment_configuration(binding.source, binding.token, first.stable, foreign)
                .is_err()
        );
        first
            .host
            .configuration_disable(first.binding.source, first.binding.token)
            .unwrap();
        second.enrollment_retire(&second_receipt).unwrap();
        let _ = first_receipt;
    }
    #[test]
    fn configuration_record_encoding_rejects_corruption_and_never_contains_factor() {
        let mut source = [0; 32];
        password::PasswordEntropy::fill(&Entropy, &mut source).unwrap();
        let source = EnrollmentSourceIdentity::new(source).unwrap();
        let row = EnrollmentConfigurationRecord::disabled(source, 1, 1).unwrap();
        let encoded = row.encode();
        assert!(encoded.len() == CONFIGURATION_RECORD_BYTES);
        assert!(EnrollmentConfigurationRecord::decode(&encoded).unwrap() == row);
        let mut corrupt = encoded;
        corrupt[25] ^= 1;
        assert!(EnrollmentConfigurationRecord::decode(&corrupt).is_err());
        assert!(EnrollmentConfigurationRecord::disabled(source, 0, 1).is_err());
        assert!(EnrollmentConfigurationRecord::disabled(source, 1, 0).is_err());
    }
    #[test]
    fn old_primary_session_cannot_relabel_material_with_new_configuration_version() {
        let first = config_fixture();
        let receipt = first.host.enrollment_finish(first.request).unwrap();
        first.host.configuration_enable(first.request).unwrap();
        let (second, binding, _) = bound_setup(first.stable, first.owner.clone());
        first
            .host
            .configuration_disable(first.binding.source, first.binding.token)
            .unwrap();
        for version in [1, 2] {
            assert!(
                second
                    .enrollment_prepare_persistent(
                        binding,
                        first.stable,
                        version,
                        &Entropy,
                        Arc::new(Journal::default())
                    )
                    .is_err()
            );
        }
        assert!(
            second
                .bind_enrollment_configuration(
                    binding.source,
                    binding.token,
                    first.stable,
                    first.owner.clone()
                )
                .is_err()
        );
        let token = second
            .unlock_source(
                &Codec {
                    drops: Arc::new(AtomicUsize::new(0)),
                    origin: AuthenticationOrigin::MasterPassword,
                },
                binding.source,
                UnlockCredentials {
                    password: Some("synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        second
            .bind_enrollment_configuration(binding.source, token, first.stable, first.owner.clone())
            .unwrap();
        let request = second
            .enrollment_prepare_persistent(
                EnrollmentBinding { token, ..binding },
                first.stable,
                2,
                &Entropy,
                Arc::new(Journal::default()),
            )
            .unwrap();
        second.enrollment_cancel(request).unwrap();
        let _ = receipt;
    }
    #[test]
    fn post_authentication_first_attachment_never_mints_primary_witness() {
        let (host, binding, _) = setup(AuthenticationOrigin::MasterPassword);
        let mut id = [0; 32];
        password::PasswordEntropy::fill(&Entropy, &mut id).unwrap();
        let stable = EnrollmentSourceIdentity::new(id).unwrap();
        let owner = EnrollmentConfigurationOwner::load(Arc::new(ConfigStore::default())).unwrap();
        host.attach_enrollment_configuration(binding.source, stable, owner.clone())
            .unwrap();
        assert!(
            host.bind_enrollment_configuration(
                binding.source,
                binding.token,
                stable,
                owner.clone()
            )
            .is_err()
        );
        assert!(
            host.enrollment_prepare_persistent(
                binding,
                stable,
                1,
                &Entropy,
                Arc::new(Journal::default())
            )
            .is_err()
        );
        let token = host
            .unlock_source(
                &Codec {
                    drops: Arc::new(AtomicUsize::new(0)),
                    origin: AuthenticationOrigin::MasterPassword,
                },
                binding.source,
                UnlockCredentials {
                    password: Some("synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        host.bind_enrollment_configuration(binding.source, token, stable, owner)
            .unwrap();
        let request = host
            .enrollment_prepare_persistent(
                EnrollmentBinding { token, ..binding },
                stable,
                1,
                &Entropy,
                Arc::new(Journal::default()),
            )
            .unwrap();
        host.enrollment_cancel(request).unwrap();
    }
    struct WaitingCodec {
        started: mpsc::Sender<()>,
        release: Mutex<mpsc::Receiver<()>>,
        drops: Arc<AtomicUsize>,
    }
    impl VaultCodec for WaitingCodec {
        fn unlock(
            &self,
            input: &[u8],
            password: &str,
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.started.send(()).unwrap();
            self.release.lock().unwrap().recv().unwrap();
            Codec {
                drops: self.drops.clone(),
                origin: AuthenticationOrigin::MasterPassword,
            }
            .unlock(input, password)
        }
    }
    #[test]
    fn authentication_publication_rejects_late_generation_change_or_first_attachment() {
        for initially_attached in [false, true] {
            let first = config_fixture();
            let receipt = first.host.enrollment_finish(first.request).unwrap();
            first.host.configuration_enable(first.request).unwrap();
            let second = Arc::new(CoreHost::default());
            let source = second.source_create().unwrap();
            if initially_attached {
                second
                    .attach_enrollment_configuration(source, first.stable, first.owner.clone())
                    .unwrap();
            }
            let read = second.source_read_begin(source).unwrap();
            second
                .source_read_publish(read, b"synthetic-ciphertext")
                .unwrap();
            let (started, wait) = mpsc::channel();
            let (release, gate) = mpsc::channel();
            let drops = Arc::new(AtomicUsize::new(0));
            let worker_host = second.clone();
            let worker_drops = drops.clone();
            let worker = std::thread::spawn(move || {
                worker_host.unlock_source(
                    &WaitingCodec {
                        started,
                        release: Mutex::new(gate),
                        drops: worker_drops,
                    },
                    source,
                    UnlockCredentials {
                        password: Some("synthetic-only"),
                        keyfile: None,
                    },
                )
            });
            wait.recv_timeout(std::time::Duration::from_secs(3))
                .unwrap();
            if initially_attached {
                first
                    .host
                    .configuration_disable(first.binding.source, first.binding.token)
                    .unwrap();
            } else {
                second
                    .attach_enrollment_configuration(source, first.stable, first.owner.clone())
                    .unwrap();
            }
            release.send(()).unwrap();
            assert!(worker.join().unwrap().is_err());
            assert!(drops.load(Ordering::SeqCst) == 1);
            first.host.enrollment_retire(&receipt).unwrap_or(());
        }
    }
    #[test]
    fn cross_host_generation_revocation_cleans_inflight_and_unconfigured_receipts() {
        for inflight in [false, true] {
            let first = config_fixture();
            let first_receipt = first.host.enrollment_finish(first.request).unwrap();
            first.host.configuration_enable(first.request).unwrap();
            let (second, binding, _) = bound_setup(first.stable, first.owner.clone());
            let request = second
                .enrollment_prepare_persistent(
                    binding,
                    first.stable,
                    1,
                    &Entropy,
                    Arc::new(Journal::default()),
                )
                .unwrap();
            if inflight {
                let (started, wait) = mpsc::channel();
                let (release, gate) = mpsc::channel();
                let provider = Arc::new(Blocking {
                    inner: Provider::default(),
                    started,
                    release: Mutex::new(gate),
                });
                let worker_host = second.clone();
                let worker_provider = provider.clone();
                let worker = std::thread::spawn(move || {
                    worker_host.enrollment_dispatch(request, worker_provider)
                });
                wait.recv_timeout(std::time::Duration::from_secs(3))
                    .unwrap();
                first
                    .host
                    .configuration_disable(first.binding.source, first.binding.token)
                    .unwrap();
                release.send(()).unwrap();
                assert!(worker.join().unwrap().is_err());
                assert!(settle(&second, request) == EnrollmentProgress::Removed);
                assert!(provider.inner.records.lock().unwrap().is_empty());
            } else {
                let provider = Arc::new(Provider::default());
                second
                    .enrollment_dispatch(request, provider.clone())
                    .unwrap();
                let receipt = second.enrollment_finish(request).unwrap();
                first
                    .host
                    .configuration_disable(first.binding.source, first.binding.token)
                    .unwrap();
                assert!(settle(&second, request) == EnrollmentProgress::Removed);
                assert!(provider.records.lock().unwrap().is_empty());
                let _ = receipt;
            }
            assert!(second.enrollment_finish(request).is_err());
            let _ = first_receipt;
        }
    }
    struct QuickDocument;
    impl VaultDocument for QuickDocument {
        fn authentication_origin(&self) -> AuthenticationOrigin {
            AuthenticationOrigin::QuickUnlock
        }
        fn format_restrictions(&self) -> Vec<ReadOnlyReason> {
            vec![ReadOnlyReason::FormatNotFullyValidated]
        }
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
    }
    type QuickHook = Mutex<Option<Box<dyn FnOnce() + Send>>>;
    #[derive(Default)]
    struct QuickCodec {
        calls: AtomicUsize,
        error: Mutex<Option<CoreError>>,
        hook: QuickHook,
    }
    impl VaultCodec for QuickCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Err(CoreError::UnsupportedFormat)
        }
        fn unlock_with_password_digest(
            &self,
            _: &[u8],
            digest: &[u8],
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.calls.fetch_add(1, Ordering::SeqCst);
            if let Some(hook) = self.hook.lock().unwrap().take() {
                hook();
            }
            if let Some(error) = *self.error.lock().unwrap() {
                return Err(error);
            }
            if digest != [17; 32] {
                return Err(CoreError::AuthenticationFailed);
            }
            Ok(Box::new(QuickDocument))
        }
    }
    #[derive(Default)]
    struct ReadProvider {
        calls: AtomicUsize,
        mode: AtomicU8,
        hook: QuickHook,
        delivery: Mutex<bool>,
    }
    impl QuickUnlockReadProvider for ReadProvider {
        fn read_protected(
            &self,
            _: EnrollmentIntent,
            receive: &mut dyn FnMut(&[u8]) -> Result<(), CoreError>,
        ) -> QuickUnlockReadOutcome {
            self.calls.fetch_add(1, Ordering::SeqCst);
            let mode = self.mode.load(Ordering::SeqCst);
            match mode {
                1 => return QuickUnlockReadOutcome::Cancelled,
                2 => return QuickUnlockReadOutcome::Unavailable,
                3 => return QuickUnlockReadOutcome::Uncertain,
                4 => return QuickUnlockReadOutcome::Foreign,
                5 => return QuickUnlockReadOutcome::Delivered,
                _ => {}
            }
            if mode == 7 {
                let _ = receive(&[17; 31]);
            } else {
                let _ = receive(&[17; 32]);
            }
            if mode == 6 {
                let _ = receive(&[17; 32]);
            }
            if let Some(hook) = self.hook.lock().unwrap().take() {
                hook();
            }
            QuickUnlockReadOutcome::Delivered
        }
        fn publish_if_current(
            &self,
            publish: &mut dyn FnMut() -> Result<SessionToken, CoreError>,
        ) -> Result<SessionToken, CoreError> {
            let canceled = self.delivery.lock().unwrap();
            if *canceled {
                return Err(CoreError::StaleEpoch);
            }
            publish()
        }
    }
    fn enabled_quick_fixture() -> ConfigFixture {
        let f = config_fixture();
        f.host.enrollment_finish(f.request).unwrap();
        f.host.configuration_enable(f.request).unwrap();
        f
    }
    #[test]
    fn configured_quick_source_uses_codec_and_never_grants_reader_writer_or_enrollment() {
        let f = enabled_quick_fixture();
        f.host.lock_sessions().unwrap();
        let codec = QuickCodec::default();
        let read = ReadProvider::default();
        let token = f
            .host
            .unlock_source_quick(&codec, f.binding.source, f.journal.as_ref(), &read)
            .unwrap_or_else(|_| panic!("synthetic quick unlock failed"));
        assert!(codec.calls.load(Ordering::SeqCst) == 1 && read.calls.load(Ordering::SeqCst) == 1);
        let document = f.host.document(token).unwrap();
        let model = document.lock().unwrap();
        assert!(model.authentication_origin() == AuthenticationOrigin::QuickUnlock);
        #[cfg(feature = "local-write")]
        assert!(!model.supports_recovery_save());
        drop(model);
        assert!(
            f.host
                .enrollment_prepare_persistent(
                    EnrollmentBinding { token, ..f.binding },
                    f.stable,
                    1,
                    &Entropy,
                    Arc::new(Journal::default())
                )
                .is_err()
        );
        f.host
            .configuration_disable(f.binding.source, token)
            .unwrap();
    }
    #[test]
    fn quick_read_cancel_unavailable_foreign_and_callback_violations_preserve_configuration() {
        for mode in 1..=7 {
            let f = enabled_quick_fixture();
            let read = ReadProvider::default();
            read.mode.store(mode, Ordering::SeqCst);
            let codec = QuickCodec::default();
            assert!(
                f.host
                    .unlock_source_quick(&codec, f.binding.source, f.journal.as_ref(), &read)
                    .is_err()
            );
            assert!(codec.calls.load(Ordering::SeqCst) == 0);
            assert!(f.owner.is_enabled(f.stable).unwrap());
            let token = f
                .host
                .unlock_source(
                    &Codec {
                        drops: Arc::new(AtomicUsize::new(0)),
                        origin: AuthenticationOrigin::MasterPassword,
                    },
                    f.binding.source,
                    UnlockCredentials {
                        password: Some("synthetic-only"),
                        keyfile: None,
                    },
                )
                .unwrap();
            f.host
                .configuration_disable(f.binding.source, token)
                .unwrap();
        }
    }
    #[test]
    fn quick_kdbx_authentication_failure_disables_but_resource_failure_does_not() {
        for error in [
            CoreError::AuthenticationFailed,
            CoreError::ResourceLimit,
            CoreError::UnsupportedFormat,
        ] {
            let f = enabled_quick_fixture();
            let codec = QuickCodec::default();
            *codec.error.lock().unwrap() = Some(error);
            let result = f.host.unlock_source_quick(
                &codec,
                f.binding.source,
                f.journal.as_ref(),
                &ReadProvider::default(),
            );
            assert!(result.is_err());
            assert!(
                f.owner.is_enabled(f.stable).unwrap() == (error != CoreError::AuthenticationFailed)
            );
            let token = f
                .host
                .unlock_source(
                    &Codec {
                        drops: Arc::new(AtomicUsize::new(0)),
                        origin: AuthenticationOrigin::MasterPassword,
                    },
                    f.binding.source,
                    UnlockCredentials {
                        password: Some("synthetic-only"),
                        keyfile: None,
                    },
                )
                .unwrap();
            f.host
                .configuration_disable(f.binding.source, token)
                .unwrap();
        }
    }
    #[test]
    fn quick_read_and_kdf_late_results_cannot_publish_after_lock_or_config_change() {
        for during_kdf in [false, true] {
            for change_config in [false, true] {
                let f = enabled_quick_fixture();
                let codec = QuickCodec::default();
                let read = ReadProvider::default();
                let host = f.host.clone();
                let binding = f.binding;
                let hook: Box<dyn FnOnce() + Send> = Box::new(move || {
                    if change_config {
                        host.configuration_disable(binding.source, binding.token)
                            .unwrap();
                    } else {
                        host.lock_sessions().unwrap();
                    }
                });
                if during_kdf {
                    *codec.hook.lock().unwrap() = Some(hook);
                } else {
                    *read.hook.lock().unwrap() = Some(hook);
                }
                assert!(
                    f.host
                        .unlock_source_quick(&codec, f.binding.source, f.journal.as_ref(), &read)
                        .is_err()
                );
                assert!(codec.calls.load(Ordering::SeqCst) == if during_kdf { 1 } else { 0 });
                if !change_config {
                    let token = f
                        .host
                        .unlock_source(
                            &Codec {
                                drops: Arc::new(AtomicUsize::new(0)),
                                origin: AuthenticationOrigin::MasterPassword,
                            },
                            f.binding.source,
                            UnlockCredentials {
                                password: Some("synthetic-only"),
                                keyfile: None,
                            },
                        )
                        .unwrap();
                    f.host
                        .configuration_disable(f.binding.source, token)
                        .unwrap();
                }
            }
        }
    }
    struct LoadedJournal(Vec<EnrollmentJournalRecord>);
    impl EnrollmentJournal for LoadedJournal {
        fn persist(
            &self,
            _: EnrollmentJournalRecord,
            _: &EnrollmentJournalPublication<'_>,
        ) -> Result<(), CoreError> {
            Err(CoreError::Conflict)
        }
        fn load(&self) -> Result<Vec<EnrollmentJournalRecord>, CoreError> {
            Ok(self.0.clone())
        }
    }
    #[test]
    fn quick_requires_unique_exact_committed_journal_and_durable_enabled() {
        let f = enabled_quick_fixture();
        let row = f.journal.load().unwrap()[0];
        let read = ReadProvider::default();
        let codec = QuickCodec::default();
        for rows in [vec![], vec![row, row]] {
            assert!(
                f.host
                    .unlock_source_quick(&codec, f.binding.source, &LoadedJournal(rows), &read)
                    .is_err()
            );
        }
        let mut bytes = row.encode();
        bytes[16] ^= 1;
        {
            use sha2::Digest;
            let hash = sha2::Sha256::digest(&bytes[..120]);
            bytes[120..].copy_from_slice(&hash);
        }
        let foreign = EnrollmentJournalRecord::decode(&bytes).unwrap();
        assert!(
            f.host
                .unlock_source_quick(
                    &codec,
                    f.binding.source,
                    &LoadedJournal(vec![foreign]),
                    &read
                )
                .is_err()
        );
        assert!(read.calls.load(Ordering::SeqCst) == 0);
        f.host
            .configuration_disable(f.binding.source, f.binding.token)
            .unwrap();
    }
    #[test]
    fn cold_configured_quick_auth_needs_no_prior_process_receipt_or_primary_session() {
        let f = enabled_quick_fixture();
        let stable = f.stable;
        let store = f.store.clone();
        let journal = f.journal.clone();
        crash_fixture(&f.host, f.request);
        drop(f);
        let owner = EnrollmentConfigurationOwner::load(store).unwrap();
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        host.attach_enrollment_configuration(source, stable, owner.clone())
            .unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic-ciphertext")
            .unwrap();
        let token = host
            .unlock_source_quick(
                &QuickCodec::default(),
                source,
                journal.as_ref(),
                &ReadProvider::default(),
            )
            .unwrap_or_else(|_| panic!("cold synthetic quick unlock failed"));
        assert!(host.session_revision(token).unwrap() == 0);
        host.configuration_disable(source, token).unwrap();
    }
    #[test]
    fn failed_quick_revocation_storage_is_quarantined_without_false_durable_success() {
        let f = enabled_quick_fixture();
        f.store.fault.store(1, Ordering::SeqCst);
        let codec = QuickCodec::default();
        *codec.error.lock().unwrap() = Some(CoreError::AuthenticationFailed);
        assert!(matches!(
            f.host.unlock_source_quick(
                &codec,
                f.binding.source,
                f.journal.as_ref(),
                &ReadProvider::default()
            ),
            Err(QuickUnlockError::AuthenticationFailed(
                QuickUnlockRevocation::PersistenceUncertain
            ))
        ));
        assert!(!f.owner.is_enabled(f.stable).unwrap());
        assert!(f.host.configuration_enable(f.request).is_err());
        let read = ReadProvider::default();
        assert!(
            f.host
                .unlock_source_quick(&codec, f.binding.source, f.journal.as_ref(), &read)
                .is_err()
        );
        assert!(read.calls.load(Ordering::SeqCst) == 0);
        f.store.fault.store(0, Ordering::SeqCst);
        f.host
            .configuration_disable(f.binding.source, f.binding.token)
            .unwrap();
    }
    #[test]
    fn provider_only_cancel_during_kdf_refuses_session_without_host_or_configuration_change() {
        let f = enabled_quick_fixture();
        let read = Arc::new(ReadProvider::default());
        let codec = Arc::new(QuickCodec::default());
        let (started, wait) = mpsc::channel();
        let (release, gate) = mpsc::channel();
        *codec.hook.lock().unwrap() = Some(Box::new(move || {
            started.send(()).unwrap();
            gate.recv().unwrap();
        }));
        let host = f.host.clone();
        let source = f.binding.source;
        let journal = f.journal.clone();
        let worker_read = read.clone();
        let worker_codec = codec.clone();
        let before = f.host.state().unwrap().sessions.len();
        let generation = f.host.state().unwrap().generation;
        let worker = std::thread::spawn(move || {
            host.unlock_source_quick(
                worker_codec.as_ref(),
                source,
                journal.as_ref(),
                worker_read.as_ref(),
            )
        });
        wait.recv_timeout(std::time::Duration::from_secs(3))
            .unwrap();
        *read.delivery.lock().unwrap() = true;
        assert!(f.owner.is_enabled(f.stable).unwrap());
        assert!(f.host.state().unwrap().generation == generation);
        release.send(()).unwrap();
        assert!(worker.join().unwrap().is_err());
        assert!(f.host.state().unwrap().sessions.len() == before);
        assert!(codec.calls.load(Ordering::SeqCst) == 1);
        f.host
            .configuration_disable(f.binding.source, f.binding.token)
            .unwrap();
    }
    struct BadDelivery {
        mode: u8,
        read: ReadProvider,
    }
    impl QuickUnlockReadProvider for BadDelivery {
        fn read_protected(
            &self,
            intent: EnrollmentIntent,
            receive: &mut dyn FnMut(&[u8]) -> Result<(), CoreError>,
        ) -> QuickUnlockReadOutcome {
            self.read.read_protected(intent, receive)
        }
        fn publish_if_current(
            &self,
            publish: &mut dyn FnMut() -> Result<SessionToken, CoreError>,
        ) -> Result<SessionToken, CoreError> {
            match self.mode {
                0 => Ok(SessionToken {
                    handle: 0,
                    epoch: 0,
                }),
                1 => {
                    let token = publish()?;
                    let _ = publish();
                    Ok(token)
                }
                2 => {
                    let _ = publish()?;
                    Err(CoreError::Conflict)
                }
                _ => {
                    let _ = publish()?;
                    panic!("synthetic publication failure")
                }
            }
        }
    }
    #[test]
    fn invalid_delivery_receipts_reclaim_only_this_publication_token() {
        for mode in 0..4 {
            let f = enabled_quick_fixture();
            let before = f.host.state().unwrap().sessions.len();
            assert!(
                f.host
                    .unlock_source_quick(
                        &QuickCodec::default(),
                        f.binding.source,
                        f.journal.as_ref(),
                        &BadDelivery {
                            mode,
                            read: ReadProvider::default()
                        }
                    )
                    .is_err()
            );
            assert!(f.host.state().unwrap().sessions.len() == before);
            assert!(f.host.session_revision(f.binding.token).is_ok());
            assert!(f.owner.is_enabled(f.stable).unwrap());
            f.host
                .configuration_disable(f.binding.source, f.binding.token)
                .unwrap();
        }
    }
    #[test]
    fn hot_cached_enabled_cannot_unlock_after_independent_store_disabled() {
        let f = enabled_quick_fixture();
        let codec = QuickCodec::default();
        let read = ReadProvider::default();
        let expected = f.owner.current(f.stable).unwrap().unwrap();
        let store = f.store.clone();
        let stable = f.stable;
        *codec.hook.lock().unwrap() = Some(Box::new(move || {
            store.rows.lock().unwrap().insert(
                stable.bytes(),
                EnrollmentConfigurationRecord::disabled(
                    stable,
                    expected.epoch() + 1,
                    expected.credential_version() + 1,
                )
                .unwrap(),
            );
        }));
        let before = f.host.state().unwrap().sessions.len();
        assert!(matches!(
            f.host
                .unlock_source_quick(&codec, f.binding.source, f.journal.as_ref(), &read),
            Err(QuickUnlockError::Core(CoreError::Conflict))
        ));
        assert!(codec.calls.load(Ordering::SeqCst) == 1 && read.calls.load(Ordering::SeqCst) == 1);
        assert!(f.owner.is_enabled(f.stable).unwrap()); // Deliberately stale cache.
        assert!(f.host.state().unwrap().sessions.len() == before);
        assert!(f.store.exact_calls.load(Ordering::SeqCst) == 1);
        // Internal fixture teardown restores the disk solely to drive normal
        // authenticated disable; no production cache-reset bypass is exported.
        f.store
            .rows
            .lock()
            .unwrap()
            .insert(f.stable.bytes(), expected);
        f.host
            .configuration_disable(f.binding.source, f.binding.token)
            .unwrap();
    }
    #[test]
    fn malformed_or_lost_exact_current_receipts_close_only_the_new_token() {
        for fault in 1..=6 {
            let f = enabled_quick_fixture();
            f.store.exact_fault.store(fault, Ordering::SeqCst);
            let before = f.host.state().unwrap().sessions.len();
            assert!(
                f.host
                    .unlock_source_quick(
                        &QuickCodec::default(),
                        f.binding.source,
                        f.journal.as_ref(),
                        &ReadProvider::default()
                    )
                    .is_err()
            );
            assert!(f.host.state().unwrap().sessions.len() == before);
            assert!(f.host.session_revision(f.binding.token).is_ok());
            assert!(f.owner.is_enabled(f.stable).unwrap());
            f.host
                .configuration_disable(f.binding.source, f.binding.token)
                .unwrap();
        }
    }
    struct LoadOnlyConfiguration(Arc<ConfigStore>);
    impl EnrollmentConfigurationStore for LoadOnlyConfiguration {
        fn load(&self) -> Result<Vec<EnrollmentConfigurationRecord>, CoreError> {
            self.0.load()
        }
        fn persist(
            &self,
            expected: Option<EnrollmentConfigurationRecord>,
            next: EnrollmentConfigurationRecord,
            publication: &EnrollmentConfigurationPublication<'_>,
        ) -> Result<(), CoreError> {
            self.0.persist(expected, next, publication)
        }
    }
    #[test]
    fn store_without_exact_current_capability_fails_closed_after_real_auth_flow() {
        let f = enabled_quick_fixture();
        let stable = f.stable;
        let store = f.store.clone();
        let journal = f.journal.clone();
        drop(f);
        let owner =
            EnrollmentConfigurationOwner::load(Arc::new(LoadOnlyConfiguration(store))).unwrap();
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        host.attach_enrollment_configuration(source, stable, owner)
            .unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic-ciphertext")
            .unwrap();
        let codec = QuickCodec::default();
        assert!(matches!(
            host.unlock_source_quick(&codec, source, journal.as_ref(), &ReadProvider::default()),
            Err(QuickUnlockError::Core(CoreError::UnsupportedFormat))
        ));
        assert!(
            codec.calls.load(Ordering::SeqCst) == 1 && host.state().unwrap().sessions.is_empty()
        );
        let token = host
            .unlock_source(
                &Codec {
                    drops: Arc::new(AtomicUsize::new(0)),
                    origin: AuthenticationOrigin::MasterPassword,
                },
                source,
                UnlockCredentials {
                    password: Some("synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        host.configuration_disable(source, token).unwrap();
    }
    #[test]
    fn enrollment_eligibility_is_primary_current_and_one_shot_not_a_ui_boolean() {
        let f = config_fixture();
        let bound = f.binding;
        assert!(!f.host.enrollment_eligible(bound).unwrap());
        // This fixture has consumed its material preparing the request; fresh
        // primary auth is independently eligible while a quick document is not.
        let (host, binding, _) = journal_setup();
        assert!(host.enrollment_eligible(binding).unwrap());
        let request = persistent(&host, binding, Arc::new(Journal::default()));
        assert!(!host.enrollment_eligible(binding).unwrap());
        host.enrollment_cancel(request).unwrap();
        f.host
            .enrollment_abort_owned(f.request, f.owner.clone())
            .unwrap();
    }
    struct CancellableConfiguration {
        inner: Provider,
        canceled: AtomicBool,
    }
    impl EnrollmentProvider for CancellableConfiguration {
        fn store_and_verify(
            &self,
            r: EnrollmentRecord,
            m: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.inner.store_and_verify(r, m)
        }
        fn remove(&self, r: EnrollmentRecord) -> EnrollmentCleanupOutcome {
            self.inner.remove(r)
        }
        fn store_and_verify_persistent(
            &self,
            i: EnrollmentIntent,
            m: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.inner.store_and_verify_persistent(i, m)
        }
        fn remove_persistent(&self, i: EnrollmentIntent) -> EnrollmentCleanupOutcome {
            self.inner.remove_persistent(i)
        }
        fn publish_configuration_if_current(
            &self,
            publish: &mut dyn FnMut() -> Result<(), CoreError>,
        ) -> Result<(), CoreError> {
            if self.canceled.load(Ordering::SeqCst) {
                Err(CoreError::StaleEpoch)
            } else {
                publish()
            }
        }
    }
    #[test]
    fn canceled_delivery_after_finish_never_enables_and_exact_abort_compensates_enabled_tail() {
        for after_enable in [false, true] {
            let (host, binding, _) = journal_setup();
            let stable = configuration::stable_for_test(&host, binding.source);
            let owner = configuration::owner_for_test(&host, binding.source);
            let provider = Arc::new(CancellableConfiguration {
                inner: Provider::default(),
                canceled: AtomicBool::new(false),
            });
            let request = persistent(&host, binding, Arc::new(Journal::default()));
            host.enrollment_dispatch(request, provider.clone()).unwrap();
            host.enrollment_finish(request).unwrap();
            if after_enable {
                host.configuration_enable(request).unwrap();
                assert!(owner.is_enabled(stable).unwrap());
            }
            provider.canceled.store(true, Ordering::SeqCst);
            if !after_enable {
                assert!(host.configuration_enable(request).is_err());
                assert!(!owner.is_enabled(stable).unwrap());
            }
            host.enrollment_abort_owned(request, owner.clone()).unwrap();
            assert!(!owner.is_enabled(stable).unwrap());
            assert!(settle(&host, request) == EnrollmentProgress::Removed);
            assert!(provider.inner.records.lock().unwrap().is_empty());
        }
    }
    struct DelayedCleanup {
        inner: Provider,
        started: mpsc::Sender<()>,
        release: Mutex<mpsc::Receiver<()>>,
    }
    impl EnrollmentProvider for DelayedCleanup {
        fn store_and_verify(
            &self,
            r: EnrollmentRecord,
            m: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.inner.store_and_verify(r, m)
        }
        fn remove(&self, r: EnrollmentRecord) -> EnrollmentCleanupOutcome {
            self.started.send(()).unwrap();
            self.release.lock().unwrap().recv().unwrap();
            self.inner.remove(r)
        }
        fn store_and_verify_persistent(
            &self,
            i: EnrollmentIntent,
            m: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            self.inner.store_and_verify_persistent(i, m)
        }
        fn remove_persistent(&self, i: EnrollmentIntent) -> EnrollmentCleanupOutcome {
            self.remove(i.record())
        }
    }
    #[test]
    fn revoked_old_cleanup_debt_does_not_occupy_new_authenticated_generation() {
        let (host, binding, _) = journal_setup();
        let stable = configuration::stable_for_test(&host, binding.source);
        let journal = Arc::new(Journal::default());
        let (started, wait) = mpsc::channel();
        let (release, gate) = mpsc::channel();
        let provider = Arc::new(DelayedCleanup {
            inner: Provider::default(),
            started,
            release: Mutex::new(gate),
        });
        let old = persistent(&host, binding, journal.clone());
        host.enrollment_dispatch(old, provider).unwrap();
        host.enrollment_finish(old).unwrap();
        host.configuration_enable(old).unwrap();
        host.configuration_disable(binding.source, binding.token)
            .unwrap();
        wait.recv_timeout(std::time::Duration::from_secs(3))
            .unwrap();
        assert!(host.enrollment_progress(old).unwrap() == EnrollmentProgress::CleanupRunning);
        let token = host
            .unlock_source(
                &Codec {
                    drops: Arc::new(AtomicUsize::new(0)),
                    origin: AuthenticationOrigin::MasterPassword,
                },
                binding.source,
                UnlockCredentials {
                    password: Some("synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        let new = host
            .enrollment_prepare_persistent(
                EnrollmentBinding { token, ..binding },
                stable,
                2,
                &Entropy,
                journal,
            )
            .expect("fresh generation is not blocked by revoked cleanup");
        assert!(new != old);
        assert!(host.enrollment_progress(old).unwrap() == EnrollmentProgress::CleanupRunning);
        release.send(()).unwrap();
        assert!(settle(&host, old) == EnrollmentProgress::Removed);
        host.enrollment_cancel(new).unwrap();
    }
}
