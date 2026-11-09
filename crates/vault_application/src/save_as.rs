//! Ordinary KDBX4.1 Save As candidates from the current qualified model.
//! Plans retain ciphertext only and never confer original-file overwrite authority.
use crate::{
    CoreHost, SessionToken, byte_budget::ByteReservation, save, storage::MAX_SNAPSHOT_BYTES,
};
use vault_domain::CoreError;

/// Process-local identity of one freshly authenticated private recovery copy.
/// No fields/ciphertext or file capability are included.
pub struct RecoveryCopyIdentity {
    pub source: Option<(u64, u64)>,
    pub generation: u64,
    pub revision: u64,
}

/// Owns ciphertext and quota, never a decrypted model or retained credentials.
/// No Clone/Debug/serialization and no public constructor.
pub struct SaveAsPlan {
    origin: SaveAsOrigin,
    purpose: SaveAsPurpose,
    host_stream: u64,
    generation: u64,
    revision: u64,
    source_epoch: Option<(u64, u64)>,
    encrypted: Vec<u8>,
    // Drop actual bytes before returning their quota, even after host shutdown.
    _reservation: ByteReservation,
    publication: std::sync::Mutex<CopyPublicationState>,
    canceled: std::sync::atomic::AtomicBool,
    completed: std::sync::atomic::AtomicBool,
}
#[derive(Clone, Copy, PartialEq, Eq)]
enum SaveAsPurpose {
    Copy,
    ManualBackup,
}
enum SaveAsOrigin {
    Session(SessionToken),
    Recovery(CopiedRecovery),
    DetachedRecovery(CopiedRecovery),
}
struct EncoderPermit<'a>(&'a CoreHost);

/// Exact authenticated encrypted draft represented by a verified copy. Session
/// origins close old editing work first; this is never a general discard.
pub struct CopiedRecovery {
    source: save::RecoveryId,
    candidate: save::EncryptedIdentity,
    revision: u64,
}
impl CopiedRecovery {
    pub fn source(&self) -> save::RecoveryId {
        self.source
    }
    pub fn matches(&self, blob: &save::RecoveryBlob) -> bool {
        self.source == blob.source()
            && self.candidate == blob.candidate()
            && self.revision == blob.revision()
    }
}
impl Drop for EncoderPermit<'_> {
    fn drop(&mut self) {
        let mut state = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        state.encoders_in_flight -= 1;
    }
}
impl CoreHost {
    /// Verified copy only. Invalidate old work before allowing exact draft
    /// archival. This does not mark the original file saved or change it.
    pub fn finish_save_as(&self, plan: &SaveAsPlan) -> Result<Option<CopiedRecovery>, CoreError> {
        let mut state = self.state()?;
        self.save_as_check_locked(&state, plan)?;
        let publication = plan.publication.lock().map_err(|_| CoreError::Internal)?;
        if publication.phase != SaveAsPhase::Created {
            return Err(CoreError::Conflict);
        }
        if plan.purpose == SaveAsPurpose::ManualBackup {
            // Keep the original session live. Repeated completion checks must
            // still enforce clean; explicit close releases/cancels this plan.
            return Ok(None);
        }
        let proof = match &plan.origin {
            SaveAsOrigin::Session(token) => {
                let proof = state.saves.copied_recovery(*token, plan.revision)?;
                state
                    .sessions
                    .remove(&token.handle)
                    .ok_or(CoreError::InvalidHandle)?;
                state.saves.invalidate_session(token.handle);
                proof
            }
            SaveAsOrigin::Recovery(proof) | SaveAsOrigin::DetachedRecovery(proof) => {
                Some((proof.source, proof.candidate))
            }
        };
        plan.canceled
            .store(true, std::sync::atomic::Ordering::SeqCst);
        state.changed()?;
        plan.completed
            .store(true, std::sync::atomic::Ordering::SeqCst);
        Ok(proof.map(|(source, candidate)| CopiedRecovery {
            source,
            candidate,
            revision: plan.revision,
        }))
    }
    /// Synchronous finalization fence for one ordinary copy. After completion,
    /// the old session is deliberately absent; source/host authority and absence
    /// of replacement unlocked work still gate exact recovery archival.
    pub fn session_copy_finalization<T>(
        &self,
        plan: &SaveAsPlan,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        if plan.session_copy_identity().is_none() {
            return Err(CoreError::InvalidArgument);
        }
        self.copy_finalization(plan, action)
    }
    pub fn recovery_copy_finalization<T>(
        &self,
        plan: &SaveAsPlan,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        if plan.recovery_copy_identity().is_none() {
            return Err(CoreError::InvalidArgument);
        }
        self.copy_finalization(plan, action)
    }
    fn copy_finalization<T>(
        &self,
        plan: &SaveAsPlan,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        if !plan.completed.load(std::sync::atomic::Ordering::SeqCst) {
            self.save_as_check_locked(&state, plan)?;
        } else {
            if state.journal.stream != plan.host_stream || state.generation != plan.generation {
                return Err(CoreError::StaleEpoch);
            }
            if state.unlocks_in_flight != 0
                || plan
                    .source_epoch
                    .is_some_and(|(source, _)| state.recovery_retirements.contains_key(&source))
            {
                return Err(CoreError::Conflict);
            }
            match plan.source_epoch {
                Some((source, epoch)) => Self::check_recovery_copy_source(&state, source, epoch)?,
                None => Self::check_detached_recovery_host(&state)?,
            }
        }
        Ok(action())
    }

