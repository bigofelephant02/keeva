//! Synthetic typed unlocks; assertions never print credentials or field values.
use super::*;
use std::sync::{
    Mutex,
    atomic::{AtomicUsize, Ordering},
};
struct Fixture {
    owner: u64,
    host: Arc<CoreHost>,
    source: u64,
    bytes: Vec<u8>,
    entry_id: String,
}
impl Fixture {
    fn new(password: &str) -> Self {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let entry_id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected("Title", "synthetic unlock entry");
            entry.add_attachment("synthetic.bin", keepass::db::Value::Unprotected(vec![1]));
            entry.id().uuid().to_string()
        };
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password(password),
        )
        .unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let source = host.source_create().unwrap();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, &bytes).unwrap();
        Self {
            owner,
            host,
            source,
            bytes,
            entry_id,
        }
    }
    fn unlock(
        &self,
        password: &str,
        editable: bool,
    ) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
        let mut attempt = 0;
        assert_eq!(
            unsafe { attempts::kl_unlock_attempt_register(self.owner, self.source, &mut attempt) },
            0
        );
        let result =
            crate::api::unlock_vault(self.owner, self.source, password.into(), editable, attempt);
        if let Ok(value) = &result {
            assert_eq!(
                attempts::kl_unlock_attempt_claim(
                    self.owner,
                    self.source,
                    attempt,
                    crate::KlSessionToken {
                        handle: value.session_handle,
                        epoch: value.epoch
                    }
                ),
                0
            );
        }
        let _ = attempts::kl_unlock_attempt_close(self.owner, self.source, attempt);
        result
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn real_password_and_explicit_empty_password_share_host_and_readonly_boundary() {
    let _gate = gate();
    for password in ["fixture-only", ""] {
        let f = Fixture::new(password);
        for editable in [false, true] {
            let result = f.unlock(password, editable).unwrap();
            assert_eq!(result.host, f.owner);
            assert_eq!(result.source, f.source);
            assert_eq!(result.epoch, 1);
            assert_eq!(
                result.editable,
                editable && cfg!(all(target_os = "macos", feature = "local-product"))
            );
            assert!(
                f.host
                    .page(
                        SessionToken {
                            handle: result.session_handle,
                            epoch: result.epoch
                        },
                        0,
                        1
                    )
                    .is_ok()
            );
            crate::api::abandon_vault_unlock(f.owner, result.session_handle, result.epoch).unwrap();
        }
        assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
    }
}
#[test]
fn real_authentication_budget_and_foreign_source_errors_are_stable() {
    let _gate = gate();
    let f = Fixture::new("fixture-only");
    let other = Fixture::new("fixture-only");
    assert!(matches!(
        f.unlock("incorrect-synthetic", true),
        Err(BridgeUnlockError::AuthenticationFailed)
    ));
    assert!(matches!(
        f.unlock(&"x".repeat(vault_kdbx::MAX_PASSWORD_BYTES + 1), false),
        Err(BridgeUnlockError::ResourceLimit)
    ));
    assert!(matches!(
        unlock(other.owner, f.source, "fixture-only", true),
        Err(BridgeUnlockError::InvalidHandle)
    ));
    assert!(matches!(
        unlock(0, f.source, "fixture-only", false),
        Err(BridgeUnlockError::InvalidHandle)
    ));
    assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
}
struct Model {
    name: Option<String>,
}
impl vault_application::VaultDocument for Model {
    fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
        Ok((0, Vec::new()))
    }
    fn vault_name(&self) -> Option<&str> {
        self.name.as_deref()
    }
}
struct Codec {
    failure: Option<CoreError>,
    calls: Arc<AtomicUsize>,
    hook: Mutex<Option<Box<dyn FnOnce() + Send>>>,
    oversized_name: bool,
    real: bool,
}
impl Codec {
    fn new(failure: Option<CoreError>) -> Self {
        Self {
            failure,
            calls: Arc::new(AtomicUsize::new(0)),
            hook: Mutex::new(None),
            oversized_name: false,
            real: false,
        }
    }
}
impl VaultCodec for Codec {
    fn unlock(
        &self,
        bytes: &[u8],
        password: &str,
    ) -> Result<Box<dyn vault_application::VaultDocument>, CoreError> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        let hook = self.hook.lock().unwrap().take();
        if let Some(hook) = hook {
            hook();
        }
        if let Some(error) = self.failure {
            return Err(error);
        }
        if self.real {
            return vault_kdbx::KdbxCodec.unlock(bytes, password);
        }
        Ok(Box::new(Model {
            name: self.oversized_name.then(|| "x".repeat(4097)),
        }))
    }
}
#[test]
fn only_unsupported_format_falls_back_and_never_after_source_replacement() {
    let _gate = gate();
    let f = Fixture::new("fixture-only");
    for failure in [
        CoreError::AuthenticationFailed,
        CoreError::InvalidDatabase,
        CoreError::InvalidKeyFile,
        CoreError::ResourceLimit,
        CoreError::Conflict,
        CoreError::Internal,
    ] {
        let editable = Codec::new(Some(failure));
        let readonly = Codec::new(None);
        assert!(
            execute(
                f.owner,
                f.source,
                "fixture-only",
                Some(&editable),
                &readonly
            )
            .is_err()
        );
        assert_eq!(editable.calls.load(Ordering::SeqCst), 1);
        assert_eq!(readonly.calls.load(Ordering::SeqCst), 0);
    }
    let editable = Codec::new(Some(CoreError::UnsupportedFormat));
    let mut readonly = Codec::new(None);
    readonly.real = true;
    let result = execute(
        f.owner,
        f.source,
        "fixture-only",
        Some(&editable),
        &readonly,
    )
    .unwrap();
    assert!(!result.editable);
    assert_eq!(readonly.calls.load(Ordering::SeqCst), 1);
    abandon(f.owner, result.session_handle, result.epoch).unwrap();
    let host = f.host.clone();
    let source = f.source;
    let bytes = f.bytes.clone();
    *editable.hook.lock().unwrap() = Some(Box::new(move || {
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, &bytes).unwrap();
    }));
    assert!(matches!(
        execute(
            f.owner,
            f.source,
            "fixture-only",
            Some(&editable),
            &readonly
        ),
        Err(BridgeUnlockError::StaleEpoch)
    ));
    assert_eq!(readonly.calls.load(Ordering::SeqCst), 1);
}
#[test]
fn late_lifecycle_results_and_name_failure_never_publish_new_session() {
    let _gate = gate();
    for kind in 0..4 {
        let f = Fixture::new("fixture-only");
        let owner = f.owner;
        let source = f.source;
        AFTER_NAME.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move |host, _| match kind {
                0 => {
                    host.lock_all().unwrap();
                }
                1 => {
                    host.source_revoke(source).unwrap();
                }
                2 => host.shutdown(),
                _ => {
                    let _ = crate::kl_host_destroy(owner);
                }
            }))
        });
        assert!(f.unlock("fixture-only", false).is_err());
    }
    let f = Fixture::new("fixture-only");
    let mut codec = Codec::new(None);
    codec.oversized_name = true;
    assert!(matches!(
        execute(f.owner, f.source, "fixture-only", None, &codec),
        Err(BridgeUnlockError::ResourceLimit)
    ));
    assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
}
#[test]
fn decoding_lock_and_abandon_are_exact_to_host_session_and_epoch() {
    let _gate = gate();
    let f = Fixture::new("fixture-only");
    let codec = Codec::new(None);
    let host = f.host.clone();
    *codec.hook.lock().unwrap() = Some(Box::new(move || host.lock_all().unwrap()));
    assert!(execute(f.owner, f.source, "fixture-only", None, &codec).is_err());
    assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
    let f = Fixture::new("fixture-only");
    let first = f.unlock("fixture-only", false).unwrap();
    let second = f.unlock("fixture-only", false).unwrap();
    let other = Fixture::new("fixture-only");
    assert!(matches!(
        abandon(other.owner, first.session_handle, first.epoch),
        Err(BridgeUnlockError::InvalidHandle)
    ));
    assert!(matches!(
        abandon(f.owner, first.session_handle, first.epoch + 1),
        Err(BridgeUnlockError::StaleEpoch)
    ));
    f.host.lock(first.session_handle).unwrap();
    assert!(matches!(
        abandon(f.owner, first.session_handle, first.epoch),
        Err(BridgeUnlockError::StaleEpoch)
    ));
    abandon(f.owner, second.session_handle, second.epoch).unwrap();
    assert!(matches!(
        abandon(f.owner, second.session_handle, second.epoch),
        Err(BridgeUnlockError::InvalidHandle)
    ));
}

