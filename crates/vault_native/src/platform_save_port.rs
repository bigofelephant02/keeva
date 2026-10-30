//! Owned synchronous platform capability, not a save command or business policy.
use super::*;
use std::sync::atomic::AtomicUsize;

type ScopeAction = unsafe extern "C" fn(*mut c_void, KlLocalScope, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlSaveScopePort {
    abi_version: u32,
    reserved: u32,
    context: *mut c_void,
    retain: Option<unsafe extern "C" fn(*mut c_void)>,
    release: Option<unsafe extern "C" fn(*mut c_void)>,
    with_scopes: Option<unsafe extern "C" fn(*mut c_void, ScopeAction, *mut c_void) -> u32>,
}
struct OwnedPort(KlSaveScopePort);
// The platform contract requires a thread-safe owned provider; individual leases
// are borrowed only on the thread executing with_scopes.
unsafe impl Send for OwnedPort {}
unsafe impl Sync for OwnedPort {}
impl Drop for OwnedPort {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated release")(self.0.context) }
    }
}
struct Registration {
    host: u64,
    writer: u64,
    token: KlSessionToken,
    authority: u64,
    id: u64,
    active: Mutex<bool>,
    port: OwnedPort,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());

fn withdraw(registration: &Registration) {
    *registration
        .active
        .lock()
        .unwrap_or_else(|p| p.into_inner()) = false;
}
pub(super) fn remove_writer(writer: u64) {
    let removed = PORTS
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .remove(&writer);
    if let Some(port) = removed {
        withdraw(&port);
    }
}
pub(super) fn remove_authority(writer: u64, authority: u64) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        if ports.get(&writer).is_some_and(|r| r.authority == authority) {
            ports.remove(&writer)
        } else {
            None
        }
    };
    if let Some(port) = removed {
        withdraw(&port);
    }
}
pub(super) fn drain(host: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let keys: Vec<_> = ports
            .iter()
            .filter(|(_, p)| host.is_none_or(|h| h == p.host))
            .map(|(k, _)| *k)
            .collect();
        keys.into_iter()
            .filter_map(|k| ports.remove(&k))
            .collect::<Vec<_>>()
    };
    for registration in removed {
        withdraw(&registration);
    }
}
fn validate(r: &Registration) -> Result<Arc<Context>, Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    let c = context(r.host, r.writer)?;
    if c.token.handle != r.token.handle || c.token.epoch != r.token.epoch {
        return Err(Status::StaleEpoch);
    }
    let current_host = host(r.host)?;
    if !Arc::ptr_eq(&current_host, &c.host) {
        return Err(Status::InvalidHandle);
    }
    c.host.session_revision(c.token).map_err(Status::from)?;
    let status = c.host.save_status(c.binding).map_err(Status::from)?;
    if status.authority != r.authority || status.phase == SavePhase::ReopenRequired {
        return Err(Status::StaleEpoch);
    }
    Ok(c)
}
fn status(raw: u32) -> Result<(), Status> {
    match raw {
        0 => Ok(()),
        1 => Err(Status::InvalidArgument),
        2 => Err(Status::InvalidHandle),
        3 => Err(Status::Locked),
        4 => Err(Status::StaleEpoch),
        5 => Err(Status::AuthenticationFailed),
        6 => Err(Status::InvalidDatabase),
        7 => Err(Status::UnsupportedFormat),
        8 => Err(Status::BufferTooSmall),
        9 => Err(Status::ResourceLimit),
        10 => Err(Status::Conflict),
        11 => Err(Status::NotFound),
        12 => Err(Status::InvalidKeyFile),
        13 => Err(Status::StorageUnavailable),
        14 => Err(Status::RecoveryRequired),
        15 => Err(Status::CommitUncertain),
        _ => Err(Status::Internal),
    }
}
struct ScopedGuard<'a> {
    original: KlLocalScope,
    registration: &'a Registration,
}
unsafe extern "C" fn lease_check(raw: *mut c_void) -> u32 {
    guard(|| {
        let lease = unsafe { &*(raw.cast::<ScopedGuard<'_>>()) };
        let active = lease
            .registration
            .active
            .lock()
            .map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        status(unsafe {
            lease
                .original
                .callbacks
                .check
                .ok_or(Status::InvalidArgument)?(lease.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn lease_publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let lease = unsafe { &*(raw.cast::<ScopedGuard<'_>>()) };
        // Independent lifecycle gate, never the registry lock. Core publication
        // already holds the save ticket gate before entering this narrow gate.
        let active = lease
            .registration
            .active
            .lock()
            .map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        status(unsafe {
            lease
                .original
                .callbacks
                .publish
                .ok_or(Status::InvalidArgument)?(
                lease.original.callbacks.context, action, context
            )
        })
    })
}
unsafe extern "C" fn lease_denied(raw: *mut c_void) {
    let lease = unsafe { &*(raw.cast::<ScopedGuard<'_>>()) };
    if let Some(callback) = lease.original.callbacks.io_denied {
        unsafe { callback(lease.original.callbacks.context) }
    }
}
impl ScopedGuard<'_> {
    fn scope(&mut self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.original.descriptor,
            reserved: self.original.reserved,
            callbacks: KlLocalCallbacks {
                context: (self as *mut Self).cast(),
                check: Some(lease_check),
                publish: Some(lease_publish),
                io_denied: Some(lease_denied),
            },
        }
    }
}
struct Invocation<'a, F> {
    registration: &'a Registration,
    thread: std::thread::ThreadId,
    may_commit: bool,
    count: AtomicUsize,
    action: Mutex<Option<F>>,
    result: Mutex<Option<Result<(), Status>>>,
}
unsafe extern "C" fn invoke_action<F>(
    raw: *mut c_void,
    vault: KlLocalScope,
    recovery: KlLocalScope,
) -> u32
where
    F: FnOnce(KlLocalScope, KlLocalScope) -> Result<(), Status> + Send,
{
    let pending = unsafe { &*(raw.cast::<Invocation<'_, F>>()) };
    guard(|| {
        if pending.count.fetch_add(1, Ordering::SeqCst) != 0 {
            return Err(Status::InvalidArgument);
        }
        if pending.thread != std::thread::current().id() {
            return Err(Status::InvalidArgument);
        }
        validate(pending.registration)?;
        let action = pending
            .action
            .lock()
            .map_err(|_| Status::Internal)?
            .take()
            .ok_or(Status::InvalidArgument)?;
        let mut v = ScopedGuard {
            original: vault,
            registration: pending.registration,
        };
        let mut r = ScopedGuard {
            original: recovery,
            registration: pending.registration,
        };
        // Conservatively retain a witness before an action can publish. A panic
        // must not erase a possibly committed transaction into a retryable error.
        *pending.result.lock().map_err(|_| Status::Internal)? = Some(Err(if pending.may_commit {
            Status::CommitUncertain
        } else {
            Status::Internal
        }));
        let result = action(v.scope(), r.scope());
        *pending.result.lock().map_err(|_| Status::Internal)? = Some(result);
        result
    })
}
// `may_commit` must be false for capability-only preflight and true for any
// transaction action. The platform's outer error never decides commit outcome.
fn invoke<F>(registration: &Registration, may_commit: bool, action: F) -> Result<(), Status>
where
    F: FnOnce(KlLocalScope, KlLocalScope) -> Result<(), Status> + Send,
{
    validate(registration)?;
    let pending = Invocation {
        registration,
        thread: std::thread::current().id(),
        may_commit,
        count: AtomicUsize::new(0),
        action: Mutex::new(Some(action)),
        result: Mutex::new(None),
    };
    let outer = unsafe {
        registration.port.0.with_scopes.expect("validated provider")(
            registration.port.0.context,
            invoke_action::<F>,
            (&pending as *const Invocation<'_, F>).cast_mut().cast(),
        )
    };
    let result = pending.result.lock().map_err(|_| Status::Internal)?.take();
    finish(
        result,
        status(outer),
        pending.count.load(Ordering::SeqCst),
        validate(registration).map(|_| ()),
        may_commit,
    )
}
fn finish(
    body: Option<Result<(), Status>>,
    outer: Result<(), Status>,
    count: usize,
    live: Result<(), Status>,
    may_commit: bool,
) -> Result<(), Status> {
    if body == Some(Err(Status::CommitUncertain)) {
        return Err(Status::CommitUncertain);
    }
    if may_commit && body == Some(Ok(())) && (outer.is_err() || count != 1 || live.is_err()) {
        return Err(Status::CommitUncertain);
    }
    match body {
        Some(Err(error)) => Err(error),
        Some(Ok(())) => {
            outer?;
            live?;
            if count == 1 {
                Ok(())
            } else {
                Err(Status::InvalidArgument)
            }
        }
        None => {
            outer?;
            Err(Status::InvalidArgument)
        }
    }
}
/// # Safety
/// Provider callbacks and context obey the owned synchronous port contract in the C header.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_save_port_register(
    host: u64,
    writer: u64,
    token: KlSessionToken,
    port: KlSaveScopePort,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        if port.abi_version != 1
            || port.reserved != 0
            || port.context.is_null()
            || port.retain.is_none()
            || port.release.is_none()
            || port.with_scopes.is_none()
        {
            return Err(Status::InvalidArgument);
        }
        let c = context(host, writer)?;
        if token.handle != c.token.handle || token.epoch != c.token.epoch {
            return Err(Status::StaleEpoch);
        }
        let authority = c
            .host
            .save_status(c.binding)
            .map_err(Status::from)?
            .authority;
        let id = allocate_handle().map_err(Status::from)?;
        unsafe { port.retain.expect("validated retain")(port.context) };
        let r = Arc::new(Registration {
            host,
            writer,
            token,
            authority,
            id,
            active: Mutex::new(true),
            port: OwnedPort(port),
        });
        validate(&r)?;
        {
            // Same CONTEXTS -> PORTS ordering as close/drain: a captured Arc
            // cannot publish a provider after its writer has been removed.
            let contexts = CONTEXTS.lock().map_err(|_| Status::Internal)?;
            if !contexts
                .get(&writer)
                .is_some_and(|current| Arc::ptr_eq(current, &c))
            {
                return Err(Status::InvalidHandle);
            }
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.contains_key(&writer) {
                return Err(Status::Conflict);
            }
            ports.insert(writer, r.clone());
        }
        let result = invoke(&r, false, |vault, recovery| {
            let (fd, fence) = unsafe { scope(vault)? };
            let (rfd, rfence) = unsafe { scope(recovery)? };
            let _vault = c.file.bind(fd, &fence).map_err(storage)?;
            let _recovery = c.recovery.bind(rfd, &rfence).map_err(storage)?;
            fence.check().map_err(|_| Status::StaleEpoch)?;
            rfence.check().map_err(|_| Status::StaleEpoch)?;
            Ok(())
        });
        if let Err(error) = result {
            let _ = remove_exact(host, writer, token, r.id);
            return Err(error);
        }
        unsafe { out.write(r.id) };
        Ok(())
    })
}
fn remove_exact(host: u64, writer: u64, token: KlSessionToken, id: u64) -> Result<(), Status> {
    let removed = {
        let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
        let r = ports.get(&writer).ok_or(Status::InvalidHandle)?;
        if r.host != host
            || r.token.handle != token.handle
            || r.token.epoch != token.epoch
            || r.id != id
        {
            return Err(Status::StaleEpoch);
        }
        ports.remove(&writer).expect("existing registration")
    };
    withdraw(&removed);
    Ok(())
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_save_port_unregister(
    host: u64,
    writer: u64,
    token: KlSessionToken,
    registration: u64,
) -> u32 {
    guard(|| remove_exact(host, writer, token, registration))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn platform_failure_after_commit_is_not_retryable() {
        assert_eq!(
            finish(
                Some(Ok(())),
                Err(Status::StorageUnavailable),
                1,
                Ok(()),
                true
            ),
            Err(Status::CommitUncertain)
        );
        assert_eq!(
            finish(Some(Ok(())), Ok(()), 2, Ok(()), true),
            Err(Status::CommitUncertain)
        );
        assert_eq!(
            finish(Some(Ok(())), Ok(()), 1, Err(Status::StaleEpoch), true),
            Err(Status::CommitUncertain)
        );
    }
    #[test]
    fn preflight_does_not_claim_a_commit() {
        assert_eq!(
            finish(
                Some(Ok(())),
                Err(Status::StorageUnavailable),
                1,
                Ok(()),
                false
            ),
            Err(Status::StorageUnavailable)
        );
        assert_eq!(
            finish(Some(Ok(())), Ok(()), 2, Ok(()), false),
            Err(Status::InvalidArgument)
        );
    }
    #[test]
    fn no_action_and_body_errors_cannot_become_success() {
        assert_eq!(
            finish(None, Ok(()), 0, Ok(()), true),
            Err(Status::InvalidArgument)
        );
        assert_eq!(
            finish(
                Some(Err(Status::CommitUncertain)),
                Err(Status::Internal),
                2,
                Ok(()),
                true
            ),
            Err(Status::CommitUncertain)
        );
        assert_eq!(
            finish(Some(Err(Status::Conflict)), Ok(()), 1, Ok(()), true),
            Err(Status::Conflict)
        );
    }
    fn fake_port(context: *mut c_void) -> KlSaveScopePort {
        unsafe extern "C" fn retain(_: *mut c_void) {}
        unsafe extern "C" fn release(raw: *mut c_void) {
            // Release must be outside the registry lock, even on failed publish.
            drop(PORTS.lock().expect("release may reenter the registry"));
            unsafe { &*raw.cast::<AtomicUsize>() }.fetch_add(1, Ordering::SeqCst);
        }
        unsafe extern "C" fn scopes(_: *mut c_void, _: ScopeAction, _: *mut c_void) -> u32 {
            0
        }
        KlSaveScopePort {
            abi_version: 1,
            reserved: 0,
            context,
            retain: Some(retain),
            release: Some(release),
            with_scopes: Some(scopes),
        }
    }
    fn registration(counter: &AtomicUsize) -> Registration {
        Registration {
            host: u64::MAX,
            writer: u64::MAX,
            token: KlSessionToken {
                handle: 1,
                epoch: 1,
            },
            authority: 1,
            id: 1,
            active: Mutex::new(true),
            port: OwnedPort(fake_port((counter as *const AtomicUsize).cast_mut().cast())),
        }
    }
    #[test]
    fn owned_provider_survives_withdrawal_until_last_inflight_reference() {
        let releases = AtomicUsize::new(0);
        let owner = Arc::new(registration(&releases));
        let inflight = owner.clone();
        withdraw(&owner);
        drop(owner);
        assert_eq!(releases.load(Ordering::SeqCst), 0);
        assert!(!*inflight.active.lock().unwrap());
        drop(inflight);
        assert_eq!(releases.load(Ordering::SeqCst), 1);
    }
    #[test]
    fn withdrawn_publication_never_calls_platform_or_action() {
        let releases = AtomicUsize::new(0);
        let owner = registration(&releases);
        withdraw(&owner);
        unsafe extern "C" fn forbidden(_: *mut c_void) -> u32 {
            panic!("must not execute")
        }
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
        let mut lease = ScopedGuard {
            original: scope,
            registration: &owner,
        };
        assert_eq!(
            unsafe {
                lease_publish(
                    (&mut lease as *mut ScopedGuard<'_>).cast(),
                    forbidden,
                    std::ptr::null_mut(),
                )
            },
            Status::StaleEpoch as u32
        );
    }
    #[test]
    fn wrong_thread_and_repeated_action_never_execute_user_operation() {
        let releases = AtomicUsize::new(0);
        let owner = registration(&releases);
        let calls = AtomicUsize::new(0);
        let other_thread = std::thread::spawn(|| std::thread::current().id())
            .join()
            .unwrap();
        let pending = Invocation {
            registration: &owner,
            thread: other_thread,
            may_commit: true,
            count: AtomicUsize::new(0),
            action: Mutex::new(Some(|_, _| {
                calls.fetch_add(1, Ordering::SeqCst);
                Ok(())
            })),
            result: Mutex::new(None),
        };
        fn call<F>(pending: &Invocation<'_, F>) -> u32
        where
            F: FnOnce(KlLocalScope, KlLocalScope) -> Result<(), Status> + Send,
        {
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
                invoke_action::<F>(
                    (pending as *const Invocation<'_, F>).cast_mut().cast(),
                    scope,
                    scope,
                )
            }
        }
        assert_eq!(call(&pending), Status::InvalidArgument as u32);
        assert_eq!(call(&pending), Status::InvalidArgument as u32);
        assert_eq!(calls.load(Ordering::SeqCst), 0);
        assert_eq!(pending.count.load(Ordering::SeqCst), 2);
    }
    #[test]
    fn exact_identity_cannot_withdraw_a_replacement_grant() {
        let releases = AtomicUsize::new(0);
        let owner = Arc::new(registration(&releases));
        let writer = owner.writer;
        let token = owner.token;
        PORTS.lock().unwrap().insert(writer, owner.clone());
        assert_eq!(
            remove_exact(owner.host, writer, token, owner.id + 1),
            Err(Status::StaleEpoch)
        );
        assert_eq!(
            remove_exact(
                owner.host,
                writer,
                KlSessionToken {
                    handle: token.handle,
                    epoch: token.epoch + 1
                },
                owner.id
            ),
            Err(Status::StaleEpoch)
        );
        remove_authority(writer, owner.authority + 1);
        assert!(PORTS.lock().unwrap().contains_key(&writer));
        assert!(*owner.active.lock().unwrap());
        remove_exact(owner.host, writer, token, owner.id).unwrap();
        assert!(!*owner.active.lock().unwrap());
        assert_eq!(releases.load(Ordering::SeqCst), 0);
        drop(owner);
        assert_eq!(releases.load(Ordering::SeqCst), 1);
    }
}
