//! Binds private enrollment metadata ports to a Core source and its lifecycle.
#[cfg(all(unix, feature = "local-product"))]
mod unix;
#[cfg(all(unix, feature = "local-product"))]
pub use unix::{kl_quick_source_attach, kl_quick_source_bind_platform};
#[cfg(all(windows, feature = "windows-local-write"))]
pub(crate) mod windows;

use std::{
    collections::BTreeMap,
    sync::{
        Arc, Mutex, OnceLock, Weak,
        atomic::{AtomicBool, Ordering},
    },
};
use vault_application::{
    CoreHost,
    quick_unlock::{
        EnrollmentConfigurationOwner, EnrollmentConfigurationStore, EnrollmentJournal,
        EnrollmentSourceIdentity,
    },
};
use vault_domain::CoreError;

const MAX_WORKSPACES: usize = 64;

/// Stable OS directory identity. Windows can supply all 128 bits of its file ID.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub(super) struct DirectoryIdentity(u64, [u8; 16]);

impl DirectoryIdentity {
    pub(super) fn new(volume: u64, file: [u8; 16]) -> Self {
        Self(volume, file)
    }
}

// Queue same-process metadata operations before attempting the OS lock. Each
// source can own a separate handle to the same physical metadata directory.
type DirectoryGate = Mutex<()>;
static DIRECTORY_GATES: OnceLock<Mutex<BTreeMap<DirectoryIdentity, Weak<DirectoryGate>>>> =
    OnceLock::new();
fn directory_gate(identity: DirectoryIdentity) -> Result<Arc<DirectoryGate>, CoreError> {
    let mut gates = DIRECTORY_GATES
        .get_or_init(Mutex::default)
        .lock()
        .map_err(|_| CoreError::Internal)?;
    gates.retain(|_, gate| gate.strong_count() != 0);
    if let Some(gate) = gates.get(&identity).and_then(Weak::upgrade) {
        return Ok(gate);
    }
    if gates.len() >= MAX_WORKSPACES {
        return Err(CoreError::ResourceLimit);
    }
    let gate = Arc::new(Mutex::new(()));
    gates.insert(identity, Arc::downgrade(&gate));
    Ok(gate)
}

type Owners = BTreeMap<DirectoryIdentity, Weak<EnrollmentConfigurationOwner>>;
static OWNERS: OnceLock<Mutex<Owners>> = OnceLock::new();
fn owners() -> &'static Mutex<Owners> {
    OWNERS.get_or_init(Mutex::default)
}
fn configuration(
    store: Arc<dyn EnrollmentConfigurationStore>,
    identity: DirectoryIdentity,
) -> Result<Arc<EnrollmentConfigurationOwner>, CoreError> {
    {
        let mut cache = owners().lock().map_err(|_| CoreError::Internal)?;
        cache.retain(|_, owner| owner.strong_count() != 0);
        if let Some(owner) = cache.get(&identity).and_then(Weak::upgrade) {
            return Ok(owner);
        }
        if cache.len() >= MAX_WORKSPACES {
            return Err(CoreError::ResourceLimit);
        }
    }
    // All directory scanning, verification and sync occur outside registry locks.
    let loaded = EnrollmentConfigurationOwner::load(store)?;
    let mut cache = owners().lock().map_err(|_| CoreError::Internal)?;
    cache.retain(|_, owner| owner.strong_count() != 0);
    if let Some(owner) = cache.get(&identity).and_then(Weak::upgrade) {
        return Ok(owner);
    }
    if cache.len() >= MAX_WORKSPACES {
        return Err(CoreError::ResourceLimit);
    }
    cache.insert(identity, Arc::downgrade(&loaded));
    Ok(loaded)
}
pub struct QuickSourceWorkspace {
    ready: AtomicBool,
    host: Arc<CoreHost>,
    stable: EnrollmentSourceIdentity,
    journal: Arc<dyn EnrollmentJournal>,
    configuration: Arc<EnrollmentConfigurationOwner>,
    journal_identity: DirectoryIdentity,
    configuration_identity: DirectoryIdentity,
}
impl QuickSourceWorkspace {
    pub fn stable_identity(&self) -> EnrollmentSourceIdentity {
        self.stable
    }
    pub fn journal(&self) -> Arc<dyn EnrollmentJournal> {
        self.journal.clone()
    }
    pub fn configuration(&self) -> Arc<EnrollmentConfigurationOwner> {
        self.configuration.clone()
    }
}
type Workspaces = BTreeMap<(u64, u64), Arc<QuickSourceWorkspace>>;
static WORKSPACES: OnceLock<Mutex<Workspaces>> = OnceLock::new();
fn workspaces() -> &'static Mutex<Workspaces> {
    WORKSPACES.get_or_init(Mutex::default)
}
fn current(owner: u64, source: u64, host: &Arc<CoreHost>) -> bool {
    crate::hosts()
        .get(owner)
        .ok()
        .is_some_and(|active| Arc::ptr_eq(&active, host))
        && host
            .host_snapshot()
            .ok()
            .is_some_and(|snapshot| snapshot.sources.iter().any(|s| s.handle == source))
}
/// Returns only the private metadata workspace; callers still need Core's exact
/// enrollment/quick-auth gates and registration::operation for an OS capability.
pub fn get(owner: u64, source: u64) -> Result<Arc<QuickSourceWorkspace>, CoreError> {
    let workspace = workspaces()
        .lock()
        .map_err(|_| CoreError::Internal)?
        .get(&(owner, source))
        .cloned()
        .ok_or(CoreError::NotFound)?;
    if !workspace.ready.load(Ordering::SeqCst) || !current(owner, source, &workspace.host) {
        return Err(CoreError::StaleEpoch);
    }
    Ok(workspace)
}
/// One bounded cold admission per private directory pair, after an OS provider
/// is registered. All callers keep normal source/session admission gates.
pub fn ensure_cold_ready(owner: u64, source: u64) -> Result<Arc<QuickSourceWorkspace>, CoreError> {
    let workspace = get(owner, source)?;
    super::cold_recovery::ensure(
        owner,
        source,
        (workspace.journal_identity, workspace.configuration_identity),
        workspace.journal(),
        workspace.configuration(),
    )?;
    if !current(owner, source, &workspace.host) {
        return Err(CoreError::StaleEpoch);
    }
    Ok(workspace)
}

