//! Accepted mutation receipts and retry admission outlive UI presentation state.
use crate::api::{
    BridgeAttachmentRetirementScope, BridgeCredentialMutation, BridgeEditorBaseError,
    BridgeEntryContentMutation, BridgeEntryContentMutationKind, BridgeEntryMutation,
    BridgeGroupMutation, BridgeInputCheck, BridgeMutationExecution,
    BridgeMutationRetryAction as Action, BridgeReadError, BridgeRecycleActionPlan,
    BridgeSafeSavePolicy, BridgeSafeSaveRequest, BridgeSaveError, BridgeSaveScopeReply,
    BridgeSaveState, BridgeStructuralHistoryMutation, BridgeVaultMetadataMutation,
    BridgeVaultSettingsUpdate, BridgeWorkspaceMutation,
};
use std::{
    future::Future,
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering},
    },
};

pub(crate) enum WorkspaceMutation {
    Entries(Vec<BridgeEntryMutation>),
    Group(BridgeGroupMutation),
    Content(BridgeEntryContentMutation),
    Metadata(BridgeVaultMetadataMutation),
    VaultSettings(BridgeVaultSettingsUpdate),
    Recycle(BridgeRecycleActionPlan),
    Structural(BridgeStructuralHistoryMutation),
    Credential(zeroize::Zeroizing<BridgeCredentialMutation>),
}

impl TryFrom<BridgeWorkspaceMutation> for WorkspaceMutation {
    type Error = BridgeSaveError;

    fn try_from(value: BridgeWorkspaceMutation) -> Result<Self, Self::Error> {
        use WorkspaceMutation::*;
        let credential = value.credential.map(zeroize::Zeroizing::new);
        match (
            value.entries,
            value.group,
            value.content,
            value.recycle,
            value.structural,
            credential,
            value.vault_settings,
        ) {
            (Some(entries), None, None, None, None, None, None) => Ok(Entries(entries)),
            (None, Some(group), None, None, None, None, None) => Ok(Group(group)),
            (None, None, Some(content), None, None, None, None) => Ok(Content(content)),
            (None, None, None, Some(plan), None, None, None) => Ok(Recycle(plan)),
            (None, None, None, None, Some(history), None, None) => Ok(Structural(history)),
            (None, None, None, None, None, Some(credential), None) => Ok(Credential(credential)),
            (None, None, None, None, None, None, Some(settings)) => Ok(VaultSettings(settings)),
            _ => Err(BridgeSaveError::InvalidArgument),
        }
    }
}

pub(crate) fn text(value: &str, maximum: usize) -> Result<(), crate::Status> {
    if value.trim().is_empty() || value.len() > maximum || value.contains('\0') {
        Err(crate::Status::InvalidArgument)
    } else {
        Ok(())
    }
}

pub(crate) fn attachment_removal_name(
    input: &BridgeEntryContentMutation,
) -> Result<&str, crate::Status> {
    use crate::Status;
    text(&input.id, 256)?;
    if input.index.is_some() {
        return Err(Status::InvalidArgument);
    }
    let name = input.name.as_deref().ok_or(Status::InvalidArgument)?;
    text(name, 4096)?;
    Ok(name)
}
pub(crate) fn entry_operations(
    input: &[BridgeEntryMutation],
) -> Result<Vec<vault_domain::VaultMutation<'_>>, crate::Status> {
    use crate::{Status, api::BridgeEntryMutationKind as Kind};
    use vault_domain::VaultMutation;
    vault_domain::validate_batch_size(input.len())?;
    let operations = input
        .iter()
        .map(|operation| {
            text(&operation.id, 256)?;
            if !matches!(operation.kind, Kind::Move | Kind::Restore)
                && operation.target_group.is_some()
            {
                return Err(Status::InvalidArgument);
            }
            if !matches!(operation.kind, Kind::AddTags | Kind::RemoveTags)
                && !operation.tags.is_empty()
            {
                return Err(Status::InvalidArgument);
            }
            let id = operation.id.as_str();
            Ok(match operation.kind {
                Kind::Copy => VaultMutation::CopyEntry { id },
                Kind::Move => {
                    let group = operation
                        .target_group
                        .as_deref()
                        .ok_or(Status::InvalidArgument)?;
                    text(group, 256)?;
                    VaultMutation::MoveEntry { id, group }
                }
                Kind::AddTags => {
                    vault_domain::input_policy::validate_tag_edit_payload(&operation.tags)?;
                    VaultMutation::AddTags {
                        id,
                        tags: &operation.tags,
                    }
                }
                Kind::RemoveTags => {
                    vault_domain::input_policy::validate_tag_edit_payload(&operation.tags)?;
                    VaultMutation::RemoveTags {
                        id,
                        tags: &operation.tags,
                    }
                }
                Kind::Trash => VaultMutation::TrashEntry { id },
                Kind::Restore => {
                    let destination = operation.target_group.as_deref();
                    if let Some(group) = destination {
                        text(group, 256)?;
                    }
                    VaultMutation::RestoreEntry { id, destination }
                }
                Kind::Delete => VaultMutation::DeleteEntry { id },
            })
        })
        .collect::<Result<Vec<_>, Status>>()?;
    vault_domain::batch_targets_by(&operations, Ok)?;
    Ok(operations)
}

