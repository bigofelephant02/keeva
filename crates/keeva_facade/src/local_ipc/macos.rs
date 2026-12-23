//! macOS AF_UNIX local IPC server with Security.framework audit-token peer verification.
//!
//! Mirrors `app/macos/Shared/LocalIPCTransport.swift` and
//! `app/macos/Runner/LocalIPCConnections.swift`.

use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::mem::{self, MaybeUninit};
use std::path::{Path, PathBuf};
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex, OnceLock, mpsc};
use std::thread::{self, JoinHandle};

use keeva_platform::{FileError, LocalIpcEvent};
use zeroize::Zeroizing;

use super::framing::{read_frame, write_frame};
use super::{
    EventSink, MAX_CONNECTIONS, MAX_FRAME_SIZE, MAX_PENDING_EVENTS, PEER_HELPER_MACOS,
    validate_endpoint,
};

const IPC_HOME_RELATIVE_DIRECTORY: &str = "/Library/Caches/tech.taicheng.keeva.ipc";
const SOL_LOCAL: c_int = 0;
const LOCAL_PEERTOKEN: c_int = 0x006;
const O_EXLOCK_FLAG: c_int = 0x0020;

const CS_VALID: u32 = 0x0000_0001;
const CS_GET_TASK_ALLOW: u32 = 0x0000_0004;
const CS_RUNTIME_STATIC: u32 = 0x0001_0000;
const CS_DEBUGGED: u32 = 0x1000_0000;
const CS_DYNAMIC_RUNTIME: u32 = 0x0001_0000;
const K_SEC_CS_SIGNING_INFORMATION: u32 = 1 << 1;
const K_SEC_CS_DYNAMIC_INFORMATION: u32 = 1 << 3;
const K_CF_STRING_ENCODING_UTF8: u32 = 0x0800_0100;
const ERR_SEC_SUCCESS: i32 = 0;

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFRelease(cf: *const c_void);
    fn CFRetain(cf: *const c_void) -> *const c_void;
    fn CFGetTypeID(cf: *const c_void) -> usize;
    fn CFBooleanGetTypeID() -> usize;
    fn CFBooleanGetValue(boolean: *const c_void) -> u8;
    fn CFNumberGetValue(number: *const c_void, the_type: isize, value_ptr: *mut c_void) -> u8;
    fn CFNumberGetTypeID() -> usize;
    fn CFStringCreateWithBytes(
        alloc: *const c_void,
        bytes: *const u8,
        num_bytes: isize,
        encoding: u32,
        is_external_representation: u8,
    ) -> *const c_void;
    fn CFStringGetLength(the_string: *const c_void) -> isize;
    fn CFStringGetMaximumSizeForEncoding(length: isize, encoding: u32) -> isize;
    fn CFStringGetCString(
        the_string: *const c_void,
        buffer: *mut c_char,
        buffer_size: isize,
        encoding: u32,
    ) -> u8;
    fn CFDataCreate(alloc: *const c_void, bytes: *const u8, length: isize) -> *const c_void;
    fn CFDataGetBytePtr(the_data: *const c_void) -> *const u8;
    fn CFDataGetLength(the_data: *const c_void) -> isize;
    fn CFArrayGetCount(the_array: *const c_void) -> isize;
    fn CFArrayGetValueAtIndex(the_array: *const c_void, idx: isize) -> *const c_void;
    fn CFDictionaryCreate(
        alloc: *const c_void,
        keys: *const *const c_void,
        values: *const *const c_void,
        num_values: isize,
        key_callbacks: *const c_void,
        value_callbacks: *const c_void,
    ) -> *const c_void;
    fn CFDictionaryGetValue(the_dict: *const c_void, key: *const c_void) -> *const c_void;
    fn CFDictionaryGetCount(the_dict: *const c_void) -> isize;
    fn CFDictionaryGetKeysAndValues(
        the_dict: *const c_void,
        keys: *mut *const c_void,
        values: *mut *const c_void,
    );
    static kCFTypeDictionaryKeyCallBacks: c_void;
    static kCFTypeDictionaryValueCallBacks: c_void;
}

#[link(name = "Security", kind = "framework")]
unsafe extern "C" {
    static kSecGuestAttributeAudit: *const c_void;
    static kSecCodeInfoCertificates: *const c_void;
    static kSecCodeInfoFlags: *const c_void;
    static kSecCodeInfoStatus: *const c_void;
    static kSecCodeInfoEntitlements: *const c_void;
    static kSecCodeInfoEntitlementsDict: *const c_void;
    fn SecCodeCopySelf(flags: u32, self_code: *mut *const c_void) -> i32;
    fn SecCodeCopyStaticCode(
        code: *const c_void,
        flags: u32,
        static_code: *mut *const c_void,
    ) -> i32;
    fn SecCodeCopyGuestWithAttributes(
        host: *const c_void,
        attributes: *const c_void,
        flags: u32,
        guest: *mut *const c_void,
    ) -> i32;
    fn SecCodeCopySigningInformation(
        code: *const c_void,
        flags: u32,
        information: *mut *const c_void,
    ) -> i32;
    fn SecRequirementCreateWithString(
        text: *const c_void,
        flags: u32,
        requirement: *mut *const c_void,
    ) -> i32;
    fn SecCodeCheckValidity(code: *const c_void, flags: u32, requirement: *const c_void) -> i32;
    fn SecCertificateCopyData(certificate: *const c_void) -> *const c_void;
}

unsafe extern "C" {
    fn CC_SHA1(data: *const c_void, len: u32, md: *mut u8) -> *mut u8;
}

struct CfRef(*const c_void);

impl CfRef {
    fn from_create(ptr: *const c_void) -> Option<Self> {
        (!ptr.is_null()).then_some(Self(ptr))
    }

    fn from_get(ptr: *const c_void) -> Option<Self> {
        if ptr.is_null() {
            return None;
        }
        // SAFETY: caller guarantees ptr is a valid CFTypeRef borrowed from a container.
        let retained = unsafe { CFRetain(ptr) };
        Some(Self(retained))
    }

    fn as_ptr(&self) -> *const c_void {
        self.0
    }
}

impl Drop for CfRef {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: self.0 was obtained via Create/Copy/Retain rule.
            unsafe { CFRelease(self.0) };
        }
    }
}

#[allow(dead_code)]
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum PeerKind {
    App,
    Helper,
}

impl PeerKind {
    fn identifier(self) -> &'static str {
        match self {
            Self::App => "tech.taicheng.keeva",
            Self::Helper => PEER_HELPER_MACOS,
        }
    }
}

