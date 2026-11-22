//! Exact retirement of provisional unlock resources, shared by every UI.
use crate::api::*;

pub(crate) async fn confirm_withdrawal(
    retirement: Result<(), BridgeReadError>,
    withdraw: impl std::future::Future<Output = bool>,
) -> Result<(), BridgeReadError> {
    let withdrawn = withdraw.await;
    if retirement.is_err() || !withdrawn {
        Err(BridgeReadError::RetirementUnconfirmed)
    } else {
        Ok(())
    }
}

pub(crate) fn retire(
    host: u64,
    session: u64,
    epoch: u64,
    writer: Option<u64>,
    authority: Option<u64>,
) -> Result<(), BridgeReadError> {
    let writer_result = match (writer, authority) {
        (Some(writer), Some(authority)) => {
            match abandon_editing_authorization(host, session, epoch, writer, authority, false) {
                Ok(())
                | Err(
                    BridgeEditingAuthorizationError::InvalidHandle
                    | BridgeEditingAuthorizationError::Locked
                    | BridgeEditingAuthorizationError::StaleEpoch,
                ) => Ok(()),
                Err(_) => Err(BridgeReadError::Internal),
            }
        }
        (Some(writer), None) => match abandon_recovery_unlock(host, session, epoch, writer) {
            Ok(())
            | Err(
                BridgeRecoveryUnlockError::InvalidHandle
                | BridgeRecoveryUnlockError::Locked
                | BridgeRecoveryUnlockError::StaleEpoch,
            ) => Ok(()),
            Err(_) => Err(BridgeReadError::Internal),
        },
        (None, None) => Ok(()),
        (None, Some(_)) => Err(BridgeReadError::InvalidArgument),
    };
    // Always retire the exact token, even if writer cleanup cannot be confirmed.
    let session_result = match abandon_vault_unlock(host, session, epoch) {
        Ok(())
        | Err(
            BridgeUnlockError::InvalidHandle
            | BridgeUnlockError::Locked
            | BridgeUnlockError::StaleEpoch,
        ) => Ok(()),
        Err(_) => Err(BridgeReadError::Internal),
    };
    session_result.and(writer_result)
}
