//! Encrypted recovery port and bounded envelope. Never contains unlock material.
use super::*;
use crate::byte_budget::{ByteBudget, ByteReservation};
use std::sync::{Arc, OnceLock};

#[cfg(feature = "local-write")]
pub struct RecoveryResume {
    pub source: u64,
    pub epoch: u64,
    pub generation: u64,
    pub id: RecoveryId,
    pub blob: RecoveryBlob,
    pub observed: EncryptedSnapshot,
}

const HEADER: usize = 152;
pub const MAX_RECOVERY_CIPHERTEXT: usize = MAX_SNAPSHOT_BYTES - HEADER;
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct RecoveryId([u8; 32]);
impl RecoveryId {
    /// Stable random source identifier supplied by Native, never a path or key.
    pub fn new(bytes: [u8; 32]) -> Result<Self, CoreError> {
        if bytes == [0; 32] {
            return Err(CoreError::InvalidArgument);
        }
        Ok(Self(bytes))
    }
    pub fn bytes(self) -> [u8; 32] {
        self.0
    }

    pub fn file_name(self) -> String {
        let hex: String = self.0.iter().map(|byte| format!("{byte:02x}")).collect();
        format!("recovery-{hex}.klr")
    }
}
pub struct RecoveryDraft<'a> {
    pub(super) source: RecoveryId,
    pub(super) base: EncryptedIdentity,
    pub(super) previous: Option<EncryptedIdentity>,
    pub(super) revision: u64,
    pub(super) encrypted: &'a [u8],
}
impl RecoveryDraft<'_> {
    pub fn source(&self) -> RecoveryId {
        self.source
    }
    pub fn base(&self) -> EncryptedIdentity {
        self.base
    }
    pub fn previous(&self) -> Option<EncryptedIdentity> {
        self.previous
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn encrypted(&self) -> &[u8] {
        self.encrypted
    }
}
/// Trusted adapter contract: success means durable encrypted bytes were checked.
/// A failed or revoked attempt may leave a newer encrypted draft for explicit
/// recovery. Never remove it merely because the caller did not receive success.
pub trait RecoveryStore: Send + Sync {
    fn persist(
        &self,
        draft: RecoveryDraft<'_>,
        publication: &RecoveryPublication<'_>,
    ) -> Result<(), StorageError>;
}
pub struct RecoveryPublication<'a> {
    pub(super) host: &'a CoreHost,
    pub(super) ticket: SaveTicket,
}
impl RecoveryPublication<'_> {
    /// Only a synchronous sealed namespace operation; no IO/hash/sync/reentry.
    /// Core lock must precede the platform grant's publication lock.
    pub fn publish<T>(&self, operation: impl FnOnce() -> T) -> Result<T, CoreError> {
        let state = self.host.state()?;
        attempt(&state, self.ticket)?;
        if state
            .saves
            .bindings
            .get(&self.ticket.binding)
            .ok_or(CoreError::StaleEpoch)?
            .phase
            != SavePhase::Encoding
        {
            return Err(CoreError::Conflict);
        }
        let value = operation();
        drop(state);
        Ok(value)
    }
    pub fn check(&self) -> Result<(), CoreError> {
        self.publish(|| ())
    }
}
pub(super) struct RecoveryTarget<'a> {
    pub id: RecoveryId,
    pub store: &'a dyn RecoveryStore,
}
#[derive(Debug, PartialEq, Eq)]
pub enum RecoveryDisposition {
    Unsaved,
    AlreadySaved,
}

