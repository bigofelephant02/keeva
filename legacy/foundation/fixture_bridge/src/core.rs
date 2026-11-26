//! Fixed synthetic Core controller. Separate namespace from legacy storage probes.
use super::*;
use std::sync::atomic::AtomicBool;
use vault_application::{
    CoreHost, SessionToken, UnlockCredentials,
    save::{CommitOutcome, SavePhase, SavePlan},
};
use vault_kdbx::SyntheticEditCodec;

struct Context {
    token: SessionToken,
    binding: u64,
}
struct Controller {
    host: Arc<CoreHost>,
    storage: FdFixtureState,
    context: Mutex<Context>,
    plan: Mutex<Option<SavePlan>>,
    mode: u32,
    busy: AtomicBool,
}
#[derive(Default)]
struct Registry {
    values: BTreeMap<u64, Arc<Controller>>,
    opening: usize,
}
static CORES: Mutex<Registry> = Mutex::new(Registry {
    values: BTreeMap::new(),
    opening: 0,
});
struct Opening;
impl Drop for Opening {
    fn drop(&mut self) {
        CORES
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .opening -= 1;
    }
}
struct Operation<'a>(&'a AtomicBool);
impl Drop for Operation<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Release);
    }
}
fn controller(handle: u64) -> Result<Arc<Controller>, u32> {
    CORES
        .lock()
        .map_err(|_| 7u32)?
        .values
        .get(&handle)
        .cloned()
        .ok_or(2)
}
fn core_error(error: vault_domain::CoreError) -> u32 {
    use vault_domain::CoreError::*;
    match error {
        InvalidArgument => 1,
        InvalidHandle => 2,
        Locked | StaleEpoch => 10,
        AuthenticationFailed => 11,
        InvalidDatabase => 12,
        UnsupportedFormat => 13,
        Conflict => 5,
        NotFound => 4,
        ResourceLimit => 6,
        InvalidKeyFile => 14,
        Internal => 7,
    }
}
fn credentials(mode: u32) -> UnlockCredentials<'static> {
    static KEY: [u8; 32] = [7; 32];
    UnlockCredentials {
        password: match mode {
            2 => None,
            3 => Some(""),
            _ => Some("fixture-only"),
        },
        keyfile: if mode == 0 { None } else { Some(&KEY) },
    }
}
fn phase(value: SavePhase) -> u64 {
    match value {
        SavePhase::Clean => 1,
        SavePhase::Dirty => 2,
        SavePhase::Encoding => 3,
        SavePhase::Prepared => 4,
        SavePhase::Saving => 5,
        SavePhase::Conflict => 6,
        SavePhase::RecoveryRequired => 7,
        SavePhase::Uncertain => 8,
        SavePhase::ReopenRequired => 9,
    }
}
fn check_callbacks(callbacks: Callbacks) -> Result<(), u32> {
    if callbacks.check.is_none() || callbacks.publish.is_none() {
        return Err(1);
    }
    Ok(())
}
fn native_check(fence: &Fence) -> Result<(), u32> {
    fence.check().map_err(|_| {
        if fence.revoked.load(Ordering::Relaxed) {
            10
        } else {
            7
        }
    })
}
fn live_context(controller: &Controller) -> Result<(SessionToken, u64), u32> {
    let context = controller.context.lock().map_err(|_| 7u32)?;
    let token = context.token;
    let binding = context.binding;
    drop(context);
    let status = controller.host.status(token.handle).map_err(core_error)?;
    if status.epoch != token.epoch || !status.unlocked {
        return Err(10);
    }
    Ok((token, binding))
}

