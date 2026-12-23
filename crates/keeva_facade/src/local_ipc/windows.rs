//! Windows Named Pipe local IPC server with SDDL + SID + Authenticode peer verification.
//!
//! Mirrors `app/windows/runner/local_ipc.cpp` and `local_ipc_transport.cpp`.

use std::collections::HashMap;
use std::ffi::c_void;
use std::mem;
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, mpsc};
use std::thread::{self, JoinHandle};

use keeva_platform::{FileError, LocalIpcEvent};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use super::framing::encode_frame;
use super::{
    EventSink, MAX_CONNECTIONS, MAX_FRAME_SIZE, PEER_HELPER_DESKTOP, SEND_TIMEOUT_MS,
    validate_endpoint,
};

type Handle = *mut c_void;
type Bool = i32;
type Dword = u32;
type Long = i32;

const INVALID_HANDLE_VALUE: Handle = (-1isize) as Handle;
const FALSE: Bool = 0;
const PIPE_ACCESS_DUPLEX: Dword = 0x0000_0003;
const FILE_FLAG_OVERLAPPED: Dword = 0x4000_0000;
const FILE_FLAG_FIRST_PIPE_INSTANCE: Dword = 0x0008_0000;
const PIPE_TYPE_BYTE: Dword = 0x0000_0000;
const PIPE_READMODE_BYTE: Dword = 0x0000_0000;
const PIPE_WAIT: Dword = 0x0000_0000;
const PIPE_REJECT_REMOTE_CLIENTS: Dword = 0x0000_0008;
const PIPE_UNLIMITED_INSTANCES: Dword = 255;
const PIPE_BUFFER_BYTES: Dword = 64 * 1024;
const SDDL_REVISION_1: Dword = 1;
const TOKEN_QUERY: Dword = 0x0008;
const TOKEN_USER_CLASS: Dword = 1;
const PROCESS_QUERY_LIMITED_INFORMATION: Dword = 0x1000;
const ERROR_PIPE_CONNECTED: Dword = 535;
const ERROR_IO_PENDING: Dword = 997;
const ERROR_ACCESS_DENIED: Dword = 5;
const ERROR_ALREADY_EXISTS: Dword = 183;
const ERROR_PIPE_BUSY: Dword = 231;
const ERROR_FILE_NOT_FOUND: Dword = 2;
const ERROR_PATH_NOT_FOUND: Dword = 3;
const ERROR_OPERATION_ABORTED: Dword = 995;
const ERROR_INSUFFICIENT_BUFFER: Dword = 122;
const WAIT_OBJECT_0: Dword = 0;
const INFINITE: Dword = 0xFFFF_FFFF;
const CERT_QUERY_OBJECT_FILE: Dword = 1;
const CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED: Dword = 1024;
const CERT_QUERY_FORMAT_FLAG_BINARY: Dword = 2;
const CMSG_SIGNER_INFO_PARAM: Dword = 6;
const CERT_FIND_SUBJECT_CERT: Dword = 0x000B_0000;
const X509_ASN_ENCODING: Dword = 1;
const PKCS_7_ASN_ENCODING: Dword = 0x0001_0000;
const CERT_SHA1_HASH_PROP_ID: Dword = 3;
const WTD_UI_NONE: Dword = 2;
const WTD_REVOKE_NONE: Dword = 0;
const WTD_CHOICE_FILE: Dword = 1;
const WTD_STATEACTION_VERIFY: Dword = 1;
const WTD_STATEACTION_CLOSE: Dword = 2;
const HELPER_BINARY_NAME: &str = "KeevaNativeMessagingHost.exe";

#[repr(C)]
struct SecurityAttributes {
    n_length: Dword,
    lp_security_descriptor: *mut c_void,
    b_inherit_handle: Bool,
}

#[repr(C)]
struct Overlapped {
    internal: usize,
    internal_high: usize,
    offset: Dword,
    offset_high: Dword,
    h_event: Handle,
}

#[repr(C)]
struct SidAndAttributes {
    sid: *mut c_void,
    attributes: Dword,
}

#[repr(C)]
struct TokenUser {
    user: SidAndAttributes,
}

#[repr(C)]
struct Guid {
    data1: u32,
    data2: u16,
    data3: u16,
    data4: [u8; 8],
}

#[repr(C)]
struct WintrustFileInfo {
    cb_struct: Dword,
    pcwsz_file_path: *const u16,
    h_file: Handle,
    pg_known_subject: *mut Guid,
}

