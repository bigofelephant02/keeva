//! Scoped access to the original encrypted file. Recovery and backups still
//! use their own private directory capabilities.
use super::*;
use std::cell::Cell;
use vault_application::storage::{EncryptedSnapshot, StorageVersion};

type ReceiveBytes = unsafe extern "C" fn(*mut c_void, *const u8, usize) -> u32;
type PublishFile = unsafe extern "C" fn(*mut c_void, Action, *mut c_void) -> u32;

#[repr(C)]
pub struct KlSelectedFileOps {
    context: *mut c_void,
    source_id: [u8; 32],
    read: Option<unsafe extern "C" fn(*mut c_void, ReceiveBytes, *mut c_void) -> u32>,
    replace: Option<
        unsafe extern "C" fn(*mut c_void, *const u8, usize, PublishFile, *mut c_void) -> u32,
    >,
}

pub(super) enum OriginalFile {
    Directory(AuthorizedFileState),
    Selected(RecoveryId),
}
impl From<AuthorizedFileState> for OriginalFile {
    fn from(state: AuthorizedFileState) -> Self {
        Self::Directory(state)
    }
}

pub(super) struct OriginalScope<'a> {
    transport: OriginalTransport<'a>,
    pub(super) fence: Fence,
    selected_version: Cell<Option<StorageVersion>>,
}
enum OriginalTransport<'a> {
    Directory(BorrowedFd<'a>),
    Selected(&'a KlSelectedFileOps),
}

impl<'a> OriginalScope<'a> {
    /// Both transports and all callback contexts are valid for the current
    /// synchronous native invocation only.
    pub(super) unsafe fn borrow(raw: KlLocalScope) -> Result<Self, Status> {
        if raw.selected_file.is_null() {
            let (fd, fence) = unsafe { scope(raw)? };
            return Ok(Self {
                transport: OriginalTransport::Directory(fd),
                fence,
                selected_version: Cell::new(None),
            });
        }
        if raw.descriptor != -1 || raw.reserved != 0 {
            return Err(Status::InvalidArgument);
        }
        let ops = unsafe { &*raw.selected_file };
        if ops.context.is_null() || ops.read.is_none() || ops.replace.is_none() {
            return Err(Status::InvalidArgument);
        }
        Ok(Self {
            transport: OriginalTransport::Selected(ops),
            fence: Fence::from_callbacks(raw.callbacks)?,
            selected_version: Cell::new(None),
        })
    }

    pub(super) fn bind_new(&self, id: RecoveryId, name: &str) -> Result<OriginalFile, Status> {
        match self.transport {
            OriginalTransport::Directory(fd) => AuthorizedFileState::new(fd, name, &self.fence)
                .map(OriginalFile::Directory)
                .map_err(storage),
            OriginalTransport::Selected(ops) if ops.source_id == id.bytes() => {
                Ok(OriginalFile::Selected(id))
            }
            OriginalTransport::Selected(_) => Err(Status::Conflict),
        }
    }

    pub(super) fn verify(&self, file: &OriginalFile) -> Result<(), StorageError> {
        match (&self.transport, file) {
            (OriginalTransport::Directory(fd), OriginalFile::Directory(state)) => {
                state.bind(*fd, &self.fence)?;
                Ok(())
            }
            (OriginalTransport::Selected(ops), OriginalFile::Selected(id))
                if ops.source_id == id.bytes() =>
            {
                self.check()
            }
            _ => Err(StorageError::InvalidLocator),
        }
    }

    pub(super) fn read(
        &self,
        file: &OriginalFile,
        name: &str,
    ) -> Result<EncryptedSnapshot, StorageError> {
        self.verify(file)?;
        match (&self.transport, file) {
            (OriginalTransport::Directory(fd), OriginalFile::Directory(state)) => {
                state.bind(*fd, &self.fence)?.read_snapshot(name)
            }
            (OriginalTransport::Selected(ops), OriginalFile::Selected(_)) => {
                self.selected_version.set(None);
                let mut bytes: Option<Vec<u8>> = None;
                let status = unsafe {
                    ops.read.expect("validated read")(
                        ops.context,
                        receive,
                        std::ptr::from_mut(&mut bytes).cast(),
                    )
                };
                operation_result(status)?;
                self.check()?;
                let snapshot = EncryptedSnapshot {
                    bytes: bytes.ok_or(StorageError::Unavailable)?,
                    version: StorageVersion(
                        allocate_handle().map_err(|_| StorageError::ResourceLimit)?,
                    ),
                };
                self.selected_version.set(Some(snapshot.version));
                Ok(snapshot)
            }
            _ => Err(StorageError::InvalidLocator),
        }
    }

    pub(super) fn recover(&self, file: &OriginalFile, name: &str) -> Result<(), StorageError> {
        self.verify(file)?;
        if let (OriginalTransport::Directory(fd), OriginalFile::Directory(state)) =
            (&self.transport, file)
        {
            state.bind(*fd, &self.fence)?.recover(name)?;
        }
        // A selected-file replace has no original-file sidecar. Its durable
        // encrypted candidate remains in the Core recovery store.
        Ok(())
    }

    pub(super) fn read_with_pending_transaction(
        &self,
        file: &OriginalFile,
        name: &str,
    ) -> Result<EncryptedSnapshot, StorageError> {
        self.verify(file)?;
        match (&self.transport, file) {
            (OriginalTransport::Directory(fd), OriginalFile::Directory(state)) => state
                .bind(*fd, &self.fence)?
                .read_with_pending_transaction(name),
            _ => self.read(file, name),
        }
    }

    pub(super) fn settle_published(
        &self,
        file: &OriginalFile,
        name: &str,
        expected: &[u8],
    ) -> Result<(), StorageError> {
        self.verify(file)?;
        if let (OriginalTransport::Directory(fd), OriginalFile::Directory(state)) =
            (&self.transport, file)
        {
            state
                .bind(*fd, &self.fence)?
                .settle_published(name, expected)?;
        }
        Ok(())
    }

    pub(super) fn settle_observed(
        &self,
        file: &OriginalFile,
        name: &str,
        version: StorageVersion,
        authority: &dyn NamespaceFence,
    ) -> Result<(), StorageError> {
        self.verify(file)?;
        if let (OriginalTransport::Directory(fd), OriginalFile::Directory(state)) =
            (&self.transport, file)
        {
            state.bind(*fd, authority)?.settle_observed(name, version)?;
        }
        Ok(())
    }

    pub(super) fn commit(
        &self,
        file: &OriginalFile,
        name: &str,
        candidate: &[u8],
        original: StorageVersion,
    ) -> Result<EncryptedSnapshot, StorageError> {
        self.verify(file)?;
        match (&self.transport, file) {
            (OriginalTransport::Directory(fd), OriginalFile::Directory(state)) => {
                state
                    .bind(*fd, &self.fence)?
                    .commit(name, candidate, Some(original))?;
            }
            (OriginalTransport::Selected(ops), OriginalFile::Selected(_)) => {
                if self.selected_version.take() != Some(original) {
                    return Err(StorageError::Conflict);
                }
                let mut publication = Publication {
                    fence: &self.fence,
                    invoked: false,
                    published: false,
                };
                let status = unsafe {
                    ops.replace.expect("validated replacement")(
                        ops.context,
                        candidate.as_ptr(),
                        candidate.len(),
                        publish,
                        std::ptr::from_mut(&mut publication).cast(),
                    )
                };
                if publication.published && status != 0 {
                    return Err(StorageError::CommitUncertain);
                }
                operation_result(status)?;
                if !publication.published {
                    return Err(StorageError::CommitUncertain);
                }
            }
            _ => return Err(StorageError::InvalidLocator),
        }
        self.read(file, name)
            .map_err(|_| StorageError::CommitUncertain)
    }

    fn check(&self) -> Result<(), StorageError> {
        self.fence.check().map_err(|_| StorageError::Unavailable)
    }
}

unsafe extern "C" fn receive(raw: *mut c_void, data: *const u8, count: usize) -> u32 {
    guard(|| {
        let slot = unsafe { &mut *raw.cast::<Option<Vec<u8>>>() };
        if slot.is_some() || count == 0 {
            return Err(Status::InvalidArgument);
        }
        let input = unsafe { bytes(data, count, vault_application::storage::MAX_SNAPSHOT_BYTES)? };
        let mut output = Vec::new();
        output
            .try_reserve_exact(count)
            .map_err(|_| Status::ResourceLimit)?;
        output.extend_from_slice(input);
        *slot = Some(output);
        Ok(())
    })
}

struct Publication<'a> {
    fence: &'a Fence,
    invoked: bool,
    published: bool,
}

