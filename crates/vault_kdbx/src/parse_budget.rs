//! Authenticated pre-model parse charges, distinct from retained models, source
//! ciphertext and KDF/decompression. Layout allowances are not allocator RSS.
use crate::resident::Budget;
use std::sync::{Arc, OnceLock};
pub(super) const IMAGE_BYTES: usize = 768 * 1024 * 1024;
pub(super) fn shared() -> Arc<Budget> {
    static BUDGET: OnceLock<Arc<Budget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(Budget::new(IMAGE_BYTES, IMAGE_BYTES)))
        .clone()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::*;
    use std::sync::{
        Condvar, Mutex,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    };
    use std::time::Duration;
    use vault_application::CoreHost;
    struct Gate {
        entered: mpsc::Sender<()>,
        ready: Mutex<bool>,
        changed: Condvar,
    }
    struct Codec {
        pool: Arc<Budget>,
        reached: Arc<AtomicUsize>,
        gate: Option<Arc<Gate>>,
    }
    fn credentials() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        }
    }
    impl VaultCodec for Codec {
        fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            decode_document_with_budgets(
                input,
                credentials(),
                resident::shared(),
                self.pool.clone(),
                || {
                    self.reached.fetch_add(1, Ordering::SeqCst);
                    if let Some(gate) = &self.gate {
                        let _ = gate.entered.send(());
                        let ready = gate.ready.lock().unwrap();
                        let (ready, _) = gate
                            .changed
                            .wait_timeout_while(ready, Duration::from_secs(5), |ready| !*ready)
                            .unwrap();
                        assert!(*ready);
                    }
                },
            )
            .map(|model| Box::new(model) as Box<dyn VaultDocument>)
        }
    }
    fn fixture() -> Vec<u8> {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.root_mut()
            .add_entry()
            .set_unprotected(fields::TITLE, "synthetic");
        let mut input = Vec::new();
        db.save(&mut input, DatabaseKey::new().with_password("fixture-only"))
            .unwrap();
        input
    }
    #[test]
    fn core_parse_refuses_before_model_work_and_returns_charge_on_late_model_refusal() {
        assert!(Arc::ptr_eq(&shared(), &shared()));
        let input = fixture();
        let pool = Arc::new(Budget::new(2 << 20, 2 << 20));
        let reached = Arc::new(AtomicUsize::new(0));
        let codec = Codec {
            pool: pool.clone(),
            reached: reached.clone(),
            gate: None,
        };
        let host = CoreHost::default();
        let blocker = pool.reserve(2 << 20).unwrap();
        assert_eq!(
            host.unlock(&codec, &input, "fixture-only").err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(reached.load(Ordering::SeqCst), 0);
        drop(blocker);
        let token = host.unlock(&codec, &input, "fixture-only").unwrap();
        assert_eq!(reached.load(Ordering::SeqCst), 1);
        assert!(host.page(token, 0, 1).is_ok());
        // Returned model pays its own resident fee; parse work is truly finished.
        assert!(pool.reserve(2 << 20).is_ok());
        assert_eq!(
            decode_document_with_budgets(
                &input,
                credentials(),
                Arc::new(Budget::new(0, 0)),
                pool.clone(),
                || {}
            )
            .err(),
            Some(CoreError::ResourceLimit)
        );
        assert!(pool.reserve(2 << 20).is_ok());
    }
    #[test]
    fn lock_all_and_shutdown_revoke_results_without_returning_active_parse_fee() {
        for shutdown in [false, true] {
            let pool = Arc::new(Budget::new(2 << 20, 2 << 20));
            let (entered, receiving) = mpsc::channel();
            let gate = Arc::new(Gate {
                entered,
                ready: Mutex::new(false),
                changed: Condvar::new(),
            });
            let codec = Codec {
                pool: pool.clone(),
                reached: Arc::new(AtomicUsize::new(0)),
                gate: Some(gate.clone()),
            };
            let host = Arc::new(CoreHost::default());
            let working = host.clone();
            let input = fixture();
            let worker = std::thread::spawn(move || working.unlock(&codec, &input, "fixture-only"));
            let paused = receiving.recv_timeout(Duration::from_secs(2)).is_ok();
            if shutdown {
                host.shutdown();
            } else {
                host.lock_all().unwrap();
            }
            let refused = pool.reserve(2 << 20).err();
            *gate.ready.lock().unwrap() = true;
            gate.changed.notify_all();
            let result = worker.join().unwrap().err();
            assert!(
                paused,
                "parse hook was not reached; worker result: {result:?}"
            );
            assert_eq!(refused, Some(CoreError::ResourceLimit));
            assert_eq!(
                result,
                Some(if shutdown {
                    CoreError::InvalidHandle
                } else {
                    CoreError::StaleEpoch
                })
            );
            assert!(pool.reserve(2 << 20).is_ok());
        }
    }
}
