use super::*;
use std::{
    fs::{self, File},
    os::{fd::AsFd, unix::fs::PermissionsExt},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    time::Duration,
};
use vault_application::{
    CoreHost, UnlockCredentials,
    save::{CommitOutcome, RecoveryDisposition, SavePhase},
    storage::{MemoryStorage, StorageProvider, StorageVersion},
};
use vault_domain::{CoreError, FieldEdit};
use vault_kdbx::{EditableKdbxCodec, KdbxCodec};

// Each scenario exercises the same process-wide recovery byte pool. Keep
// independent complete workflows isolated; quota admission has its own test.
fn serial() -> std::sync::MutexGuard<'static, ()> {
    static LOCK: Mutex<()> = Mutex::new(());
    LOCK.lock().unwrap_or_else(|poison| poison.into_inner())
}
#[derive(Default)]
struct Authority {
    revoked: AtomicBool,
}
impl NamespaceFence for Authority {
    fn check(&self) -> io::Result<()> {
        if self.revoked.load(Ordering::SeqCst) {
            Err(io::Error::other("revoked"))
        } else {
            Ok(())
        }
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        self.check()?;
        mutation.execute()
    }
}
fn credentials(mode: u8) -> UnlockCredentials<'static> {
    static KEY: [u8; 32] = [19; 32];
    UnlockCredentials {
        password: match mode {
            0 | 1 => Some("synthetic-recovery-password"),
            2 => None,
            _ => Some(""),
        },
        keyfile: if mode == 0 { None } else { Some(&KEY) },
    }
}
fn fixture(mode: u8) -> Vec<u8> {
    let mut db = keepass::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    db.root_mut()
        .add_entry()
        .set_unprotected("Title", "synthetic-original");
    let creds = credentials(mode);
    let mut key = keepass::DatabaseKey::new();
    if let Some(password) = creds.password {
        key = key.with_password(password);
    }
    if let Some(keyfile) = creds.keyfile {
        key = key.with_keyfile(&mut &keyfile[..]).unwrap();
    }
    let mut bytes = Vec::new();
    db.save(&mut bytes, key).unwrap();
    bytes
}
fn directory() -> (tempfile::TempDir, File) {
    let dir = tempfile::tempdir().unwrap();
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o700)).unwrap();
    let root = File::open(dir.path()).unwrap();
    (dir, root)
}
fn attach(
    host: &CoreHost,
    observed: &vault_application::storage::EncryptedSnapshot,
    mode: u8,
) -> (u64, vault_application::SessionToken, u64, String) {
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, &observed.bytes).unwrap();
    let token = host
        .unlock_source(&EditableKdbxCodec, source, credentials(mode))
        .unwrap();
    let binding = host.save_attach(token, observed).unwrap();
    let entry = host.page(token, 0, 1).unwrap().entries[0].id.clone();
    (source, token, binding, entry)
}
fn changes(value: &str) -> [FieldEdit; 1] {
    [FieldEdit {
        name: "Title".into(),
        value: value.into(),
        protected: None,
        remove: false,
    }]
}

