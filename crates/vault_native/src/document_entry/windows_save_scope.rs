use super::{open_checked_path, windows_publication::transaction_file_stamp};
use crate::recovery_receipt::{self, Identity, Pending};
use std::sync::atomic::{AtomicBool, Ordering};

fn open_registered_path(
    owner: u64,
    source: u64,
    path: &std::path::Path,
) -> Result<std::fs::File, crate::Status> {
    use super::{SELECTED_PATHS, open_regular_document, opened_document_path};
    use crate::Status;
    let file = open_regular_document(path.to_str().ok_or(Status::InvalidArgument)?)
        .map_err(|_| Status::Conflict)?;
    if opened_document_path(&file).map_err(|_| Status::Conflict)? != path
        || SELECTED_PATHS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&(owner, source))
            .is_none_or(|selected| selected.path != path)
    {
        return Err(Status::Conflict);
    }
    Ok(file)
}

#[cfg(test)]
pub(super) fn open_transaction<'scope>(
    path: &std::path::Path,
    publish: impl Fn(vault_storage::windows_transaction::NamespaceMutation<'_>) -> std::io::Result<()>
    + Send
    + Sync
    + 'scope,
) -> Result<
    Box<dyn vault_storage::windows_transaction::TransactionProbe + 'scope>,
    vault_application::storage::StorageError,
> {
    vault_storage::windows_transaction::open_probe(path, transaction_file_stamp, publish)
}

pub(super) fn observe_selected_transaction(
    owner: u64,
    source: u64,
    path: &std::path::Path,
    transaction: &dyn vault_storage::windows_transaction::WindowsTransaction,
) -> Result<vault_application::storage::EncryptedSnapshot, vault_application::storage::StorageError>
{
    use vault_application::storage::StorageError;
    let selected = open_checked_path(owner, source, path).map_err(|_| StorageError::Conflict)?;
    transaction.read_selected_snapshot(path, &transaction_file_stamp(&selected)?, false)
}

pub(super) fn bind_selected_editing(
    owner: u64,
    token: vault_application::SessionToken,
    source: u64,
    path: &std::path::Path,
    transaction: &dyn vault_storage::windows_transaction::WindowsTransaction,
    publication: Option<(&ActivePublication, u64)>,
) -> Result<(u64, vault_application::storage::EncryptedSnapshot), crate::Status> {
    let file = open_checked_path(owner, source, path)?;
    let stamp =
        transaction_file_stamp(&file).map_err(crate::recovery_inspection::storage_status)?;
    let observed = transaction
        .read_selected_snapshot(path, &stamp, publication.is_some())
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
    let authorize = || -> Result<(), crate::Status> {
        let authority = host.save_status(binding)?.authority;
        let authorization = host.accept_editing_binding(witness, binding, authority)?;
        if let Some((publication, registration)) = publication {
            let name = path
                .file_name()
                .and_then(|name| name.to_str())
                .ok_or(crate::Status::InvalidArgument)?;
            let _guard = publication
                .begin_with(PublicationAuthority::Cleanup(
                    host.clone(),
                    authorization.witness,
                    registration,
                ))
                .map_err(crate::recovery_inspection::storage_status)?;
            transaction
                .recover(name)
                .map_err(crate::recovery_inspection::storage_status)?;
        }
        host.check_editing_authorization_live(authorization.witness)?;
        Ok(())
    };
    if let Err(error) = authorize() {
        let _ = host.save_detach(binding);
        return Err(error);
    }
    Ok((binding, observed))
}

fn unlock_selected_recovery<T>(
    scope: &RestoreRegistration,
    host: &std::sync::Arc<vault_application::CoreHost>,
    credentials: vault_application::UnlockCredentials<'_>,
    publish: impl FnOnce(
        vault_application::SessionToken, u64,
        vault_application::editing_authorization::EditingAuthorizationWitness,
    ) -> Result<T, crate::Status>,
) -> Result<T, crate::Status> {
    use crate::Status;
    let RestoreRegistration {
        owner,
        source,
        path,
        transaction,
        recovery_root,
        ..
    } = scope;
    let (owner, source) = (*owner, *source);
    let file = open_checked_path(owner, source, path)?;
    let id = crate::windows_recovery::recovery_id_for_checked_path(path)?;
    let stamp =
        transaction_file_stamp(&file).map_err(crate::recovery_inspection::storage_status)?;
    // The pinned ciphertext is used for authentication before any cleanup.
    let original = transaction
        .read_selected_snapshot(path, &stamp, true)
        .map_err(crate::recovery_inspection::storage_status)?;
    let directory = vault_storage::windows_recovery::RecoveryDirectory {
        directory: recovery_root,
        id,
    };
    let (draft, _) = vault_application::save::RecoveryBlob::read(&directory, &id.file_name())
        .map_err(crate::recovery_inspection::storage_status)?;
    let (generation, epoch) = scope.witness;
    host.resume_recovery_source(
        &vault_kdbx::EditableKdbxCodec,
        vault_application::save::RecoveryResume {
            source,
            epoch,
            generation,
            id,
            blob: draft,
            observed: original,
        },
        credentials,
        (),
        |_, witness, version| {
            let name = path
                .file_name()
                .and_then(|name| name.to_str())
                .ok_or(Status::InvalidArgument)?;
            let _guard = scope
                .publication
                .begin_with(PublicationAuthority::Cleanup(host.clone(), witness, scope.id))
                .map_err(crate::recovery_inspection::storage_status)?;
            transaction
                .settle_observed(name, version)
                .map_err(crate::recovery_inspection::storage_status)?;
            Ok(())
        },
        |(), token, writer, witness| publish(token, writer, witness),
    )
}

type SaveAuthority = (
    std::sync::Arc<vault_application::CoreHost>,
    vault_application::save::SaveTicket,
);

#[derive(Clone)]
enum PublicationAuthority {
    Save(SaveAuthority),
    Cleanup(
        std::sync::Arc<vault_application::CoreHost>,
        vault_application::editing_authorization::EditingAuthorizationWitness,
        u64,
    ),
}

#[derive(Default)]
pub(crate) struct ActivePublication(
    std::sync::Mutex<Option<(PublicationAuthority, std::thread::ThreadId)>>,
);

