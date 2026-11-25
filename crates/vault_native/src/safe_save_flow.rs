//! Shared save decisions. The caller supplies the live platform scopes.
use crate::Status;
use vault_application::{
    CoreHost, SessionToken,
    save::{CommitOutcome, RecoveryBlob, SavePhase, SaveStatus, SaveTicket},
    storage::{EncryptedSnapshot, StorageError, StorageVersion},
};
use vault_domain::CoreError;

pub(crate) fn validate_backup_retention(limit: u32) -> Result<(), Status> {
    if !(1..=100).contains(&limit) {
        return Err(Status::InvalidArgument);
    }
    Ok(())
}

pub(crate) fn require_no_source_conflict(
    host: &CoreHost,
    token: SessionToken,
) -> Result<(), Status> {
    if host.session_save_conflicted(token)? {
        return Err(Status::ExternalModification);
    }
    Ok(())
}

/// Only a confirmed publication permits a success receipt. Both transports
/// carry the same recovery or conflict result up to the save coordinator.
pub(crate) fn require_confirmed_commit(phase: SavePhase) -> Result<(), Status> {
    match phase {
        SavePhase::Clean => Ok(()),
        SavePhase::Conflict => Err(Status::Conflict),
        SavePhase::Uncertain => Err(Status::CommitUncertain),
        _ => Err(Status::RecoveryRequired),
    }
}

pub(crate) fn commit_recovery(
    host: &CoreHost,
    token: SessionToken,
    binding: u64,
    revision: Option<u64>,
    observed: EncryptedSnapshot,
    read_draft: impl FnOnce() -> Result<RecoveryBlob, Status>,
    publish: impl FnOnce(SaveTicket, &[u8], StorageVersion) -> Result<EncryptedSnapshot, StorageError>,
) -> Result<SavePhase, Status> {
    host.save_check_base(binding, &observed)
        .map_err(base_error)?;
    let draft = read_draft()?;
    let plan = match revision {
        Some(revision) => host.save_prepare_recovery_revision(token, binding, &draft, revision),
        None => host.save_prepare_recovery(token, binding, &draft),
    }
    .map_err(|error| {
        eprintln!("[save-conflict] stage=recovery-plan");
        Status::from(error)
    })?;
    host.save_begin(plan.ticket).map_err(Status::from)?;
    let publication = publish(plan.ticket, plan.encrypted(), observed.version);
    let external = matches!(publication, Err(StorageError::ExternalModification));
    let outcome = match publication {
        Ok(snapshot) => CommitOutcome::Committed(snapshot),
        Err(error) => CommitOutcome::Failed(error),
    };
    let phase = host
        .save_complete(plan.ticket, outcome)
        .map(|state| state.phase)
        .map_err(|_| Status::CommitUncertain)?;
    if external && phase == SavePhase::Conflict {
        return Err(Status::ExternalModification);
    }
    Ok(phase)
}

pub(crate) struct SaveFlow<'a> {
    pub host: &'a CoreHost,
    pub token: SessionToken,
    pub binding: u64,
    pub authority: u64,
    pub revision: u64,
    pub initially_clean: bool,
    pub automatic_backup: bool,
}

impl SaveFlow<'_> {
    pub(crate) fn run<S>(
        &self,
        read: impl FnOnce() -> Result<(EncryptedSnapshot, S), Status>,
        check: impl FnOnce(&S) -> Result<(), Status>,
        backup: impl FnOnce(&S, &[u8]) -> Result<(), Status>,
        commit: impl FnOnce() -> Result<(), Status>,
    ) -> Result<Option<SaveStatus>, Status> {
        let state = self.host.save_status(self.binding).map_err(Status::from)?;
        if state.revision != self.revision
            || (self.initially_clean && !state.is_clean_at(self.revision))
        {
            eprintln!("[save-conflict] stage=save-scope reason=state-changed");
            return Err(Status::Conflict);
        }
        let (original, scope) = read()?;
        require_no_source_conflict(self.host, self.token)?;
        self.host
            .save_check_base(self.binding, &original)
            .map_err(|error| {
                eprintln!("[save-conflict] stage=base-check");
                base_error(error)
            })?;
        if state.is_clean_at(self.revision) {
            check(&scope)?;
            return self
                .host
                .save_confirm_clean(
                    self.token,
                    self.binding,
                    self.authority,
                    self.revision,
                    &original,
                )
                .map(Some)
                .map_err(Status::from);
        }
        if self.automatic_backup {
            backup(&scope, &original.bytes)?;
        }
        drop(original);
        require_no_source_conflict(self.host, self.token)?;
        commit()?;
        Ok(None)
    }
}

// This check compares the ciphertext to the bound save base. Other conflicts,
// including stale revisions and temporary storage contention, keep their codes.
pub(crate) fn base_error(error: CoreError) -> Status {
    if error == CoreError::Conflict {
        Status::ExternalModification
    } else {
        Status::from(error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_failed_publication_keeps_its_recovery_outcome() {
        assert_eq!(require_confirmed_commit(SavePhase::Clean), Ok(()));
        for (phase, failure) in [
            (SavePhase::Conflict, Status::Conflict),
            (SavePhase::Uncertain, Status::CommitUncertain),
            (SavePhase::RecoveryRequired, Status::RecoveryRequired),
        ] {
            assert_eq!(require_confirmed_commit(phase), Err(failure));
        }
    }
}
