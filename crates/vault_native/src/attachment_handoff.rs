use crate::api::{
    BridgeAttachmentRetirementScope as Scope, BridgeReadError, BridgeSaveScopeReply,
    BridgeStagedAttachment,
};
use futures::{future::BoxFuture, lock::Mutex as AsyncMutex};
use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex},
};

pub(crate) const MAX_WORKSPACE_ATTACHMENTS: usize = 8;

pub(crate) fn workspace_attachment_count_allowed(count: usize) -> bool {
    count <= MAX_WORKSPACE_ATTACHMENTS
}

pub(crate) enum Admission {
    Accepted,
    Duplicate,
    Rejected(BridgeReadError),
}

#[derive(Default)]
pub(crate) struct Owner {
    tokens: BTreeMap<String, String>,
    scope: Option<Scope>,
    retired: bool,
    pub(crate) scope_close: Option<Close>,
}

impl Owner {
    pub(crate) fn bind_scope(&mut self, scope: Scope) -> Result<(), BridgeReadError> {
        if *self.scope.get_or_insert(scope) == scope {
            Ok(())
        } else {
            Err(BridgeReadError::InvalidHandle)
        }
    }

    pub(crate) fn admit(&mut self, item: &BridgeStagedAttachment, live: bool) -> Admission {
        let Some(token) = item.token.as_ref().filter(|token| !token.is_empty()) else {
            return Admission::Rejected(BridgeReadError::InvalidArgument);
        };
        if self.tokens.contains_key(token) {
            return Admission::Duplicate;
        }
        let Some(name) = &item.name else {
            return Admission::Rejected(BridgeReadError::InvalidArgument);
        };
        if self.retired || !live || item.bytes.is_none() {
            return Admission::Rejected(BridgeReadError::InvalidArgument);
        }
        if self.tokens.values().any(|pending| pending == name) {
            return Admission::Rejected(BridgeReadError::Conflict);
        }
        if let Err(error) = self.check_pick_capacity() {
            return Admission::Rejected(error);
        }
        self.tokens.insert(token.clone(), name.clone());
        Admission::Accepted
    }

    pub(crate) fn check_pick_capacity(&self) -> Result<(), BridgeReadError> {
        if !workspace_attachment_count_allowed(self.tokens.len() + 1) {
            return Err(BridgeReadError::ResourceLimit);
        }
        Ok(())
    }

    pub(crate) fn owns(&self, token: &str) -> bool {
        !self.retired && self.tokens.contains_key(token)
    }

    pub(crate) fn has_live_session(&self) -> bool {
        self.scope.as_ref().is_some_and(live)
    }

    pub(crate) fn is_retired(&self) -> bool {
        self.retired
    }

    pub(crate) fn transfer(&mut self, token: &str) -> bool {
        self.tokens.remove(token).is_some()
    }

    pub(crate) fn retire(&mut self, consumed: bool) -> Option<Vec<String>> {
        if std::mem::replace(&mut self.retired, true) {
            return None;
        }
        let tokens = std::mem::take(&mut self.tokens);
        Some(if consumed {
            Vec::new()
        } else {
            tokens.into_keys().collect()
        })
    }
}

type Discard = Box<dyn Fn(Vec<String>) -> BoxFuture<'static, bool> + Send + Sync>;
pub(crate) type Close = Box<dyn Fn() -> BoxFuture<'static, bool> + Send + Sync>;

struct Effects {
    tokens: Vec<String>,
    discard: Discard,
    close: Option<Close>,
}

struct Retirement {
    scope: Scope,
    effects: AsyncMutex<Effects>,
}

static PENDING: Mutex<Vec<Arc<Retirement>>> = Mutex::new(Vec::new());

pub(crate) fn live(scope: &Scope) -> bool {
    crate::hosts().get(scope.host).is_ok_and(|host| {
        host.session_revision(vault_application::SessionToken {
            handle: scope.session,
            epoch: scope.epoch,
        })
        .is_ok()
    })
}