#[test]
fn disk_draft_lock_fresh_credentials_recovery_edit_and_save_all_modes() {
    let _serial = serial();
    for mode in 0..4 {
        let original = fixture(mode);
        let original_storage = MemoryStorage::default();
        original_storage
            .commit("original", &original, None)
            .unwrap();
        let observed = original_storage.read_snapshot("original").unwrap();
        let (_dir, root) = directory();
        let authority = Authority::default();
        let id = RecoveryId::new([mode + 1; 32]).unwrap();
        let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
        let store = state.bind(root.as_fd(), &authority).unwrap();
        let host = CoreHost::default();
        let (_, token, binding, entry) = attach(&host, &observed, mode);
        let plan = host
            .edit_prepare_recoverable(
                token,
                binding,
                &entry,
                &changes("synthetic-first"),
                id,
                &store,
            )
            .unwrap();
        assert_eq!(host.save_status(binding).unwrap().revision, 1);
        let blob = store.read().unwrap();
        assert!(blob.encrypted() == plan.encrypted());
        assert_eq!(
            blob.disposition(id, &original).unwrap(),
            RecoveryDisposition::Unsaved
        );
        assert_eq!(
            original_storage.read_snapshot("original").unwrap().bytes,
            original
        );
        host.lock_all().unwrap();
        drop(plan);
        drop(host);
        drop(state);
        // Entirely new state and host. The persisted envelope, not an old plan
        // or retained unlocked model, is the recovery authority for these bytes.
        let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
        let store = state.bind(root.as_fd(), &authority).unwrap();
        let recovered = store.read().unwrap();
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, &original).unwrap();
        assert_eq!(
            host.unlock_recovery_source(
                &EditableKdbxCodec,
                source,
                id,
                &recovered,
                &observed,
                UnlockCredentials {
                    password: Some("synthetic-wrong"),
                    keyfile: None
                }
            )
            .err(),
            Some(CoreError::AuthenticationFailed)
        );
        assert_eq!(
            host.unlock_recovery_source(
                &KdbxCodec,
                source,
                id,
                &recovered,
                &observed,
                credentials(mode)
            )
            .err(),
            Some(CoreError::UnsupportedFormat)
        );
        let (token, binding) = host
            .unlock_recovery_source(
                &EditableKdbxCodec,
                source,
                id,
                &recovered,
                &observed,
                credentials(mode),
            )
            .unwrap();
        assert_eq!(
            host.field_value(token, &entry, "Title").unwrap().value,
            "synthetic-first"
        );
        assert_eq!(host.save_status(binding).unwrap().phase, SavePhase::Dirty);
        assert!(
            host.edit_prepare(token, binding, &entry, &changes("cannot-bypass-draft"))
                .is_err()
        );
        assert!(
            host.edit_title(token, binding, &entry, "cannot-bypass-draft")
                .is_err()
        );
        let plan = host
            .edit_prepare_recoverable(
                token,
                binding,
                &entry,
                &changes("synthetic-second"),
                id,
                &store,
            )
            .unwrap();
        assert_eq!(store.read().unwrap().revision(), 2);
        host.save_cancel_prepared(plan.ticket).unwrap();
        drop(plan);
        assert_eq!(
            host.save_prepare_session(token, binding).err(),
            Some(CoreError::Conflict)
        );
        let accepted = store.read().unwrap();
        let plan = host
            .save_prepare_recovery(token, binding, &accepted)
            .unwrap();
        assert!(plan.encrypted() == accepted.encrypted());
        host.save_begin(plan.ticket).unwrap();
        original_storage
            .commit("original", plan.encrypted(), Some(plan.expected))
            .unwrap();
        let saved = original_storage.read_snapshot("original").unwrap();
        assert_eq!(
            store.read().unwrap().disposition(id, &saved.bytes).unwrap(),
            RecoveryDisposition::AlreadySaved
        );
        assert_eq!(
            host.save_complete(
                plan.ticket,
                CommitOutcome::Committed(original_storage.read_snapshot("original").unwrap())
            )
            .unwrap()
            .phase,
            SavePhase::Clean
        );
        let plain = CoreHost::default();
        let token2 = plain
            .unlock_with_credentials(&KdbxCodec, &saved.bytes, credentials(mode))
            .unwrap();
        assert_eq!(
            plain.field_value(token2, &entry, "Title").unwrap().value,
            "synthetic-second"
        );
        // A subsequent edit after source advancement can replace the saved draft.
        let plan = host
            .edit_prepare_recoverable(
                token,
                binding,
                &entry,
                &changes("synthetic-third"),
                id,
                &store,
            )
            .unwrap();
        assert_eq!(
            store.read().unwrap().disposition(id, &saved.bytes).unwrap(),
            RecoveryDisposition::Unsaved
        );
        host.save_cancel_prepared(plan.ticket).unwrap();
        host.lock_all().unwrap();
    }
}

