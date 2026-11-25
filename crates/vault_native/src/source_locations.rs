//! Private file-reference metadata. Preserve the legacy Swift JSON body, exact
//! version digest and namespace used by installed sandboxed clients.
use crate::{Status, bytes, guard};
use base64::{Engine, engine::general_purpose::STANDARD};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::ffi::{CStr, CString, c_char, c_void};
use std::fmt::Write;

const LIMIT: usize = 3 * 1024 * 1024;
const MAX_GRANT: usize = 1024 * 1024;
const DIRECTORY_ENVELOPE: &[u8] = b"keeplune-directory-write-v1\0";
type Digest32 = [u8; 32];

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Locator {
    #[serde(rename = "sourceID")]
    source_id: String,
    filename: String,
    read_bookmark: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    write_directory_bookmark: Option<String>,
    last_opened: f64,
}

#[repr(C)]
pub struct LocationFields {
    filename: *const u8,
    filename_length: usize,
    read_grant: *const u8,
    read_length: usize,
    write_grant: *const u8,
    write_length: usize,
    opened: f64,
}

struct Location {
    filename: String,
    read: Vec<u8>,
    write: Option<Vec<u8>>,
    opened: f64,
}
impl Location {
    fn validate(&self) -> Result<(), Status> {
        if self.filename.is_empty()
            || self.filename.len() > 255
            || self.filename.contains(['/', '\0'])
            || matches!(self.filename.as_str(), "." | "..")
            || !self.opened.is_finite()
            || !(1..=MAX_GRANT).contains(&self.read.len())
        {
            return Err(Status::InvalidArgument);
        }
        if let Some(grant) = &self.write {
            if grant.len() > MAX_GRANT {
                return Err(Status::ResourceLimit);
            }
            if !grant
                .strip_prefix(DIRECTORY_ENVELOPE)
                .is_some_and(|data| !data.is_empty())
            {
                return Err(Status::InvalidArgument);
            }
        }
        Ok(())
    }

    fn decode(body: &[u8], id: &Digest32) -> Result<Self, Status> {
        let parsed: Locator = serde_json::from_slice(body).map_err(|_| Status::InvalidArgument)?;
        let decode = |field: &str| STANDARD.decode(field).map_err(|_| Status::InvalidArgument);
        if decode(&parsed.source_id)?.as_slice() != id {
            return Err(Status::InvalidArgument);
        }
        let value = Self {
            filename: parsed.filename,
            opened: parsed.last_opened,
            read: decode(&parsed.read_bookmark)?,
            write: parsed
                .write_directory_bookmark
                .as_deref()
                .map(decode)
                .transpose()?,
        };
        value.validate()?;
        Ok(value)
    }

    unsafe fn from_fields(fields: &LocationFields) -> Result<Self, Status> {
        let name = unsafe { bytes(fields.filename, fields.filename_length, 255)? };
        let read = unsafe { bytes(fields.read_grant, fields.read_length, MAX_GRANT)? };
        let write = unsafe { bytes(fields.write_grant, fields.write_length, MAX_GRANT)? };
        Ok(Self {
            filename: std::str::from_utf8(name)
                .map_err(|_| Status::InvalidArgument)?
                .to_owned(),
            read: read.to_vec(),
            write: (!fields.write_grant.is_null()).then(|| write.to_vec()),
            opened: fields.opened,
        })
    }

    fn encode(self, id: &Digest32) -> Result<Vec<u8>, Status> {
        self.validate()?;
        let record = Locator {
            source_id: STANDARD.encode(id),
            filename: self.filename,
            read_bookmark: STANDARD.encode(self.read),
            write_directory_bookmark: self.write.map(|w| STANDARD.encode(w)),
            last_opened: self.opened,
        };
        let body = serde_json::to_vec(&record).map_err(|_| Status::InvalidArgument)?;
        if body.len() > LIMIT - 40 {
            return Err(Status::ResourceLimit);
        }
        Ok(body)
    }

    fn fields(&self) -> LocationFields {
        let (write_grant, write_length) = self
            .write
            .as_ref()
            .map_or((std::ptr::null(), 0), |w| (w.as_ptr(), w.len()));
        LocationFields {
            filename: self.filename.as_ptr(),
            filename_length: self.filename.len(),
            read_grant: self.read.as_ptr(),
            read_length: self.read.len(),
            write_grant,
            write_length,
            opened: self.opened,
        }
    }
}