    fn check_recovery_copy_source(
        state: &crate::HostState,
        id: u64,
        epoch: u64,
    ) -> Result<(), CoreError> {
        let source = state.sources.get(&id).ok_or(CoreError::StaleEpoch)?;
        if state.recovery_retirements.contains_key(&id) {
            return Err(CoreError::Conflict);
        }
        if source.epoch != epoch || !source.has_snapshot || source.pending.is_some() {
            return Err(CoreError::StaleEpoch);
        }
        if state
            .sessions
            .values()
            .any(|s| s.source == Some(id) && s.document.is_some())
        {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }

    /// Capability fence for explicit private-recovery transaction settlement.
    /// Only a short namespace action may run inside this closure; never IO,
    /// hashing, authentication or a recursive Core call.
    pub fn recovery_copy_scope_publication<T>(
        &self,
        source: Option<(u64, u64)>,
        generation: u64,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        if state.generation != generation {
            return Err(CoreError::StaleEpoch);
        }
        if state.unlocks_in_flight != 0 {
            return Err(CoreError::Conflict);
        }
        match source {
            Some((id, epoch)) => Self::check_recovery_copy_source(&state, id, epoch)?,
            None => Self::check_detached_recovery_host(&state)?,
        }
        Ok(action())
    }

    /// Fresh authentication of a private encrypted draft for create-only copy.
    /// No editing session or original-file save binding is created. The exact
    /// authenticated ciphertext is retained, never decoded fields or credentials.
    pub fn prepare_recovery_save_as(
        &self,
        codec: &dyn crate::VaultCodec,
        source: u64,
        id: save::RecoveryId,
        blob: &save::RecoveryBlob,
        expected_fingerprint: [u8; 32],
        credentials: crate::UnlockCredentials<'_>,
    ) -> Result<SaveAsPlan, CoreError> {
        self.prepare_recovery_copy(
            codec,
            Some(source),
            id,
            blob,
            expected_fingerprint,
            credentials,
        )
    }

    /// Recover a private draft when the original file cannot be opened. This
    /// exclusive host has no source or session and can only create a new copy.
    /// Authentication grants no original-file read or overwrite authority.
    pub fn prepare_detached_recovery_save_as(
        &self,
        codec: &dyn crate::VaultCodec,
        id: save::RecoveryId,
        blob: &save::RecoveryBlob,
        expected_fingerprint: [u8; 32],
        credentials: crate::UnlockCredentials<'_>,
    ) -> Result<SaveAsPlan, CoreError> {
        self.prepare_recovery_copy(codec, None, id, blob, expected_fingerprint, credentials)
    }

    fn check_detached_recovery_host(state: &crate::HostState) -> Result<(), CoreError> {
        if !state.sources.is_empty() || !state.sessions.is_empty() {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }

    fn prepare_recovery_copy(
        &self,
        codec: &dyn crate::VaultCodec,
        source: Option<u64>,
        id: save::RecoveryId,
        blob: &save::RecoveryBlob,
        expected_fingerprint: [u8; 32],
        credentials: crate::UnlockCredentials<'_>,
    ) -> Result<SaveAsPlan, CoreError> {
        if blob.source() != id || blob.fingerprint() != expected_fingerprint {
            return Err(CoreError::Conflict);
        }
        let permit = self.begin_unlock()?;
        let (source_epoch, host_stream, reservation) = {
            let state = self.state()?;
            if state.generation != permit.generation {
                return Err(CoreError::StaleEpoch);
            }
            // This prepare owns exactly one permit. Other authentication work
            // must settle before admitting an exclusive private recovery copy.
            if state.unlocks_in_flight != 1 {
                return Err(CoreError::Conflict);
            }
            let source_epoch = if let Some(source) = source {
                let epoch = state
                    .sources
                    .get(&source)
                    .ok_or(CoreError::InvalidHandle)?
                    .epoch;
                Self::check_recovery_copy_source(&state, source, epoch)?;
                Some((source, epoch))
            } else {
                Self::check_detached_recovery_host(&state)?;
                None
            };
            let reservation = self
                .plan_budget
                .reserve(MAX_SNAPSHOT_BYTES + std::mem::size_of::<SaveAsPlan>())
                .map_err(|_| CoreError::ResourceLimit)?;
            (source_epoch, state.journal.stream, reservation)
        };
        {
            let model = codec.unlock_with_credentials(blob.encrypted(), credentials)?;
            if !model.supports_recovery_save() {
                return Err(CoreError::UnsupportedFormat);
            }
        }
        let encrypted = blob.encrypted().to_vec();
        if encrypted.is_empty() || encrypted.capacity() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let mut plan = SaveAsPlan {
            purpose: SaveAsPurpose::Copy,
            origin: {
                let proof = CopiedRecovery {
                    source: id,
                    candidate: blob.candidate(),
                    revision: blob.revision(),
                };
                if source.is_some() {
                    SaveAsOrigin::Recovery(proof)
                } else {
                    SaveAsOrigin::DetachedRecovery(proof)
                }
            },
            host_stream,
            generation: permit.generation,
            revision: blob.revision(),
            source_epoch,
            encrypted,
            _reservation: reservation,
            canceled: std::sync::atomic::AtomicBool::new(false),
            completed: std::sync::atomic::AtomicBool::new(false),
            publication: std::sync::Mutex::new(CopyPublicationState {
                target: None,
                phase: SaveAsPhase::Prepared,
            }),
        };
        plan._reservation
            .shrink_to(plan.encrypted.capacity() + std::mem::size_of::<SaveAsPlan>())
            .map_err(|_| CoreError::Internal)?;
        // Keep KDF admission/quota until authentication and candidate allocation
        // finish, then release only our permit before the final same-lock gate.
        drop(permit);
        let state = self.state()?;
        self.save_as_check_locked(&state, &plan)?;
        Ok(plan)
    }

    /// Cancel this destination request without closing the current database.
    pub fn cancel_save_as(&self, plan: &SaveAsPlan) -> Result<(), CoreError> {
        let state = self.state.lock().map_err(|_| CoreError::Internal)?;
        if state.journal.stream != plan.host_stream {
            return Err(CoreError::InvalidHandle);
        }
        plan.completed
            .store(false, std::sync::atomic::Ordering::SeqCst);
        plan.canceled
            .store(true, std::sync::atomic::Ordering::SeqCst);
        Ok(())
    }
    pub fn prepare_save_as(
        &self,
        token: SessionToken,
        expected_revision: u64,
    ) -> Result<SaveAsPlan, CoreError> {
        self.prepare_session_copy(token, expected_revision, SaveAsPurpose::Copy)
    }
    /// Explicit manual backup of a clean current vault. Does not need an
    /// original-file writer grant and never closes/marks the source session.
    pub fn prepare_manual_backup(
        &self,
        token: SessionToken,
        observed_revision: u64,
    ) -> Result<SaveAsPlan, CoreError> {
        self.prepare_session_copy(token, observed_revision, SaveAsPurpose::ManualBackup)
    }
    fn check_manual_backup_clean(
        state: &crate::HostState,
        token: SessionToken,
    ) -> Result<(), CoreError> {
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch {
            return Err(CoreError::StaleEpoch);
        }
        if session.document.is_none() {
            return Err(CoreError::Locked);
        }
        if session.revision != session.saved_revision || !state.saves.session_is_clean(token) {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }
    fn authenticated_backup_snapshot(
        &self,
        token: SessionToken,
        source_epoch: Option<(u64, u64)>,
    ) -> Result<Vec<u8>, CoreError> {
        let (id, _) = source_epoch.ok_or(CoreError::UnsupportedFormat)?;
        let (snapshot, identity) = {
            let state = self.state()?;
            if save::source_epoch(&state, token)? != source_epoch {
                return Err(CoreError::StaleEpoch);
            }
            let session = state
                .sessions
                .get(&token.handle)
                .ok_or(CoreError::InvalidHandle)?;
            let source = state.sources.get(&id).ok_or(CoreError::StaleEpoch)?;
            let snapshot = source
                .provider
                .borrow_snapshot(&id.to_string())
                .map_err(|_| CoreError::StaleEpoch)?;
            (snapshot, session.encrypted_identity)
        };
        if save::EncryptedIdentity::of(snapshot.bytes()) != identity {
            return Err(CoreError::Conflict);
        }
        Ok(snapshot.bytes().to_vec())
    }
    fn prepare_session_copy(
        &self,
        token: SessionToken,
        expected_revision: u64,
        purpose: SaveAsPurpose,
    ) -> Result<SaveAsPlan, CoreError> {
        let document = self.document(token)?;
        let (generation, revision, source_epoch, reservation, host_stream) = {
            let mut state = self.state()?;
            Self::check_document(&state, token, &document)?;
            if purpose == SaveAsPurpose::ManualBackup {
                Self::check_manual_backup_clean(&state, token)?;
            }
            if state.encoders_in_flight >= 4 {
                return Err(CoreError::ResourceLimit);
            }
            let revision = state.sessions[&token.handle].revision;
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            let source_epoch = save::source_epoch(&state, token)?;
            let reservation = self
                .plan_budget
                .reserve(MAX_SNAPSHOT_BYTES + std::mem::size_of::<SaveAsPlan>())
                .map_err(|_| CoreError::ResourceLimit)?;
            state.encoders_in_flight += 1;
            (
                state.generation,
                revision,
                source_epoch,
                reservation,
                state.journal.stream,
            )
        };
        let _permit = EncoderPermit(self);
        let encrypted = {
            let model = document.lock().map_err(|_| CoreError::Internal)?;
            if model.supports_recovery_save() {
                model.encode_session()?
            } else if purpose == SaveAsPurpose::ManualBackup {
                drop(model);
                self.authenticated_backup_snapshot(token, source_epoch)?
            } else {
                return Err(CoreError::UnsupportedFormat);
            }
        };
        let mut plan = SaveAsPlan {
            origin: SaveAsOrigin::Session(token),
            purpose,
            host_stream,
            generation,
            revision,
            source_epoch,
            encrypted,
            _reservation: reservation,
            canceled: std::sync::atomic::AtomicBool::new(false),
            completed: std::sync::atomic::AtomicBool::new(false),
            publication: std::sync::Mutex::new(CopyPublicationState {
                target: None,
                phase: SaveAsPhase::Prepared,
            }),
        };
        if plan.encrypted.is_empty()
            || plan.encrypted.len() > MAX_SNAPSHOT_BYTES
            || plan.encrypted.capacity() > MAX_SNAPSHOT_BYTES
        {
            return Err(CoreError::ResourceLimit);
        }
        plan._reservation
            .shrink_to(plan.encrypted.capacity() + std::mem::size_of::<SaveAsPlan>())
            .map_err(|_| CoreError::Internal)?;
        // Encoding/reopen never hold the lifecycle mutex. Reject late publication.
        let state = self.state()?;
        Self::check_document(&state, token, &document)?;
        if state.generation != generation
            || state.sessions[&token.handle].revision != revision
            || save::source_epoch(&state, token)? != source_epoch
        {
            return Err(CoreError::StaleEpoch);
        }
        self.save_as_check_locked(&state, &plan)?;
        Ok(plan)
    }

    /// Revalidate before borrowing encrypted bytes. A future destination adapter
    /// must additionally check lifecycle inside its atomic publication fence;
    /// this borrow alone is not permission to write or a guarantee across IO.
    pub fn save_as_candidate<'a>(&self, plan: &'a SaveAsPlan) -> Result<&'a [u8], CoreError> {
        let state = self.state()?;
        self.save_as_check_locked(&state, plan)?;
        Ok(&plan.encrypted)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{VaultCodec, VaultDocument, byte_budget::ByteBudget};
    use std::sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    };
    use std::time::Duration;
    struct Codec {
        entered: Option<mpsc::Sender<()>>,
        resume: Arc<(Mutex<bool>, Condvar)>,
        dropped: Arc<AtomicUsize>,
        oversized: bool,
    }
    struct Document {
        entered: Option<mpsc::Sender<()>>,
        resume: Arc<(Mutex<bool>, Condvar)>,
        dropped: Arc<AtomicUsize>,
        oversized: bool,
    }
    impl Drop for Document {
        fn drop(&mut self) {
            self.dropped.fetch_add(1, Ordering::SeqCst);
        }
    }
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document {
                entered: self.entered.clone(),
                resume: self.resume.clone(),
                dropped: self.dropped.clone(),
                oversized: self.oversized,
            }))
        }
    }
    impl VaultDocument for Document {
        fn page(
            &self,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn supports_recovery_save(&self) -> bool {
            true
        }
        fn encode_session(&self) -> Result<Vec<u8>, CoreError> {
            if let Some(entered) = &self.entered {
                entered.send(()).unwrap();
                let mut ready = self.resume.0.lock().unwrap();
                while !*ready {
                    ready = self.resume.1.wait(ready).unwrap();
                }
            }
            let mut output = Vec::with_capacity(if self.oversized {
                MAX_SNAPSHOT_BYTES + 1
            } else {
                32
            });
            output.extend_from_slice(b"synthetic encrypted copy");
            Ok(output)
        }
    }
    fn codec() -> Codec {
        Codec {
            entered: None,
            resume: Arc::new((Mutex::new(true), Condvar::new())),
            dropped: Arc::new(AtomicUsize::new(0)),
            oversized: false,
        }
    }
    fn recovery_copy_blob() -> (save::RecoveryId, save::RecoveryBlob) {
        use crate::storage::StorageProvider;
        use sha2::{Digest, Sha256};
        let id = save::RecoveryId::new([23; 32]).unwrap();
        let encrypted = b"synthetic private encrypted candidate";
        let mut bytes = vec![];
        bytes.extend_from_slice(b"KLDRAFT1");
        bytes.extend_from_slice(&id.bytes());
        bytes.extend_from_slice(&Sha256::digest(b"synthetic base"));
        bytes.extend_from_slice(&Sha256::digest(encrypted));
        bytes.extend_from_slice(&1u64.to_le_bytes());
        bytes.extend_from_slice(&(encrypted.len() as u64).to_le_bytes());
        bytes.extend_from_slice(&[0; 32]);
        bytes.extend_from_slice(encrypted);
        let mut hash = Sha256::new();
        hash.update(&bytes[..120]);
        hash.update(&bytes[152..]);
        bytes[120..152].copy_from_slice(&hash.finalize());
        let store = crate::storage::MemoryStorage::default();
        store.commit("draft", &bytes, None).unwrap();
        (id, save::RecoveryBlob::read(&store, "draft").unwrap().0)
    }
    fn recovery_plan(
        host: &CoreHost,
        source: Option<u64>,
        codec: &dyn VaultCodec,
    ) -> Result<SaveAsPlan, CoreError> {
        let (id, blob) = recovery_copy_blob();
        let credentials = crate::UnlockCredentials {
            password: Some("synthetic"),
            keyfile: None,
        };
        match source {
            Some(source) => host.prepare_recovery_save_as(
                codec,
                source,
                id,
                &blob,
                blob.fingerprint(),
                credentials,
            ),
            None => host.prepare_detached_recovery_save_as(
                codec,
                id,
                &blob,
                blob.fingerprint(),
                credentials,
            ),
        }
    }
    fn recovery_source(host: &CoreHost) -> u64 {
        let source = host.source_create().unwrap();
        host.source_read_publish(host.source_read_begin(source).unwrap(), b"synthetic")
            .unwrap();
        source
    }
    #[test]
    fn recovery_copy_permits_retirement_and_publication_fail_closed() {
        for detached in [false, true] {
            let host = CoreHost::default();
            let source = if detached {
                None
            } else {
                Some(recovery_source(&host))
            };
            let permit = host.begin_unlock().unwrap();
            assert_eq!(
                recovery_plan(&host, source, &codec()).err(),
                Some(CoreError::Conflict)
            );
            drop(permit);
            let plan = recovery_plan(&host, source, &codec()).unwrap();
            // Successful prepare has released its own permit; publication works.
            let publication = host
                .begin_save_as(&plan, crate::allocate_handle().unwrap())
                .unwrap();
            let permit = host.begin_unlock().unwrap();
            assert!(
                publication
                    .with_fence(|| panic!("concurrent KDF namespace"))
                    .is_err()
            );
            assert!(host.save_as_candidate(&plan).is_err());
            drop(permit);
            publication.with_fence(|| ()).unwrap();
            drop(publication);
        }
        let host = CoreHost::default();
        let source = recovery_source(&host);
        let plan = recovery_plan(&host, Some(source), &codec()).unwrap();
        let epoch = plan.source_epoch.unwrap().1;
        let ticket = host
            .prepare_recovery_retirement(source, epoch, plan.generation)
            .unwrap();
        host.check_recovery_retirement(ticket).unwrap();
        assert!(host.save_as_candidate(&plan).is_err());
        assert!(
            host.begin_save_as(&plan, crate::allocate_handle().unwrap())
                .is_err()
        );
        assert_eq!(
            recovery_plan(&host, Some(source), &codec()).err(),
            Some(CoreError::Conflict)
        );
    }
    struct BlockingRecoveryCodec {
        entered: mpsc::Sender<()>,
        resume: Arc<(Mutex<bool>, Condvar)>,
    }
    impl VaultCodec for BlockingRecoveryCodec {
        fn unlock(
            &self,
            encrypted: &[u8],
            password: &str,
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.entered.send(()).unwrap();
            let mut resumed = self.resume.0.lock().unwrap();
            while !*resumed {
                resumed = self.resume.1.wait(resumed).unwrap();
            }
            drop(resumed);
            codec().unlock(encrypted, password)
        }
    }
    #[test]
    fn recovery_copy_controlled_kdf_rejects_competing_host_work_before_plan_publish() {
        for change in [
            "source_session",
            "retirement",
            "detached_source",
            "detached_kdf",
            "lock",
        ] {
            let host = Arc::new(CoreHost::default());
            let source = if change.starts_with("detached") {
                None
            } else {
                Some(recovery_source(&host))
            };
            let (sender, receiver) = mpsc::channel();
            let resume = Arc::new((Mutex::new(false), Condvar::new()));
            let codec = BlockingRecoveryCodec {
                entered: sender,
                resume: resume.clone(),
            };
            let workerhost = host.clone();
            let worker =
                std::thread::spawn(move || recovery_plan(&workerhost, source, &codec).err());
            receiver.recv_timeout(Duration::from_secs(3)).unwrap();
            let mut other_permit = None;
            match change {
                "source_session" => {
                    host.unlock_source(
                        &self::codec(),
                        source.unwrap(),
                        crate::UnlockCredentials {
                            password: Some("synthetic"),
                            keyfile: None,
                        },
                    )
                    .unwrap();
                }
                "retirement" => {
                    let snapshot = host.host_snapshot().unwrap();
                    let source = source.unwrap();
                    let epoch = snapshot
                        .sources
                        .iter()
                        .find(|s| s.handle == source)
                        .unwrap()
                        .epoch;
                    host.prepare_recovery_retirement(source, epoch, snapshot.generation)
                        .unwrap();
                }
                "detached_source" => {
                    recovery_source(&host);
                }
                "detached_kdf" => {
                    other_permit = Some(host.begin_unlock().unwrap());
                }
                _ => {
                    host.lock_all().unwrap();
                }
            }
            *resume.0.lock().unwrap() = true;
            resume.1.notify_all();
            assert!(worker.join().unwrap().is_some(), "{change}");
            drop(other_permit);
        }
    }
    #[test]
    fn recovery_copy_new_source_session_or_lock_blocks_namespace() {
        for change in ["session", "detached_source", "lock"] {
            let host = CoreHost::default();
            let source = if change == "detached_source" {
                None
            } else {
                Some(recovery_source(&host))
            };
            let plan = recovery_plan(&host, source, &codec()).unwrap();
            let publication = host
                .begin_save_as(&plan, crate::allocate_handle().unwrap())
                .unwrap();
            match change {
                "session" => {
                    host.unlock_source(
                        &codec(),
                        source.unwrap(),
                        crate::UnlockCredentials {
                            password: Some("synthetic"),
                            keyfile: None,
                        },
                    )
                    .unwrap();
                }
                "detached_source" => {
                    recovery_source(&host);
                }
                _ => {
                    host.lock_all().unwrap();
                }
            }
            assert!(
                publication
                    .with_fence(|| panic!("revoked recovery namespace"))
                    .is_err()
            );
        }
    }
    #[test]
    fn completed_copy_finalization_fence_retains_exact_source_authority() {
        for change in [
            "unlock",
            "source_read",
            "retirement",
            "lock",
            "cancel",
            "manual",
            "recovery",
        ] {
            let host = CoreHost::default();
            let source = host.source_create().unwrap();
            host.source_read_publish(host.source_read_begin(source).unwrap(), b"synthetic")
                .unwrap();
            let token = host
                .unlock_source(
                    &codec(),
                    source,
                    crate::UnlockCredentials {
                        password: Some("synthetic"),
                        keyfile: None,
                    },
                )
                .unwrap();
            let mut plan = host.prepare_save_as(token, 0).unwrap();
            let publication = host
                .begin_save_as(&plan, crate::allocate_handle().unwrap())
                .unwrap();
            let observed = crate::storage::EncryptedSnapshot {
                bytes: publication.encrypted().to_vec(),
                version: crate::storage::StorageVersion(1),
            };
            publication.complete(Some(observed)).unwrap();
            host.finish_save_as(&plan).unwrap();
            assert!(host.page(token, 0, 1).is_err());
            host.session_copy_finalization(&plan, || ()).unwrap();
            // A real admission permit models an authenticated KDF still in
            // flight, before its replacement session can be published.
            let permit = host.begin_unlock().unwrap();
            assert!(
                host.session_copy_finalization(&plan, || panic!("in-flight unlock namespace"))
                    .is_err()
            );
            drop(permit);
            host.session_copy_finalization(&plan, || ()).unwrap();
            match change {
                "unlock" => {
                    host.unlock_source(
                        &codec(),
                        source,
                        crate::UnlockCredentials {
                            password: Some("synthetic"),
                            keyfile: None,
                        },
                    )
                    .unwrap();
                }
                "source_read" => {
                    host.source_read_begin(source).unwrap();
                }
                "retirement" => {
                    let (source, epoch) = plan.source_epoch.unwrap();
                    let ticket = host
                        .prepare_recovery_retirement(source, epoch, plan.generation)
                        .unwrap();
                    host.check_recovery_retirement(ticket).unwrap();
                }
                "lock" => {
                    host.lock_all().unwrap();
                }
                "cancel" => {
                    host.cancel_save_as(&plan).unwrap();
                }
                "manual" => {
                    plan.purpose = SaveAsPurpose::ManualBackup;
                }
                _ => {
                    plan.origin = SaveAsOrigin::Recovery(CopiedRecovery {
                        source: save::RecoveryId::new([8; 32]).unwrap(),
                        candidate: save::EncryptedIdentity::of(b"synthetic"),
                        revision: 0,
                    });
                }
            }
            // Failed fences never run the namespace action.
            assert!(
                host.session_copy_finalization(&plan, || panic!("revoked completion namespace"))
                    .is_err(),
                "{change}"
            );
        }
    }
    #[test]
    fn ordinary_copy_identity_never_accepts_backup_or_recovery_origins() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let mut plan = host.prepare_save_as(token, 0).unwrap();
        assert_eq!(plan.session_copy_identity(), Some((token, 0)));
        plan.purpose = SaveAsPurpose::ManualBackup;
        assert!(plan.session_copy_identity().is_none());
        plan.purpose = SaveAsPurpose::Copy;
        let proof = || CopiedRecovery {
            source: save::RecoveryId::new([7; 32]).unwrap(),
            candidate: save::EncryptedIdentity::of(b"synthetic"),
            revision: 0,
        };
        plan.origin = SaveAsOrigin::Recovery(proof());
        assert!(plan.session_copy_identity().is_none());
        plan.origin = SaveAsOrigin::DetachedRecovery(proof());
        assert!(plan.session_copy_identity().is_none());
    }
    #[test]
    fn cancel_only_revokes_this_request_and_keeps_the_source_session_open() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        assert_eq!(
            host.prepare_save_as(token, 1).err(),
            Some(CoreError::Conflict)
        );
        let plan = host.prepare_save_as(token, 0).unwrap();
        host.cancel_save_as(&plan).unwrap();
        assert!(host.save_as_candidate(&plan).is_err());
        assert!(host.begin_save_as(&plan, 1).is_err());
        assert!(host.page(token, 0, 1).is_ok());
        let another = host.prepare_save_as(token, 0).unwrap();
        assert!(host.save_as_candidate(&another).is_ok());
    }
    #[test]
    fn cancel_in_flight_revokes_namespace_and_created_result() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        let publication = host.begin_save_as(&plan, 1).unwrap();
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: publication.encrypted().to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        host.cancel_save_as(&plan).unwrap();
        assert_eq!(
            publication.with_fence(|| panic!("canceled namespace must not run")),
            Err(CoreError::StaleEpoch)
        );
        assert_eq!(
            publication.complete(Some(snapshot)),
            Err(CoreError::StaleEpoch)
        );
        assert_eq!(
            host.save_as_phase(&plan).unwrap(),
            SaveAsPhase::NeedsReconciliation
        );
        assert!(host.page(token, 0, 1).is_ok());
    }
    #[test]
    fn independent_copy_can_release_verified_request_without_closing_source() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        let publication = host.begin_save_as(&plan, 1).unwrap();
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: publication.encrypted().to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        publication.complete(Some(snapshot)).unwrap();
        assert_eq!(host.save_as_phase(&plan).unwrap(), SaveAsPhase::Created);
        host.cancel_save_as(&plan).unwrap();
        assert!(host.page(token, 0, 1).is_ok());
        assert!(host.prepare_save_as(token, 0).is_ok());
        assert!(host.finish_save_as(&plan).is_err());
    }

    #[test]
    fn finish_only_closes_the_unchanged_session_after_verified_creation() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        assert_eq!(host.finish_save_as(&plan).err(), Some(CoreError::Conflict));
        assert!(host.page(token, 0, 1).is_ok());
        let publication = host.begin_save_as(&plan, 1).unwrap();
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: publication.encrypted().to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        publication.complete(Some(snapshot)).unwrap();
        host.state()
            .unwrap()
            .sessions
            .get_mut(&token.handle)
            .unwrap()
            .revision = 1;
        assert_eq!(host.finish_save_as(&plan).err(), Some(CoreError::Conflict));
        assert!(host.page(token, 0, 1).is_ok());
        host.state()
            .unwrap()
            .sessions
            .get_mut(&token.handle)
            .unwrap()
            .revision = 0;
        assert!(host.finish_save_as(&plan).unwrap().is_none());
        assert!(host.page(token, 0, 1).is_err());
        assert!(host.finish_save_as(&plan).is_err());
    }
    #[test]
    fn copy_plan_never_pins_decrypted_model_and_cannot_cross_hosts_or_lock() {
        let host = CoreHost::default();
        let codec = codec();
        let token = host
            .unlock(&codec, b"synthetic ciphertext", "synthetic password")
            .unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        assert!(host.save_as_candidate(&plan).is_ok());
        assert!(CoreHost::default().save_as_candidate(&plan).is_err());
        host.lock_all().unwrap();
        assert_eq!(codec.dropped.load(Ordering::SeqCst), 1);
        assert!(host.save_as_candidate(&plan).is_err());
    }
    #[test]
    fn copy_reserves_before_encoder_and_retains_exact_output_quota_until_drop() {
        let bytes = MAX_SNAPSHOT_BYTES + std::mem::size_of::<SaveAsPlan>();
        let pool = Arc::new(ByteBudget::new(bytes));
        let host = CoreHost {
            plan_budget: pool.clone(),
            ..CoreHost::default()
        };
        let token = host
            .unlock(&codec(), b"synthetic ciphertext", "synthetic password")
            .unwrap();
        let blocker = pool.reserve(1).unwrap();
        assert_eq!(
            host.prepare_save_as(token, 0).err(),
            Some(CoreError::ResourceLimit)
        );
        drop(blocker);
        let plan = host.prepare_save_as(token, 0).unwrap();
        let retained = plan.encrypted.capacity() + std::mem::size_of::<SaveAsPlan>();
        assert!(pool.reserve(bytes - retained).is_ok());
        host.lock_all().unwrap();
        assert!(pool.reserve(bytes).is_err());
        drop(plan);
        assert!(pool.reserve(bytes).is_ok());
    }
    #[test]
    fn excessive_capacity_is_rejected_and_quota_is_returned() {
        let bytes = MAX_SNAPSHOT_BYTES + std::mem::size_of::<SaveAsPlan>();
        let pool = Arc::new(ByteBudget::new(bytes));
        let host = CoreHost {
            plan_budget: pool.clone(),
            ..CoreHost::default()
        };
        let mut codec = codec();
        codec.oversized = true;
        let token = host
            .unlock(&codec, b"synthetic ciphertext", "synthetic password")
            .unwrap();
        assert_eq!(
            host.prepare_save_as(token, 0).err(),
            Some(CoreError::ResourceLimit)
        );
        assert!(pool.reserve(bytes).is_ok());
    }
    #[test]
    fn source_refresh_rejects_previously_prepared_copy() {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        host.source_read_publish(host.source_read_begin(source).unwrap(), b"synthetic old")
            .unwrap();
        let token = host
            .unlock_source(
                &codec(),
                source,
                crate::UnlockCredentials {
                    password: Some("synthetic password"),
                    keyfile: None,
                },
            )
            .unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        host.source_read_begin(source).unwrap();
        assert!(host.save_as_candidate(&plan).is_err());
    }
    #[test]
    fn in_flight_lock_source_revoke_shutdown_do_not_wait_or_publish_late_copy() {
        for control in 0..3 {
            let (entered, notified) = mpsc::channel();
            let mut codec = codec();
            codec.entered = Some(entered);
            *codec.resume.0.lock().unwrap() = false;
            let host = Arc::new(CoreHost::default());
            let source = host.source_create().unwrap();
            host.source_read_publish(host.source_read_begin(source).unwrap(), b"synthetic source")
                .unwrap();
            let token = host
                .unlock_source(
                    &codec,
                    source,
                    crate::UnlockCredentials {
                        password: Some("synthetic password"),
                        keyfile: None,
                    },
                )
                .unwrap();
            let working = host.clone();
            let worker = std::thread::spawn(move || working.prepare_save_as(token, 0).err());
            notified.recv_timeout(Duration::from_secs(5)).unwrap();
            let lifecycle = host.clone();
            let (finished, done) = mpsc::channel();
            let controller = std::thread::spawn(move || {
                match control {
                    0 => lifecycle.lock_all().unwrap(),
                    1 => lifecycle.source_revoke(source).unwrap(),
                    _ => lifecycle.shutdown(),
                }
                finished.send(()).unwrap();
            });
            let immediate = done.recv_timeout(Duration::from_secs(5)).is_ok();
            *codec.resume.0.lock().unwrap() = true;
            codec.resume.1.notify_all();
            assert!(immediate);
            controller.join().unwrap();
            assert!(worker.join().unwrap().is_some());
            assert_eq!(codec.dropped.load(Ordering::SeqCst), 1);
        }
    }
    #[test]
    fn dropped_or_unknown_copy_requires_same_target_reconciliation() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        let target = crate::allocate_handle().unwrap();
        drop(host.begin_save_as(&plan, target).unwrap());
        assert_eq!(
            host.save_as_phase(&plan).unwrap(),
            SaveAsPhase::NeedsReconciliation
        );
        assert!(host.begin_save_as(&plan, target).is_err());
        assert!(
            host.begin_save_as_reconciliation(&plan, target + 1)
                .is_err()
        );
        let reconcile = host.begin_save_as_reconciliation(&plan, target).unwrap();
        assert_eq!(reconcile.complete(None).unwrap(), SaveAsPhase::Prepared);
        let create = host.begin_save_as(&plan, target).unwrap();
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: b"synthetic foreign".to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        assert_eq!(
            create.complete(Some(snapshot)).err(),
            Some(CoreError::Conflict)
        );
        assert_eq!(
            host.save_as_phase(&plan).unwrap(),
            SaveAsPhase::NeedsReconciliation
        );
    }
    #[test]
    fn lock_after_namespace_publication_cannot_publish_created_status() {
        let host = CoreHost::default();
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        let create = host
            .begin_save_as(&plan, crate::allocate_handle().unwrap())
            .unwrap();
        create.with_fence(|| ()).unwrap();
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: create.encrypted().to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        host.lock_all().unwrap();
        assert!(create.complete(Some(snapshot)).is_err());
        assert_eq!(
            host.save_as_phase(&plan).unwrap(),
            SaveAsPhase::NeedsReconciliation
        );
        assert!(CoreHost::default().save_as_phase(&plan).is_err());
    }
    #[test]
    fn verification_snapshot_is_prepaid_before_io_and_released_after_consumption() {
        let maximum = 2 * MAX_SNAPSHOT_BYTES + 1024;
        let pool = Arc::new(ByteBudget::new(maximum));
        let host = CoreHost {
            plan_budget: pool.clone(),
            ..CoreHost::default()
        };
        let token = host.unlock(&codec(), b"synthetic", "synthetic").unwrap();
        let plan = host.prepare_save_as(token, 0).unwrap();
        let held = plan.encrypted.capacity() + std::mem::size_of::<SaveAsPlan>();
        let blocker = pool.reserve(maximum - held).unwrap();
        let target = crate::allocate_handle().unwrap();
        assert_eq!(
            host.begin_save_as(&plan, target).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(host.save_as_phase(&plan).unwrap(), SaveAsPhase::Prepared);
        drop(blocker);
        let create = host.begin_save_as(&plan, target).unwrap();
        assert!(pool.reserve(maximum - held).is_err());
        let snapshot = crate::storage::EncryptedSnapshot {
            bytes: create.encrypted().to_vec(),
            version: crate::storage::StorageVersion(1),
        };
        assert_eq!(
            create.complete(Some(snapshot)).unwrap(),
            SaveAsPhase::Created
        );
        assert!(pool.reserve(maximum - held).is_ok());
    }
}

