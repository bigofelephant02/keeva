use crate::{Status, api::BridgeSafeSaveRequest};
use std::{
    collections::BTreeMap,
    sync::{Mutex, atomic::Ordering},
};
use zeroize::Zeroizing;
const MAX_STAGED: usize = 1024;
pub(crate) const MAX_BYTES: usize = vault_kdbx::MAX_DATABASE_BYTES;
struct Staged {
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    name: String,
    in_use: bool,
    discard_on_release: bool,
    bytes: Zeroizing<Vec<u8>>,
}
static STAGED: Mutex<BTreeMap<String, Staged>> = Mutex::new(BTreeMap::new());
pub(crate) fn clear_registration(writer: u64, registration: u64) {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .retain(|_, s| s.writer != writer || s.registration != registration);
}
#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn clear_host(host: Option<u64>) {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .retain(|_, s| host.is_some_and(|h| h != s.host));
}
pub(crate) fn clear_session(host: u64, session: u64) {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .retain(|_, s| s.host != host || s.session != session);
}
// Lock admission and clearing share this lock. No platform callback or bulk IO
// runs while it is held; a detached in-flight working copy zeroizes on return.
static ADMISSION: Mutex<()> = Mutex::new(());
pub(crate) fn lifecycle<T>(action: impl FnOnce() -> T) -> T {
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
pub(crate) struct WorkingAttachment {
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
pub(crate) struct AttachmentLease {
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
                if item.discard_on_release {
                    staged.remove(token);
                } else {
                    item.in_use = false;
                }
            }
        }
    }
}
fn check_tokens<'a>(
    staged: &'a BTreeMap<String, Staged>,
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
) -> Result<(usize, std::collections::BTreeSet<&'a str>), Status> {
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
        if item.in_use || item.discard_on_release || !names.insert(item.name.as_str()) {
            return Err(Status::Conflict);
        }
        bytes = bytes
            .checked_add(item.bytes.len())
            .ok_or(Status::ResourceLimit)?;
    }
    Ok((bytes, names))
}

pub(crate) fn available_names(
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
) -> Result<Vec<String>, Status> {
    let staged = STAGED.lock().map_err(|_| Status::Internal)?;
    let (_, names) = check_tokens(&staged, request, tokens)?;
    Ok(names.into_iter().map(str::to_owned).collect())
}

pub(crate) fn borrow(
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
    validate: impl FnOnce() -> Result<(), Status>,
) -> Result<AttachmentLease, Status> {
    let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
    validate()?;
    let mut staged = STAGED.lock().map_err(|_| Status::Internal)?;
    let (bytes, _) = check_tokens(&staged, request, tokens)?;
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
pub(crate) fn consume(request: &BridgeSafeSaveRequest, tokens: &[String]) {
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
pub(crate) fn discard(
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
    validate: impl FnOnce() -> Result<(), Status>,
) -> Result<(), Status> {
    let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
    validate()?;
    let mut staged = STAGED.lock().map_err(|_| Status::Internal)?;
    for token in tokens {
        if let Some(item) = staged.get_mut(token).filter(|item| matches(item, request)) {
            if item.in_use {
                // The already-borrowed working copy remains charged and is
                // zeroized separately. No later borrow can reuse this token.
                item.discard_on_release = true;
            } else {
                staged.remove(token);
            }
        }
    }
    Ok(())
}

pub(crate) fn stage(
    request: &BridgeSafeSaveRequest,
    name: &str,
    bytes: &[u8],
    validate: impl FnOnce() -> Result<(), Status>,
) -> Result<String, Status> {
    vault_domain::input_policy::validate_attachment_name(name)?;
    if bytes.len() > MAX_BYTES {
        return Err(Status::ResourceLimit);
    }
    let mut random = [0u8; 32];
    getrandom::fill(&mut random).map_err(|_| Status::Internal)?;
    let token: String = random.iter().map(|b| format!("{b:02x}")).collect();
    let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
    validate()?;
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
            host: request.host_handle,
            writer: request.writer,
            session: request.session_handle,
            epoch: request.epoch,
            registration: request.registration,
            name: name.into(),
            in_use: false,
            discard_on_release: false,
            bytes: Zeroizing::new(bytes.to_vec()),
        },
    );
    Ok(token)
}

#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn discard_all(
    request: &BridgeSafeSaveRequest,
    validate: impl FnOnce() -> Result<(), Status>,
) -> Result<(), Status> {
    let _gate = ADMISSION.lock().map_err(|_| Status::Internal)?;
    validate()?;
    let mut staged = STAGED.lock().map_err(|_| Status::Internal)?;
    if staged.values().any(|s| matches(s, request) && s.in_use) {
        return Err(Status::Conflict);
    }
    staged.retain(|_, s| !matches(s, request));
    Ok(())
}

#[cfg(all(test, target_os = "macos", feature = "local-product"))]
pub(crate) fn contains_for_test(token: &str) -> bool {
    STAGED
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .contains_key(token)
}