pub(crate) fn peer_requirement_string(peer: PeerKind, leaf_sha1: &str) -> Option<String> {
    let normalized = leaf_sha1.to_ascii_lowercase();
    if normalized.len() != 40 || !normalized.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    Some(format!(
        "identifier \"{}\" and certificate leaf = H\"{normalized}\"",
        peer.identifier()
    ))
}

pub(crate) fn has_active_hardened_runtime(
    static_flags: u32,
    status: u32,
    allow_debugged: bool,
) -> bool {
    if (static_flags & CS_RUNTIME_STATIC) == 0
        || (status & CS_VALID) == 0
        || (status & CS_DYNAMIC_RUNTIME) == 0
    {
        return false;
    }
    if !allow_debugged && ((status & CS_DEBUGGED) != 0 || (status & CS_GET_TASK_ALLOW) != 0) {
        return false;
    }
    true
}

pub(crate) fn has_allowed_entitlements(
    peer: PeerKind,
    has_raw_entitlements: bool,
    entitlements: Option<&[(String, bool)]>,
    allow_debug_entitlements: bool,
) -> bool {
    if has_raw_entitlements && entitlements.is_none() {
        return false;
    }
    let Some(actual) = entitlements else {
        return true;
    };
    let allowed: &[&str] = match (peer, allow_debug_entitlements) {
        (PeerKind::Helper, false) => &[],
        (PeerKind::App, false) => &["com.apple.security.cs.disable-library-validation"],
        (PeerKind::Helper, true) => &["com.apple.security.get-task-allow"],
        (PeerKind::App, true) => &[
            "com.apple.security.get-task-allow",
            "com.apple.security.cs.allow-jit",
            "com.apple.security.cs.disable-library-validation",
        ],
    };
    actual
        .iter()
        .all(|(key, val)| *val && allowed.contains(&key.as_str()))
}

fn cf_string(text: &str) -> Option<CfRef> {
    // SAFETY: valid UTF-8 byte slice with explicit length.
    let ptr = unsafe {
        CFStringCreateWithBytes(
            ptr::null(),
            text.as_ptr(),
            text.len() as isize,
            K_CF_STRING_ENCODING_UTF8,
            0,
        )
    };
    CfRef::from_create(ptr)
}

fn cf_string_to_rust(ptr: *const c_void) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    // SAFETY: caller provides a valid CFStringRef.
    let len = unsafe { CFStringGetLength(ptr) };
    let cap = unsafe { CFStringGetMaximumSizeForEncoding(len, K_CF_STRING_ENCODING_UTF8) } + 1;
    if cap <= 0 {
        return None;
    }
    let mut buf = vec![0u8; cap as usize];
    let ok = unsafe {
        CFStringGetCString(
            ptr,
            buf.as_mut_ptr().cast::<c_char>(),
            cap,
            K_CF_STRING_ENCODING_UTF8,
        )
    };
    if ok == 0 {
        return None;
    }
    let cstr = unsafe { CStr::from_ptr(buf.as_ptr().cast::<c_char>()) };
    cstr.to_str().ok().map(str::to_owned)
}

fn cf_number_u32(ptr: *const c_void) -> Option<u32> {
    if ptr.is_null() {
        return None;
    }
    // SAFETY: verify CFNumber type before reading kCFNumberSInt64Type (4).
    if unsafe { CFGetTypeID(ptr) != CFNumberGetTypeID() } {
        return None;
    }
    let mut val: i64 = 0;
    let ok = unsafe { CFNumberGetValue(ptr, 4, (&mut val as *mut i64).cast::<c_void>()) };
    if ok == 0 {
        return None;
    }
    u32::try_from(val).ok()
}

fn cf_entitlements_dict(ptr: *const c_void) -> Option<Vec<(String, bool)>> {
    if ptr.is_null() {
        return None;
    }
    // SAFETY: caller guarantees ptr is a CFDictionaryRef from SecCodeCopySigningInformation.
    let count = unsafe { CFDictionaryGetCount(ptr) };
    if count < 0 {
        return None;
    }
    let n = count as usize;
    if n == 0 {
        return Some(Vec::new());
    }
    let mut keys = vec![ptr::null(); n];
    let mut values = vec![ptr::null(); n];
    unsafe { CFDictionaryGetKeysAndValues(ptr, keys.as_mut_ptr(), values.as_mut_ptr()) };
    let mut out = Vec::with_capacity(n);
    for i in 0..n {
        let key = cf_string_to_rust(keys[i])?;
        let val_ptr = values[i];
        let is_bool = !val_ptr.is_null() && unsafe { CFGetTypeID(val_ptr) == CFBooleanGetTypeID() };
        let val = is_bool && unsafe { CFBooleanGetValue(val_ptr) != 0 };
        out.push((key, val));
    }
    Some(out)
}

fn self_leaf_certificate_sha1() -> Option<String> {
    static CACHE: OnceLock<Option<String>> = OnceLock::new();
    CACHE
        .get_or_init(|| {
            let mut self_code: *const c_void = ptr::null();
            if unsafe { SecCodeCopySelf(0, &mut self_code) } != ERR_SEC_SUCCESS {
                return None;
            }
            let self_code = CfRef::from_create(self_code)?;

            let mut static_code: *const c_void = ptr::null();
            if unsafe { SecCodeCopyStaticCode(self_code.as_ptr(), 0, &mut static_code) }
                != ERR_SEC_SUCCESS
            {
                return None;
            }
            let static_code = CfRef::from_create(static_code)?;

            let mut info_ptr: *const c_void = ptr::null();
            if unsafe {
                SecCodeCopySigningInformation(
                    static_code.as_ptr(),
                    K_SEC_CS_SIGNING_INFORMATION,
                    &mut info_ptr,
                )
            } != ERR_SEC_SUCCESS
            {
                return None;
            }
            let info = CfRef::from_create(info_ptr)?;
            let certs = unsafe { CFDictionaryGetValue(info.as_ptr(), kSecCodeInfoCertificates) };
            if certs.is_null() || unsafe { CFArrayGetCount(certs) } <= 0 {
                return None;
            }
            let leaf = unsafe { CFArrayGetValueAtIndex(certs, 0) };
            let der = CfRef::from_create(unsafe { SecCertificateCopyData(leaf) })?;
            let bytes_ptr = unsafe { CFDataGetBytePtr(der.as_ptr()) };
            let len = unsafe { CFDataGetLength(der.as_ptr()) };
            if bytes_ptr.is_null() || len <= 0 {
                return None;
            }
            let mut digest = [0u8; 20];
            unsafe {
                CC_SHA1(
                    bytes_ptr.cast::<c_void>(),
                    u32::try_from(len).ok()?,
                    digest.as_mut_ptr(),
                );
            }
            let mut hex = String::with_capacity(40);
            for b in digest {
                use std::fmt::Write;
                let _ = write!(&mut hex, "{b:02x}");
            }
            Some(hex)
        })
        .clone()
}

