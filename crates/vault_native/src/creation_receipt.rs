use crate::api::{BridgeVaultCreationPhase as Phase, BridgeVaultCreationReceipt as Receipt};
use vault_application::creation::{NewVaultPhase, PreparedNewVault};

pub(crate) fn receipt(
    owner: u64,
    request: u64,
    registration: u64,
    plan: &PreparedNewVault,
) -> Receipt {
    Receipt {
        host: owner,
        request,
        registration,
        phase: match plan.phase() {
            NewVaultPhase::ReadyToCreate => Phase::ReadyToCreate,
            NewVaultPhase::NeedsReconciliation => Phase::NeedsReconciliation,
            NewVaultPhase::Created => Phase::Created,
        },
    }
}

use crate::{Status, api::BridgeVaultCreationError as Error};
use vault_application::creation::CreationError;
pub(crate) fn error(s: Status) -> Error {
    match s {
        Status::InvalidArgument => Error::InvalidArgument,
        Status::InvalidHandle => Error::InvalidHandle,
        Status::StaleEpoch => Error::StaleEpoch,
        Status::Conflict => Error::Conflict,
        Status::NotFound => Error::NotFound,
        Status::ResourceLimit => Error::ResourceLimit,
        Status::StorageUnavailable => Error::StorageUnavailable,
        Status::RecoveryRequired => Error::RecoveryRequired,
        Status::CommitUncertain => Error::CommitUncertain,
        _ => Error::Internal,
    }
}
pub(crate) fn creation_error(e: CreationError) -> Status {
    match e {
        CreationError::Core(e) => Status::from(e),
        CreationError::Storage(e) => crate::recovery_inspection::storage_status(e),
    }
}

pub(crate) struct CreationAuthority {
    pub plan: std::sync::Mutex<Option<PreparedNewVault>>,
    pub host: std::sync::Arc<vault_application::CoreHost>,
    pub ticket: std::sync::Arc<vault_application::creation::NewVaultTicket>,
}

impl CreationAuthority {
    pub fn new(
        host: std::sync::Arc<vault_application::CoreHost>,
        ticket: std::sync::Arc<vault_application::creation::NewVaultTicket>,
    ) -> Self {
        Self {
            host,
            ticket,
            plan: std::sync::Mutex::new(None),
        }
    }
}

impl CreationAuthority {
    pub(crate) fn prepare(
        &self,
        codec: &dyn vault_application::creation::NewVaultCodec,
        title: &str,
        password: &str,
        validate: impl Fn() -> Result<(), Status>,
    ) -> Result<(), Status> {
        let mut slot = self.plan.try_lock().map_err(|_| Status::Conflict)?;
        if slot.is_some() {
            return Err(Status::Conflict);
        }
        vault_domain::input_policy::validate_vault_creation_input(title, password.len())?;
        let plan = self
            .host
            .prepare_new_vault(
                self.ticket.clone(),
                codec,
                title,
                vault_application::UnlockCredentials {
                    password: Some(password),
                    keyfile: None,
                },
            )
            .map_err(creation_error)?;
        validate()?;
        *slot = Some(plan);
        validate()
    }
}
