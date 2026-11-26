//! Stable-source configuration authority. Versions are independent non-secret
//! counters; never password-derived verifiers. No second vault save transaction.
use super::*;
use sha2::{Digest, Sha256};
pub const CONFIGURATION_RECORD_BYTES: usize = 168;
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EnrollmentConfigurationPhase {
    Disabled,
    Enabled,
    RevocationPending,
}
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EnrollmentConfigurationRecord {
    source: EnrollmentSourceIdentity,
    phase: EnrollmentConfigurationPhase,
    epoch: u64,
    version: u64,
    pending: u64,
    record: [u8; 32],
    ownership: [u8; 32],
}
impl EnrollmentConfigurationRecord {
    pub fn disabled(
        source: EnrollmentSourceIdentity,
        epoch: u64,
        credential_version: u64,
    ) -> Result<Self, CoreError> {
        if epoch == 0 || credential_version == 0 {
            return Err(CoreError::InvalidArgument);
        }
        Ok(Self {
            source,
            phase: EnrollmentConfigurationPhase::Disabled,
            epoch,
            version: credential_version,
            pending: 0,
            record: [0; 32],
            ownership: [0; 32],
        })
    }
    pub fn source(self) -> EnrollmentSourceIdentity {
        self.source
    }
    pub fn phase(self) -> EnrollmentConfigurationPhase {
        self.phase
    }
    pub fn epoch(self) -> u64 {
        self.epoch
    }
    pub fn credential_version(self) -> u64 {
        self.version
    }
    pub fn pending_version(self) -> Option<u64> {
        (self.pending != 0).then_some(self.pending)
    }
    pub fn record(self) -> Option<EnrollmentRecord> {
        (self.record != [0; 32]).then_some(EnrollmentRecord(self.record))
    }
    pub fn ownership(self) -> Option<[u8; 32]> {
        (self.ownership != [0; 32]).then_some(self.ownership)
    }
    pub fn encode(self) -> [u8; CONFIGURATION_RECORD_BYTES] {
        let mut bytes = [0; CONFIGURATION_RECORD_BYTES];
        bytes[..8].copy_from_slice(b"KLCONF01");
        bytes[8] = match self.phase {
            EnrollmentConfigurationPhase::Disabled => 1,
            EnrollmentConfigurationPhase::Enabled => 2,
            EnrollmentConfigurationPhase::RevocationPending => 3,
        };
        bytes[16..24].copy_from_slice(&self.epoch.to_le_bytes());
        bytes[24..32].copy_from_slice(&self.version.to_le_bytes());
        bytes[32..40].copy_from_slice(&self.pending.to_le_bytes());
        bytes[40..72].copy_from_slice(&self.source.bytes());
        bytes[72..104].copy_from_slice(&self.record);
        bytes[104..136].copy_from_slice(&self.ownership);
        let hash = Sha256::digest(&bytes[..136]);
        bytes[136..].copy_from_slice(&hash);
        bytes
    }
    pub fn decode(bytes: &[u8]) -> Result<Self, CoreError> {
        if bytes.len() != CONFIGURATION_RECORD_BYTES
            || &bytes[..8] != b"KLCONF01"
            || bytes[9..16] != [0; 7]
            || Sha256::digest(&bytes[..136])[..] != bytes[136..]
        {
            return Err(CoreError::InvalidArgument);
        }
        let n = |offset| -> Result<u64, CoreError> {
            Ok(u64::from_le_bytes(
                bytes[offset..offset + 8]
                    .try_into()
                    .map_err(|_| CoreError::InvalidArgument)?,
            ))
        };
        let phase = match bytes[8] {
            1 => EnrollmentConfigurationPhase::Disabled,
            2 => EnrollmentConfigurationPhase::Enabled,
            3 => EnrollmentConfigurationPhase::RevocationPending,
            _ => return Err(CoreError::InvalidArgument),
        };
        let row = Self {
            phase,
            epoch: n(16)?,
            version: n(24)?,
            pending: n(32)?,
            source: EnrollmentSourceIdentity::new(
                bytes[40..72]
                    .try_into()
                    .map_err(|_| CoreError::InvalidArgument)?,
            )?,
            record: bytes[72..104]
                .try_into()
                .map_err(|_| CoreError::InvalidArgument)?,
            ownership: bytes[104..136]
                .try_into()
                .map_err(|_| CoreError::InvalidArgument)?,
        };
        if row.epoch == 0
            || row.version == 0
            || (row.record == [0; 32]) != (row.ownership == [0; 32])
            || match phase {
                EnrollmentConfigurationPhase::Disabled => row.record != [0; 32] || row.pending != 0,
                EnrollmentConfigurationPhase::Enabled => row.record == [0; 32] || row.pending != 0,
                EnrollmentConfigurationPhase::RevocationPending => row.pending <= row.version,
            }
        {
            return Err(CoreError::InvalidArgument);
        }
        Ok(row)
    }
}
/// Exact per-source CAS. Prepare/check/sync outside publication; the publication
/// closure performs only a synchronous sealed namespace mutation.
pub trait EnrollmentConfigurationStore: Send + Sync {
    fn with_non_active_enrollment(
        &self,
        _intent: EnrollmentIntent,
        _publication: &EnrollmentRetirementPublication<'_>,
    ) -> Result<(), CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    /// Acquire a scoped filesystem lock, verify the complete expected durable
    /// row, then call publication once while holding that same lock. Do not hold
    /// any Core lock during disk preparation, and never hold this FS lock across
    /// platform authentication or KDF. A load-only adapter must fail closed.
    fn with_exact_current(
        &self,
        _expected: EnrollmentConfigurationRecord,
        _publication: &QuickUnlockConfigurationPublication<'_>,
    ) -> Result<SessionToken, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn load(&self) -> Result<Vec<EnrollmentConfigurationRecord>, CoreError>;
    fn persist(
        &self,
        expected: Option<EnrollmentConfigurationRecord>,
        next: EnrollmentConfigurationRecord,
        publication: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError>;
}
pub struct EnrollmentConfigurationOwner {
    store: Arc<dyn EnrollmentConfigurationStore>,
    rows: Mutex<BTreeMap<[u8; 32], EnrollmentConfigurationRecord>>,
    credential_busy: Mutex<std::collections::BTreeSet<[u8; 32]>>,
    durable: Mutex<BTreeMap<[u8; 32], EnrollmentConfigurationRecord>>,
    rejected: Mutex<BTreeMap<[u8; 32], [u8; 32]>>,
}
impl EnrollmentConfigurationOwner {
    pub fn load(store: Arc<dyn EnrollmentConfigurationStore>) -> Result<Arc<Self>, CoreError> {
        let loaded = store.load()?;
        if loaded.len() > MAX_RECORDS {
            return Err(CoreError::ResourceLimit);
        }
        let mut rows = BTreeMap::new();
        for row in loaded {
            let row = EnrollmentConfigurationRecord::decode(&row.encode())?;
            if rows.insert(row.source.bytes(), row).is_some() {
                return Err(CoreError::Conflict);
            }
        }
        Ok(Arc::new(Self {
            store,
            durable: Mutex::new(rows.clone()),
            rows: Mutex::new(rows),
            credential_busy: Mutex::default(),
            rejected: Mutex::default(),
        }))
    }
    pub(super) fn store_for_cold(&self) -> Arc<dyn EnrollmentConfigurationStore> {
        self.store.clone()
    }
    /// Trusted app-private cold admission can only fence off inactive metadata.
    /// The store CAS proves actual absence/non-Enabled at namespace publication;
    /// a concurrent or cached Enabled row can never be overwritten blindly.
    pub fn fence_inactive(
        self: &Arc<Self>,
        source: EnrollmentSourceIdentity,
        minimum_version: u64,
    ) -> Result<EnrollmentConfigurationRecord, CoreError> {
        let loaded = self.store.load()?;
        if loaded.len() > MAX_RECORDS {
            return Err(CoreError::ResourceLimit);
        }
        let mut seen = std::collections::BTreeSet::new();
        let mut expected = None;
        for row in loaded {
            let row = EnrollmentConfigurationRecord::decode(&row.encode())?;
            if !seen.insert(row.source.bytes()) {
                return Err(CoreError::Conflict);
            }
            if row.source == source {
                expected = Some(row);
            }
        }
        if expected.is_some_and(|row| row.phase == EnrollmentConfigurationPhase::Enabled) {
            return Err(CoreError::Conflict);
        }
        if let Some(row) = expected
            && row.phase == EnrollmentConfigurationPhase::Disabled
            && row.version > minimum_version
        {
            self.refresh()?;
            return Ok(row);
        }
        let cached = self.current(source)?;
        let version = minimum_version
            .max(expected.map_or(0, |r| r.version.max(r.pending)))
            .max(cached.map_or(0, |r| r.version.max(r.pending)))
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        let epoch = expected
            .map_or(0, |r| r.epoch)
            .max(cached.map_or(0, |r| r.epoch))
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        let next = EnrollmentConfigurationRecord::disabled(source, epoch, version)?;
        publish(self.clone(), expected, next, Gate::ColdFence)?;
        Ok(next)
    }
    /// Authoritative query refresh; never move a known generation/epoch backward.
    /// Missing/conflicting rows fail closed rather than reviving default v1.
    pub fn refresh(&self) -> Result<(), CoreError> {
        let loaded = self.store.load()?;
        if loaded.len() > MAX_RECORDS {
            return Err(CoreError::ResourceLimit);
        }
        let mut fresh = BTreeMap::new();
        for row in loaded {
            let row = EnrollmentConfigurationRecord::decode(&row.encode())?;
            if fresh.insert(row.source.bytes(), row).is_some() {
                return Err(CoreError::Conflict);
            }
        }
        let mut rows = self.rows.lock().map_err(|_| CoreError::Internal)?;
        for (id, old) in rows.iter() {
            if fresh.get(id).is_none_or(|new| {
                new.epoch < old.epoch
                    || (new.epoch == old.epoch && new != old)
                    || new.version < old.version
            }) {
                self.rejected
                    .lock()
                    .map_err(|_| CoreError::Internal)?
                    .insert(*id, old.record);
                return Err(CoreError::Conflict);
            }
        }
        *rows = fresh.clone();
        *self.durable.lock().map_err(|_| CoreError::Internal)? = fresh;
        Ok(())
    }
    /// Only durable exact Enabled metadata counts as configured. A namespace
    /// publication followed by sync/lease failure must be reconciled first.
    pub fn is_enabled(&self, source: EnrollmentSourceIdentity) -> Result<bool, CoreError> {
        let rows = self.rows.lock().map_err(|_| CoreError::Internal)?;
        let durable = self.durable.lock().map_err(|_| CoreError::Internal)?;
        let rejected = self.rejected.lock().map_err(|_| CoreError::Internal)?;
        Ok(rows.get(&source.bytes()).is_some_and(|row| {
            row.phase == EnrollmentConfigurationPhase::Enabled
                && durable.get(&source.bytes()) == Some(row)
                && rejected.get(&source.bytes()) != Some(&row.record)
        }))
    }
    /// Metadata witness, possibly awaiting durable replay; use is_enabled for status.
    pub fn current(
        &self,
        source: EnrollmentSourceIdentity,
    ) -> Result<Option<EnrollmentConfigurationRecord>, CoreError> {
        Ok(self
            .rows
            .lock()
            .map_err(|_| CoreError::Internal)?
            .get(&source.bytes())
            .copied())
    }
}
#[derive(Clone)]
pub(crate) struct ConfigurationBinding {
    source: EnrollmentSourceIdentity,
    owner: Arc<EnrollmentConfigurationOwner>,
}
#[derive(Clone)]
pub(crate) struct AuthenticationConfigurationWitness {
    binding: ConfigurationBinding,
    version: u64,
    was_pending: bool,
    // Monotonic configuration epoch observed before expensive authentication.
    // Enable changes epoch but not credential generation, so its own ACK replay
    // remains valid; revocation always advances generation or enters Pending.
    _observed_epoch: u64,
}
pub(crate) fn capture_auth(
    state: &HostState,
    source: u64,
) -> Result<Option<AuthenticationConfigurationWitness>, CoreError> {
    let Some(bound) = state.configuration_bindings.get(&source) else {
        return Ok(None);
    };
    let row = bound.owner.current(bound.source)?;
    Ok(Some(AuthenticationConfigurationWitness {
        binding: bound.clone(),
        version: row.map_or(1, |r| r.version),
        was_pending: row
            .is_some_and(|r| r.phase == EnrollmentConfigurationPhase::RevocationPending),
        _observed_epoch: row.map_or(0, |r| r.epoch),
    }))
}
pub(crate) fn validate_auth(
    state: &HostState,
    source: u64,
    witness: &Option<AuthenticationConfigurationWitness>,
) -> Result<(), CoreError> {
    let current = capture_auth(state, source)?;
    match (witness, current) {
        (None, None) => Ok(()),
        (Some(old), Some(now))
            if old.binding.source == now.binding.source
                && Arc::ptr_eq(&old.binding.owner, &now.binding.owner)
                && old.version == now.version
                && old.was_pending == now.was_pending =>
        {
            Ok(())
        }
        _ => Err(CoreError::StaleEpoch),
    }
}
/// The final publication holds the same owner metadata mutex as generation
/// transitions. Only bounded in-memory insertion is allowed in this closure.
pub(crate) fn publish_auth<T>(
    state: &mut HostState,
    source: u64,
    witness: &Option<AuthenticationConfigurationWitness>,
    required: Option<EnrollmentConfigurationRecord>,
    operation: impl FnOnce(&mut HostState) -> Result<T, CoreError>,
) -> Result<T, CoreError> {
    let current = state.configuration_bindings.get(&source).cloned();
    match (witness, current) {
        (None, None) if required.is_none() => operation(state),
        (Some(old), Some(bound))
            if old.binding.source == bound.source
                && Arc::ptr_eq(&old.binding.owner, &bound.owner) =>
        {
            let rows = bound.owner.rows.lock().map_err(|_| CoreError::Internal)?;
            let row = rows.get(&bound.source.bytes());
            if row.map_or(1, |r| r.version) != old.version
                || row.is_some_and(|r| r.phase == EnrollmentConfigurationPhase::RevocationPending)
                    != old.was_pending
            {
                return Err(CoreError::StaleEpoch);
            }
            if let Some(required) = required
                && (row.copied() != Some(required)
                    || bound
                        .owner
                        .durable
                        .lock()
                        .map_err(|_| CoreError::Internal)?
                        .get(&bound.source.bytes())
                        != Some(&required)
                    || bound
                        .owner
                        .rejected
                        .lock()
                        .map_err(|_| CoreError::Internal)?
                        .get(&bound.source.bytes())
                        == Some(&required.record))
            {
                return Err(CoreError::StaleEpoch);
            }
            operation(state)
        }
        _ => Err(CoreError::StaleEpoch),
    }
}
fn authenticated(
    state: &HostState,
    source: u64,
    token: SessionToken,
    stable: EnrollmentSourceIdentity,
    version: Option<u64>,
) -> Result<(), CoreError> {
    let session = state
        .sessions
        .get(&token.handle)
        .ok_or(CoreError::InvalidHandle)?;
    if session.epoch != token.epoch || session.source != Some(source) {
        return Err(CoreError::StaleEpoch);
    }
    let old = session
        .configuration_auth
        .as_ref()
        .ok_or(CoreError::StaleEpoch)?;
    if old.was_pending || old.binding.source != stable || version.is_some_and(|v| v != old.version)
    {
        return Err(CoreError::StaleEpoch);
    }
    validate_auth(state, source, &session.configuration_auth)
}
pub(super) fn persistent_auth_valid(state: &HostState, entry: &Entry) -> bool {
    entry.persistent.as_ref().is_none_or(|p| {
        authenticated(
            state,
            entry.binding.source,
            entry.binding.token,
            p.intent.source(),
            Some(p.intent.credential_version()),
        )
        .is_ok()
    })
}
pub(super) fn check_prepare(
    state: &HostState,
    binding: EnrollmentBinding,
    stable: EnrollmentSourceIdentity,
    version: u64,
) -> Result<(), CoreError> {
    authenticated(state, binding.source, binding.token, stable, Some(version))
}
static SOURCE_OWNERS: OnceLock<Mutex<BTreeMap<[u8; 32], Weak<EnrollmentConfigurationOwner>>>> =
    OnceLock::new();
fn source_owners() -> &'static Mutex<BTreeMap<[u8; 32], Weak<EnrollmentConfigurationOwner>>> {
    SOURCE_OWNERS.get_or_init(Mutex::default)
}
#[cfg(feature = "local-write")]
pub(crate) struct CredentialRevocation {
    owner: Arc<EnrollmentConfigurationOwner>,
    pending: EnrollmentConfigurationRecord,
    disabled: EnrollmentConfigurationRecord,
    accepted: AtomicBool,
}
#[cfg(feature = "local-write")]
pub(crate) struct CredentialAdmission {
    owner: Arc<EnrollmentConfigurationOwner>,
    source: [u8; 32],
}
#[cfg(feature = "local-write")]
impl Drop for CredentialAdmission {
    fn drop(&mut self) {
        if let Ok(mut busy) = self.owner.credential_busy.lock() {
            busy.remove(&self.source);
        }
    }
}
#[cfg(feature = "local-write")]
pub(crate) fn begin_credentials(
    state: &HostState,
    token: SessionToken,
) -> Result<Option<CredentialAdmission>, CoreError> {
    let bound = state
        .sessions
        .get(&token.handle)
        .and_then(|s| s.source)
        .and_then(|id| state.configuration_bindings.get(&id));
    let Some(bound) = bound else {
        return Ok(None);
    };
    let mut busy = bound
        .owner
        .credential_busy
        .lock()
        .map_err(|_| CoreError::Internal)?;
    if !busy.insert(bound.source.bytes()) {
        return Err(CoreError::Conflict);
    }
    Ok(Some(CredentialAdmission {
        owner: bound.owner.clone(),
        source: bound.source.bytes(),
    }))
}
enum Gate<'a> {
    ColdFence,
    Abort {
        entry: Arc<Entry>,
    },
    FailedQuick {
        host: &'a CoreHost,
        context: &'a QuickConfigurationContext,
    },
    Enable {
        host: &'a CoreHost,
        entry: Arc<Entry>,
    },
    Disable {
        host: &'a CoreHost,
        source: u64,
        token: SessionToken,
        epoch: u64,
    },
    #[cfg(feature = "local-write")]
    Revoke {
        host: &'a CoreHost,
        ticket: save::SaveTicket,
    },
    #[cfg(feature = "local-write")]
    Finalize {
        effect: &'a CredentialRevocation,
    },
}
pub struct EnrollmentConfigurationPublication<'a> {
    owner: Arc<EnrollmentConfigurationOwner>,
    expected: Option<EnrollmentConfigurationRecord>,
    next: EnrollmentConfigurationRecord,
    gate: Gate<'a>,
    used: AtomicBool,
    published: AtomicBool,
}
impl EnrollmentConfigurationPublication<'_> {
    pub fn publish<T>(
        &self,
        operation: impl FnOnce() -> Result<T, CoreError>,
    ) -> Result<T, CoreError> {
        let host = match &self.gate {
            Gate::Abort { .. } | Gate::ColdFence => None,
            Gate::Enable { host, .. }
            | Gate::Disable { host, .. }
            | Gate::FailedQuick { host, .. } => Some(*host),
            #[cfg(feature = "local-write")]
            Gate::Revoke { host, .. } => Some(*host),
            #[cfg(feature = "local-write")]
            Gate::Finalize { .. } => None,
        };
        let state = host.map(|h| h.state()).transpose()?;
        match &self.gate {
            Gate::ColdFence => {
                if self.next.phase != EnrollmentConfigurationPhase::Disabled
                    || self
                        .expected
                        .is_some_and(|row| row.phase == EnrollmentConfigurationPhase::Enabled)
                {
                    return Err(CoreError::Conflict);
                }
            }
            Gate::Abort { entry } => {
                let intent = entry
                    .persistent
                    .as_ref()
                    .ok_or(CoreError::InvalidArgument)?
                    .intent;
                if intent.source() != self.next.source
                    || self.expected.is_none_or(|old| {
                        old.record != intent.record().identifier()
                            || old.ownership != intent.ownership()
                    })
                {
                    return Err(CoreError::Conflict);
                }
            }
            Gate::FailedQuick { context, .. } => {
                context.check_source(state.as_ref().ok_or(CoreError::Internal)?)?;
            }
            Gate::Enable { entry, .. } => {
                if !state.as_ref().is_some_and(|s| valid(s, entry))
                    || entry.revoked.load(Ordering::SeqCst)
                {
                    return Err(CoreError::StaleEpoch);
                }
                #[cfg(feature = "local-write")]
                if state.as_ref().is_some_and(|state| {
                    state.sessions.iter().any(|(&handle, s)| {
                        s.source == Some(entry.binding.source)
                            && !state.saves.session_is_clean(SessionToken {
                                handle,
                                epoch: s.epoch,
                            })
                    })
                }) {
                    return Err(CoreError::Conflict);
                }
                let pending = entry.state.lock().map_err(|_| CoreError::Internal)?;
                if pending.phase != EnrollmentProgress::Transferred || !pending.commit_durable {
                    return Err(CoreError::Conflict);
                }
            }
            Gate::Disable {
                source,
                token,
                epoch,
                ..
            } => {
                let s = state.as_ref().ok_or(CoreError::Internal)?;
                let (_, current, _) = witness(
                    s,
                    EnrollmentBinding {
                        source: *source,
                        token: *token,
                        revision: s
                            .sessions
                            .get(&token.handle)
                            .ok_or(CoreError::InvalidHandle)?
                            .revision,
                    },
                )?;
                if current != *epoch {
                    return Err(CoreError::StaleEpoch);
                }
            }
            #[cfg(feature = "local-write")]
            Gate::Revoke { ticket, .. } => {
                save::credential_configuration_attempt(
                    state.as_ref().ok_or(CoreError::Internal)?,
                    *ticket,
                )?;
            }
            #[cfg(feature = "local-write")]
            Gate::Finalize { effect } => {
                if !effect.accepted.load(Ordering::SeqCst) {
                    return Err(CoreError::Conflict);
                }
            }
        }
        // Serialize enabling against the whole credential-acceptance operation,
        // including other sessions/hosts sharing this stable-source owner.
        let busy = self
            .owner
            .credential_busy
            .lock()
            .map_err(|_| CoreError::Internal)?;
        if matches!(self.gate, Gate::Enable { .. } | Gate::Disable { .. })
            && busy.contains(&self.next.source.bytes())
        {
            return Err(CoreError::Conflict);
        }
        let mut rows = self.owner.rows.lock().map_err(|_| CoreError::Internal)?;
        if matches!(self.gate, Gate::Enable { .. })
            && self
                .owner
                .rejected
                .lock()
                .map_err(|_| CoreError::Internal)?
                .get(&self.next.source.bytes())
                == Some(&self.next.record)
        {
            return Err(CoreError::AuthenticationFailed);
        }
        if rows.len() >= MAX_RECORDS && !rows.contains_key(&self.next.source.bytes()) {
            return Err(CoreError::ResourceLimit);
        }
        let current = rows.get(&self.next.source.bytes()).copied();
        if current != self.expected
            && current != Some(self.next)
            && !matches!(self.gate, Gate::ColdFence)
        {
            return Err(CoreError::Conflict);
        }
        if matches!(self.gate, Gate::ColdFence)
            && current.is_some_and(|row| {
                self.next.version <= row.version.max(row.pending) || self.next.epoch <= row.epoch
            })
        {
            return Err(CoreError::Conflict);
        }
        if self.used.swap(true, Ordering::SeqCst) {
            return Err(CoreError::Conflict);
        }
        let provider = match &self.gate {
            Gate::Enable { entry, .. } => entry
                .state
                .lock()
                .map_err(|_| CoreError::Internal)?
                .provider
                .clone(),
            _ => None,
        };
        let mut operation = Some(operation);
        let mut value = None;
        let mut calls = 0;
        let mut action = || {
            calls += 1;
            if calls != 1 {
                return Err(CoreError::Conflict);
            }
            let result = operation.take().ok_or(CoreError::Conflict)?()?;
            rows.insert(self.next.source.bytes(), self.next);
            self.published.store(true, Ordering::SeqCst);
            value = Some(result);
            Ok(())
        };
        if let Some(provider) = provider {
            provider.publish_configuration_if_current(&mut action)?;
        } else {
            action()?;
        }
        if calls != 1 {
            return Err(CoreError::Conflict);
        }
        value.ok_or(CoreError::Conflict)
    }
}
fn publish(
    owner: Arc<EnrollmentConfigurationOwner>,
    expected: Option<EnrollmentConfigurationRecord>,
    next: EnrollmentConfigurationRecord,
    gate: Gate<'_>,
) -> Result<(), CoreError> {
    let publication = EnrollmentConfigurationPublication {
        owner: owner.clone(),
        expected,
        next,
        gate,
        used: AtomicBool::new(false),
        published: AtomicBool::new(false),
    };
    owner.store.persist(expected, next, &publication)?;
    if !publication.published.load(Ordering::SeqCst) {
        return Err(CoreError::Conflict);
    }
    let rows = owner.rows.lock().map_err(|_| CoreError::Internal)?;
    if rows.get(&next.source.bytes()) != Some(&next) {
        return Err(CoreError::StaleEpoch);
    }
    owner
        .durable
        .lock()
        .map_err(|_| CoreError::Internal)?
        .insert(next.source.bytes(), next);
    Ok(())
}
fn next_epoch(row: Option<EnrollmentConfigurationRecord>) -> Result<u64, CoreError> {
    row.map_or(Some(1), |r| r.epoch.checked_add(1))
        .ok_or(CoreError::ResourceLimit)
}
// Advancing a credential generation retires every provisional/committed record
// for that generation, including requests owned by another host. No record-only
// delete occurs: each retained provider verifies its own exact ownership metadata.
fn retire_owned(row: EnrollmentConfigurationRecord) {
    let entries: Vec<_> = records()
        .lock()
        .map(|r| {
            r.values()
                .filter(|e| {
                    e.persistent.as_ref().is_some_and(|p| {
                        p.intent.source() == row.source
                            && p.intent.credential_version() <= row.version.max(row.pending)
                    })
                })
                .cloned()
                .collect()
        })
        .unwrap_or_default();
    for entry in entries {
        if let Ok(mut pending) = entry.state.lock()
            && pending.phase == EnrollmentProgress::Transferred
        {
            pending.phase = EnrollmentProgress::Verified;
        }
        revoke(&entry);
    }
}
impl CoreHost {
    /// Trusted pre-authentication admission. Calling after authentication never
    /// retrofits a configuration witness into an already published session.
    pub fn attach_enrollment_configuration(
        &self,
        source: u64,
        stable: EnrollmentSourceIdentity,
        owner: Arc<EnrollmentConfigurationOwner>,
    ) -> Result<(), CoreError> {
        let mut state = self.state()?;
        if !state.sources.contains_key(&source) {
            return Err(CoreError::InvalidHandle);
        }
        if let Some(old) = state.configuration_bindings.get(&source) {
            if old.source != stable || !Arc::ptr_eq(&old.owner, &owner) {
                return Err(CoreError::Conflict);
            }
            return Ok(());
        }
        let mut owners = source_owners().lock().map_err(|_| CoreError::Internal)?;
        owners.retain(|_, v| v.strong_count() != 0);
        if let Some(other) = owners.get(&stable.bytes()).and_then(Weak::upgrade)
            && !Arc::ptr_eq(&other, &owner)
        {
            return Err(CoreError::Conflict);
        }
        if owners.len() >= MAX_RECORDS && !owners.contains_key(&stable.bytes()) {
            return Err(CoreError::ResourceLimit);
        }
        owners.insert(stable.bytes(), Arc::downgrade(&owner));
        state.configuration_bindings.insert(
            source,
            ConfigurationBinding {
                source: stable,
                owner,
            },
        );
        Ok(())
    }
    /// Validates a token whose authentication started after trusted attachment.
    /// A successful password check followed by first-time binding is insufficient.
    pub fn bind_enrollment_configuration(
        &self,
        source: u64,
        token: SessionToken,
        stable: EnrollmentSourceIdentity,
        owner: Arc<EnrollmentConfigurationOwner>,
    ) -> Result<(), CoreError> {
        let state = self.state()?;
        let revision = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?
            .revision;
        witness(
            &state,
            EnrollmentBinding {
                source,
                token,
                revision,
            },
        )?;
        let bound = state
            .configuration_bindings
            .get(&source)
            .ok_or(CoreError::StaleEpoch)?;
        if bound.source != stable || !Arc::ptr_eq(&bound.owner, &owner) {
            return Err(CoreError::Conflict);
        }
        let auth = state
            .sessions
            .get(&token.handle)
            .and_then(|s| s.configuration_auth.as_ref())
            .ok_or(CoreError::StaleEpoch)?;
        if auth.binding.source != stable {
            return Err(CoreError::Conflict);
        }
        validate_auth(
            &state,
            source,
            &state
                .sessions
                .get(&token.handle)
                .ok_or(CoreError::InvalidHandle)?
                .configuration_auth,
        )?;
        Ok(())
    }
    pub fn configuration_enable(
        &self,
        request: EnrollmentRequest,
    ) -> Result<EnrollmentConfigurationRecord, CoreError> {
        let (entry, bound) = {
            let state = self.state()?;
            let entry = state
                .enrollments
                .0
                .get(&request.0)
                .ok_or(CoreError::InvalidHandle)?
                .clone();
            if !valid(&state, &entry) {
                return Err(CoreError::StaleEpoch);
            }
            let bound = state
                .configuration_bindings
                .get(&entry.binding.source)
                .ok_or(CoreError::InvalidHandle)?
                .clone();
            (entry, bound)
        };
        let intent = entry
            .persistent
            .as_ref()
            .ok_or(CoreError::InvalidArgument)?
            .intent;
        if intent.source() != bound.source {
            return Err(CoreError::Conflict);
        }
        let expected = bound.owner.current(bound.source)?;
        if let Some(row) = expected {
            if row.phase == EnrollmentConfigurationPhase::Enabled
                && row.record == intent.record().identifier()
                && row.ownership == intent.ownership()
            {
                publish(
                    bound.owner.clone(),
                    Some(row),
                    row,
                    Gate::Enable { host: self, entry },
                )?;
                return Ok(row);
            }
            if row.phase != EnrollmentConfigurationPhase::Disabled {
                return Err(CoreError::Conflict);
            }
        }
        let version = expected.map_or(1, |r| r.version);
        if version != intent.credential_version() {
            return Err(CoreError::Conflict);
        }
        let next = EnrollmentConfigurationRecord {
            source: bound.source,
            phase: EnrollmentConfigurationPhase::Enabled,
            epoch: next_epoch(expected)?,
            version,
            pending: 0,
            record: intent.record().identifier(),
            ownership: intent.ownership(),
        };
        publish(
            bound.owner,
            expected,
            next,
            Gate::Enable { host: self, entry },
        )?;
        Ok(next)
    }
    pub fn configuration_disable(
        &self,
        source: u64,
        token: SessionToken,
    ) -> Result<EnrollmentConfigurationRecord, CoreError> {
        let (bound, epoch) = {
            let state = self.state()?;
            let revision = state
                .sessions
                .get(&token.handle)
                .ok_or(CoreError::InvalidHandle)?
                .revision;
            let (_, epoch, _) = witness(
                &state,
                EnrollmentBinding {
                    source,
                    token,
                    revision,
                },
            )?;
            (
                state
                    .configuration_bindings
                    .get(&source)
                    .ok_or(CoreError::InvalidHandle)?
                    .clone(),
                epoch,
            )
        };
        let expected = bound.owner.current(bound.source)?;
        if let Some(row) = expected
            && row.phase == EnrollmentConfigurationPhase::Disabled
        {
            publish(
                bound.owner.clone(),
                Some(row),
                row,
                Gate::Disable {
                    host: self,
                    source,
                    token,
                    epoch,
                },
            )?;
            return Ok(row);
        }
        let version = expected
            .map_or(Some(1), |r| r.version.max(r.pending).checked_add(1))
            .ok_or(CoreError::ResourceLimit)?;
        let next = EnrollmentConfigurationRecord {
            source: bound.source,
            phase: EnrollmentConfigurationPhase::Disabled,
            epoch: next_epoch(expected)?,
            version,
            pending: 0,
            record: [0; 32],
            ownership: [0; 32],
        };
        let result = publish(
            bound.owner.clone(),
            expected,
            next,
            Gate::Disable {
                host: self,
                source,
                token,
                epoch,
            },
        );
        if bound.owner.current(bound.source)? == Some(next)
            && let Some(old) = expected
        {
            retire_owned(old);
        }
        result?;
        Ok(next)
    }
    #[cfg(feature = "local-write")]
    pub(crate) fn configuration_revoke_for_attempt(
        &self,
        token: SessionToken,
        ticket: save::SaveTicket,
    ) -> Result<Option<CredentialRevocation>, CoreError> {
        let bound = {
            let state = self.state()?;
            save::credential_configuration_attempt(&state, ticket)?;
            state
                .sessions
                .get(&token.handle)
                .and_then(|s| s.source)
                .and_then(|id| state.configuration_bindings.get(&id))
                .cloned()
        };
        let Some(bound) = bound else {
            return Ok(None);
        };
        let expected = bound.owner.current(bound.source)?;
        let old = expected.unwrap_or(EnrollmentConfigurationRecord {
            source: bound.source,
            phase: EnrollmentConfigurationPhase::Disabled,
            epoch: 0,
            version: 1,
            pending: 0,
            record: [0; 32],
            ownership: [0; 32],
        });
        let version = old
            .version
            .max(old.pending)
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        let pending = EnrollmentConfigurationRecord {
            phase: EnrollmentConfigurationPhase::RevocationPending,
            epoch: next_epoch(expected)?,
            pending: version,
            ..old
        };
        let result = publish(
            bound.owner.clone(),
            expected,
            pending,
            Gate::Revoke { host: self, ticket },
        );
        if bound.owner.current(bound.source)? == Some(pending) {
            retire_owned(old);
        }
        result?;
        let disabled = EnrollmentConfigurationRecord {
            phase: EnrollmentConfigurationPhase::Disabled,
            epoch: next_epoch(Some(pending))?,
            version,
            pending: 0,
            record: [0; 32],
            ownership: [0; 32],
            ..pending
        };
        Ok(Some(CredentialRevocation {
            owner: bound.owner,
            pending,
            disabled,
            accepted: AtomicBool::new(false),
        }))
    }
}
#[cfg(feature = "local-write")]
pub(crate) fn credentials_accepted(
    state: &HostState,
    effect: &Option<CredentialRevocation>,
) -> Result<(), CoreError> {
    if let Some(effect) = effect {
        if state.closed || effect.owner.current(effect.pending.source)? != Some(effect.pending) {
            return Err(CoreError::Conflict);
        }
        effect.accepted.store(true, Ordering::SeqCst);
    }
    Ok(())
}
#[cfg(feature = "local-write")]
pub(crate) fn finalize_credentials(effect: Option<CredentialRevocation>) {
    if let Some(effect) = effect {
        let _ = publish(
            effect.owner.clone(),
            Some(effect.pending),
            effect.disabled,
            Gate::Finalize { effect: &effect },
        );
    }
}