pub(crate) fn verify_peer(fd: c_int, peer: PeerKind) -> Result<(), FileError> {
    let mut uid: libc::uid_t = 0;
    let mut gid: libc::gid_t = 0;
    if unsafe { libc::getpeereid(fd, &mut uid, &mut gid) } != 0 || uid != unsafe { libc::geteuid() }
    {
        return Err(FileError::PermissionDenied);
    }

    let mut token = [0u32; 8];
    let mut len = mem::size_of_val(&token) as libc::socklen_t;
    if unsafe {
        libc::getsockopt(
            fd,
            SOL_LOCAL,
            LOCAL_PEERTOKEN,
            token.as_mut_ptr().cast::<c_void>(),
            &mut len,
        )
    } != 0
        || len as usize != mem::size_of_val(&token)
    {
        return Err(FileError::PermissionDenied);
    }

    let leaf_sha1 = self_leaf_certificate_sha1().ok_or(FileError::PermissionDenied)?;
    let rule = peer_requirement_string(peer, &leaf_sha1).ok_or(FileError::PermissionDenied)?;
    let rule_cf = cf_string(&rule).ok_or(FileError::PermissionDenied)?;

    let token_bytes = unsafe {
        std::slice::from_raw_parts(token.as_ptr().cast::<u8>(), mem::size_of_val(&token))
    };
    let token_data = CfRef::from_create(unsafe {
        CFDataCreate(
            ptr::null(),
            token_bytes.as_ptr(),
            token_bytes.len() as isize,
        )
    })
    .ok_or(FileError::PermissionDenied)?;

    let keys = [unsafe { kSecGuestAttributeAudit }];
    let values = [token_data.as_ptr()];
    let attrs = CfRef::from_create(unsafe {
        CFDictionaryCreate(
            ptr::null(),
            keys.as_ptr(),
            values.as_ptr(),
            1,
            &kCFTypeDictionaryKeyCallBacks,
            &kCFTypeDictionaryValueCallBacks,
        )
    })
    .ok_or(FileError::PermissionDenied)?;

    let mut guest_ptr: *const c_void = ptr::null();
    if unsafe { SecCodeCopyGuestWithAttributes(ptr::null(), attrs.as_ptr(), 0, &mut guest_ptr) }
        != ERR_SEC_SUCCESS
    {
        return Err(FileError::PermissionDenied);
    }
    let guest = CfRef::from_create(guest_ptr).ok_or(FileError::PermissionDenied)?;

    let mut req_ptr: *const c_void = ptr::null();
    if unsafe { SecRequirementCreateWithString(rule_cf.as_ptr(), 0, &mut req_ptr) }
        != ERR_SEC_SUCCESS
    {
        return Err(FileError::PermissionDenied);
    }
    let req = CfRef::from_create(req_ptr).ok_or(FileError::PermissionDenied)?;

    if unsafe { SecCodeCheckValidity(guest.as_ptr(), 0, req.as_ptr()) } != ERR_SEC_SUCCESS {
        return Err(FileError::PermissionDenied);
    }

    let mut info_ptr: *const c_void = ptr::null();
    if unsafe {
        SecCodeCopySigningInformation(guest.as_ptr(), K_SEC_CS_DYNAMIC_INFORMATION, &mut info_ptr)
    } != ERR_SEC_SUCCESS
    {
        return Err(FileError::PermissionDenied);
    }
    let info = CfRef::from_create(info_ptr).ok_or(FileError::PermissionDenied)?;
    let static_flags =
        cf_number_u32(unsafe { CFDictionaryGetValue(info.as_ptr(), kSecCodeInfoFlags) })
            .ok_or(FileError::PermissionDenied)?;
    let status = cf_number_u32(unsafe { CFDictionaryGetValue(info.as_ptr(), kSecCodeInfoStatus) })
        .ok_or(FileError::PermissionDenied)?;

    let allow_debug = cfg!(debug_assertions);
    if !has_active_hardened_runtime(static_flags, status, allow_debug) {
        return Err(FileError::PermissionDenied);
    }

    let raw_entitlements = unsafe { CFDictionaryGetValue(info.as_ptr(), kSecCodeInfoEntitlements) };
    let ent_dict_ptr = unsafe { CFDictionaryGetValue(info.as_ptr(), kSecCodeInfoEntitlementsDict) };
    let ent_dict = CfRef::from_get(ent_dict_ptr);
    let ent_vec = ent_dict
        .as_ref()
        .and_then(|d| cf_entitlements_dict(d.as_ptr()));
    if !has_allowed_entitlements(
        peer,
        !raw_entitlements.is_null(),
        ent_vec.as_deref(),
        allow_debug,
    ) {
        return Err(FileError::PermissionDenied);
    }
    Ok(())
}

fn map_errno(err: c_int) -> FileError {
    match err {
        libc::EACCES | libc::EPERM | libc::ELOOP | libc::ENOTDIR => FileError::PermissionDenied,
        libc::EADDRINUSE | libc::EEXIST => FileError::AlreadyExists,
        libc::ENOENT => FileError::NotFound,
        libc::EINVAL | libc::ENAMETOOLONG => FileError::InvalidReference,
        libc::EMSGSIZE => FileError::TooLarge,
        _ => FileError::Io,
    }
}

fn last_errno() -> c_int {
    std::io::Error::last_os_error()
        .raw_os_error()
        .unwrap_or(libc::EIO)
}

