//! Session-bound structural inverse ledger. No decrypted vault snapshots.
use super::*;
use crate::byte_budget::{ByteBudget, ByteReservation};
use std::{
    collections::VecDeque,
    sync::{Arc, OnceLock},
};
use vault_domain::structural_undo::{
    MAX_STRUCTURAL_RECEIPT_AFFECTED, MAX_STRUCTURAL_RECEIPT_ATOMS, MAX_STRUCTURAL_RECEIPT_BYTES,
    MAX_STRUCTURAL_RECEIPT_STEPS, StructuralActionKind, StructuralReceipt,
};

const RECORD_LIMIT: usize = 32;
const IMAGE_HISTORY_BYTES: usize = 64 * 1024 * 1024;
fn budget() -> Arc<ByteBudget> {
    static BUDGET: OnceLock<Arc<ByteBudget>> = OnceLock::new();
    BUDGET
        .get_or_init(|| Arc::new(ByteBudget::new(IMAGE_HISTORY_BYTES)))
        .clone()
}
#[derive(Clone, Copy, Default, Debug, PartialEq, Eq)]
struct CompositeCounts {
    steps: usize,
    atoms: usize,
    affected: u32,
}
impl CompositeCounts {
    fn of(receipt: &StructuralReceipt) -> Result<Self, CoreError> {
        let atoms = receipt.inverse.iter().try_fold(0usize, |sum, step| {
            sum.checked_add(step.atoms.len())
                .ok_or(CoreError::ResourceLimit)
        })?;
        Self::default().checked_add(Self {
            steps: receipt.inverse.len(),
            atoms,
            affected: receipt.affected,
        })
    }
    fn checked_add(self, next: Self) -> Result<Self, CoreError> {
        let counts = Self {
            steps: self
                .steps
                .checked_add(next.steps)
                .ok_or(CoreError::ResourceLimit)?,
            atoms: self
                .atoms
                .checked_add(next.atoms)
                .ok_or(CoreError::ResourceLimit)?,
            affected: self
                .affected
                .checked_add(next.affected)
                .ok_or(CoreError::ResourceLimit)?,
        };
        if counts.steps > MAX_STRUCTURAL_RECEIPT_STEPS
            || counts.atoms > MAX_STRUCTURAL_RECEIPT_ATOMS
            || counts.affected > MAX_STRUCTURAL_RECEIPT_AFFECTED
        {
            return Err(CoreError::ResourceLimit);
        }
        Ok(counts)
    }
}
pub(super) struct OwnedReceipt {
    pub receipt: StructuralReceipt,
    bytes: usize,
    counts: CompositeCounts,
    // Destroy the receipt before returning its capacity reservation.
    _reservation: ByteReservation,
}
impl OwnedReceipt {
    pub fn reserve() -> Result<ByteReservation, CoreError> {
        budget()
            .reserve(MAX_STRUCTURAL_RECEIPT_BYTES + std::mem::size_of::<Self>())
            .map_err(|_| CoreError::ResourceLimit)
    }
    pub fn from_reserved(
        receipt: StructuralReceipt,
        mut reservation: ByteReservation,
    ) -> Result<Arc<Self>, CoreError> {
        let bytes = receipt.retained_bytes()?;
        let counts = CompositeCounts::of(&receipt)?;
        let charged = bytes
            .checked_add(std::mem::size_of::<Self>())
            .ok_or(CoreError::ResourceLimit)?;
        reservation
            .shrink_to(charged)
            .map_err(|_| CoreError::Internal)?;
        Ok(Arc::new(Self {
            receipt,
            bytes,
            counts,
            _reservation: reservation,
        }))
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StructuralDirection {
    Undo,
    Redo,
}
#[derive(Debug, Clone, Copy)]
pub struct StructuralHistoryState {
    pub revision: u64,
    pub saved_revision: u64,
    pub cursor: u64,
    pub can_undo: bool,
    pub can_redo: bool,
    pub pending: bool,
    pub undo_kind: Option<StructuralActionKind>,
    pub redo_kind: Option<StructuralActionKind>,
    pub undo_count: u32,
    pub redo_count: u32,
    pub phase: SavePhase,
}
#[derive(Clone, Copy)]
pub(super) struct HistoryAdmission {
    direction: StructuralDirection,
    cursor: u64,
    record: u64,
}
struct Record {
    id: u64,
    kind: StructuralActionKind,
    affected: u32,
    // Forward acceptance order. Apply their inverse recipes in reverse order.
    receipts: Vec<Arc<OwnedReceipt>>,
}
impl Record {
    fn composed(&self) -> Result<Arc<OwnedReceipt>, CoreError> {
        let reservation = OwnedReceipt::reserve()?;
        let inverse = self
            .receipts
            .iter()
            .rev()
            .flat_map(|r| r.receipt.inverse.iter().cloned())
            .collect();
        OwnedReceipt::from_reserved(
            StructuralReceipt {
                kind: self.kind,
                affected: self.affected,
                inverse,
            },
            reservation,
        )
    }
}
pub(super) enum HistoryCandidate {
    Preserve,
    Barrier,
    Forward {
        id: u64,
        receipt: Arc<OwnedReceipt>,
    },
    Inverse {
        id: u64,
        admission: HistoryAdmission,
        receipt: Arc<OwnedReceipt>,
    },
}
impl HistoryCandidate {
    pub fn recordable(mutation: &vault_domain::VaultMutation<'_>) -> bool {
        use vault_domain::VaultMutation as M;
        match mutation {
            M::MoveEntry { .. }
            | M::AddTags { .. }
            | M::RemoveTags { .. }
            | M::CopyEntry { .. }
            | M::TrashEntry { .. }
            | M::RestoreEntry { .. }
            | M::CreateGroup { .. }
            | M::RenameGroup { .. }
            | M::MoveGroup { .. }
            | M::TrashGroup { .. }
            | M::RestoreGroup { .. } => true,
            M::Batch { operations } => {
                !operations.is_empty() && operations.iter().all(Self::recordable)
            }
            _ => false,
        }
    }
    pub fn forward(
        receipt: Option<StructuralReceipt>,
        reservation: Option<ByteReservation>,
    ) -> Result<Self, CoreError> {
        match receipt {
            Some(receipt) => Ok(Self::Forward {
                id: allocate_handle()?,
                receipt: OwnedReceipt::from_reserved(
                    receipt,
                    reservation.ok_or(CoreError::Internal)?,
                )?,
            }),
            None => Ok(Self::Barrier),
        }
    }
}
enum PendingMode {
    Forward,
    Inverse(HistoryAdmission),
}
struct Pending {
    id: u64,
    candidate: EncryptedIdentity,
    revision: u64,
    mode: PendingMode,
    receipts: Vec<Arc<OwnedReceipt>>,
    bytes: usize,
    counts: CompositeCounts,
}
#[derive(Default)]
pub(super) struct HistoryLedger {
    undo: VecDeque<Arc<Record>>,
    redo: VecDeque<Arc<Record>>,
    pending: Option<Pending>,
    cursor: u64,
}
impl HistoryLedger {
    pub fn clear(&mut self) {
        self.undo.clear();
        self.redo.clear();
        self.pending = None;
        self.cursor = self.cursor.saturating_add(1);
    }
    pub fn inverse_pending(&self) -> bool {
        self.pending
            .as_ref()
            .is_some_and(|p| matches!(p.mode, PendingMode::Inverse(_)))
    }
    pub fn state(&self, status: SaveStatus) -> StructuralHistoryState {
        let clean = self.cursor != u64::MAX
            && status.phase == SavePhase::Clean
            && status.revision == status.saved_revision
            && self.pending.is_none();
        StructuralHistoryState {
            revision: status.revision,
            saved_revision: status.saved_revision,
            cursor: self.cursor,
            can_undo: clean && !self.undo.is_empty(),
            can_redo: clean && !self.redo.is_empty(),
            pending: self.pending.is_some(),
            undo_kind: self.undo.back().map(|r| r.kind),
            redo_kind: self.redo.back().map(|r| r.kind),
            undo_count: self.undo.back().map_or(0, |r| r.affected),
            redo_count: self.redo.back().map_or(0, |r| r.affected),
            phase: status.phase,
        }
    }
    fn selected(
        &self,
        direction: StructuralDirection,
        cursor: u64,
    ) -> Result<Arc<Record>, CoreError> {
        if self.cursor == u64::MAX {
            return Err(CoreError::ResourceLimit);
        }
        if cursor != self.cursor || self.pending.is_some() {
            return Err(CoreError::Conflict);
        }
        match direction {
            StructuralDirection::Undo => self.undo.back(),
            StructuralDirection::Redo => self.redo.back(),
        }
        .cloned()
        .ok_or(CoreError::NotFound)
    }
    pub fn admit(&self, admission: HistoryAdmission) -> Result<(), CoreError> {
        if self.selected(admission.direction, admission.cursor)?.id != admission.record {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }
    pub fn can_accept(&self, candidate: &HistoryCandidate) -> Result<(), CoreError> {
        if self.cursor == u64::MAX
            && !matches!(
                candidate,
                HistoryCandidate::Preserve | HistoryCandidate::Barrier
            )
        {
            return Err(CoreError::ResourceLimit);
        }
        match candidate {
            HistoryCandidate::Forward { receipt, .. } => {
                if self.inverse_pending() {
                    return Err(CoreError::Conflict);
                }
                self.pending
                    .as_ref()
                    .map_or(CompositeCounts::default(), |p| p.counts)
                    .checked_add(receipt.counts)?;
                if self
                    .pending
                    .as_ref()
                    .map_or(0, |p| p.bytes)
                    .checked_add(receipt.bytes)
                    .is_none_or(|bytes| bytes > MAX_STRUCTURAL_RECEIPT_BYTES)
                {
                    return Err(CoreError::ResourceLimit);
                }
            }
            HistoryCandidate::Inverse { admission, .. } => self.admit(*admission)?,
            HistoryCandidate::Barrier if self.inverse_pending() => return Err(CoreError::Conflict),
            _ => (),
        }
        Ok(())
    }
    pub fn accept(
        &mut self,
        candidate: HistoryCandidate,
        identity: EncryptedIdentity,
        revision: u64,
    ) {
        match candidate {
            HistoryCandidate::Preserve => (),
            HistoryCandidate::Barrier => self.clear(),
            HistoryCandidate::Forward { id, receipt } => {
                let pending = self.pending.get_or_insert_with(|| Pending {
                    id,
                    candidate: identity,
                    revision,
                    mode: PendingMode::Forward,
                    receipts: Vec::new(),
                    bytes: 0,
                    counts: CompositeCounts::default(),
                });
                pending.candidate = identity;
                pending.revision = revision;
                pending.bytes += receipt.bytes;
                pending.counts = pending
                    .counts
                    .checked_add(receipt.counts)
                    .expect("receipt counts checked before durable acceptance");
                pending.receipts.push(receipt);
                self.cursor = self.cursor.saturating_add(1);
            }
            HistoryCandidate::Inverse {
                id,
                admission,
                receipt,
            } => {
                self.pending = Some(Pending {
                    id,
                    candidate: identity,
                    revision,
                    mode: PendingMode::Inverse(admission),
                    bytes: receipt.bytes,
                    counts: receipt.counts,
                    receipts: vec![receipt],
                });
                self.cursor = self.cursor.saturating_add(1);
            }
        }
    }
    pub fn commit(&mut self, identity: EncryptedIdentity, revision: u64) -> Result<(), CoreError> {
        let Some(pending) = &self.pending else {
            return Ok(());
        };
        if pending.candidate != identity || pending.revision != revision {
            return Err(CoreError::Conflict);
        }
        if let PendingMode::Inverse(admission) = pending.mode {
            let stack = match admission.direction {
                StructuralDirection::Undo => &self.undo,
                StructuralDirection::Redo => &self.redo,
            };
            if stack.back().is_none_or(|r| r.id != admission.record) {
                return Err(CoreError::Conflict);
            }
        }
        let pending = self.pending.take().ok_or(CoreError::Internal)?;
        let affected = pending.counts.affected;
        let kind = if pending.receipts.len() == 1 {
            pending.receipts[0].receipt.kind
        } else {
            StructuralActionKind::Batch
        };
        let record = Arc::new(Record {
            id: pending.id,
            kind,
            affected,
            receipts: pending.receipts,
        });
        match pending.mode {
            PendingMode::Forward => {
                self.redo.clear();
                self.undo.push_back(record);
            }
            PendingMode::Inverse(admission) => match admission.direction {
                StructuralDirection::Undo => {
                    self.undo.pop_back();
                    self.redo.push_back(record);
                }
                StructuralDirection::Redo => {
                    self.redo.pop_back();
                    self.undo.push_back(record);
                }
            },
        }
        while self.undo.len() + self.redo.len() > RECORD_LIMIT {
            if !self.undo.is_empty() {
                self.undo.pop_front();
            } else {
                self.redo.pop_front();
            }
        }
        self.cursor = self.cursor.saturating_add(1);
        Ok(())
    }
}
impl CoreHost {
    pub fn structural_history_state(
        &self,
        token: SessionToken,
        id: u64,
    ) -> Result<StructuralHistoryState, CoreError> {
        let state = self.state()?;
        let b = binding(&state, id, token)?;
        Ok(b.history.state(state.saves.status(id)?))
    }
    pub fn structural_history_requires_snapshot(
        &self,
        token: SessionToken,
        id: u64,
        expected_revision: u64,
        direction: StructuralDirection,
        cursor: u64,
    ) -> Result<bool, CoreError> {
        let record = {
            let state = self.state()?;
            let b = binding(&state, id, token)?;
            if b.phase != SavePhase::Clean
                || b.revision != expected_revision
                || b.revision != b.saved_revision
            {
                return Err(CoreError::Conflict);
            }
            b.history.selected(direction, cursor)?
        };
        let recipe = record.composed()?;
        self.query_document(token, |model, _| {
            model.structural_inverse_requires_snapshot(&recipe.receipt)
        })
    }
    #[allow(clippy::too_many_arguments)]
    pub fn structural_inverse_recoverable(
        &self,
        token: SessionToken,
        id: u64,
        expected_revision: u64,
        direction: StructuralDirection,
        cursor: u64,
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        let record = {
            let state = self.state()?;
            let b = binding(&state, id, token)?;
            if b.phase != SavePhase::Clean
                || b.revision != expected_revision
                || b.revision != b.saved_revision
            {
                return Err(CoreError::Conflict);
            }
            b.history.selected(direction, cursor)?
        };
        let admission = HistoryAdmission {
            direction,
            cursor,
            record: record.id,
        };
        let recipe = record.composed()?;
        self.prepare_using_revision_history(
            token,
            id,
            true,
            Some(RecoveryTarget { id: source, store }),
            Some(expected_revision),
            Some(admission),
            |model| {
                let reservation = OwnedReceipt::reserve()?;
                let staged = model.stage_structural_inverse(&recipe.receipt)?;
                let next = staged.receipt.ok_or(CoreError::UnsupportedFormat)?;
                if next.kind != record.kind || next.affected != record.affected {
                    return Err(CoreError::Internal);
                }
                let receipt = OwnedReceipt::from_reserved(next, reservation)?;
                Ok(super::workflow::EncodedCandidate {
                    encrypted: staged.edit.encrypted,
                    replacement: Some(staged.edit.document),
                    history: HistoryCandidate::Inverse {
                        id: allocate_handle()?,
                        admission,
                        receipt,
                    },
                })
            },
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{StagedEdit, StagedStructuralEdit, VaultCodec, VaultDocument};
    use std::sync::Mutex;
    use vault_domain::{EntrySummary, VaultMutation, structural_undo::*};
    fn receipt(value: i32) -> StructuralReceipt {
        StructuralReceipt {
            kind: StructuralActionKind::GroupRename,
            affected: 1,
            inverse: vec![StructuralInverse {
                parents: vec![],
                atoms: vec![StructuralInverseAtom::GroupMetadata {
                    id: "synthetic".into(),
                    expected: [0; 32],
                    name: value.to_string(),
                    tags: vec![],
                }],
            }],
        }
    }
    struct Codec;
    struct Model(i32);
    impl VaultCodec for Codec {
        fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            let value = std::str::from_utf8(input)
                .map_err(|_| CoreError::InvalidDatabase)?
                .parse()
                .map_err(|_| CoreError::InvalidDatabase)?;
            Ok(Box::new(Model(value)))
        }
    }
    impl Model {
        fn staged(&self, value: i32, tracked: bool) -> StagedStructuralEdit {
            StagedStructuralEdit {
                edit: StagedEdit {
                    document: Box::new(Model(value)),
                    encrypted: value.to_string().into_bytes(),
                },
                receipt: tracked.then(|| receipt(self.0)),
            }
        }
    }
    impl VaultDocument for Model {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn edit_title(&mut self, _: &str, _: &str) -> Result<(), CoreError> {
            self.0 += 1;
            Ok(())
        }
        fn encode(&self, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
            Ok(self.0.to_string().into_bytes())
        }
        fn supports_recovery_save(&self) -> bool {
            true
        }
        fn stage_mutation_recorded(
            &self,
            mutation: VaultMutation<'_>,
        ) -> Result<StagedStructuralEdit, CoreError> {
            Ok(self.staged(
                self.0 + 1,
                matches!(mutation, VaultMutation::MoveEntry { .. }),
            ))
        }
        fn stage_structural_inverse(
            &self,
            command: &StructuralReceipt,
        ) -> Result<StagedStructuralEdit, CoreError> {
            let mut value = self.0;
            for step in &command.inverse {
                for atom in &step.atoms {
                    if let StructuralInverseAtom::GroupMetadata { name, .. } = atom {
                        value = name.parse().map_err(|_| CoreError::InvalidArgument)?;
                    }
                }
            }
            let mut staged = self.staged(value, true);
            if let Some(next) = &mut staged.receipt {
                next.kind = command.kind;
                next.affected = command.affected;
            }
            Ok(staged)
        }
    }
    #[derive(Default)]
    struct Store {
        blob: Mutex<Option<RecoveryBlob>>,
        fail: std::sync::atomic::AtomicBool,
    }
    impl RecoveryStore for Store {
        fn persist(
            &self,
            draft: RecoveryDraft<'_>,
            publication: &RecoveryPublication<'_>,
        ) -> Result<(), StorageError> {
            if self.fail.load(std::sync::atomic::Ordering::SeqCst) {
                return Err(StorageError::Unavailable);
            }
            let blob = RecoveryBlob::encode(&draft)?;
            publication
                .publish(|| *self.blob.lock().unwrap() = Some(blob))
                .map_err(|_| StorageError::Unavailable)
        }
    }
    struct Fixture {
        host: CoreHost,
        token: SessionToken,
        binding: u64,
        source: RecoveryId,
        store: Store,
        version: u64,
    }
    impl Fixture {
        fn new() -> Self {
            let host = CoreHost {
                plan_budget: Arc::new(ByteBudget::new(plan_budget::IMAGE_PLAN_BYTES)),
                ..CoreHost::default()
            };
            let token = host.unlock(&Codec, b"0", "synthetic-only").unwrap();
            let binding = host
                .save_attach_formal(
                    token,
                    &EncryptedSnapshot {
                        bytes: b"0".to_vec(),
                        version: StorageVersion(1),
                    },
                )
                .unwrap();
            Self {
                host,
                token,
                binding,
                source: RecoveryId::new([18; 32]).unwrap(),
                store: Store::default(),
                version: 1,
            }
        }
        fn query(&self) -> StructuralHistoryState {
            self.host
                .structural_history_state(self.token, self.binding)
                .unwrap()
        }
        fn stage(&self, tracked: bool) {
            let revision = self.query().revision;
            let mutation = if tracked {
                VaultMutation::MoveEntry {
                    id: "synthetic",
                    group: "destination",
                }
            } else {
                VaultMutation::EmptyRecycleBin
            };
            let plan = self
                .host
                .mutate_recoverable_revision(
                    self.token,
                    self.binding,
                    mutation,
                    self.source,
                    &self.store,
                    revision,
                )
                .unwrap();
            self.host.save_cancel_prepared(plan.ticket).unwrap();
        }
        fn prepare(&self) -> SavePlan {
            let blob = self.store.blob.lock().unwrap();
            self.host
                .save_prepare_recovery_revision(
                    self.token,
                    self.binding,
                    blob.as_ref().unwrap(),
                    self.query().revision,
                )
                .unwrap()
        }
        fn save(&mut self) {
            let plan = self.prepare();
            self.host.save_begin(plan.ticket).unwrap();
            self.version += 1;
            self.host
                .save_complete(
                    plan.ticket,
                    CommitOutcome::Committed(EncryptedSnapshot {
                        bytes: plan.encrypted().to_vec(),
                        version: StorageVersion(self.version),
                    }),
                )
                .unwrap();
        }
        fn execute(&self, direction: StructuralDirection) {
            let state = self.query();
            let plan = self
                .host
                .structural_inverse_recoverable(
                    self.token,
                    self.binding,
                    state.revision,
                    direction,
                    state.cursor,
                    self.source,
                    &self.store,
                )
                .unwrap();
            self.host.save_cancel_prepared(plan.ticket).unwrap();
        }
    }
    #[test]
    fn only_committed_candidates_enter_history_and_undo_redo_are_new_transactions() {
        let mut f = Fixture::new();
        f.stage(true);
        assert!(f.query().pending && !f.query().can_undo);
        f.save();
        assert!(f.query().can_undo && !f.query().can_redo && !f.query().pending);
        let first_revision = f.query().revision;
        f.execute(StructuralDirection::Undo);
        assert!(f.query().pending && !f.query().can_undo && !f.query().can_redo);
        f.save();
        assert!(f.query().can_redo && !f.query().can_undo);
        assert_eq!(f.query().revision, first_revision + 1);
        f.execute(StructuralDirection::Redo);
        f.save();
        assert!(f.query().can_undo && !f.query().can_redo);
        assert_eq!(f.query().revision, first_revision + 2);
        f.execute(StructuralDirection::Undo);
        f.save();
        assert!(f.query().can_redo);
    }
    #[test]
    fn failed_mutation_preserves_redo_cursor_and_pending_inverse_rejects_new_commands() {
        let mut f = Fixture::new();
        f.stage(true);
        f.save();
        f.execute(StructuralDirection::Undo);
        f.save();
        let state = f.query();
        f.store
            .fail
            .store(true, std::sync::atomic::Ordering::SeqCst);
        assert!(
            f.host
                .mutate_recoverable_revision(
                    f.token,
                    f.binding,
                    VaultMutation::MoveEntry {
                        id: "synthetic",
                        group: "next"
                    },
                    f.source,
                    &f.store,
                    state.revision
                )
                .is_err()
        );
        assert_eq!(f.query().cursor, state.cursor);
        assert!(f.query().can_redo);
        f.store
            .fail
            .store(false, std::sync::atomic::Ordering::SeqCst);
        f.execute(StructuralDirection::Redo);
        let pending = f.query();
        assert!(
            f.host
                .mutate_recoverable_revision(
                    f.token,
                    f.binding,
                    VaultMutation::EmptyRecycleBin,
                    f.source,
                    &f.store,
                    pending.revision
                )
                .is_err()
        );
        assert_eq!(f.query().cursor, pending.cursor);
        assert!(f.query().pending);
        f.save();
        assert!(f.query().can_undo);
    }
    #[test]
    fn uncertain_candidate_reconciliation_advances_pending_history_exactly_once() {
        let mut f = Fixture::new();
        f.stage(true);
        f.save();
        f.execute(StructuralDirection::Undo);
        let plan = f.prepare();
        f.host.save_begin(plan.ticket).unwrap();
        f.host
            .save_complete(
                plan.ticket,
                CommitOutcome::Failed(StorageError::CommitUncertain),
            )
            .unwrap();
        let state = f.query();
        assert!(state.pending && !state.can_redo);
        let attempt = f.host.save_status(f.binding).unwrap().attempt.unwrap();
        let actual = EncryptedSnapshot {
            bytes: plan.encrypted().to_vec(),
            version: StorageVersion(20),
        };
        assert_eq!(
            f.host.save_reconcile(f.binding, attempt, &actual).unwrap(),
            SaveResolution::CandidatePresent
        );
        let committed = f.query();
        assert!(committed.can_redo && !committed.pending);
        assert!(f.host.save_reconcile(f.binding, attempt, &actual).is_err());
        assert_eq!(f.query().cursor, committed.cursor);
    }
    #[test]
    fn unsupported_acceptance_and_authority_lifecycle_clear_history_without_touching_failed_attempts()
     {
        for action in ["barrier", "lock", "close", "revoke", "shutdown"] {
            let mut f = Fixture::new();
            f.stage(true);
            f.save();
            assert!(f.query().can_undo);
            match action {
                "barrier" => {
                    f.stage(false);
                    assert!(!f.query().can_undo && !f.query().can_redo);
                }
                "lock" => {
                    f.host.lock(f.token.handle).unwrap();
                    assert!(f.host.structural_history_state(f.token, f.binding).is_err());
                }
                "close" => {
                    f.host.close(f.token.handle).unwrap();
                    assert!(f.host.structural_history_state(f.token, f.binding).is_err());
                }
                "revoke" => {
                    f.host.save_revoke(f.binding).unwrap();
                    assert!(f.host.structural_history_state(f.token, f.binding).is_err());
                }
                "shutdown" => {
                    f.host.shutdown();
                    assert!(f.host.structural_history_state(f.token, f.binding).is_err());
                }
                _ => unreachable!(),
            }
        }
    }
    #[test]
    fn stale_cursor_and_revision_do_not_stage_any_inverse_candidate() {
        let mut f = Fixture::new();
        f.stage(true);
        f.save();
        let state = f.query();
        for (revision, cursor) in [
            (state.revision + 1, state.cursor),
            (state.revision, state.cursor + 1),
        ] {
            assert!(
                f.host
                    .structural_inverse_recoverable(
                        f.token,
                        f.binding,
                        revision,
                        StructuralDirection::Undo,
                        cursor,
                        f.source,
                        &f.store
                    )
                    .is_err()
            );
            assert_eq!(f.query().cursor, state.cursor);
            assert_eq!(f.query().revision, state.revision);
        }
    }
    #[test]
    fn composed_unsaved_changes_are_one_persisted_inverse_record_and_stack_is_bounded() {
        let mut f = Fixture::new();
        f.stage(true);
        f.stage(true);
        f.save();
        assert_eq!(f.query().undo_count, 2);
        f.execute(StructuralDirection::Undo);
        f.save();
        assert!(f.query().can_redo && !f.query().can_undo);
        for _ in 0..35 {
            f.stage(true);
            f.save();
        }
        let state = f.host.state().unwrap();
        let history = &state.saves.bindings[&f.binding].history;
        assert_eq!(history.undo.len(), RECORD_LIMIT);
        assert!(history.redo.is_empty());
    }
    #[test]
    fn composite_step_limit_is_rejected_before_accept_and_exact_limit_remains_undoable() {
        let mut history = HistoryLedger::default();
        let identity = EncryptedIdentity::of(b"synthetic pending cipher");
        for index in 0..MAX_STRUCTURAL_RECEIPT_STEPS {
            let candidate = HistoryCandidate::forward(
                Some(receipt(index as i32)),
                Some(OwnedReceipt::reserve().unwrap()),
            )
            .unwrap();
            history.can_accept(&candidate).unwrap();
            history.accept(candidate, identity, index as u64 + 1);
        }
        let before_cursor = history.cursor;
        let before_bytes = history.pending.as_ref().unwrap().bytes;
        assert!(
            before_bytes < MAX_STRUCTURAL_RECEIPT_BYTES,
            "count boundary must be independent of the byte cap"
        );
        let extra =
            HistoryCandidate::forward(Some(receipt(0)), Some(OwnedReceipt::reserve().unwrap()))
                .unwrap();
        assert!(matches!(
            history.can_accept(&extra),
            Err(CoreError::ResourceLimit)
        ));
        assert_eq!(history.cursor, before_cursor);
        assert_eq!(
            history.pending.as_ref().unwrap().counts.steps,
            MAX_STRUCTURAL_RECEIPT_STEPS
        );
        assert_eq!(history.pending.as_ref().unwrap().bytes, before_bytes);
        history
            .commit(identity, MAX_STRUCTURAL_RECEIPT_STEPS as u64)
            .unwrap();
        assert!(
            history.undo.back().unwrap().composed().is_ok(),
            "accepted exact-limit record must remain executable"
        );
    }
    #[test]
    fn composite_atoms_steps_and_affected_admission_enforces_exact_boundaries_and_overflow() {
        let one = CompositeCounts {
            steps: 1,
            atoms: 1,
            affected: 1,
        };
        for (base, exact) in [
            (
                CompositeCounts {
                    steps: MAX_STRUCTURAL_RECEIPT_STEPS - 1,
                    atoms: 1,
                    affected: 1,
                },
                CompositeCounts {
                    steps: MAX_STRUCTURAL_RECEIPT_STEPS,
                    atoms: 2,
                    affected: 2,
                },
            ),
            (
                CompositeCounts {
                    steps: 1,
                    atoms: MAX_STRUCTURAL_RECEIPT_ATOMS - 1,
                    affected: 1,
                },
                CompositeCounts {
                    steps: 2,
                    atoms: MAX_STRUCTURAL_RECEIPT_ATOMS,
                    affected: 2,
                },
            ),
            (
                CompositeCounts {
                    steps: 1,
                    atoms: 1,
                    affected: MAX_STRUCTURAL_RECEIPT_AFFECTED - 1,
                },
                CompositeCounts {
                    steps: 2,
                    atoms: 2,
                    affected: MAX_STRUCTURAL_RECEIPT_AFFECTED,
                },
            ),
        ] {
            assert_eq!(base.checked_add(one).unwrap(), exact);
            assert!(matches!(
                exact.checked_add(one),
                Err(CoreError::ResourceLimit)
            ));
        }
        for counts in [
            CompositeCounts {
                steps: usize::MAX,
                atoms: 0,
                affected: 0,
            },
            CompositeCounts {
                steps: 0,
                atoms: usize::MAX,
                affected: 0,
            },
            CompositeCounts {
                steps: 0,
                atoms: 0,
                affected: u32::MAX,
            },
        ] {
            assert!(matches!(
                counts.checked_add(one),
                Err(CoreError::ResourceLimit)
            ));
        }
    }
    #[test]
    fn composite_affected_limit_preserves_pending_and_redo_on_rejection() {
        let mut history = HistoryLedger::default();
        let prior =
            OwnedReceipt::from_reserved(receipt(99), OwnedReceipt::reserve().unwrap()).unwrap();
        let redo = Arc::new(Record {
            id: allocate_handle().unwrap(),
            kind: StructuralActionKind::GroupRename,
            affected: 1,
            receipts: vec![prior],
        });
        history.redo.push_back(redo.clone());
        let identity = EncryptedIdentity::of(b"synthetic pending cipher");
        for affected in [MAX_STRUCTURAL_RECEIPT_AFFECTED - 1, 1] {
            let mut command = receipt(0);
            command.affected = affected;
            let candidate =
                HistoryCandidate::forward(Some(command), Some(OwnedReceipt::reserve().unwrap()))
                    .unwrap();
            history.can_accept(&candidate).unwrap();
            history.accept(candidate, identity, 2);
        }
        let before = history.pending.as_ref().unwrap().counts;
        let cursor = history.cursor;
        let extra =
            HistoryCandidate::forward(Some(receipt(0)), Some(OwnedReceipt::reserve().unwrap()))
                .unwrap();
        assert!(matches!(
            history.can_accept(&extra),
            Err(CoreError::ResourceLimit)
        ));
        assert_eq!(history.pending.as_ref().unwrap().counts, before);
        assert_eq!(history.cursor, cursor);
        assert!(history.undo.is_empty());
        assert!(
            Arc::ptr_eq(history.redo.back().unwrap(), &redo),
            "rejected candidate changed redo ownership"
        );
        history.commit(identity, 2).unwrap();
        assert!(history.redo.is_empty());
        assert!(history.undo.back().unwrap().composed().is_ok());
    }
}
