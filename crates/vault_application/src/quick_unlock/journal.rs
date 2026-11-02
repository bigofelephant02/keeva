//! Fixed bounded metadata only. Never contains authentication material or epochs.
use super::*;
use sha2::{Digest, Sha256};
pub const JOURNAL_RECORD_BYTES: usize = 152;
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EnrollmentSourceIdentity([u8; 32]);
impl EnrollmentSourceIdentity {
    pub fn new(bytes: [u8; 32]) -> Result<Self, CoreError> {
        if bytes == [0; 32] {
            return Err(CoreError::InvalidArgument);
        }
        Ok(Self(bytes))
    }
    pub fn bytes(self) -> [u8; 32] {
        self.0
    }
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EnrollmentIntent {
    pub(super) source: EnrollmentSourceIdentity,
    pub(super) record: EnrollmentRecord,
    pub(super) ownership: [u8; 32],
    pub(super) credential_version: u64,
}
impl EnrollmentIntent {
    pub fn source(self) -> EnrollmentSourceIdentity {
        self.source
    }
    pub fn record(self) -> EnrollmentRecord {
        self.record
    }
    pub fn ownership(self) -> [u8; 32] {
        self.ownership
    }
    pub fn credential_version(self) -> u64 {
        self.credential_version
    }
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EnrollmentJournalPhase {
    Intent,
    Committed,
    Retired,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EnrollmentJournalRecord {
    intent: EnrollmentIntent,
    phase: EnrollmentJournalPhase,
}
impl EnrollmentJournalRecord {
    pub fn intent(self) -> EnrollmentIntent {
        self.intent
    }
    pub fn phase(self) -> EnrollmentJournalPhase {
        self.phase
    }
    pub fn encode(self) -> [u8; JOURNAL_RECORD_BYTES] {
        let mut bytes = [0; JOURNAL_RECORD_BYTES];
        bytes[..8].copy_from_slice(b"KLENRL01");
        bytes[8] = match self.phase {
            EnrollmentJournalPhase::Intent => 1,
            EnrollmentJournalPhase::Committed => 2,
            EnrollmentJournalPhase::Retired => 3,
        };
        bytes[16..48].copy_from_slice(&self.intent.source.0);
        bytes[48..80].copy_from_slice(&self.intent.record.0);
        bytes[80..112].copy_from_slice(&self.intent.ownership);
        bytes[112..120].copy_from_slice(&self.intent.credential_version.to_le_bytes());
        let hash = Sha256::digest(&bytes[..120]);
        bytes[120..].copy_from_slice(&hash);
        bytes
    }
    pub fn decode(bytes: &[u8]) -> Result<Self, CoreError> {
        if bytes.len() != JOURNAL_RECORD_BYTES
            || &bytes[..8] != b"KLENRL01"
            || bytes[9..16] != [0; 7]
            || Sha256::digest(&bytes[..120])[..] != bytes[120..]
        {
            return Err(CoreError::InvalidArgument);
        }
        let phase = match bytes[8] {
            1 => EnrollmentJournalPhase::Intent,
            2 => EnrollmentJournalPhase::Committed,
            3 => EnrollmentJournalPhase::Retired,
            _ => return Err(CoreError::InvalidArgument),
        };
        let source = EnrollmentSourceIdentity::new(
            bytes[16..48]
                .try_into()
                .map_err(|_| CoreError::InvalidArgument)?,
        )?;
        let record = EnrollmentRecord(
            bytes[48..80]
                .try_into()
                .map_err(|_| CoreError::InvalidArgument)?,
        );
        let ownership = bytes[80..112]
            .try_into()
            .map_err(|_| CoreError::InvalidArgument)?;
        let credential_version = u64::from_le_bytes(
            bytes[112..120]
                .try_into()
                .map_err(|_| CoreError::InvalidArgument)?,
        );
        if record.0 == [0; 32] || ownership == [0; 32] || credential_version == 0 {
            return Err(CoreError::InvalidArgument);
        }
        Ok(Self {
            intent: EnrollmentIntent {
                source,
                record,
                ownership,
                credential_version,
            },
            phase,
        })
    }
}
/// Private-directory adapter: bounded read, checked/fsynced replacement prepared
/// outside publication; only the final sealed namespace operation inside it.
/// Persist must durably verify exact bytes before success; no overwrite of a
/// different currently present intent or phase regression is permitted. Core
/// supplies fresh random locators; an unlinked tombstone cannot prove history.
pub trait EnrollmentJournal: Send + Sync {
    fn persist(
        &self,
        record: EnrollmentJournalRecord,
        publication: &EnrollmentJournalPublication<'_>,
    ) -> Result<(), CoreError>;
    fn load(&self) -> Result<Vec<EnrollmentJournalRecord>, CoreError>;
}
pub struct EnrollmentJournalPublication<'a> {
    host: Option<&'a CoreHost>,
    entry: Arc<Entry>,
    target: EnrollmentJournalPhase,
    used: AtomicBool,
    published: AtomicBool,
}
impl EnrollmentJournalPublication<'_> {
    /// Synchronous sealed rename only: no reads, hashes, sync, provider or reentry.
    pub fn publish<T>(
        &self,
        operation: impl FnOnce() -> Result<T, CoreError>,
    ) -> Result<T, CoreError> {
        let host = self
            .host
            .map(|h| h.state.lock().map_err(|_| CoreError::Internal))
            .transpose()?;
        let mut pending = self.entry.state.lock().map_err(|_| CoreError::Internal)?;
        let live = host.as_ref().is_some_and(|state| valid(state, &self.entry))
            && !self.entry.revoked.load(Ordering::SeqCst);
        let allowed = match self.target {
            EnrollmentJournalPhase::Intent => live && pending.phase == EnrollmentProgress::Running,
            EnrollmentJournalPhase::Committed => {
                (live && pending.phase == EnrollmentProgress::Verified)
                    || pending.phase == EnrollmentProgress::Transferred
            }
            EnrollmentJournalPhase::Retired => {
                self.entry.revoked.load(Ordering::SeqCst)
                    && pending.phase == EnrollmentProgress::CleanupRunning
            }
        };
        if !allowed {
            return Err(CoreError::StaleEpoch);
        }
        if self.used.swap(true, Ordering::SeqCst) {
            return Err(CoreError::Conflict);
        }
        let result = operation()?;
        match self.target {
            EnrollmentJournalPhase::Intent => pending.intent_published = true,
            EnrollmentJournalPhase::Committed => {
                pending.phase = EnrollmentProgress::Transferred;
                pending.material.take();
            }
            EnrollmentJournalPhase::Retired => pending.retired_published = true,
        }
        self.published.store(true, Ordering::SeqCst);
        Ok(result)
    }
}
pub(super) struct Persistent {
    pub(super) intent: EnrollmentIntent,
    pub(super) journal: Arc<dyn EnrollmentJournal>,
}
pub(super) struct Setup {
    pub(super) source: EnrollmentSourceIdentity,
    pub(super) credential_version: u64,
    pub(super) journal: Arc<dyn EnrollmentJournal>,
}
pub(super) fn persist(
    entry: &Arc<Entry>,
    host: Option<&CoreHost>,
    target: EnrollmentJournalPhase,
) -> Result<(), CoreError> {
    let Some(persistent) = &entry.persistent else {
        return Ok(());
    };
    let publication = EnrollmentJournalPublication {
        host,
        entry: entry.clone(),
        target,
        used: AtomicBool::new(false),
        published: AtomicBool::new(false),
    };
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        persistent.journal.persist(
            EnrollmentJournalRecord {
                intent: persistent.intent,
                phase: target,
            },
            &publication,
        )
    }))
    .map_err(|_| CoreError::Internal)??;
    if !publication.published.load(Ordering::SeqCst) {
        return Err(CoreError::Conflict);
    }
    if target == EnrollmentJournalPhase::Retired
        && !entry
            .state
            .lock()
            .map_err(|_| CoreError::Internal)?
            .retired_published
    {
        return Err(CoreError::Conflict);
    }
    if target == EnrollmentJournalPhase::Committed {
        let mut pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
        if pending.phase != EnrollmentProgress::Transferred || entry.revoked.load(Ordering::SeqCst)
        {
            return Err(CoreError::StaleEpoch);
        }
        pending.commit_durable = true;
    }
    Ok(())
}

