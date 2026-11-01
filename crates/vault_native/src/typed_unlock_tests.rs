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
}
impl Fixture {
    fn new(password: &str) -> Self {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.root_mut()
            .add_entry()
            .set_unprotected("Title", "synthetic unlock entry");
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
                editable && cfg!(all(unix, feature = "local-product"))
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
            editable && cfg!(all(unix, feature = "local-product"))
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
