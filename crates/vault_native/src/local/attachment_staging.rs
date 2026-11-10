//! Bounded zeroizing attachment capabilities; never exposed as bytes to Flutter.
use super::*;
use crate::api::BridgeSafeSaveRequest;
use zeroize::Zeroizing;
const MAX_STAGED: usize = 1024;
const MAX_BYTES: usize = vault_kdbx::MAX_DATABASE_BYTES;
struct Staged {
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    name: String,
    in_use: bool,
    bytes: Zeroizing<Vec<u8>>,
}
static STAGED: Mutex<BTreeMap<String, Staged>> = Mutex::new(BTreeMap::new());
pub(super) fn clear_registration(writer: u64, registration: u64) {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .retain(|_, s| s.writer != writer || s.registration != registration);
}
pub(super) fn clear_host(host: Option<u64>) {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .retain(|_, s| host.is_some_and(|h| h != s.host));
}
pub(super) fn clear_session(host: u64, session: u64) {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .retain(|_, s| s.host != host || s.session != session);
}
// Lock admission and clearing share this lock. No platform callback or bulk IO
// runs while it is held; a detached in-flight working copy zeroizes on return.
static ADMISSION: Mutex<()> = Mutex::new(());
pub(super) fn lifecycle<T>(action: impl FnOnce() -> T) -> T {
    let _gate = ADMISSION.lock().unwrap_or_else(|p| p.into_inner());
    action()
}
fn matches(s: &Staged, r: &BridgeSafeSaveRequest) -> bool {
    s.host == r.host_handle
        && s.writer == r.writer
        && s.session == r.session_handle
        && s.epoch == r.epoch
        && s.registration == r.registration
}
pub(super) fn name_valid(name: &str) -> Result<(), Status> {
    if name.is_empty()
        || name.len() > 255
        || name == "."
        || name == ".."
        || name
            .chars()
            .any(|c| c.is_control() || c == '/' || c == '\\')
    {
        Err(Status::InvalidArgument)
    } else {
        Ok(())
    }
}
pub(super) struct WorkingAttachment {
    pub name: String,
    pub bytes: Zeroizing<Vec<u8>>,
}
// Independent of registry occupancy: revoked in-flight copies remain charged
// until their Zeroizing buffers have actually been destroyed.
static WORKING_BYTES: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
struct WorkingPermit(usize);
impl WorkingPermit {
    fn reserve(bytes: usize) -> Result<Self, Status> {
        WORKING_BYTES
            .fetch_update(Ordering::AcqRel, Ordering::Acquire, |current| {
                current
                    .checked_add(bytes)
                    .filter(|total| *total <= MAX_BYTES)
            })
            .map_err(|_| Status::ResourceLimit)?;
        Ok(Self(bytes))
    }
}
impl Drop for WorkingPermit {
    fn drop(&mut self) {
        WORKING_BYTES.fetch_sub(self.0, Ordering::AcqRel);
    }
}
pub(super) struct AttachmentLease {
    pub items: Vec<WorkingAttachment>,
    request: BridgeSafeSaveRequest,
    tokens: Vec<String>,
    // Fields drop in declaration order, after Drop::drop: items zeroize first.
    _working: WorkingPermit,
}
impl AttachmentLease {
    pub fn consume(&self) {
        consume(&self.request, &self.tokens);
    }
}
impl Drop for AttachmentLease {
    fn drop(&mut self) {
        let mut staged = STAGED.lock().unwrap_or_else(|p| p.into_inner());
        for token in &self.tokens {
            if let Some(item) = staged.get_mut(token).filter(|s| matches(s, &self.request)) {
                item.in_use = false;
            }
        }
    }
}
pub(super) fn borrow(
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
) -> Result<AttachmentLease, Status> {
    if tokens.len() > 8 {
        return Err(Status::ResourceLimit);
    }
    let r = exact_registration(request)?;
    let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
    validate(&r)?;
    let mut staged = STAGED.lock().map_err(|_| Status::Internal)?;
    let mut seen = std::collections::BTreeSet::new();
    let mut names = std::collections::BTreeSet::new();
    let mut bytes = 0usize;
    for token in tokens {
        if !seen.insert(token) {
            return Err(Status::InvalidArgument);
        }
        let item = staged
            .get(token)
            .filter(|s| matches(s, request))
            .ok_or(Status::InvalidHandle)?;
        if item.in_use || !names.insert(&item.name) {
            return Err(Status::Conflict);
        }
        bytes = bytes
            .checked_add(item.bytes.len())
            .ok_or(Status::ResourceLimit)?;
    }
    let working = WorkingPermit::reserve(bytes)?;
    let mut items = Vec::with_capacity(tokens.len());
    for token in tokens {
        let item = staged.get_mut(token).ok_or(Status::Internal)?;
        item.in_use = true;
        items.push(WorkingAttachment {
            name: item.name.clone(),
            bytes: Zeroizing::new(item.bytes.to_vec()),
        });
    }
    Ok(AttachmentLease {
        items,
        request: BridgeSafeSaveRequest {
            host_handle: request.host_handle,
            writer: request.writer,
            session_handle: request.session_handle,
            epoch: request.epoch,
            registration: request.registration,
        },
        tokens: tokens.to_vec(),
        _working: working,
    })
}
pub(super) fn consume(request: &BridgeSafeSaveRequest, tokens: &[String]) {
    let mut staged = STAGED.lock().unwrap_or_else(|p| p.into_inner());
    remove_owned_tokens(&mut staged, request, tokens);
}
fn remove_owned_tokens(
    staged: &mut BTreeMap<String, Staged>,
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
) {
    for token in tokens {
        if staged.get(token).is_some_and(|s| matches(s, request)) {
            staged.remove(token);
        }
    }
}
pub(crate) fn discard(request: &BridgeSafeSaveRequest, tokens: &[String]) -> Result<(), Status> {
    let r = exact_registration(request)?;
    let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
    validate(&r)?;
    let mut staged = STAGED.lock().map_err(|_| Status::Internal)?;
    if tokens.iter().any(|t| {
        staged
            .get(t)
            .is_some_and(|s| matches(s, request) && s.in_use)
    }) {
        return Err(Status::Conflict);
    }
    remove_owned_tokens(&mut staged, request, tokens);
    Ok(())
}
fn request(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
) -> BridgeSafeSaveRequest {
    BridgeSafeSaveRequest {
        host_handle: host,
        writer,
        session_handle: session,
        epoch,
        registration,
    }
}
/// # Safety
/// Bounded borrowed UTF-8 name/bytes and writable output >=65 bytes; no pointer retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_stage_attachment(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    name: *const u8,
    name_len: usize,
    data: *const u8,
    data_len: usize,
    output: *mut u8,
    capacity: usize,
) -> u32 {
    guard(|| {
        if output.is_null() || capacity < 65 {
            return Err(Status::InvalidArgument);
        }
        unsafe { output.write(0) };
        let request = request(host, writer, session, epoch, registration);
        let r = exact_registration(&request)?;
        let name = unsafe { text(name, name_len, 255)? };
        name_valid(name)?;
        let bytes = unsafe { bytes(data, data_len, MAX_BYTES)? };
        let mut random = [0u8; 32];
        getrandom::fill(&mut random).map_err(|_| Status::Internal)?;
        let token: String = random.iter().map(|b| format!("{b:02x}")).collect();
        let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
        validate(&r)?;
        let mut staged = STAGED.lock().map_err(|_| Status::Internal)?;
        if staged.len() >= MAX_STAGED
            || staged.values().map(|s| s.bytes.len()).sum::<usize>() > MAX_BYTES - bytes.len()
        {
            return Err(Status::ResourceLimit);
        }
        if staged.contains_key(&token) {
            return Err(Status::Internal);
        }
        staged.insert(
            token.clone(),
            Staged {
                host,
                writer,
                session,
                epoch,
                registration,
                name: name.into(),
                in_use: false,
                bytes: Zeroizing::new(bytes.to_vec()),
            },
        );
        unsafe {
            std::ptr::copy_nonoverlapping(token.as_ptr(), output, 64);
            output.add(64).write(0);
        }
        Ok(())
    })
}
/// # Safety
/// Token is borrowed bounded UTF-8; exact registration is required, no pointer retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_discard_staged_attachment(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    token: *const u8,
    len: usize,
) -> u32 {
    guard(|| {
        discard(
            &request(host, writer, session, epoch, registration),
            &[unsafe { text(token, len, 64)? }.into()],
        )
    })
}
/// Discard this exact registration's entire workspace; no file IO or callbacks.
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_discard_all_staged_attachments(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
) -> u32 {
    guard(|| {
        let request = request(host, writer, session, epoch, registration);
        let r = exact_registration(&request)?;
        let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
        validate(&r)?;
        let mut staged = STAGED.lock().map_err(|_| Status::Internal)?;
        if staged.values().any(|s| matches(s, &request) && s.in_use) {
            return Err(Status::Conflict);
        }
        staged.retain(|_, s| !matches(s, &request));
        Ok(())
    })
}
#[cfg(test)]
pub(super) fn contains_for_test(token: &str) -> bool {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .contains_key(token)
}
