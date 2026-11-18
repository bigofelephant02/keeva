//! Shared, durable selection of the automatic backup directory. External
//! references stay opaque to shared policy; only the OS capability adapter
//! resolves their platform representation.
use crate::{
    Status,
    recent_vaults::{lock, private_options, require_private_file},
};
#[cfg(unix)]
use std::fs::File;
use std::{
    io::{ErrorKind, Read, Write},
    path::Path,
};

const INDEX: &str = "backup-location-v1";
const LOCK: &str = "backup-location.lock";
pub(crate) const MAX_REFERENCE: usize = 1024 * 1024 + 65536;

pub(crate) fn load(directory: &Path) -> Result<Vec<u8>, Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    load_locked(directory)
}

fn load_locked(directory: &Path) -> Result<Vec<u8>, Status> {
    let file = match private_options().open(directory.join(INDEX)) {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => return Err(Status::NotFound),
        Err(_) => return Err(Status::StorageUnavailable),
    };
    require_private_file(&file).map_err(|_| Status::StorageUnavailable)?;
    let mut data = Vec::new();
    file.take(MAX_REFERENCE as u64 + 2)
        .read_to_end(&mut data)
        .map_err(|_| Status::StorageUnavailable)?;
    match data.split_first() {
        Some((0, [])) => Ok(Vec::new()),
        Some((1, reference)) if !reference.is_empty() && reference.len() <= MAX_REFERENCE => {
            Ok(reference.to_vec())
        }
        _ => Err(Status::InvalidArgument),
    }
}

pub(crate) fn save(directory: &Path, reference: &[u8], migrate_only: bool) -> Result<(), Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    save_locked(directory, reference, migrate_only)
}

fn save_locked(directory: &Path, reference: &[u8], migrate_only: bool) -> Result<(), Status> {
    let path = directory.join(INDEX);
    if migrate_only && path.symlink_metadata().is_ok() {
        return Ok(());
    }
    let mut staged =
        tempfile::NamedTempFile::new_in(directory).map_err(|_| Status::StorageUnavailable)?;
    staged
        .write_all(&[u8::from(!reference.is_empty())])
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .write_all(reference)
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .as_file()
        .sync_all()
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .persist(path)
        .map_err(|_| Status::StorageUnavailable)?;
    #[cfg(unix)]
    File::open(directory)
        .and_then(|file| file.sync_all())
        .map_err(|_| Status::StorageUnavailable)?;
    Ok(())
}

/// The selected directory cannot change while a save holds a lease. Hosts
/// carry their own OS references and report availability for that generation.
pub(crate) struct SelectionState(std::sync::Mutex<Selection>);

struct Selection {
    generation: u64,
    next_generation: u64,
    active: u64,
    changing: Option<u64>,
    available: bool,
}

impl SelectionState {
    pub(crate) fn new() -> Self {
        Self(std::sync::Mutex::new(Selection {
            generation: 1,
            next_generation: 1,
            active: 0,
            changing: None,
            available: false,
        }))
    }

    pub(crate) fn can_change(&self) -> bool {
        self.0
            .lock()
            .is_ok_and(|state| state.active == 0 && state.changing.is_none())
    }

    pub(crate) fn change(
        &self,
        prepare: impl FnOnce() -> Result<(), Status>,
    ) -> Result<(), Status> {
        let (next, _) = self.transition(1, 0, 0)?;
        match prepare() {
            Ok(()) => self.transition(2, next, 0).map(|_| ()),
            Err(error) => {
                self.transition(3, next, 0)?;
                Err(error)
            }
        }
    }

    pub(crate) fn transition(
        &self,
        action: u32,
        expected: u64,
        observation: u32,
    ) -> Result<(u64, bool), Status> {
        let mut state = self.0.lock().map_err(|_| Status::Internal)?;
        match action {
            0 => {} // Snapshot
            1 => {
                // Begin change
                if state.changing.is_some() || state.active != 0 {
                    return Err(Status::Conflict);
                }
                let next = state
                    .next_generation
                    .checked_add(1)
                    .ok_or(Status::ResourceLimit)?;
                state.next_generation = next;
                state.changing = Some(next);
                return Ok((next, state.available));
            }
            2 | 3 => {
                // Publish or cancel change
                if state.changing != Some(expected) {
                    return Err(Status::StaleEpoch);
                }
                if action == 2 {
                    state.generation = expected;
                    state.available = true;
                }
                state.changing = None;
            }
            4 | 5 => {
                // Acquire lease, optionally only when idle
                if expected != 0 && expected != state.generation {
                    return Err(Status::StaleEpoch);
                }
                if state.changing.is_some() || action == 5 && state.active != 0 {
                    return Err(Status::Conflict);
                }
                state.active = state.active.checked_add(1).ok_or(Status::ResourceLimit)?;
            }
            6 => {
                // Check live generation
                if state.changing.is_some() || expected != state.generation {
                    return Err(Status::StaleEpoch);
                }
            }
            7 => {
                // Release lease and apply its platform observation
                if observation > 2 || state.active == 0 || expected != state.generation {
                    return Err(Status::InvalidArgument);
                }
                state.active -= 1;
                if observation != 0 {
                    state.available = observation == 2;
                }
            }
            _ => return Err(Status::InvalidArgument),
        }
        Ok((state.generation, state.available))
    }
}

