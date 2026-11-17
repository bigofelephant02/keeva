//! Isolated synthetic harness ABI. Not a product Core/save API.
mod core;
use std::{
    collections::BTreeMap,
    ffi::c_void,
    io,
    os::fd::BorrowedFd,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU32, Ordering},
    },
};
use vault_application::storage::{
    MAX_SNAPSHOT_BYTES, StorageError, StorageProvider, StorageVersion,
};
use vault_storage::fd_fixture::{FdFixtureState, NamespaceFence, NamespaceMutation};
use vault_storage::fixture::Recovery;
const REVOKED: u32 = 10;
static STATES: Mutex<BTreeMap<u64, Arc<FdFixtureState>>> = Mutex::new(BTreeMap::new());
#[cfg(test)]
static TEST_GATE: Mutex<()> = Mutex::new(());
type Action = unsafe extern "C" fn(*mut c_void) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct Callbacks {
    context: *mut c_void,
    check: Option<unsafe extern "C" fn(*mut c_void) -> u32>,
    publish: Option<unsafe extern "C" fn(*mut c_void, Action, *mut c_void) -> u32>,
    stage: Option<unsafe extern "C" fn(*mut c_void, u32) -> u32>,
    io_denied: Option<unsafe extern "C" fn(*mut c_void)>,
}
// ABI caller guarantees callbacks are synchronous on the calling thread. Raw
// pointers never escape run. Every callback also checks its originating thread
// before touching context; moving/sharing this private fence cannot invoke a
// thread-bound callback elsewhere. StorageProvider requires Send+Sync.
struct Fence {
    callbacks: Callbacks,
    revoked: AtomicBool,
    thread: std::thread::ThreadId,
    core: Option<(
        Arc<vault_application::CoreHost>,
        vault_application::save::SaveTicket,
    )>,
    sequence: AtomicU32,
}
unsafe impl Send for Fence {}
unsafe impl Sync for Fence {}
impl Fence {
    fn same_thread(&self) -> io::Result<()> {
        if std::thread::current().id() == self.thread {
            Ok(())
        } else {
            Err(io::Error::other("cross-thread fixture callback refused"))
        }
    }
    fn status(&self, status: u32) -> io::Result<()> {
        if status == 0 {
            return Ok(());
        }
        if status == REVOKED {
            self.revoked.store(true, Ordering::Relaxed);
        }
        Err(io::Error::other("fixture authority refused"))
    }
}
struct Pending<'a> {
    mutation: Option<NamespaceMutation<'a>>,
    result: Option<io::Result<()>>,
    attempts: usize,
}
unsafe extern "C" fn execute(context: *mut c_void) -> u32 {
    // Only the synchronous publish callback receives this stack context.
    let pending = unsafe { &mut *context.cast::<Pending<'_>>() };
    pending.attempts += 1;
    let Some(mutation) = pending.mutation.take() else {
        return 1;
    };
    let result = mutation.execute();
    let status = u32::from(result.is_err());
    pending.result = Some(result);
    status
}
impl Fence {
    fn new(callbacks: Callbacks) -> Self {
        Self {
            callbacks,
            revoked: AtomicBool::new(false),
            thread: std::thread::current().id(),
            core: None,
            sequence: AtomicU32::new(0),
        }
    }
    fn publish_native(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        self.same_thread()?;
        let callback = self
            .callbacks
            .publish
            .ok_or_else(|| io::Error::other("missing fence"))?;
        let mut pending = Pending {
            mutation: Some(mutation),
            result: None,
            attempts: 0,
        };
        let status = unsafe {
            callback(
                self.callbacks.context,
                execute,
                (&mut pending as *mut Pending<'_>).cast(),
            )
        };
        // Keep the actual syscall error (e.g. AlreadyExists) rather than a
        // callback's coarse error, but never allow a refusal to become success.
        if let Some(Err(error)) = pending.result {
            return Err(error);
        }
        self.status(status)?;
        if pending.attempts != 1 {
            return Err(io::Error::other("invalid fence execution count"));
        }
        match pending.result {
            Some(Ok(())) => Ok(()),
            _ => Err(io::Error::other("fence did not execute")),
        }
    }
}
impl NamespaceFence for Fence {
    fn observe_io_error(&self, error: &io::Error) {
        if self.same_thread().is_err() {
            return;
        }
        if (error.kind() == io::ErrorKind::PermissionDenied
            || error.raw_os_error() == Some(libc::EROFS))
            && let Some(callback) = self.callbacks.io_denied
        {
            // Only latch transport metadata. Core/Native locks may be held.
            unsafe { callback(self.callbacks.context) };
        }
    }
    fn check(&self) -> io::Result<()> {
        self.same_thread()?;
        if let Some((host, ticket)) = &self.core {
            host.save_publication(*ticket, || ()).map_err(|_| {
                self.revoked.store(true, Ordering::Relaxed);
                io::Error::other("Core save revoked")
            })?;
        }
        let callback = self
            .callbacks
            .check
            .ok_or_else(|| io::Error::other("missing check"))?;
        self.status(unsafe { callback(self.callbacks.context) })
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        self.same_thread()?;
        if let Some((host, ticket)) = &self.core {
            if let Some(callback) = self.callbacks.stage {
                let stage = 0x200 + self.sequence.fetch_add(1, Ordering::Relaxed) + 1;
                self.status(unsafe { callback(self.callbacks.context, stage) })?;
            }
            host.save_publication(*ticket, || self.publish_native(mutation))
                .map_err(|_| {
                    self.revoked.store(true, Ordering::Relaxed);
                    io::Error::other("Core save revoked")
                })?
        } else {
            self.publish_native(mutation)
        }
    }
}
fn code(error: StorageError) -> u32 {
    match error {
        StorageError::InvalidLocator => 3,
        StorageError::NotFound => 4,
        StorageError::Conflict | StorageError::ExternalModification => 5,
        StorageError::ResourceLimit => 6,
        StorageError::Unavailable | StorageError::ReadOnly => 7,
        StorageError::RecoveryRequired => 8,
        StorageError::CommitUncertain => 9,
    }
}
fn boundary(body: impl FnOnce() -> Result<(), u32>) -> u32 {
    match catch_unwind(AssertUnwindSafe(body)) {
        Ok(Ok(())) => 0,
        Ok(Err(code)) => code,
        Err(_) => 255,
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn kltf_abi_version() -> u32 {
    3
}

/// # Safety
/// fd remains open/authorized synchronously; output points to writable u64.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kltf_state_new(fd: i32, output: *mut u64) -> u32 {
    if output.is_null() {
        return 1;
    }
    unsafe { output.write(0) };
    boundary(|| {
        if fd < 0 {
            return Err(1);
        }
        let state = FdFixtureState::new(unsafe { BorrowedFd::borrow_raw(fd) }).map_err(code)?;
        let mut states = STATES.lock().map_err(|_| 7u32)?;
        if states.len() >= 32 {
            return Err(6);
        }
        let handle = vault_application::allocate_handle().map_err(|_| 6u32)?;
        states.insert(handle, Arc::new(state));
        unsafe { output.write(handle) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kltf_state_close(handle: u64) -> u32 {
    boundary(|| {
        STATES
            .lock()
            .map_err(|_| 7u32)?
            .remove(&handle)
            .ok_or(2u32)?;
        Ok(())
    })
}
/// # Safety
/// All pointers and fd remain valid for the synchronous call. Callbacks obey
/// include/keeplune_fixture_bridge.h; they never retain or dispatch the thunk.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kltf_run(
    handle: u64,
    fd: i32,
    operation: u32,
    input: *const u8,
    length: usize,
    expected: u64,
    callbacks: Callbacks,
    output: *mut u64,
) -> u32 {
    if output.is_null() {
        return 1;
    }
    unsafe { output.write(0) };
    boundary(|| {
        if fd < 0
            || callbacks.check.is_none()
            || callbacks.publish.is_none()
            || length > MAX_SNAPSHOT_BYTES
            || (length != 0 && input.is_null())
            || !(1..=3).contains(&operation)
        {
            return Err(1);
        }
        let state = STATES
            .lock()
            .map_err(|_| 7u32)?
            .get(&handle)
            .cloned()
            .ok_or(2u32)?;
        let fence = Fence::new(callbacks);
        fence.check().map_err(|_| {
            if fence.revoked.load(Ordering::Relaxed) {
                REVOKED
            } else {
                7
            }
        })?;
        let provider = state
            .bind_fenced(unsafe { BorrowedFd::borrow_raw(fd) }, &fence)
            .map_err(code)?;
        let result = match operation {
            1 => provider
                .read_snapshot("vault.kdbx")
                .map(|snapshot| snapshot.version.0),
            2 => {
                let bytes = if length == 0 {
                    &[]
                } else {
                    unsafe { std::slice::from_raw_parts(input, length) }
                };
                provider
                    .commit_with_hook(
                        "vault.kdbx",
                        bytes,
                        (expected != 0).then_some(StorageVersion(expected)),
                        |stage| {
                            if let Some(callback) = callbacks.stage {
                                fence
                                    .status(unsafe { callback(callbacks.context, stage as u32) })?;
                            }
                            Ok(())
                        },
                    )
                    .map(|version| version.0)
            }
            _ => provider.recover("vault.kdbx").map(|value| match value {
                Recovery::Clean => 1,
                Recovery::Aborted => 2,
                Recovery::Published => 3,
                Recovery::RestoredBackup => 4,
            }),
        };
        // Storage uncertainty wins over revocation: a publication may exist.
        let value = result.map_err(|error| {
            if error == StorageError::CommitUncertain {
                9
            } else if fence.revoked.load(Ordering::Relaxed) {
                REVOKED
            } else {
                code(error)
            }
        })?;
        fence.check().map_err(|_| {
            if fence.revoked.load(Ordering::Relaxed) {
                REVOKED
            } else {
                7
            }
        })?;
        unsafe { output.write(value) };
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        fs::File,
        os::fd::{AsFd, AsRawFd},
    };
    use vault_storage::fixture::FixtureWorkspace;
    unsafe extern "C" fn live(_: *mut c_void) -> u32 {
        0
    }
    unsafe extern "C" fn gate(
        context: *mut c_void,
        action: Action,
        action_context: *mut c_void,
    ) -> u32 {
        let mode = unsafe { *context.cast::<u32>() };
        match mode {
            1 => 0, // invalid: success without execution
            2 => {
                let _ = unsafe { action(action_context) };
                let _ = unsafe { action(action_context) };
                0
            }
            3 => {
                let _ = unsafe { action(action_context) };
                REVOKED
            }
            4 => REVOKED,
            _ => unsafe { action(action_context) },
        }
    }
    #[test]
    fn permission_notification_is_precise_and_does_not_revoke_inline() {
        use std::sync::atomic::AtomicUsize;
        unsafe extern "C" fn denied(raw: *mut c_void) {
            unsafe { &*raw.cast::<AtomicUsize>() }.fetch_add(1, Ordering::Relaxed);
        }
        let count = AtomicUsize::new(0);
        let fence = Fence::new(Callbacks {
            context: (&count as *const AtomicUsize).cast_mut().cast(),
            check: None,
            publish: None,
            stage: None,
            io_denied: Some(denied),
        });
        for code in [libc::EACCES, libc::EPERM, libc::EROFS] {
            fence.observe_io_error(&io::Error::from_raw_os_error(code));
        }
        assert_eq!(count.load(Ordering::Relaxed), 3);
        for code in [libc::ENOENT, libc::ENOSPC, libc::EIO, libc::EBADF] {
            fence.observe_io_error(&io::Error::from_raw_os_error(code));
        }
        fence.observe_io_error(&io::Error::other("synthetic generic failure"));
        assert_eq!(count.load(Ordering::Relaxed), 3);
        assert!(!fence.revoked.load(Ordering::Relaxed));
    }

    #[test]
    fn development_abi_outputs_handles_limits_and_callback_refusals() {
        let _serial = TEST_GATE.lock().unwrap();
        assert_eq!(kltf_abi_version(), 3);
        let workspace = FixtureWorkspace::create().unwrap();
        let file = File::open(workspace.path()).unwrap();
        let fd = file.as_raw_fd();
        let mut output = 99;
        assert_eq!(unsafe { kltf_state_new(-1, &mut output) }, 1);
        assert_eq!(output, 0);
        assert_eq!(unsafe { kltf_state_new(fd, std::ptr::null_mut()) }, 1);
        let mut handles = Vec::new();
        for _ in 0..32 {
            assert_eq!(unsafe { kltf_state_new(fd, &mut output) }, 0);
            assert_ne!(output, 0);
            handles.push(output);
        }
        assert_eq!(unsafe { kltf_state_new(fd, &mut output) }, 6);
        assert_eq!(output, 0);
        for handle in handles {
            assert_eq!(kltf_state_close(handle), 0);
            assert_eq!(kltf_state_close(handle), 2);
        }
        for mode in 1u32..=4 {
            let workspace = FixtureWorkspace::create().unwrap();
            let file = File::open(workspace.path()).unwrap();
            let fd = file.as_fd().as_raw_fd();
            let mut handle = 0;
            assert_eq!(unsafe { kltf_state_new(fd, &mut handle) }, 0);
            let callbacks = Callbacks {
                context: (&mode as *const u32).cast_mut().cast(),
                check: Some(live),
                publish: Some(gate),
                stage: None,
                io_denied: None,
            };
            output = 99;
            let status = unsafe {
                kltf_run(
                    handle,
                    fd,
                    2,
                    b"synthetic".as_ptr(),
                    9,
                    0,
                    callbacks,
                    &mut output,
                )
            };
            assert_eq!(status, if mode >= 3 { REVOKED } else { 7 });
            assert_eq!(output, 0);
            assert!(!workspace.path().join("vault.kdbx").exists());
            let good_mode = 0u32;
            let good = Callbacks {
                context: (&good_mode as *const u32).cast_mut().cast(),
                ..callbacks
            };
            assert_eq!(
                unsafe { kltf_run(handle, fd, 3, std::ptr::null(), 0, 0, good, &mut output) },
                0
            );
            assert_eq!(output, 2);
            output = 99;
            assert_eq!(
                unsafe { kltf_run(handle, fd, 2, std::ptr::null(), 1, 0, good, &mut output) },
                1
            );
            assert_eq!(output, 0);
            assert_eq!(kltf_state_close(handle), 0);
            output = 99;
            assert_eq!(
                unsafe { kltf_run(handle, fd, 1, std::ptr::null(), 0, 0, good, &mut output) },
                2
            );
            assert_eq!(output, 0);
        }
    }
}
