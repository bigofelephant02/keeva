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
    Ok(project_host_state(snapshot))
}

pub fn host_state_typed(host_handle: u64) -> Result<BridgeHostState, String> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(|error| format!("{error:?}"))?;
    let snapshot = host.host_snapshot().map_err(|error| format!("{error:?}"))?;
    Ok(project_host_state(snapshot))
}

fn project_host_state(snapshot: vault_domain::HostStateSnapshot) -> BridgeHostState {
    BridgeHostState {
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
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn typed_snapshot_resolves_explicit_host_and_rejects_removed_handle() {
        let first = super::super::hosts().create().unwrap();
        let second = super::super::hosts().create().unwrap();
        assert!(super::host_state_typed(first).is_ok());
        assert!(super::host_state_typed(second).is_ok());
        super::super::hosts().remove(first).unwrap();
        assert!(super::host_state_typed(first).is_err());
        assert!(super::host_state_typed(second).is_ok());
        super::super::hosts().remove(second).unwrap();
    }
}
