use super::{open_checked_path, transaction_file_stamp};

pub(super) fn observe_selected_transaction(
    owner: u64,
    source: u64,
    path: &std::path::Path,
    transaction: &dyn vault_storage::windows_transaction::TransactionProbe,
) -> Result<vault_application::storage::EncryptedSnapshot, vault_application::storage::StorageError>
{
    use vault_application::storage::StorageError;
    let selected = open_checked_path(owner, source, path).map_err(|_| StorageError::Conflict)?;
    transaction.read_selected_snapshot(path, &transaction_file_stamp(&selected)?)
}

pub(super) fn bind_selected_editing(
    owner: u64,
    token: vault_application::SessionToken,
    source: u64,
    path: &std::path::Path,
    transaction: &dyn vault_storage::windows_transaction::TransactionProbe,
) -> Result<(u64, vault_application::storage::EncryptedSnapshot), crate::Status> {
    let observed = observe_selected_transaction(owner, source, path, transaction)
        .map_err(crate::recovery_inspection::storage_status)?;
    let host = crate::hosts().get(owner)?;
    let state = host.host_snapshot()?;
    let epoch = state
        .sources
        .iter()
        .find(|selected| selected.handle == source)
        .ok_or(crate::Status::InvalidHandle)?
        .epoch;
    let witness =
        host.prepare_editing_authorization(token, source, epoch, state.generation, 0, None)?;
    let binding = host.save_attach_formal(token, &observed)?;
    let authorize = || {
        let authority = host.save_status(binding)?.authority;
        let authorization = host.accept_editing_binding(witness, binding, authority)?;
        host.check_editing_authorization_live(authorization.witness)
    };
    if let Err(error) = authorize() {
        let _ = host.save_detach(binding);
        return Err(error.into());
    }
    Ok((binding, observed))
}