fn register_attempt(f: &Fixture) -> u64 {
    let mut attempt = 0;
    assert_eq!(
        unsafe { attempts::kl_unlock_attempt_register(f.owner, f.source, &mut attempt) },
        0
    );
    assert_ne!(attempt, 0);
    attempt
}
fn result_token(v: &BridgeVaultUnlock) -> crate::KlSessionToken {
    crate::KlSessionToken {
        handle: v.session_handle,
        epoch: v.epoch,
    }
}
#[test]
fn unlock_attempt_success_lost_reply_and_readonly_no_grant_are_owned_until_claim() {
    let _g = gate();
    for editable in [false, true] {
        let f = Fixture::new("fixture-only");
        let attempt = register_attempt(&f);
        let value =
            crate::api::unlock_vault(f.owner, f.source, "fixture-only".into(), editable, attempt)
                .unwrap();
        assert_eq!(
            value.editable,
            editable && cfg!(all(target_os = "macos", feature = "local-product"))
        );
        assert_eq!(f.host.host_snapshot().unwrap().sessions.len(), 1);
        assert_eq!(
            attempts::kl_unlock_attempt_close(f.owner, f.source, attempt),
            0
        );
        assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
    }
    let f = Fixture::new("fixture-only");
    let attempt = register_attempt(&f);
    let value =
        crate::api::unlock_vault(f.owner, f.source, "fixture-only".into(), false, attempt).unwrap();
    assert_eq!(
        attempts::kl_unlock_attempt_claim(f.owner, f.source, attempt, result_token(&value)),
        0
    );
    assert_eq!(
        attempts::kl_unlock_attempt_close(f.owner, f.source, attempt),
        0
    );
    assert!(f.host.status(value.session_handle).unwrap().unlocked);
    assert_ne!(
        crate::kl_session_close_token(
            f.owner,
            crate::KlSessionToken {
                handle: value.session_handle,
                epoch: value.epoch + 1
            }
        ),
        0
    );
    assert!(f.host.status(value.session_handle).unwrap().unlocked);
    assert_eq!(
        crate::kl_session_close_token(f.owner, result_token(&value)),
        0
    );
}
#[test]
fn unlock_attempt_foreign_tuple_and_claim_close_race_cannot_close_transferred_token() {
    let _g = gate();
    for _ in 0..8 {
        let f = Fixture::new("fixture-only");
        let other = Fixture::new("fixture-only");
        let attempt = register_attempt(&f);
        let value =
            crate::api::unlock_vault(f.owner, f.source, "fixture-only".into(), false, attempt)
                .unwrap();
        assert_ne!(
            attempts::kl_unlock_attempt_claim(other.owner, f.source, attempt, result_token(&value)),
            0
        );
        assert_ne!(
            attempts::kl_unlock_attempt_close(f.owner, other.source, attempt),
            0
        );
        assert_ne!(
            attempts::kl_unlock_attempt_claim(
                f.owner,
                f.source,
                attempt,
                crate::KlSessionToken {
                    handle: value.session_handle,
                    epoch: value.epoch + 1
                }
            ),
            0
        );
        let (claimed, closed) = std::thread::scope(|s| {
            let claim = s.spawn(|| {
                attempts::kl_unlock_attempt_claim(f.owner, f.source, attempt, result_token(&value))
            });
            let close = s.spawn(|| attempts::kl_unlock_attempt_close(f.owner, f.source, attempt));
            (claim.join().unwrap(), close.join().unwrap())
        });
        assert_eq!(closed, 0);
        assert_eq!(f.host.status(value.session_handle).is_ok(), claimed == 0);
    }
}
#[test]
fn unlock_attempt_duplicate_and_failed_requests_never_repeat_codec_work() {
    let _g = gate();
    let f = Fixture::new("fixture-only");
    let attempt = register_attempt(&f);
    let codec = Codec::new(Some(CoreError::AuthenticationFailed));
    assert!(
        attempts::execute_for_test(f.owner, f.source, attempt, "fixture-only", None, &codec)
            .is_err()
    );
    assert!(matches!(
        attempts::execute_for_test(f.owner, f.source, attempt, "fixture-only", None, &codec),
        Err(BridgeUnlockError::StaleEpoch)
    ));
    assert_eq!(codec.calls.load(Ordering::SeqCst), 1);
    let attempt = register_attempt(&f);
    let codec = Codec::new(None);
    let value =
        attempts::execute_for_test(f.owner, f.source, attempt, "fixture-only", None, &codec)
            .unwrap();
    assert!(
        attempts::execute_for_test(f.owner, f.source, attempt, "fixture-only", None, &codec)
            .is_err()
    );
    assert_eq!(codec.calls.load(Ordering::SeqCst), 1);
    assert_eq!(
        attempts::kl_unlock_attempt_close(f.owner, f.source, attempt),
        0
    );
    assert!(f.host.status(value.session_handle).is_err());
}
#[test]
fn unlock_attempt_cancel_inflight_is_nonblocking_and_closes_only_its_late_token() {
    let _g = gate();
    let f = Fixture::new("fixture-only");
    let attempt = register_attempt(&f);
    let codec = Arc::new(Codec::new(None));
    let (entered, wait) = std::sync::mpsc::channel();
    let (resume, resumed) = std::sync::mpsc::channel();
    *codec.hook.lock().unwrap() = Some(Box::new(move || {
        entered.send(()).unwrap();
        resumed.recv().unwrap();
    }));
    let owner = f.owner;
    let source = f.source;
    let work = codec.clone();
    let worker = std::thread::spawn(move || {
        attempts::execute_for_test(owner, source, attempt, "fixture-only", None, work.as_ref())
    });
    wait.recv_timeout(std::time::Duration::from_secs(5))
        .unwrap();
    let duplicate = Codec::new(None);
    assert!(
        attempts::execute_for_test(f.owner, f.source, attempt, "fixture-only", None, &duplicate)
            .is_err()
    );
    assert_eq!(duplicate.calls.load(Ordering::SeqCst), 0);
    assert_eq!(
        attempts::kl_unlock_attempt_close(f.owner, f.source, attempt),
        0
    );
    let unrelated = execute(f.owner, f.source, "fixture-only", None, &Codec::new(None)).unwrap();
    resume.send(()).unwrap();
    assert!(matches!(
        worker.join().unwrap(),
        Err(BridgeUnlockError::StaleEpoch)
    ));
    assert_eq!(codec.calls.load(Ordering::SeqCst), 1);
    assert!(f.host.status(unrelated.session_handle).unwrap().unlocked);
    assert_eq!(f.host.host_snapshot().unwrap().sessions.len(), 1);
}
#[test]
fn unlock_attempt_replacement_queued_lock_and_source_change_reject_old_work() {
    let _g = gate();
    let f = Fixture::new("fixture-only");
    let old = register_attempt(&f);
    let value =
        crate::api::unlock_vault(f.owner, f.source, "fixture-only".into(), false, old).unwrap();
    let fresh = register_attempt(&f);
    assert!(f.host.status(value.session_handle).is_err());
    let codec = Codec::new(None);
    assert!(
        attempts::execute_for_test(f.owner, f.source, old, "fixture-only", None, &codec).is_err()
    );
    assert_eq!(codec.calls.load(Ordering::SeqCst), 0);
    let next =
        attempts::execute_for_test(f.owner, f.source, fresh, "fixture-only", None, &codec).unwrap();
    assert_ne!(attempts::kl_unlock_attempt_close(f.owner, f.source, old), 0);
    assert!(f.host.status(next.session_handle).unwrap().unlocked);
    assert_eq!(crate::kl_host_lock_sessions(f.owner), 0);
    assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
    assert_ne!(
        attempts::kl_unlock_attempt_close(f.owner, f.source, fresh),
        0
    );
    let attempt = register_attempt(&f);
    let read = f.host.source_read_begin(f.source).unwrap();
    f.host.source_read_publish(read, &f.bytes).unwrap();
    let codec = Codec::new(None);
    assert!(
        attempts::execute_for_test(f.owner, f.source, attempt, "fixture-only", None, &codec)
            .is_err()
    );
    assert_eq!(codec.calls.load(Ordering::SeqCst), 0);
    let _ = attempts::kl_unlock_attempt_close(f.owner, f.source, attempt);
}
#[test]
fn unlock_attempt_canceled_fallback_and_destroy_never_publish_a_receipt() {
    let _g = gate();
    let f = Fixture::new("fixture-only");
    let attempt = register_attempt(&f);
    let editable = Codec::new(Some(CoreError::UnsupportedFormat));
    let readonly = Codec::new(None);
    let owner = f.owner;
    let source = f.source;
    *editable.hook.lock().unwrap() = Some(Box::new(move || {
        assert_eq!(attempts::kl_unlock_attempt_close(owner, source, attempt), 0);
    }));
    assert!(
        attempts::execute_for_test(
            f.owner,
            f.source,
            attempt,
            "fixture-only",
            Some(&editable),
            &readonly
        )
        .is_err()
    );
    assert_eq!(readonly.calls.load(Ordering::SeqCst), 0);
    let attempt = register_attempt(&f);
    AFTER_NAME.with(|h| {
        *h.borrow_mut() = Some(Box::new(move |_, _| {
            assert_eq!(crate::kl_host_destroy(owner), 0);
        }))
    });
    assert!(
        crate::api::unlock_vault(f.owner, f.source, "fixture-only".into(), false, attempt).is_err()
    );
    assert_ne!(
        attempts::kl_unlock_attempt_close(f.owner, f.source, attempt),
        0
    );
}

