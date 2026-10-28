//! First typed FRB slice. Runs inside the same crate and registry as the C ABI.
pub fn bridge_abi_version() -> u32 {
    1
}

pub fn host_state(host_handle: u64) -> Result<String, String> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(|error| format!("{error:?}"))?;
    let snapshot = host.host_snapshot().map_err(|error| format!("{error:?}"))?;
    serde_json::to_string(&snapshot).map_err(|_| "snapshot serialization failed".into())
}

pub fn host_state_any() -> Result<String, String> {
    let host = super::hosts()
        .first()
        .map_err(|error| format!("{error:?}"))?;
    let snapshot = host.host_snapshot().map_err(|error| format!("{error:?}"))?;
    serde_json::to_string(&snapshot).map_err(|_| "snapshot serialization failed".into())
}