#[repr(C)]
struct WintrustData {
    cb_struct: Dword,
    p_policy_callback_data: *mut c_void,
    p_sip_client_data: *mut c_void,
    dw_ui_choice: Dword,
    fdw_revocation_checks: Dword,
    dw_union_choice: Dword,
    p_file: *mut WintrustFileInfo,
    dw_state_action: Dword,
    h_wvt_state_data: Handle,
    pwsz_url_reference: *mut u16,
    dw_prov_flags: Dword,
    dw_ui_context: Dword,
    p_signature_settings: *mut c_void,
}

const WINTRUST_ACTION_GENERIC_VERIFY_V2: Guid = Guid {
    data1: 0x00AA_C56B,
    data2: 0xCD44,
    data3: 0x11D0,
    data4: [0x8C, 0xC2, 0x00, 0xC0, 0x4F, 0xC2, 0x95, 0xEE],
};

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CloseHandle(h: Handle) -> Bool;
    fn CreateEventW(
        sa: *mut SecurityAttributes,
        manual: Bool,
        initial: Bool,
        name: *const u16,
    ) -> Handle;
    fn SetEvent(h: Handle) -> Bool;
    fn CreateNamedPipeW(
        name: *const u16,
        open_mode: Dword,
        pipe_mode: Dword,
        max_instances: Dword,
        out_buf: Dword,
        in_buf: Dword,
        timeout: Dword,
        sa: *mut SecurityAttributes,
    ) -> Handle;
    fn ConnectNamedPipe(pipe: Handle, ov: *mut Overlapped) -> Bool;
    fn DisconnectNamedPipe(pipe: Handle) -> Bool;
    fn ReadFile(
        pipe: Handle,
        buf: *mut u8,
        len: Dword,
        read: *mut Dword,
        ov: *mut Overlapped,
    ) -> Bool;
    fn WriteFile(
        pipe: Handle,
        buf: *const u8,
        len: Dword,
        written: *mut Dword,
        ov: *mut Overlapped,
    ) -> Bool;
    fn GetOverlappedResult(
        pipe: Handle,
        ov: *mut Overlapped,
        transferred: *mut Dword,
        wait: Bool,
    ) -> Bool;
    fn CancelIoEx(pipe: Handle, ov: *mut Overlapped) -> Bool;
    fn WaitForSingleObject(h: Handle, ms: Dword) -> Dword;
    fn WaitForMultipleObjects(
        count: Dword,
        handles: *const Handle,
        wait_all: Bool,
        ms: Dword,
    ) -> Dword;
    fn GetLastError() -> Dword;
    fn LocalFree(ptr: *mut c_void) -> *mut c_void;
    fn GetCurrentProcess() -> Handle;
    fn OpenProcess(access: Dword, inherit: Bool, pid: Dword) -> Handle;
    fn QueryFullProcessImageNameW(
        proc_h: Handle,
        flags: Dword,
        buf: *mut u16,
        size: *mut Dword,
    ) -> Bool;
    fn GetNamedPipeClientProcessId(pipe: Handle, pid: *mut Dword) -> Bool;
}

#[link(name = "advapi32")]
unsafe extern "system" {
    fn ConvertStringSecurityDescriptorToSecurityDescriptorW(
        sddl: *const u16,
        rev: Dword,
        sd: *mut *mut c_void,
        size: *mut Dword,
    ) -> Bool;
    fn ConvertSidToStringSidW(sid: *mut c_void, out: *mut *mut u16) -> Bool;
    fn OpenProcessToken(proc_h: Handle, access: Dword, token: *mut Handle) -> Bool;
    fn GetTokenInformation(
        token: Handle,
        class: Dword,
        info: *mut c_void,
        len: Dword,
        ret_len: *mut Dword,
    ) -> Bool;
    fn IsValidSid(sid: *mut c_void) -> Bool;
    fn GetLengthSid(sid: *mut c_void) -> Dword;
    fn EqualSid(sid1: *mut c_void, sid2: *mut c_void) -> Bool;
}