/// Verify the exact committed reference, including a lost persistence reply.
pub(crate) fn select(
    directory: &Path,
    reference: &[u8],
    validate: impl FnOnce() -> Result<(), Status>,
) -> Result<(), Status> {
    validate()?;
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    let write = save_locked(directory, reference, false);
    match load_locked(directory) {
        Ok(actual) if actual == reference => Ok(()),
        Ok(_) | Err(Status::NotFound) => write.and(Err(Status::CommitUncertain)),
        Err(_) => Err(Status::CommitUncertain),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backup_change_waits_for_leases_and_commits_only_after_preparation() {
        let state = SelectionState::new();
        assert!(state.can_change());
        let (original, _) = state.transition(4, 0, 0).unwrap();
        assert!(!state.can_change());
        assert_eq!(
            state.change(|| panic!("a leased selection cannot change")),
            Err(Status::Conflict)
        );
        state.transition(7, original, 2).unwrap();

        assert!(state.can_change());
        assert_eq!(
            state.change(|| {
                assert!(!state.can_change());
                Err(Status::StorageUnavailable)
            }),
            Err(Status::StorageUnavailable)
        );
        assert!(state.can_change());
        assert_eq!(state.transition(0, 0, 0), Ok((original, true)));
        state.change(|| Ok(())).unwrap();
        assert_eq!(state.transition(4, original, 0), Err(Status::StaleEpoch));
    }

    #[test]
    fn explicit_default_cannot_be_replaced_by_a_late_legacy_reference() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        assert!(matches!(load(directory), Err(Status::NotFound)));
        save(directory, b"synthetic-platform-reference", true).unwrap();
        assert_eq!(load(directory).unwrap(), b"synthetic-platform-reference");
        save(directory, b"", false).unwrap();
        save(directory, b"late-legacy", true).unwrap();
        assert!(load(directory).unwrap().is_empty());
    }
}

/// Shared change and lease guards. Dropping an unfinished request retires only
/// its own generation, including cancellation after a platform picker returns.
#[cfg(any(windows, test))]
pub(crate) struct SelectionChange {
    state: std::sync::Arc<SelectionState>,
    generation: u64,
    finished: bool,
}
#[cfg(any(windows, test))]
impl SelectionState {
    pub(crate) fn begin_change(self: &std::sync::Arc<Self>) -> Result<SelectionChange, Status> {
        let (generation, _) = self.transition(1, 0, 0)?;
        Ok(SelectionChange {
            state: self.clone(),
            generation,
            finished: false,
        })
    }
    pub(crate) fn lease(self: &std::sync::Arc<Self>) -> Result<SelectionLease, Status> {
        let (generation, _) = self.transition(4, 0, 0)?;
        Ok(SelectionLease {
            state: self.clone(),
            generation,
            observation: std::cell::Cell::new(0),
        })
    }
}
#[cfg(any(windows, test))]
impl SelectionChange {
    pub(crate) fn commit(
        mut self,
        prepare: impl FnOnce() -> Result<(), Status>,
    ) -> Result<(), Status> {
        prepare()?;
        self.state.transition(2, self.generation, 0)?;
        self.finished = true;
        Ok(())
    }
}
#[cfg(any(windows, test))]
impl Drop for SelectionChange {
    fn drop(&mut self) {
        if !self.finished {
            let _ = self.state.transition(3, self.generation, 0);
        }
    }
}
#[cfg(any(windows, test))]
pub(crate) struct SelectionLease {
    state: std::sync::Arc<SelectionState>,
    generation: u64,
    observation: std::cell::Cell<u32>,
}
#[cfg(any(windows, test))]
impl SelectionLease {
    pub(crate) fn check(&self) -> Result<(), Status> {
        self.state.transition(6, self.generation, 0).map(|_| ())
    }
    pub(crate) fn observe(&self, available: bool) {
        self.observation.set(if available { 2 } else { 1 });
    }
}
#[cfg(any(windows, test))]
impl Drop for SelectionLease {
    fn drop(&mut self) {
        let _ = self
            .state
            .transition(7, self.generation, self.observation.get());
    }
}
#[cfg(any(
    all(unix, feature = "local-product"),
    all(windows, any(test, feature = "windows-local-write"))
))]
pub(crate) fn vault_id(id: vault_application::save::RecoveryId) -> String {
    id.bytes()[..8]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

#[cfg(test)]
mod lease_tests {
    use super::*;
    use std::sync::Arc;
    #[test]
    fn cancelled_location_change_retires_only_its_reservation() {
        let state = Arc::new(SelectionState::new());
        let before = state.transition(0, 0, 0).unwrap();
        let change = state.begin_change().unwrap();
        assert!(matches!(state.lease(), Err(Status::Conflict)));
        drop(change);
        assert_eq!(state.transition(0, 0, 0).unwrap(), before);
        let change = state.begin_change().unwrap();
        change.commit(|| Ok(())).unwrap();
        assert_ne!(state.transition(0, 0, 0).unwrap().0, before.0);
    }
    #[test]
    fn active_backup_lease_blocks_destination_change_until_exact_release() {
        let state = Arc::new(SelectionState::new());
        let lease = state.lease().unwrap();
        assert!(matches!(state.begin_change(), Err(Status::Conflict)));
        lease.check().unwrap();
        lease.observe(false);
        drop(lease);
        assert!(state.can_change());
        state.begin_change().unwrap().commit(|| Ok(())).unwrap();
        assert!(state.transition(0, 0, 0).unwrap().1);
    }
}
