//! Private enrollment ownership metadata only; never authentication material.
//! A borrowed directory and its platform fence remain on the caller's scope.
use crate::fd_directory::{EnrollmentNamespace, NamespaceFence, enrollment_namespace};
use rustix::fs::{self, AtFlags, FileType, FlockOperation, Mode, OFlags};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    fs::{File, Metadata},
    io::{self, Read, Seek, Write},
    os::{fd::BorrowedFd, unix::fs::MetadataExt},
    sync::atomic::{AtomicBool, Ordering},
};
use vault_application::quick_unlock::{
    EnrollmentIntent, EnrollmentJournal, EnrollmentJournalPhase as Phase,
    EnrollmentJournalPublication, EnrollmentJournalRecord as Record, JOURNAL_RECORD_BYTES,
};
use vault_domain::CoreError;

pub mod configuration;

const LOCK: &str = ".enrollment.lock";
const MAX_ACTIVE: usize = 64;
const MAX_ENTRIES: usize = 129; // 64 final + 64 staging + the operation lock.

/// Trusted platform port: exactly one atomic rename syscall, no fallback,
/// allocation, file IO, hashing, callbacks, or reentry into Core. `create_only`
/// requires atomic no-replace; false requires atomic exchange preserving both
/// existing objects. Success must mean the namespace syscall succeeded.
pub trait EnrollmentAtomicNamespace: Send + Sync {
    fn rename(
        &self,
        directory: BorrowedFd<'_>,
        from: &str,
        to: &str,
        create_only: bool,
    ) -> io::Result<()>;
}

pub struct FileEnrollmentJournal<'a> {
    directory: BorrowedFd<'a>,
    authority: &'a dyn NamespaceFence,
    identity: (u64, u64),
    namespace: Option<&'a dyn EnrollmentAtomicNamespace>,
    #[cfg(test)]
    fault: Option<Fault>,
}
#[cfg(test)]
#[derive(Clone, Copy, PartialEq, Eq)]
enum Fault {
    StageSynced,
    NamespacePublished,
    DirectorySynced,
}

#[derive(Clone, PartialEq, Eq)]
struct Stamp {
    device: u64,
    inode: u64,
    size: u64,
    mode: u32,
    uid: u32,
    links: u64,
    modified: (i64, i64),
    changed: (i64, i64),
}
impl From<Metadata> for Stamp {
    fn from(value: Metadata) -> Self {
        Self {
            device: value.dev(),
            inode: value.ino(),
            size: value.len(),
            mode: value.mode(),
            uid: value.uid(),
            links: value.nlink(),
            modified: (value.mtime(), value.mtime_nsec()),
            changed: (value.ctime(), value.ctime_nsec()),
        }
    }
}
struct FileRow {
    bytes: Vec<u8>,
    stamp: Stamp,
}
struct Group {
    intent: EnrollmentIntent,
    final_row: Option<(Record, FileRow)>,
    stage: Option<FileRow>,
}
type Groups = BTreeMap<[u8; 32], Group>;