/// Cold metadata never authorizes a current source/session or returns material.
/// Committed rows are durable transfer decisions, not fresh biometric/KDBX auth.
#[derive(Clone)]
pub struct RecoveredEnrollment {
    pub(super) entry: Arc<Entry>,
}
impl RecoveredEnrollment {
    pub fn intent(&self) -> EnrollmentIntent {
        self.entry
            .persistent
            .as_ref()
            .expect("cold journal entry")
            .intent
    }
    pub fn journal_phase(&self) -> EnrollmentJournalPhase {
        if self
            .entry
            .state
            .lock()
            .is_ok_and(|s| s.phase == EnrollmentProgress::Transferred)
        {
            EnrollmentJournalPhase::Committed
        } else {
            EnrollmentJournalPhase::Intent
        }
    }
    pub fn progress(&self) -> Result<EnrollmentProgress, CoreError> {
        Ok(self
            .entry
            .state
            .lock()
            .map_err(|_| CoreError::Internal)?
            .phase)
    }
    /// Pending rows only. Committed rows require the separate durable
    /// configuration retirement proof; this retry alone never retires them.
    pub fn retry_cleanup(&self) -> Result<EnrollmentProgress, CoreError> {
        cleanup(&self.entry);
        self.progress()
    }
}
/// Only Core-owned cold entries can acquire this retirement proof. The trusted
/// store must hold its configuration lock and prove non-active ownership before
/// calling retire; this operation performs no OS calls or filesystem work.
pub struct EnrollmentRetirementPublication<'a> {
    recovered: &'a RecoveredEnrollment,
    used: AtomicBool,
    retired: AtomicBool,
    invalid: AtomicBool,
    thread: std::thread::ThreadId,
}
impl EnrollmentRetirementPublication<'_> {
    pub fn retire(&self) -> Result<(), CoreError> {
        if std::thread::current().id() != self.thread
            || self.used.swap(true, Ordering::SeqCst)
            || self.recovered.entry.binding.source != 0
        {
            self.invalid.store(true, Ordering::SeqCst);
            return Err(CoreError::Conflict);
        }
        let mut state = self
            .recovered
            .entry
            .state
            .lock()
            .map_err(|_| CoreError::Internal)?;
        if state.phase == EnrollmentProgress::Transferred {
            state.phase = EnrollmentProgress::Verified;
        }
        self.recovered.entry.revoked.store(true, Ordering::SeqCst);
        self.retired.store(true, Ordering::SeqCst);
        Ok(())
    }
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ColdEnrollmentDisposition {
    ExistingLive,
    Preserved,
    RetirementPrepared,
}
impl RecoveredEnrollment {
    /// Marks exact cleanup responsibility only. The caller schedules retry_cleanup
    /// after all bounded admission work, outside configuration/registry locks.
    pub fn prepare_retirement(
        &self,
        store: &dyn EnrollmentConfigurationStore,
    ) -> Result<ColdEnrollmentDisposition, CoreError> {
        if self.entry.binding.source != 0 {
            return Ok(ColdEnrollmentDisposition::ExistingLive);
        }
        let publication = EnrollmentRetirementPublication {
            recovered: self,
            used: AtomicBool::new(false),
            retired: AtomicBool::new(false),
            invalid: AtomicBool::new(false),
            thread: std::thread::current().id(),
        };
        store.with_non_active_enrollment(self.intent(), &publication)?;
        if !publication.retired.load(Ordering::SeqCst) || publication.invalid.load(Ordering::SeqCst)
        {
            return Err(CoreError::Conflict);
        }
        Ok(ColdEnrollmentDisposition::RetirementPrepared)
    }
}
impl EnrollmentConfigurationOwner {
    /// Reconcile cold metadata using disk evidence, never the owner's UI cache.
    /// This cannot import Enabled or create a session. A missing/old inactive
    /// config first acquires a durable generation fence before OS retirement.
    pub fn prepare_cold_enrollment(
        self: &Arc<Self>,
        recovered: &RecoveredEnrollment,
    ) -> Result<ColdEnrollmentDisposition, CoreError> {
        if recovered.entry.binding.source != 0 {
            return Ok(ColdEnrollmentDisposition::ExistingLive);
        }
        let store = self.store_for_cold();
        let rows = store.load()?;
        if rows.len() > MAX_RECORDS {
            return Err(CoreError::ResourceLimit);
        }
        let mut seen = std::collections::BTreeSet::new();
        let mut current = None;
        for row in rows {
            let row = EnrollmentConfigurationRecord::decode(&row.encode())?;
            if !seen.insert(row.source().bytes()) {
                return Err(CoreError::Conflict);
            }
            if row.source() == recovered.intent().source() {
                current = Some(row);
            }
        }
        let intent = recovered.intent();
        if current.is_some_and(|row| {
            row.phase() == EnrollmentConfigurationPhase::Enabled
                && row.record() == Some(intent.record())
                && row.ownership() == Some(intent.ownership())
                && row.credential_version() == intent.credential_version()
        }) {
            return Ok(ColdEnrollmentDisposition::Preserved);
        }
        let needs_fence = current.is_none_or(|row| match row.phase() {
            EnrollmentConfigurationPhase::Enabled => false,
            EnrollmentConfigurationPhase::Disabled => {
                row.credential_version() <= intent.credential_version()
            }
            EnrollmentConfigurationPhase::RevocationPending => {
                row.credential_version()
                    .max(row.pending_version().unwrap_or(0))
                    <= intent.credential_version()
            }
        });
        if needs_fence {
            self.fence_inactive(intent.source(), intent.credential_version())?;
        }
        recovered.prepare_retirement(store.as_ref())
    }
}

