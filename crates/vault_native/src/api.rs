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

pub struct BridgeEntrySummary {
    pub id: String,
    pub title: Option<String>,
    pub username: Option<String>,
}

pub struct BridgeEntryPage {
    pub epoch: u64,
    pub revision: u64,
    pub offset: u64,
    pub total: u64,
    pub entries: Vec<BridgeEntrySummary>,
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

pub fn entry_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    offset: u64,
) -> Result<BridgeEntryPage, String> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(|error| format!("{error:?}"))?;
    let page = host
        .search(
            vault_application::SessionToken {
                handle: session_handle,
                epoch,
            },
            "",
            offset,
            vault_domain::MAX_PAGE_SIZE,
        )
        .map_err(|error| format!("{error:?}"))?;
    Ok(BridgeEntryPage {
        epoch: page.epoch,
        revision: page.revision,
        offset: page.offset,
        total: page.total,
        entries: page
            .entries
            .into_iter()
            .map(|entry| BridgeEntrySummary {
                id: entry.id,
                title: entry.title,
                username: entry.username,
            })
            .collect(),
    })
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
    use std::sync::{Arc, Barrier};
    use vault_application::{VaultCodec, VaultDocument};
    use vault_domain::{CoreError, EntrySummary};

    struct BlockingCodec {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
    }

    struct BlockingDocument {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
    }

    impl VaultCodec for BlockingCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(BlockingDocument {
                entered: self.entered.clone(),
                resume: self.resume.clone(),
            }))
        }
    }

    impl VaultDocument for BlockingDocument {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }

        fn search(&self, _: &str, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.entered.wait();
            self.resume.wait();
            Ok((
                1,
                vec![EntrySummary {
                    id: "synthetic-entry".into(),
                    title: Some("synthetic-title".into()),
                    username: None,
                }],
            ))
        }
    }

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

    #[test]
    fn typed_entry_page_rejects_result_completed_after_lock_and_shutdown() {
        for shutdown in [false, true] {
            let host_handle = super::super::hosts().create().unwrap();
            let host = super::super::hosts().get(host_handle).unwrap();
            let entered = Arc::new(Barrier::new(2));
            let resume = Arc::new(Barrier::new(2));
            let token = host
                .unlock(
                    &BlockingCodec {
                        entered: entered.clone(),
                        resume: resume.clone(),
                    },
                    b"synthetic",
                    "synthetic",
                )
                .unwrap();
            let reading = std::thread::spawn(move || {
                super::entry_page(host_handle, token.handle, token.epoch, 0)
            });
            entered.wait();
            if shutdown {
                host.shutdown();
            } else {
                host.lock(token.handle).unwrap();
            }
            resume.wait();
            assert!(reading.join().unwrap().is_err());
            assert!(super::entry_page(host_handle, token.handle, token.epoch, 0).is_err());
            host.shutdown();
            super::super::hosts().remove(host_handle).unwrap();
            assert!(super::entry_page(host_handle, token.handle, token.epoch, 0).is_err());
        }
    }
}
