//! Trusted synchronous platform callbacks. Raw OS status never becomes a success
//! receipt; Core still authenticates and fences publication. No Dart pointers.
use super::*;
use std::{
    ffi::c_void,
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering},
    },
    thread::ThreadId,
};

pub type Visitor = unsafe extern "C" fn(*mut c_void, *const u8, u64);
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlProtectedKeychainCallbacks {
    pub version: u32,
    pub reserved: u32,
    pub context: *mut c_void,
    pub retain: Option<unsafe extern "C" fn(*mut c_void)>,
    pub release: Option<unsafe extern "C" fn(*mut c_void)>,
    pub operation_create: Option<unsafe extern "C" fn(*mut c_void) -> *mut c_void>,
    pub operation_cancel: Option<unsafe extern "C" fn(*mut c_void, *mut c_void)>,
    pub operation_release: Option<unsafe extern "C" fn(*mut c_void, *mut c_void)>,
    pub add: Option<
        unsafe extern "C" fn(
            *mut c_void,
            *mut c_void,
            *const u8,
            u64,
            *const u8,
            u64,
            *const u8,
            u64,
        ) -> i32,
    >,
    pub read: Option<
        unsafe extern "C" fn(
            *mut c_void,
            *mut c_void,
            *const u8,
            u64,
            *const u8,
            u64,
            *mut c_void,
            Option<Visitor>,
        ) -> i32,
    >,
    pub delete_owned:
        Option<unsafe extern "C" fn(*mut c_void, *const u8, u64, *const u8, u64) -> i32>,
}
// SAFETY: construction requires a thread-safe native context whose callbacks and
// retained ownership remain valid until release, including concurrent cancel.
unsafe impl Send for KlProtectedKeychainCallbacks {}
unsafe impl Sync for KlProtectedKeychainCallbacks {}