#[test]
fn private_directory_and_wrong_source_conflicts_preserve_original_draft() {
    let _serial = serial();
    let (dir, root) = directory();
    let authority = Authority::default();
    let id = RecoveryId::new([7; 32]).unwrap();
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o755)).unwrap();
    assert!(RecoveryFileState::new(root.as_fd(), id, &authority).is_err());
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o700)).unwrap();
    let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
    let store = state.bind(root.as_fd(), &authority).unwrap();
    let original = fixture(0);
    let memory = MemoryStorage::default();
    memory.commit("original", &original, None).unwrap();
    let observed = memory.read_snapshot("original").unwrap();
    let host = CoreHost::default();
    let (_, token, binding, entry) = attach(&host, &observed, 0);
    let plan = host
        .edit_prepare_recoverable(
            token,
            binding,
            &entry,
            &changes("accepted-first"),
            id,
            &store,
        )
        .unwrap();
    let old = store.read().unwrap();
    assert_eq!(
        old.disposition(RecoveryId::new([8; 32]).unwrap(), &original),
        Err(StorageError::Conflict)
    );
    assert_eq!(
        old.disposition(id, b"external encrypted bytes"),
        Err(StorageError::Conflict)
    );
    // A new, unrecovered session must never silently replace a pending draft.
    let other = CoreHost::default();
    let (_, token2, binding2, entry2) = attach(&other, &observed, 0);
    assert_eq!(
        other
            .edit_prepare_recoverable(
                token2,
                binding2,
                &entry2,
                &changes("blind-new-session"),
                id,
                &store
            )
            .err(),
        Some(CoreError::Conflict)
    );
    assert_eq!(other.save_status(binding2).unwrap().phase, SavePhase::Clean);
    assert!(store.read().unwrap().encoded() == old.encoded());
    host.save_cancel_prepared(plan.ticket).unwrap();
    authority.revoked.store(true, Ordering::SeqCst);
    assert!(
        host.edit_prepare_recoverable(token, binding, &entry, &changes("revoked"), id, &store)
            .is_err()
    );
    assert_eq!(host.save_status(binding).unwrap().revision, 1);
    assert_eq!(
        host.field_value(token, &entry, "Title").unwrap().value,
        "accepted-first"
    );
}

struct Paused<'a> {
    store: &'a dyn RecoveryStore,
    entered: mpsc::Sender<()>,
    release: Mutex<mpsc::Receiver<()>>,
}
impl RecoveryStore for Paused<'_> {
    fn persist(
        &self,
        draft: RecoveryDraft<'_>,
        publication: &RecoveryPublication<'_>,
    ) -> Result<(), StorageError> {
        self.store.persist(draft, publication)?;
        self.entered.send(()).unwrap();
        self.release.lock().unwrap().recv().unwrap();
        Ok(())
    }
}
#[test]
fn lock_revoke_shutdown_after_disk_publish_before_model_accept_never_wait_or_reveal() {
    let _serial = serial();
    for action in 0..3 {
        let (_dir, root) = directory();
        let authority = Authority::default();
        let id = RecoveryId::new([action + 11; 32]).unwrap();
        let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
        let store = state.bind(root.as_fd(), &authority).unwrap();
        let original = fixture(0);
        let memory = MemoryStorage::default();
        memory.commit("original", &original, None).unwrap();
        let observed = memory.read_snapshot("original").unwrap();
        let host = Arc::new(CoreHost::default());
        let (_, token, binding, entry) = attach(&host, &observed, 0);
        let (entered, reached) = mpsc::channel();
        let (release, resume) = mpsc::channel();
        let paused = Paused {
            store: &store,
            entered,
            release: Mutex::new(resume),
        };
        std::thread::scope(|scope| {
            let edit = scope.spawn(|| {
                host.edit_prepare_recoverable(
                    token,
                    binding,
                    &entry,
                    &changes("unaccepted-late"),
                    id,
                    &paused,
                )
            });
            reached.recv_timeout(Duration::from_secs(10)).unwrap();
            match action {
                0 => host.lock_all().unwrap(),
                1 => host.save_revoke(binding).unwrap(),
                _ => host.shutdown(),
            }
            release.send(()).unwrap();
            assert!(edit.join().unwrap().is_err());
        });
        assert_eq!(memory.read_snapshot("original").unwrap().bytes, original);
        let draft = store.read().unwrap();
        let normal = CoreHost::default();
        let fresh = normal
            .unlock_with_credentials(&KdbxCodec, draft.encrypted(), credentials(0))
            .unwrap();
        assert_eq!(
            normal.field_value(fresh, &entry, "Title").unwrap().value,
            "unaccepted-late"
        );
        if action == 1 {
            assert_eq!(
                host.field_value(token, &entry, "Title").unwrap().value,
                "synthetic-original"
            );
        } else {
            assert!(host.field_value(token, &entry, "Title").is_err());
        }
    }
}

