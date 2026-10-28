//! FRB lifecycle projection from the same registry as the C ABI.
pub struct BridgeHostSession {
    pub handle: u64,
    pub epoch: u64,
    pub unlocked: bool,
}

pub struct BridgeHostState {
    pub generation: u64,
    pub sessions: Vec<BridgeHostSession>,
}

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

pub fn host_state_any_typed() -> Result<BridgeHostState, String> {
    let host = super::hosts()
        .first()
        .map_err(|error| format!("{error:?}"))?;
    let snapshot = host.host_snapshot().map_err(|error| format!("{error:?}"))?;
    Ok(BridgeHostState {
        generation: snapshot.generation,
        sessions: snapshot
            .sessions
            .into_iter()
            .map(|session| BridgeHostSession {
                handle: session.handle,
                epoch: session.epoch,
                unlocked: session.unlocked,
            })
            .collect(),
    })
}