#[cfg(test)]
pub(super) fn stable_for_test(host: &CoreHost, source: u64) -> EnrollmentSourceIdentity {
    host.state()
        .unwrap()
        .configuration_bindings
        .get(&source)
        .unwrap()
        .source
}

// An exact durable configuration witness; no key material or new authority.
pub(super) struct QuickConfigurationContext {
    pub(super) intent: EnrollmentIntent,
    pub(super) row: EnrollmentConfigurationRecord,
    owner: Arc<EnrollmentConfigurationOwner>,
    source: u64,
    source_epoch: u64,
    generation: u64,
}
impl QuickConfigurationContext {
    pub(super) fn configuration_store(&self) -> Arc<dyn EnrollmentConfigurationStore> {
        self.owner.store.clone()
    }
    fn check_source(&self, state: &HostState) -> Result<(), CoreError> {
        if state.closed
            || state.generation != self.generation
            || state.recovery_retirements.contains_key(&self.source)
        {
            return Err(CoreError::StaleEpoch);
        }
        let source = state
            .sources
            .get(&self.source)
            .ok_or(CoreError::StaleEpoch)?;
        let bound = state
            .configuration_bindings
            .get(&self.source)
            .ok_or(CoreError::StaleEpoch)?;
        if source.epoch != self.source_epoch
            || source.pending.is_some()
            || !source.has_snapshot
            || bound.source != self.row.source
            || !Arc::ptr_eq(&bound.owner, &self.owner)
        {
            return Err(CoreError::StaleEpoch);
        }
        Ok(())
    }
    pub(super) fn check(&self, state: &HostState) -> Result<(), CoreError> {
        self.check_source(state)?;
        if self.owner.current(self.row.source)? != Some(self.row)
            || !self.owner.is_enabled(self.row.source)?
        {
            return Err(CoreError::StaleEpoch);
        }
        Ok(())
    }
}
pub(super) fn quick_context(
    state: &HostState,
    source: u64,
) -> Result<QuickConfigurationContext, CoreError> {
    let bound = state
        .configuration_bindings
        .get(&source)
        .ok_or(CoreError::InvalidHandle)?;
    let row = bound
        .owner
        .current(bound.source)?
        .ok_or(CoreError::NotFound)?;
    if !bound.owner.is_enabled(bound.source)? {
        return Err(CoreError::Conflict);
    }
    let current = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
    let context = QuickConfigurationContext {
        intent: EnrollmentIntent {
            source: row.source,
            record: EnrollmentRecord(row.record),
            ownership: row.ownership,
            credential_version: row.version,
        },
        row,
        owner: bound.owner.clone(),
        source,
        source_epoch: current.epoch,
        generation: state.generation,
    };
    context.check(state)?;
    Ok(context)
}
impl CoreHost {
    pub(super) fn configuration_reject_quick(
        &self,
        context: &QuickConfigurationContext,
    ) -> Result<(), CoreError> {
        {
            let state = self.state()?;
            context.check(&state)?;
            context
                .owner
                .rejected
                .lock()
                .map_err(|_| CoreError::Internal)?
                .insert(context.row.source.bytes(), context.row.record);
        }
        let next = EnrollmentConfigurationRecord {
            phase: EnrollmentConfigurationPhase::Disabled,
            epoch: next_epoch(Some(context.row))?,
            version: context
                .row
                .version
                .checked_add(1)
                .ok_or(CoreError::ResourceLimit)?,
            pending: 0,
            record: [0; 32],
            ownership: [0; 32],
            ..context.row
        };
        let result = publish(
            context.owner.clone(),
            Some(context.row),
            next,
            Gate::FailedQuick {
                host: self,
                context,
            },
        );
        if context.owner.current(context.row.source)? == Some(next) {
            retire_owned(context.row);
        }
        result
    }
}