/// Only encrypted-copy progress; never a source save or dirty-model transition.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum SaveAsPhase {
    Prepared,
    Creating,
    Reconciling,
    NeedsReconciliation,
    Created,
}
struct CopyPublicationState {
    target: Option<u64>,
    phase: SaveAsPhase,
}
/// Synchronous borrow of a specific plan and destination. Extra quota pays for
/// the actual verification snapshot before IO; no plaintext or file capability.
pub struct SaveAsPublication<'a> {
    host: &'a CoreHost,
    plan: &'a SaveAsPlan,
    target: u64,
    reconciliation: bool,
    finished: bool,
    _verification: ByteReservation,
}
impl Drop for SaveAsPublication<'_> {
    fn drop(&mut self) {
        if !self.finished {
            let mut state = self
                .plan
                .publication
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            state.phase = SaveAsPhase::NeedsReconciliation;
        }
    }
}
impl CoreHost {
    fn save_as_begin<'a>(
        &'a self,
        plan: &'a SaveAsPlan,
        target: u64,
        reconciliation: bool,
    ) -> Result<SaveAsPublication<'a>, CoreError> {
        if target == 0 {
            return Err(CoreError::InvalidArgument);
        }
        // The scope is intentionally short. No staging/hash/sync under Core.
        let state = self.state()?;
        self.save_as_check_locked(&state, plan)?;
        let mut publication = plan.publication.lock().map_err(|_| CoreError::Internal)?;
        let required = if reconciliation {
            SaveAsPhase::NeedsReconciliation
        } else {
            SaveAsPhase::Prepared
        };
        if publication.phase != required || publication.target.is_some_and(|old| old != target) {
            return Err(CoreError::Conflict);
        }
        let verification = self
            .plan_budget
            .reserve(MAX_SNAPSHOT_BYTES + std::mem::size_of::<crate::storage::EncryptedSnapshot>())
            .map_err(|_| CoreError::ResourceLimit)?;
        publication.target = Some(target);
        publication.phase = if reconciliation {
            SaveAsPhase::Reconciling
        } else {
            SaveAsPhase::Creating
        };
        Ok(SaveAsPublication {
            host: self,
            plan,
            target,
            reconciliation,
            finished: false,
            _verification: verification,
        })
    }
    pub fn begin_save_as<'a>(
        &'a self,
        plan: &'a SaveAsPlan,
        target: u64,
    ) -> Result<SaveAsPublication<'a>, CoreError> {
        self.save_as_begin(plan, target, false)
    }
    pub fn begin_save_as_reconciliation<'a>(
        &'a self,
        plan: &'a SaveAsPlan,
        target: u64,
    ) -> Result<SaveAsPublication<'a>, CoreError> {
        self.save_as_begin(plan, target, true)
    }
    pub fn save_as_phase(&self, plan: &SaveAsPlan) -> Result<SaveAsPhase, CoreError> {
        // Progress remains observable after lock; ciphertext access does not.
        let owner = self.state.lock().map_err(|_| CoreError::Internal)?;
        if owner.journal.stream != plan.host_stream {
            return Err(CoreError::InvalidHandle);
        }
        drop(owner);
        if !plan._reservation.covers(
            &self.plan_budget,
            plan.encrypted.capacity() + std::mem::size_of::<SaveAsPlan>(),
        ) {
            return Err(CoreError::InvalidHandle);
        }
        Ok(plan
            .publication
            .lock()
            .map_err(|_| CoreError::Internal)?
            .phase)
    }
    fn save_as_check_locked(
        &self,
        state: &crate::HostState,
        plan: &SaveAsPlan,
    ) -> Result<(), CoreError> {
        if plan.canceled.load(std::sync::atomic::Ordering::SeqCst) {
            return Err(CoreError::StaleEpoch);
        }
        if state.journal.stream != plan.host_stream {
            return Err(CoreError::InvalidHandle);
        }
        if state.generation != plan.generation {
            return Err(CoreError::StaleEpoch);
        }
        match &plan.origin {
            SaveAsOrigin::Session(token) => {
                if plan.purpose == SaveAsPurpose::ManualBackup {
                    Self::check_manual_backup_clean(state, *token)?;
                }
                let session = state
                    .sessions
                    .get(&token.handle)
                    .ok_or(CoreError::InvalidHandle)?;
                if session.epoch != token.epoch {
                    return Err(CoreError::StaleEpoch);
                }
                if session.document.is_none() {
                    return Err(CoreError::Locked);
                }
                if session.revision != plan.revision
                    || save::source_epoch(state, *token)? != plan.source_epoch
                {
                    return Err(CoreError::Conflict);
                }
            }
            SaveAsOrigin::Recovery(_) => {
                if state.unlocks_in_flight != 0 {
                    return Err(CoreError::Conflict);
                }
                let (id, epoch) = plan.source_epoch.ok_or(CoreError::InvalidHandle)?;
                Self::check_recovery_copy_source(state, id, epoch)?;
            }
            SaveAsOrigin::DetachedRecovery(_) => {
                if state.unlocks_in_flight != 0 {
                    return Err(CoreError::Conflict);
                }
                if plan.source_epoch.is_some() {
                    return Err(CoreError::InvalidHandle);
                }
                Self::check_detached_recovery_host(state)?;
            }
        }
        if !plan._reservation.covers(
            &self.plan_budget,
            plan.encrypted.capacity() + std::mem::size_of::<SaveAsPlan>(),
        ) {
            return Err(CoreError::InvalidHandle);
        }
        Ok(())
    }
}
impl SaveAsPublication<'_> {
    /// Check lifecycle around exactly one short namespace action. The caller's
    /// platform grant fence must be entered inside this closure, in that order.
    pub fn with_fence<T>(&self, action: impl FnOnce() -> T) -> Result<T, CoreError> {
        let state = self.host.state()?;
        self.host.save_as_check_locked(&state, self.plan)?;
        let publication = self
            .plan
            .publication
            .lock()
            .map_err(|_| CoreError::Internal)?;
        let required = if self.reconciliation {
            SaveAsPhase::Reconciling
        } else {
            SaveAsPhase::Creating
        };
        if publication.target != Some(self.target) || publication.phase != required {
            return Err(CoreError::Conflict);
        }
        Ok(action())
    }
    pub fn encrypted(&self) -> &[u8] {
        &self.plan.encrypted
    }
    /// Caller must have finished all IO/accessor authorization checks. Unknown
    /// outcomes leave NeedsReconciliation on Drop, never report a created copy.
    pub fn complete(
        mut self,
        observed: Option<crate::storage::EncryptedSnapshot>,
    ) -> Result<SaveAsPhase, CoreError> {
        if let Some(snapshot) = &observed {
            if snapshot.bytes.capacity() > MAX_SNAPSHOT_BYTES
                || snapshot.version.0 == 0
                || snapshot.bytes != self.plan.encrypted
            {
                return Err(CoreError::Conflict);
            }
        } else if !self.reconciliation {
            return Err(CoreError::NotFound);
        }
        // Byte comparison above is deliberately outside the lifecycle lock.
        let next = if observed.is_some() {
            SaveAsPhase::Created
        } else {
            SaveAsPhase::Prepared
        };
        drop(observed);
        self.with_fence(|| ())?;
        // Recheck under the same Core lock as state publication: a lock between
        // the preceding observation and here cannot publish success.
        let state = self.host.state()?;
        self.host.save_as_check_locked(&state, self.plan)?;
        let mut publication = self
            .plan
            .publication
            .lock()
            .map_err(|_| CoreError::Internal)?;
        let expected = if self.reconciliation {
            SaveAsPhase::Reconciling
        } else {
            SaveAsPhase::Creating
        };
        if publication.phase != expected || publication.target != Some(self.target) {
            return Err(CoreError::Conflict);
        }
        publication.phase = next;
        self.finished = true;
        Ok(next)
    }
}

