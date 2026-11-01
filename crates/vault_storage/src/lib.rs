//! Storage adapters. Default Native has no local writer; callers own IO authority.
#![forbid(unsafe_code)]

#[cfg(all(unix, feature = "dev-fixtures"))]
pub mod fixture;

#[cfg(all(unix, feature = "authorized-storage"))]
pub mod attachment;
#[cfg(all(unix, feature = "authorized-storage"))]
pub mod authorized;
#[cfg(all(unix, feature = "backup-store"))]
pub mod backup;
#[cfg(all(unix, feature = "copy-upgrade"))]
pub mod copy_upgrade;
#[cfg(all(unix, feature = "recovery-store"))]
pub mod creation;
#[cfg(all(unix, any(feature = "dev-fixtures", feature = "authorized-storage")))]
mod fd_directory;
#[cfg(all(unix, feature = "quick-unlock-store"))]
pub mod quick_unlock;
#[cfg(all(unix, feature = "recovery-store"))]
pub mod recovery;
#[cfg(all(unix, feature = "recovery-store"))]
pub mod save_as;
#[cfg(all(unix, any(feature = "dev-fixtures", feature = "authorized-storage")))]
mod transaction;

#[cfg(all(unix, feature = "dev-fixtures"))]
pub mod fd_fixture;

#[cfg(all(unix, feature = "acceptance-probe"))]
pub mod acceptance_probe;