fn ready_future<T>(future: impl std::future::Future<Output = T>) -> T {
    struct Wake;
    impl std::task::Wake for Wake {
        fn wake(self: Arc<Self>) {}
    }
    let waker = std::task::Waker::from(Arc::new(Wake));
    let mut context = std::task::Context::from_waker(&waker);
    match std::pin::pin!(future).as_mut().poll(&mut context) {
        std::task::Poll::Ready(value) => value,
        std::task::Poll::Pending => panic!("synthetic capability unexpectedly waited"),
    }
}

#[test]
fn rejected_published_unlock_retires_core_before_withdrawing_presentation() {
    let _gate = gate();
    for (authority, withdrawn, confirmed) in [
        (None, true, true),
        (None, false, false),
        (Some(1), true, false),
    ] {
        let f = Fixture::new("fixture-only");
        let unlocked = f.unlock("fixture-only", false).unwrap();
        let token = SessionToken {
            handle: unlocked.session_handle,
            epoch: unlocked.epoch,
        };
        let calls = AtomicUsize::new(0);
        let result = ready_future(crate::api::retire_unlock_result(
            f.owner,
            token.handle,
            token.epoch,
            None,
            authority,
            || {
                assert!(f.host.session_revision(token).is_err());
                calls.fetch_add(1, Ordering::SeqCst);
                Box::pin(std::future::ready(withdrawn))
            },
        ));
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        if confirmed {
            assert!(result.is_ok());
        } else {
            assert!(matches!(
                result,
                Err(crate::api::BridgeReadError::RetirementUnconfirmed)
            ));
        }
    }
}

#[test]
fn rust_handoff_owns_claim_scope_close_and_exact_session_rollback() {
    let _gate = gate();
    for (adopt, close_ok, withdraw_ok, revoke_on_close, revoke_after_scope_check) in [
        (true, true, true, false, false),
        (false, true, true, false, false),
        (true, false, true, false, false),
        (false, true, false, false, false),
        (true, true, true, true, false),
        (true, true, false, true, false),
        (true, true, true, false, true),
    ] {
        let f = Fixture::new("fixture-only");
        let attempt = register_attempt(&f);
        let token = Mutex::new(None);
        let close_calls = AtomicUsize::new(0);
        let withdrawals = AtomicUsize::new(0);
        let post_close_checks = std::cell::Cell::new(0);
        let result = ready_future(crate::unlock_handoff::run(
            f.owner,
            f.source,
            false,
            false,
            Some(attempt),
            None,
            || {
                let value = crate::api::unlock_vault(
                    f.owner,
                    f.source,
                    "fixture-only".into(),
                    false,
                    attempt,
                )
                .unwrap();
                *token.lock().unwrap() = Some(result_token(&value));
                std::future::ready(crate::api::BridgeUnlockAuthentication {
                    unlock: Some(value),
                    recovery: None,
                })
            },
            |_| std::future::ready(None),
            |accepted, _| {
                let token = SessionToken {
                    handle: accepted.unlock.session_handle,
                    epoch: accepted.unlock.epoch,
                };
                assert!(matches!(
                    attempts::claim(f.owner, f.source, attempt, token),
                    Err(CoreError::StaleEpoch)
                ));
                std::future::ready(adopt)
            },
            |receipt| {
                withdrawals.fetch_add(1, Ordering::SeqCst);
                let token = token.lock().unwrap().unwrap();
                assert_eq!(
                    (
                        receipt.host,
                        receipt.source,
                        receipt.session_handle,
                        receipt.epoch
                    ),
                    (f.owner, f.source, token.handle, token.epoch)
                );
                assert!(
                    f.host
                        .session_revision(SessionToken {
                            handle: token.handle,
                            epoch: token.epoch
                        })
                        .is_err()
                );
                std::future::ready(withdraw_ok)
            },
            || {
                close_calls.fetch_add(1, Ordering::SeqCst);
                attempts::kl_unlock_attempt_close(f.owner, f.source, attempt);
                if revoke_on_close {
                    f.host.lock(token.lock().unwrap().unwrap().handle).unwrap();
                }
                std::future::ready(close_ok)
            },
            || {
                let mut current = true;
                if close_calls.load(Ordering::SeqCst) != 0 {
                    let checked = post_close_checks.get();
                    post_close_checks.set(checked + 1);
                    current = !revoke_after_scope_check || checked == 0;
                }
                std::future::ready(current)
            },
        ));
        assert_eq!(close_calls.load(Ordering::SeqCst), 1);
        let token = token.lock().unwrap().unwrap();
        let live = f
            .host
            .session_revision(SessionToken {
                handle: token.handle,
                epoch: token.epoch,
            })
            .is_ok();
        let accepted = adopt && close_ok && !revoke_on_close && !revoke_after_scope_check;
        assert_eq!(result.is_ok(), accepted);
        assert_eq!(live, accepted);
        assert_eq!(withdrawals.load(Ordering::SeqCst), usize::from(!accepted));
        if !close_ok || !withdraw_ok {
            assert!(matches!(
                result,
                Err(crate::api::BridgeReadError::RetirementUnconfirmed)
            ));
        }
    }
}

#[test]
fn cancelled_export_after_revocation_is_not_reported_as_current_cancellation() {
    use crate::api::BridgeAttachmentExportError;
    let _gate = gate();
    let f = Fixture::new("fixture-only");
    let session = f.unlock("fixture-only", false).unwrap();
    let live = std::sync::atomic::AtomicBool::new(true);
    let result = ready_future(crate::api::run_attachment_export(
        f.owner,
        session.session_handle,
        session.epoch,
        f.entry_id.clone(),
        "synthetic.bin".into(),
        0,
        || {
            live.store(false, Ordering::SeqCst);
            Box::pin(async {
                crate::api::BridgeAttachmentExportOpenReply {
                    scope: None,
                    failed: false,
                }
            })
        },
        || panic!("a cancelled picker did not acquire a scope to release"),
        || {
            let current = live.load(Ordering::SeqCst);
            Box::pin(async move { current })
        },
    ));
    assert!(matches!(
        result,
        Err(BridgeAttachmentExportError::StaleEpoch)
    ));
    assert!(!live.load(Ordering::SeqCst));
}

#[test]
fn cancelled_export_checks_rust_epoch_even_when_the_view_is_current() {
    use crate::api::{BridgeAttachmentExportError as Error, BridgeAttachmentExportOpenReply};

    let _gate = gate();
    for (lock, failed) in [(false, false), (false, true), (true, false), (true, true)] {
        let f = Fixture::new("fixture-only");
        let session = f.unlock("fixture-only", false).unwrap();
        let result = ready_future(crate::api::run_attachment_export(
            f.owner,
            session.session_handle,
            session.epoch,
            f.entry_id.clone(),
            "synthetic.bin".into(),
            0,
            || {
                if lock {
                    f.host.lock(session.session_handle).unwrap();
                }
                Box::pin(std::future::ready(BridgeAttachmentExportOpenReply {
                    scope: None,
                    failed,
                }))
            },
            || panic!("no destination was acquired"),
            || Box::pin(async { true }),
        ));
        assert_eq!(
            result,
            match (lock, failed) {
                (true, _) => Err(Error::StaleEpoch),
                (false, true) => Err(Error::StorageUnavailable),
                (false, false) => Ok(false),
            }
        );
    }
}

#[test]
fn invalid_export_source_never_opens_the_destination_picker() {
    use crate::api::BridgeAttachmentExportError as Error;
    let _gate = gate();
    let f = Fixture::new("fixture-only");
    let session = f.unlock("fixture-only", false).unwrap();
    let run = |name: &str, revision| {
        ready_future(crate::api::run_attachment_export(
            f.owner,
            session.session_handle,
            session.epoch,
            f.entry_id.clone(),
            name.into(),
            revision,
            || panic!("an invalid source must not open a destination"),
            || panic!("no destination was acquired"),
            || Box::pin(async { true }),
        ))
    };
    assert_eq!(run("synthetic.bin", 1), Err(Error::Conflict));
    assert_eq!(run("absent.bin", 0), Err(Error::NotFound));
    f.host.lock(session.session_handle).unwrap();
    assert!(matches!(
        run("synthetic.bin", 0),
        Err(Error::Locked | Error::StaleEpoch)
    ));
}

