//! Change only the current in-memory encoding key and master-key timestamp.
//! The caller atomically accepts this model with its durable encrypted recovery.
use super::*;
pub(super) fn stage(
    document: &KdbxDocument,
    credentials: UnlockCredentials<'_>,
) -> Result<vault_application::StagedEdit, CoreError> {
    if !document.supports_recovery_save() {
        return Err(CoreError::UnsupportedFormat);
    }
    let key = session_codec::SessionKey::new(&credentials)?;
    let mut lease = document._resident.fork()?;
    lease.grow(65536)?;
    let mut staged = KdbxDocument {
        authentication: authentication::Authentication::default(),
        database: document.database.clone(),
        session_key: Some(key),
        order: document.order.clone(),
        restrictions: document.restrictions.clone(),
        #[cfg(feature = "dev-fixtures")]
        fixture_mode: None,
        _resident: lease,
    };
    staged.database.meta.master_key_changed = Some(keepass::db::Times::now());
    let actual = document_charge(&staged)?;
    if actual > staged._resident.charged() {
        return Err(CoreError::Internal);
    }
    staged._resident.shrink(actual)?;
    let encrypted = session_codec::encode(&staged)?;
    Ok(vault_application::StagedEdit {
        document: Box::new(staged),
        encrypted,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
        mpsc,
    };
    use vault_application::{
        CoreHost,
        save::{RecoveryDraft, RecoveryId, RecoveryPublication, RecoveryStore, SavePhase},
        storage::{MemoryStorage, StorageError, StorageProvider},
    };
    fn credentials(mode: u8, new: bool) -> UnlockCredentials<'static> {
        static OLD: [u8; 32] = [7; 32];
        static NEW: [u8; 32] = [19; 32];
        UnlockCredentials {
            password: if mode == 2 {
                None
            } else if mode == 3 {
                Some("")
            } else {
                Some(if new {
                    "synthetic changed key"
                } else {
                    "synthetic old key"
                })
            },
            keyfile: if mode == 0 {
                None
            } else {
                Some(if new { &NEW } else { &OLD })
            },
        }
    }
    fn fixture(mode: u8) -> Vec<u8> {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        {
            let mut group = db.root_mut();
            let mut entry = group.add_entry();
            entry.set_protected(fields::PASSWORD, "synthetic protected field");
            entry.add_attachment("synthetic.bin", Value::Unprotected(vec![7, 0, 255]));
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            credentials_key(&credentials(mode, false)).unwrap(),
        )
        .unwrap();
        bytes
    }
    #[test]
    fn all_sixteen_credential_transitions_preserve_fields_and_allow_continued_new_key_edits() {
        for old in 0..4 {
            for new in 0..4 {
                let source = fixture(old);
                let original = EditableKdbxCodec
                    .unlock_with_credentials(&source, credentials(old, false))
                    .unwrap();
                let changed = original.stage_credentials(credentials(new, true)).unwrap();
                assert!(
                    KdbxCodec
                        .unlock_with_credentials(&changed.encrypted, credentials(new, true))
                        .is_ok()
                );
                assert!(matches!(
                    KdbxCodec.unlock_with_credentials(&changed.encrypted, credentials(old, false)),
                    Err(CoreError::AuthenticationFailed)
                ));
                assert!(
                    KdbxCodec
                        .unlock_with_credentials(
                            &original.encode_session().unwrap(),
                            credentials(old, false)
                        )
                        .is_ok()
                );
                let entry = changed.document.page(0, 1).unwrap().1[0].id.clone();
                let edits = [vault_domain::FieldEdit {
                    name: "Notes".into(),
                    value: "synthetic next edit".into(),
                    protected: Some(true),
                    remove: false,
                }];
                let edited = changed.document.stage_edit(&entry, &edits).unwrap();
                assert!(
                    KdbxCodec
                        .unlock_with_credentials(&edited.encrypted, credentials(new, true))
                        .is_ok()
                );
                let reverted = edited
                    .document
                    .stage_credentials(credentials(old, false))
                    .unwrap();
                assert!(
                    KdbxCodec
                        .unlock_with_credentials(&reverted.encrypted, credentials(old, false))
                        .is_ok()
                );
                assert!(
                    reverted
                        .document
                        .entry_fields(&entry)
                        .unwrap()
                        .iter()
                        .any(|field| field.name == "Notes" && field.protected)
                );
            }
        }
    }
    struct Capture {
        fail: bool,
        bytes: Mutex<Vec<u8>>,
    }
    impl RecoveryStore for Capture {
        fn persist(
            &self,
            draft: RecoveryDraft<'_>,
            publication: &RecoveryPublication<'_>,
        ) -> Result<(), StorageError> {
            if self.fail {
                return Err(StorageError::Unavailable);
            }
            let copy = draft.encrypted().to_vec();
            publication
                .publish(|| *self.bytes.lock().unwrap() = copy)
                .map_err(|_| StorageError::Unavailable)
        }
    }
    fn host(input: &[u8]) -> (Arc<CoreHost>, vault_application::SessionToken, u64) {
        let host = Arc::new(CoreHost::default());
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, input).unwrap();
        let token = host
            .unlock_source(&EditableKdbxCodec, source, credentials(0, false))
            .unwrap();
        let store = MemoryStorage::default();
        store.commit("synthetic", input, None).unwrap();
        let binding = host
            .save_attach(token, &store.read_snapshot("synthetic").unwrap())
            .unwrap();
        (host, token, binding)
    }
    #[test]
    fn failed_durable_credential_change_keeps_old_encoding_key_and_revision() {
        let source = fixture(0);
        let (host, token, binding) = host(&source);
        let id = RecoveryId::new([9; 32]).unwrap();
        let failing = Capture {
            fail: true,
            bytes: Mutex::new(Vec::new()),
        };
        assert!(
            host.change_credentials_recoverable(
                token,
                binding,
                credentials(1, true),
                0,
                id,
                &failing
            )
            .is_err()
        );
        let state = host.save_status(binding).unwrap();
        assert_eq!((state.revision, state.phase), (0, SavePhase::Clean));
        let capture = Capture {
            fail: false,
            bytes: Mutex::new(Vec::new()),
        };
        let entry = host.page(token, 0, 1).unwrap().entries[0].id.clone();
        let edits = [vault_domain::FieldEdit {
            name: "Notes".into(),
            value: "synthetic after refusal".into(),
            protected: Some(true),
            remove: false,
        }];
        let plan = host
            .edit_prepare_recoverable(token, binding, &entry, &edits, id, &capture)
            .unwrap();
        assert!(
            KdbxCodec
                .unlock_with_credentials(plan.encrypted(), credentials(0, false))
                .is_ok()
        );
        assert!(
            KdbxCodec
                .unlock_with_credentials(plan.encrypted(), credentials(1, true))
                .is_err()
        );
    }
    struct Paused {
        entered: mpsc::Sender<()>,
        proceed: Mutex<mpsc::Receiver<()>>,
        published: AtomicBool,
    }
    impl RecoveryStore for Paused {
        fn persist(
            &self,
            _: RecoveryDraft<'_>,
            publication: &RecoveryPublication<'_>,
        ) -> Result<(), StorageError> {
            self.entered.send(()).unwrap();
            self.proceed
                .lock()
                .unwrap()
                .recv_timeout(std::time::Duration::from_secs(3))
                .unwrap();
            publication
                .publish(|| self.published.store(true, Ordering::SeqCst))
                .map_err(|_| StorageError::Unavailable)
        }
    }
    #[test]
    fn locking_during_new_key_recovery_io_is_nonblocking_and_prevents_late_acceptance() {
        let source = fixture(0);
        let (host, token, binding) = host(&source);
        let id = RecoveryId::new([9; 32]).unwrap();
        let (entered, receiving) = mpsc::channel();
        let (resume, proceed) = mpsc::channel();
        let store = Arc::new(Paused {
            entered,
            proceed: Mutex::new(proceed),
            published: AtomicBool::new(false),
        });
        let (working, working_store) = (host.clone(), store.clone());
        let worker = std::thread::spawn(move || {
            working.change_credentials_recoverable(
                token,
                binding,
                credentials(1, true),
                0,
                id,
                working_store.as_ref(),
            )
        });
        let paused = receiving
            .recv_timeout(std::time::Duration::from_secs(2))
            .is_ok();
        if !paused {
            let _ = resume.send(());
            let error = worker.join().unwrap().err();
            panic!("credential persistence hook was not reached; worker error: {error:?}");
        }
        let now = std::time::Instant::now();
        host.lock(token.handle).unwrap();
        assert!(now.elapsed() < std::time::Duration::from_secs(1));
        resume.send(()).unwrap();
        assert!(worker.join().unwrap().is_err());
        assert!(!store.published.load(Ordering::SeqCst));
        assert!(host.page(token, 0, 1).is_err());
    }
    #[test]
    fn invalid_credentials_and_prepaid_clone_refusal_leave_original_usable() {
        let bytes = fixture(0);
        let old = credentials(0, false);
        let pool = Arc::new(resident::Budget::new(256 * 1024, 256 * 1024));
        let mut doc = decode_document_with_budget(&bytes, old, pool.clone()).unwrap();
        doc.session_key = Some(session_codec::SessionKey::new(&credentials(0, false)).unwrap());
        assert!(matches!(
            doc.stage_credentials(UnlockCredentials {
                password: None,
                keyfile: None
            }),
            Err(CoreError::InvalidArgument)
        ));
        let blocker = pool.reserve(256 * 1024 - doc._resident.charged()).unwrap();
        assert!(matches!(
            doc.stage_credentials(credentials(1, true)),
            Err(CoreError::ResourceLimit)
        ));
        drop(blocker);
        assert!(
            KdbxCodec
                .unlock_with_credentials(&doc.encode_session().unwrap(), credentials(0, false))
                .is_ok()
        );
    }
}
