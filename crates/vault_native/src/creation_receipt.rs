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