fn hex(bytes: [u8; 32]) -> String {
    bytes.iter().map(|v| format!("{v:02x}")).collect()
}
fn parse_hex(text: &str) -> Result<[u8; 32], CoreError> {
    if text.len() != 64
        || !text
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    {
        return Err(CoreError::InvalidArgument);
    }
    let mut value = [0; 32];
    for (index, chunk) in text.as_bytes().chunks_exact(2).enumerate() {
        let nibble = |v: u8| if v <= b'9' { v - b'0' } else { v - b'a' + 10 };
        value[index] = nibble(chunk[0]) * 16 + nibble(chunk[1]);
    }
    Ok(value)
}
fn final_name(record: Record) -> String {
    format!(
        "enroll-{}.journal",
        hex(record.intent().record().identifier())
    )
}
fn stage_name(record: Record) -> String {
    let intent = record.intent();
    format!(
        "stage-{}-{}-{}-{:016x}.candidate",
        hex(intent.record().identifier()),
        hex(intent.source().bytes()),
        hex(intent.ownership()),
        intent.credential_version()
    )
}
fn intent_record(
    source: [u8; 32],
    record: [u8; 32],
    ownership: [u8; 32],
    version: u64,
) -> Result<Record, CoreError> {
    let mut bytes = [0; JOURNAL_RECORD_BYTES];
    bytes[..8].copy_from_slice(b"KLENRL01");
    bytes[8] = 1;
    bytes[16..48].copy_from_slice(&source);
    bytes[48..80].copy_from_slice(&record);
    bytes[80..112].copy_from_slice(&ownership);
    bytes[112..120].copy_from_slice(&version.to_le_bytes());
    let hash = Sha256::digest(&bytes[..120]);
    bytes[120..].copy_from_slice(&hash);
    Record::decode(&bytes)
}
fn stage_identity(name: &str) -> Result<Record, CoreError> {
    let value = name
        .strip_prefix("stage-")
        .and_then(|s| s.strip_suffix(".candidate"))
        .ok_or(CoreError::InvalidArgument)?;
    let parts: Vec<_> = value.split('-').collect();
    if parts.len() != 4
        || parts[3].len() != 16
        || !parts[3]
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    {
        return Err(CoreError::InvalidArgument);
    }
    intent_record(
        parse_hex(parts[1])?,
        parse_hex(parts[0])?,
        parse_hex(parts[2])?,
        u64::from_str_radix(parts[3], 16).map_err(|_| CoreError::InvalidArgument)?,
    )
}

fn validate_stage(bytes: &[u8], hint: Record) -> Result<(), CoreError> {
    // A torn candidate may lack its checksum, but cannot carry someone else's
    // source/nonce/version under this complete owned staging filename.
    let expected = hint.encode();
    let prefix = bytes.len().min(8);
    if bytes[..prefix] != expected[..prefix] || (bytes.len() > 8 && !matches!(bytes[8], 1..=3)) {
        return Err(CoreError::InvalidArgument);
    }
    if bytes.len() > 9 && bytes[9..bytes.len().min(120)] != expected[9..bytes.len().min(120)] {
        return Err(CoreError::Conflict);
    }
    if let Ok(record) = Record::decode(bytes)
        && record.intent() != hint.intent()
    {
        return Err(CoreError::Conflict);
    }
    Ok(())
}

