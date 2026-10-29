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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeEntryQueryKind {
    All,
    Search,
    Group,
    Tag,
}

pub struct BridgeEntryQuery {
    pub kind: BridgeEntryQueryKind,
    pub value: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeReadError {
    InvalidArgument,
    InvalidHandle,
    Locked,
    StaleEpoch,
    AuthenticationFailed,
    InvalidDatabase,
    InvalidKeyFile,
    UnsupportedFormat,
    Conflict,
    NotFound,
    ResourceLimit,
    Internal,
}

impl From<vault_domain::CoreError> for BridgeReadError {
    fn from(error: vault_domain::CoreError) -> Self {
        use vault_domain::CoreError;
        match error {
            CoreError::InvalidArgument => Self::InvalidArgument,
            CoreError::InvalidHandle => Self::InvalidHandle,
            CoreError::Locked => Self::Locked,
            CoreError::StaleEpoch => Self::StaleEpoch,
            CoreError::AuthenticationFailed => Self::AuthenticationFailed,
            CoreError::InvalidDatabase => Self::InvalidDatabase,
            CoreError::InvalidKeyFile => Self::InvalidKeyFile,
            CoreError::UnsupportedFormat => Self::UnsupportedFormat,
            CoreError::Conflict => Self::Conflict,
            CoreError::NotFound => Self::NotFound,
            CoreError::ResourceLimit => Self::ResourceLimit,
            CoreError::Internal => Self::Internal,
        }
    }
}

impl std::fmt::Display for BridgeReadError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(formatter, "{self:?}")
    }
}

impl std::error::Error for BridgeReadError {}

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

pub fn host_state_any_typed() -> Result<BridgeHostState, BridgeReadError> {
    let host = super::hosts().first().map_err(BridgeReadError::from)?;
    let snapshot = host.host_snapshot().map_err(BridgeReadError::from)?;
    Ok(project_host_state(snapshot))
}

pub fn host_state_typed(host_handle: u64) -> Result<BridgeHostState, BridgeReadError> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let snapshot = host.host_snapshot().map_err(BridgeReadError::from)?;
    Ok(project_host_state(snapshot))
}

pub fn entry_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    offset: u64,
) -> Result<BridgeEntryPage, BridgeReadError> {
    query_entry_page(
        host_handle,
        session_handle,
        epoch,
        offset,
        BridgeEntryQuery {
            kind: BridgeEntryQueryKind::All,
            value: String::new(),
        },
    )
}