#[link(name = "crypt32")]
unsafe extern "system" {
    fn CryptQueryObject(
        obj_type: Dword,
        obj: *const c_void,
        content_flags: Dword,
        format_flags: Dword,
        flags: Dword,
        enc: *mut Dword,
        ctype: *mut Dword,
        ftype: *mut Dword,
        store: *mut *mut c_void,
        msg: *mut *mut c_void,
        ctx: *mut *const c_void,
    ) -> Bool;
    fn CryptMsgGetParam(
        msg: *mut c_void,
        param: Dword,
        idx: Dword,
        data: *mut c_void,
        size: *mut Dword,
    ) -> Bool;
    fn CryptMsgClose(msg: *mut c_void) -> Bool;
    fn CertCloseStore(store: *mut c_void, flags: Dword) -> Bool;
    fn CertFreeCertificateContext(ctx: *const c_void) -> Bool;
    fn CertGetCertificateContextProperty(
        ctx: *const c_void,
        prop: Dword,
        data: *mut c_void,
        size: *mut Dword,
    ) -> Bool;
    fn CertFindCertificateInStore(
        store: *mut c_void,
        enc: Dword,
        flags: Dword,
        find_type: Dword,
        find_para: *const c_void,
        prev: *const c_void,
    ) -> *const c_void;
}

#[link(name = "wintrust")]
unsafe extern "system" {
    fn WinVerifyTrust(hwnd: Handle, action: *mut Guid, data: *mut WintrustData) -> Long;
}

struct HandleGuard(Handle);

impl HandleGuard {
    fn valid(h: Handle) -> Option<Self> {
        (!h.is_null() && h != INVALID_HANDLE_VALUE).then_some(Self(h))
    }

    fn raw(&self) -> Handle {
        self.0
    }
}

impl Drop for HandleGuard {
    fn drop(&mut self) {
        if !self.0.is_null() && self.0 != INVALID_HANDLE_VALUE {
            unsafe { CloseHandle(self.0) };
        }
    }
}

unsafe impl Send for HandleGuard {}
unsafe impl Sync for HandleGuard {}

#[derive(Clone, Copy)]
struct SendHandle(Handle);

// SAFETY: Only used for `Listener::stop_event` whose accept thread is always joined
// by `Listener::stop()` before the underlying `HandleGuard` is dropped.
unsafe impl Send for SendHandle {}

impl SendHandle {
    fn raw(self) -> Handle {
        self.0
    }
}

fn wide_null(s: &str) -> Vec<u16> {
    std::ffi::OsStr::new(s)
        .encode_wide()
        .chain(Some(0))
        .collect()
}

fn map_win32_error(err: Dword) -> FileError {
    match err {
        ERROR_ACCESS_DENIED => FileError::PermissionDenied,
        ERROR_ALREADY_EXISTS | ERROR_PIPE_BUSY => FileError::AlreadyExists,
        ERROR_FILE_NOT_FOUND | ERROR_PATH_NOT_FOUND => FileError::NotFound,
        _ => FileError::Io,
    }
}

fn process_user_sid(proc_h: Handle) -> Result<Vec<u8>, FileError> {
    let mut raw_tok: Handle = ptr::null_mut();
    if unsafe { OpenProcessToken(proc_h, TOKEN_QUERY, &mut raw_tok) } == FALSE {
        return Err(FileError::PermissionDenied);
    }
    let tok = HandleGuard::valid(raw_tok).ok_or(FileError::PermissionDenied)?;
    let mut needed: Dword = 0;
    unsafe { GetTokenInformation(tok.raw(), TOKEN_USER_CLASS, ptr::null_mut(), 0, &mut needed) };
    if needed == 0 {
        return Err(FileError::PermissionDenied);
    }
    let mut info = vec![0u8; needed as usize];
    if unsafe {
        GetTokenInformation(
            tok.raw(),
            TOKEN_USER_CLASS,
            info.as_mut_ptr().cast::<c_void>(),
            needed,
            &mut needed,
        )
    } == FALSE
    {
        return Err(FileError::PermissionDenied);
    }
    let user = unsafe { &*info.as_ptr().cast::<TokenUser>() };
    if user.user.sid.is_null() || unsafe { IsValidSid(user.user.sid) } == FALSE {
        return Err(FileError::PermissionDenied);
    }
    let sid_len = unsafe { GetLengthSid(user.user.sid) } as usize;
    let mut out = vec![0u8; sid_len];
    unsafe { ptr::copy_nonoverlapping(user.user.sid.cast::<u8>(), out.as_mut_ptr(), sid_len) };
    Ok(out)
}

