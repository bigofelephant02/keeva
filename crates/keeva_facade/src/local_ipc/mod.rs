//! Pure-Rust local IPC server shared across desktop platforms.
//!
//! Frame format matches Chrome Native Messaging: 4-byte little-endian length
//! header followed by payload bytes (maximum 96 KiB). All frame buffers are
//! held in `Zeroizing<Vec<u8>>`.

use std::sync::Arc;

use keeva_platform::{FileError, LocalIpcEvent};

#[allow(dead_code)]
pub(crate) const MAX_FRAME_SIZE: usize = 96 * 1024;
#[allow(dead_code)]
pub(crate) const MAX_CONNECTIONS: usize = 8;
#[allow(dead_code)]
pub(crate) const MAX_PENDING_EVENTS: usize = 32;
#[allow(dead_code)]
pub(crate) const SEND_TIMEOUT_MS: u64 = 2_000;
#[allow(dead_code)]
pub(crate) const PEER_HELPER_MACOS: &str = "tech.taicheng.keeva.bridge";
#[allow(dead_code)]
pub(crate) const PEER_HELPER_DESKTOP: &str = "keeva-native-messaging-host";

pub(crate) type EventSink = Arc<dyn Fn(LocalIpcEvent) + Send + Sync>;

#[allow(dead_code)]
pub(crate) fn validate_endpoint(endpoint: &str) -> Result<(), FileError> {
    if endpoint.is_empty()
        || matches!(endpoint, "." | "..")
        || endpoint.contains(['/', '\\', '\0'])
        || endpoint.chars().any(char::is_control)
    {
        return Err(FileError::InvalidReference);
    }
    Ok(())
}

#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows", test))]
pub(crate) mod framing;

#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
pub(crate) use macos::LocalIpcServer;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
pub(crate) use linux::LocalIpcServer;

#[cfg(target_os = "windows")]
mod windows;
#[cfg(target_os = "windows")]
pub(crate) use windows::LocalIpcServer;

#[cfg(not(any(target_os = "macos", target_os = "linux", target_os = "windows")))]
mod stub;
#[cfg(not(any(target_os = "macos", target_os = "linux", target_os = "windows")))]
pub(crate) use stub::LocalIpcServer;
