//! Explicit copy-only extension. Does not expose ciphertext or an overwrite API.
use super::*;
use vault_application::copy_upgrade::{UpgradeCopyPhase, UpgradeCopyPlan};
use vault_storage::copy_upgrade::{UpgradeCopyDestination, UpgradeCopyError};
struct CopyContext {
    owner: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    plan: UpgradeCopyPlan,
    destination: UpgradeCopyDestination,
    io: Mutex<()>,
}
static COPIES: Mutex<BTreeMap<u64, Arc<CopyContext>>> = Mutex::new(BTreeMap::new());
pub(super) fn drain() {
    COPIES.lock().unwrap_or_else(|e| e.into_inner()).clear();
}
pub(super) fn remove_host(owner: u64) {
    COPIES
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .retain(|_, c| c.owner != owner);
}
fn get(owner: u64, handle: u64) -> Result<Arc<CopyContext>, Status> {
    COPIES
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&handle)
        .filter(|c| c.owner == owner)
        .cloned()
        .ok_or(Status::InvalidHandle)
}
fn failure(error: UpgradeCopyError) -> Status {
    match error {
        UpgradeCopyError::Core(e) => e.into(),
        UpgradeCopyError::Storage(e) => storage(e),
    }
}
fn copy_phase(phase: UpgradeCopyPhase) -> u32 {
    match phase {
        UpgradeCopyPhase::Prepared => 0,
        UpgradeCopyPhase::Creating => 1,
        UpgradeCopyPhase::Reconciling => 2,
        UpgradeCopyPhase::NeedsReconciliation => 3,
        UpgradeCopyPhase::Created => 4,
    }
}
/// # Safety
/// Borrowed scopes/credentials follow local extension contracts. Output is
/// nonaliasing writable u64 and is cleared on every failure after validation.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_copy_prepare(
    owner: u64,
    source: u64,
    destination: KlLocalScope,
    name: *const u8,
    name_len: usize,
    password: *const u8,
    password_len: usize,
    keyfile: *const u8,
    keyfile_len: usize,
    flags: u32,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(0);
        }
        let host = host(owner)?;
        let name = unsafe { text(name, name_len, 255)? };
        let credentials =
            unsafe { credentials(password, password_len, keyfile, keyfile_len, flags)? };
        let (fd, fence) = unsafe { scope(destination)? };
        let destination =
            UpgradeCopyDestination::new(fd, name, &fence).map_err(|e| fence.error(failure(e)))?;
        let token = host
            .unlock_source(&vault_kdbx::UpgradeCopyCodec, source, credentials)
            .map_err(Status::from)?;
        let result = (|| {
            let plan = host.prepare_upgrade_copy(token).map_err(Status::from)?;
            fence.check().map_err(|_| Status::StaleEpoch)?;
            hosts()
                .with_current(owner, &host, || {
                    let mut copies = COPIES.lock().map_err(|_| Status::Internal)?;
                    if copies.len() >= 16 {
                        return Err(Status::ResourceLimit);
                    }
                    // All callbacks have completed. Check lifecycle immediately before
                    // registration; subsequent lock/close also invalidates every fence.
                    host.upgrade_copy_candidate(&plan).map_err(Status::from)?;
                    let handle = allocate_handle().map_err(Status::from)?;
                    copies.insert(
                        handle,
                        Arc::new(CopyContext {
                            owner,
                            host: host.clone(),
                            token,
                            plan,
                            destination,
                            io: Mutex::new(()),
                        }),
                    );
                    unsafe {
                        out.write(handle);
                    }
                    Ok(())
                })
                .map_err(Status::from)?
        })();
        if result.is_err() {
            let _ = host.close(token.handle);
        }
        result
    })
}
/// # Safety
/// Synchronous complete destination lease, no callback retention/reentry.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_copy_create(owner: u64, handle: u64, destination: KlLocalScope) -> u32 {
    operate(owner, handle, destination, false)
}
/// # Safety
/// Explicit user-directed same-destination reconciliation under a fresh scope.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_copy_reconcile(
    owner: u64,
    handle: u64,
    destination: KlLocalScope,
) -> u32 {
    operate(owner, handle, destination, true)
}
fn operate(owner: u64, handle: u64, scope_value: KlLocalScope, reconcile: bool) -> u32 {
    guard(|| {
        let c = get(owner, handle)?;
        let _io = c.io.try_lock().map_err(|_| Status::Conflict)?;
        let (fd, fence) = unsafe { scope(scope_value)? };
        let result = if reconcile {
            c.destination.reconcile(&c.host, &c.plan, fd, &fence)
        } else {
            c.destination.create(&c.host, &c.plan, fd, &fence)
        };
        result.map(|_| ()).map_err(|e| fence.error(failure(e)))
    })
}
/// # Safety
/// Output is writable, nonaliasing u32; zeroed even when context is invalid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_copy_state(owner: u64, handle: u64, out: *mut u32) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(0);
        }
        let c = get(owner, handle)?;
        let phase = c.host.upgrade_copy_phase(&c.plan).map_err(Status::from)?;
        unsafe {
            out.write(copy_phase(phase));
        }
        Ok(())
    })
}
/// Called after an accessor failure or capability revocation, including after
/// inner success. No IO gate/Core session is needed to preserve uncertainty.
#[unsafe(no_mangle)]
pub extern "C" fn kl_copy_scope_failed(owner: u64, handle: u64) -> u32 {
    guard(|| {
        let c = get(owner, handle)?;
        c.destination.accessor_failed(&c.plan).map_err(failure)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_copy_close(owner: u64, handle: u64) -> u32 {
    guard(|| {
        let c = get(owner, handle)?;
        COPIES.lock().map_err(|_| Status::Internal)?.remove(&handle);
        // Does not wait for bulk IO; in-flight Arc owners retain only their own
        // quota. Core token closure prevents all subsequent namespace actions.
        c.host.close(c.token.handle).map_err(Status::from)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn copy_outputs_are_cleared_and_invalid_contexts_never_acquire_scopes() {
        let mut output = 91u64;
        let mut phase = 91u32;
        let scope = KlLocalScope {
            descriptor: -1,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: None,
                publish: None,
                io_denied: None,
            },
        };
        unsafe {
            assert_ne!(
                kl_copy_prepare(
                    0,
                    0,
                    scope,
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    0,
                    &mut output
                ),
                0
            );
            assert_eq!(output, 0);
            assert_ne!(kl_copy_state(0, 0, &mut phase), 0);
            assert_eq!(phase, 0);
            assert_ne!(kl_copy_state(0, 0, std::ptr::null_mut()), 0);
            assert_ne!(kl_copy_create(0, 0, scope), 0);
            assert_ne!(kl_copy_reconcile(0, 0, scope), 0);
        }
        assert_ne!(kl_copy_close(0, 0), 0);
        assert_ne!(kl_copy_scope_failed(0, 0), 0);
        assert_eq!(kl_copy_abi_version(), 1);
    }
}
