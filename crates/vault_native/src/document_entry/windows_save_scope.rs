pub(super) fn bind_selected_editing(
    owner: u64,
    token: vault_application::SessionToken,
    source: u64,
    observed: &vault_application::storage::EncryptedSnapshot,
) -> Result<u64, crate::Status> {
    let host = crate::hosts().get(owner)?;
    let state = host.host_snapshot()?;
    let epoch = state.sources.iter()
        .find(|selected| selected.handle == source)
        .ok_or(crate::Status::InvalidHandle)?
        .epoch;
    let witness = host.prepare_editing_authorization(
        token, source, epoch, state.generation, 0, None,
    )?;
    let binding = host.save_attach_formal(token, observed)?;
    let authorize = || {
        let authority = host.save_status(binding)?.authority;
        let authorization = host.accept_editing_binding(witness, binding, authority)?;
        host.check_editing_authorization_live(authorization.witness)
    };
    if let Err(error) = authorize() {
        let _ = host.save_detach(binding);
        return Err(error.into());
    }
    Ok(binding)
}