fn budget() -> Arc<ByteBudget> {
    static BUDGET: OnceLock<Arc<ByteBudget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(ByteBudget::new(128 * 1024 * 1024)))
        .clone()
}
/// Prepay verification before publishing a new draft, so quota refusal cannot
/// occur only after changing its on-disk content. No IO or allocation at reserve.
pub struct RecoveryRead {
    bytes: ByteReservation,
}
impl RecoveryRead {
    pub fn reserve() -> Result<Self, StorageError> {
        Ok(Self {
            bytes: budget().reserve(MAX_SNAPSHOT_BYTES + std::mem::size_of::<RecoveryBlob>())?,
        })
    }
    pub fn read(
        self,
        provider: &dyn crate::storage::StorageProvider,
        name: &str,
    ) -> Result<(RecoveryBlob, StorageVersion), StorageError> {
        RecoveryBlob::read_reserved(provider, name, self.bytes)
    }
}
/// Owns one bounded, charged encrypted envelope; no decrypted model or key.
pub struct RecoveryBlob {
    bytes: Vec<u8>,
    _bytes: ByteReservation,
}
impl RecoveryBlob {
    pub fn persist_draft(
        provider: &dyn crate::storage::StorageProvider,
        draft: RecoveryDraft<'_>,
    ) -> Result<(), StorageError> {
        let name = draft.source().file_name();
        let expected = match Self::read(provider, &name) {
            Ok((old, version)) => {
                old.check_successor(&draft)?;
                Some(version)
            }
            Err(StorageError::NotFound) if draft.previous().is_none() => None,
            Err(StorageError::NotFound) => return Err(StorageError::RecoveryRequired),
            Err(error) => return Err(error),
        };
        Self::encode(&draft)?.persist_verified(provider, &name, expected)
    }

    pub fn persist_verified(
        &self,
        provider: &dyn crate::storage::StorageProvider,
        name: &str,
        expected: Option<StorageVersion>,
    ) -> Result<(), StorageError> {
        let verification = RecoveryRead::reserve()?;
        let version = provider.commit(name, self.encoded(), expected)?;
        let (observed, actual) = verification
            .read(provider, name)
            .map_err(|_| StorageError::CommitUncertain)?;
        if version != actual || observed.encoded() != self.encoded() {
            return Err(StorageError::CommitUncertain);
        }
        Ok(())
    }

    /// Compare the existing record with the exact draft being submitted.
    pub fn check_successor(&self, draft: &RecoveryDraft<'_>) -> Result<(), StorageError> {
        let candidate = self.candidate();
        let base = self.base();
        if self.source() != draft.source()
            || (base != draft.base() && candidate != draft.base())
            || match draft.previous() {
                Some(previous) => {
                    previous != candidate
                        || (base == draft.base() && draft.revision() <= self.revision())
                }
                None => candidate != draft.base(),
            }
        {
            return Err(StorageError::Conflict);
        }
        Ok(())
    }

