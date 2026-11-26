//! Bind the selected file, recovery directory and optional backup directory
//! for the duration of one synchronous mutation.
use super::*;
use crate::{
    api::BridgeSafeSaveRequest, mutation_admission::MutationResources, safe_save_flow::SaveFlow,
};

pub(crate) struct FileScopes<'a> {
    registration: &'a Registration,
    context: &'a Context,
}

pub(crate) fn with_mutation_session<T>(
    request: &BridgeSafeSaveRequest,
    revision: u64,
    action: impl FnOnce(&SaveFlow<'_>, FileScopes<'_>) -> Result<T, Status>,
) -> Result<T, Status> {
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    let flow = SaveFlow {
        host: &c.host,
        token: c.token,
        binding: c.binding,
        authority: r.authority,
        revision,
        initially_clean: false,
        automatic_backup: false,
    };
    action(
        &flow,
        FileScopes {
            registration: &r,
            context: &c,
        },
    )
}

impl FileScopes<'_> {
    pub(crate) fn check_live(&self, revision: u64) -> Result<(), Status> {
        let c = validate(self.registration)?;
        if c.host.session_revision(c.token)? != revision {
            return Err(Status::Conflict);
        }
        Ok(())
    }

    pub(crate) fn with_resources<T: Send>(
        &self,
        flow: &SaveFlow<'_>,
        retention: Option<u32>,
        action: impl FnOnce(MutationResources<'_>) -> Result<T, Status> + Send,
    ) -> Result<T, Status> {
        let c = self.context;
        let mask = if retention.is_some() { 7 } else { 3 };
        let mut result = None;
        invoke(self.registration, mask, true, |vault, recovery, backup| {
            let mut original = unsafe { OriginalScope::borrow(vault)? };
            original.fence.preliminary = Some((
                c.host.clone(),
                c.token,
                c.binding,
                flow.authority,
                flow.revision,
            ));
            let observed = original.read(&c.file, &c.name).map_err(storage)?;
            let (fd, fence) = unsafe { scope(recovery)? };
            let store = c.recovery.bind(fd, &fence).map_err(storage)?;
            let tracked = Tracked {
                inner: &store,
                error: AtomicU32::new(0),
            };
            result = Some(action(MutationResources {
                observed,
                id: c.id,
                recovery: &tracked,
                storage_error: &|error: vault_domain::CoreError| match tracked
                    .error
                    .load(Ordering::Relaxed)
                {
                    0 => fence.error(error.into()),
                    9 => Status::ResourceLimit,
                    10 => Status::Conflict,
                    _ => fence.error(Status::RecoveryRequired),
                },
                backup: &|bytes| {
                    let retention = retention.ok_or(Status::InvalidArgument)?;
                    let now = std::time::SystemTime::now()
                        .duration_since(std::time::UNIX_EPOCH)
                        .map_err(|_| Status::Internal)?
                        .as_secs();
                    unsafe {
                        ensure_scoped_backup(
                            backup,
                            &original.fence,
                            c.id,
                            retention as usize,
                            now,
                            vault_application::backup::BackupKind::HighRisk,
                            bytes,
                        )
                    }
                },
            })?);
            Ok(())
        })?;
        result.ok_or(Status::CommitUncertain)
    }
}