impl ActivePublication {
    pub(super) fn begin(
        &self,
        host: &std::sync::Arc<vault_application::CoreHost>,
        ticket: vault_application::save::SaveTicket,
    ) -> Result<PublicationGuard<'_>, vault_application::storage::StorageError> {
        self.begin_with(PublicationAuthority::Save((host.clone(), ticket)))
    }

    fn begin_with(
        &self,
        authority: PublicationAuthority,
    ) -> Result<PublicationGuard<'_>, vault_application::storage::StorageError> {
        use vault_application::storage::StorageError;
        let mut active = self.0.lock().map_err(|_| StorageError::Unavailable)?;
        if active.is_some() {
            return Err(StorageError::Conflict);
        }
        *active = Some((authority, std::thread::current().id()));
        Ok(PublicationGuard(self))
    }

    #[cfg(test)]
    pub(super) fn current(&self) -> std::io::Result<Option<SaveAuthority>> {
        match self.current_authority()? {
            Some(PublicationAuthority::Save(authority)) => Ok(Some(authority)),
            Some(_) => Err(std::io::ErrorKind::PermissionDenied.into()),
            None => Ok(None),
        }
    }

    fn current_authority(&self) -> std::io::Result<Option<PublicationAuthority>> {
        let active = self
            .0
            .lock()
            .map_err(|_| std::io::ErrorKind::PermissionDenied)?;
        match active.as_ref() {
            Some((authority, thread)) if *thread == std::thread::current().id() => {
                Ok(Some(authority.clone()))
            }
            Some(_) => Err(std::io::ErrorKind::PermissionDenied.into()),
            None => Ok(None),
        }
    }
}

pub(super) struct PublicationGuard<'a>(&'a ActivePublication);

impl Drop for PublicationGuard<'_> {
    fn drop(&mut self) {
        self.0
            .0
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .take();
    }
}
pub(super) fn commit_recovered_save(
    flow: &crate::safe_save_flow::SaveFlow<'_>,
    host: &std::sync::Arc<vault_application::CoreHost>,
    name: &str,
    transaction: &dyn vault_storage::windows_transaction::WindowsTransaction,
    publication: &ActivePublication,
    observed: vault_application::storage::EncryptedSnapshot,
    read_draft: impl FnOnce() -> Result<vault_application::save::RecoveryBlob, crate::Status>,
) -> Result<vault_application::storage::StorageVersion, crate::Status> {
    let mut committed_version = None;
    let phase = crate::safe_save_flow::commit_recovery(
        host,
        flow.token,
        flow.binding,
        Some(flow.revision),
        observed,
        read_draft,
        |ticket, encrypted, version| {
            let _guard = publication.begin(host, ticket)?;
            let receipt = transaction.commit_receipt(name, encrypted, Some(version))?;
            committed_version = Some(receipt.version);
            Ok(receipt)
        },
    )?;
    crate::safe_save_flow::require_confirmed_commit(phase)?;
    committed_version.ok_or(crate::Status::CommitUncertain)
}

// Keep existing-vault replacement in synthetic acceptance builds until Windows F2 passes.
const EXISTING_VAULT_WRITE_QUALIFIED: bool = cfg!(any(test, feature = "windows-write-acceptance"));

pub(crate) fn publish_active_save(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
    publication: &ActivePublication,
    checkpoint: impl Fn(&str) -> std::io::Result<()>,
) -> std::io::Result<()> {
    match publication.current_authority()? {
        Some(PublicationAuthority::Save((host, ticket))) if EXISTING_VAULT_WRITE_QUALIFIED => {
            super::windows_publication::publish_save(mutation, &host, ticket, || {}, checkpoint)
        }
        Some(PublicationAuthority::Cleanup(host, witness, registration))
            if mutation.is_removal() =>
        {
            host.publish_editing_authorization(witness, || {
                let restores = RESTORES
                    .lock()
                    .map_err(|_| std::io::ErrorKind::PermissionDenied)?;
                if !restores.contains_key(&registration) {
                    return Err(std::io::ErrorKind::PermissionDenied.into());
                }
                mutation.execute()
            })
            .map_err(|_| std::io::ErrorKind::PermissionDenied)?
        }
        _ => Err(std::io::ErrorKind::PermissionDenied.into()),
    }
}

pub(crate) fn open_save_transaction(
    path: &std::path::Path,
    publication: &std::sync::Arc<ActivePublication>,
) -> Result<
    std::sync::Arc<dyn vault_storage::windows_transaction::WindowsTransaction>,
    vault_application::storage::StorageError,
> {
    let publication = publication.clone();
    vault_storage::windows_transaction::open_transaction(
        path,
        transaction_file_stamp,
        move |mutation| publish_active_save(mutation, &publication, |_| Ok(())),
    )
    .map(Into::into)
}

#[allow(clippy::too_many_arguments)]
pub(super) fn save_recovered_revision(
    flow: &crate::safe_save_flow::SaveFlow<'_>,
    owner: u64,
    source: u64,
    path: &std::path::Path,

    transaction: &dyn vault_storage::windows_transaction::WindowsTransaction,
    publication: &ActivePublication,
    backup: impl FnOnce(&[u8]) -> Result<(), crate::Status>,
    read_draft: impl FnOnce() -> Result<vault_application::save::RecoveryBlob, crate::Status>,
) -> Result<
    (
        vault_application::save::SaveStatus,
        Option<vault_application::storage::StorageVersion>,
    ),
    crate::Status,
> {
    let host = crate::hosts().get(owner)?;
    if !std::ptr::eq(flow.host, host.as_ref()) {
        return Err(crate::Status::InvalidHandle);
    }
    let name = path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or(crate::Status::InvalidArgument)?;
    check_save_source(flow, &host, source)?;
    let observe = || {
        observe_selected_transaction(owner, source, path, transaction)
            .map_err(crate::recovery_inspection::storage_status)
    };
    let mut published_version = None;
    let confirmed = flow.run(
        || observe().map(|ciphertext| (ciphertext, ())),
        |_| Ok(()),
        |_, encrypted| backup(encrypted),
        || {
            published_version = Some(commit_recovered_save(
                flow,
                &host,
                name,
                transaction,
                publication,
                observe()?,
                read_draft,
            )?);
            Ok(())
        },
    )?;
    let state = match confirmed {
        Some(state) => state,
        None => host
            .save_status(flow.binding)
            .map_err(|_| crate::Status::CommitUncertain)?,
    };
    Ok((state, published_version))
}

fn check_save_source(
    flow: &crate::safe_save_flow::SaveFlow<'_>,
    host: &vault_application::CoreHost,
    source: u64,
) -> Result<vault_application::editing_authorization::EditingAuthorizationWitness, crate::Status> {
    let state = host.host_snapshot()?;
    let epoch = state
        .sources
        .iter()
        .find(|selected| selected.handle == source)
        .ok_or(crate::Status::InvalidHandle)?
        .epoch;
    let witness = host.prepare_editing_authorization(
        flow.token,
        source,
        epoch,
        state.generation,
        flow.revision,
        Some((flow.binding, flow.authority)),
    )?;
    Ok(witness)
}