    pub fn encode(draft: &RecoveryDraft<'_>) -> Result<Self, StorageError> {
        if draft.encrypted.is_empty()
            || draft.encrypted.len() > MAX_RECOVERY_CIPHERTEXT
            || draft.revision == 0
        {
            return Err(StorageError::ResourceLimit);
        }
        let mut reservation = budget().reserve(MAX_SNAPSHOT_BYTES + std::mem::size_of::<Self>())?;
        let mut bytes = Vec::with_capacity(HEADER + draft.encrypted.len());
        bytes.extend_from_slice(b"KLDRAFT1");
        bytes.extend_from_slice(&draft.source.0);
        bytes.extend_from_slice(&draft.base.0);
        bytes.extend_from_slice(&EncryptedIdentity::of(draft.encrypted).0);
        bytes.extend_from_slice(&draft.revision.to_le_bytes());
        bytes.extend_from_slice(&(draft.encrypted.len() as u64).to_le_bytes());
        bytes.extend_from_slice(&[0; 32]);
        bytes.extend_from_slice(draft.encrypted);
        let mut hash = Sha256::new();
        hash.update(&bytes[..120]);
        hash.update(&bytes[HEADER..]);
        bytes[120..HEADER].copy_from_slice(&hash.finalize());
        if bytes.capacity() > MAX_SNAPSHOT_BYTES {
            return Err(StorageError::ResourceLimit);
        }
        reservation.shrink_to(bytes.capacity() + std::mem::size_of::<Self>())?;
        Ok(Self {
            bytes,
            _bytes: reservation,
        })
    }
    /// Reserve before the provider allocates. Returned ownership retains quota.
    pub fn read(
        provider: &dyn crate::storage::StorageProvider,
        name: &str,
    ) -> Result<(Self, StorageVersion), StorageError> {
        RecoveryRead::reserve()?.read(provider, name)
    }
    fn read_reserved(
        provider: &dyn crate::storage::StorageProvider,
        name: &str,
        mut reservation: ByteReservation,
    ) -> Result<(Self, StorageVersion), StorageError> {
        let snapshot = provider.read_snapshot(name)?;
        let bytes = snapshot.bytes;
        if bytes.len() < HEADER
            || bytes.capacity() > MAX_SNAPSHOT_BYTES
            || &bytes[..8] != b"KLDRAFT1"
        {
            return Err(StorageError::RecoveryRequired);
        }
        let source: [u8; 32] = bytes[8..40]
            .try_into()
            .map_err(|_| StorageError::RecoveryRequired)?;
        let revision = u64::from_le_bytes(
            bytes[104..112]
                .try_into()
                .map_err(|_| StorageError::RecoveryRequired)?,
        );
        let length = u64::from_le_bytes(
            bytes[112..120]
                .try_into()
                .map_err(|_| StorageError::RecoveryRequired)?,
        );
        let mut hash = Sha256::new();
        hash.update(&bytes[..120]);
        hash.update(&bytes[HEADER..]);
        if source == [0; 32]
            || revision == 0
            || length == 0
            || length != (bytes.len() - HEADER) as u64
            || hash.finalize().as_slice() != &bytes[120..HEADER]
            || EncryptedIdentity::of(&bytes[HEADER..]).0.as_slice() != &bytes[72..104]
        {
            return Err(StorageError::RecoveryRequired);
        }
        reservation.shrink_to(bytes.capacity() + std::mem::size_of::<Self>())?;
        Ok((
            Self {
                bytes,
                _bytes: reservation,
            },
            snapshot.version,
        ))
    }
    pub fn encoded(&self) -> &[u8] {
        &self.bytes
    }
    /// Exact encrypted envelope identity for retiring a verified saved record.
    /// This is neither a credential nor authentication of untrusted metadata.
    pub fn fingerprint(&self) -> [u8; 32] {
        Sha256::digest(&self.bytes).into()
    }
    pub fn encrypted(&self) -> &[u8] {
        &self.bytes[HEADER..]
    }
    pub fn source(&self) -> RecoveryId {
        RecoveryId(
            self.bytes[8..40]
                .try_into()
                .expect("validated fixed header"),
        )
    }
    pub fn base(&self) -> EncryptedIdentity {
        EncryptedIdentity(
            self.bytes[40..72]
                .try_into()
                .expect("validated fixed header"),
        )
    }
    pub fn candidate(&self) -> EncryptedIdentity {
        EncryptedIdentity(
            self.bytes[72..104]
                .try_into()
                .expect("validated fixed header"),
        )
    }
    pub fn revision(&self) -> u64 {
        u64::from_le_bytes(
            self.bytes[104..112]
                .try_into()
                .expect("validated fixed header"),
        )
    }
    pub fn disposition(
        &self,
        source: RecoveryId,
        observed: &[u8],
    ) -> Result<RecoveryDisposition, StorageError> {
        if self.source() != source || observed.len() > MAX_SNAPSHOT_BYTES {
            return Err(StorageError::Conflict);
        }
        let actual = EncryptedIdentity::of(observed);
        if actual == self.candidate() {
            Ok(RecoveryDisposition::AlreadySaved)
        } else if actual == self.base() {
            Ok(RecoveryDisposition::Unsaved)
        } else {
            Err(StorageError::Conflict)
        }
    }

    pub fn saved_fingerprint(
        &self,
        source: RecoveryId,
        observed: &[u8],
    ) -> Result<[u8; 32], StorageError> {
        match self.disposition(source, observed)? {
            RecoveryDisposition::AlreadySaved => Ok(self.fingerprint()),
            RecoveryDisposition::Unsaved => Err(StorageError::Conflict),
        }
    }
}