#[test]
fn malformed_draft_refuses_replay_or_replacement_and_preserves_files() {
    let _serial = serial();
    let (dir, root) = directory();
    let authority = Authority::default();
    let id = RecoveryId::new([77; 32]).unwrap();
    let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
    let store = state.bind(root.as_fd(), &authority).unwrap();
    let path = dir.path().join(&state.name);
    fs::write(&path, b"invalid envelope").unwrap();
    assert_eq!(store.read().err(), Some(StorageError::RecoveryRequired));
    let memory = MemoryStorage::default();
    let original = fixture(0);
    memory.commit("source", &original, None).unwrap();
    let observed = memory.read_snapshot("source").unwrap();
    let host = CoreHost::default();
    let (_, token, binding, entry) = attach(&host, &observed, 0);
    assert!(
        host.edit_prepare_recoverable(token, binding, &entry, &changes("not-accepted"), id, &store)
            .is_err()
    );
    assert_eq!(host.save_status(binding).unwrap().revision, 0);
    assert_eq!(fs::read(path).unwrap(), b"invalid envelope");
    assert_eq!(
        memory.read_snapshot("source").unwrap().version,
        StorageVersion(observed.version.0)
    );
}

#[test]
fn failed_disk_draft_update_keeps_previous_accepted_revision_and_bytes() {
    let _serial = serial();
    let (dir, root) = directory();
    let authority = Authority::default();
    let id = RecoveryId::new([31; 32]).unwrap();
    let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
    let store = state.bind(root.as_fd(), &authority).unwrap();
    let original = fixture(0);
    let memory = MemoryStorage::default();
    memory.commit("source", &original, None).unwrap();
    let observed = memory.read_snapshot("source").unwrap();
    let host = CoreHost::default();
    let (_, token, binding, entry) = attach(&host, &observed, 0);
    let plan = host
        .edit_prepare_recoverable(token, binding, &entry, &changes("accepted"), id, &store)
        .unwrap();
    host.save_cancel_prepared(plan.ticket).unwrap();
    let before = store.read().unwrap();
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o500)).unwrap();
    let result =
        host.edit_prepare_recoverable(token, binding, &entry, &changes("disk-refused"), id, &store);
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o700)).unwrap();
    assert!(result.is_err());
    assert_eq!(host.save_status(binding).unwrap().phase, SavePhase::Dirty);
    assert_eq!(host.save_status(binding).unwrap().revision, 1);
    assert_eq!(
        host.field_value(token, &entry, "Title").unwrap().value,
        "accepted"
    );
    assert!(store.read().unwrap().encoded() == before.encoded());
    let _retry = host
        .edit_prepare_recoverable(token, binding, &entry, &changes("retry"), id, &store)
        .unwrap();
    assert_eq!(store.read().unwrap().revision(), 2);
}