pub(super) fn refresh_saved_selection(
    flow: &crate::safe_save_flow::SaveFlow<'_>,
    owner: u64,
    source: u64,
    path: &std::path::Path,
    transaction: &dyn vault_storage::windows_transaction::WindowsTransaction,
    published_version: vault_application::storage::StorageVersion,
) -> Result<(), crate::Status> {
    use super::{SELECTED_PATHS, document_stamp, open_regular_document, opened_document_path};
    use crate::Status;
    let host = crate::hosts().get(owner)?;
    if !std::ptr::eq(flow.host, host.as_ref()) {
        return Err(Status::InvalidHandle);
    }
    check_save_source(flow, &host, source)?;
    let file = open_regular_document(path.to_str().ok_or(Status::InvalidArgument)?)
        .map_err(|_| Status::Conflict)?;
    if opened_document_path(&file).map_err(|_| Status::Conflict)? != path {
        return Err(Status::Conflict);
    }
    let stamp = document_stamp(&file).ok_or(Status::Conflict)?;
    let observed = transaction
        .read_selected_snapshot(
            path,
            &transaction_file_stamp(&file).map_err(crate::recovery_inspection::storage_status)?,
            false,
        )
        .map_err(crate::recovery_inspection::storage_status)?;
    if observed.version != published_version {
        return Err(Status::Conflict);
    }
    flow.host.save_check_base(flow.binding, &observed)?;
    flow.host.publish_saved_location(
        flow.token,
        flow.binding,
        flow.authority,
        flow.revision,
        || {
            // Document adoption can already hold this lock while checking the host.
            let mut paths = SELECTED_PATHS
                .try_lock()
                .map_err(|_| Status::StorageUnavailable)?;
            let selected = paths
                .get_mut(&(owner, source))
                .ok_or(Status::InvalidHandle)?;
            if selected.path != path {
                return Err(Status::Conflict);
            }
            selected.stamp = Some(stamp);
            Ok(())
        },
    )?
}

pub(super) struct SaveRegistration {
    owner: u64,
    path: std::path::PathBuf,
    transaction: std::sync::Arc<dyn vault_storage::windows_transaction::WindowsTransaction>,
    publication: std::sync::Arc<ActivePublication>,
    source: u64,
    token: vault_application::SessionToken,
    binding: u64,
    authority: u64,
    id: u64,
    published: std::sync::Mutex<Option<(u64, vault_application::storage::StorageVersion)>>,
    app_data: std::path::PathBuf,
    recovery_root: std::path::PathBuf,
}

impl SaveRegistration {
    #[allow(clippy::too_many_arguments)]
    pub(super) fn new(
        owner: u64,
        path: std::path::PathBuf,
        transaction: std::sync::Arc<dyn vault_storage::windows_transaction::WindowsTransaction>,
        publication: std::sync::Arc<ActivePublication>,
        source: u64,
        app_data: std::path::PathBuf,
        recovery_root: std::path::PathBuf,
        flow: &crate::safe_save_flow::SaveFlow<'_>,
    ) -> Result<Self, crate::Status> {
        let host = crate::hosts().get(owner)?;
        if !std::ptr::eq(flow.host, host.as_ref()) {
            return Err(crate::Status::InvalidHandle);
        }
        check_save_source(flow, &host, source)?;
        observe_selected_transaction(owner, source, &path, transaction.as_ref())
            .map_err(crate::recovery_inspection::storage_status)?;
        Ok(Self {
            owner,
            path,
            transaction,
            publication,
            source,
            token: flow.token,
            binding: flow.binding,
            authority: flow.authority,
            id: vault_application::allocate_handle()?,
            published: Default::default(),
            app_data,
            recovery_root,
        })
    }

    pub(super) fn request(&self) -> crate::api::BridgeSafeSaveRequest {
        crate::api::BridgeSafeSaveRequest {
            host_handle: self.owner,
            writer: self.binding,
            session_handle: self.token.handle,
            epoch: self.token.epoch,
            registration: self.id,
        }
    }