fn current_user_sid_string() -> Result<String, FileError> {
    let mut sid = process_user_sid(unsafe { GetCurrentProcess() })?;
    let mut wide_ptr: *mut u16 = ptr::null_mut();
    if unsafe { ConvertSidToStringSidW(sid.as_mut_ptr().cast::<c_void>(), &mut wide_ptr) } == FALSE
        || wide_ptr.is_null()
    {
        return Err(FileError::PermissionDenied);
    }
    let mut len = 0usize;
    while unsafe { *wide_ptr.add(len) } != 0 {
        len += 1;
    }
    let slice = unsafe { std::slice::from_raw_parts(wide_ptr, len) };
    let text = String::from_utf16_lossy(slice);
    unsafe { LocalFree(wide_ptr.cast::<c_void>()) };
    Ok(text)
}

fn resolve_pipe_name(endpoint: &str) -> Result<String, FileError> {
    validate_endpoint(endpoint)?;
    let sid = current_user_sid_string()?;
    let mut hasher = Sha256::new();
    hasher.update(sid.as_bytes());
    hasher.update(b":");
    hasher.update(endpoint.as_bytes());
    let digest = hasher.finalize();
    let mut hex = String::with_capacity(32);
    for b in &digest[..16] {
        use std::fmt::Write;
        let _ = write!(&mut hex, "{b:02x}");
    }
    Ok(format!(r"\\.\pipe\Keeva.{hex}"))
}

fn create_pipe_instance(pipe_name: &str, first: bool) -> Result<HandleGuard, FileError> {
    let sid = current_user_sid_string()?;
    let sddl = format!("D:P(A;;GA;;;{sid})");
    let sddl_w = wide_null(&sddl);
    let mut sd: *mut c_void = ptr::null_mut();
    if unsafe {
        ConvertStringSecurityDescriptorToSecurityDescriptorW(
            sddl_w.as_ptr(),
            SDDL_REVISION_1,
            &mut sd,
            ptr::null_mut(),
        )
    } == FALSE
        || sd.is_null()
    {
        return Err(map_win32_error(unsafe { GetLastError() }));
    }
    let mut sa = SecurityAttributes {
        n_length: mem::size_of::<SecurityAttributes>() as Dword,
        lp_security_descriptor: sd,
        b_inherit_handle: FALSE,
    };
    let mut open_mode = PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED;
    if first {
        open_mode |= FILE_FLAG_FIRST_PIPE_INSTANCE;
    }
    let pipe_mode = PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS;
    let name_w = wide_null(pipe_name);
    let raw = unsafe {
        CreateNamedPipeW(
            name_w.as_ptr(),
            open_mode,
            pipe_mode,
            PIPE_UNLIMITED_INSTANCES,
            PIPE_BUFFER_BYTES,
            PIPE_BUFFER_BYTES,
            0,
            &mut sa,
        )
    };
    unsafe { LocalFree(sd) };
    HandleGuard::valid(raw).ok_or_else(|| map_win32_error(unsafe { GetLastError() }))
}

fn query_process_path(proc_h: Handle) -> Option<PathBuf> {
    let mut buf = vec![0u16; 260];
    loop {
        let mut size = buf.len() as Dword;
        if unsafe { QueryFullProcessImageNameW(proc_h, 0, buf.as_mut_ptr(), &mut size) } != FALSE {
            buf.truncate(size as usize);
            return Some(PathBuf::from(String::from_utf16_lossy(&buf)));
        }
        if unsafe { GetLastError() } != ERROR_INSUFFICIENT_BUFFER || buf.len() >= 32768 {
            return None;
        }
        buf.resize(buf.len() * 2, 0);
    }
}

fn verify_authenticode(path: &Path) -> bool {
    let path_w = wide_null(&path.to_string_lossy());
    let mut fi = WintrustFileInfo {
        cb_struct: mem::size_of::<WintrustFileInfo>() as Dword,
        pcwsz_file_path: path_w.as_ptr(),
        h_file: ptr::null_mut(),
        pg_known_subject: ptr::null_mut(),
    };
    let mut data = WintrustData {
        cb_struct: mem::size_of::<WintrustData>() as Dword,
        p_policy_callback_data: ptr::null_mut(),
        p_sip_client_data: ptr::null_mut(),
        dw_ui_choice: WTD_UI_NONE,
        fdw_revocation_checks: WTD_REVOKE_NONE,
        dw_union_choice: WTD_CHOICE_FILE,
        p_file: &mut fi,
        dw_state_action: WTD_STATEACTION_VERIFY,
        h_wvt_state_data: ptr::null_mut(),
        pwsz_url_reference: ptr::null_mut(),
        dw_prov_flags: 0,
        dw_ui_context: 0,
        p_signature_settings: ptr::null_mut(),
    };
    let mut action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    let status = unsafe { WinVerifyTrust(ptr::null_mut(), &mut action, &mut data) };
    data.dw_state_action = WTD_STATEACTION_CLOSE;
    unsafe { WinVerifyTrust(ptr::null_mut(), &mut action, &mut data) };
    status == 0
}