pub(crate) fn clear(owner: Option<u64>, source: Option<u64>) {
    let removed = if let Ok(mut all) = workspaces().lock() {
        let keys: Vec<_> = all
            .keys()
            .filter(|(h, s)| owner.is_none_or(|v| v == *h) && source.is_none_or(|v| v == *s))
            .copied()
            .collect();
        keys.into_iter()
            .filter_map(|key| all.remove(&key))
            .collect::<Vec<_>>()
    } else {
        Vec::new()
    };
    drop(removed);
}
/// Admit exact platform-provided metadata ports for a live source.
pub(super) fn attach_ports(
    owner: u64,
    source: u64,
    host: Arc<CoreHost>,
    stable: EnrollmentSourceIdentity,
    (journal_identity, journal): (DirectoryIdentity, Arc<dyn EnrollmentJournal>),
    (configuration_identity, store): (DirectoryIdentity, Arc<dyn EnrollmentConfigurationStore>),
) -> Result<(), CoreError> {
    if !current(owner, source, &host) {
        return Err(CoreError::InvalidHandle);
    }
    if journal_identity == configuration_identity {
        return Err(CoreError::InvalidArgument);
    }
    let workspace = Arc::new(QuickSourceWorkspace {
        ready: AtomicBool::new(false),
        host: host.clone(),
        stable,
        journal,
        configuration: configuration(store, configuration_identity)?,
        journal_identity,
        configuration_identity,
    });
    {
        let mut all = workspaces().lock().map_err(|_| CoreError::Internal)?;
        if let Some(existing) = all.get(&(owner, source)) {
            let same = existing.stable == stable
                && existing.journal_identity == journal_identity
                && existing.configuration_identity == configuration_identity
                && Arc::ptr_eq(&existing.host, &host);
            let ready = existing.ready.load(Ordering::SeqCst);
            drop(all);
            return if !same || !ready {
                Err(CoreError::Conflict)
            } else if current(owner, source, &host) {
                Ok(())
            } else {
                Err(CoreError::StaleEpoch)
            };
        }
        if all.len() >= MAX_WORKSPACES {
            return Err(CoreError::ResourceLimit);
        }
        // Reserve bounded map ownership before admitting Core's binding, so a
        // concurrent source cannot exhaust capacity after partial admission.
        all.insert((owner, source), workspace.clone());
    }
    let result =
        host.attach_enrollment_configuration(source, stable, workspace.configuration.clone());
    let valid = result.is_ok() && current(owner, source, &host);
    let mut all = workspaces().lock().map_err(|_| CoreError::Internal)?;
    if all
        .get(&(owner, source))
        .is_none_or(|entry| !Arc::ptr_eq(entry, &workspace))
    {
        return Err(CoreError::StaleEpoch);
    }
    if !valid {
        let removed = all.remove(&(owner, source));
        drop(all);
        drop(removed);
        return Err(result.err().unwrap_or(CoreError::StaleEpoch));
    }
    workspace.ready.store(true, Ordering::SeqCst);
    Ok(())
}