impl SaveAsPlan {
    /// Opaque recovery-copy origin, frozen generation and candidate revision.
    pub fn recovery_copy_identity(&self) -> Option<RecoveryCopyIdentity> {
        match self.origin {
            SaveAsOrigin::Recovery(_) | SaveAsOrigin::DetachedRecovery(_)
                if self.purpose == SaveAsPurpose::Copy =>
            {
                Some(RecoveryCopyIdentity {
                    source: self.source_epoch,
                    generation: self.generation,
                    revision: self.revision,
                })
            }
            _ => None,
        }
    }

    /// Exact ordinary session-copy identity, excluding both recovery origins
    /// and manual backup. This reveals no candidate bytes or mutable state.
    pub fn session_copy_identity(&self) -> Option<(SessionToken, u64)> {
        match self.origin {
            SaveAsOrigin::Session(token) if self.purpose == SaveAsPurpose::Copy => {
                Some((token, self.revision))
            }
            _ => None,
        }
    }

    /// Opaque identity for exact manual-backup transport admission.
    pub fn manual_backup_identity(&self) -> Option<(SessionToken, u64)> {
        match self.origin {
            SaveAsOrigin::Session(token) if self.purpose == SaveAsPurpose::ManualBackup => {
                Some((token, self.revision))
            }
            _ => None,
        }
    }

    pub fn is_manual_backup(&self) -> bool {
        self.purpose == SaveAsPurpose::ManualBackup
    }

    /// The complete native accessor may reject authorization after the inner
    /// create returned. Preserve uncertainty without requiring a live session.
    /// Caller must own the exact destination and invoke only after accessor exit.
    pub fn require_save_as_reconciliation(&self, target: u64) -> Result<(), CoreError> {
        let mut state = self.publication.lock().map_err(|_| CoreError::Internal)?;
        if target == 0 {
            return Err(CoreError::InvalidArgument);
        }
        if state.target.is_none() && state.phase == SaveAsPhase::Prepared {
            state.target = Some(target);
        }
        if state.target != Some(target) {
            return Err(CoreError::InvalidHandle);
        }
        state.phase = SaveAsPhase::NeedsReconciliation;
        Ok(())
    }
}