/// # Safety
/// Same synchronous FD/callback/output contract as the development header.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kltf_core_open(
    fd: i32,
    mode: u32,
    callbacks: Callbacks,
    output: *mut u64,
) -> u32 {
    if output.is_null() {
        return 1;
    }
    unsafe { output.write(0) };
    boundary(|| {
        if fd < 0 || mode > 3 {
            return Err(1);
        }
        check_callbacks(callbacks)?;
        {
            let mut registry = CORES.lock().map_err(|_| 7u32)?;
            if registry.values.len() + registry.opening >= 16 || registry.opening >= 4 {
                return Err(6);
            }
            registry.opening += 1;
        }
        let _opening = Opening;
        let fence = Fence::new(callbacks);
        native_check(&fence)?;
        let descriptor = unsafe { BorrowedFd::borrow_raw(fd) };
        let storage = FdFixtureState::new(descriptor).map_err(code)?;
        let observed = storage
            .bind_fenced(descriptor, &fence)
            .map_err(code)?
            .read_snapshot("vault.kdbx")
            .map_err(code)?;
        let host = Arc::new(CoreHost::default());
        let source = host.source_create().map_err(core_error)?;
        let ticket = host.source_read_begin(source).map_err(core_error)?;
        host.source_read_publish(ticket, &observed.bytes)
            .map_err(core_error)?;
        let token = host
            .unlock_source(&SyntheticEditCodec, source, credentials(mode))
            .map_err(core_error)?;
        let binding = host.save_attach(token, &observed).map_err(core_error)?;
        native_check(&fence)?;
        let handle = vault_application::allocate_handle().map_err(core_error)?;
        let controller = Arc::new(Controller {
            host,
            storage,
            context: Mutex::new(Context { token, binding }),
            plan: Mutex::new(None),
            mode,
            busy: AtomicBool::new(false),
        });
        CORES
            .lock()
            .map_err(|_| 7u32)?
            .values
            .insert(handle, controller);
        unsafe { output.write(handle) };
        Ok(())
    })
}
/// # Safety
/// The output pointers are writable and distinct. No FD or credential is retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kltf_core_status(
    handle: u64,
    output: *mut u64,
    authority: *mut u64,
) -> u32 {
    if !output.is_null() {
        unsafe { output.write(0) };
    }
    if !authority.is_null() {
        unsafe { authority.write(0) };
    }
    if output.is_null() || authority.is_null() || output == authority {
        return 1;
    }
    boundary(|| {
        let controller = controller(handle)?;
        let binding = controller.context.lock().map_err(|_| 7u32)?.binding;
        let status = controller.host.save_status(binding).map_err(core_error)?;
        unsafe {
            output.write(phase(status.phase));
            authority.write(status.authority)
        };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kltf_core_control(handle: u64, operation: u32, authority: u64) -> u32 {
    boundary(|| {
        if operation == 4 {
            let controller = CORES
                .lock()
                .map_err(|_| 7u32)?
                .values
                .remove(&handle)
                .ok_or(2u32)?;
            controller.host.shutdown();
            return Ok(());
        }
        let controller = controller(handle)?;
        let context = controller.context.lock().map_err(|_| 7u32)?;
        let token = context.token;
        let binding = context.binding;
        drop(context);
        match operation {
            1 => {
                controller.host.lock(token.handle).map_err(core_error)?;
            }
            2 => {
                controller
                    .host
                    .save_revoke_authority(binding, authority)
                    .map_err(core_error)?;
            }
            3 => controller.host.shutdown(),
            _ => return Err(1),
        }
        Ok(())
    })
}

/// # Safety
/// Synchronous borrowed FD/context, no callback retention or cross-thread calls.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kltf_core_command(
    handle: u64,
    fd: i32,
    operation: u32,
    callbacks: Callbacks,
    output: *mut u64,
) -> u32 {
    if output.is_null() {
        return 1;
    }
    unsafe { output.write(0) };
    boundary(|| {
        if fd < 0 || !(1..=5).contains(&operation) {
            return Err(1);
        }
        check_callbacks(callbacks)?;
        let controller = controller(handle)?;
        controller
            .busy
            .compare_exchange(false, true, Ordering::Acquire, Ordering::Relaxed)
            .map_err(|_| 5u32)?;
        let _operation = Operation(&controller.busy);
        let binding = controller.context.lock().map_err(|_| 7u32)?.binding;
        let authority = controller
            .host
            .save_status(binding)
            .map_err(core_error)?
            .authority; // Closed hosts do no IO.
        let native = Fence::new(callbacks);
        native_check(&native)?;
        let descriptor = unsafe { BorrowedFd::borrow_raw(fd) };
        let provider = controller
            .storage
            .bind_fenced(descriptor, &native)
            .map_err(code)?;
        match operation {
            1 => {
                let (token, _) = live_context(&controller)?;
                let page = controller.host.page(token, 0, 1).map_err(core_error)?;
                let id = page.entries.first().ok_or(4u32)?.id.clone();
                drop(page);
                controller
                    .host
                    .edit_title(token, binding, &id, "SYNTHETIC_EDITED_TITLE")
                    .map_err(core_error)?;
            }
            2 => {
                let (token, _) = live_context(&controller)?;
                let plan = controller
                    .host
                    .save_prepare(token, binding, credentials(controller.mode))
                    .map_err(core_error)?;
                *controller.plan.lock().map_err(|_| 7u32)? = Some(plan);
            }
            3 => {
                live_context(&controller)?;
                let plan = controller
                    .plan
                    .lock()
                    .map_err(|_| 7u32)?
                    .take()
                    .ok_or(5u32)?;
                controller
                    .host
                    .save_begin(plan.ticket)
                    .map_err(core_error)?;
                let mut fence = Fence::new(callbacks);
                fence.core = Some((controller.host.clone(), plan.ticket));
                let scoped = controller
                    .storage
                    .bind_fenced(descriptor, &fence)
                    .map_err(code)?;
                let commit = scoped.commit_with_hook(
                    "vault.kdbx",
                    plan.encrypted(),
                    Some(plan.expected),
                    |stage| {
                        if let Some(callback) = callbacks.stage {
                            fence.status(unsafe { callback(callbacks.context, stage as u32) })?;
                        }
                        Ok(())
                    },
                );
                let (outcome, failure) = match commit {
                    Ok(version) => match scoped.read_snapshot("vault.kdbx") {
                        Ok(snapshot) if snapshot.version == version => {
                            (CommitOutcome::Committed(snapshot), None)
                        }
                        _ => (
                            CommitOutcome::Failed(StorageError::CommitUncertain),
                            Some(9),
                        ),
                    },
                    Err(error) => (
                        CommitOutcome::Failed(error),
                        Some(if error == StorageError::CommitUncertain {
                            9
                        } else if fence.revoked.load(Ordering::Relaxed) {
                            10
                        } else {
                            code(error)
                        }),
                    ),
                };
                let finished = controller.host.save_complete(plan.ticket, outcome);
                if fence.revoked.load(Ordering::Relaxed) {
                    let _ = controller.host.save_revoke_authority(binding, authority);
                }
                if let Some(failure) = failure {
                    return Err(failure);
                }
                if finished.map_err(core_error)?.phase != SavePhase::Clean {
                    return Err(9);
                }
            }
            4 => {
                // Read-only reconciliation AFTER a separate fresh-authority
                // storage recovery. Old Core tickets never authorize that IO.
                let status = controller.host.save_status(binding).map_err(core_error)?;
                let observed = provider.read_snapshot("vault.kdbx").map_err(code)?;
                if let Some(attempt) = status.attempt {
                    controller
                        .host
                        .save_reconcile(binding, attempt, &observed)
                        .map_err(core_error)?;
                } else {
                    controller
                        .host
                        .save_check_base(binding, &observed)
                        .map_err(core_error)?;
                }
            }
            _ => {
                let (token, _) = live_context(&controller)?;
                let observed = provider.read_snapshot("vault.kdbx").map_err(code)?;
                controller
                    .host
                    .save_reauthorize(binding, token, &observed)
                    .map_err(core_error)?;
            }
        }
        native_check(&native)?;
        if operation <= 3 {
            live_context(&controller)?;
        }
        let status = controller.host.save_status(binding).map_err(core_error)?;
        unsafe { output.write(phase(status.phase)) };
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs::File, os::fd::AsRawFd};
    use vault_storage::fixture::FixtureWorkspace;
    unsafe extern "C" fn live(_: *mut c_void) -> u32 {
        0
    }
    unsafe extern "C" fn publish(_: *mut c_void, action: Action, context: *mut c_void) -> u32 {
        unsafe { action(context) }
    }
    fn callbacks() -> Callbacks {
        Callbacks {
            context: std::ptr::null_mut(),
            check: Some(live),
            publish: Some(publish),
            stage: None,
            io_denied: None,
        }
    }
    #[test]
    fn core_abi_rejects_invalid_outputs_modes_and_storage_namespace() {
        let _serial = TEST_GATE.lock().unwrap();
        let mut phase = 99;
        let mut authority = 99;
        assert_eq!(
            unsafe { kltf_core_status(0, &mut phase, &mut authority) },
            2
        );
        assert_eq!((phase, authority), (0, 0));
        phase = 99;
        assert_eq!(
            unsafe { kltf_core_status(0, &mut phase, std::ptr::null_mut()) },
            1
        );
        assert_eq!(phase, 0);
        phase = 99;
        let same = &mut phase as *mut u64;
        assert_eq!(unsafe { kltf_core_status(0, same, same) }, 1);
        assert_eq!(phase, 0);
        for (fd, mode) in [(-1, 0), (0, 4)] {
            phase = 99;
            assert_eq!(
                unsafe { kltf_core_open(fd, mode, callbacks(), &mut phase) },
                1
            );
            assert_eq!(phase, 0);
        }
        let workspace = FixtureWorkspace::create().unwrap();
        let directory = File::open(workspace.path()).unwrap();
        let mut storage = 0;
        assert_eq!(
            unsafe { kltf_state_new(directory.as_raw_fd(), &mut storage) },
            0
        );
        assert_eq!(
            unsafe { kltf_core_status(storage, &mut phase, &mut authority) },
            2
        );
        for operation in 1..=5 {
            phase = 99;
            assert_eq!(
                unsafe {
                    kltf_core_command(
                        storage,
                        directory.as_raw_fd(),
                        operation,
                        callbacks(),
                        &mut phase,
                    )
                },
                2
            );
            assert_eq!(phase, 0);
        }
        assert_eq!(kltf_core_control(storage, 4, 0), 2);
        // Refusing a cross-kind handle cannot close the actual storage object.
        assert_eq!(kltf_state_close(storage), 0);
    }
}