    pub(super) fn save(
        &self,
        request: &crate::api::BridgeSafeSaveRequest,
        policy: &crate::api::BridgeSafeSavePolicy,
        revision: u64,
        backup: impl FnOnce(&crate::safe_save_flow::SaveFlow<'_>, &[u8]) -> Result<(), crate::Status>,
        read_draft: impl FnOnce() -> Result<vault_application::save::RecoveryBlob, crate::Status>,
    ) -> Result<
        (
            vault_application::save::SaveStatus,
            Option<vault_application::storage::StorageVersion>,
        ),
        crate::Status,
    > {
        let result = self.with_flow(request, policy, revision, |flow| {
            save_recovered_revision(
                flow,
                self.owner,
                self.source,
                &self.path,
                self.transaction.as_ref(),
                &self.publication,
                |encrypted| backup(flow, encrypted),
                read_draft,
            )
        })?;
        if let Some(version) = result.1 {
            let mut published = self
                .published
                .lock()
                .unwrap_or_else(|error| error.into_inner());
            if published.is_none_or(|(saved, _)| saved <= revision) {
                *published = Some((revision, version));
            }
        }
        Ok(result)
    }

    fn backup(
        &self,
        flow: &crate::safe_save_flow::SaveFlow<'_>,
        policy: &crate::api::BridgeSafeSavePolicy,
        kind: vault_application::backup::BackupKind,
        id: vault_application::save::RecoveryId,
        encrypted: &[u8],
    ) -> Result<(), crate::Status> {
        crate::windows_backup_port::ensure(
            &self.app_data,
            flow,
            policy.retention_limit as usize,
            kind,
            id,
            encrypted,
        )
    }

    pub(super) fn refresh(
        &self,
        request: &crate::api::BridgeSafeSaveRequest,
        policy: &crate::api::BridgeSafeSavePolicy,
        revision: u64,
    ) -> Result<(), crate::Status> {
        self.with_flow(request, policy, revision, |flow| {
            let (_, version) = self
                .published
                .lock()
                .map_err(|_| crate::Status::Internal)?
                .filter(|(saved, _)| *saved == revision)
                .ok_or(crate::Status::Conflict)?;
            refresh_saved_selection(
                flow,
                self.owner,
                self.source,
                &self.path,
                self.transaction.as_ref(),
                version,
            )
        })
    }

    pub(super) fn with_flow<T>(
        &self,
        request: &crate::api::BridgeSafeSaveRequest,
        policy: &crate::api::BridgeSafeSavePolicy,
        revision: u64,
        action: impl FnOnce(&crate::safe_save_flow::SaveFlow<'_>) -> Result<T, crate::Status>,
    ) -> Result<T, crate::Status> {
        use crate::Status;
        if request.host_handle != self.owner
            || request.writer != self.binding
            || request.session_handle != self.token.handle
            || request.registration != self.id
        {
            return Err(Status::InvalidHandle);
        }
        if request.epoch != self.token.epoch {
            return Err(Status::StaleEpoch);
        }
        let host = crate::hosts().get(self.owner)?;
        let state = host.save_status(self.binding)?;
        let flow = crate::safe_save_flow::SaveFlow {
            host: &host,
            token: self.token,
            binding: self.binding,
            authority: self.authority,
            revision,
            initially_clean: state.is_clean_at(revision),
            automatic_backup: policy.automatic_enabled,
        };
        check_save_source(&flow, &host, self.source)?;
        action(&flow)
    }
}

static REGISTRATIONS: std::sync::Mutex<
    std::collections::BTreeMap<u64, std::sync::Arc<SaveRegistration>>,
> = std::sync::Mutex::new(std::collections::BTreeMap::new());

#[cfg(test)]
pub(super) fn register(
    scope: SaveRegistration,
) -> Result<crate::api::BridgeSafeSaveRequest, crate::Status> {
    register_writer(scope, false)
}

fn register_writer(
    scope: SaveRegistration,
    replace: bool,
) -> Result<crate::api::BridgeSafeSaveRequest, crate::Status> {
    use crate::Status;
    let request = scope.request();
    let host = crate::hosts().get(scope.owner)?;
    let revision = host.session_revision(scope.token)?;
    let flow = crate::safe_save_flow::SaveFlow {
        host: &host,
        token: scope.token,
        binding: scope.binding,
        authority: scope.authority,
        revision,
        initially_clean: false,
        automatic_backup: false,
    };
    let witness = check_save_source(&flow, &host, scope.source)?;
    let scope = std::sync::Arc::new(scope);
    // The displaced scope releases OS handles only after the Core fence.
    let retired = host.publish_live_editing_authorization(witness, || {
        let mut registrations = REGISTRATIONS.lock().map_err(|_| Status::Internal)?;
        let previous = registrations
            .values()
            .find(|current| current.owner == scope.owner && current.binding == scope.binding);
        if previous.is_some_and(|current| {
            !replace
                || current.token != scope.token
                || current.source != scope.source
                || current.path != scope.path
                || current.authority == scope.authority
        }) {
            return Err(Status::Conflict);
        }
        let previous = previous.map(|current| current.id);
        let retired = previous.and_then(|id| registrations.remove(&id));
        registrations.insert(scope.id, scope.clone());
        Ok(retired)
    })??;
    drop(retired);
    Ok(request)
}

pub(super) fn registered(
    request: &crate::api::BridgeSafeSaveRequest,
) -> Result<std::sync::Arc<SaveRegistration>, crate::Status> {
    REGISTRATIONS
        .lock()
        .map_err(|_| crate::Status::Internal)?
        .get(&request.registration)
        .filter(|scope| scope.owner == request.host_handle)
        .cloned()
        .ok_or(crate::Status::InvalidHandle)
}

pub(crate) fn request_for_session(
    owner: u64,
    token: vault_application::SessionToken,
) -> Result<crate::api::BridgeSafeSaveRequest, crate::Status> {
    let scope = REGISTRATIONS
        .lock()
        .map_err(|_| crate::Status::Internal)?
        .values()
        .find(|scope| scope.owner == owner && scope.token == token)
        .cloned()
        .ok_or(crate::Status::InvalidHandle)?;
    let request = scope.request();
    let policy = crate::api::BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: 0,
    };
    let revision = crate::hosts().get(owner)?.session_revision(token)?;
    scope.with_flow(&request, &policy, revision, |flow| {
        let witness = check_save_source(flow, flow.host, scope.source)?;
        flow.host.check_editing_authorization_live(witness)?;
        #[cfg(feature = "windows-local-write")]
        check_windows_permissions(&scope, flow.host, witness)?;
        Ok(())
    })?;
    Ok(request)
}

#[cfg(feature = "windows-local-write")]
fn check_windows_permissions(
    scope: &SaveRegistration,
    host: &vault_application::CoreHost,
    witness: vault_application::editing_authorization::EditingAuthorizationWitness,
) -> Result<(), crate::Status> {
    use super::{SELECTED_PATHS, document_stamp, windows_writable_handle};
    use crate::Status;
    let before = open_registered_path(scope.owner, scope.source, &scope.path)?;
    let current = document_stamp(&before).ok_or(Status::StorageUnavailable)?;
    let previous = SELECTED_PATHS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&(scope.owner, scope.source))
        .filter(|selected| selected.path == scope.path)
        .and_then(|selected| selected.stamp)
        .ok_or(Status::StaleEpoch)?;
    // ACL/attribute changes can invalidate the borrowed scope without changing
    // the document. The renewal path verifies exact encrypted contents in Core.
    if current.identity == previous.identity
        && current.last_write == previous.last_write
        && current.change_time != previous.change_time
    {
        return Err(Status::StorageUnavailable);
    }
    drop(before);
    drop(windows_writable_handle(&scope.path).ok_or(Status::StorageUnavailable)?);
    if current != previous {
        return Ok(());
    }
    let after = open_registered_path(scope.owner, scope.source, &scope.path)?;
    let stamp = document_stamp(&after).ok_or(Status::StorageUnavailable)?;
    if stamp != previous {
        // A permission probe can advance the NTFS change time. Accept it only
        // if Core confirms the encrypted base under the pinned read handle.
        if stamp.identity != previous.identity || stamp.last_write != previous.last_write {
            return Err(Status::Conflict);
        }
        let file_stamp =
            transaction_file_stamp(&after).map_err(crate::recovery_inspection::storage_status)?;
        let observed = scope
            .transaction
            .read_selected_snapshot(&scope.path, &file_stamp, false)
            .map_err(crate::recovery_inspection::storage_status)?;
        let mut paths = SELECTED_PATHS.lock().map_err(|_| Status::Internal)?;
        let selected = paths
            .get_mut(&(scope.owner, scope.source))
            .filter(|selected| selected.path == scope.path && selected.stamp == Some(previous))
            .ok_or(Status::Conflict)?;
        host.check_editing_authorization_live(witness)?;
        host.save_check_base(scope.binding, &observed)?;
        selected.stamp = Some(stamp);
    }
    Ok(())
}

/// Identifies an existing native writer scope even after Core has revoked its
/// write permission. The new authority always comes from Core.
#[cfg(feature = "windows-local-write")]
pub(crate) fn editing_identity(
    owner: u64,
    token: vault_application::SessionToken,
    path: &std::path::Path,
) -> Result<(u64, Option<(u64, u64)>), crate::Status> {
    use crate::Status;
    let host = crate::hosts().get(owner)?;
    let revision = host.session_revision(token)?;
    let snapshot = host.host_snapshot()?;
    let source = snapshot
        .sessions
        .iter()
        .find(|session| {
            session.handle == token.handle && session.epoch == token.epoch && session.unlocked
        })
        .and_then(|session| session.source)
        .ok_or(Status::StaleEpoch)?;
    open_registered_path(owner, source, path)?;
    let binding = REGISTRATIONS
        .lock()
        .map_err(|_| Status::Internal)?
        .values()
        .find(|scope| scope.owner == owner && scope.token == token && scope.source == source)
        .map(|scope| scope.binding);
    let previous = binding
        .map(|writer| {
            host.save_status(writer)
                .map(|state| (writer, state.authority))
        })
        .transpose()?;
    let source_epoch = snapshot
        .sources
        .iter()
        .find(|entry| entry.handle == source)
        .ok_or(Status::StaleEpoch)?
        .epoch;
    host.prepare_editing_authorization(
        token,
        source,
        source_epoch,
        snapshot.generation,
        revision,
        previous,
    )?;
    Ok((source, previous))
}