fn ensure_private_dir(dir: &Path) -> Result<(), FileError> {
    let dir_c =
        CString::new(dir.to_string_lossy().as_bytes()).map_err(|_| FileError::InvalidReference)?;
    let mut info = MaybeUninit::<libc::stat>::uninit();
    if unsafe { libc::lstat(dir_c.as_ptr(), info.as_mut_ptr()) } != 0 {
        let err = last_errno();
        if err != libc::ENOENT {
            return Err(map_errno(err));
        }
        if let Some(parent) = dir.parent()
            && !parent.as_os_str().is_empty()
            && parent != Path::new("/")
            && let Ok(parent_c) = CString::new(parent.to_string_lossy().as_bytes())
        {
            unsafe { libc::mkdir(parent_c.as_ptr(), 0o700) };
        }
        if unsafe { libc::mkdir(dir_c.as_ptr(), 0o700) } != 0 {
            let mk_err = last_errno();
            if mk_err != libc::EEXIST {
                return Err(map_errno(mk_err));
            }
        }
    }
    let dir_fd = unsafe {
        libc::open(
            dir_c.as_ptr(),
            libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC,
        )
    };
    if dir_fd < 0 {
        let err = last_errno();
        return Err(match err {
            libc::ENOTDIR | libc::ELOOP | libc::EACCES | libc::EPERM => FileError::PermissionDenied,
            _ => map_errno(err),
        });
    }
    let mut stat_buf = MaybeUninit::<libc::stat>::uninit();
    let fstat_ok = unsafe { libc::fstat(dir_fd, stat_buf.as_mut_ptr()) } == 0;
    let fstat_err = last_errno();
    unsafe { libc::close(dir_fd) };
    if !fstat_ok {
        return Err(map_errno(fstat_err));
    }
    let dir_info = unsafe { stat_buf.assume_init() };
    if (dir_info.st_mode & libc::S_IFMT) != libc::S_IFDIR
        || dir_info.st_uid != unsafe { libc::geteuid() }
        || (dir_info.st_mode & 0o777) != 0o700
    {
        return Err(FileError::PermissionDenied);
    }
    Ok(())
}

pub(crate) fn socket_path_in(dir: &Path, endpoint: &str) -> Result<PathBuf, FileError> {
    validate_endpoint(endpoint)?;
    ensure_private_dir(dir)?;
    let path = dir.join(endpoint);
    let probe: libc::sockaddr_un = unsafe { mem::zeroed() };
    if path.to_string_lossy().len() + 1 > probe.sun_path.len() {
        return Err(FileError::InvalidReference);
    }
    Ok(path)
}

fn default_socket_path(endpoint: &str) -> Result<PathBuf, FileError> {
    validate_endpoint(endpoint)?;
    let pw = unsafe { libc::getpwuid(libc::getuid()) };
    if pw.is_null() || unsafe { (*pw).pw_dir }.is_null() {
        return Err(FileError::PermissionDenied);
    }
    let home = unsafe { CStr::from_ptr((*pw).pw_dir) }
        .to_str()
        .map_err(|_| FileError::PermissionDenied)?;
    let dir = PathBuf::from(format!("{home}{IPC_HOME_RELATIVE_DIRECTORY}"));
    socket_path_in(&dir, endpoint)
}

fn make_sockaddr_un(path: &Path) -> Result<(libc::sockaddr_un, libc::socklen_t), FileError> {
    let bytes = path.to_string_lossy();
    let mut addr: libc::sockaddr_un = unsafe { mem::zeroed() };
    if bytes.len() + 1 > addr.sun_path.len() {
        return Err(FileError::InvalidReference);
    }
    for (i, b) in bytes.bytes().enumerate() {
        addr.sun_path[i] = b as c_char;
    }
    addr.sun_family = libc::AF_UNIX as libc::sa_family_t;
    addr.sun_len = mem::size_of::<libc::sockaddr_un>() as u8;
    Ok((addr, mem::size_of::<libc::sockaddr_un>() as libc::socklen_t))
}

fn configure_socket(fd: c_int) -> Result<(), FileError> {
    let enabled: c_int = 1;
    if unsafe { libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC) } != 0
        || unsafe {
            libc::setsockopt(
                fd,
                libc::SOL_SOCKET,
                libc::SO_NOSIGPIPE,
                (&enabled as *const c_int).cast::<c_void>(),
                mem::size_of::<c_int>() as libc::socklen_t,
            )
        } != 0
    {
        return Err(map_errno(last_errno()));
    }
    Ok(())
}

struct FdRead(c_int);

impl std::io::Read for FdRead {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let n = unsafe { libc::read(self.0, buf.as_mut_ptr().cast::<c_void>(), buf.len()) };
        if n < 0 {
            Err(std::io::Error::last_os_error())
        } else {
            Ok(n as usize)
        }
    }
}

struct FdWrite(c_int);

impl std::io::Write for FdWrite {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        let n = unsafe { libc::write(self.0, buf.as_ptr().cast::<c_void>(), buf.len()) };
        if n < 0 {
            Err(std::io::Error::last_os_error())
        } else {
            Ok(n as usize)
        }
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

struct SendRequest {
    bytes: Zeroizing<Vec<u8>>,
    done: mpsc::SyncSender<Result<(), FileError>>,
}

struct Connection {
    id: String,
    endpoint: String,
    fd: c_int,
    generation: u64,
    closed: AtomicBool,
    close_lock: Mutex<bool>,
    events_lock: Mutex<usize>,
    events_cv: Condvar,
    write_tx: Mutex<Option<mpsc::Sender<SendRequest>>>,
}

impl Connection {
    fn new(id: String, endpoint: String, fd: c_int, generation: u64) -> Arc<Self> {
        let (tx, rx) = mpsc::channel::<SendRequest>();
        let conn = Arc::new(Self {
            id,
            endpoint,
            fd,
            generation,
            closed: AtomicBool::new(false),
            close_lock: Mutex::new(false),
            events_lock: Mutex::new(0),
            events_cv: Condvar::new(),
            write_tx: Mutex::new(Some(tx)),
        });
        let writer_conn = Arc::clone(&conn);
        let _ = thread::Builder::new()
            .name(format!("keeva-ipc-wr-{}", writer_conn.id))
            .spawn(move || {
                let mut writer = FdWrite(writer_conn.fd);
                while let Ok(req) = rx.recv() {
                    if writer_conn.closed.load(Ordering::Acquire) {
                        let _ = req.done.send(Err(FileError::NotFound));
                        continue;
                    }
                    let res = write_frame(&mut writer, &req.bytes);
                    let failed = res.is_err();
                    let _ = req.done.send(res);
                    if failed {
                        writer_conn.stop_io();
                    }
                }
            });
        conn
    }

    fn stop_io(&self) {
        let mut is_closed = self.close_lock.lock().unwrap_or_else(|e| e.into_inner());
        if !*is_closed {
            *is_closed = true;
            self.closed.store(true, Ordering::Release);
            unsafe { libc::shutdown(self.fd, libc::SHUT_RDWR) };
            *self.write_tx.lock().unwrap_or_else(|e| e.into_inner()) = None;
        }
        drop(is_closed);
        self.events_cv.notify_all();
    }