#[test]
fn envelope_header_length_checksum_and_ciphertext_corruption_refuse_recovery() {
    let _serial = serial();
    let (dir, root) = directory();
    let authority = Authority::default();
    let id = RecoveryId::new([33; 32]).unwrap();
    let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
    let store = state.bind(root.as_fd(), &authority).unwrap();
    let original = fixture(0);
    let memory = MemoryStorage::default();
    memory.commit("source", &original, None).unwrap();
    let observed = memory.read_snapshot("source").unwrap();
    let host = CoreHost::default();
    let (_, token, binding, entry) = attach(&host, &observed, 0);
    let _plan = host
        .edit_prepare_recoverable(token, binding, &entry, &changes("accepted"), id, &store)
        .unwrap();
    let before = store.read().unwrap();
    let path = dir.path().join(&state.name);
    for offset in [0, 8, 40, 72, 104, 112, 120, 152] {
        let mut corrupted = before.encoded().to_vec();
        corrupted[offset] ^= 1;
        fs::write(&path, &corrupted).unwrap();
        assert_eq!(store.read().err(), Some(StorageError::RecoveryRequired));
        assert_eq!(fs::read(&path).unwrap(), corrupted);
    }
    fs::write(path, before.encoded()).unwrap();
    assert!(store.read().unwrap().encoded() == before.encoded());
}

struct PausedCodec {
    entered: mpsc::Sender<()>,
    release: Mutex<mpsc::Receiver<()>>,
}
impl vault_application::VaultCodec for PausedCodec {
    fn unlock(
        &self,
        bytes: &[u8],
        password: &str,
    ) -> Result<Box<dyn vault_application::VaultDocument>, CoreError> {
        let model = EditableKdbxCodec.unlock(bytes, password)?;
        self.entered.send(()).unwrap();
        self.release.lock().unwrap().recv().unwrap();
        Ok(model)
    }
}
#[test]
fn recovery_decrypt_cannot_publish_after_source_revoke_lock_or_shutdown() {
    let _serial = serial();
    let (_dir, root) = directory();
    let authority = Authority::default();
    let id = RecoveryId::new([88; 32]).unwrap();
    let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
    let store = state.bind(root.as_fd(), &authority).unwrap();
    let original = fixture(0);
    let memory = MemoryStorage::default();
    memory.commit("source", &original, None).unwrap();
    let observed = memory.read_snapshot("source").unwrap();
    let initial = CoreHost::default();
    let (_, token, binding, entry) = attach(&initial, &observed, 0);
    let _plan = initial
        .edit_prepare_recoverable(token, binding, &entry, &changes("accepted"), id, &store)
        .unwrap();
    initial.lock_all().unwrap();
    let blob = store.read().unwrap();
    for action in 0..3 {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, &original).unwrap();
        let (entered, reached) = mpsc::channel();
        let (release, resume) = mpsc::channel();
        let codec = PausedCodec {
            entered,
            release: Mutex::new(resume),
        };
        std::thread::scope(|scope| {
            let worker = scope.spawn(|| {
                host.unlock_recovery_source(&codec, source, id, &blob, &observed, credentials(0))
            });
            reached.recv_timeout(Duration::from_secs(10)).unwrap();
            match action {
                0 => host.source_revoke(source).unwrap(),
                1 => host.lock_all().unwrap(),
                _ => host.shutdown(),
            }
            release.send(()).unwrap();
            assert!(worker.join().unwrap().is_err());
        });
    }
}