pub(crate) fn entry_high_risk(input: &[BridgeEntryMutation]) -> bool {
    use crate::api::BridgeEntryMutationKind as Kind;
    input.iter().any(|operation| operation.kind == Kind::Delete)
        || (input.len() >= 2 && input.iter().any(|operation| operation.kind == Kind::Trash))
}

pub(crate) fn group_mutation(
    input: &BridgeGroupMutation,
) -> Result<vault_domain::VaultMutation<'_>, crate::Status> {
    use crate::{Status, api::BridgeGroupMutationKind as Kind};
    use vault_domain::VaultMutation;
    if input.kind != Kind::Create && input.id.is_none() {
        return Err(Status::InvalidArgument);
    }
    if let Some(id) = &input.id {
        text(id, 256)?;
    }
    if let Some(parent) = &input.parent {
        text(parent, 256)?;
    }
    if let Some(name) = &input.name {
        text(name, 4096)?;
    }
    let id = input.id.as_deref().unwrap_or_default();
    Ok(match input.kind {
        Kind::Create => {
            if input.id.is_some() {
                return Err(Status::InvalidArgument);
            }
            VaultMutation::CreateGroup {
                parent: input.parent.as_deref(),
                name: input.name.as_deref().ok_or(Status::InvalidArgument)?,
            }
        }
        Kind::Rename => {
            if input.parent.is_some() {
                return Err(Status::InvalidArgument);
            }
            VaultMutation::RenameGroup {
                id,
                name: input.name.as_deref().ok_or(Status::InvalidArgument)?,
            }
        }
        Kind::Move => {
            if input.name.is_some() {
                return Err(Status::InvalidArgument);
            }
            VaultMutation::MoveGroup {
                id,
                parent: input.parent.as_deref().ok_or(Status::InvalidArgument)?,
            }
        }
        kind => {
            if (kind != Kind::Restore && input.parent.is_some()) || input.name.is_some() {
                return Err(Status::InvalidArgument);
            }
            match kind {
                Kind::Trash => VaultMutation::TrashGroup { id },
                Kind::Restore => VaultMutation::RestoreGroup {
                    id,
                    destination: input.parent.as_deref(),
                },
                Kind::Delete => VaultMutation::DeleteGroup { id },
                _ => unreachable!(),
            }
        }
    })
}

fn validate_group_name_edit(
    owner: u64,
    token: vault_application::SessionToken,
    revision: Option<u64>,
    target: Option<&str>,
    name: &str,
) -> Result<u64, SubmissionFailure> {
    let validate = || {
        crate::hosts()
            .get(owner)?
            .validate_group_name_edit(token, revision, target, name)
    };
    validate().map_err(|error| match error {
        vault_domain::CoreError::Conflict => SubmissionFailure::Scope("group_edit_reopen".into()),
        error => SubmissionFailure::Save(crate::api::save_error_from_code(
            crate::Status::from(error) as u32,
        )),
    })
}

