//! Shared, durable selection of the automatic backup directory. External
//! references are opaque OS capabilities and are never interpreted by Rust.
use crate::{
    Status,
    recent_vaults::{lock, private_options, require_private_file},
};
use std::{
    fs::File,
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

#[cfg(all(windows, test))]
pub(crate) struct WindowsLocation {
    pub path: std::path::PathBuf,
    pub is_default: bool,
    pub available: bool,
}

#[cfg(all(windows, test))]
pub(crate) fn windows_location(directory: &Path) -> Result<WindowsLocation, Status> {
    let reference = match load(directory) {
        Ok(reference) => reference,
        Err(Status::NotFound) => Vec::new(),
        Err(error) => return Err(error),
    };
    let is_default = reference.is_empty();
    let path = if is_default {
        directory.join("Backups")
    } else {
        let path = std::str::from_utf8(&reference).map_err(|_| Status::InvalidArgument)?;
        if path.contains('\0') || !Path::new(path).is_absolute() {
            return Err(Status::InvalidArgument);
        }
        path.into()
    };
    let available = (!is_default || std::fs::create_dir_all(&path).is_ok())
        && vault_storage::windows_backup::check_directory(&path).is_ok();
    Ok(WindowsLocation {
        path,
        is_default,
        available,
    })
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