#[test]
fn explicit_retirement_is_exact_retryable_and_keeps_encrypted_archive_all_modes() {
    let _serial = serial();
    for mode in 0..4 {
        let original = fixture(mode);
        let storage = MemoryStorage::default();
        storage.commit("original", &original, None).unwrap();
        let observed = storage.read_snapshot("original").unwrap();
        let (dir, root) = directory();
        let authority = Authority::default();
        let id = RecoveryId::new([mode + 41; 32]).unwrap();
        let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
        let store = state.bind(root.as_fd(), &authority).unwrap();
        let host = CoreHost::default();
        let (_, token, binding, entry) = attach(&host, &observed, mode);
        let first = host
            .edit_prepare_recoverable(
                token,
                binding,
                &entry,
                &changes("discarded-first"),
                id,
                &store,
            )
            .unwrap();
        let stale = store.read().unwrap().fingerprint();
        host.save_cancel_prepared(first.ticket).unwrap();
        drop(first);
        let second = host
            .edit_prepare_recoverable(
                token,
                binding,
                &entry,
                &changes("discarded-second"),
                id,
                &store,
            )
            .unwrap();
        let blob = store.read().unwrap();
        let hash = blob.fingerprint();
        let encoded = blob.encoded().to_vec();
        drop(blob);
        assert_eq!(store.retire(stale), Err(StorageError::Conflict));
        assert_eq!(store.read().unwrap().fingerprint(), hash);
        host.lock_all().unwrap();
        drop(second);
        store.retire(hash).unwrap();
        assert_eq!(store.read().err(), Some(StorageError::NotFound));
        store.retire(hash).unwrap();
        let archives: Vec<_> = fs::read_dir(dir.path())
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .filter(|path| {
                path.file_name()
                    .unwrap()
                    .to_string_lossy()
                    .starts_with(".keeplune-retired-")
            })
            .collect();
        assert_eq!(archives.len(), 1);
        assert_eq!(fs::read(&archives[0]).unwrap(), encoded);
        // An explicit fresh editing decision can create a new draft from the
        // unchanged original. Neither old fields nor old history are reapplied.
        let fresh = CoreHost::default();
        let (_, token, binding, entry) = attach(&fresh, &observed, mode);
        let plan = fresh
            .edit_prepare_recoverable(token, binding, &entry, &changes("fresh-edit"), id, &store)
            .unwrap();
        assert_eq!(fresh.save_status(binding).unwrap().revision, 1);
        assert_eq!(store.retire(hash), Err(StorageError::Conflict));
        assert_eq!(store.read().unwrap().encrypted(), plan.encrypted());
        assert_eq!(storage.read_snapshot("original").unwrap().bytes, original);
        assert_eq!(fs::read(&archives[0]).unwrap(), encoded);
    }
}

#[test]
fn retirement_refuses_corruption_pending_transaction_revoked_fence_and_archive_collision() {
    let _serial = serial();
    let original = fixture(0);
    let storage = MemoryStorage::default();
    storage.commit("original", &original, None).unwrap();
    let observed = storage.read_snapshot("original").unwrap();
    let (dir, root) = directory();
    let authority = Authority::default();
    let id = RecoveryId::new([51; 32]).unwrap();
    let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
    let store = state.bind(root.as_fd(), &authority).unwrap();
    let host = CoreHost::default();
    let (_, token, binding, entry) = attach(&host, &observed, 0);
    let plan = host
        .edit_prepare_recoverable(
            token,
            binding,
            &entry,
            &changes("retain-on-failure"),
            id,
            &store,
        )
        .unwrap();
    let blob = store.read().unwrap();
    let hash = blob.fingerprint();
    let bytes = blob.encoded().to_vec();
    drop(blob);
    host.lock_all().unwrap();
    drop(plan);
    let active = dir.path().join(&state.name);
    let pending = dir.path().join(".keeplune-transaction.new");
    fs::write(&pending, b"synthetic-pending").unwrap();
    assert_eq!(store.retire(hash), Err(StorageError::RecoveryRequired));
    assert_eq!(fs::read(&active).unwrap(), bytes);
    fs::remove_file(pending).unwrap();
    authority.revoked.store(true, Ordering::SeqCst);
    assert!(store.retire(hash).is_err());
    authority.revoked.store(false, Ordering::SeqCst);
    let mut corrupt = bytes.clone();
    corrupt[120] ^= 1;
    fs::write(&active, &corrupt).unwrap();
    assert_eq!(store.retire(hash), Err(StorageError::RecoveryRequired));
    assert_eq!(fs::read(&active).unwrap(), corrupt);
    fs::write(&active, &bytes).unwrap();
    // A pre-existing different archive must never be overwritten or removed.
    let hex = |value: [u8; 32]| value.iter().map(|b| format!("{b:02x}")).collect::<String>();
    use sha2::{Digest, Sha256};
    let scope: [u8; 32] = Sha256::digest(state.name.as_bytes()).into();
    let archive = dir.path().join(format!(
        ".keeplune-retired-{}-{}.klr",
        hex(scope),
        hex(hash)
    ));
    fs::write(&archive, b"synthetic-collision").unwrap();
    assert_eq!(store.retire(hash), Err(StorageError::Conflict));
    assert_eq!(fs::read(&archive).unwrap(), b"synthetic-collision");
    assert_eq!(fs::read(&active).unwrap(), bytes);
}