#[test]
fn rejected_export_cannot_publish_its_error_after_lock_during_destination_close() {
    use crate::api::{BridgeAttachmentExportError as Error, BridgeAttachmentExportScope};
    let _gate = gate();
    for lock in [false, true] {
        let f = Fixture::new("fixture-only");
        let session = f.unlock("fixture-only", false).unwrap();
        let calls = Arc::new(AtomicUsize::new(0));
        let result = ready_future(crate::api::run_attachment_export(
            f.owner,
            session.session_handle,
            session.epoch,
            f.entry_id.clone(),
            "synthetic.bin".into(),
            0,
            || {
                Box::pin(std::future::ready(
                    crate::api::BridgeAttachmentExportOpenReply {
                        scope: Some(BridgeAttachmentExportScope {
                            host: f.owner,
                            session: session.session_handle,
                            epoch: session.epoch,
                            registration: u64::MAX,
                        }),
                        failed: false,
                    },
                ))
            },
            {
                let host = f.host.clone();
                let handle = session.session_handle;
                let calls = calls.clone();
                move || {
                    calls.fetch_add(1, Ordering::SeqCst);
                    if lock {
                        host.lock(handle).unwrap();
                    }
                    Box::pin(async { true })
                }
            },
            || Box::pin(async { true }),
        ));
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        if lock {
            assert_eq!(result, Err(Error::StaleEpoch));
        } else {
            assert!(matches!(
                result,
                Err(Error::InvalidHandle | Error::InvalidArgument | Error::NotFound)
            ));
        }
    }
}

#[test]
fn next_export_retries_failed_destination_withdrawal_before_opening_a_picker() {
    use crate::api::{BridgeAttachmentExportError, BridgeAttachmentExportScope};

    let _gate = gate();
    let f = Fixture::new("fixture-only");
    let session = f.unlock("fixture-only", false).unwrap();
    let attempts = Arc::new(AtomicUsize::new(0));
    let first = ready_future(crate::api::run_attachment_export(
        f.owner,
        session.session_handle,
        session.epoch,
        f.entry_id.clone(),
        "synthetic.bin".into(),
        0,
        || {
            let scope = BridgeAttachmentExportScope {
                host: f.owner,
                session: session.session_handle,
                epoch: session.epoch,
                registration: 0,
            };
            Box::pin(async move {
                crate::api::BridgeAttachmentExportOpenReply {
                    scope: Some(scope),
                    failed: false,
                }
            })
        },
        {
            let attempts = Arc::clone(&attempts);
            move || {
                let confirmed = attempts.fetch_add(1, Ordering::SeqCst) != 0;
                Box::pin(async move { confirmed })
            }
        },
        || Box::pin(async { true }),
    ));
    assert!(matches!(
        first,
        Err(BridgeAttachmentExportError::StaleEpoch)
    ));
    assert_eq!(attempts.load(Ordering::SeqCst), 1);

    let second = ready_future(crate::api::run_attachment_export(
        f.owner,
        session.session_handle,
        session.epoch,
        f.entry_id.clone(),
        "synthetic.bin".into(),
        0,
        || {
            assert_eq!(attempts.load(Ordering::SeqCst), 2);
            Box::pin(async {
                crate::api::BridgeAttachmentExportOpenReply {
                    scope: None,
                    failed: false,
                }
            })
        },
        || panic!("the second operation cancelled before obtaining its own grant"),
        || Box::pin(async { true }),
    ));
    assert!(matches!(second, Ok(false)));
}

#[test]
fn next_save_retries_only_the_previous_scope_before_borrowing_another_writer() {
    use crate::api::{BridgeSaveScopeReply, run_save_handoff};

    let _gate = gate();
    let f = Fixture::new("fixture-only");
    let session = f.unlock("fixture-only", false).unwrap();
    let previous_closes = Arc::new(AtomicUsize::new(0));
    for previous in [true, false] {
        let closes = Arc::clone(&previous_closes);
        let result = ready_future(run_save_handoff(
            f.owner,
            session.session_handle,
            session.epoch,
            0,
            || {
                assert_eq!(
                    previous_closes.load(Ordering::SeqCst),
                    if previous { 0 } else { 2 }
                );
                Box::pin(async {
                    BridgeSaveScopeReply {
                        request: None,
                        failure: Some("unavailable".into()),
                    }
                })
            },
            || panic!("no writer arrived"),
            None,
            |_| panic!("an unsupported capability must not select a grant"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to release"),
            |_, _| panic!("no write was accepted"),
            move || {
                let confirmed = !previous || closes.fetch_add(1, Ordering::SeqCst) != 0;
                Box::pin(async move { confirmed })
            },
            || Box::pin(async { true }),
        ));
        assert_eq!(result.failure.as_deref(), Some("save_scope_unavailable"));
        assert!(result.saved.is_none());
    }
    assert_eq!(previous_closes.load(Ordering::SeqCst), 2);
}

#[test]
fn save_scope_failure_cannot_hide_a_new_core_conflict() {
    use crate::api::{BridgeSaveError, BridgeSaveScopeReply, run_save_handoff};

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let token = SessionToken {
        handle: session.session_handle,
        epoch: session.epoch,
    };
    let revision = fixture.host.session_revision(token).unwrap();
    let closes = Arc::new(AtomicUsize::new(0));
    let close_count = Arc::clone(&closes);
    let result = ready_future(run_save_handoff(
        fixture.owner,
        token.handle,
        token.epoch,
        revision,
        || {
            fixture.host.record_save_conflict(token).unwrap();
            Box::pin(async {
                BridgeSaveScopeReply {
                    request: None,
                    failure: Some("unavailable".into()),
                }
            })
        },
        || panic!("no writer arrived"),
        None,
        |_| panic!("no grant should be selected"),
        |_, _| panic!("no grant should be adopted"),
        |_, _| panic!("no grant should be released"),
        |_, _| panic!("no write should be published"),
        move || {
            close_count.fetch_add(1, Ordering::SeqCst);
            Box::pin(async { true })
        },
        || Box::pin(async { true }),
    ));
    assert!(matches!(
        result.error,
        Some(BridgeSaveError::ExternalModification)
    ));
    assert!(result.saved.is_none());
    assert_eq!(closes.load(Ordering::SeqCst), 1);
}

#[test]
fn editing_authorization_cannot_select_until_the_previous_scope_is_closed() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeEditingAuthorizationError,
        BridgeEditingSessionIdentity, run_document_editing_authorization,
        run_selected_editing_authorization,
    };

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let scope = BridgeAttachmentRetirementScope {
        host: fixture.owner,
        session: session.session_handle,
        epoch: session.epoch,
    };
    let attempts = Arc::new(AtomicUsize::new(0));
    let close_attempts = attempts.clone();
    crate::attachment_handoff::defer_close(
        scope,
        Box::new(move || {
            let confirmed = close_attempts.fetch_add(1, Ordering::SeqCst) >= 2;
            Box::pin(async move { confirmed })
        }),
    )
    .unwrap();

    let document_result = ready_future(run_document_editing_authorization(
        BridgeEditingSessionIdentity {
            host: scope.host,
            session: scope.session,
            epoch: scope.epoch,
        },
        fixture.source,
        true,
        || panic!("the previous scope must close before opening a document grant"),
        |_| panic!("no new scope was opened"),
        || Box::pin(async { true }),
    ));
    assert!(matches!(
        document_result,
        Err(BridgeEditingAuthorizationError::StorageUnavailable)
    ));

    for ready in [false, true] {
        let result = ready_future(run_selected_editing_authorization(
            Some("synthetic-selection".into()),
            Some(BridgeEditingSessionIdentity {
                host: scope.host,
                session: scope.session,
                epoch: scope.epoch,
            }),
            None,
            |_| {
                assert!(ready);
                assert_eq!(attempts.load(Ordering::SeqCst), 3);
                Box::pin(async { None })
            },
            |_, _| panic!("no grant was selected"),
            |_, _| panic!("no new scope was opened"),
            || Box::pin(async { true }),
        ));
        if ready {
            assert!(matches!(result, Ok(false)));
        } else {
            assert!(matches!(
                result,
                Err(BridgeEditingAuthorizationError::StorageUnavailable)
            ));
        }
    }
}

#[test]
fn editing_authorization_stops_before_selecting_or_releases_the_late_scope() {
    use crate::api::{
        BridgeEditingAuthorizationError, BridgeEditingScope, BridgeEditingSessionIdentity,
        BridgeSelectedEditingScope, run_document_editing_authorization,
        run_selected_editing_authorization,
    };
    use std::future::ready;

    let _gate = gate();
    for late in [false, true] {
        let fixture = Fixture::new("fixture-only");
        let session = fixture.unlock("fixture-only", false).unwrap();
        let token = SessionToken {
            handle: session.session_handle,
            epoch: session.epoch,
        };
        let identity = BridgeEditingSessionIdentity {
            host: fixture.owner,
            session: token.handle,
            epoch: token.epoch,
        };
        let revision = fixture.host.session_revision(token).unwrap();
        if !late {
            fixture.host.record_save_conflict(token).unwrap();
        }
        let closes = AtomicUsize::new(0);
        let result = ready_future(run_selected_editing_authorization(
            Some("synthetic-selection".into()),
            Some(identity.clone()),
            Some(revision),
            |_| {
                assert!(late, "an existing conflict must not open a selector");
                fixture.host.record_save_conflict(token).unwrap();
                Box::pin(ready(Some(BridgeSelectedEditingScope {
                    session: Some(BridgeEditingScope {
                        source: fixture.source,
                        registration: 61,
                        reply_host: identity.host,
                        reply_handle: identity.session,
                        reply_epoch: identity.epoch,
                        ticket: "synthetic-ticket".into(),
                        previous_writer: None,
                        previous_authority: None,
                    }),
                })))
            },
            |_, _| panic!("a conflicted writer must not be adopted"),
            |registration, complete| {
                assert_eq!(registration, 61);
                assert!(!complete);
                closes.fetch_add(1, Ordering::SeqCst);
                Box::pin(ready(true))
            },
            || Box::pin(ready(true)),
        ));
        assert!(matches!(
            result,
            Err(BridgeEditingAuthorizationError::ExternalModification)
        ));
        assert_eq!(closes.load(Ordering::SeqCst), usize::from(late));

        let document = ready_future(run_document_editing_authorization(
            identity,
            fixture.source,
            true,
            || panic!("the document path must stop before borrowing authority"),
            |_| panic!("no document grant to release"),
            || Box::pin(ready(true)),
        ));
        assert!(matches!(
            document,
            Err(BridgeEditingAuthorizationError::ExternalModification)
        ));
    }
}