pub(crate) fn refresh_registered(
    owner: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    revision: u64,
) -> Result<(), crate::Status> {
    let scope = REGISTRATIONS
        .lock()
        .map_err(|_| crate::Status::Internal)?
        .values()
        .find(|scope| {
            scope.owner == owner && scope.binding == writer && scope.token.handle == session
        })
        .cloned()
        .ok_or(crate::Status::InvalidHandle)?;
    let mut request = scope.request();
    request.epoch = epoch;
    let policy = crate::api::BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: 0,
    };
    scope.refresh(&request, &policy, revision)
}

pub(super) fn clear(owner: u64, source: Option<u64>) {
    crate::attachment_stage_store::lifecycle(|| {
        let mut registrations = REGISTRATIONS
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        registrations.retain(|_, scope| {
            let keep = scope.owner != owner || source.is_some_and(|source| scope.source != source);
            if !keep {
                crate::attachment_stage_store::clear_registration(scope.binding, scope.id);
            }
            keep
        });
    });
    retire_restores(|scope| {
        scope.owner == owner && source.is_none_or(|source| scope.source == source)
    });
}

pub(crate) fn save_from_request(
    request: &crate::api::BridgeSafeSaveRequest,
    policy: &crate::api::BridgeSafeSavePolicy,
    revision: u64,
) -> Result<vault_application::save::SaveStatus, crate::Status> {
    crate::safe_save_flow::validate_backup_retention(policy.retention_limit)?;
    let scope = registered(request)?;
    let id = crate::windows_recovery::recovery_id_for_checked_path(&scope.path)?;
    let recovery = vault_storage::windows_recovery::RecoveryDirectory {
        directory: &scope.recovery_root,
        id,
    };
    let (state, _) = scope.save(
        request,
        policy,
        revision,
        |flow, encrypted| {
            scope.backup(
                flow,
                policy,
                vault_application::backup::BackupKind::Automatic,
                id,
                encrypted,
            )
        },
        || {
            vault_application::save::RecoveryBlob::read(&recovery, &id.file_name())
                .map(|(draft, _)| draft)
                .map_err(crate::recovery_inspection::storage_status)
        },
    )?;
    Ok(state)
}

fn restore_source_witness(
    host: &vault_application::CoreHost,
    source: u64,
) -> Result<(u64, u64), crate::Status> {
    let state = host.host_snapshot()?;
    let selected = state
        .sources
        .iter()
        .find(|entry| entry.handle == source)
        .ok_or(crate::Status::StaleEpoch)?;
    Ok((state.generation, selected.epoch))
}

struct RestoreRegistration {
    id: u64,
    pending: Pending<()>,
    active: AtomicBool,
    operation: std::sync::Mutex<()>,
    editing: std::sync::Mutex<Option<crate::api::BridgeEditingAuthorization>>,
    witness: (u64, u64),
    owner: u64,
    source: u64,
    path: std::path::PathBuf,
    recovery_root: std::path::PathBuf,
    app_data: std::path::PathBuf,
    publication: std::sync::Arc<ActivePublication>,
    transaction: std::sync::Arc<dyn vault_storage::windows_transaction::WindowsTransaction>,
}

impl RestoreRegistration {
    fn keep(&self, keep: bool) -> bool {
        if !keep {
            self.active.store(false, Ordering::SeqCst);
        }
        keep
    }

    fn require_active(&self) -> Result<(), crate::Status> {
        if self.active.load(Ordering::SeqCst) {
            Ok(())
        } else {
            Err(crate::Status::StaleEpoch)
        }
    }
}

static RESTORES: std::sync::Mutex<
    std::collections::BTreeMap<u64, std::sync::Arc<RestoreRegistration>>,
> = std::sync::Mutex::new(std::collections::BTreeMap::new());

pub(crate) fn register_restore(
    owner: u64,
    source: u64,
    path: std::path::PathBuf,
    recovery_root: std::path::PathBuf,
    app_data: std::path::PathBuf,
    publication: std::sync::Arc<ActivePublication>,
    transaction: std::sync::Arc<dyn vault_storage::windows_transaction::WindowsTransaction>,
) -> Result<u64, crate::Status> {
    let host = crate::hosts().get(owner)?;
    let witness = restore_source_witness(&host, source)?;
    open_registered_path(owner, source, &path)?;
    let id = vault_application::allocate_handle()?;
    let mut restores = RESTORES.lock().map_err(|_| crate::Status::Internal)?;
    restores.insert(
        id,
        std::sync::Arc::new(RestoreRegistration {
            id,
            pending: Pending::default(),
            active: AtomicBool::new(true),
            operation: Default::default(),
            editing: Default::default(),
            witness,
            owner,
            source,
            path,
            recovery_root,
            app_data,
            publication,
            transaction,
        }),
    );
    drop(restores);
    let current = crate::hosts()
        .get(owner)
        .ok()
        .and_then(|current| restore_source_witness(&current, source).ok());
    if current != Some(witness) {
        if let Some(scope) = RESTORES.lock().map_err(|_| crate::Status::Internal)?.remove(&id) {
            scope.keep(false);
        }
        return Err(crate::Status::StaleEpoch);
    }
    Ok(id)
}

pub(crate) fn restore_from_request(
    owner: u64,
    source: u64,
    registration: u64,
    password: &str,
) -> Result<crate::api::BridgeRecoveryUnlock, crate::Status> {
    let scope = RESTORES
        .lock()
        .map_err(|_| crate::Status::Internal)?
        .get(&registration)
        .filter(|scope| scope.owner == owner && scope.source == source)
        .cloned()
        .ok_or(crate::Status::InvalidHandle)?;
    let _operation = scope.operation.try_lock().map_err(|_| crate::Status::Conflict)?;
    if scope.editing.lock().map_err(|_| crate::Status::Internal)?.is_some()
        || scope.pending.contains(|_| true)?
    {
        return Err(crate::Status::Conflict);
    }
    let host = crate::hosts().get(owner)?;
    if restore_source_witness(&host, source)? != scope.witness {
        return Err(crate::Status::StaleEpoch);
    }
    unlock_selected_recovery(
        &scope,
        &host,
        vault_application::UnlockCredentials {
            password: Some(password),
            keyfile: None,
        },
        |token, writer, witness| {
            let authority = host.save_status(writer)?.authority;
            let receipt = crate::api::BridgeRecoveryUnlock {
                host: owner,
                source,
                session_handle: token.handle,
                epoch: token.epoch,
                vault_name: host.vault_name(token)?,
                writer,
                authority,
                registration,
            };
            scope.pending.publish(
                &host,
                Identity { token, writer, authority },
                writer,
                witness,
                (),
                |_| scope.require_active(),
            )?;
            Ok(receipt)
        },
    )
}