struct RetirementSample {
    directory: tempfile::TempDir,
    root: File,
    id: RecoveryId,
    hash: [u8; 32],
    bytes: Vec<u8>,
}
fn retirement_sample() -> RetirementSample {
    let original = fixture(0);
    let storage = MemoryStorage::default();
    storage.commit("original", &original, None).unwrap();
    let observed = storage.read_snapshot("original").unwrap();
    let (directory, root) = directory();
    fs::write(
        directory.path().join(".synthetic-retirement"),
        b"synthetic-retirement-only\n",
    )
    .unwrap();
    let authority = Authority::default();
    let id = RecoveryId::new([61; 32]).unwrap();
    let state = RecoveryFileState::new(root.as_fd(), id, &authority).unwrap();
    let store = state.bind(root.as_fd(), &authority).unwrap();
    let host = CoreHost::default();
    let (_, token, binding, entry) = attach(&host, &observed, 0);
    let plan = host
        .edit_prepare_recoverable(
            token,
            binding,
            &entry,
            &changes("retirement-interruption"),
            id,
            &store,
        )
        .unwrap();
    let blob = store.read().unwrap();
    let hash = blob.fingerprint();
    let bytes = blob.encoded().to_vec();
    host.lock_all().unwrap();
    drop(plan);
    RetirementSample {
        directory,
        root,
        id,
        hash,
        bytes,
    }
}

struct RetirementFence {
    count: std::sync::atomic::AtomicUsize,
    operation: usize,
    after: bool,
    pause: bool,
}
impl NamespaceFence for RetirementFence {
    fn check(&self) -> io::Result<()> {
        Ok(())
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        let current = self.count.fetch_add(1, Ordering::SeqCst) + 1;
        let stop = || -> io::Result<()> {
            if self.pause {
                use std::io::{Read, Write};
                println!("RETIRE_PAUSED");
                io::stdout().flush()?;
                io::stdin().read_exact(&mut [0u8; 1])?;
            }
            Err(io::Error::other("synthetic-retirement-refusal"))
        };
        if current == self.operation && !self.after {
            return stop();
        }
        mutation.execute()?;
        if current == self.operation && self.after {
            return stop();
        }
        Ok(())
    }
}
#[test]
fn retirement_namespace_refusals_keep_draft_or_matching_archive_and_allow_retry() {
    let _serial = serial();
    for operation in 1..=2 {
        for after in [false, true] {
            let sample = retirement_sample();
            let fence = RetirementFence {
                count: 0.into(),
                operation,
                after,
                pause: false,
            };
            let state = RecoveryFileState::new(sample.root.as_fd(), sample.id, &fence).unwrap();
            let store = state.bind(sample.root.as_fd(), &fence).unwrap();
            let error = store.retire(sample.hash).unwrap_err();
            assert_eq!(
                error,
                if operation == 2 {
                    StorageError::CommitUncertain
                } else {
                    StorageError::Unavailable
                }
            );
            let authority = Authority::default();
            let state = RecoveryFileState::new(sample.root.as_fd(), sample.id, &authority).unwrap();
            let store = state.bind(sample.root.as_fd(), &authority).unwrap();
            store.retire(sample.hash).unwrap();
            assert_eq!(store.read().err(), Some(StorageError::NotFound));
            let archived = fs::read_dir(sample.directory.path())
                .unwrap()
                .filter_map(Result::ok)
                .find(|entry| {
                    entry
                        .file_name()
                        .to_string_lossy()
                        .starts_with(".keeplune-retired-")
                })
                .unwrap();
            assert_eq!(fs::read(archived.path()).unwrap(), sample.bytes);
        }
    }
}