impl CoreHost {
    /// Save exactly the validated accepted draft. Re-encoding would change its
    /// ciphertext identity and leave an apparently unsaved recovery file behind.
    #[cfg(feature = "local-write")]
    pub fn save_prepare_recovery(
        &self,
        token: SessionToken,
        id: u64,
        blob: &RecoveryBlob,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_recovery_revision(token, id, blob, None)
    }
    /// Bind admission to the caller's accepted revision in the same Core lock
    /// that reserves Encoding. A newer recovery candidate is preserved on refusal.
    #[cfg(feature = "local-write")]
    pub fn save_prepare_recovery_revision(
        &self,
        token: SessionToken,
        id: u64,
        blob: &RecoveryBlob,
        expected_revision: u64,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_recovery_revision(token, id, blob, Some(expected_revision))
    }
    #[cfg(feature = "local-write")]
    fn prepare_recovery_revision(
        &self,
        token: SessionToken,
        id: u64,
        blob: &RecoveryBlob,
        expected_revision: Option<u64>,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_using_revision(token, id, false, None, expected_revision, |_| {
            let state = self.state()?;
            let current = binding(&state, id, token)?;
            if current.recovery != Some((blob.source(), blob.candidate()))
                || current.revision != blob.revision()
                || current.base != blob.base()
            {
                return Err(CoreError::Conflict);
            }
            drop(state);
            Ok(super::workflow::EncodedCandidate::plain(
                blob.encrypted().to_vec(),
            ))
        })
    }
    /// Authenticate a draft, settle the selected file through the supplied
    /// capability, then publish a provisional receipt. The Rust session owns
    /// cleanup until publication succeeds.
    #[cfg(feature = "local-write")]
    pub fn resume_recovery_source<P, T, E: From<CoreError>>(
        &self,
        codec: &dyn crate::VaultCodec,
        request: RecoveryResume,
        credentials: UnlockCredentials<'_>,
        capability: P,
        settle: impl FnOnce(
            &P,
            crate::editing_authorization::EditingAuthorizationWitness,
            StorageVersion,
        ) -> Result<(), E>,
        publish: impl FnOnce(
            P,
            SessionToken,
            u64,
            crate::editing_authorization::EditingAuthorizationWitness,
        ) -> Result<T, E>,
    ) -> Result<T, E> {
        let RecoveryResume {
            source,
            epoch,
            generation,
            id,
            blob,
            observed,
        } = request;
        let (token, binding) = self.unlock_recovery_source_at(
            codec,
            source,
            id,
            &blob,
            &observed,
            credentials,
            Some((epoch, generation)),
        )?;
        let version = observed.version;
        drop(observed);
        drop(blob);
        let result = (|| {
            let state = self.save_status(binding)?;
            let witness = self.prepare_editing_authorization(
                token,
                source,
                epoch,
                generation,
                state.revision,
                Some((binding, state.authority)),
            )?;
            settle(&capability, witness, version)?;
            self.check_editing_authorization_live(witness)?;
            publish(capability, token, binding, witness)
        })();
        if result.is_err() {
            let _ = self.discard_recovery_source(token, binding);
        }
        result
    }

    #[cfg(feature = "local-write")]
    pub fn discard_recovery_source(
        &self,
        token: SessionToken,
        binding: u64,
    ) -> Result<(), CoreError> {
        {
            let mut state = self.state()?;
            if let Some(current) = state.saves.bindings.get(&binding) {
                if current.token != token {
                    return Err(CoreError::StaleEpoch);
                }
                // A lifecycle event may have closed the session already. The
                // exact dormant binding must still release its quota.
                if current.attempt.is_none() {
                    state.saves.bindings.remove(&binding);
                    state.changed()?;
                }
            }
        }
        self.close_token(token)
    }

    /// Explicitly reopen an unsaved encrypted draft using fresh credentials and
    /// freshly observed original bytes. Source epoch and global generation fence
    /// the entire decrypt, not just a later attachment. Already-saved or external
    /// versions must use normal open/conflict choices rather than replay a draft.
    #[cfg(feature = "local-write")]
    pub fn unlock_recovery_source(
        &self,
        codec: &dyn crate::VaultCodec,
        source: u64,
        id: RecoveryId,
        blob: &RecoveryBlob,
        observed: &EncryptedSnapshot,
        credentials: UnlockCredentials<'_>,
    ) -> Result<(SessionToken, u64), CoreError> {
        self.unlock_recovery_source_at(codec, source, id, blob, observed, credentials, None)
    }