    fn send(&self, bytes: Zeroizing<Vec<u8>>) -> Result<(), FileError> {
        if bytes.len() > MAX_FRAME_SIZE {
            return Err(FileError::TooLarge);
        }
        if self.closed.load(Ordering::Acquire) {
            return Err(FileError::NotFound);
        }
        let tx = self
            .write_tx
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
            .ok_or(FileError::NotFound)?;
        let (done_tx, done_rx) = mpsc::sync_channel(1);
        tx.send(SendRequest {
            bytes,
            done: done_tx,
        })
        .map_err(|_| FileError::NotFound)?;
        done_rx.recv().map_err(|_| FileError::NotFound)?
    }

    fn acquire_event_slot(&self) -> bool {
        let mut pending = self.events_lock.lock().unwrap_or_else(|e| e.into_inner());
        while *pending >= MAX_PENDING_EVENTS && !self.closed.load(Ordering::Acquire) {
            pending = self
                .events_cv
                .wait(pending)
                .unwrap_or_else(|e| e.into_inner());
        }
        if self.closed.load(Ordering::Acquire) {
            return false;
        }
        *pending += 1;
        true
    }

    fn release_event_slot(&self) {
        let mut pending = self.events_lock.lock().unwrap_or_else(|e| e.into_inner());
        *pending = pending.saturating_sub(1);
        self.events_cv.notify_all();
    }
}

impl Drop for Connection {
    fn drop(&mut self) {
        unsafe { libc::close(self.fd) };
    }
}

struct Listener {
    path: PathBuf,
    lock_fd: c_int,
    stop: Arc<AtomicBool>,
    listen_fd: c_int,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl Listener {
    fn bind(path: PathBuf) -> Result<(Self, c_int), FileError> {
        let dir = path.parent().ok_or(FileError::InvalidReference)?;
        let name = path
            .file_name()
            .and_then(|n| n.to_str())
            .ok_or(FileError::InvalidReference)?;
        let lock_path = dir.join(format!(".{name}.lock"));
        let lock_c = CString::new(lock_path.to_string_lossy().as_bytes())
            .map_err(|_| FileError::InvalidReference)?;
        let lock_fd = unsafe {
            libc::open(
                lock_c.as_ptr(),
                libc::O_RDWR
                    | libc::O_CREAT
                    | libc::O_NOFOLLOW
                    | libc::O_CLOEXEC
                    | O_EXLOCK_FLAG
                    | libc::O_NONBLOCK,
                0o600 as libc::c_uint,
            )
        };
        if lock_fd < 0 {
            let err = last_errno();
            return Err(if err == libc::EWOULDBLOCK {
                FileError::AlreadyExists
            } else {
                map_errno(err)
            });
        }
        let mut lock_info = MaybeUninit::<libc::stat>::uninit();
        if unsafe { libc::fstat(lock_fd, lock_info.as_mut_ptr()) } != 0 {
            unsafe { libc::close(lock_fd) };
            return Err(FileError::PermissionDenied);
        }
        let lock_info = unsafe { lock_info.assume_init() };
        if (lock_info.st_mode & libc::S_IFMT) != libc::S_IFREG
            || lock_info.st_uid != unsafe { libc::geteuid() }
        {
            unsafe { libc::close(lock_fd) };
            return Err(FileError::PermissionDenied);
        }

        let path_c = CString::new(path.to_string_lossy().as_bytes()).map_err(|_| {
            unsafe { libc::close(lock_fd) };
            FileError::InvalidReference
        })?;
        let mut st = MaybeUninit::<libc::stat>::uninit();
        if unsafe { libc::lstat(path_c.as_ptr(), st.as_mut_ptr()) } == 0 {
            let st = unsafe { st.assume_init() };
            if st.st_uid != unsafe { libc::geteuid() } {
                unsafe { libc::close(lock_fd) };
                return Err(FileError::PermissionDenied);
            }
            if (st.st_mode & libc::S_IFMT) != libc::S_IFSOCK {
                unsafe { libc::close(lock_fd) };
                return Err(FileError::AlreadyExists);
            }
            if unsafe { libc::unlink(path_c.as_ptr()) } != 0 {
                let err = last_errno();
                unsafe { libc::close(lock_fd) };
                return Err(map_errno(err));
            }
        } else if last_errno() != libc::ENOENT {
            let err = last_errno();
            unsafe { libc::close(lock_fd) };
            return Err(map_errno(err));
        }

        let fd = unsafe { libc::socket(libc::AF_UNIX, libc::SOCK_STREAM, 0) };
        if fd < 0 {
            let err = last_errno();
            unsafe { libc::close(lock_fd) };
            return Err(map_errno(err));
        }
        let init_res = (|| {
            configure_socket(fd)?;
            let (addr, addr_len) = make_sockaddr_un(&path)?;
            if unsafe {
                libc::bind(
                    fd,
                    (&addr as *const libc::sockaddr_un).cast::<libc::sockaddr>(),
                    addr_len,
                )
            } != 0
            {
                return Err(map_errno(last_errno()));
            }
            if unsafe { libc::chmod(path_c.as_ptr(), 0o600) } != 0
                || unsafe { libc::listen(fd, MAX_CONNECTIONS as c_int) } != 0
            {
                return Err(map_errno(last_errno()));
            }
            Ok(())
        })();
        if let Err(err) = init_res {
            unsafe {
                libc::unlink(path_c.as_ptr());
                libc::close(fd);
                libc::close(lock_fd);
            }
            return Err(err);
        }

        Ok((
            Self {
                path,
                lock_fd,
                stop: Arc::new(AtomicBool::new(false)),
                listen_fd: fd,
                thread: Mutex::new(None),
            },
            fd,
        ))
    }

    fn stop(&self) {
        if self.stop.swap(true, Ordering::AcqRel) {
            return;
        }
        if let Ok(path_c) = CString::new(self.path.to_string_lossy().as_bytes()) {
            unsafe { libc::unlink(path_c.as_ptr()) };
        }
        unsafe { libc::shutdown(self.listen_fd, libc::SHUT_RDWR) };
        if let Some(handle) = self.thread.lock().unwrap_or_else(|e| e.into_inner()).take() {
            let _ = handle.join();
        }
        unsafe {
            libc::close(self.listen_fd);
            libc::close(self.lock_fd);
        }
    }
}

impl Drop for Listener {
    fn drop(&mut self) {
        self.stop();
    }
}

type PathResolver = Arc<dyn Fn(&str) -> Result<PathBuf, FileError> + Send + Sync>;
type PeerVerifier = Arc<dyn Fn(c_int) -> Result<(), FileError> + Send + Sync>;

struct Inner {
    generation: u64,
    listeners: HashMap<String, Arc<Listener>>,
    connections: HashMap<String, Arc<Connection>>,
}

pub(crate) struct LocalIpcServer {
    inner: Arc<Mutex<Inner>>,
    next_id: Arc<AtomicU64>,
    on_event: EventSink,
    resolve_path: PathResolver,
    verify_peer: PeerVerifier,
}

impl LocalIpcServer {
    pub(crate) fn new(on_event: EventSink) -> Self {
        Self::with_hooks(
            on_event,
            Arc::new(default_socket_path),
            Arc::new(|fd| verify_peer(fd, PeerKind::Helper)),
        )
    }