fn embedded_leaf_sha1(path: &Path) -> Option<[u8; 20]> {
    // CRYPT_INTEGER_BLOB / CERT_NAME_BLOB / CMSG_SIGNER_INFO layout prefix (version + issuer + serial).
    #[repr(C)]
    struct Blob {
        cb_data: Dword,
        pb_data: *mut u8,
    }
    #[repr(C)]
    struct SignerPrefix {
        dw_version: Dword,
        issuer: Blob,
        serial_number: Blob,
    }
    #[repr(C)]
    struct CertInfoLookup {
        dw_version: Dword,
        serial_number: Blob,
        sig_alg: [usize; 2],
        issuer: Blob,
        _pad: [u8; 256],
    }

    let path_w = wide_null(&path.to_string_lossy());
    let (mut enc, mut ctype, mut ftype) = (0, 0, 0);
    let mut store: *mut c_void = ptr::null_mut();
    let mut msg: *mut c_void = ptr::null_mut();
    if unsafe {
        CryptQueryObject(
            CERT_QUERY_OBJECT_FILE,
            path_w.as_ptr().cast::<c_void>(),
            CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED,
            CERT_QUERY_FORMAT_FLAG_BINARY,
            0,
            &mut enc,
            &mut ctype,
            &mut ftype,
            &mut store,
            &mut msg,
            ptr::null_mut(),
        )
    } == FALSE
        || store.is_null()
        || msg.is_null()
    {
        if !store.is_null() {
            unsafe { CertCloseStore(store, 0) };
        }
        if !msg.is_null() {
            unsafe { CryptMsgClose(msg) };
        }
        return None;
    }

    let result = (|| {
        let mut sz: Dword = 0;
        if unsafe { CryptMsgGetParam(msg, CMSG_SIGNER_INFO_PARAM, 0, ptr::null_mut(), &mut sz) }
            == FALSE
            || sz < mem::size_of::<SignerPrefix>() as Dword
        {
            return None;
        }
        let mut buf = vec![0u8; sz as usize];
        if unsafe {
            CryptMsgGetParam(
                msg,
                CMSG_SIGNER_INFO_PARAM,
                0,
                buf.as_mut_ptr().cast::<c_void>(),
                &mut sz,
            )
        } == FALSE
        {
            return None;
        }
        let signer = unsafe { &*buf.as_ptr().cast::<SignerPrefix>() };
        let mut lookup: CertInfoLookup = unsafe { mem::zeroed() };
        lookup.issuer = Blob {
            cb_data: signer.issuer.cb_data,
            pb_data: signer.issuer.pb_data,
        };
        lookup.serial_number = Blob {
            cb_data: signer.serial_number.cb_data,
            pb_data: signer.serial_number.pb_data,
        };
        let cert = unsafe {
            CertFindCertificateInStore(
                store,
                X509_ASN_ENCODING | PKCS_7_ASN_ENCODING,
                0,
                CERT_FIND_SUBJECT_CERT,
                (&lookup as *const CertInfoLookup).cast::<c_void>(),
                ptr::null(),
            )
        };
        if cert.is_null() {
            return None;
        }
        let mut sha1 = [0u8; 20];
        let mut sha1_sz = sha1.len() as Dword;
        let ok = unsafe {
            CertGetCertificateContextProperty(
                cert,
                CERT_SHA1_HASH_PROP_ID,
                sha1.as_mut_ptr().cast::<c_void>(),
                &mut sha1_sz,
            )
        } != FALSE
            && sha1_sz == 20;
        unsafe { CertFreeCertificateContext(cert) };
        ok.then_some(sha1)
    })();

    unsafe {
        CryptMsgClose(msg);
        CertCloseStore(store, 0);
    }
    result
}