impl<'a> FileEnrollmentJournal<'a> {
    pub fn new(
        directory: BorrowedFd<'a>,
        authority: &'a dyn NamespaceFence,
    ) -> Result<Self, CoreError> {
        #[cfg(not(any(target_os = "linux", target_os = "android", target_os = "redox")))]
        {
            let _ = (directory, authority);
            Err(CoreError::UnsupportedFormat)
        }
        #[cfg(any(target_os = "linux", target_os = "android", target_os = "redox"))]
        {
            authority.check().map_err(|_| CoreError::StaleEpoch)?;
            let identity = Self::private_directory(directory)?;
            Ok(Self {
                directory,
                authority,
                identity,
                namespace: None,
                #[cfg(test)]
                fault: None,
            })
        }
    }
    pub fn with_namespace(
        directory: BorrowedFd<'a>,
        authority: &'a dyn NamespaceFence,
        namespace: &'a dyn EnrollmentAtomicNamespace,
    ) -> Result<Self, CoreError> {
        authority.check().map_err(|_| CoreError::StaleEpoch)?;
        let identity = Self::private_directory(directory)?;
        Ok(Self {
            directory,
            authority,
            identity,
            namespace: Some(namespace),
            #[cfg(test)]
            fault: None,
        })
    }
    #[allow(clippy::unnecessary_cast)] // Unix stat field widths differ.
    fn private_directory(directory: BorrowedFd<'_>) -> Result<(u64, u64), CoreError> {
        let value = fs::fstat(directory).map_err(|_| CoreError::Internal)?;
        if FileType::from_raw_mode(value.st_mode) != FileType::Directory
            || value.st_mode & 0o7777 != 0o700
            || value.st_uid != rustix::process::geteuid().as_raw()
        {
            return Err(CoreError::InvalidArgument);
        }
        Ok((value.st_dev as u64, value.st_ino as u64))
    }
    fn check(&self) -> Result<(), CoreError> {
        self.authority.check().map_err(|_| CoreError::StaleEpoch)?;
        if Self::private_directory(self.directory)? != self.identity {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }
    fn io(&self, error: impl Into<io::Error>) -> CoreError {
        let error = error.into();
        self.authority.observe_io_error(&error);
        match error.kind() {
            io::ErrorKind::AlreadyExists | io::ErrorKind::WouldBlock => CoreError::Conflict,
            io::ErrorKind::Unsupported => CoreError::UnsupportedFormat,
            _ => CoreError::Internal,
        }
    }
    fn file_metadata(value: Metadata) -> Result<Stamp, CoreError> {
        if !value.is_file()
            || value.mode() & 0o7777 != 0o600
            || value.uid() != rustix::process::geteuid().as_raw()
            || value.nlink() != 1
        {
            return Err(CoreError::InvalidArgument);
        }
        Ok(value.into())
    }
    fn locked<T>(&self, action: impl FnOnce() -> Result<T, CoreError>) -> Result<T, CoreError> {
        self.check()?;
        let lock = File::from(
            fs::openat(
                self.directory,
                LOCK,
                OFlags::RDWR
                    | OFlags::CREATE
                    | OFlags::NOFOLLOW
                    | OFlags::CLOEXEC
                    | OFlags::NONBLOCK,
                Mode::RUSR | Mode::WUSR,
            )
            .map_err(|e| self.io(e))?,
        );
        let stamp = Self::file_metadata(lock.metadata().map_err(|e| self.io(e))?)?;
        if stamp.size != 0 {
            return Err(CoreError::InvalidArgument);
        }
        fs::flock(&lock, FlockOperation::NonBlockingLockExclusive).map_err(|e| self.io(e))?;
        let result = action()?;
        self.check()?;
        Ok(result)
    }
    #[allow(clippy::unnecessary_cast)] // Unix stat field widths differ.
    fn named_same(&self, name: &str, stamp: &Stamp) -> Result<(), CoreError> {
        let value =
            fs::statat(self.directory, name, AtFlags::SYMLINK_NOFOLLOW).map_err(|e| self.io(e))?;
        if FileType::from_raw_mode(value.st_mode) != FileType::RegularFile
            || value.st_dev as u64 != stamp.device
            || value.st_ino as u64 != stamp.inode
        {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }
    fn read_file(&self, name: &str) -> Result<FileRow, CoreError> {
        self.read_file_bounded(name, JOURNAL_RECORD_BYTES)
    }
    fn read_file_bounded(&self, name: &str, limit: usize) -> Result<FileRow, CoreError> {
        self.check()?;
        let mut file = File::from(
            fs::openat(
                self.directory,
                name,
                OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK,
                Mode::empty(),
            )
            .map_err(|e| self.io(e))?,
        );
        let before = Self::file_metadata(file.metadata().map_err(|e| self.io(e))?)?;
        self.named_same(name, &before)?;
        if before.size > limit as u64 {
            return Err(CoreError::ResourceLimit);
        }
        let mut bytes = Vec::with_capacity(limit);
        (&mut file)
            .take((limit + 1) as u64)
            .read_to_end(&mut bytes)
            .map_err(|e| self.io(e))?;
        let after = Self::file_metadata(file.metadata().map_err(|e| self.io(e))?)?;
        if before != after || bytes.len() as u64 != after.size {
            return Err(CoreError::Conflict);
        }
        self.named_same(name, &after)?;
        Ok(FileRow {
            bytes,
            stamp: after,
        })
    }
    fn scan(&self) -> Result<Groups, CoreError> {
        self.check()?;
        let mut groups: Groups = BTreeMap::new();
        let mut count = 0;
        for entry in fs::Dir::read_from(self.directory).map_err(|e| self.io(e))? {
            let entry = entry.map_err(|e| self.io(e))?;
            let bytes = entry.file_name().to_bytes();
            if bytes == b"." || bytes == b".." {
                continue;
            }
            count += 1;
            if count > MAX_ENTRIES {
                return Err(CoreError::ResourceLimit);
            }
            let name = std::str::from_utf8(bytes).map_err(|_| CoreError::InvalidArgument)?;
            if name == LOCK {
                continue;
            }
            if let Some(id) = name
                .strip_prefix("enroll-")
                .and_then(|v| v.strip_suffix(".journal"))
            {
                let id = parse_hex(id)?;
                let row = self.read_file(name)?;
                let record = Record::decode(&row.bytes)?;
                if record.intent().record().identifier() != id {
                    return Err(CoreError::Conflict);
                }
                let group = groups.entry(id).or_insert_with(|| Group {
                    intent: record.intent(),
                    final_row: None,
                    stage: None,
                });
                if group.intent != record.intent() || group.final_row.is_some() {
                    return Err(CoreError::Conflict);
                }
                group.final_row = Some((record, row));
            } else if name.starts_with("stage-") {
                let hint = stage_identity(name)?;
                let row = self.read_file(name)?;
                // Partial staging is never a committed record. Its complete
                // non-secret identity in the filename preserves cold cleanup.
                validate_stage(&row.bytes, hint)?;
                let id = hint.intent().record().identifier();
                let group = groups.entry(id).or_insert_with(|| Group {
                    intent: hint.intent(),
                    final_row: None,
                    stage: None,
                });
                if group.intent != hint.intent() || group.stage.is_some() {
                    return Err(CoreError::Conflict);
                }
                group.stage = Some(row);
            } else {
                return Err(CoreError::InvalidArgument);
            }
        }
        let active = groups
            .values()
            .filter(|group| {
                group
                    .final_row
                    .as_ref()
                    .is_none_or(|(row, _)| row.phase() != Phase::Retired)
            })
            .count();
        if active > MAX_ACTIVE {
            return Err(CoreError::ResourceLimit);
        }
        Ok(groups)
    }
    fn rows(groups: Groups) -> Result<Vec<Record>, CoreError> {
        let mut rows = Vec::new();
        for group in groups.into_values() {
            if let Some((record, _)) = group.final_row {
                // Published final metadata always wins over complete or partial
                // staging; stale candidates must not delete a committed OS item.
                if record.phase() != Phase::Retired {
                    rows.push(record);
                }
            } else {
                rows.push(intent_record(
                    group.intent.source().bytes(),
                    group.intent.record().identifier(),
                    group.intent.ownership(),
                    group.intent.credential_version(),
                )?);
            }
        }
        Ok(rows)
    }
    fn stage(&self, record: Record, existing: Option<&FileRow>) -> Result<String, CoreError> {
        let name = stage_name(record);
        if let Some(previous) = existing {
            let current = self.read_file(&name)?;
            if current.bytes != previous.bytes || current.stamp != previous.stamp {
                return Err(CoreError::Conflict);
            }
        }
        let mut file = File::from(
            fs::openat(
                self.directory,
                &name,
                OFlags::RDWR
                    | OFlags::CREATE
                    | OFlags::NOFOLLOW
                    | OFlags::CLOEXEC
                    | OFlags::NONBLOCK,
                Mode::RUSR | Mode::WUSR,
            )
            .map_err(|e| self.io(e))?,
        );
        let current = Self::file_metadata(file.metadata().map_err(|e| self.io(e))?)?;
        if let Some(previous) = existing {
            if current != previous.stamp {
                return Err(CoreError::Conflict);
            }
        } else if current.size != 0 {
            return Err(CoreError::Conflict);
        }
        self.named_same(&name, &current)?;
        file.set_len(0).map_err(|e| self.io(e))?;
        file.rewind().map_err(|e| self.io(e))?;
        file.write_all(&record.encode()).map_err(|e| self.io(e))?;
        file.sync_all().map_err(|e| self.io(e))?;
        let read = self.read_file(&name)?;
        if read.bytes != record.encode() {
            return Err(CoreError::Conflict);
        }
        Ok(name)
    }
    fn mutation(
        &self,
        operation: EnrollmentNamespace<'_>,
    ) -> Result<(bool, Option<io::Error>), CoreError> {
        let success = AtomicBool::new(false);
        let result = self.authority.publish(enrollment_namespace(
            self.directory,
            operation,
            self.namespace,
            &success,
        ));
        let published = success.load(Ordering::SeqCst);
        if published {
            Ok((true, result.err()))
        } else {
            Err(result.err().map_or(CoreError::Internal, |e| self.io(e)))
        }
    }
    fn sync(&self) -> Result<(), CoreError> {
        fs::fsync(self.directory).map_err(|e| self.io(e))
    }
    fn persist_with(
        &self,
        record: Record,
        publish: impl FnOnce(&mut dyn FnMut() -> Result<(), CoreError>) -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        self.locked(|| {
            let id = record.intent().record().identifier();
            let groups = self.scan()?;
            let group = groups.get(&id);
            if group.is_some_and(|group| group.intent != record.intent()) {
                return Err(CoreError::Conflict);
            }
            let final_row = group.and_then(|group| group.final_row.as_ref());
            let stage = group.and_then(|group| group.stage.as_ref());
            let mut tail = None;
            if final_row.is_some_and(|(old, _)| {
                (old.phase() == Phase::Retired && record.phase() != Phase::Retired)
                    || (old.phase() == Phase::Committed && record.phase() == Phase::Intent)
            }) {
                return Err(CoreError::Conflict);
            }
            if record.phase() == Phase::Committed && final_row.is_none() {
                return Err(CoreError::Conflict);
            }
            if record.phase() != Phase::Retired
                && group.is_none()
                && groups
                    .values()
                    .filter(|group| {
                        group
                            .final_row
                            .as_ref()
                            .is_none_or(|(row, _)| row.phase() != Phase::Retired)
                    })
                    .count()
                    >= MAX_ACTIVE
            {
                return Err(CoreError::ResourceLimit);
            }
            let candidate = self.stage(record, stage)?;
            #[cfg(test)]
            if self.fault == Some(Fault::StageSynced) {
                return Err(CoreError::Internal);
            }
            // Full target/staging recheck remains outside the Core fence.
            let current = self.scan()?;
            let current = current.get(&id).ok_or(CoreError::Conflict)?;
            if current.intent != record.intent()
                || current
                    .final_row
                    .as_ref()
                    .map(|(r, f)| (r.encode(), &f.stamp))
                    != final_row.map(|(r, f)| (r.encode(), &f.stamp))
            {
                return Err(CoreError::Conflict);
            }
            let name = final_name(record);
            let mut action = || {
                let (_, error) = self.mutation(EnrollmentNamespace::Rename {
                    from: &candidate,
                    to: &name,
                    create_only: final_row.is_none(),
                })?;
                tail = error;
                Ok(())
            };
            publish(&mut action)?;
            #[cfg(test)]
            if self.fault == Some(Fault::NamespacePublished) {
                return Err(CoreError::Internal);
            }
            if let Some(error) = tail {
                return Err(self.io(error));
            }
            self.sync()?;
            #[cfg(test)]
            if self.fault == Some(Fault::DirectorySynced) {
                return Err(CoreError::Internal);
            }
            self.check()?;
            let saved = self.read_file(&name)?;
            if saved.bytes != record.encode() {
                return Err(CoreError::Conflict);
            }
            if let Some((_, old)) = final_row {
                let displaced = self.read_file(&candidate)?;
                if displaced.bytes != old.bytes
                    || displaced.stamp.device != old.stamp.device
                    || displaced.stamp.inode != old.stamp.inode
                {
                    return Err(CoreError::Conflict);
                }
                let (_, error) = self.mutation(EnrollmentNamespace::Remove(&candidate))?;
                if let Some(error) = error {
                    return Err(self.io(error));
                }
                self.sync()?;
            }
            if record.phase() == Phase::Retired {
                // The exact retirement row is published first. Any failed
                // identity check above leaves both namespace proofs intact.
                let (_, error) = self.mutation(EnrollmentNamespace::Remove(&name))?;
                if let Some(error) = error {
                    return Err(self.io(error));
                }
                self.sync()?;
                if self.scan()?.contains_key(&id) {
                    return Err(CoreError::Conflict);
                }
            }
            Ok(())
        })
    }
}
impl EnrollmentJournal for FileEnrollmentJournal<'_> {
    fn persist(
        &self,
        record: Record,
        publication: &EnrollmentJournalPublication<'_>,
    ) -> Result<(), CoreError> {
        self.persist_with(record, |operation| publication.publish(operation))
    }
    fn load(&self) -> Result<Vec<Record>, CoreError> {
        self.locked(|| Self::rows(self.scan()?))
    }
}

#[cfg(test)]
mod tests;
