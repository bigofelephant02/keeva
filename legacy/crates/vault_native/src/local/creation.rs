//! New-vault request handles capture cancellation/generation before dispatch.
use super::*;
use vault_application::creation::{CreationError, NewVaultTicket};
struct Request {
    owner: u64,
    host: Arc<CoreHost>,
    ticket: NewVaultTicket,
}
static REQUESTS: Mutex<BTreeMap<u64, Arc<Request>>> = Mutex::new(BTreeMap::new());
pub(super) fn drain() {
    REQUESTS.lock().unwrap_or_else(|e| e.into_inner()).clear();
}
pub(super) fn remove_host(owner: u64) {
    REQUESTS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .retain(|_, r| r.owner != owner);
}
fn request(owner: u64, handle: u64) -> Result<Arc<Request>, Status> {
    REQUESTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&handle)
        .filter(|r| r.owner == owner)
        .cloned()
        .ok_or(Status::InvalidHandle)
}
/// # Safety
/// out is writable/nonaliasing u64, cleared on error. Call before async dispatch.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_new_begin(owner: u64, out: *mut u64) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(0);
        }
        let host = host(owner)?;
        let ticket = host.new_vault_ticket().map_err(Status::from)?;
        let owner_host = hosts().get(owner).map_err(Status::from)?;
        if !Arc::ptr_eq(&owner_host, &host) {
            return Err(Status::InvalidHandle);
        }
        let mut requests = REQUESTS.lock().map_err(|_| Status::Internal)?;
        if requests.len() >= 64 {
            return Err(Status::ResourceLimit);
        }
        let id = allocate_handle().map_err(Status::from)?;
        requests.insert(
            id,
            Arc::new(Request {
                owner,
                host,
                ticket,
            }),
        );
        unsafe {
            out.write(id);
        }
        Ok(())
    })
}
/// # Safety
/// destination and credentials follow local scope contracts. Names UTF8 bounded
/// 255/4096 bytes. No secrets or encrypted candidate returned to the caller.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_new_create(
    owner: u64,
    handle: u64,
    destination: KlLocalScope,
    name: *const u8,
    name_len: usize,
    title: *const u8,
    title_len: usize,
    password: *const u8,
    password_len: usize,
    keyfile: *const u8,
    keyfile_len: usize,
    flags: u32,
) -> u32 {
    guard(|| {
        let r = request(owner, handle)?;
        let name = unsafe { text(name, name_len, 255)? };
        let title = unsafe { text(title, title_len, 4096)? };
        validate_unlock_credential_flags(flags, password, password_len, keyfile, keyfile_len)?;
        let credentials = unsafe {
            read_unlock_credentials(flags, password, password_len, keyfile, keyfile_len)?
        };
        let (fd, fence) = unsafe { scope(destination)? };
        let state =
            AuthorizedFileState::new(fd, name, &fence).map_err(|e| fence.error(storage(e)))?;
        let store = vault_storage::creation::NewVaultFile {
            state: &state,
            descriptor: fd,
            name,
            fence: &fence,
        };
        r.host
            .create_vault(
                &r.ticket,
                &vault_kdbx::NewKdbxVault,
                title,
                credentials,
                &store,
            )
            .map_err(|e| {
                fence.error(match e {
                    CreationError::Core(e) => e.into(),
                    CreationError::Storage(e) => storage(e),
                })
            })
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_new_cancel(owner: u64, handle: u64) -> u32 {
    guard(|| {
        let r = request(owner, handle)?;
        r.host.cancel_new_vault(&r.ticket).map_err(Status::from)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_new_close(owner: u64, handle: u64) -> u32 {
    guard(|| {
        let r = request(owner, handle)?;
        REQUESTS
            .lock()
            .map_err(|_| Status::Internal)?
            .remove(&handle);
        r.host.cancel_new_vault(&r.ticket).map_err(Status::from)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn request_outputs_ownership_close_and_host_shutdown_are_enforced() {
        let _gate = ABI_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
        unsafe {
            let mut handle = 99;
            assert_eq!(kl_local_new_begin(0, &mut handle), 2);
            assert_eq!(handle, 0);
            assert_eq!(kl_local_new_begin(0, std::ptr::null_mut()), 1);
            let mut owner = 0;
            let mut other = 0;
            assert_eq!(kl_host_create(&mut owner), 0);
            assert_eq!(kl_host_create(&mut other), 0);
            assert_eq!(kl_local_new_begin(owner, &mut handle), 0);
            assert_ne!(handle, 0);
            assert_eq!(kl_local_new_cancel(other, handle), 2);
            assert_eq!(kl_local_new_close(other, handle), 2);
            assert_eq!(kl_local_new_cancel(owner, handle), 0);
            assert_eq!(kl_local_new_close(owner, handle), 0);
            assert_eq!(kl_local_new_cancel(owner, handle), 2);
            assert_eq!(kl_local_new_begin(owner, &mut handle), 0);
            assert_eq!(kl_host_destroy(owner), 0);
            assert_eq!(kl_local_new_cancel(owner, handle), 2);
            handle = 99;
            assert_eq!(kl_local_new_begin(owner, &mut handle), 2);
            assert_eq!(handle, 0);
            assert_eq!(kl_host_destroy(other), 0);
        }
    }
}