/// Q1: a platform reply naming another session is rejected by Rust, which
/// withdraws the registration without adopting a writer.
#[test]
fn editing_reply_for_another_session_is_withdrawn_by_rust() {
    use crate::api::{
        BridgeEditingAuthorizationError, BridgeEditingScope, BridgeEditingSessionIdentity,
        BridgeSelectedEditingScope, run_selected_editing_authorization,
    };
    use std::future::ready;

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let identity = BridgeEditingSessionIdentity {
        host: fixture.owner,
        session: session.session_handle,
        epoch: session.epoch,
    };
    for (host, handle, epoch) in [
        (identity.host, identity.session, identity.epoch + 1),
        (identity.host, identity.session + 1, identity.epoch),
        (identity.host + 1, identity.session, identity.epoch),
    ] {
        let closes = AtomicUsize::new(0);
        let result = ready_future(run_selected_editing_authorization(
            Some("synthetic-selection".into()),
            Some(identity.clone()),
            None,
            |_| {
                Box::pin(ready(Some(BridgeSelectedEditingScope {
                    session: Some(BridgeEditingScope {
                        source: fixture.source,
                        registration: 62,
                        reply_host: host,
                        reply_handle: handle,
                        reply_epoch: epoch,
                        ticket: "synthetic-ticket".into(),
                        previous_writer: None,
                        previous_authority: None,
                    }),
                })))
            },
            |_, _| panic!("a reply for another session must not be adopted"),
            |registration, complete| {
                assert_eq!(registration, 62);
                assert!(!complete);
                closes.fetch_add(1, Ordering::SeqCst);
                Box::pin(ready(true))
            },
            || Box::pin(ready(true)),
        ));
        assert!(matches!(
            result,
            Err(BridgeEditingAuthorizationError::StaleEpoch)
        ));
        assert_eq!(
            closes.load(Ordering::SeqCst),
            1,
            "registration must be withdrawn"
        );
    }
}

#[test]
fn missing_editing_grant_after_native_lock_is_revoked_in_both_routes() {
    use crate::api::{
        BridgeEditingAuthorizationError, BridgeEditingSessionIdentity,
        run_document_editing_authorization, run_selected_editing_authorization,
    };
    use std::future::ready;

    let _gate = gate();
    for selected in [false, true] {
        let fixture = Fixture::new("fixture-only");
        let session = fixture.unlock("fixture-only", false).unwrap();
        let identity = BridgeEditingSessionIdentity {
            host: fixture.owner,
            session: session.session_handle,
            epoch: session.epoch,
        };
        if selected {
            let result = ready_future(run_selected_editing_authorization(
                Some("synthetic-selection".into()),
                Some(identity),
                Some(0),
                |_| {
                    fixture.host.lock(session.session_handle).unwrap();
                    Box::pin(ready(None))
                },
                |_, _| panic!("no grant to adopt"),
                |_, _| panic!("no grant to release"),
                || Box::pin(ready(true)),
            ));
            assert!(matches!(
                result,
                Err(BridgeEditingAuthorizationError::StaleEpoch)
            ));
        } else {
            let result = ready_future(run_document_editing_authorization(
                identity,
                fixture.source,
                true,
                || {
                    fixture.host.lock(session.session_handle).unwrap();
                    Box::pin(ready(None))
                },
                |_| panic!("no grant to release"),
                || Box::pin(ready(true)),
            ));
            assert!(matches!(
                result,
                Err(BridgeEditingAuthorizationError::StaleEpoch)
            ));
        }
    }
}

#[test]
fn revoked_document_editing_open_only_releases_a_returned_registration() {
    use crate::api::{
        BridgeEditingAuthorizationError, BridgeEditingSessionIdentity,
        run_document_editing_authorization,
    };
    use std::{cell::Cell, future::ready};

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    for (registration, close_confirmed) in [(None, true), (Some(61), true), (Some(61), false)] {
        let current = Cell::new(true);
        let released = Cell::new(None);
        let outcome = ready_future(run_document_editing_authorization(
            BridgeEditingSessionIdentity {
                host: fixture.owner,
                session: session.session_handle,
                epoch: session.epoch,
            },
            fixture.source,
            true,
            || {
                current.set(false);
                Box::pin(ready(registration))
            },
            |value| {
                assert!(released.replace(Some(value)).is_none());
                Box::pin(ready(close_confirmed))
            },
            || Box::pin(ready(current.get())),
        ));
        if close_confirmed {
            assert!(matches!(
                outcome,
                Err(BridgeEditingAuthorizationError::StaleEpoch)
            ));
        } else {
            assert!(matches!(
                outcome,
                Err(BridgeEditingAuthorizationError::CommitUncertain)
            ));
        }
        assert_eq!(released.get(), registration);
    }
}

#[test]
fn cancelled_save_never_borrows_or_closes_another_scope_but_retires_a_late_reply() {
    use crate::api::{BridgeSafeSaveRequest, BridgeSaveScopeReply};
    use std::{cell::Cell, future::ready};

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    for cancellation in 0..3 {
        let current = Cell::new(cancellation != 0);
        let opened = Cell::new(false);
        let closed = Cell::new(false);
        let result = ready_future(crate::save_handoff::run(
            fixture.owner,
            session.session_handle,
            session.epoch,
            0,
            || {
                assert!(!opened.replace(true));
                if cancellation == 1 {
                    current.set(false);
                }
                ready(BridgeSaveScopeReply {
                    request: Some(BridgeSafeSaveRequest {
                        host_handle: fixture.owner,
                        session_handle: session.session_handle,
                        epoch: session.epoch,
                        writer: 1,
                        registration: 1,
                    }),
                    failure: None,
                })
            },
            || {
                assert_eq!(cancellation, 2);
                current.set(false);
                ready(None)
            },
            |_| async { panic!("revoked save must not renew") },
            |_, _| async { panic!("revoked save must not refresh") },
            || {
                assert!(!closed.replace(true));
                ready(Ok(true))
            },
            || ready(current.get()),
        ));
        assert_eq!(result.failure.as_deref(), Some("core_4"));
        assert_eq!(opened.get(), cancellation != 0);
        assert_eq!(closed.get(), opened.get());
    }
}

#[test]
fn clean_submitted_save_cannot_complete_after_lock_during_observation() {
    use crate::{api::BridgeSubmittedSaveResult as Outcome, save_handoff::finish_submitted};
    use std::future::ready;

    let _gate = gate();
    for lock in [false, true] {
        let fixture = Fixture::new("fixture-only");
        let session = fixture.unlock("fixture-only", false).unwrap();
        let outcome = ready_future(finish_submitted(
            fixture.owner,
            session.session_handle,
            session.epoch,
            Some(0),
            None,
            |state| {
                assert!(!state.dirty);
                if lock {
                    fixture.host.lock(session.session_handle).unwrap();
                }
                ready(true)
            },
            |_| async { panic!("no submitted changes to save") },
            || ready(true),
        ));
        let expected = if lock {
            Outcome::Cancelled
        } else {
            Outcome::Complete
        };
        assert!(matches!(outcome, Ok(result) if result == expected));
    }
}

#[test]
fn submitted_save_confirmation_requires_the_exact_live_revision() {
    use crate::{api::BridgeReadError, save_handoff::confirm_submitted_save};

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let confirm = |revision| {
        confirm_submitted_save(
            fixture.owner,
            session.session_handle,
            session.epoch,
            revision,
        )
    };
    assert!(confirm(0).is_ok());
    assert!(matches!(confirm(1), Err(BridgeReadError::CommitUncertain)));
    fixture.host.lock(session.session_handle).unwrap();
    assert!(confirm(0).is_err());
}

