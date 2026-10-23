//! Separate prospective XML conversion quota. Stage buffers/KDF/parse remain
//! separate concerns; a charge is not measured allocator RSS.
use crate::resident::Budget;
use std::sync::{Arc, OnceLock};
pub(super) const DOCUMENT_BYTES: usize = 128 * 1024 * 1024;
const IMAGE_BYTES: usize = 256 * 1024 * 1024;
pub(super) fn shared() -> Arc<Budget> {
    static BUDGET: OnceLock<Arc<Budget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(Budget::new(IMAGE_BYTES, DOCUMENT_BYTES)))
        .clone()
}

#[cfg(all(test, feature = "dev-fixtures"))]
mod tests {
    use super::*;
    use crate::*;
    use std::sync::{Condvar, Mutex, mpsc};
    use std::time::Duration;
    use vault_application::{
        CoreHost,
        save::SavePhase,
        storage::{EncryptedSnapshot, StorageVersion},
    };
    struct Gate {
        entered: mpsc::Sender<()>,
        ready: Mutex<bool>,
        changed: Condvar,
    }
    struct Codec {
        pool: Arc<Budget>,
        gate: Option<Arc<Gate>>,
    }
    struct Model {
        document: KdbxDocument,
        pool: Arc<Budget>,
        gate: Option<Arc<Gate>>,
    }
    fn credentials() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        }
    }
    impl VaultCodec for Codec {
        fn unlock(&self, bytes: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            let mut document = decode_document(bytes, credentials())?;
            document.fixture_mode = Some(synthetic_edit::FixtureMode::Password);
            Ok(Box::new(Model {
                document,
                pool: self.pool.clone(),
                gate: self.gate.clone(),
            }))
        }
    }
    impl VaultDocument for Model {
        fn page(&self, offset: u64, limit: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            self.document.page(offset, limit)
        }
        fn edit_title(&mut self, id: &str, title: &str) -> Result<(), CoreError> {
            self.document.edit_title(id, title)
        }
        fn encode(&self, credentials: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
            synthetic_edit::encode_with_budget(
                &self.document,
                credentials,
                self.pool.clone(),
                || {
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
        }
    }
    fn attach(host: &CoreHost, codec: &Codec) -> (vault_application::SessionToken, u64) {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "synthetic");
            entry.set_protected("SyntheticField", "x".repeat(4096));
            entry.id().uuid().to_string()
        };
        let mut input = Vec::new();
        db.save(&mut input, DatabaseKey::new().with_password("fixture-only"))
            .unwrap();
        let token = host.unlock(codec, &input, "fixture-only").unwrap();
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
        (token, binding)
    }
    #[test]
    fn real_core_conversion_refusal_preserves_dirty_and_retries_after_release() {
        assert!(Arc::ptr_eq(&shared(), &shared()));
        let pool = Arc::new(Budget::new(1 << 20, 1 << 20));
        let host = CoreHost::default();
        let (token, binding) = attach(
            &host,
            &Codec {
                pool: pool.clone(),
                gate: None,
            },
        );
        let blocker = pool.reserve(1 << 20).unwrap();
        assert_eq!(
            host.save_prepare(token, binding, credentials()).err(),
            Some(CoreError::ResourceLimit)
        );
        let status = host.save_status(binding).unwrap();
        assert_eq!(status.phase, SavePhase::Dirty);
        assert_eq!(status.revision, 1);
        assert!(status.attempt.is_none());
        assert_eq!(host.page(token, 0, 1).unwrap().revision, 1);
        drop(blocker);
        let plan = host.save_prepare(token, binding, credentials()).unwrap();
        assert!(
            KdbxCodec
                .unlock_with_credentials(plan.encrypted(), credentials())
                .is_ok()
        );
        // Conversion scratch is already gone; output has its separate plan lease.
        assert!(pool.reserve(1 << 20).is_ok());
    }
    #[test]
    fn shutdown_does_not_return_in_flight_conversion_reservation() {
        let pool = Arc::new(Budget::new(1 << 20, 1 << 20));
        let (entered, receiving) = mpsc::channel();
        let gate = Arc::new(Gate {
            entered,
            ready: Mutex::new(false),
            changed: Condvar::new(),
        });
        let host = Arc::new(CoreHost::default());
        let (token, binding) = attach(
            &host,
            &Codec {
                pool: pool.clone(),
                gate: Some(gate.clone()),
            },
        );
        let saving = host.clone();
        let worker = std::thread::spawn(move || saving.save_prepare(token, binding, credentials()));
        let paused = receiving.recv_timeout(Duration::from_secs(2)).is_ok();
        host.shutdown();
        let refused = pool.reserve(1 << 20).err();
        *gate.ready.lock().unwrap() = true;
        gate.changed.notify_all();
        assert_eq!(worker.join().unwrap().err(), Some(CoreError::InvalidHandle));
        assert!(paused);
        assert_eq!(refused, Some(CoreError::ResourceLimit));
        assert!(pool.reserve(1 << 20).is_ok());
    }
}