fn verify_peer(pipe: Handle) -> Result<(), FileError> {
    let mut pid: Dword = 0;
    if unsafe { GetNamedPipeClientProcessId(pipe, &mut pid) } == FALSE || pid == 0 {
        return Err(FileError::PermissionDenied);
    }
    let raw_proc = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid) };
    let proc_h = HandleGuard::valid(raw_proc).ok_or(FileError::PermissionDenied)?;
    let mut self_sid = process_user_sid(unsafe { GetCurrentProcess() })?;
    let mut peer_sid = process_user_sid(proc_h.raw())?;
    if unsafe {
        EqualSid(
            self_sid.as_mut_ptr().cast::<c_void>(),
            peer_sid.as_mut_ptr().cast::<c_void>(),
        )
    } == FALSE
    {
        return Err(FileError::PermissionDenied);
    }
    let self_exe = std::env::current_exe().map_err(|_| FileError::PermissionDenied)?;
    let peer_exe = query_process_path(proc_h.raw()).ok_or(FileError::PermissionDenied)?;
    let expected = self_exe
        .parent()
        .ok_or(FileError::PermissionDenied)?
        .join(HELPER_BINARY_NAME);
    if !peer_exe
        .to_string_lossy()
        .eq_ignore_ascii_case(&expected.to_string_lossy())
    {
        return Err(FileError::PermissionDenied);
    }
    if let Some(self_sha1) = embedded_leaf_sha1(&self_exe) {
        let peer_sha1 = embedded_leaf_sha1(&peer_exe).ok_or(FileError::PermissionDenied)?;
        if self_sha1 != peer_sha1 || !verify_authenticode(&peer_exe) {
            return Err(FileError::PermissionDenied);
        }
    }
    Ok(())
}

fn wait_overlapped(
    pipe: Handle,
    ov: &mut Overlapped,
    timeout_ms: Dword,
    stop_event: Handle,
) -> Result<Dword, FileError> {
    let handles = [ov.h_event, stop_event];
    let res = unsafe { WaitForMultipleObjects(2, handles.as_ptr(), FALSE, timeout_ms) };
    if res != WAIT_OBJECT_0 {
        unsafe { CancelIoEx(pipe, ov) };
        let mut ignored: Dword = 0;
        unsafe { GetOverlappedResult(pipe, ov, &mut ignored, 1) };
        return Err(FileError::Io);
    }
    let mut transferred: Dword = 0;
    if unsafe { GetOverlappedResult(pipe, ov, &mut transferred, 1) } == FALSE {
        let err = unsafe { GetLastError() };
        if err == ERROR_OPERATION_ABORTED {
            return Err(FileError::Io);
        }
        return Err(FileError::Io);
    }
    Ok(transferred)
}

fn read_exact_ov(pipe: Handle, dst: &mut [u8], stop_event: Handle) -> Result<bool, FileError> {
    let ev = HandleGuard::valid(unsafe { CreateEventW(ptr::null_mut(), 1, 0, ptr::null()) })
        .ok_or(FileError::Io)?;
    let mut offset = 0usize;
    while offset < dst.len() {
        let mut ov: Overlapped = unsafe { mem::zeroed() };
        ov.h_event = ev.raw();
        let mut got: Dword = 0;
        let ok = unsafe {
            ReadFile(
                pipe,
                dst[offset..].as_mut_ptr(),
                (dst.len() - offset) as Dword,
                &mut got,
                &mut ov,
            )
        };
        let transferred = if ok != FALSE {
            got
        } else if unsafe { GetLastError() } == ERROR_IO_PENDING {
            match wait_overlapped(pipe, &mut ov, INFINITE, stop_event) {
                Ok(n) => n,
                Err(_) => return Ok(false),
            }
        } else {
            return Ok(false);
        };
        if transferred == 0 {
            return if offset == 0 {
                Ok(false)
            } else {
                Err(FileError::Io)
            };
        }
        offset += transferred as usize;
    }
    Ok(true)
}

fn read_frame_ov(
    pipe: Handle,
    stop_event: Handle,
) -> Result<Option<Zeroizing<Vec<u8>>>, FileError> {
    let mut header = [0u8; 4];
    if !read_exact_ov(pipe, &mut header, stop_event)? {
        return Ok(None);
    }
    let count = u32::from_le_bytes(header) as usize;
    if count > MAX_FRAME_SIZE {
        return Err(FileError::TooLarge);
    }
    let mut payload = Zeroizing::new(vec![0u8; count]);
    if count > 0 && !read_exact_ov(pipe, &mut payload, stop_event)? {
        return Err(FileError::Io);
    }
    Ok(Some(payload))
}