    pub(crate) fn with_hooks(
        on_event: EventSink,
        resolve_path: PathResolver,
        verify_peer: PeerVerifier,
    ) -> Self {
        Self {
            inner: Arc::new(Mutex::new(Inner {
                generation: 1,
                listeners: HashMap::new(),
                connections: HashMap::new(),
            })),
            next_id: Arc::new(AtomicU64::new(1)),
            on_event,
            resolve_path,
            verify_peer,
        }
    }

    pub(crate) fn listen(&self, endpoint: &str) -> Result<(), FileError> {
        validate_endpoint(endpoint)?;
        let path = (self.resolve_path)(endpoint)?;
        let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        if guard.listeners.contains_key(endpoint) {
            return Err(FileError::AlreadyExists);
        }
        let (listener, listen_fd) = Listener::bind(path)?;
        let listener = Arc::new(listener);
        let stop = Arc::clone(&listener.stop);
        let endpoint_owned = endpoint.to_owned();
        let inner_ref = Arc::clone(&self.inner);
        let next_id_ref = Arc::clone(&self.next_id);
        let on_event = Arc::clone(&self.on_event);
        let verify_peer = Arc::clone(&self.verify_peer);
        let generation = guard.generation;

        let handle = thread::Builder::new()
            .name(format!("keeva-ipc-acc-{endpoint_owned}"))
            .spawn(move || {
                accept_loop(
                    listen_fd,
                    stop,
                    endpoint_owned,
                    generation,
                    inner_ref,
                    next_id_ref,
                    on_event,
                    verify_peer,
                );
            })
            .map_err(|_| FileError::Io)?;
        *listener.thread.lock().unwrap_or_else(|e| e.into_inner()) = Some(handle);
        guard.listeners.insert(endpoint.to_owned(), listener);
        Ok(())
    }

    pub(crate) fn stop(&self, endpoint: &str) -> Result<(), FileError> {
        validate_endpoint(endpoint)?;
        let listener = {
            let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let listener = guard
                .listeners
                .remove(endpoint)
                .ok_or(FileError::NotFound)?;
            for conn in guard.connections.values() {
                if conn.endpoint == endpoint {
                    conn.stop_io();
                }
            }
            listener
        };
        listener.stop();
        Ok(())
    }