#[test]
fn history_command_waits_for_the_previous_write_scope_to_close() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeHistoryMutationTarget, BridgeMutationCoordinator,
    };

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let scope = BridgeAttachmentRetirementScope {
        host: fixture.owner,
        session: session.session_handle,
        epoch: session.epoch,
    };
    let releases = Arc::new(AtomicUsize::new(0));
    let released = releases.clone();
    crate::attachment_handoff::defer_close(
        scope,
        Box::new(move || {
            released.fetch_add(1, Ordering::SeqCst);
            Box::pin(async { false })
        }),
    )
    .unwrap();

    let coordinator = BridgeMutationCoordinator::new();
    let outcome = ready_future(coordinator.run_history(
        BridgeHistoryMutationTarget {
            host: scope.host,
            session: scope.session,
            epoch: scope.epoch,
            entry_id: "synthetic".into(),
            revision: 0,
            index: 0,
            deleting: false,
        },
        Some("synthetic-selection".into()),
        |_| panic!("cannot renew while a previous scope is still open"),
        |_, _| panic!("no grant to adopt"),
        |_, _| panic!("no grant to release"),
        || panic!("cannot open a second scope"),
        || panic!("no transaction to configure"),
        || panic!("no scope opened by this command"),
        |_| panic!("cannot save before cleanup"),
        |_| panic!("no history change was accepted"),
        |_| panic!("no session preflight before cleanup"),
        || Box::pin(async { true }),
    ))
    .unwrap();
    assert_eq!(outcome.failure.as_deref(), Some("save_scope_unavailable"));
    assert_eq!(releases.load(Ordering::SeqCst), 1);
}

