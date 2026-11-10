use super::*;
/// # Safety
/// Ordinary bounded borrowed credentials and synchronous recovery scope. No
/// password or keyfile retained after return; a key-equivalent digest remains
/// only inside the unlocked Rust model. ABI and scope layout remain unchanged.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_change_credentials(
    owner: u64,
    context_handle: u64,
    recovery: KlLocalScope,
    revision: u64,
    password: *const u8,
    password_len: usize,
    keyfile: *const u8,
    keyfile_len: usize,
    flags: u32,
) -> u32 {
    guard(|| unsafe {
        let c = context(owner, context_handle)?;
        validate_unlock_credential_flags(flags, password, password_len, keyfile, keyfile_len)?;
        let credentials =
            read_unlock_credentials(flags, password, password_len, keyfile, keyfile_len)?;
        change_credentials_scoped(&c, recovery, credentials, revision).map(|_| ())
    })
}

// The legacy C ABI and typed pure-password path share durable candidate
// acceptance, key replacement, epoch fencing and exact accepted metadata.
pub(super) unsafe fn change_credentials_scoped(
    c: &Context,
    recovery: KlLocalScope,
    credentials: UnlockCredentials<'_>,
    revision: u64,
) -> Result<SaveStatus, Status> {
    let (fd, fence) = unsafe { scope(recovery)? };
    let store = c.recovery.bind(fd, &fence).map_err(storage)?;
    let tracked = Tracked {
        inner: &store,
        error: AtomicU32::new(0),
    };
    let plan = c
        .host
        .change_credentials_recoverable(c.token, c.binding, credentials, revision, c.id, &tracked)
        .map_err(|error| match tracked.error.load(Ordering::Relaxed) {
            0 => fence.error(error.into()),
            9 => Status::ResourceLimit,
            10 => Status::Conflict,
            _ => fence.error(Status::RecoveryRequired),
        })?;
    c.host
        .save_cancel_prepared_status(plan.ticket)
        .map_err(Status::from)
}