pub(crate) fn revoke(host: u64, session: Option<(u64, Option<u64>)>) {
    PENDING
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .retain(|pending| {
            pending.scope.host != host
                || session.is_some_and(|(session, epoch)| {
                    pending.scope.session != session
                        || epoch.is_some_and(|epoch| pending.scope.epoch != epoch)
                })
        });
}

async fn finish(
    pending: &Arc<Retirement>,
    live: impl Fn(&Scope) -> bool,
) -> Result<bool, BridgeReadError> {
    let mut effects = pending.effects.lock().await;
    if live(&pending.scope) {
        if !effects.tokens.is_empty() {
            if !(effects.discard)(effects.tokens.clone()).await {
                return Ok(false);
            }
            effects.tokens.clear();
        }
        if live(&pending.scope)
            && let Some(close) = &effects.close
            && !close().await
        {
            return Ok(false);
        }
    }
    effects.tokens.clear();
    effects.close = None;
    PENDING
        .lock()
        .map_err(|_| BridgeReadError::Internal)?
        .retain(|queued| !Arc::ptr_eq(queued, pending));
    Ok(true)
}

fn queue_retirement(
    scope: Scope,
    tokens: Vec<String>,
    discard: Discard,
    close: Option<Close>,
) -> Result<Option<Arc<Retirement>>, BridgeReadError> {
    let pending = Arc::new(Retirement {
        scope,
        effects: AsyncMutex::new(Effects {
            tokens,
            discard,
            close,
        }),
    });
    let mut queue = PENDING.lock().map_err(|_| BridgeReadError::Internal)?;
    if !live(&pending.scope) {
        return Ok(None);
    }
    queue.push(pending.clone());
    Ok(Some(pending))
}

pub(crate) fn defer_close(scope: Scope, close: Close) -> Result<(), BridgeReadError> {
    queue_retirement(
        scope,
        Vec::new(),
        Box::new(|_| Box::pin(std::future::ready(true))),
        Some(close),
    )?;
    Ok(())
}

pub(crate) async fn enqueue(
    scope: Scope,
    tokens: Vec<String>,
    discard: Discard,
    close: Option<Close>,
) -> Result<(), BridgeReadError> {
    // Failure leaves the exact job in Rust. The next scope acquisition
    // retries it before borrowing any new writer for this session.
    if let Some(pending) = queue_retirement(scope, tokens, discard, close)? {
        finish(&pending, live).await?;
    }
    Ok(())
}

pub(crate) async fn retry(scope: Scope) -> Result<(), BridgeReadError> {
    let jobs: Vec<_> = PENDING
        .lock()
        .map_err(|_| BridgeReadError::Internal)?
        .iter()
        .filter(|pending| pending.scope == scope)
        .cloned()
        .collect();
    for pending in jobs {
        if !finish(&pending, live).await? {
            return Err(BridgeReadError::StorageUnavailable);
        }
    }
    Ok(())
}

pub(crate) async fn retry_current<F: std::future::Future<Output = bool>>(
    scope: Scope,
    current: impl Fn() -> F,
) -> Result<(), BridgeReadError> {
    if !current().await || !live(&scope) {
        return Err(BridgeReadError::StaleEpoch);
    }
    let cleanup = retry(scope).await;
    if !current().await || !live(&scope) {
        return Err(BridgeReadError::StaleEpoch);
    }
    cleanup
}