    pub(crate) fn send(
        &self,
        connection_id: &str,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<(), FileError> {
        if bytes.len() > MAX_FRAME_SIZE {
            return Err(FileError::TooLarge);
        }
        let conn = self
            .inner
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .connections
            .get(connection_id)
            .cloned()
            .ok_or(FileError::NotFound)?;
        conn.send(bytes)
    }

    pub(crate) fn close(&self, connection_id: &str) -> Result<(), FileError> {
        let conn = self
            .inner
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .connections
            .remove(connection_id)
            .ok_or(FileError::NotFound)?;
        conn.stop_io();
        Ok(())
    }

    pub(crate) fn shutdown(&self) {
        let listeners: Vec<Arc<Listener>> = {
            let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            guard.generation += 1;
            for conn in guard.connections.values() {
                conn.stop_io();
            }
            guard.connections.clear();
            guard.listeners.drain().map(|(_, l)| l).collect()
        };
        for listener in listeners {
            listener.stop();
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn accept_loop(
    listen_fd: c_int,
    stop: Arc<AtomicBool>,
    endpoint: String,
    generation: u64,
    inner: Arc<Mutex<Inner>>,
    next_id: Arc<AtomicU64>,
    on_event: EventSink,
    verify_peer: PeerVerifier,
) {
    while !stop.load(Ordering::Acquire) {
        let mut pfd = libc::pollfd {
            fd: listen_fd,
            events: libc::POLLIN,
            revents: 0,
        };
        let rc = unsafe { libc::poll(&mut pfd, 1, 100) };
        if rc < 0 {
            if last_errno() == libc::EINTR {
                continue;
            }
            break;
        }
        if rc == 0 || (pfd.revents & libc::POLLIN) == 0 {
            continue;
        }
        let client_fd = unsafe { libc::accept(listen_fd, ptr::null_mut(), ptr::null_mut()) };
        if client_fd < 0 {
            continue;
        }
        let conn = {
            let mut guard = inner.lock().unwrap_or_else(|e| e.into_inner());
            if guard.generation != generation
                || !guard.listeners.contains_key(&endpoint)
                || guard.connections.len() >= MAX_CONNECTIONS
            {
                unsafe { libc::close(client_fd) };
                continue;
            }
            let id = format!("ipc-{}", next_id.fetch_add(1, Ordering::Relaxed));
            let conn = Connection::new(id.clone(), endpoint.clone(), client_fd, generation);
            guard.connections.insert(id, Arc::clone(&conn));
            conn
        };
        let inner_ref = Arc::clone(&inner);
        let on_event_ref = Arc::clone(&on_event);
        let verify_peer_ref = Arc::clone(&verify_peer);
        let _ = thread::Builder::new()
            .name(format!("keeva-ipc-rd-{}", conn.id))
            .spawn(move || serve_connection(conn, inner_ref, on_event_ref, verify_peer_ref));
    }
}

fn serve_connection(
    conn: Arc<Connection>,
    inner: Arc<Mutex<Inner>>,
    on_event: EventSink,
    verify_peer: PeerVerifier,
) {
    let mut announced = false;
    let run = (|| -> Result<(), FileError> {
        configure_socket(conn.fd)?;
        let timeout = libc::timeval {
            tv_sec: 2,
            tv_usec: 0,
        };
        if unsafe { libc::fcntl(conn.fd, libc::F_SETFL, 0) } != 0
            || unsafe {
                libc::setsockopt(
                    conn.fd,
                    libc::SOL_SOCKET,
                    libc::SO_SNDTIMEO,
                    (&timeout as *const libc::timeval).cast::<c_void>(),
                    mem::size_of::<libc::timeval>() as libc::socklen_t,
                )
            } != 0
        {
            return Err(map_errno(last_errno()));
        }
        verify_peer(conn.fd)?;
        if !conn.acquire_event_slot() {
            return Ok(());
        }
        let still_active = {
            let guard = inner.lock().unwrap_or_else(|e| e.into_inner());
            !conn.closed.load(Ordering::Acquire) && guard.generation == conn.generation
        };
        if still_active {
            on_event(LocalIpcEvent::Connected {
                connection_id: conn.id.clone(),
                peer: PEER_HELPER_MACOS.to_owned(),
            });
            announced = true;
        }
        conn.release_event_slot();
        if !announced {
            return Ok(());
        }
        let mut reader = FdRead(conn.fd);
        while let Some(bytes) = read_frame(&mut reader)? {
            if !conn.acquire_event_slot() {
                break;
            }
            let still_active = {
                let guard = inner.lock().unwrap_or_else(|e| e.into_inner());
                !conn.closed.load(Ordering::Acquire) && guard.generation == conn.generation
            };
            if still_active {
                on_event(LocalIpcEvent::Message {
                    connection_id: conn.id.clone(),
                    bytes,
                });
            }
            conn.release_event_slot();
            if !still_active {
                break;
            }
        }
        Ok(())
    })();
    let _ = run;
    conn.stop_io();
    let same_gen = {
        let mut guard = inner.lock().unwrap_or_else(|e| e.into_inner());
        guard.connections.remove(&conn.id);
        guard.generation == conn.generation
    };
    if announced && same_gen {
        on_event(LocalIpcEvent::Disconnected {
            connection_id: conn.id.clone(),
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    use std::time::Duration;

    fn socketpair() -> (c_int, c_int) {
        let mut fds = [-1 as c_int; 2];
        assert_eq!(
            unsafe { libc::socketpair(libc::AF_UNIX, libc::SOCK_STREAM, 0, fds.as_mut_ptr()) },
            0
        );
        (fds[0], fds[1])
    }

    fn connect_client(path: &Path) -> c_int {
        let fd = unsafe { libc::socket(libc::AF_UNIX, libc::SOCK_STREAM, 0) };
        assert!(fd >= 0);
        let (addr, addr_len) = make_sockaddr_un(path).unwrap();
        assert_eq!(
            unsafe {
                libc::connect(
                    fd,
                    (&addr as *const libc::sockaddr_un).cast::<libc::sockaddr>(),
                    addr_len,
                )
            },
            0
        );
        fd
    }

    #[test]
    fn peer_requirement_pins_identifier_and_leaf_sha1() {
        let hash = "a1b2c3d4".repeat(5);
        let rule = peer_requirement_string(PeerKind::Helper, &hash.to_ascii_uppercase()).unwrap();
        assert_eq!(
            rule,
            format!("identifier \"tech.taicheng.keeva.bridge\" and certificate leaf = H\"{hash}\"")
        );
        let cf = cf_string(&rule).unwrap();
        let mut req: *const c_void = ptr::null();
        assert_eq!(
            unsafe { SecRequirementCreateWithString(cf.as_ptr(), 0, &mut req) },
            ERR_SEC_SUCCESS
        );
        assert!(CfRef::from_create(req).is_some());

        assert!(peer_requirement_string(PeerKind::Helper, "").is_none());
        assert!(peer_requirement_string(PeerKind::Helper, "abcd").is_none());
        assert!(peer_requirement_string(PeerKind::Helper, &"g".repeat(40)).is_none());
    }

    #[test]
    fn hardened_runtime_and_entitlement_policies_match_swift_contract() {
        let valid_rt = CS_VALID | CS_DYNAMIC_RUNTIME;
        assert!(has_active_hardened_runtime(
            CS_RUNTIME_STATIC,
            valid_rt,
            false
        ));
        assert!(!has_active_hardened_runtime(0, valid_rt, false));
        assert!(!has_active_hardened_runtime(
            CS_RUNTIME_STATIC,
            CS_DYNAMIC_RUNTIME,
            false
        ));
        assert!(!has_active_hardened_runtime(
            CS_RUNTIME_STATIC,
            CS_VALID,
            false
        ));
        assert!(!has_active_hardened_runtime(
            CS_RUNTIME_STATIC,
            valid_rt | CS_DEBUGGED,
            false
        ));
        assert!(!has_active_hardened_runtime(
            CS_RUNTIME_STATIC,
            valid_rt | CS_GET_TASK_ALLOW,
            false
        ));
        assert!(has_active_hardened_runtime(
            CS_RUNTIME_STATIC,
            valid_rt | CS_DEBUGGED,
            true
        ));
        assert!(has_active_hardened_runtime(
            CS_RUNTIME_STATIC,
            valid_rt | CS_GET_TASK_ALLOW,
            true
        ));

        let lv = vec![(
            "com.apple.security.cs.disable-library-validation".to_owned(),
            true,
        )];
        let debug_app = vec![
            ("com.apple.security.get-task-allow".to_owned(), true),
            ("com.apple.security.cs.allow-jit".to_owned(), true),
            (
                "com.apple.security.cs.disable-library-validation".to_owned(),
                true,
            ),
        ];
        let debug_helper = vec![("com.apple.security.get-task-allow".to_owned(), true)];
        let dyld_env = vec![(
            "com.apple.security.cs.allow-dyld-environment-variables".to_owned(),
            true,
        )];
        assert!(has_allowed_entitlements(
            PeerKind::App,
            true,
            Some(&lv),
            false
        ));
        assert!(has_allowed_entitlements(PeerKind::App, false, None, false));
        assert!(has_allowed_entitlements(
            PeerKind::Helper,
            true,
            Some(&[]),
            false
        ));
        assert!(!has_allowed_entitlements(
            PeerKind::Helper,
            true,
            Some(&lv),
            false
        ));
        assert!(!has_allowed_entitlements(
            PeerKind::App,
            true,
            Some(&debug_app),
            false
        ));
        assert!(!has_allowed_entitlements(
            PeerKind::Helper,
            true,
            Some(&debug_helper),
            false
        ));
        assert!(!has_allowed_entitlements(PeerKind::App, true, None, false));
        assert!(!has_allowed_entitlements(
            PeerKind::App,
            true,
            Some(&dyld_env),
            true
        ));
        assert!(has_allowed_entitlements(
            PeerKind::App,
            true,
            Some(&debug_app),
            true
        ));
        assert!(has_allowed_entitlements(
            PeerKind::Helper,
            true,
            Some(&debug_helper),
            true
        ));
    }

    #[test]
    fn dynamic_signing_information_reports_code_status() {
        let mut self_code: *const c_void = ptr::null();
        assert_eq!(
            unsafe { SecCodeCopySelf(0, &mut self_code) },
            ERR_SEC_SUCCESS
        );
        let self_code = CfRef::from_create(self_code).unwrap();

        let mut info_ptr: *const c_void = ptr::null();
        assert_eq!(
            unsafe {
                SecCodeCopySigningInformation(
                    self_code.as_ptr(),
                    K_SEC_CS_DYNAMIC_INFORMATION,
                    &mut info_ptr,
                )
            },
            ERR_SEC_SUCCESS
        );
        let info = CfRef::from_create(info_ptr).unwrap();
        let status =
            cf_number_u32(unsafe { CFDictionaryGetValue(info.as_ptr(), kSecCodeInfoStatus) });
        assert!(
            matches!(status, Some(code) if code != 0),
            "expected non-zero kSecCodeInfoStatus, got {status:?}"
        );
    }

    #[test]
    fn empty_entitlements_dict_returns_empty_vec() {
        let empty = CfRef::from_create(unsafe {
            CFDictionaryCreate(
                ptr::null(),
                ptr::null(),
                ptr::null(),
                0,
                &kCFTypeDictionaryKeyCallBacks,
                &kCFTypeDictionaryValueCallBacks,
            )
        })
        .unwrap();
        assert_eq!(cf_entitlements_dict(empty.as_ptr()), Some(Vec::new()));
    }

    #[test]
    fn unsigned_test_binary_cannot_pass_peer_verification() {
        let (a, b) = socketpair();
        assert_eq!(
            verify_peer(a, PeerKind::Helper),
            Err(FileError::PermissionDenied)
        );
        assert_eq!(
            verify_peer(b, PeerKind::App),
            Err(FileError::PermissionDenied)
        );
        unsafe {
            libc::close(a);
            libc::close(b);
        }
    }

    #[test]
    fn endpoints_and_directories_enforce_private_permissions() {
        for bad in [
            "../outside",
            "/outside",
            ".",
            "..",
            "",
            "a/b",
            "a\\b",
            "a\0b",
        ] {
            assert_eq!(validate_endpoint(bad), Err(FileError::InvalidReference));
        }

        let base = tempfile::tempdir().unwrap();
        let ipc_dir = base.path().join("ipc");
        let path_a = socket_path_in(&ipc_dir, "fixture").unwrap();
        assert_eq!(path_a, ipc_dir.join("fixture"));
        assert_eq!(
            std::fs::metadata(&ipc_dir).unwrap().permissions().mode() & 0o777,
            0o700
        );

        let symlink_dir = base.path().join("symlink-ipc");
        std::os::unix::fs::symlink(&ipc_dir, &symlink_dir).unwrap();
        assert_eq!(
            socket_path_in(&symlink_dir, "fixture"),
            Err(FileError::PermissionDenied)
        );

        let bad_mode = base.path().join("badmode");
        std::fs::create_dir(&bad_mode).unwrap();
        std::fs::set_permissions(&bad_mode, std::fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(
            socket_path_in(&bad_mode, "fixture"),
            Err(FileError::PermissionDenied)
        );

        std::fs::write(&path_a, [1u8]).unwrap();
        let dir_for_hook = ipc_dir.clone();
        let server = LocalIpcServer::with_hooks(
            Arc::new(|_| {}),
            Arc::new(move |ep| socket_path_in(&dir_for_hook, ep)),
            Arc::new(|_| Ok(())),
        );
        assert_eq!(server.listen("fixture"), Err(FileError::AlreadyExists));
        server.shutdown();
    }

    #[test]
    fn listen_accept_send_avoids_head_of_line_blocking_and_cleans_up() {
        let base = tempfile::tempdir().unwrap();
        let ipc_dir = base.path().join("s");
        let (tx, rx) = mpsc::channel::<LocalIpcEvent>();
        let dir_for_hook = ipc_dir.clone();
        let server = LocalIpcServer::with_hooks(
            Arc::new(move |event| {
                let _ = tx.send(event);
            }),
            Arc::new(move |ep| socket_path_in(&dir_for_hook, ep)),
            Arc::new(|_| Ok(())),
        );
        server.listen("fixture").unwrap();
        let path = socket_path_in(&ipc_dir, "fixture").unwrap();
        let client_a = connect_client(&path);
        let client_b = connect_client(&path);

        let mut ids = Vec::new();
        for _ in 0..2 {
            match rx.recv_timeout(Duration::from_secs(3)).unwrap() {
                LocalIpcEvent::Connected { connection_id, .. } => ids.push(connection_id),
                other => panic!("expected Connected, got {other:?}"),
            }
        }

        let mut writer_b = FdWrite(client_b);
        write_frame(&mut writer_b, &[9, 8, 7]).unwrap();
        match rx.recv_timeout(Duration::from_secs(3)).unwrap() {
            LocalIpcEvent::Message { bytes, .. } => assert_eq!(bytes.as_slice(), &[9, 8, 7]),
            other => panic!("expected Message, got {other:?}"),
        }

        let small: c_int = 1024;
        unsafe {
            libc::setsockopt(
                client_a,
                libc::SOL_SOCKET,
                libc::SO_RCVBUF,
                (&small as *const c_int).cast::<c_void>(),
                mem::size_of::<c_int>() as libc::socklen_t,
            );
            libc::setsockopt(
                client_a,
                libc::SOL_SOCKET,
                libc::SO_SNDBUF,
                (&small as *const c_int).cast::<c_void>(),
                mem::size_of::<c_int>() as libc::socklen_t,
            );
        }
        let server_arc = Arc::new(server);
        let s1 = Arc::clone(&server_arc);
        let id_a1 = ids[0].clone();
        let t1 = thread::spawn(move || {
            let _ = s1.send(&id_a1, Zeroizing::new(vec![0xAAu8; 64 * 1024]));
            let _ = s1.send(&id_a1, Zeroizing::new(vec![0xAAu8; 64 * 1024]));
        });
        server_arc
            .send(&ids[1], Zeroizing::new(vec![1, 2, 3]))
            .unwrap();
        let mut reader_b = FdRead(client_b);
        assert_eq!(
            read_frame(&mut reader_b).unwrap().unwrap().as_slice(),
            &[1, 2, 3]
        );

        server_arc.stop("fixture").unwrap();
        let _ = t1.join();
        unsafe {
            libc::close(client_a);
            libc::close(client_b);
        }
        assert_eq!(
            server_arc.send("missing", Zeroizing::new(vec![1])),
            Err(FileError::NotFound)
        );
        assert_eq!(server_arc.close("missing"), Err(FileError::NotFound));
        assert_eq!(server_arc.stop("ipc.sock"), Err(FileError::NotFound));
        server_arc.shutdown();
    }
}