fn payload<'a>(record: &'a [u8], magic: &[u8; 8]) -> Result<&'a [u8], Status> {
    if record.len() < 40 || !record.starts_with(magic) {
        return Err(Status::InvalidArgument);
    }
    let (content, hash) = record.split_at(record.len() - 32);
    if Sha256::digest(content).as_slice() != hash {
        return Err(Status::InvalidArgument);
    }
    Ok(&content[8..])
}
fn names(id: &Digest32) -> (CString, CString) {
    let mut name = String::with_capacity(82);
    for byte in id {
        write!(&mut name, "{byte:02x}").expect("string formatting");
    }
    name.push_str(".location");
    let recent = CString::new(name.as_str()).expect("hexadecimal name");
    name.push_str(".detached");
    (recent, CString::new(name).expect("hexadecimal name"))
}

type Read = unsafe extern "C" fn(*mut c_void, *const c_char, *mut u8, usize, *mut usize) -> u32;
type Replace =
    unsafe extern "C" fn(*mut c_void, *const c_char, *const u8, usize, *const u8, usize) -> u32;
type Move = unsafe extern "C" fn(*mut c_void, *const c_char, *const c_char) -> u32;
type SyncDirectory = unsafe extern "C" fn(*mut c_void) -> u32;
type Emit = unsafe extern "C" fn(*mut c_void, *const u8, *const LocationFields, *const u8) -> u32;

#[repr(C)]
pub struct LocationStore {
    read: Option<Read>,
    replace: Option<Replace>,
    move_exclusive: Option<Move>,
    sync_directory: Option<SyncDirectory>,
    emit: Option<Emit>,
}
struct Directory<'a> {
    port: &'a LocationStore,
    ctx: *mut c_void,
}
fn checked(code: u32) -> Result<(), Status> {
    match code {
        0 => Ok(()),
        1 => Err(Status::InvalidArgument),
        4 => Err(Status::StaleEpoch),
        9 => Err(Status::ResourceLimit),
        10 => Err(Status::Conflict),
        11 => Err(Status::NotFound),
        _ => Err(Status::StorageUnavailable),
    }
}
impl Directory<'_> {
    fn read(&self, name: &CStr, max: usize) -> Result<Option<Vec<u8>>, Status> {
        let mut buf = vec![0; max];
        let mut count = 0;
        let read = self.port.read.ok_or(Status::InvalidArgument)?;
        let status = unsafe {
            read(
                self.ctx,
                name.as_ptr(),
                buf.as_mut_ptr(),
                buf.len(),
                &mut count,
            )
        };
        if status == Status::NotFound as u32 {
            return Ok(None);
        }
        checked(status)?;
        if count > max {
            return Err(Status::ResourceLimit);
        }
        buf.truncate(count);
        Ok(Some(buf))
    }
    fn location(&self, name: &CStr, id: &Digest32) -> Result<Option<Vec<u8>>, Status> {
        let record = self.read(name, LIMIT)?;
        if let Some(bytes) = &record {
            Location::decode(payload(bytes, b"KLLOC001")?, id)?;
        }
        Ok(record)
    }
    fn emit(&self, record: &[u8], id: &Digest32) -> Result<(), Status> {
        let value = Location::decode(payload(record, b"KLLOC001")?, id)?;
        let version = Sha256::digest(record);
        let emit = self.port.emit.ok_or(Status::InvalidArgument)?;
        checked(unsafe { emit(self.ctx, id.as_ptr(), &value.fields(), version.as_ptr()) })
    }
    fn sync(&self) -> Result<(), Status> {
        checked(unsafe { self.port.sync_directory.ok_or(Status::InvalidArgument)?(self.ctx) })
    }
    fn legacy(&self) -> Result<(), Status> {
        let Some(index) = self.read(c"recent.index", 360)? else {
            return Ok(());
        };
        let ids = payload(&index, b"KLREC001")?;
        if !ids.len().is_multiple_of(32) {
            return Err(Status::ResourceLimit);
        }
        let mut seen = std::collections::HashSet::new();
        for bytes in ids.chunks_exact(32) {
            let id = bytes.try_into().expect("exact identity");
            if !seen.insert(id) {
                return Err(Status::InvalidArgument);
            }
            if let Some(record) = self.location(&names(id).0, id)? {
                self.emit(&record, id)?;
            }
        }
        Ok(())
    }
    fn run(
        &self,
        op: u32,
        id: &Digest32,
        expected: Option<&Digest32>,
        update: Option<LocationUpdate>,
    ) -> Result<(), Status> {
        let (recent, detached) = names(id);
        let active = self.location(&recent, id)?;
        match op {
            1 | 2 => {
                let record = match active {
                    None if op == 1 => self.location(&detached, id)?,
                    other => other,
                };
                if let Some(bytes) = record {
                    self.emit(&bytes, id)?;
                }
                Ok(())
            }
            3 | 4 => {
                let inactive = self.location(&detached, id)?;
                let (from, to, source, target) = if op == 3 {
                    (&detached, &recent, inactive, active)
                } else {
                    (&recent, &detached, active, inactive)
                };
                if source.is_some() {
                    if target.is_some() {
                        return Err(Status::Conflict);
                    }
                    let rename = self.port.move_exclusive.ok_or(Status::InvalidArgument)?;
                    checked(unsafe { rename(self.ctx, from.as_ptr(), to.as_ptr()) })?;
                } else if op == 3 && target.is_none() {
                    return Err(Status::NotFound);
                }
                self.sync()
            }
            5 | 7 | 8 => {
                let inactive = self.location(&detached, id)?;
                if active.is_some() && inactive.is_some() {
                    return Err(Status::Conflict);
                }
                let name = if active.is_some() { recent } else { detached };
                let old = active.or(inactive);
                let version = old.as_ref().map(|r| Digest32::from(Sha256::digest(r)));
                if version.as_ref() != expected {
                    return Err(Status::Conflict);
                }
                let current = || {
                    let record = old.as_deref().ok_or(Status::NotFound)?;
                    Location::decode(payload(record, b"KLLOC001")?, id)
                };
                let value = match update.ok_or(Status::InvalidArgument)? {
                    LocationUpdate::Replace(value) => value,
                    LocationUpdate::Refresh(read) => Location { read, ..current()? },
                    LocationUpdate::Opened(mut value) => {
                        if value.write.is_none() && old.is_some() {
                            value.write = current()?.write;
                        }
                        value
                    }
                };
                let body = value.encode(id)?;
                let mut record = Vec::with_capacity(body.len() + 40);
                record.extend_from_slice(b"KLLOC001");
                record.extend_from_slice(&body);
                record.extend_from_slice(&Sha256::digest(&record));
                let replace = self.port.replace.ok_or(Status::InvalidArgument)?;
                let (ptr, len) = old
                    .as_ref()
                    .map_or((std::ptr::null(), 0), |v| (v.as_ptr(), v.len()));
                checked(unsafe {
                    replace(
                        self.ctx,
                        name.as_ptr(),
                        ptr,
                        len,
                        record.as_ptr(),
                        record.len(),
                    )
                })?;
                self.sync()?;
                if self.location(&name, id)?.as_ref() != Some(&record) {
                    return Err(Status::Conflict);
                }
                self.emit(&record, id)
            }
            _ => Err(Status::InvalidArgument),
        }
    }
}