#[test]
fn recorded_source_conflict_stops_history_before_authorization_or_save() {
    use crate::api::{BridgeHistoryMutationTarget, BridgeMutationCoordinator};

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let token = SessionToken {
        handle: session.session_handle,
        epoch: session.epoch,
    };
    let revision = fixture.host.session_revision(token).unwrap();
    fixture.host.record_save_conflict(token).unwrap();

    for deleting in [false, true] {
        let coordinator = BridgeMutationCoordinator::new();
        let outcome = ready_future(coordinator.run_history(
            BridgeHistoryMutationTarget {
                host: fixture.owner,
                session: token.handle,
                epoch: token.epoch,
                entry_id: "synthetic".into(),
                revision,
                index: 0,
                deleting,
            },
            Some("synthetic-selection".into()),
            |_| panic!("a known source conflict must not renew authority"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to release"),
            || panic!("a known source conflict must not open a writer"),
            || panic!("no transaction to configure"),
            || panic!("no scope opened by this command"),
            |_| panic!("a known source conflict must not attempt a save"),
            |_| panic!("no history change was accepted"),
            |_| panic!("no session observation needed before conflict resolution"),
            || Box::pin(async { true }),
        ))
        .unwrap();
        assert_eq!(outcome.failure.as_deref(), Some("external_modification"));
        assert_eq!(fixture.host.session_revision(token).unwrap(), revision);
    }
}

#[test]
fn attachment_change_checks_external_conflict_after_session_observation() {
    use crate::api::{
        BridgeEditingSessionIdentity, BridgeWorkspaceGrantError, run_attachment_change,
    };
    use std::future::ready;

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let token = SessionToken {
        handle: session.session_handle,
        epoch: session.epoch,
    };
    let revision = fixture.host.session_revision(token).unwrap();
    let id = fixture.host.page(token, 0, 1).unwrap().entries[0]
        .id
        .clone();
    let outcome = ready_future(run_attachment_change(
        BridgeEditingSessionIdentity {
            host: fixture.owner,
            session: token.handle,
            epoch: token.epoch,
        },
        id,
        revision,
        Some("synthetic-selection".into()),
        |_| {
            fixture.host.record_save_conflict(token).unwrap();
            Box::pin(ready(true))
        },
        |_| panic!("the clean session has no pending save"),
        |_| panic!("a conflicted attachment change must not renew the writer"),
        |_, _| panic!("no grant to adopt"),
        |_, _| panic!("no grant to release"),
        || panic!("a conflicted attachment change must not dispatch"),
        || Box::pin(ready(true)),
    ));
    assert!(matches!(
        outcome,
        Err(BridgeWorkspaceGrantError::ExternalModification)
    ));
}

#[test]
fn window_lock_events_choose_effects_and_reject_superseded_tickets() {
    use crate::api::{
        BridgeWindowLockEvent as Event, BridgeWindowLockOutcome as Outcome, BridgeWindowSelection,
    };
    use std::{cell::Cell, future::ready};

    for (event, expected_revoke, expected_inspect, unconfirmed) in [
        (Event::Manual, true, true, false),
        (Event::SystemLock, false, true, false),
        (Event::LockUnconfirmed, false, false, true),
        (Event::ConnectionInterrupted, false, false, true),
        (Event::Detach, true, false, false),
        (Event::SessionRetired, false, false, false),
        (Event::Background, true, false, false),
    ] {
        let window = BridgeWindowSelection::new();
        assert!(
            window
                .begin_lock_event(Event::Background)
                .unwrap()
                .is_none()
        );
        let superseded = window.begin_lock_event(Event::Manual).unwrap().unwrap();
        assert!(
            window
                .begin_lock_event(Event::SessionRetired)
                .unwrap()
                .is_some()
        );
        assert!(matches!(
            ready_future(window.run_lock_event(
                superseded,
                || panic!("old retirement"),
                || panic!("old revocation"),
                || panic!("old inspection"),
                || Box::pin(ready(true)),
            )),
            Outcome::Revoked
        ));
        let window = BridgeWindowSelection::new();
        assert!(window.begin_password_submission().unwrap().is_some());
        let ticket = window.begin_lock_event(event).unwrap().unwrap();
        assert!(window.begin_password_submission().unwrap().is_none());
        let revoked = Cell::new(false);
        let inspected = Cell::new(false);
        let outcome = ready_future(window.run_lock_event(
            ticket,
            || Box::pin(ready(true)),
            || {
                revoked.set(true);
                Box::pin(ready(true))
            },
            || {
                inspected.set(true);
                Box::pin(ready(()))
            },
            || Box::pin(ready(true)),
        ));
        assert!(matches!(
            (outcome, unconfirmed),
            (Outcome::Locked, false) | (Outcome::Unconfirmed, true)
        ));
        assert_eq!(revoked.get(), expected_revoke);
        assert_eq!(inspected.get(), expected_inspect);
    }
}

#[test]
fn window_lock_requires_platform_acknowledgement_and_rechecks_after_retry() {
    use crate::api::BridgeWindowLockOutcome;
    use std::cell::Cell;

    let current = Cell::new(true);
    let window = crate::api::BridgeWindowSelection::new();
    let status = |acknowledged| {
        let ticket = window.begin_lock(None).unwrap();
        ready_future(window.finish_lock(
            ticket,
            None,
            true,
            || Box::pin(async { true }),
            || Box::pin(async move { acknowledged }),
            || Box::pin(async {}),
            || Box::pin(std::future::ready(current.get())),
        ))
    };
    assert!(matches!(
        status(false),
        BridgeWindowLockOutcome::Unconfirmed
    ));
    window.publish("fresh-selection".into(), false).unwrap();
    assert!(matches!(status(true), BridgeWindowLockOutcome::Locked));
    let ticket = window.begin_lock(None).unwrap();
    let late = ready_future(window.finish_lock(
        ticket,
        None,
        true,
        || Box::pin(async { true }),
        || {
            current.set(false);
            Box::pin(async { true })
        },
        || Box::pin(async {}),
        || Box::pin(std::future::ready(current.get())),
    ));
    assert!(matches!(late, BridgeWindowLockOutcome::Revoked));
}

#[test]
fn recovery_inspection_cannot_publish_a_superseded_window_lock() {
    use crate::api::{BridgeWindowLockOutcome, BridgeWindowSelection};
    use std::future::ready;

    for reopen in [false, true] {
        let window = BridgeWindowSelection::new();
        window.publish("synthetic-selection".into(), false).unwrap();
        let ticket = window.begin_lock(None).unwrap();
        let result = ready_future(window.finish_lock(
            ticket,
            Some(true),
            true,
            || Box::pin(ready(true)),
            || panic!("the host already confirmed retirement"),
            || {
                if reopen {
                    window.publish("synthetic-selection".into(), false).unwrap();
                } else {
                    window.begin_lock(None).unwrap();
                }
                Box::pin(ready(()))
            },
            || Box::pin(ready(true)),
        ));
        assert!(matches!(result, BridgeWindowLockOutcome::Revoked));
        assert_eq!(window.permits_authentication(), reopen);
    }
}

#[test]
fn background_retires_matching_authentication_before_late_receipt_publication() {
    use crate::api::{
        BridgeRecoveryDisposition, BridgeUnlockPreflight as Preflight, BridgeUnlockStep as Step,
        BridgeUnlockStepResult as Reply, BridgeUnlockWorkflowResult as Outcome,
        BridgeWindowSelection,
    };
    use std::cell::Cell;

    let window = BridgeWindowSelection::new();
    window.publish("synthetic-selection".into(), false).unwrap();
    assert_eq!(window.begin_background_lock().unwrap(), None);
    let stale = window.begin_password_submission().unwrap().unwrap();
    assert_eq!(window.begin_password_submission().unwrap(), None);
    assert!(window.begin_background_lock().unwrap().is_some());
    window.publish("synthetic-reopened".into(), false).unwrap();
    let fresh = window.begin_password_submission().unwrap().unwrap();
    window.finish_password_submission(stale);
    assert_eq!(window.begin_password_submission().unwrap(), None);
    window.finish_password_submission(fresh);

    let rejected = Cell::new(false);
    let outcome = ready_future(crate::api::run_unlock_workflow(
        &window,
        false,
        || Box::pin(async { Preflight::Ready }),
        || Box::pin(async { Preflight::Ready }),
        || Box::pin(async { Some(BridgeRecoveryDisposition::None) }),
        |step| {
            match step {
                Step::PrepareQuickMetadata => {
                    assert_eq!(window.begin_background_lock().unwrap(), None);
                }
                Step::AuthenticateWithWriter => {
                    assert!(window.begin_background_lock().unwrap().is_some());
                }
                Step::RejectReceipt => rejected.set(true),
                _ => panic!("cancelled authentication cannot publish"),
            }
            Box::pin(async { Reply::Done })
        },
        || Box::pin(async { true }),
    ));
    assert!(matches!(outcome, Outcome::Cancelled));
    assert!(rejected.get());
}

#[test]
fn background_lock_retires_quick_unlock_during_final_presentation() {
    use crate::api::{
        BridgeRecoveryDisposition, BridgeUnlockPreflight as Preflight, BridgeUnlockStep as Step,
        BridgeUnlockStepResult as Reply, BridgeUnlockWorkflowResult as Outcome,
        BridgeWindowSelection,
    };
    use std::cell::Cell;

    let window = BridgeWindowSelection::new();
    window.publish("synthetic-selection".into(), false).unwrap();
    let rejected = Cell::new(false);
    let result = ready_future(crate::api::run_unlock_workflow(
        &window,
        false,
        || Box::pin(async { Preflight::Ready }),
        || Box::pin(async { Preflight::Ready }),
        || Box::pin(async { Some(BridgeRecoveryDisposition::None) }),
        |step| {
            match step {
                Step::FinishPresentation => {
                    assert!(window.begin_background_lock().unwrap().is_some())
                }
                Step::RejectReceipt => rejected.set(true),
                Step::PrepareQuickMetadata
                | Step::AuthenticateWithWriter
                | Step::PublishOrdinary => {}
                _ => panic!("unexpected unlock effect"),
            }
            Box::pin(async { Reply::Done })
        },
        || Box::pin(async { true }),
    ));
    assert!(matches!(result, Outcome::Cancelled));
    assert!(rejected.get());
}

#[test]
fn retired_unlocks_reject_authentication_without_ui_fencing() {
    use crate::api::{
        BridgeRecoveryDisposition, BridgeUnlockPreflight as Preflight, BridgeUnlockStep as Step,
        BridgeUnlockStepResult as Reply, BridgeUnlockWorkflowResult as Outcome,
        BridgeWindowSelection,
    };
    use std::cell::Cell;

    enum Retirement {
        Cancel,
        Reopen,
        Supersede,
    }

    for retirement in [
        Retirement::Cancel,
        Retirement::Reopen,
        Retirement::Supersede,
    ] {
        let window = BridgeWindowSelection::new();
        window.publish("synthetic-selection".into(), false).unwrap();
        let rejected = Cell::new(false);
        let outcome = ready_future(crate::api::run_unlock_workflow(
            &window,
            true,
            || Box::pin(async { Preflight::Ready }),
            || Box::pin(async { Preflight::Ready }),
            || Box::pin(async { Some(BridgeRecoveryDisposition::None) }),
            |step| {
                match step {
                    Step::AuthenticateWithWriter => match retirement {
                        Retirement::Cancel => window.cancel_authentication(),
                        Retirement::Reopen => {
                            window.publish("synthetic-selection".into(), false).unwrap();
                        }
                        Retirement::Supersede => {
                            let newer = ready_future(crate::api::run_unlock_workflow(
                                &window,
                                true,
                                || Box::pin(async { Preflight::Ready }),
                                || Box::pin(async { Preflight::Ready }),
                                || Box::pin(async { Some(BridgeRecoveryDisposition::None) }),
                                |_| Box::pin(async { Reply::Done }),
                                || Box::pin(async { true }),
                            ));
                            assert!(matches!(newer, Outcome::Published));
                        }
                    },
                    Step::RejectReceipt => rejected.set(true),
                    _ => panic!("retired authentication cannot publish"),
                }
                Box::pin(async { Reply::Done })
            },
            || Box::pin(async { true }),
        ));
        assert!(matches!(outcome, Outcome::Cancelled));
        assert!(rejected.get());
    }
}

#[test]
fn current_unlock_withdrawal_failure_blocks_reauthentication_until_reopening() {
    use crate::api::{
        BridgeRecoveryDisposition, BridgeUnlockPreflight as Preflight, BridgeUnlockStep as Step,
        BridgeUnlockStepResult as Reply, BridgeUnlockWorkflowResult as Outcome,
        BridgeWindowSelection,
    };

    for withdrawal in [Reply::Interrupted, Reply::Failed, Reply::Cancelled] {
        let window = BridgeWindowSelection::new();
        window.publish("synthetic-selection".into(), false).unwrap();
        let outcome = ready_future(crate::api::run_unlock_workflow(
            &window,
            true,
            || Box::pin(async { Preflight::Ready }),
            || Box::pin(async { Preflight::Ready }),
            || Box::pin(async { Some(BridgeRecoveryDisposition::None) }),
            |step| {
                let reply = match step {
                    Step::AuthenticateWithWriter => Reply::Done,
                    Step::PublishOrdinary => Reply::Failed,
                    Step::RejectReceipt => withdrawal,
                    _ => panic!("unexpected unlock effect"),
                };
                Box::pin(async move { reply })
            },
            || Box::pin(async { true }),
        ));
        assert!(matches!(outcome, Outcome::RetirementUnconfirmed));
        assert!(!window.permits_authentication());
        window.publish("synthetic-selection".into(), false).unwrap();
        assert!(window.permits_authentication());
    }
}

#[test]
fn editable_unlock_without_writer_is_retired_before_platform_activation() {
    use crate::api::{BridgeReadError, BridgeUnlockAuthentication};

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let attempt = register_attempt(&fixture);
    let mut unlock = crate::api::unlock_vault(
        fixture.owner,
        fixture.source,
        "fixture-only".into(),
        false,
        attempt,
    )
    .unwrap();
    let token = result_token(&unlock);
    unlock.editable = true;
    let closed = AtomicUsize::new(0);
    let result = ready_future(crate::unlock_handoff::run(
        fixture.owner,
        fixture.source,
        true,
        false,
        Some(attempt),
        None,
        || {
            std::future::ready(BridgeUnlockAuthentication {
                unlock: Some(unlock.clone()),
                recovery: None,
            })
        },
        |_| -> std::future::Ready<Option<crate::api::BridgeEditingAuthorization>> {
            panic!("no writer capability was supplied")
        },
        |_, _| -> std::future::Ready<bool> {
            panic!("writerless editable receipt must not reach the platform")
        },
        |_| -> std::future::Ready<bool> { panic!("no platform resources were installed") },
        || {
            closed.fetch_add(1, Ordering::SeqCst);
            std::future::ready(
                crate::api::close_unlock_attempt(fixture.owner, fixture.source, attempt).is_ok(),
            )
        },
        || std::future::ready(true),
    ));
    assert!(matches!(result, Err(BridgeReadError::InvalidArgument)));
    assert_eq!(closed.load(Ordering::SeqCst), 1);
    assert!(
        fixture
            .host
            .session_revision(SessionToken {
                handle: token.handle,
                epoch: token.epoch
            })
            .is_err()
    );
}

#[test]
fn rust_owned_attempt_retires_session_when_authentication_reply_is_lost() {
    use crate::api::{BridgeReadError, BridgeUnlockAuthentication, BridgeUnlockPreparation};

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = std::cell::Cell::new(None);
    let closed = AtomicUsize::new(0);
    let result = ready_future(crate::unlock_handoff::prepare_and_run(
        "synthetic".into(),
        |ticket| {
            std::future::ready(Some(BridgeUnlockPreparation {
                host: fixture.owner,
                source: fixture.source,
                selection: "synthetic".into(),
                ticket,
                request_editable: false,
                can_authorize: false,
                unlock_attempt: None,
                recovery_registration: None,
            }))
        },
        |_| std::future::ready(false),
        |scope| {
            let unlock = crate::api::unlock_vault(
                fixture.owner,
                fixture.source,
                "fixture-only".into(),
                false,
                scope.unlock_attempt.expect("Rust owns the attempt"),
            )
            .unwrap();
            session.set(Some(SessionToken {
                handle: unlock.session_handle,
                epoch: unlock.epoch,
            }));
            std::future::ready(BridgeUnlockAuthentication {
                unlock: None,
                recovery: None,
            })
        },
        |_| std::future::ready(None),
        |_, _| -> std::future::Ready<bool> { panic!("lost reply cannot activate") },
        |_| -> std::future::Ready<bool> { panic!("no resources were installed") },
        || {
            closed.fetch_add(1, Ordering::SeqCst);
            std::future::ready(true)
        },
        || std::future::ready(true),
    ));
    assert!(matches!(result, Err(BridgeReadError::Internal)));
    assert_eq!(closed.load(Ordering::SeqCst), 1);
    assert!(
        fixture
            .host
            .session_revision(session.get().unwrap())
            .is_err()
    );
}

#[test]
fn rust_handoff_rejects_foreign_preparation_and_cancels_its_ticket() {
    let _gate = gate();
    let cancellations = AtomicUsize::new(0);
    let result = ready_future(crate::unlock_handoff::prepare_and_run(
        "selection".into(),
        |ticket| {
            std::future::ready(Some(crate::api::BridgeUnlockPreparation {
                host: 1,
                source: 2,
                selection: "foreign".into(),
                ticket,
                request_editable: false,
                can_authorize: false,
                unlock_attempt: Some(3),
                recovery_registration: None,
            }))
        },
        |_| {
            cancellations.fetch_add(1, Ordering::SeqCst);
            std::future::ready(true)
        },
        |_| {
            std::future::ready(crate::api::BridgeUnlockAuthentication {
                unlock: None,
                recovery: None,
            })
        },
        |_| std::future::ready(None),
        |_, _| std::future::ready(false),
        |_| async { panic!("foreign preparation was not handed off") },
        || std::future::ready(true),
        || std::future::ready(true),
    ));
    assert!(result.is_err());
    assert_eq!(cancellations.load(Ordering::SeqCst), 1);
}

#[test]
fn conflict_exit_approval_is_one_use_and_lock_revokes_pending_confirmation() {
    use crate::api::BridgeReadError;
    use std::future::ready;

    let _gate = gate();
    for lock_during_confirm in [false, true] {
        let fixture = Fixture::new("fixture-only");
        let session = fixture.unlock("fixture-only", false).unwrap();
        let token = SessionToken {
            handle: session.session_handle,
            epoch: session.epoch,
        };
        let without_conflict = ready_future(crate::save_handoff::conflict_exit(
            fixture.owner,
            token,
            true,
            true,
            || async { panic!("a clean session cannot request conflict exit") },
            || async { panic!("a clean session cannot retire through conflict exit") },
            || async { panic!("a clean session cannot use conflict exit") },
            || ready(true),
        ));
        assert!(matches!(without_conflict, Ok(false)));
        assert!(!fixture.host.session_save_conflicted(token).unwrap());
        fixture.host.record_save_conflict(token).unwrap();
        let cancelled = ready_future(crate::save_handoff::conflict_exit(
            fixture.owner,
            token,
            true,
            true,
            || ready(false),
            || async { panic!("cancelled exit must not retire the session") },
            || async { panic!("cancelled exit must not invoke the platform") },
            || ready(true),
        ));
        assert!(matches!(cancelled, Ok(false)));
        assert!(!fixture.host.consume_save_conflict_exit(token).unwrap());
        assert!(fixture.host.session_save_conflicted(token).unwrap());

        // The cancelled request relinquishes its reservation.
        let outcome = ready_future(crate::save_handoff::conflict_exit(
            fixture.owner,
            token,
            true,
            true,
            || {
                if lock_during_confirm {
                    fixture.host.lock(token.handle).unwrap();
                }
                ready(true)
            },
            || async { panic!("the host owns retirement on approved exit") },
            || {
                assert!(!lock_during_confirm);
                assert!(fixture.host.consume_save_conflict_exit(token).unwrap());
                assert!(!fixture.host.consume_save_conflict_exit(token).unwrap());
                ready(true)
            },
            || ready(true),
        ));
        if lock_during_confirm {
            assert!(matches!(outcome, Err(BridgeReadError::StaleEpoch)));
        } else {
            assert!(matches!(outcome, Ok(true)));
            assert!(!fixture.host.consume_save_conflict_exit(token).unwrap());
        }
    }
}

#[test]
fn late_conflict_retirement_cannot_exit_after_a_replacement_selection() {
    use crate::api::{BridgeWindowSelection, run_save_conflict_exit};
    use std::{cell::Cell, future::ready};

    let _gate = gate();
    for replacement_phase in [None, Some("confirmation"), Some("retirement")] {
        let fixture = Fixture::new("fixture-only");
        let session = fixture.unlock("fixture-only", false).unwrap();
        let token = SessionToken {
            handle: session.session_handle,
            epoch: session.epoch,
        };
        fixture.host.record_save_conflict(token).unwrap();
        let window = BridgeWindowSelection::new();
        window.publish("original".into(), false).unwrap();
        let retired = Cell::new(false);
        let exited = Cell::new(false);
        let result = ready_future(run_save_conflict_exit(
            &window,
            fixture.owner,
            token.handle,
            token.epoch,
            false,
            true,
            || {
                if replacement_phase == Some("confirmation") {
                    window.publish("replacement".into(), false).unwrap();
                }
                Box::pin(ready(true))
            },
            || {
                retired.set(true);
                window.observe(None);
                if replacement_phase == Some("retirement") {
                    window.publish("replacement".into(), false).unwrap();
                    window.observe(None);
                }
                Box::pin(ready(true))
            },
            || {
                exited.set(true);
                Box::pin(ready(true))
            },
            || Box::pin(ready(true)),
        ));
        assert!(matches!(result, Ok(value) if value == replacement_phase.is_none()));
        assert_eq!(retired.get(), replacement_phase != Some("confirmation"));
        assert_eq!(exited.get(), replacement_phase.is_none());
    }
}

#[test]
fn fallback_conflict_exit_cannot_retire_after_lock_during_confirmation() {
    use crate::api::BridgeReadError;
    use std::future::ready;

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", false).unwrap();
    let token = SessionToken {
        handle: session.session_handle,
        epoch: session.epoch,
    };
    fixture.host.record_save_conflict(token).unwrap();
    let result = ready_future(crate::save_handoff::conflict_exit(
        fixture.owner,
        token,
        false,
        true,
        || {
            fixture.host.lock(token.handle).unwrap();
            ready(true)
        },
        || async { panic!("a revoked confirmation cannot retire the document") },
        || async { panic!("a revoked confirmation cannot exit the application") },
        || ready(true),
    ));
    assert!(matches!(result, Err(BridgeReadError::StaleEpoch)));
}

#[test]
fn untracked_save_scope_cleanup_blocks_the_live_session_until_reopened() {
    use crate::api::{BridgeReadError, BridgeSaveScopeReply, query_session_write_state};
    use std::future::ready;

    let _gate = gate();
    let fixture = Fixture::new("fixture-only");
    let session = fixture.unlock("fixture-only", true).unwrap();
    let read =
        || query_session_write_state(fixture.owner, session.session_handle, session.epoch).unwrap();
    let before = read();
    assert!(!before.needs_recovery);

    let result = ready_future(crate::save_handoff::run(
        fixture.owner,
        session.session_handle,
        session.epoch,
        before.revision,
        || {
            ready(BridgeSaveScopeReply {
                request: None,
                failure: Some("save_scope_invalid".into()),
            })
        },
        || async { panic!("no scope to configure") },
        |_| async { panic!("an invalid scope cannot request another grant") },
        |_, _| async { panic!("nothing was saved") },
        || ready(Err(BridgeReadError::Internal)),
        || ready(true),
    ));
    assert_eq!(result.failure.as_deref(), Some("save_grant_unconfirmed"));
    assert!(result.saved.is_none());
    let after = read();
    assert!(after.needs_recovery);
    assert!(!after.can_save);
    assert_eq!(after.revision, before.revision);
}

#[test]
fn save_failure_cannot_publish_after_lock_during_scope_close() {
    let _gate = gate();
    let f = Fixture::new("fixture-only");
    let session = f.unlock("fixture-only", true).unwrap();
    let revision =
        crate::api::query_session_write_state(f.owner, session.session_handle, session.epoch)
            .unwrap()
            .revision;
    let result = ready_future(crate::save_handoff::run(
        f.owner,
        session.session_handle,
        session.epoch,
        revision,
        || {
            std::future::ready(crate::api::BridgeSaveScopeReply {
                request: None,
                failure: Some("unavailable".into()),
            })
        },
        || async { panic!("policy must not be read without a scope") },
        |_| async { panic!("an unavailable scope cannot be renewed") },
        |_, _| async { panic!("no write was accepted") },
        || {
            assert_eq!(crate::kl_host_lock_sessions(f.owner), 0);
            std::future::ready(Ok(true))
        },
        || std::future::ready(true),
    ));
    assert_eq!(result.failure.as_deref(), Some("core_4"));
    assert!(result.saved.is_none() && result.error.is_none());
}