pub(crate) fn claim_restore(value: &crate::api::BridgeRecoveryUnlock) -> Result<(), crate::Status> {
    use crate::Status;
    let host = crate::hosts().get(value.host)?;
    let token = vault_application::SessionToken {
        handle: value.session_handle,
        epoch: value.epoch,
    };
    let scope = RESTORES
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&value.registration)
        .filter(|scope| scope.owner == value.host && scope.source == value.source)
        .cloned()
        .ok_or(Status::StaleEpoch)?;
    let _operation = scope.operation.try_lock().map_err(|_| Status::Conflict)?;
    let identity = Identity { token, writer: value.writer, authority: value.authority };
    let receipt = scope.pending.claim(&host, identity, |_| scope.require_active())?;
    scope.keep(false);
    let result = (|| {
        RESTORES.lock().map_err(|_| Status::Internal)?.remove(&value.registration);
        register_claimed_writer(&scope, &host, token, receipt.binding, identity.authority, false)
    })();
    if result.is_err() {
        let _ = recovery_receipt::discard(&host, token, receipt.binding);
    }
    result
}

pub(crate) fn abandon_restore(
    owner: u64,
    session: u64,
    epoch: u64,
    writer: u64,
) -> Result<(), crate::Status> {
    use crate::Status;
    let host = crate::hosts().get(owner)?;
    let token = vault_application::SessionToken {
        handle: session,
        epoch,
    };
    let receipt = {
        let mut restores = RESTORES.lock().map_err(|_| Status::Internal)?;
        let id = restores.iter().find_map(|(&id, scope)| {
            (scope.owner == owner && scope.pending.contains(|value| {
                value.token == token && value.writer == writer
            }).ok() == Some(true)).then_some(id)
        }).ok_or(Status::InvalidHandle)?;
        let scope = restores.remove(&id).ok_or(Status::InvalidHandle)?;
        scope.keep(false);
        scope.pending.withdraw().ok_or(Status::InvalidHandle)?
    };
    recovery_receipt::discard(&host, receipt.identity.token, receipt.binding)
}

pub(crate) fn clear_session(owner: u64, token: vault_application::SessionToken) {
    crate::attachment_stage_store::lifecycle(|| {
        crate::attachment_stage_store::clear_session(owner, token.handle)
    });
    REGISTRATIONS
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .retain(|_, scope| scope.owner != owner || scope.token != token);
    retire_restores(|scope| {
        if scope.owner != owner {
            return false;
        }
        let pending = scope.pending.contains(|value| value.token == token).unwrap_or(false);
        let editing = scope
            .editing
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        pending || editing.as_ref().is_some_and(|value| {
            value.session_handle == token.handle && value.epoch == token.epoch
        })
    });
}

fn retire_restores(matches: impl Fn(&RestoreRegistration) -> bool) {
    let removed = {
        let mut restores = RESTORES.lock().unwrap_or_else(|error| error.into_inner());
        let ids: Vec<_> = restores.iter()
            .filter_map(|(&id, scope)| matches(scope).then_some(id))
            .collect();
        ids.into_iter().filter_map(|id| remove_restore(&mut restores, id)).collect::<Vec<_>>()
    };
    for scope in removed {
        let _ = withdraw_restore(&scope);
    }
}

fn remove_restore(
    restores: &mut std::collections::BTreeMap<u64, std::sync::Arc<RestoreRegistration>>,
    id: u64,
) -> Option<std::sync::Arc<RestoreRegistration>> {
    restores.get(&id)?.keep(false);
    restores.remove(&id)
}

#[cfg(feature = "windows-local-write")]
pub(crate) fn close_restore_registration(owner: u64, id: u64) -> Result<(), crate::Status> {
    use crate::Status;
    let scope = {
        let mut restores = RESTORES.lock().map_err(|_| Status::Internal)?;
        if restores.get(&id).is_none_or(|scope| scope.owner != owner) {
            return Err(Status::InvalidHandle);
        }
        remove_restore(&mut restores, id).ok_or(Status::InvalidHandle)?
    };
    withdraw_restore(&scope)
}

fn withdraw_restore(scope: &RestoreRegistration) -> Result<(), crate::Status> {
    use crate::Status;
    let pending = scope.pending.withdraw();
    let editing = scope
        .editing
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .take();
    if pending.is_none() && editing.is_none() {
        return Ok(());
    }
    let host = crate::hosts().get(scope.owner)?;
    let restore_result = pending.map_or(Ok(()), |receipt| {
        recovery_receipt::discard(&host, receipt.identity.token, receipt.binding)
    });
    let editing_result = editing.map_or(Ok(()), |receipt| {
        let token = vault_application::SessionToken {
            handle: receipt.session_handle,
            epoch: receipt.epoch,
        };
        match host.abandon_editing_authorization(
            receipt.writer,
            token,
            receipt.authority,
            receipt.reused_writer,
        ) {
            Ok(_) | Err(vault_domain::CoreError::InvalidHandle | vault_domain::CoreError::StaleEpoch) => Ok(()),
            Err(error) => Err(Status::from(error)),
        }
    });
    restore_result.and(editing_result)
}

fn query_writer<T>(
    request: &crate::api::BridgeSafeSaveRequest,
    read: impl FnOnce(&crate::safe_save_flow::SaveFlow<'_>) -> Result<T, crate::Status>,
) -> Result<T, crate::Status> {
    let scope = registered(request)?;
    let host = crate::hosts().get(request.host_handle)?;
    let revision = host.session_revision(scope.token)?;
    let policy = crate::api::BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: 0,
    };
    scope.with_flow(request, &policy, revision, |flow| {
        let value = read(flow)?;
        let witness = check_save_source(flow, &host, scope.source)?;
        host.check_editing_authorization_live(witness)?;
        Ok(value)
    })
}

pub(crate) fn query_save_state(
    request: &crate::api::BridgeSafeSaveRequest,
) -> Result<vault_application::save::SaveStatus, crate::Status> {
    query_writer(request, |flow| Ok(flow.host.save_status(flow.binding)?))
}

pub(crate) fn query_structural_history(
    request: &crate::api::BridgeSafeSaveRequest,
) -> Result<vault_application::save::StructuralHistoryState, crate::Status> {
    query_writer(request, |flow| {
        Ok(flow
            .host
            .structural_history_state(flow.token, flow.binding)?)
    })
}

pub(crate) struct DocumentScopes<'a> {
    request: &'a crate::api::BridgeSafeSaveRequest,
    scope: &'a std::sync::Arc<SaveRegistration>,
}

pub(crate) fn with_mutation_session<T>(
    request: &crate::api::BridgeSafeSaveRequest,
    revision: u64,
    action: impl FnOnce(
        &crate::safe_save_flow::SaveFlow<'_>,
        DocumentScopes<'_>,
    ) -> Result<T, crate::Status>,
) -> Result<T, crate::Status> {
    let scope = registered(request)?;
    let policy = crate::api::BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: 0,
    };
    scope.with_flow(request, &policy, revision, |flow| {
        action(
            flow,
            DocumentScopes {
                request,
                scope: &scope,
            },
        )
    })
}