unsafe extern "C" fn publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    let result = || {
        let publication = unsafe { &mut *raw.cast::<Publication<'_>>() };
        if publication.invoked {
            return Err(Status::CommitUncertain);
        }
        publication.invoked = true;
        let fence = publication.fence;
        fence.same_thread().map_err(|_| Status::StaleEpoch)?;
        let (host, ticket) = fence.core.as_ref().ok_or(Status::InvalidArgument)?;
        let status = host
            .save_publication(*ticket, || unsafe {
                fence.callbacks.publish.expect("validated publication")(
                    fence.callbacks.context,
                    action,
                    context,
                )
            })
            .map_err(Status::from)?;
        publication.published = status == 0;
        raw_status(status)
    };
    guard(result)
}

fn operation_result(status: u32) -> Result<(), StorageError> {
    match raw_status(status) {
        Ok(()) => Ok(()),
        Err(Status::Conflict) => Err(StorageError::Conflict),
        Err(Status::ExternalModification) => Err(StorageError::ExternalModification),
        Err(Status::ResourceLimit) => Err(StorageError::ResourceLimit),
        Err(Status::CommitUncertain) => Err(StorageError::CommitUncertain),
        Err(Status::NotFound) => Err(StorageError::NotFound),
        Err(_) => Err(StorageError::Unavailable),
    }
}