fn write_frame_ov(pipe: Handle, payload: &[u8], stop_event: Handle) -> Result<(), FileError> {
    let frame = encode_frame(payload)?;
    let ev = HandleGuard::valid(unsafe { CreateEventW(ptr::null_mut(), 1, 0, ptr::null()) })
        .ok_or(FileError::Io)?;
    let mut offset = 0usize;
    while offset < frame.len() {
        let mut ov: Overlapped = unsafe { mem::zeroed() };
        ov.h_event = ev.raw();
        let mut written: Dword = 0;
        let ok = unsafe {
            WriteFile(
                pipe,
                frame[offset..].as_ptr(),
                (frame.len() - offset) as Dword,
                &mut written,
                &mut ov,
            )
        };
        let transferred = if ok != FALSE {
            written
        } else if unsafe { GetLastError() } == ERROR_IO_PENDING {
            wait_overlapped(pipe, &mut ov, SEND_TIMEOUT_MS as Dword, stop_event)?
        } else {
            return Err(FileError::Io);
        };
        if transferred == 0 {
            return Err(FileError::Io);
        }
        offset += transferred as usize;
    }
    Ok(())
}

struct SendRequest {
    bytes: Zeroizing<Vec<u8>>,
    done: mpsc::SyncSender<Result<(), FileError>>,
}

struct Connection {
    id: String,
    endpoint: String,
    pipe: HandleGuard,
    stop_event: HandleGuard,
    generation: u64,
    closed: AtomicBool,
    write_tx: Mutex<Option<mpsc::Sender<SendRequest>>>,
}

impl Connection {
    fn new(
        id: String,
        endpoint: String,
        pipe: HandleGuard,
        generation: u64,
    ) -> Result<Arc<Self>, FileError> {
        let stop_event =
            HandleGuard::valid(unsafe { CreateEventW(ptr::null_mut(), 1, 0, ptr::null()) })
                .ok_or(FileError::Io)?;
        let (tx, rx) = mpsc::channel::<SendRequest>();
        let conn = Arc::new(Self {
            id,
            endpoint,
            pipe,
            stop_event,
            generation,
            closed: AtomicBool::new(false),
            write_tx: Mutex::new(Some(tx)),
        });
        let w = Arc::clone(&conn);
        let _ = thread::Builder::new()
            .name(format!("keeva-ipc-wr-{}", w.id))
            .spawn(move || {
                while let Ok(req) = rx.recv() {
                    if w.closed.load(Ordering::Acquire) {
                        let _ = req.done.send(Err(FileError::NotFound));
                        continue;
                    }
                    let res = write_frame_ov(w.pipe.raw(), &req.bytes, w.stop_event.raw());
                    let failed = res.is_err();
                    let _ = req.done.send(res);
                    if failed {
                        w.stop_io();
                    }
                }
            });
        Ok(conn)
    }

    fn stop_io(&self) {
        if !self.closed.swap(true, Ordering::AcqRel) {
            unsafe {
                SetEvent(self.stop_event.raw());
                DisconnectNamedPipe(self.pipe.raw());
            }
            *self.write_tx.lock().unwrap_or_else(|e| e.into_inner()) = None;
        }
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
}

struct Listener {
    stop_event: HandleGuard,
    stopped: AtomicBool,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl Listener {
    fn stop(&self) {
        if self.stopped.swap(true, Ordering::AcqRel) {
            return;
        }
        unsafe { SetEvent(self.stop_event.raw()) };
        if let Some(handle) = self.thread.lock().unwrap_or_else(|e| e.into_inner()).take() {
            let _ = handle.join();
        }
    }
}

impl Drop for Listener {
    fn drop(&mut self) {
        self.stop();
    }
}

struct Inner {
    generation: u64,
    listeners: HashMap<String, Arc<Listener>>,
    connections: HashMap<String, Arc<Connection>>,
}

pub(crate) struct LocalIpcServer {
    inner: Arc<Mutex<Inner>>,
    next_id: Arc<AtomicU64>,
    on_event: EventSink,
}

impl LocalIpcServer {
    pub(crate) fn new(on_event: EventSink) -> Self {
        Self {
            inner: Arc::new(Mutex::new(Inner {
                generation: 1,
                listeners: HashMap::new(),
                connections: HashMap::new(),
            })),
            next_id: Arc::new(AtomicU64::new(1)),
            on_event,
        }
    }