/// Validates the whole bounded set before any provider operation. Intent rows
/// rebuild precise cleanup debts; committed rows rebuild ownership anchors only.
/// No stored process token, epoch, password or material can be imported.
pub fn recover_enrollment_journal(
    journal: Arc<dyn EnrollmentJournal>,
    provider: Arc<dyn EnrollmentProvider>,
) -> Result<Vec<RecoveredEnrollment>, CoreError> {
    let loaded = journal.load()?;
    if loaded.len() > MAX_RECORDS {
        return Err(CoreError::ResourceLimit);
    }
    let mut seen = std::collections::BTreeSet::new();
    let mut active = Vec::new();
    for row in loaded {
        let row = EnrollmentJournalRecord::decode(&row.encode())?;
        if !seen.insert(row.intent.record.0) {
            return Err(CoreError::Conflict);
        }
        if row.phase != EnrollmentJournalPhase::Retired {
            active.push(row);
        }
    }
    let mut registry = records().lock().map_err(|_| CoreError::Internal)?;
    let mut new_count = 0usize;
    for row in &active {
        if let Some(existing) = registry.values().find(|e| e.record == row.intent.record) {
            if existing
                .persistent
                .as_ref()
                .is_none_or(|p| p.intent != row.intent)
            {
                return Err(CoreError::Conflict);
            }
        } else {
            new_count += 1;
        }
    }
    if registry
        .len()
        .checked_add(new_count)
        .is_none_or(|n| n > MAX_RECORDS)
    {
        return Err(CoreError::ResourceLimit);
    }
    let mut recovered = Vec::with_capacity(active.len());
    for row in active {
        if let Some(existing) = registry.values().find(|e| e.record == row.intent.record) {
            recovered.push(RecoveredEnrollment {
                entry: existing.clone(),
            });
            continue;
        }
        let request = allocate_handle()?;
        let committed = row.phase == EnrollmentJournalPhase::Committed;
        let entry = Arc::new(Entry {
            request,
            record: row.intent.record,
            persistent: Some(Persistent {
                intent: row.intent,
                journal: journal.clone(),
            }),
            binding: EnrollmentBinding {
                source: 0,
                token: SessionToken {
                    handle: 0,
                    epoch: 0,
                },
                revision: 0,
            },
            generation: 0,
            source_epoch: 0,
            document: Weak::new(),
            revoked: AtomicBool::new(!committed),
            state: Mutex::new(State {
                material: None,
                provider: Some(provider.clone()),
                may_own: true,
                intent_published: true,
                retired_published: false,
                commit_durable: committed,
                phase: if committed {
                    EnrollmentProgress::Transferred
                } else {
                    EnrollmentProgress::CleanupRequired
                },
            }),
        });
        registry.insert(request, entry.clone());
        recovered.push(RecoveredEnrollment { entry });
    }
    Ok(recovered)
}