impl DocumentScopes<'_> {
    pub(crate) fn check_live(&self, revision: u64) -> Result<(), crate::Status> {
        if !std::sync::Arc::ptr_eq(self.scope, &registered(self.request)?) {
            return Err(crate::Status::StaleEpoch);
        }
        let policy = crate::api::BridgeSafeSavePolicy {
            automatic_enabled: false,
            retention_limit: 0,
        };
        self.scope
            .with_flow(self.request, &policy, revision, |flow| {
                let witness = check_save_source(flow, flow.host, self.scope.source)?;
                flow.host.check_editing_authorization_live(witness)?;
                Ok(())
            })
    }

    pub(crate) fn with_resources<T: Send>(
        &self,
        flow: &crate::safe_save_flow::SaveFlow<'_>,
        retention: Option<u32>,
        action: impl FnOnce(
            crate::mutation_admission::MutationResources<'_>,
        ) -> Result<T, crate::Status>
        + Send,
    ) -> Result<T, crate::Status> {
        use crate::Status;
        let observed = observe_selected_transaction(
            self.scope.owner,
            self.scope.source,
            &self.scope.path,
            self.scope.transaction.as_ref(),
        )
        .map_err(crate::recovery_inspection::storage_status)?;
        let id = crate::windows_recovery::recovery_id_for_checked_path(&self.scope.path)?;
        let store = vault_storage::windows_recovery::WindowsRecoveryStore {
            directory: &self.scope.recovery_root,
        };
        let tracked = MutationRecoveryStore {
            inner: &store,
            error: Default::default(),
        };
        action(crate::mutation_admission::MutationResources {
            observed,
            id,
            recovery: &tracked,
            storage_error: &|failure| {
                use vault_application::storage::StorageError;
                match tracked.error.lock().ok().and_then(|error| *error) {
                    Some(StorageError::ResourceLimit) => Status::ResourceLimit,
                    Some(StorageError::Conflict) => Status::Conflict,
                    Some(_) => Status::RecoveryRequired,
                    None => Status::from(failure),
                }
            },
            backup: &|bytes| {
                crate::windows_backup_port::ensure(
                    &self.scope.app_data,
                    flow,
                    retention.ok_or(Status::InvalidArgument)? as usize,
                    vault_application::backup::BackupKind::HighRisk,
                    id,
                    bytes,
                )
            },
        })
    }
}

struct MutationRecoveryStore<'a> {
    inner: &'a dyn vault_application::save::RecoveryStore,
    error: std::sync::Mutex<Option<vault_application::storage::StorageError>>,
}

impl vault_application::save::RecoveryStore for MutationRecoveryStore<'_> {
    fn persist(
        &self,
        draft: vault_application::save::RecoveryDraft<'_>,
        publication: &vault_application::save::RecoveryPublication<'_>,
    ) -> Result<(), vault_application::storage::StorageError> {
        self.inner
            .persist(draft, publication)
            .inspect_err(|failure| {
                *self.error.lock().unwrap_or_else(|error| error.into_inner()) = Some(*failure);
            })
    }
}

fn register_claimed_writer(
    scope: &RestoreRegistration,
    host: &vault_application::CoreHost,
    token: vault_application::SessionToken,
    binding: u64,
    authority: u64,
    replace: bool,
) -> Result<(), crate::Status> {
    let state = host.save_status(binding)?;
    let flow = crate::safe_save_flow::SaveFlow {
        host,
        token,
        binding,
        authority,
        revision: state.revision,
        initially_clean: state.is_clean_at(state.revision),
        automatic_backup: false,
    };
    let writer = SaveRegistration::new(
        scope.owner,
        scope.path.clone(),
        scope.transaction.clone(),
        scope.publication.clone(),
        scope.source,
        scope.app_data.clone(),
        scope.recovery_root.clone(),
        &flow,
    )?;
    register_writer(writer, replace).map(|_| ())
}

pub(crate) fn authorize_editing(
    owner: u64,
    source: u64,
    registration: u64,
    token: vault_application::SessionToken,
    revision: u64,
    previous: Option<(u64, u64)>,
) -> Result<crate::api::BridgeEditingAuthorization, crate::Status> {
    use crate::Status;
    let scope = RESTORES
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&registration)
        .filter(|scope| scope.owner == owner && scope.source == source)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    let _operation = scope.operation.try_lock().map_err(|_| Status::Conflict)?;
    if scope.pending.contains(|_| true)? {
        return Err(Status::Conflict);
    }
    let host = crate::hosts().get(owner)?;
    if restore_source_witness(&host, source)? != scope.witness {
        return Err(Status::StaleEpoch);
    }
    let (writer, state, source_epoch) = if let Some((writer, authority)) = previous {
        let (generation, source_epoch) = scope.witness;
        let witness = host.prepare_editing_authorization(
            token,
            source,
            source_epoch,
            generation,
            revision,
            Some((writer, authority)),
        )?;
        let attempt = host.save_status(writer)?.attempt;
        let (observed, witness, attributes) = if let Some(attempt) = attempt {
            let file = open_registered_path(owner, source, &scope.path)?;
            let stamp = super::document_stamp(&file).ok_or(Status::Conflict)?;
            let file_stamp = transaction_file_stamp(&file)
                .map_err(crate::recovery_inspection::storage_status)?;
            let name = scope
                .path
                .file_name()
                .and_then(|name| name.to_str())
                .ok_or(Status::InvalidArgument)?;
            let _guard = scope
                .publication
                .begin_with(PublicationAuthority::Cleanup(
                    host.clone(),
                    witness,
                    registration,
                ))
                .map_err(crate::recovery_inspection::storage_status)?;
            scope
                .transaction
                .recover(name)
                .map_err(crate::recovery_inspection::storage_status)?;
            let observed = scope
                .transaction
                .read_selected_snapshot(&scope.path, &file_stamp, false)
                .map_err(crate::recovery_inspection::storage_status)?;
            // Use the same lock order as initial document adoption.
            let mut paths = super::SELECTED_PATHS.lock().map_err(|_| Status::Internal)?;
            let selected = paths
                .get_mut(&(owner, source))
                .ok_or(Status::InvalidHandle)?;
            if selected.path != scope.path {
                return Err(Status::Conflict);
            }
            let witness = host
                .reconcile_editing_authorization(witness, writer, attempt, &observed)?
                .witness;
            selected.stamp = Some(stamp);
            (observed, witness, None)
        } else {
            let file = open_registered_path(owner, source, &scope.path)?;
            let current = super::document_stamp(&file).ok_or(Status::Conflict)?;
            let previous = super::SELECTED_PATHS
                .lock()
                .map_err(|_| Status::Internal)?
                .get(&(owner, source))
                .filter(|selected| selected.path == scope.path)
                .and_then(|selected| selected.stamp)
                .filter(|stamp| stamp.identity == current.identity)
                .ok_or(Status::Conflict)?;
            let file_stamp = transaction_file_stamp(&file)
                .map_err(crate::recovery_inspection::storage_status)?;
            let observed = scope
                .transaction
                .read_selected_snapshot(&scope.path, &file_stamp, false)
                .map_err(crate::recovery_inspection::storage_status)?;
            (observed, witness, Some((previous, current)))
        };
        host.revoke_editing_authorization(witness)?;
        crate::attachment_stage_store::lifecycle(|| {
            let registrations = REGISTRATIONS.lock().map_err(|_| Status::Internal)?;
            for registered in registrations.values().filter(|scope| {
                scope.owner == owner && scope.token == token && scope.binding == writer
            }) {
                crate::attachment_stage_store::clear_registration(writer, registered.id);
            }
            Ok::<(), Status>(())
        })?;
        let refreshed = if let Some((previous, current)) = attributes {
            // Publish a metadata-only stamp change only after Core has
            // reconciled the exact retained ciphertext and session revision.
            let mut paths = super::SELECTED_PATHS.lock().map_err(|_| Status::Internal)?;
            let selected = paths
                .get_mut(&(owner, source))
                .filter(|selected| selected.path == scope.path && selected.stamp == Some(previous))
                .ok_or(Status::Conflict)?;
            let refreshed =
                host.reauthorize_editing_authorization(witness, writer, token, &observed)?;
            selected.stamp = Some(current);
            refreshed
        } else {
            host.reauthorize_editing_authorization(witness, writer, token, &observed)?
        };
        (writer, refreshed.status, refreshed.witness.source_epoch())
    } else {
        if revision != 0 {
            return Err(Status::Conflict);
        }
        let (writer, _) = bind_selected_editing(
            owner,
            token,
            source,
            &scope.path,
            scope.transaction.as_ref(),
            Some((&scope.publication, registration)),
        )?;
        (writer, host.save_status(writer)?, scope.witness.1)
    };
    let result = (|| {
        let receipt = crate::api::BridgeEditingAuthorization {
            host: owner,
            source,
            registration,
            session_handle: token.handle,
            epoch: token.epoch,
            writer,
            authority: state.authority,
            revision: state.revision,
            saved_revision: state.saved_revision,
            source_epoch,
            reused_writer: previous.is_some(),
        };
        let restores = RESTORES.lock().map_err(|_| Status::Internal)?;
        if !restores
            .get(&registration)
            .is_some_and(|current| std::sync::Arc::ptr_eq(current, &scope))
        {
            return Err(Status::StaleEpoch);
        }
        let mut editing = scope.editing.lock().map_err(|_| Status::Internal)?;
        if editing.is_some() {
            return Err(Status::Conflict);
        }
        *editing = Some(receipt.clone());
        Ok(receipt)
    })();
    if result.is_err() {
        let _ =
            host.abandon_editing_authorization(writer, token, state.authority, previous.is_some());
    }
    result
}