pub struct CallbackProvider(KlProtectedKeychainCallbacks);
impl CallbackProvider {
    /// # Safety
    /// Every callback/context must satisfy keeplune.h's synchronous borrow,
    /// thread-safety and retain/release contract. No callback may unwind.
    pub unsafe fn new(
        callbacks: KlProtectedKeychainCallbacks,
    ) -> Result<Arc<Self>, vault_domain::CoreError> {
        if callbacks.version != 1
            || callbacks.reserved != 0
            || callbacks.context.is_null()
            || callbacks.retain.is_none()
            || callbacks.release.is_none()
            || callbacks.operation_create.is_none()
            || callbacks.operation_cancel.is_none()
            || callbacks.operation_release.is_none()
            || callbacks.add.is_none()
            || callbacks.read.is_none()
            || callbacks.delete_owned.is_none()
        {
            return Err(vault_domain::CoreError::InvalidArgument);
        }
        unsafe { callbacks.retain.unwrap()(callbacks.context) };
        Ok(Arc::new(Self(callbacks)))
    }
    pub fn operation(self: &Arc<Self>) -> Result<Arc<CallbackKeychain>, vault_domain::CoreError> {
        let operation = unsafe { self.0.operation_create.unwrap()(self.0.context) };
        if operation.is_null() {
            return Err(vault_domain::CoreError::Internal);
        }
        Ok(Arc::new(CallbackKeychain {
            provider: self.clone(),
            operation,
            canceled: AtomicBool::new(false),
            delivery: Mutex::new(()),
        }))
    }
}
impl Drop for CallbackProvider {
    fn drop(&mut self) {
        unsafe { self.0.release.unwrap()(self.0.context) };
    }
}
pub struct CallbackKeychain {
    provider: Arc<CallbackProvider>,
    operation: *mut c_void,
    canceled: AtomicBool,
    delivery: Mutex<()>,
}
// SAFETY: operation is retained by this Arc; only thread-safe callbacks access it.
// Dropping the last Arc cannot race a caller holding its own Arc/borrow.
unsafe impl Send for CallbackKeychain {}
unsafe impl Sync for CallbackKeychain {}
impl CallbackKeychain {
    pub fn cancel(&self) {
        if let Ok(_gate) = self.delivery.lock() {
            self.canceled.store(true, Ordering::SeqCst);
        } else {
            self.canceled.store(true, Ordering::SeqCst);
        }
        let cb = self.provider.0;
        unsafe { cb.operation_cancel.unwrap()(cb.context, self.operation) };
    }
}
impl Drop for CallbackKeychain {
    fn drop(&mut self) {
        let cb = self.provider.0;
        unsafe { cb.operation_release.unwrap()(cb.context, self.operation) };
    }
}
struct ReadBuffer {
    count: usize,
    valid: bool,
    bytes: Zeroizing<[u8; PAYLOAD_BYTES]>,
}
struct ReadState {
    thread: ThreadId,
    buffer: Mutex<ReadBuffer>,
}
unsafe extern "C" fn receive(context: *mut c_void, bytes: *const u8, length: u64) {
    if context.is_null() {
        return;
    }
    // SAFETY: the trusted callback may only use this stack address synchronously
    // before read returns. Mutex also rejects same-lifetime cross-thread delivery.
    let state = unsafe { &*context.cast::<ReadState>() };
    let Ok(mut buffer) = state.buffer.lock() else {
        return;
    };
    buffer.count = buffer.count.saturating_add(1);
    if state.thread != std::thread::current().id()
        || length != PAYLOAD_BYTES as u64
        || bytes.is_null()
    {
        buffer.valid = false;
        return;
    }
    let input = unsafe { std::slice::from_raw_parts(bytes, PAYLOAD_BYTES) };
    buffer.bytes.copy_from_slice(input);
}
fn unavailable(status: i32) -> bool {
    matches!(status, -25291 | -25308 | -34018 | -4)
}
impl ProtectedKeychain for CallbackKeychain {
    fn publish_configuration_if_current(
        &self,
        publish: &mut dyn FnMut() -> Result<(), vault_domain::CoreError>,
    ) -> Result<(), vault_domain::CoreError> {
        let _gate = self
            .delivery
            .lock()
            .map_err(|_| vault_domain::CoreError::Internal)?;
        if self.canceled.load(Ordering::SeqCst) {
            return Err(vault_domain::CoreError::StaleEpoch);
        }
        publish()
    }
    fn publish_if_current(
        &self,
        publish: &mut dyn FnMut()
            -> Result<vault_application::SessionToken, vault_domain::CoreError>,
    ) -> Result<vault_application::SessionToken, vault_domain::CoreError> {
        let _gate = self
            .delivery
            .lock()
            .map_err(|_| vault_domain::CoreError::Internal)?;
        if self.canceled.load(Ordering::SeqCst) {
            return Err(vault_domain::CoreError::StaleEpoch);
        }
        publish()
    }
    fn add(
        &self,
        locator: &[u8; LOCATOR_BYTES],
        ownership: &[u8; OWNERSHIP_BYTES],
        payload: &[u8],
    ) -> KeychainAdd {
        if self.canceled.load(Ordering::SeqCst) {
            return KeychainAdd::Cancelled;
        }
        if payload.len() != PAYLOAD_BYTES {
            return KeychainAdd::Uncertain;
        }
        let cb = self.provider.0;
        let status = unsafe {
            cb.add.unwrap()(
                cb.context,
                self.operation,
                locator.as_ptr(),
                LOCATOR_BYTES as u64,
                ownership.as_ptr(),
                OWNERSHIP_BYTES as u64,
                payload.as_ptr(),
                PAYLOAD_BYTES as u64,
            )
        };
        // Even after cancellation, Created/Exists must reach Core's ownership
        // ledger so an item published just before cancel can be cleaned exactly.
        match status {
            0 => KeychainAdd::Created,
            -25299 => KeychainAdd::Exists,
            -128 => KeychainAdd::Cancelled,
            _ => KeychainAdd::Uncertain,
        }
    }
    fn with_value(
        &self,
        locator: &[u8; LOCATOR_BYTES],
        ownership: &[u8; OWNERSHIP_BYTES],
        visitor: &mut dyn FnMut(&[u8]),
    ) -> KeychainRead {
        if self.canceled.load(Ordering::SeqCst) {
            return KeychainRead::Cancelled;
        }
        let mut state = ReadState {
            thread: std::thread::current().id(),
            buffer: Mutex::new(ReadBuffer {
                count: 0,
                valid: true,
                bytes: Zeroizing::new([0; PAYLOAD_BYTES]),
            }),
        };
        let cb = self.provider.0;
        let status = unsafe {
            cb.read.unwrap()(
                cb.context,
                self.operation,
                locator.as_ptr(),
                LOCATOR_BYTES as u64,
                ownership.as_ptr(),
                OWNERSHIP_BYTES as u64,
                (&mut state as *mut ReadState).cast(),
                Some(receive),
            )
        };
        if self.canceled.load(Ordering::SeqCst) {
            return KeychainRead::Cancelled;
        }
        match status {
            0 => {
                let Ok(buffer) = state.buffer.lock() else {
                    return KeychainRead::Uncertain;
                };
                if buffer.count != 1 || !buffer.valid {
                    return KeychainRead::Uncertain;
                }
                visitor(buffer.bytes.as_ref());
                if self.canceled.load(Ordering::SeqCst) {
                    KeychainRead::Cancelled
                } else {
                    KeychainRead::Delivered
                }
            }
            -25300 => KeychainRead::Missing,
            -128 => KeychainRead::Cancelled,
            code if unavailable(code) => KeychainRead::Unavailable,
            _ => KeychainRead::Uncertain,
        }
    }
    fn delete_owned(
        &self,
        locator: &[u8; LOCATOR_BYTES],
        ownership: &[u8; OWNERSHIP_BYTES],
    ) -> KeychainDelete {
        // Cleanup is independent of the canceled interactive operation.
        let cb = self.provider.0;
        let status = unsafe {
            cb.delete_owned.unwrap()(
                cb.context,
                locator.as_ptr(),
                LOCATOR_BYTES as u64,
                ownership.as_ptr(),
                OWNERSHIP_BYTES as u64,
            )
        };
        match status {
            0 => KeychainDelete::Removed,
            -25300 => KeychainDelete::Missing,
            _ => KeychainDelete::Uncertain,
        }
    }
}