    pub(crate) fn listen(&self, endpoint: &str) -> Result<(), FileError> {
        let pipe_name = resolve_pipe_name(endpoint)?;
        let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        if guard.listeners.contains_key(endpoint) {
            return Err(FileError::AlreadyExists);
        }
        let first_pipe = create_pipe_instance(&pipe_name, true)?;
        let stop_event =
            HandleGuard::valid(unsafe { CreateEventW(ptr::null_mut(), 1, 0, ptr::null()) })
                .ok_or(FileError::Io)?;
        let listener = Arc::new(Listener {
            stop_event,
            stopped: AtomicBool::new(false),
            thread: Mutex::new(None),
        });
        let stop_raw = SendHandle(listener.stop_event.raw());
        let endpoint_owned = endpoint.to_owned();
        let inner_ref = Arc::clone(&self.inner);
        let next_id_ref = Arc::clone(&self.next_id);
        let on_event = Arc::clone(&self.on_event);
        let generation = guard.generation;

        let handle = thread::Builder::new()
            .name(format!("keeva-ipc-acc-{endpoint_owned}"))
            .spawn(move || {
                let mut current = Some(first_pipe);
                loop {
                    let pipe = match current.take() {
                        Some(p) => p,
                        None => match create_pipe_instance(&pipe_name, false) {
                            Ok(p) => p,
                            Err(_) => break,
                        },
                    };
                    let Some(ev) = HandleGuard::valid(unsafe {
                        CreateEventW(ptr::null_mut(), 1, 0, ptr::null())
                    }) else {
                        break;
                    };
                    let mut ov: Overlapped = unsafe { mem::zeroed() };
                    ov.h_event = ev.raw();
                    let ok = unsafe { ConnectNamedPipe(pipe.raw(), &mut ov) };
                    if ok == FALSE {
                        let err = unsafe { GetLastError() };
                        if err == ERROR_IO_PENDING {
                            if wait_overlapped(pipe.raw(), &mut ov, INFINITE, stop_raw.raw())
                                .is_err()
                            {
                                break;
                            }
                        } else if err != ERROR_PIPE_CONNECTED {
                            break;
                        }
                    }
                    let conn = {
                        let mut g = inner_ref.lock().unwrap_or_else(|e| e.into_inner());
                        if g.generation != generation
                            || !g.listeners.contains_key(&endpoint_owned)
                            || g.connections.len() >= MAX_CONNECTIONS
                        {
                            unsafe { DisconnectNamedPipe(pipe.raw()) };
                            continue;
                        }
                        let id = format!("ipc-{}", next_id_ref.fetch_add(1, Ordering::Relaxed));
                        match Connection::new(id.clone(), endpoint_owned.clone(), pipe, generation)
                        {
                            Ok(c) => {
                                g.connections.insert(id, Arc::clone(&c));
                                c
                            }
                            Err(_) => continue,
                        }
                    };
                    let inner_c = Arc::clone(&inner_ref);
                    let on_event_c = Arc::clone(&on_event);
                    let _ = thread::Builder::new()
                        .name(format!("keeva-ipc-rd-{}", conn.id))
                        .spawn(move || serve_connection(conn, inner_c, on_event_c));
                }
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

fn serve_connection(conn: Arc<Connection>, inner: Arc<Mutex<Inner>>, on_event: EventSink) {
    let mut announced = false;
    if verify_peer(conn.pipe.raw()).is_ok() {
        let active = {
            let g = inner.lock().unwrap_or_else(|e| e.into_inner());
            !conn.closed.load(Ordering::Acquire) && g.generation == conn.generation
        };
        if active {
            on_event(LocalIpcEvent::Connected {
                connection_id: conn.id.clone(),
                peer: PEER_HELPER_DESKTOP.to_owned(),
            });
            announced = true;
        }
    }
    if announced {
        while let Ok(Some(bytes)) = read_frame_ov(conn.pipe.raw(), conn.stop_event.raw()) {
            let active = {
                let g = inner.lock().unwrap_or_else(|e| e.into_inner());
                !conn.closed.load(Ordering::Acquire) && g.generation == conn.generation
            };
            if !active {
                break;
            }
            on_event(LocalIpcEvent::Message {
                connection_id: conn.id.clone(),
                bytes,
            });
        }
    }
    conn.stop_io();
    let same_gen = {
        let mut g = inner.lock().unwrap_or_else(|e| e.into_inner());
        g.connections.remove(&conn.id);
        g.generation == conn.generation
    };
    if announced && same_gen {
        on_event(LocalIpcEvent::Disconnected {
            connection_id: conn.id.clone(),
        });
    }
}