pub(crate) fn confirm_editing(
    owner: u64,
    source: u64,
    registration: u64,
    token: vault_application::SessionToken,
    writer: u64,
    authority: u64,
    claim: bool,
) -> Result<(), crate::Status> {
    use crate::Status;
    let host = crate::hosts().get(owner)?;
    host.session_revision(token)?;
    if host.save_status(writer)?.authority != authority {
        return Err(Status::StaleEpoch);
    }
    let mut restores = RESTORES.lock().map_err(|_| Status::Internal)?;
    let scope = restores
        .get(&registration)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    let _operation = scope.operation.try_lock().map_err(|_| Status::Conflict)?;
    let editing = scope.editing.lock().map_err(|_| Status::Internal)?;
    if !editing.as_ref().is_some_and(|value| {
        value.host == owner
            && value.source == source
            && value.session_handle == token.handle
            && value.epoch == token.epoch
            && value.writer == writer
            && value.authority == authority
    }) {
        return Err(Status::StaleEpoch);
    }
    if !claim {
        return Ok(());
    }
    let reused = editing.as_ref().is_some_and(|value| value.reused_writer);
    drop(editing);
    scope.keep(false);
    restores.remove(&registration);
    drop(restores);
    let result = register_claimed_writer(&scope, &host, token, writer, authority, reused);
    if result.is_err() {
        let _ = host.abandon_editing_authorization(writer, token, authority, reused);
    }
    result
}

pub(crate) fn abandon_editing(
    owner: u64,
    token: vault_application::SessionToken,
    writer: u64,
    authority: u64,
    reused: bool,
) -> Result<(), crate::Status> {
    use crate::Status;
    let host = crate::hosts().get(owner)?;
    host.session_revision(token)?;
    if host.save_status(writer)?.authority != authority {
        return Err(Status::StaleEpoch);
    }
    let registered = REGISTRATIONS
        .lock()
        .map_err(|_| Status::Internal)?
        .values()
        .any(|scope| {
            scope.owner == owner
                && scope.token == token
                && scope.binding == writer
                && scope.authority == authority
        });
    let pending = RESTORES
        .lock()
        .map_err(|_| Status::Internal)?
        .values()
        .any(|scope| {
            scope.editing.lock().ok().is_some_and(|editing| {
                editing.as_ref().is_some_and(|receipt| {
                    receipt.host == owner
                        && receipt.session_handle == token.handle
                        && receipt.epoch == token.epoch
                        && receipt.writer == writer
                        && receipt.authority == authority
                })
            })
        });
    if !registered && !pending {
        return Err(Status::InvalidHandle);
    }
    host.abandon_editing_authorization(writer, token, authority, reused)?;
    if reused {
        // Keep the OS registration's binding identity for another grant. Core
        // has revoked it, and only an exact new receipt can replace it.
        crate::attachment_stage_store::lifecycle(|| {
            let registrations = REGISTRATIONS.lock().map_err(|_| Status::Internal)?;
            for scope in registrations.values().filter(|scope| {
                scope.owner == owner
                    && scope.token == token
                    && scope.binding == writer
                    && scope.authority == authority
            }) {
                crate::attachment_stage_store::clear_registration(writer, scope.id);
            }
            Ok::<(), Status>(())
        })?;
        let mut restores = RESTORES.lock().map_err(|_| Status::Internal)?;
        restores.retain(|_, scope| {
            scope.keep(!scope
                .editing
                .lock()
                .unwrap_or_else(|error| error.into_inner())
                .as_ref()
                .is_some_and(|receipt| {
                    receipt.host == owner
                        && receipt.session_handle == token.handle
                        && receipt.epoch == token.epoch
                        && receipt.writer == writer
                        && receipt.authority == authority
                }))
        });
    } else {
        clear_session(owner, token);
    }
    Ok(())
}

pub(crate) fn validate_attachment_request(
    request: &crate::api::BridgeSafeSaveRequest,
) -> Result<(), crate::Status> {
    let scope = registered(request)?;
    let policy = crate::api::BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: 0,
    };
    let revision = crate::hosts()
        .get(scope.owner)?
        .session_revision(scope.token)?;
    scope.with_flow(request, &policy, revision, |flow| {
        let witness = check_save_source(flow, flow.host, scope.source)?;
        flow.host.check_editing_authorization_live(witness)?;
        Ok(())
    })
}