impl WorkspaceMutation {
    pub(crate) fn prepare(
        self,
        scope: BridgeAttachmentRetirementScope,
        mut revision: Option<u64>,
    ) -> Result<(Self, Option<u64>), SubmissionFailure> {
        use crate::vault_settings::Plan;
        use SubmissionFailure as Error;
        use vault_domain::VaultMutation;
        let token = vault_application::SessionToken {
            handle: scope.session,
            epoch: scope.epoch,
        };
        let save_error =
            |status: crate::Status| Error::Save(crate::api::save_error_from_code(status as u32));
        if let Self::Recycle(plan) = &self {
            crate::api::revalidate_recycle_plan(plan).map_err(Error::Save)?;
        }
        let mut moves = Vec::new();
        let mut copies = Vec::new();
        let mut removals = Vec::new();
        let mut restores = Vec::new();
        let mut tag_edits = Vec::new();
        match &self {
            Self::Group(group) => match group_mutation(group).map_err(save_error)? {
                VaultMutation::CreateGroup { parent, name } => {
                    revision = Some(validate_group_name_edit(
                        scope.host, token, revision, parent, name,
                    )?);
                }
                VaultMutation::RenameGroup { id, name } => {
                    revision = Some(validate_group_name_edit(
                        scope.host,
                        token,
                        revision,
                        Some(id),
                        name,
                    )?);
                }
                VaultMutation::MoveGroup { id, parent } => moves.push(vault_domain::MoveTarget {
                    id,
                    destination: parent,
                    group: true,
                }),
                mutation => {
                    removals.extend(mutation.recycle_removal());
                    restores.extend(mutation.recycle_restore());
                }
            },
            Self::Entries(entries) => {
                for mutation in entry_operations(entries).map_err(save_error)? {
                    match mutation {
                        VaultMutation::CopyEntry { id } => copies.push(id),
                        VaultMutation::MoveEntry { id, group } => {
                            moves.push(vault_domain::MoveTarget {
                                id,
                                destination: group,
                                group: false,
                            })
                        }
                        mutation => {
                            removals.extend(mutation.recycle_removal());
                            restores.extend(mutation.recycle_restore());
                            tag_edits.extend(mutation.entry_tag_edit());
                        }
                    }
                }
            }
            Self::Content(content)
                if content.kind == BridgeEntryContentMutationKind::RemoveAttachment =>
            {
                let name = attachment_removal_name(content).map_err(save_error)?;
                let validate = || {
                    crate::hosts().get(scope.host)?.validate_attachment_removal(
                        token,
                        revision,
                        &content.id,
                        name,
                    )
                };
                revision = Some(validate().map_err(|error| save_error(error.into()))?);
            }
            _ => (),
        }
        if !copies.is_empty() {
            let validate = || {
                crate::hosts()
                    .get(scope.host)?
                    .validate_entry_copy_targets(token, revision, &copies)
            };
            revision = Some(validate().map_err(|error| save_error(error.into()))?);
        }
        if !moves.is_empty() {
            let validate = || {
                crate::hosts()
                    .get(scope.host)?
                    .validate_move_targets(token, revision, &moves)
            };
            revision = Some(validate().map_err(|error| match error {
                vault_domain::CoreError::Conflict => Error::Scope("move_reselect".into()),
                error => save_error(error.into()),
            })?);
        }
        if !removals.is_empty() {
            let validate = || {
                crate::hosts()
                    .get(scope.host)?
                    .validate_recycle_removals(token, revision, &removals)
            };
            revision = Some(validate().map_err(|error| save_error(error.into()))?);
        }
        if !restores.is_empty() {
            let validate = || {
                crate::hosts()
                    .get(scope.host)?
                    .validate_recycle_restores(token, revision, &restores)
            };
            revision = Some(validate().map_err(|error| save_error(error.into()))?);
        }
        if !tag_edits.is_empty() {
            let validate = || {
                crate::hosts()
                    .get(scope.host)?
                    .validate_tag_edits(token, revision, &tag_edits)
            };
            revision = Some(validate().map_err(|error| save_error(error.into()))?);
        }
        let Self::VaultSettings(update) = self else {
            return Ok((self, revision));
        };
        let revision = revision.ok_or(Error::Save(BridgeSaveError::InvalidArgument))?;
        let plan = crate::vault_settings::plan(scope, revision, &update.input).map_err(
            |error| match error {
                BridgeReadError::Conflict => Error::Save(BridgeSaveError::Conflict),
                BridgeReadError::InvalidHandle
                | BridgeReadError::Locked
                | BridgeReadError::StaleEpoch => Error::Save(BridgeSaveError::StaleEpoch),
                _ => Error::Scope("vault_settings_unavailable".into()),
            },
        )?;
        match plan {
            Plan::Invalid => Err(Error::Scope("vault_settings_invalid".into())),
            Plan::Unchanged => Err(Error::Scope("vault_settings_unchanged".into())),
            Plan::Ready(change)
                if change.confirm_history_pruning && !update.confirm_history_pruning =>
            {
                Err(Error::Scope("vault_settings_confirmation_required".into()))
            }
            Plan::Ready(change) => Ok((Self::Metadata(change), Some(revision))),
        }
    }

