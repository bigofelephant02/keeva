//! A mutation becomes accepted only after recovery publication and release of the
//! prepared ticket. Both file transports use the same admission and receipt rules.
use crate::{Status, api::*, safe_save_flow::SaveFlow};
use vault_application::{
    save::{RecoveryId, RecoveryStore, SavePhase, SavePlan, SaveStatus, StructuralDirection},
    storage::EncryptedSnapshot,
};
use vault_domain::CoreError;

#[cfg(target_os = "macos")]
use crate::local::with_mutation_session;

pub(crate) enum Admission<'a> {
    Ordinary,
    CleanWorkspace,
    HighRisk,
    EmptyRecycleBin,
    Recycle {
        removals: &'a [vault_domain::RecycleRemoval<'a>],
        restores: &'a [vault_domain::RecycleRestore<'a>],
        high_risk: bool,
    },
    Attachment {
        id: &'a str,
    },
    AttachmentRemoval {
        id: &'a str,
        name: &'a str,
    },
    History {
        id: &'a str,
        index: u64,
        deleting: bool,
    },
    Structural {
        direction: StructuralDirection,
        cursor: u64,
        binding: u64,
    },
}

struct Candidate {
    saved_revision: u64,
    next_revision: u64,
    backup_required: bool,
}

impl Admission<'_> {
    fn check(&self, flow: &SaveFlow<'_>) -> Result<Candidate, Status> {
        crate::safe_save_flow::require_no_source_conflict(flow.host, flow.token)?;
        let state = flow.host.save_status(flow.binding)?;
        if state.revision != flow.revision {
            return Err(Status::Conflict);
        }
        let backup_required = match *self {
            Self::Structural { binding, .. } if binding != flow.binding => {
                return Err(Status::Conflict);
            }
            Self::Structural {
                direction, cursor, ..
            } => flow.host.structural_history_requires_snapshot(
                flow.token,
                flow.binding,
                flow.revision,
                direction,
                cursor,
            )?,
            Self::Attachment { id } => {
                flow.host
                    .validate_entry_content_target(flow.token, id, flow.revision)?;
                false
            }
            Self::AttachmentRemoval { id, name } => {
                flow.host
                    .validate_attachment_removal(flow.token, Some(flow.revision), id, name)?;
                false
            }
            Self::History {
                id,
                index,
                deleting,
            } => {
                flow.host
                    .validate_history_mutation_target(flow.token, id, index, flow.revision)?;
                deleting
            }
            Self::EmptyRecycleBin => {
                flow.host
                    .clearable_recycle_entry_count(flow.token, flow.revision)?;
                true
            }
            Self::Recycle {
                removals,
                restores,
                high_risk,
            } => {
                if !removals.is_empty() {
                    flow.host.validate_recycle_removals(
                        flow.token,
                        Some(flow.revision),
                        removals,
                    )?;
                }
                if !restores.is_empty() {
                    flow.host.validate_recycle_restores(
                        flow.token,
                        Some(flow.revision),
                        restores,
                    )?;
                }
                high_risk
            }
            Self::HighRisk => true,
            _ => false,
        };
        if matches!(
            self,
            Self::CleanWorkspace
                | Self::HighRisk
                | Self::EmptyRecycleBin
                | Self::Recycle {
                    high_risk: true,
                    ..
                }
                | Self::Structural { .. }
                | Self::History { deleting: true, .. }
        ) && !state.is_clean_at(flow.revision)
        {
            return Err(Status::Conflict);
        }
        if flow.revision >= i64::MAX as u64 {
            return Err(Status::ResourceLimit);
        }
        Ok(Candidate {
            saved_revision: state.saved_revision,
            next_revision: flow.revision + 1,
            backup_required,
        })
    }
}

impl Candidate {
    fn accept<T>(
        self,
        flow: &SaveFlow<'_>,
        original: EncryptedSnapshot,
        backup: impl FnOnce(&[u8]) -> Result<(), Status>,
        prepare: impl FnOnce() -> Result<(SavePlan, T), Status>,
    ) -> Result<(SaveStatus, T), Status> {
        flow.host
            .save_check_base(flow.binding, &original)
            .map_err(crate::safe_save_flow::base_error)?;
        if self.backup_required {
            flow.host.save_confirm_clean(
                flow.token,
                flow.binding,
                flow.authority,
                flow.revision,
                &original,
            )?;
            backup(&original.bytes)?;
        }
        drop(original);
        let (plan, result) = prepare()?;
        let state = flow
            .host
            .save_cancel_prepared_status(plan.ticket)
            .map_err(|_| Status::CommitUncertain)?;
        self.confirm(&state, flow.binding, flow.authority)?;
        Ok((state, result))
    }

    fn confirm(&self, state: &SaveStatus, binding: u64, authority: u64) -> Result<(), Status> {
        if state.phase != SavePhase::Dirty
            || state.revision != self.next_revision
            || state.saved_revision != self.saved_revision
            || state.authority != authority
            || state.binding != binding
        {
            return Err(Status::CommitUncertain);
        }
        Ok(())
    }
}