    #[cfg(feature = "local-write")]
    #[allow(clippy::too_many_arguments)]
    fn unlock_recovery_source_at(
        &self,
        codec: &dyn crate::VaultCodec,
        source: u64,
        id: RecoveryId,
        blob: &RecoveryBlob,
        observed: &EncryptedSnapshot,
        credentials: UnlockCredentials<'_>,
        expected: Option<(u64, u64)>,
    ) -> Result<(SessionToken, u64), CoreError> {
        let permit = self.begin_unlock()?;
        if blob.disposition(id, &observed.bytes) != Ok(RecoveryDisposition::Unsaved)
            || observed.version.0 == 0
        {
            return Err(CoreError::Conflict);
        }
        let (epoch, provider) = {
            let state = self.state()?;
            let current = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
            if expected.is_some_and(|expected| expected != (current.epoch, state.generation))
                || state.generation != permit.generation
            {
                return Err(CoreError::StaleEpoch);
            }
            if !current.has_snapshot
                || current.pending.is_some()
                || state.recovery_retirements.contains_key(&source)
            {
                return Err(CoreError::Conflict);
            }
            (current.epoch, current.provider.clone())
        };
        let cached = provider
            .borrow_snapshot(&source.to_string())
            .map_err(|_| CoreError::Conflict)?;
        if EncryptedIdentity::of(cached.bytes()) != blob.base() {
            return Err(CoreError::Conflict);
        }
        let model = codec.unlock_with_credentials(blob.encrypted(), credentials)?;
        if !model.supports_recovery_save() {
            return Err(CoreError::UnsupportedFormat);
        }
        let mut state = self.state()?;
        let current = state.sources.get(&source).ok_or(CoreError::StaleEpoch)?;
        if state.generation != permit.generation
            || current.epoch != epoch
            || state.recovery_retirements.contains_key(&source)
            || !current.has_snapshot
            || current.pending.is_some()
        {
            return Err(CoreError::StaleEpoch);
        }
        if state.saves.bindings.len() >= 64 || state.sessions.len() >= 64 {
            return Err(CoreError::ResourceLimit);
        }
        if state
            .saves
            .bindings
            .values()
            .any(|b| b.source_epoch.is_some_and(|(id, _)| id == source))
            || state.sessions.values().any(|s| {
                s.source == Some(source) && s.document.is_some() && s.revision != s.saved_revision
            })
        {
            return Err(CoreError::Conflict);
        }
        let handle = allocate_handle()?;
        let binding = allocate_handle()?;
        let authority = allocate_handle()?;
        let token = SessionToken { handle, epoch: 1 };
        state.sessions.insert(
            handle,
            crate::Session {
                mutation_receipts: Default::default(),
                navigation_write: None,
                save_conflict: None,
                configuration_auth: None,
                epoch: 1,
                document: Some(Arc::new(std::sync::Mutex::new(model))),
                revision: blob.revision(),
                encrypted_identity: blob.base(),
                saved_revision: 0,
                source: Some(source),
            },
        );
        state.saves.bindings.insert(
            binding,
            Binding {
                token,
                authority,
                live: true,
                source_epoch: Some((source, epoch)),
                base: blob.base(),
                version: observed.version,
                revision: blob.revision(),
                saved_revision: 0,
                phase: SavePhase::Dirty,
                recovery: Some((id, blob.candidate())),
                attempt: None,
                #[cfg(feature = "local-write")]
                history: Default::default(),
            },
        );
        state.changed()?;
        Ok((token, binding))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn recovery_read_reserves_before_io_and_returns_quota_without_allocation() {
        let first = RecoveryRead::reserve().unwrap();
        let second = RecoveryRead::reserve().unwrap();
        let third = RecoveryRead::reserve().unwrap();
        assert_eq!(
            RecoveryRead::reserve().err(),
            Some(StorageError::ResourceLimit)
        );
        drop(second);
        let reused = RecoveryRead::reserve().unwrap();
        drop(first);
        drop(third);
        drop(reused);
        assert!(budget().reserve(128 * 1024 * 1024).is_ok());
    }
}