    pub(crate) fn expected_revision(
        &self,
        scope: BridgeAttachmentRetirementScope,
        supplied: Option<u64>,
    ) -> Result<Option<u64>, SubmissionFailure> {
        use SubmissionFailure as Error;
        let (host, session, epoch, revision) = match self {
            Self::Recycle(plan) => (plan.host, plan.session, plan.epoch, plan.revision),
            Self::Structural(history) => {
                let request = history.expected.scope;
                (
                    request.host_handle,
                    request.session_handle,
                    request.epoch,
                    history.expected.revision,
                )
            }
            Self::Credential(credential) => {
                if vault_domain::input_policy::validate_new_password(credential.password.len())
                    .is_err()
                {
                    return Err(Error::Scope("master_password_required".into()));
                }
                return crate::api::validate_editor_base_revision(
                    &credential.expected,
                    scope.epoch,
                    supplied,
                )
                .map(Some)
                .map_err(|error| match error {
                    BridgeEditorBaseError::Stale => Error::Save(BridgeSaveError::StaleEpoch),
                    BridgeEditorBaseError::Dirty => Error::Scope("dirty".into()),
                    BridgeEditorBaseError::RevisionChanged => {
                        Error::Save(BridgeSaveError::Conflict)
                    }
                });
            }
            _ => return Ok(supplied),
        };
        if (host, session, epoch) != (scope.host, scope.session, scope.epoch) {
            return Err(Error::Save(BridgeSaveError::StaleEpoch));
        }
        if supplied.is_some_and(|supplied| supplied != revision) {
            return Err(Error::Save(BridgeSaveError::Conflict));
        }
        Ok(Some(revision))
    }

    pub(crate) fn requires_clean(&self) -> bool {
        match self {
            Self::Entries(entries) => entry_high_risk(entries),
            Self::Group(group) => group.kind == crate::api::BridgeGroupMutationKind::Delete,
            Self::Recycle(_) | Self::Metadata(_) | Self::Structural(_) | Self::Credential(_) => {
                true
            }
            _ => false,
        }
    }

    pub(crate) fn apply(
        self,
        request: BridgeSafeSaveRequest,
        revision: u64,
        policy: BridgeSafeSavePolicy,
    ) -> Result<BridgeSaveState, BridgeSaveError> {
        use crate::api::*;
        match self {
            Self::Entries(operations) => mutate_entries(request, revision, operations, policy),
            Self::Group(group) => mutate_group(request, revision, group, policy),
            Self::Content(content) => mutate_entry_content(request, revision, content, policy),
            Self::Metadata(metadata) => mutate_metadata(request, revision, metadata, policy),
            Self::VaultSettings(_) => Err(BridgeSaveError::InvalidArgument),
            Self::Recycle(plan) => apply_recycle_action(request, plan, policy),
            Self::Structural(history) => {
                execute_structural_history(request, &history.expected, history.direction, policy)
            }
            Self::Credential(mut credential) => change_master_password(
                request,
                revision,
                std::mem::take(&mut credential.password),
                policy,
            ),
        }
    }
}

pub(crate) enum SubmissionFailure {
    Scope(String),
    Save(BridgeSaveError),
}