pub(crate) fn change_master_password(
    request: &BridgeSafeSaveRequest,
    revision: u64,
    password: &str,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    vault_domain::input_policy::validate_new_password(password.len())?;
    with_mutation_scope(
        request,
        revision,
        Some(policy),
        Admission::HighRisk,
        |flow, id, store| {
            flow.host
                .change_credentials_recoverable(
                    flow.token,
                    flow.binding,
                    vault_application::UnlockCredentials {
                        password: Some(password),
                        keyfile: None,
                    },
                    revision,
                    id,
                    store,
                )
                .map(|plan| (plan, ()))
        },
    )
    .map(|(state, ())| state)
}

pub(crate) fn execute_structural_history(
    request: &BridgeSafeSaveRequest,
    binding: u64,
    revision: u64,
    cursor: u64,
    direction: BridgeStructuralHistoryDirection,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    let direction = match direction {
        BridgeStructuralHistoryDirection::Undo => StructuralDirection::Undo,
        BridgeStructuralHistoryDirection::Redo => StructuralDirection::Redo,
    };
    with_mutation_scope(
        request,
        revision,
        Some(policy),
        Admission::Structural {
            direction,
            cursor,
            binding,
        },
        |flow, id, store| {
            flow.host
                .structural_inverse_recoverable(
                    flow.token,
                    flow.binding,
                    revision,
                    direction,
                    cursor,
                    id,
                    store,
                )
                .map(|plan| (plan, ()))
        },
    )
    .map(|(state, ())| state)
}

pub(crate) struct MutationResources<'a> {
    pub observed: EncryptedSnapshot,
    pub backup: &'a dyn Fn(&[u8]) -> Result<(), Status>,
    pub id: RecoveryId,
    pub recovery: &'a dyn RecoveryStore,
    pub storage_error: &'a dyn Fn(CoreError) -> Status,
}

pub(crate) fn with_mutation_scope<T: Send>(
    request: &BridgeSafeSaveRequest,
    revision: u64,
    policy: Option<&BridgeSafeSavePolicy>,
    admission: Admission<'_>,
    prepare: impl FnOnce(
        &SaveFlow<'_>,
        RecoveryId,
        &dyn RecoveryStore,
    ) -> Result<(SavePlan, T), CoreError>
    + Send,
) -> Result<(SaveStatus, T), Status> {
    if let Some(policy) = policy {
        crate::safe_save_flow::validate_backup_retention(policy.retention_limit)?;
    }
    let host = crate::hosts().get(request.host_handle)?;
    let token = vault_application::SessionToken {
        handle: request.session_handle,
        epoch: request.epoch,
    };
    let lease = host
        .reserve_mutation(token)?
        .ok_or(Status::CommitUncertain)?;
    let result = with_mutation_session(request, revision, |flow, scope| {
        let candidate = admission.check(flow)?;
        let retention = if candidate.backup_required {
            Some(policy.ok_or(Status::InvalidArgument)?.retention_limit)
        } else {
            None
        };
        let accepted = scope.with_resources(flow, retention, |resources| {
            candidate.accept(flow, resources.observed, resources.backup, || {
                #[cfg(test)]
                if let Some(inject) = BEFORE_PREPARE.with(|hook| hook.borrow_mut().take()) {
                    inject();
                }
                prepare(flow, resources.id, resources.recovery).map_err(resources.storage_error)
            })
        })?;
        scope
            .check_live(accepted.0.revision)
            .map_err(|_| Status::CommitUncertain)?;
        Ok(accepted)
    });
    if matches!(result, Err(Status::ExternalModification)) {
        let _ = host.record_save_conflict(token);
    }
    lease.finish(matches!(result, Err(Status::CommitUncertain)));
    result
}

#[cfg(test)]
thread_local! {
    pub(crate) static BEFORE_PREPARE: std::cell::RefCell<Option<Box<dyn FnOnce()>>> = const { std::cell::RefCell::new(None) };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn receipt_matches_the_exact_writer_and_accepted_transition() {
        let candidate = Candidate {
            saved_revision: 4,
            next_revision: 8,
            backup_required: false,
        };
        let state = SaveStatus {
            binding: 1,
            authority: 2,
            phase: SavePhase::Dirty,
            revision: 8,
            saved_revision: 4,
            attempt: None,
        };
        assert_eq!(candidate.confirm(&state, 1, 2), Ok(()));
        for invalid in [
            SaveStatus {
                binding: 2,
                ..state
            },
            SaveStatus {
                authority: 3,
                ..state
            },
            SaveStatus {
                phase: SavePhase::Clean,
                ..state
            },
            SaveStatus {
                phase: SavePhase::Uncertain,
                ..state
            },
            SaveStatus {
                revision: 9,
                ..state
            },
            SaveStatus {
                saved_revision: 7,
                ..state
            },
        ] {
            assert_eq!(
                candidate.confirm(&invalid, 1, 2),
                Err(Status::CommitUncertain)
            );
        }
    }
}