pub(crate) async fn prepare_write_scope<O, OF, C, CF>(
    scope: Scope,
    open: O,
    current: C,
) -> BridgeSaveScopeReply
where
    O: Fn() -> OF,
    OF: std::future::Future<Output = BridgeSaveScopeReply>,
    C: Fn() -> CF,
    CF: std::future::Future<Output = bool>,
{
    let failure = |code: &str| BridgeSaveScopeReply {
        request: None,
        failure: Some(code.into()),
    };
    match retry_current(scope, &current).await {
        Ok(()) => {}
        Err(BridgeReadError::StaleEpoch) => return failure("core_4"),
        Err(_) => return failure("attachment_unavailable"),
    }
    let reply = open().await;
    if !current().await || !live(&scope) {
        return failure("core_4");
    }
    if reply.failure.is_some()
        || reply.request.is_some_and(|request| {
            (request.host_handle, request.session_handle, request.epoch)
                == (scope.host, scope.session, scope.epoch)
                && request.writer != 0
                && request.registration != 0
        })
    {
        reply
    } else {
        failure("save_scope_invalid")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn failed_close_keeps_the_receipt_without_replaying_discard() {
        use futures::executor::block_on;
        use std::sync::atomic::{AtomicUsize, Ordering};

        let discards = Arc::new(AtomicUsize::new(0));
        let closes = Arc::new(AtomicUsize::new(0));
        let pending = Arc::new(Retirement {
            scope: Scope {
                host: 1,
                session: 2,
                epoch: 3,
            },
            effects: AsyncMutex::new(Effects {
                tokens: vec!["synthetic".into()],
                discard: Box::new({
                    let discards = discards.clone();
                    move |_| {
                        Box::pin(std::future::ready(
                            discards.fetch_add(1, Ordering::SeqCst) == 0,
                        ))
                    }
                }),
                close: Some(Box::new({
                    let closes = closes.clone();
                    move || {
                        Box::pin(std::future::ready(
                            closes.fetch_add(1, Ordering::SeqCst) > 0,
                        ))
                    }
                })),
            }),
        });
        assert!(!block_on(finish(&pending, |_| true)).unwrap());
        assert!(block_on(finish(&pending, |_| true)).unwrap());
        assert!(block_on(finish(&pending, |_| false)).unwrap());
        assert_eq!(discards.load(Ordering::SeqCst), 1);
        assert_eq!(closes.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn duplicate_attachment_name_preserves_the_first_token_until_removed() {
        let attachment = |token: &str| BridgeStagedAttachment {
            name: Some("synthetic.bin".into()),
            bytes: Some(0),
            token: Some(token.into()),
        };
        let mut owner = Owner::default();
        assert!(matches!(
            owner.admit(&attachment("first"), true),
            Admission::Accepted
        ));
        assert!(matches!(
            owner.admit(&attachment("first"), true),
            Admission::Duplicate
        ));
        assert!(matches!(
            owner.admit(&attachment("second"), true),
            Admission::Rejected(BridgeReadError::Conflict)
        ));
        assert!(owner.owns("first"));
        assert!(!owner.owns("second"));
        assert!(owner.transfer("first"));
        assert!(matches!(
            owner.admit(&attachment("replacement"), true),
            Admission::Accepted
        ));
        assert_eq!(owner.retire(false), Some(vec!["replacement".into()]));
    }

    #[test]
    fn retirement_rejects_late_results_and_only_releases_unconsumed_tokens() {
        let attachment = |token: &str| BridgeStagedAttachment {
            name: Some(format!("synthetic-{token}.bin")),
            bytes: Some(0),
            token: Some(token.into()),
        };
        let mut owner = Owner::default();
        assert!(matches!(
            owner.admit(&attachment("apply"), true),
            Admission::Accepted
        ));
        assert!(matches!(
            owner.admit(&attachment("apply"), true),
            Admission::Duplicate
        ));
        assert!(matches!(
            owner.admit(&attachment("remove"), true),
            Admission::Accepted
        ));
        assert!(owner.transfer("apply"));
        assert_eq!(owner.retire(false), Some(vec!["remove".into()]));
        assert!(matches!(
            owner.admit(&attachment("late"), true),
            Admission::Rejected(BridgeReadError::InvalidArgument)
        ));
        assert_eq!(owner.retire(false), None);
    }
}