pub(crate) async fn with_write_scope<O, OF, P, PF, C, CF>(
    scope: BridgeAttachmentRetirementScope,
    expected_revision: u64,
    open: O,
    policy: P,
    current: C,
    apply: impl FnOnce(
        BridgeSafeSaveRequest,
        BridgeSafeSavePolicy,
    ) -> Result<BridgeSaveState, BridgeSaveError>,
) -> Result<BridgeSaveState, SubmissionFailure>
where
    O: Fn() -> OF,
    OF: Future<Output = BridgeSaveScopeReply>,
    P: Fn() -> PF,
    PF: Future<Output = Option<BridgeSafeSavePolicy>>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    use SubmissionFailure as Error;
    let open_current = || async {
        let revision = crate::hosts().get(scope.host).and_then(|host| {
            host.session_revision(vault_application::SessionToken {
                handle: scope.session,
                epoch: scope.epoch,
            })
        });
        let failure = match revision {
            Ok(revision) if revision == expected_revision => return open().await,
            Ok(_) => "core_10",
            Err(
                vault_domain::CoreError::InvalidHandle
                | vault_domain::CoreError::Locked
                | vault_domain::CoreError::StaleEpoch,
            ) => "core_4",
            Err(_) => "save_scope_unavailable",
        };
        BridgeSaveScopeReply {
            request: None,
            failure: Some(failure.into()),
        }
    };
    let opened =
        crate::attachment_handoff::prepare_write_scope(scope, open_current, &current).await;
    if let Some(code) = opened.failure {
        return Err(Error::Scope(if crate::save_handoff::revoked(&code) {
            "core_4".into()
        } else {
            code
        }));
    }
    let request = opened
        .request
        .ok_or_else(|| Error::Scope("save_scope_invalid".into()))?;
    let policy = policy().await;
    if !current().await || !crate::attachment_handoff::live(&scope) {
        return Err(Error::Scope("core_4".into()));
    }
    let policy = policy.ok_or_else(|| Error::Scope("preferences".into()))?;
    apply(request, policy).map_err(Error::Save)
}

pub(crate) async fn submit_history<O, OF, P, PF, C, CF>(
    target: &crate::api::BridgeHistoryMutationTarget,
    open: O,
    policy: P,
    current: C,
) -> Result<u64, String>
where
    O: Fn() -> OF,
    OF: Future<Output = crate::api::BridgeSaveScopeReply>,
    P: Fn() -> PF,
    PF: Future<Output = Option<crate::api::BridgeSafeSavePolicy>>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    let (host, session, epoch) = (target.host, target.session, target.epoch);
    let scope = BridgeAttachmentRetirementScope {
        host,
        session,
        epoch,
    };
    let result = with_write_scope(
        scope,
        target.revision,
        open,
        policy,
        current,
        |request, policy| {
            let mutation = BridgeEntryContentMutation {
                kind: if target.deleting {
                    BridgeEntryContentMutationKind::DeleteHistory
                } else {
                    BridgeEntryContentMutationKind::RestoreHistory
                },
                id: target.entry_id.clone(),
                index: Some(target.index),
                name: None,
            };
            crate::api::mutate_entry_content(request, target.revision, mutation, policy)
        },
    )
    .await
    .map_err(|error| match error {
        SubmissionFailure::Scope(code) => code,
        SubmissionFailure::Save(error) => crate::api::save_error_code(error).into(),
    })?;
    Ok(result.revision)
}

