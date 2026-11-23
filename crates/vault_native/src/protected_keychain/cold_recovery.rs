//! Process-wide, bounded cold metadata admission. No session/configured flag is
//! imported from a journal. OS cleanup runs only after Core's disk proofs and
//! outside admission/configuration locks, using the registered noninteractive
//! exact-ownership delete capability.
use super::{ProtectedKeychainProvider, workspace::DirectoryIdentity};
use std::{
    collections::BTreeMap,
    sync::{
        Arc, Mutex, OnceLock,
        atomic::{AtomicBool, Ordering},
    },
};
use vault_application::quick_unlock::{
    EnrollmentConfigurationOwner, EnrollmentJournal, EnrollmentProgress, RecoveredEnrollment,
    recover_enrollment_journal, retry_revoked_cleanup,
};
use vault_domain::CoreError;
type Key = (DirectoryIdentity, DirectoryIdentity);
struct State {
    records: Option<Vec<RecoveredEnrollment>>,
    admitted: bool,
}
struct Admission {
    state: Mutex<State>,
}
static MAINTENANCE_RUNNING: AtomicBool = AtomicBool::new(false);
static MAINTENANCE_REQUESTED: AtomicBool = AtomicBool::new(false);
static ADMISSIONS: OnceLock<Mutex<BTreeMap<Key, Arc<Admission>>>> = OnceLock::new();
fn admission(key: Key) -> Result<Arc<Admission>, CoreError> {
    let mut map = ADMISSIONS
        .get_or_init(Mutex::default)
        .lock()
        .map_err(|_| CoreError::Internal)?;
    if let Some(value) = map.get(&key) {
        return Ok(value.clone());
    }
    if map.len() >= 64 {
        return Err(CoreError::ResourceLimit);
    }
    let value = Arc::new(Admission {
        state: Mutex::new(State {
            records: None,
            admitted: false,
        }),
    });
    map.insert(key, value.clone());
    Ok(value)
}
pub(super) fn ensure(
    owner: u64,
    source: u64,
    key: Key,
    journal: Arc<dyn EnrollmentJournal>,
    configuration: Arc<EnrollmentConfigurationOwner>,
) -> Result<(), CoreError> {
    let slot = admission(key)?;
    // Coalesce overlapping source admission. Never hold a global registry lock
    // across filesystem IO, Core, or an OS callback.
    let mut state = slot.state.lock().map_err(|_| CoreError::Internal)?;
    if !state.admitted {
        if state.records.is_none() {
            let port = super::registration::operation(owner, source)?;
            let provider = Arc::new(ProtectedKeychainProvider::new(port));
            state.records = Some(recover_enrollment_journal(journal, provider)?);
        }
        for record in state.records.as_ref().ok_or(CoreError::Internal)? {
            configuration.prepare_cold_enrollment(record)?;
        }
        state.admitted = true;
    }
    if let Some(records) = state.records.as_mut() {
        records.retain(|record| {
            record
                .progress()
                .is_ok_and(|phase| phase != EnrollmentProgress::Removed)
        });
    }
    drop(state);
    // The initial cold list cannot contain live enrollments created later in
    // this process. Maintenance therefore uses Core's bounded global revoked
    // ledger, and one process-wide worker coalesces queries across directories.
    MAINTENANCE_REQUESTED.store(true, Ordering::SeqCst);
    start_maintenance(slot)
}
fn start_maintenance(active: Arc<Admission>) -> Result<(), CoreError> {
    if MAINTENANCE_RUNNING.swap(true, Ordering::SeqCst) {
        return Ok(());
    }
    if std::thread::Builder::new()
        .name("quick-owned-cleanup".into())
        .spawn(move || {
            MAINTENANCE_REQUESTED.store(false, Ordering::SeqCst);
            // One bounded pass. Failures remain Core-owned debts; the next capability
            // query retries automatically without asking for an engineering action.
            crate::typed_quick::retry_pending_retirements();
            let _ = retry_revoked_cleanup();
            if let Ok(mut state) = active.state.lock()
                && let Some(records) = state.records.as_mut()
            {
                records.retain(|record| {
                    record
                        .progress()
                        .is_ok_and(|phase| phase != EnrollmentProgress::Removed)
                });
            }
            MAINTENANCE_RUNNING.store(false, Ordering::SeqCst);
            // A query that arrived during an earlier pass must not lose its
            // retry request. Coalesce it into one further bounded pass.
            if MAINTENANCE_REQUESTED.load(Ordering::SeqCst) {
                let _ = start_maintenance(active);
            }
        })
        .is_err()
    {
        MAINTENANCE_RUNNING.store(false, Ordering::SeqCst);
        return Err(CoreError::Internal);
    }
    Ok(())
}

#[cfg(all(test, target_os = "macos"))]
mod tests;
