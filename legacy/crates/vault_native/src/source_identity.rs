//! Durable logical identities for native locators across atomic file replacements.
//! Preserve the record format used by existing sandboxed macOS installations.
use crate::{Status, bytes, guard};
use sha2::{Digest, Sha256};
use std::ffi::{CString, c_char, c_void};

const RECORD_SIZE: usize = 104;
type Record = [u8; RECORD_SIZE];
const MAGIC: &[u8; 8] = b"KLSRC001";

fn resolve(
    locator: &[u8],
    create: bool,
    mut read: impl FnMut(&str) -> Result<Option<Record>, Status>,
    publish: impl FnOnce(&str, &Record) -> Result<(), Status>,
) -> Result<[u8; 32], Status> {
    if locator.is_empty() {
        return Err(Status::InvalidArgument);
    }
    let digest = Sha256::digest(locator);
    let mut name = String::with_capacity(71);
    for byte in &digest {
        use std::fmt::Write;
        write!(&mut name, "{byte:02x}").expect("string formatting");
    }
    name.push_str(".source");
    let decode = |record: Record| -> Result<[u8; 32], Status> {
        if &record[..8] != MAGIC
            || record[8..40] != digest[..]
            || record[72..] != Sha256::digest(&record[..72])[..]
        {
            return Err(Status::InvalidArgument);
        }
        Ok(record[40..72].try_into().expect("fixed identity size"))
    };
    if let Some(record) = read(&name)? {
        return decode(record);
    }
    if !create {
        return Err(Status::NotFound);
    }
    let mut record = [0; RECORD_SIZE];
    record[..8].copy_from_slice(MAGIC);
    record[8..40].copy_from_slice(&digest);
    getrandom::fill(&mut record[40..72]).map_err(|_| Status::StorageUnavailable)?;
    let checksum = Sha256::digest(&record[..72]);
    record[72..].copy_from_slice(&checksum);
    publish(&name, &record)?;
    if read(&name)? != Some(record) {
        return Err(Status::Conflict);
    }
    decode(record)
}

/// Historical recovery directory key for platforms whose locator is a canonical
/// path or SAF URI. Keep raw bytes because these keys already name saved drafts.
const MAX_LEGACY_LOCATOR_BYTES: usize = 1024 * 1024;

/// # Safety
/// The caller supplies a readable locator and a disjoint writable 32-byte result.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_document_recovery_identity(
    locator: *const u8,
    length: usize,
    out_identity: *mut u8,
) -> u32 {
    guard(|| {
        if out_identity.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out_identity.write_bytes(0, 32) };
        let locator = unsafe { bytes(locator, length, MAX_LEGACY_LOCATOR_BYTES)? };
        if locator.is_empty() {
            return Err(Status::InvalidArgument);
        }
        let identity = Sha256::digest(locator);
        unsafe { out_identity.copy_from_nonoverlapping(identity.as_ptr(), 32) };
        Ok(())
    })
}

type Read = unsafe extern "C" fn(*mut c_void, *const c_char, *mut u8, usize) -> u32;
type Create = unsafe extern "C" fn(*mut c_void, *const c_char, *const u8, usize) -> u32;

/// # Safety
/// Synchronous callbacks borrow their arguments only for the call. The caller
/// holds the same scoped metadata directory throughout, supplies a 32-byte
/// writable result and a readable normalized locator. No ranges may overlap.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_resolve_source_identity(
    locator: *const u8,
    length: usize,
    read: Option<Read>,
    create: Option<Create>,
    context: *mut c_void,
    out_identity: *mut u8,
) -> u32 {
    guard(|| {
        if out_identity.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out_identity.write_bytes(0, 32) };
        let locator = unsafe { bytes(locator, length, 16 * 1024)? };
        let read = read.ok_or(Status::InvalidArgument)?;
        let identity = resolve(
            locator,
            create.is_some(),
            |name| {
                let name = CString::new(name).map_err(|_| Status::Internal)?;
                let mut record = [0; RECORD_SIZE];
                match unsafe { read(context, name.as_ptr(), record.as_mut_ptr(), record.len()) } {
                    0 => Ok(Some(record)),
                    code if code == Status::NotFound as u32 => Ok(None),
                    _ => Err(Status::StorageUnavailable),
                }
            },
            |name, record| {
                let name = CString::new(name).map_err(|_| Status::Internal)?;
                let callback = create.ok_or(Status::InvalidArgument)?;
                match unsafe { callback(context, name.as_ptr(), record.as_ptr(), record.len()) } {
                    0 => Ok(()),
                    _ => Err(Status::StorageUnavailable),
                }
            },
        )?;
        unsafe { out_identity.copy_from_nonoverlapping(identity.as_ptr(), 32) };
        Ok(())
    })
}