#[test]
fn retirement_sigkill_child() {
    let Some(path) = std::env::var_os("KEEPLUNE_RETIRE_CHILD_DIRECTORY") else {
        return;
    };
    let path = std::path::PathBuf::from(path);
    assert_eq!(
        fs::read(path.join(".synthetic-retirement")).unwrap(),
        b"synthetic-retirement-only\n"
    );
    let point: usize = std::env::var("KEEPLUNE_RETIRE_CHILD_POINT")
        .unwrap()
        .parse()
        .unwrap();
    assert!((0..4).contains(&point));
    let root = File::open(path).unwrap();
    let id = RecoveryId::new([61; 32]).unwrap();
    let fence = RetirementFence {
        count: 0.into(),
        operation: point / 2 + 1,
        after: point % 2 == 1,
        pause: true,
    };
    let state = RecoveryFileState::new(root.as_fd(), id, &fence).unwrap();
    let store = state.bind(root.as_fd(), &fence).unwrap();
    let hash = store.read().unwrap().fingerprint();
    let _ = store.retire(hash);
    panic!("synthetic retirement child unexpectedly resumed");
}

#[test]
fn four_actual_retirement_sigkills_keep_valid_ciphertext_and_release_transaction_lock() {
    use std::{
        io::BufRead,
        os::unix::process::ExitStatusExt,
        process::{Command, Stdio},
    };
    let _serial = serial();
    for point in 0..4 {
        let sample = retirement_sample();
        let mut child = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "recovery::tests::retirement_sigkill_child",
                "--nocapture",
                "--test-threads=1",
            ])
            .env("KEEPLUNE_RETIRE_CHILD_DIRECTORY", sample.directory.path())
            .env("KEEPLUNE_RETIRE_CHILD_POINT", point.to_string())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let output = child.stdout.take().unwrap();
        let (send, ready) = mpsc::channel();
        let reader = std::thread::spawn(move || {
            for line in io::BufReader::new(output).lines().map_while(Result::ok) {
                if line.contains("RETIRE_PAUSED") {
                    let _ = send.send(());
                    break;
                }
            }
        });
        let paused = ready.recv_timeout(Duration::from_secs(10));
        // Always reap the owned process even if its observation fails.
        let _ = child.kill();
        let status = child.wait().unwrap();
        reader.join().unwrap();
        assert!(paused.is_ok());
        assert_eq!(status.signal(), Some(9));
        let authority = Authority::default();
        let state = RecoveryFileState::new(sample.root.as_fd(), sample.id, &authority).unwrap();
        let store = state.bind(sample.root.as_fd(), &authority).unwrap();
        if let Ok(blob) = store.read() {
            assert_eq!(blob.fingerprint(), sample.hash);
        }
        store.retire(sample.hash).unwrap();
        assert_eq!(store.read().err(), Some(StorageError::NotFound));
        let archive = fs::read_dir(sample.directory.path())
            .unwrap()
            .filter_map(Result::ok)
            .find(|entry| {
                entry
                    .file_name()
                    .to_string_lossy()
                    .starts_with(".keeplune-retired-")
            })
            .unwrap();
        assert_eq!(fs::read(archive.path()).unwrap(), sample.bytes);
    }
}
