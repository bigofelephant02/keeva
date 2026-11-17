//! Storage adapters. Default Native has no local writer; callers own IO authority.
#![deny(unsafe_code)]

#[cfg(all(unix, feature = "dev-fixtures"))]
pub mod fixture;

#[cfg(all(unix, feature = "authorized-storage"))]
pub mod attachment;
#[cfg(all(unix, feature = "authorized-storage"))]
pub mod authorized;
#[cfg(all(unix, feature = "backup-store"))]
pub mod backup;
#[cfg(all(unix, feature = "recovery-store"))]
pub mod creation;
#[cfg(all(windows, feature = "windows-create"))]
pub mod windows_attachment;
#[cfg(all(windows, feature = "windows-create"))]
pub mod windows_creation;
#[cfg(all(windows, feature = "windows-create"))]
mod windows_file;
#[cfg(all(windows, feature = "windows-create"))]
pub use windows_file::is_windows_file_component;
#[cfg(any(
    all(unix, feature = "quick-unlock-store"),
    all(windows, feature = "windows-transaction")
))]
pub mod enrollment_proofs;
#[cfg(all(unix, any(feature = "dev-fixtures", feature = "authorized-storage")))]
mod fd_directory;
#[cfg(all(unix, feature = "quick-unlock-store"))]
pub mod quick_unlock;
#[cfg(all(unix, feature = "recovery-store"))]
pub mod recovery;
#[cfg(any(
    all(unix, any(feature = "dev-fixtures", feature = "authorized-storage")),
    all(windows, feature = "windows-transaction")
))]
mod transaction;

#[cfg(all(windows, feature = "windows-transaction"))]
pub mod windows_transaction;

#[cfg(all(unix, feature = "dev-fixtures"))]
pub mod fd_fixture;

#[cfg(all(unix, feature = "acceptance-probe"))]
pub mod acceptance_probe;

#[cfg(all(windows, feature = "windows-create"))]
pub mod windows_backup;

#[cfg(all(windows, feature = "windows-create"))]
pub mod windows_recovery;
