//! Pre-KDF and bulk codec-buffer charges. These capacity/worker allowances are
//! distinct from RSS, caller-owned input/output, retained models and DTO pools.
use crate::{MAX_DATABASE_BYTES, payload, preflight::KdfWork, resident::Budget};
use std::sync::{Arc, OnceLock};
use vault_domain::CoreError;
pub(super) const IMAGE_BYTES: usize = 512 * 1024 * 1024;
const BASE: usize = 4 * 1024 * 1024;
const LANE_ALLOWANCE: usize = 16 * 1024 * 1024;
pub(super) fn shared() -> Arc<Budget> {
    static BUDGET: OnceLock<Arc<Budget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(Budget::new(IMAGE_BYTES, IMAGE_BYTES)))
        .clone()
}
fn kdf(work: KdfWork) -> Result<usize, CoreError> {
    work.memory
        .checked_add(
            (work.lanes as usize)
                .checked_mul(LANE_ALLOWANCE)
                .ok_or(CoreError::ResourceLimit)?,
        )
        .and_then(|bytes| bytes.checked_add(BASE))
        .ok_or(CoreError::ResourceLimit)
}
pub(super) fn read_charge(work: KdfWork, input: usize) -> Result<usize, CoreError> {
    if input > MAX_DATABASE_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    // HMAC concatenate/decrypt overlap plus capped decompression growth; stages
    // are sequential with KDF. The existing file/payload bounds still apply.
    let buffers = input
        .checked_mul(4)
        .and_then(|bytes| bytes.checked_add(payload::MAX_PAYLOAD_BYTES.checked_mul(2)?))
        .and_then(|bytes| bytes.checked_add(BASE))
        .ok_or(CoreError::ResourceLimit)?;
    Ok(kdf(work)?.max(buffers))
}
#[cfg(any(feature = "dev-fixtures", feature = "local-write"))]
pub(super) fn encode_charge(config: &keepass::config::KdfConfig) -> Result<usize, CoreError> {
    use keepass::config::KdfConfig;
    let work = match config {
        KdfConfig::Aes { .. } => KdfWork {
            memory: 0,
            lanes: 0,
        },
        KdfConfig::Argon2 {
            memory,
            parallelism,
            ..
        }
        | KdfConfig::Argon2id {
            memory,
            parallelism,
            ..
        } => KdfWork {
            memory: usize::try_from(*memory).map_err(|_| CoreError::ResourceLimit)?,
            lanes: *parallelism,
        },
        _ => return Err(CoreError::UnsupportedFormat),
    };
    let buffers = MAX_DATABASE_BYTES
        .checked_mul(3)
        .and_then(|bytes| bytes.checked_add(BASE))
        .ok_or(CoreError::ResourceLimit)?;
    Ok(kdf(work)?.max(buffers))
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
    impl VaultCodec for Codec {
        fn unlock(
            &self,
            input: &[u8],
            password: &str,
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            decode_document_with_work_budgets(
                input,
                UnlockCredentials {
                    password: Some(password),
                    keyfile: None,
                },
                resident::shared(),
                parse_budget::shared(),
                self.pool.clone(),
                || {
                    // Actual front owners have ended before parse-model work.
                    assert!(self.pool.reserve(IMAGE_BYTES).is_ok());
                },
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
    fn fixture() -> (Vec<u8>, String) {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "synthetic");
            entry.id().uuid().to_string()
        };
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password("fixture-only"))
            .unwrap();
        (bytes, id)
    }
    #[test]
    fn work_fees_cover_current_maxima_and_refuse_overflow() {
        assert!(Arc::ptr_eq(&shared(), &shared()));
        let work = KdfWork {
            memory: 256 * 1024 * 1024,
            lanes: 8,
        };
        let read = read_charge(work, MAX_DATABASE_BYTES).unwrap();
        assert!(read >= work.memory + 8 * LANE_ALLOWANCE && read <= IMAGE_BYTES);
        assert!(
            read_charge(
                KdfWork {
                    memory: usize::MAX,
                    lanes: 8
                },
                0
            )
            .is_err()
        );
        assert!(read_charge(work, usize::MAX).is_err());
        assert!(
            read_charge(
                KdfWork {
                    memory: 0,
                    lanes: 0
                },
                0
            )
            .unwrap()
                >= payload::MAX_PAYLOAD_BYTES * 2
        );
    }
    #[test]
    fn core_work_refuses_before_kdf_and_returns_charge_on_auth_failure_or_handoff() {
        let (input, _) = fixture();
        let pool = Arc::new(Budget::new(IMAGE_BYTES, IMAGE_BYTES));
        let reached = Arc::new(AtomicUsize::new(0));
        let codec = Codec {
            pool: pool.clone(),
            reached: reached.clone(),
            gate: None,
        };
        let host = CoreHost::default();
        let blocker = pool.reserve(IMAGE_BYTES).unwrap();
        assert_eq!(
            host.unlock(&codec, &input, "synthetic-wrong").err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(reached.load(Ordering::SeqCst), 0);
        drop(blocker);
        assert_eq!(
            host.unlock(&codec, &input, "synthetic-wrong").err(),
            Some(CoreError::AuthenticationFailed)
        );
        assert!(pool.reserve(IMAGE_BYTES).is_ok());
        let token = host.unlock(&codec, &input, "fixture-only").unwrap();
        assert!(host.page(token, 0, 1).is_ok());
        assert!(pool.reserve(IMAGE_BYTES).is_ok());
    }
    #[test]
    fn lock_all_and_shutdown_keep_pre_kdf_reservation_until_work_exits() {
        for shutdown in [false, true] {
            let (input, _) = fixture();
            let pool = Arc::new(Budget::new(IMAGE_BYTES, IMAGE_BYTES));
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
            let reading = host.clone();
            let worker = std::thread::spawn(move || reading.unlock(&codec, &input, "fixture-only"));
            let paused = receiving.recv_timeout(Duration::from_secs(2)).is_ok();
            if shutdown {
                host.shutdown();
            } else {
                host.lock_all().unwrap();
            }
            let refused = pool.reserve(IMAGE_BYTES).err();
            *gate.ready.lock().unwrap() = true;
            gate.changed.notify_all();
            let result = worker.join().unwrap().err();
            assert!(paused);
            assert_eq!(refused, Some(CoreError::ResourceLimit));
            assert_eq!(
                result,
                Some(if shutdown {
                    CoreError::InvalidHandle
                } else {
                    CoreError::StaleEpoch
                })
            );
            assert!(pool.reserve(IMAGE_BYTES).is_ok());
        }
    }
    #[cfg(feature = "dev-fixtures")]
    #[test]
    fn core_save_work_refusal_keeps_edit_and_retries_without_returning_plan_quota() {
        use vault_application::{
            save::SavePhase,
            storage::{EncryptedSnapshot, StorageVersion},
        };
        struct EditCodec(Arc<Budget>);
        struct Model(KdbxDocument, Arc<Budget>);
        impl VaultCodec for EditCodec {
            fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
                let mut model = decode_document(input, credentials()).unwrap();
                model.fixture_mode = Some(synthetic_edit::FixtureMode::Password);
                Ok(Box::new(Model(model, self.0.clone())))
            }
        }
        impl VaultDocument for Model {
            fn page(&self, offset: u64, limit: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
                self.0.page(offset, limit)
            }
            fn edit_title(&mut self, id: &str, title: &str) -> Result<(), CoreError> {
                self.0.edit_title(id, title)
            }
            fn encode(&self, credentials: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
                synthetic_edit::encode_with_work_budget(
                    &self.0,
                    credentials,
                    conversion_budget::shared(),
                    self.1.clone(),
                    || {},
                    || {},
                )
            }
        }
        fn credentials() -> UnlockCredentials<'static> {
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            }
        }
        let (input, id) = fixture();
        let pool = Arc::new(Budget::new(IMAGE_BYTES, IMAGE_BYTES));
        let host = CoreHost::default();
        let token = host
            .unlock(&EditCodec(pool.clone()), &input, "fixture-only")
            .unwrap();
        let binding = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: input,
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        host.edit_title(token, binding, &id, "modified").unwrap();
        let blocker = pool.reserve(IMAGE_BYTES).unwrap();
        assert_eq!(
            host.save_prepare(token, binding, credentials()).err(),
            Some(CoreError::ResourceLimit)
        );
        let status = host.save_status(binding).unwrap();
        assert_eq!(status.phase, SavePhase::Dirty);
        assert_eq!(status.revision, 1);
        assert!(status.attempt.is_none());
        assert!(host.page(token, 0, 1).unwrap().entries[0].title.as_deref() == Some("modified"));
        drop(blocker);
        let plan = host.save_prepare(token, binding, credentials()).unwrap();
        assert!(
            KdbxCodec
                .unlock_with_credentials(plan.encrypted(), credentials())
                .is_ok()
        );
        assert!(pool.reserve(IMAGE_BYTES).is_ok());
    }
}
