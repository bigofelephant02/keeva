//! Explicit plaintext export to a new user-selected file, never overwriting.
use crate::fd_directory::{NamespaceFence, directory_identity, link_new};
use rustix::fs::{self, AtFlags, Mode, OFlags};
use std::{
    fs::File,
    io::{self, Write},
    os::fd::BorrowedFd,
    sync::atomic::{AtomicU64, Ordering},
    time::{SystemTime, UNIX_EPOCH},
};
use vault_application::{
    attachments::{AttachmentExport, AttachmentPublication},
    storage::StorageError,
};
pub struct AttachmentFile<'a> {
    pub directory: BorrowedFd<'a>,
    pub name: &'a str,
    pub fence: &'a dyn NamespaceFence,
}
struct Temporary<'a> {
    directory: BorrowedFd<'a>,
    name: String,
    active: bool,
}
impl Drop for Temporary<'_> {
    fn drop(&mut self) {
        if self.active {
            let _ = fs::unlinkat(self.directory, &self.name, AtFlags::empty());
        }
    }
}
static NEXT: AtomicU64 = AtomicU64::new(0);
impl AttachmentExport for AttachmentFile<'_> {
    fn write(
        &self,
        bytes: &[u8],
        publication: &AttachmentPublication<'_>,
    ) -> Result<(), StorageError> {
        if self.name.is_empty()
            || self.name.len() > 255
            || self.name == "."
            || self.name == ".."
            || self
                .name
                .chars()
                .any(|c| c.is_control() || c == '/' || c == '\\')
        {
            return Err(StorageError::InvalidLocator);
        }
        if bytes.len() > vault_application::attachments::MAX_ATTACHMENT_BYTES {
            return Err(StorageError::ResourceLimit);
        }
        let mut published = false;
        let mut attempted = false;
        let result = (|| -> io::Result<()> {
            directory_identity(self.directory, false).map_err(io::Error::other)?;
            self.fence.check()?;
            publication
                .check()
                .map_err(|_| io::Error::other("revoked export"))?;
            let nonce = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map_err(io::Error::other)?
                .as_nanos();
            let mut temporary = Temporary {
                directory: self.directory,
                active: false,
                name: format!(
                    ".keeplune-export-{}-{nonce}-{}.pending",
                    std::process::id(),
                    NEXT.fetch_add(1, Ordering::Relaxed)
                ),
            };
            let mut file = File::from(fs::openat(
                self.directory,
                &temporary.name,
                OFlags::WRONLY
                    | OFlags::CREATE
                    | OFlags::EXCL
                    | OFlags::NOFOLLOW
                    | OFlags::CLOEXEC
                    | OFlags::NONBLOCK,
                Mode::RUSR | Mode::WUSR,
            )?);
            temporary.active = true;
            for chunk in bytes.chunks(65536) {
                publication
                    .check()
                    .map_err(|_| io::Error::other("revoked export"))?;
                self.fence.check()?;
                file.write_all(chunk)?;
            }
            file.sync_all()?;
            publication
                .publish(|| {
                    attempted = true;
                    self.fence
                        .publish(link_new(self.directory, &temporary.name, self.name))
                })
                .map_err(|_| io::Error::other("revoked export"))??;
            published = true;
            let staged = fs::fstat(&file)?;
            let target = fs::statat(self.directory, self.name, AtFlags::SYMLINK_NOFOLLOW)?;
            if target.st_dev != staged.st_dev
                || target.st_ino != staged.st_ino
                || target.st_size != bytes.len() as i64
            {
                return Err(io::Error::other("export target changed"));
            }

            fs::unlinkat(self.directory, &temporary.name, AtFlags::empty())?;
            temporary.active = false;
            fs::fsync(self.directory)?;
            Ok(())
        })();
        result.map_err(|error| {
            self.fence.observe_io_error(&error);
            if error.kind() == io::ErrorKind::AlreadyExists {
                StorageError::Conflict
            } else if published || attempted {
                StorageError::CommitUncertain
            } else {
                StorageError::Unavailable
            }
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fd_directory::NamespaceMutation;
    use std::os::{
        fd::AsFd,
        unix::fs::{MetadataExt, symlink},
    };
    use vault_application::{CoreHost, VaultCodec, VaultDocument, attachments::ExportError};
    use vault_domain::{CoreError, EntrySummary};
    struct Document;
    impl VaultDocument for Document {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn attachment_bytes(&self, _: &str, _: &str) -> Result<&[u8], CoreError> {
            Ok(&[7, 0, 255, 42])
        }
    }
    struct Codec;
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document))
        }
    }
    struct Fence {
        deny: bool,
        after_publish_error: bool,
    }
    impl NamespaceFence for Fence {
        fn check(&self) -> io::Result<()> {
            Ok(())
        }
        fn publish(&self, operation: NamespaceMutation<'_>) -> io::Result<()> {
            if self.deny {
                return Err(io::Error::from(io::ErrorKind::PermissionDenied));
            }
            operation.execute()?;
            if self.after_publish_error {
                Err(io::Error::other("injected post-publication failure"))
            } else {
                Ok(())
            }
        }
    }
    #[test]
    fn export_is_exact_private_create_only_and_never_follows_existing_file_or_link() {
        let temporary = tempfile::tempdir().unwrap();
        let directory = File::open(temporary.path()).unwrap();
        let host = CoreHost::default();
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        let fence = Fence {
            deny: false,
            after_publish_error: false,
        };
        let output = AttachmentFile {
            directory: directory.as_fd(),
            name: "synthetic.bin",
            fence: &fence,
        };
        host.export_attachment(token, "id", "name", 0, &output)
            .unwrap();
        let path = temporary.path().join("synthetic.bin");
        assert_eq!(std::fs::read(&path).unwrap(), [7, 0, 255, 42]);
        assert_eq!(std::fs::metadata(&path).unwrap().mode() & 0o777, 0o600);
        assert!(matches!(
            host.export_attachment(token, "id", "name", 0, &output),
            Err(ExportError::Storage(StorageError::Conflict))
        ));
        symlink(&path, temporary.path().join("linked.bin")).unwrap();
        let linked = AttachmentFile {
            directory: directory.as_fd(),
            name: "linked.bin",
            fence: &fence,
        };
        assert!(matches!(
            host.export_attachment(token, "id", "name", 0, &linked),
            Err(ExportError::Storage(StorageError::Conflict))
        ));
        assert_eq!(std::fs::read(&path).unwrap(), [7, 0, 255, 42]);
        assert_eq!(std::fs::read_dir(temporary.path()).unwrap().count(), 2);
    }
    #[test]
    fn denied_or_failed_publication_never_reports_success_and_normal_failure_cleans_pending_plaintext()
     {
        for (deny, after) in [(true, false), (false, true)] {
            let temporary = tempfile::tempdir().unwrap();
            let directory = File::open(temporary.path()).unwrap();
            let host = CoreHost::default();
            let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
            let fence = Fence {
                deny,
                after_publish_error: after,
            };
            let output = AttachmentFile {
                directory: directory.as_fd(),
                name: "synthetic.bin",
                fence: &fence,
            };
            assert!(matches!(
                host.export_attachment(token, "id", "name", 0, &output),
                Err(ExportError::Storage(StorageError::CommitUncertain))
            ));
            assert_eq!(temporary.path().join("synthetic.bin").exists(), after);
            assert_eq!(
                std::fs::read_dir(temporary.path()).unwrap().count(),
                usize::from(after)
            );
        }
    }
    #[test]
    fn invalid_destination_paths_cannot_escape_the_selected_directory() {
        let temporary = tempfile::tempdir().unwrap();
        let directory = File::open(temporary.path()).unwrap();
        let host = CoreHost::default();
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        let fence = Fence {
            deny: false,
            after_publish_error: false,
        };
        for name in ["../outside", "/absolute", ".", "..", "", "bad\\name"] {
            let output = AttachmentFile {
                directory: directory.as_fd(),
                name,
                fence: &fence,
            };
            assert!(matches!(
                host.export_attachment(token, "id", "name", 0, &output),
                Err(ExportError::Storage(StorageError::InvalidLocator))
            ));
        }
        assert_eq!(std::fs::read_dir(temporary.path()).unwrap().count(), 0);
    }
}