pub fn query_entry_page(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    offset: u64,
    query: BridgeEntryQuery,
) -> Result<BridgeEntryPage, BridgeReadError> {
    let host = super::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let token = vault_application::SessionToken {
        handle: session_handle,
        epoch,
    };
    let page = match query.kind {
        BridgeEntryQueryKind::All => {
            if !query.value.is_empty() {
                return Err(BridgeReadError::InvalidArgument);
            }
            host.search(token, "", offset, vault_domain::MAX_PAGE_SIZE)
        }
        BridgeEntryQueryKind::Search => {
            host.search(token, &query.value, offset, vault_domain::MAX_PAGE_SIZE)
        }
        BridgeEntryQueryKind::Group => {
            host.page_in_group(token, &query.value, offset, vault_domain::MAX_PAGE_SIZE)
        }
        BridgeEntryQueryKind::Tag => {
            host.page_by_tag(token, &query.value, offset, vault_domain::MAX_PAGE_SIZE)
        }
    }
    .map_err(BridgeReadError::from)?;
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

        fn page_in_group(
            &self,
            _: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.search("group", offset, limit)
        }
        fn entries_by_tag(
            &self,
            _: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.search("tag", offset, limit)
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

    struct RoutingCodec;
    struct RoutingDocument;
    impl VaultCodec for RoutingCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(RoutingDocument))
        }
    }
    impl RoutingDocument {
        fn result(
            kind: &str,
            value: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            assert_eq!(offset, 7);
            assert_eq!(limit, vault_domain::MAX_PAGE_SIZE);
            Ok((
                9,
                vec![EntrySummary {
                    id: format!("{kind}:{value}"),
                    title: None,
                    username: None,
                }],
            ))
        }
    }
    impl VaultDocument for RoutingDocument {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            unreachable!()
        }
        fn search(
            &self,
            value: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Self::result("search", value, offset, limit)
        }
        fn page_in_group(
            &self,
            value: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Self::result("group", value, offset, limit)
        }
        fn entries_by_tag(
            &self,
            value: &str,
            offset: u64,
            limit: u32,
        ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Self::result("tag", value, offset, limit)
        }
    }

    #[test]
    fn typed_query_routes_values_and_preserves_page_contract() {
        use super::{BridgeEntryQuery, BridgeEntryQueryKind as Kind, BridgeReadError};
        let handle = super::super::hosts().create().unwrap();
        let host = super::super::hosts().get(handle).unwrap();
        let token = host
            .unlock(&RoutingCodec, b"synthetic", "synthetic")
            .unwrap();
        for (kind, value, expected) in [
            (Kind::All, "", "search:"),
            (Kind::Search, "needle", "search:needle"),
            (Kind::Group, "group-id", "group:group-id"),
            (Kind::Tag, "tag-name", "tag:tag-name"),
        ] {
            let page = super::query_entry_page(
                handle,
                token.handle,
                token.epoch,
                7,
                BridgeEntryQuery {
                    kind,
                    value: value.into(),
                },
            )
            .unwrap();
            assert_eq!(
                (page.epoch, page.revision, page.offset, page.total),
                (token.epoch, 0, 7, 9)
            );
            assert_eq!(page.entries.len(), 1);
            assert_eq!(page.entries[0].id, expected);
        }
        for (kind, value) in [
            (Kind::All, "invalid".into()),
            (Kind::Search, "x".repeat(4097)),
            (Kind::Group, "x".repeat(257)),
            (Kind::Tag, String::new()),
            (Kind::Tag, "x".repeat(129)),
        ] {
            assert!(matches!(
                super::query_entry_page(
                    handle,
                    token.handle,
                    token.epoch,
                    7,
                    BridgeEntryQuery { kind, value }
                ),
                Err(BridgeReadError::InvalidArgument)
            ));
        }
        for limit in [0, vault_domain::MAX_PAGE_SIZE + 1] {
            assert!(matches!(
                host.page_by_tag(token, "synthetic", 7, limit),
                Err(CoreError::InvalidArgument)
            ));
        }
        host.shutdown();
        super::super::hosts().remove(handle).unwrap();
    }

    #[test]
    fn typed_snapshot_resolves_explicit_host_and_rejects_removed_handle() {
        let first = super::super::hosts().create().unwrap();
        let second = super::super::hosts().create().unwrap();
        assert!(super::host_state_typed(first).is_ok());
        assert!(super::host_state_typed(second).is_ok());
        super::super::hosts().remove(first).unwrap();
        assert!(matches!(
            super::host_state_typed(first),
            Err(super::BridgeReadError::InvalidHandle)
        ));
        assert!(super::host_state_typed(second).is_ok());
        super::super::hosts().remove(second).unwrap();
    }

    #[test]
    fn typed_entry_page_rejects_result_completed_after_lock_and_shutdown() {
        for kind in [
            super::BridgeEntryQueryKind::All,
            super::BridgeEntryQueryKind::Search,
            super::BridgeEntryQueryKind::Group,
            super::BridgeEntryQueryKind::Tag,
        ] {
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
                    super::query_entry_page(
                        host_handle,
                        token.handle,
                        token.epoch,
                        0,
                        super::BridgeEntryQuery {
                            kind,
                            value: if kind == super::BridgeEntryQueryKind::All {
                                String::new()
                            } else {
                                "synthetic".into()
                            },
                        },
                    )
                });
                entered.wait();
                if shutdown {
                    host.shutdown();
                } else {
                    host.lock(token.handle).unwrap();
                }
                resume.wait();
                let expected = if shutdown {
                    super::BridgeReadError::InvalidHandle
                } else {
                    super::BridgeReadError::StaleEpoch
                };
                assert!(matches!(reading.join().unwrap(), Err(error) if error == expected));
                assert!(super::entry_page(host_handle, token.handle, token.epoch, 0).is_err());
                host.shutdown();
                super::super::hosts().remove(host_handle).unwrap();
                assert!(matches!(
                    super::entry_page(host_handle, token.handle, token.epoch, 0),
                    Err(super::BridgeReadError::InvalidHandle)
                ));
            }
        }
    }
}