enum LocationUpdate {
    Replace(Location),
    Refresh(Vec<u8>),
    Opened(Location),
}

/// # Safety
/// The caller lends the directory port and its context synchronously. Non-null
/// identities/versions point to 32 readable bytes. See keeplune.h.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_source_locations(
    operation: u32,
    identity: *const Digest32,
    version: *const Digest32,
    fields: *const LocationFields,
    port: *const LocationStore,
    ctx: *mut c_void,
) -> u32 {
    guard(|| {
        let store = Directory {
            port: unsafe { port.as_ref() }.ok_or(Status::InvalidArgument)?,
            ctx,
        };
        if operation == 6 && identity.is_null() && version.is_null() && fields.is_null() {
            return store.legacy();
        }
        let id = unsafe { identity.as_ref() }.ok_or(Status::InvalidArgument)?;
        let update = match operation {
            5 | 8 => {
                let fields = unsafe { fields.as_ref() }.ok_or(Status::InvalidArgument)?;
                let location = unsafe { Location::from_fields(fields)? };
                Some(if operation == 5 {
                    LocationUpdate::Replace(location)
                } else {
                    LocationUpdate::Opened(location)
                })
            }
            7 if !version.is_null() => {
                let fields = unsafe { fields.as_ref() }.ok_or(Status::InvalidArgument)?;
                if !fields.filename.is_null()
                    || fields.filename_length != 0
                    || !fields.write_grant.is_null()
                    || fields.write_length != 0
                {
                    return Err(Status::InvalidArgument);
                }
                let read = unsafe { bytes(fields.read_grant, fields.read_length, MAX_GRANT)? };
                Some(LocationUpdate::Refresh(read.to_vec()))
            }
            1..=4 if version.is_null() && fields.is_null() => None,
            _ => return Err(Status::InvalidArgument),
        };
        store.run(operation, id, unsafe { version.as_ref() }, update)
    })
}