impl CoreHost {
    pub fn enrollment_eligible(&self, binding: EnrollmentBinding) -> Result<bool, CoreError> {
        let document = self.document(binding.token)?;
        let model = document.lock().map_err(|_| CoreError::Internal)?;
        let state = self.state()?;
        let (_, _, current) = witness(&state, binding)?;
        if !Arc::ptr_eq(&document, &current) {
            return Err(CoreError::StaleEpoch);
        }
        let bound = state
            .configuration_bindings
            .get(&binding.source)
            .ok_or(CoreError::InvalidHandle)?;
        let row = bound.owner.current(bound.source)?;
        if row.is_some_and(|row| row.phase != EnrollmentConfigurationPhase::Disabled) {
            return Ok(false);
        }
        if authenticated(
            &state,
            binding.source,
            binding.token,
            bound.source,
            Some(row.map_or(1, |r| r.version)),
        )
        .is_err()
        {
            return Ok(false);
        }
        Ok(
            model.authentication_origin() == AuthenticationOrigin::MasterPassword
                && model.has_quick_unlock_material(),
        )
    }
    /// Exact compensation for a canceled/unacknowledged enable request, including
    /// the finish -> configuration publication tail. Never disables another item.
    pub fn enrollment_abort_owned(
        &self,
        request: EnrollmentRequest,
        owner: Arc<EnrollmentConfigurationOwner>,
    ) -> Result<(), CoreError> {
        let entry = self
            .state
            .lock()
            .map_err(|_| CoreError::Internal)?
            .enrollments
            .0
            .get(&request.0)
            .cloned()
            .ok_or(CoreError::InvalidHandle)?;
        let intent = entry
            .persistent
            .as_ref()
            .ok_or(CoreError::InvalidArgument)?
            .intent;
        let authority = source_owners()
            .lock()
            .map_err(|_| CoreError::Internal)?
            .get(&intent.source().bytes())
            .and_then(Weak::upgrade)
            .ok_or(CoreError::StaleEpoch)?;
        if !Arc::ptr_eq(&authority, &owner) {
            return Err(CoreError::Conflict);
        }
        if let Some(old) = owner.current(intent.source())?.filter(|row| {
            row.phase == EnrollmentConfigurationPhase::Enabled
                && row.record == intent.record().identifier()
                && row.ownership == intent.ownership()
        }) {
            owner
                .rejected
                .lock()
                .map_err(|_| CoreError::Internal)?
                .insert(old.source.bytes(), old.record);
            let next = EnrollmentConfigurationRecord {
                phase: EnrollmentConfigurationPhase::Disabled,
                epoch: next_epoch(Some(old))?,
                version: old.version.checked_add(1).ok_or(CoreError::ResourceLimit)?,
                pending: 0,
                record: [0; 32],
                ownership: [0; 32],
                ..old
            };
            publish(
                owner.clone(),
                Some(old),
                next,
                Gate::Abort {
                    entry: entry.clone(),
                },
            )?;
        }
        if let Ok(mut state) = entry.state.lock()
            && state.phase == EnrollmentProgress::Transferred
        {
            state.phase = EnrollmentProgress::Verified;
        }
        revoke(&entry);
        cleanup(&entry);
        Ok(())
    }
}

#[cfg(test)]
pub(super) fn owner_for_test(host: &CoreHost, source: u64) -> Arc<EnrollmentConfigurationOwner> {
    host.state()
        .unwrap()
        .configuration_bindings
        .get(&source)
        .unwrap()
        .owner
        .clone()
}