#[derive(Default)]
struct State {
    target: Option<crate::api::BridgeHistoryMutationTarget>,
    revision: Option<u64>,
    blocked: bool,
}
#[derive(Default)]
pub(crate) struct Receipt {
    state: Mutex<State>,
    busy: AtomicBool,
}
pub(crate) struct MutationLease<'a>(&'a AtomicBool);
impl Drop for MutationLease<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}
impl Receipt {
    pub(crate) fn revision(&self) -> Option<u64> {
        self.state
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .revision
    }
    pub(crate) fn blocked(&self) -> bool {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).blocked
    }
    pub(crate) fn accepts_target(
        &self,
        target: Option<&crate::api::BridgeHistoryMutationTarget>,
    ) -> bool {
        let state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        state.revision.is_none() || state.target.as_ref() == target
    }

    pub(crate) fn record(&self, revision: u64) -> bool {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if state.blocked || state.revision.is_some() {
            return false;
        }
        if revision == 0 || revision > i64::MAX as u64 {
            state.blocked = true;
            return false;
        }
        state.revision = Some(revision);
        true
    }
    pub(crate) fn action(&self, staged: bool) -> Action {
        let state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if state.blocked || (staged && state.revision.is_none()) {
            return Action::RequireConfirmation;
        }
        if state.revision.is_some() {
            Action::PersistAccepted
        } else {
            Action::Submit
        }
    }
    pub(crate) fn failure(&self, code: &str) {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if code == "save_grant_unconfirmed"
            || state.revision.is_none()
                && matches!(
                    code,
                    "core_14"
                        | "core_15"
                        | "core_255"
                        | "mutation_unconfirmed"
                        | "workspace_unconfirmed"
                        | "credential_unconfirmed"
                        | "bridge_unavailable"
                        | "unknown"
                )
        {
            state.blocked = true;
        }
    }
    pub(crate) async fn retry_confirmed<A, AF, R, RF, L, LF>(
        &self,
        context: crate::api::BridgeSaveFailureContext,
        attempt: A,
        confirm_retry: R,
        current: L,
    ) -> crate::api::BridgeConfirmedMutationOutcome
    where
        A: Fn() -> AF,
        AF: Future<Output = crate::api::BridgeConfirmedMutationAttempt>,
        R: Fn(crate::api::BridgeMutationRetryNotice) -> RF,
        RF: Future<Output = bool>,
        L: Fn() -> LF,
        LF: Future<Output = bool>,
    {
        use crate::api::{
            BridgeConfirmedMutationOutcome as Outcome, BridgeMutationRetryNotice,
            BridgeSaveFailureAction as Save, BridgeSaveFailureContext as Context,
            is_backup_failure, save_failure_action,
        };
        while current().await {
            if self.blocked() {
                return Outcome::Failed;
            }
            let result = attempt().await;
            if result.revoked || !current().await {
                return Outcome::Revoked;
            }
            if result.saved {
                return Outcome::Saved;
            }
            let accepted = self.revision().is_some();
            let code = result.failure.unwrap_or_else(|| "save_unconfirmed".into());
            self.failure(&code);
            let backup_failed = is_backup_failure(code.clone());
            let action = save_failure_action(accepted, code, context);
            match action {
                Save::Conflict => return Outcome::Conflict,
                Save::Retry | Save::RetryUnconfirmed
                    if (accepted || context == Context::Attachment) && !self.blocked() =>
                {
                    if !confirm_retry(BridgeMutationRetryNotice {
                        accepted,
                        unconfirmed: action == Save::RetryUnconfirmed,
                        backup_failed,
                    })
                    .await
                    {
                        return Outcome::Revoked;
                    }
                }
                _ => return Outcome::Failed,
            }
        }
        Outcome::Revoked
    }

    pub(crate) async fn run<E, EF, S, SF, A, AF, L, LF>(
        &self,
        staged: bool,
        history_target: Option<crate::api::BridgeHistoryMutationTarget>,
        execute: E,
        save: S,
        accepted: A,
        current: L,
    ) -> bool
    where
        E: Fn() -> EF,
        EF: Future<Output = BridgeMutationExecution>,
        S: Fn(u64) -> SF,
        SF: Future<Output = Option<String>>,
        A: Fn(u64) -> AF,
        AF: Future<Output = ()>,
        L: Fn() -> LF,
        LF: Future<Output = bool>,
    {
        let Some(_busy) = self.reserve() else {
            return false;
        };
        self.run_reserved(staged, history_target, execute, save, accepted, current)
            .await
    }

    pub(crate) fn reserve(&self) -> Option<MutationLease<'_>> {
        (!self.busy.swap(true, Ordering::SeqCst)).then(|| MutationLease(&self.busy))
    }

    pub(crate) async fn run_reserved<E, EF, S, SF, A, AF, L, LF>(
        &self,
        staged: bool,
        history_target: Option<crate::api::BridgeHistoryMutationTarget>,
        execute: E,
        save: S,
        accepted: A,
        current: L,
    ) -> bool
    where
        E: Fn() -> EF,
        EF: Future<Output = BridgeMutationExecution>,
        S: Fn(u64) -> SF,
        SF: Future<Output = Option<String>>,
        A: Fn(u64) -> AF,
        AF: Future<Output = ()>,
        L: Fn() -> LF,
        LF: Future<Output = bool>,
    {
        if !current().await {
            return false;
        }
        {
            // Bind the retry identity before execute can synchronously report acceptance.
            let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
            if state.revision.is_some() && state.target != history_target {
                return false;
            }
            state.target = history_target;
        }
        match self.action(staged) {
            Action::RequireConfirmation => {
                self.failure("mutation_unconfirmed");
                return false;
            }
            Action::Submit => {
                let result = execute().await;
                if let Some(error) = result.failure {
                    self.failure(&error);
                    return false;
                }
                if result.unchanged && result.revision.is_none() && self.revision().is_none() {
                    return current().await;
                }
                let Some(revision) = result.revision else {
                    self.failure("mutation_unconfirmed");
                    return false;
                };
                let fresh = self.record(revision);
                if self.revision() != Some(revision) {
                    // A callback can record acceptance before execute returns.
                    // Conflicting receipts cannot authorize saving either revision.
                    self.state.lock().unwrap_or_else(|e| e.into_inner()).blocked = true;
                    return false;
                }
                if !current().await {
                    return false;
                }
                if fresh {
                    accepted(revision).await;
                }
            }
            Action::PersistAccepted => {}
        }
        if !current().await || self.blocked() {
            return false;
        }
        let Some(revision) = self.revision() else {
            return false;
        };
        if let Some(code) = save(revision).await {
            self.failure(&code);
            return false;
        }
        current().await
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn history_save_retry_cannot_change_the_accepted_target() {
        use futures::executor::block_on;
        use std::{cell::Cell, future::ready};
        let receipt = Receipt::default();
        let submissions = Cell::new(0);
        let saves = Cell::new(0);
        let target = crate::api::BridgeHistoryMutationTarget {
            host: 1,
            session: 2,
            epoch: 3,
            entry_id: "synthetic".to_owned(),
            deleting: false,
            index: 1,
            revision: 8,
        };
        let run = |target, save: bool| {
            block_on(receipt.run(
                false,
                Some(target),
                || {
                    submissions.set(submissions.get() + 1);
                    ready(BridgeMutationExecution {
                        unchanged: false,
                        revision: Some(9),
                        failure: None,
                    })
                },
                |revision| {
                    assert_eq!(revision, 9);
                    saves.set(saves.get() + 1);
                    ready((!save).then(|| "save_unconfirmed".into()))
                },
                |_| ready(()),
                || ready(true),
            ))
        };
        assert!(!run(target.clone(), false));
        let other = crate::api::BridgeHistoryMutationTarget {
            index: 2,
            ..target.clone()
        };
        assert!(!receipt.accepts_target(Some(&other)));
        assert!(!run(other, true));
        assert_eq!(saves.get(), 1);
        assert!(run(target, true));
        assert_eq!(submissions.get(), 1);
        assert_eq!(saves.get(), 2);
    }

    #[test]
    fn failure_before_acceptance_cannot_request_a_save_retry() {
        use crate::api::{BridgeConfirmedMutationAttempt, BridgeConfirmedMutationOutcome};
        use futures::executor::block_on;
        use std::future::{Ready, ready};
        let receipt = Receipt::default();
        let result = block_on(receipt.retry_confirmed(
            crate::api::BridgeSaveFailureContext::Mutation,
            || {
                ready(BridgeConfirmedMutationAttempt {
                    saved: false,
                    revoked: false,
                    failure: Some("core_13".into()),
                })
            },
            |_| -> Ready<bool> { panic!("a retry requires an accepted revision") },
            || ready(true),
        ));
        assert!(matches!(result, BridgeConfirmedMutationOutcome::Failed));
    }

    #[test]
    fn retry_stops_before_reentering_an_unconfirmed_grant() {
        use crate::api::{
            BridgeConfirmedMutationAttempt, BridgeConfirmedMutationOutcome,
            BridgeSaveFailureContext,
        };
        use futures::executor::block_on;
        use std::{cell::Cell, future::ready};
        let receipt = Receipt::default();
        assert!(receipt.record(7));
        let attempts = Cell::new(0);
        for _ in 0..2 {
            let result = block_on(receipt.retry_confirmed(
                BridgeSaveFailureContext::Attachment,
                || {
                    attempts.set(attempts.get() + 1);
                    ready(BridgeConfirmedMutationAttempt {
                        saved: false,
                        revoked: false,
                        failure: Some("save_grant_unconfirmed".into()),
                    })
                },
                |_| async { panic!("uncertain grant cannot offer another save") },
                || ready(true),
            ));
            assert!(matches!(result, BridgeConfirmedMutationOutcome::Failed));
        }
        assert_eq!(attempts.get(), 1);
        assert_eq!(receipt.revision(), Some(7));
    }

    #[test]
    fn accepted_revision_is_stable_and_unknown_unaccepted_mutation_blocks_retry() {
        let receipt = Receipt::default();
        assert!(receipt.record(4));
        assert!(!receipt.record(5));
        receipt.failure("core_15");
        assert_eq!(receipt.revision(), Some(4));
        assert!(!receipt.blocked());
        let receipt = Receipt::default();
        receipt.failure("mutation_unconfirmed");
        assert!(receipt.blocked());
        assert!(!receipt.record(3));
        let receipt = Receipt::default();
        receipt.failure("core_10");
        assert!(!receipt.blocked());
        assert!(matches!(receipt.action(true), Action::RequireConfirmation));
        assert!(!receipt.blocked());
    }

    #[test]
    fn unconfirmed_grant_blocks_writing_an_accepted_edit_again() {
        use futures::executor::block_on;
        use std::future::{Ready, ready};

        let receipt = Receipt::default();
        assert!(receipt.record(7));
        let run = |save| {
            block_on(receipt.run(
                true,
                None,
                || -> Ready<BridgeMutationExecution> {
                    panic!("an accepted edit must not be submitted again")
                },
                save,
                |_| ready(()),
                || ready(true),
            ))
        };
        let reject = |revision: u64| {
            assert_eq!(revision, 7);
            ready(Some("save_scope_unavailable".into()))
        };
        let retire = |revision| {
            assert_eq!(revision, 7);
            ready(Some("save_grant_unconfirmed".into()))
        };
        assert!(!run(reject as fn(u64) -> Ready<Option<String>>));
        assert!(matches!(receipt.action(true), Action::PersistAccepted));
        assert!(!run(retire));
        assert!(matches!(receipt.action(true), Action::RequireConfirmation));
        assert!(!run(|_| panic!(
            "unconfirmed withdrawal must block another write"
        )));
        assert_eq!(receipt.revision(), Some(7));
    }

    #[test]
    fn inconsistent_mutation_receipts_block_saving_or_replaying() {
        use futures::executor::block_on;
        use std::future::{Ready, ready};

        let receipt = Receipt::default();
        let result = block_on(receipt.run(
            false,
            None,
            || {
                assert!(receipt.record(4));
                ready(BridgeMutationExecution {
                    unchanged: false,
                    revision: Some(5),
                    failure: None,
                })
            },
            |_| -> Ready<Option<String>> { panic!("conflicting receipts cannot authorize a save") },
            |_| -> Ready<()> { panic!("conflicting receipts cannot be published") },
            || ready(true),
        ));
        assert!(!result);
        assert_eq!(receipt.revision(), Some(4));
        assert!(receipt.blocked());
        assert!(!block_on(receipt.run(
            true,
            None,
            || -> Ready<BridgeMutationExecution> {
                panic!("the accepted mutation cannot be replayed")
            },
            |_| -> Ready<Option<String>> { panic!("the conflicting receipt cannot be retried") },
            |_| -> Ready<()> { panic!("nothing can be published") },
            || ready(true),
        )));
    }

    #[test]
    fn failed_save_retries_only_the_accepted_draft_revision() {
        use futures::executor::block_on;
        use std::{cell::Cell, future::ready};

        let receipt = Receipt::default();
        let submits = Cell::new(0);
        let writes = Cell::new(0);
        for expected in [false, true] {
            let saved = block_on(receipt.run(
                receipt.revision().is_some(),
                None,
                || {
                    submits.set(submits.get() + 1);
                    ready(BridgeMutationExecution {
                        unchanged: false,
                        revision: Some(4),
                        failure: None,
                    })
                },
                |revision| {
                    assert_eq!(revision, 4);
                    writes.set(writes.get() + 1);
                    ready((writes.get() != 2).then(|| "save_unconfirmed".into()))
                },
                |_| ready(()),
                || ready(true),
            ));
            assert_eq!(saved, expected);
        }
        assert_eq!(submits.get(), 1);
        assert_eq!(writes.get(), 2);
    }
}
