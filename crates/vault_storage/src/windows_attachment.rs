//! Create-only attachment output for a selected Windows destination.
use crate::windows_file::{WindowsFile, open_directory_for_sync};
use std::{
    io::{ErrorKind, Read, Write},
    path::Path,
    sync::Mutex,
};
use vault_application::{
    attachments::{AttachmentExport, AttachmentPublication},
    storage::StorageError,
};

pub struct WindowsAttachmentFile<'a> {
    pub destination: &'a Path,
    pub active: &'a Mutex<bool>,
}

impl AttachmentExport for WindowsAttachmentFile<'_> {
    fn write(
        &self,
        bytes: &[u8],
        publication: &AttachmentPublication<'_>,
    ) -> Result<(), StorageError> {
        let target = WindowsFile {
            destination: self.destination,
        };
        let (parent, _ancestors) = target.pin_destination()?;
        let directory = open_directory_for_sync(parent)?;
        publication.check().map_err(|_| StorageError::Unavailable)?;
        let mut pending =
            tempfile::NamedTempFile::new_in(parent).map_err(|_| StorageError::Unavailable)?;
        for chunk in bytes.chunks(65536) {
            publication.check().map_err(|_| StorageError::Unavailable)?;
            pending
                .write_all(chunk)
                .map_err(|_| StorageError::Unavailable)?;
        }
        pending
            .as_file()
            .sync_all()
            .map_err(|_| StorageError::Unavailable)?;
        let pending = pending.into_temp_path();
        publication
            .publish(|| {
                let active = self.active.lock().map_err(|_| StorageError::Unavailable)?;
                if !*active {
                    return Err(StorageError::Unavailable);
                }
                std::fs::hard_link(&pending, self.destination).map_err(|error| match error.kind() {
                    ErrorKind::AlreadyExists => StorageError::Conflict,
                    _ => StorageError::CommitUncertain,
                })
            })
            .map_err(|_| StorageError::Unavailable)??;
        pending.close().map_err(|_| StorageError::CommitUncertain)?;
        let (mut output, length) = target
            .open_regular()
            .map_err(|_| StorageError::CommitUncertain)?;
        if length != bytes.len() as u64 {
            return Err(StorageError::CommitUncertain);
        }
        let mut verified = [0; 65536];
        for chunk in bytes.chunks(verified.len()) {
            let buffer = &mut verified[..chunk.len()];
            let verified = output.read_exact(buffer).is_ok() && buffer == chunk;
            buffer.fill(0);
            if !verified {
                return Err(StorageError::CommitUncertain);
            }
        }
        directory
            .sync_all()
            .map_err(|_| StorageError::CommitUncertain)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use vault_application::{CoreHost, VaultCodec, VaultDocument, attachments::ExportError};
    use vault_domain::{CoreError, EntrySummary};

    struct Fixture;
    impl VaultCodec for Fixture {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Fixture))
        }
    }
    impl VaultDocument for Fixture {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, Vec::new()))
        }
        fn attachment_bytes(&self, _: &str, _: &str) -> Result<&[u8], CoreError> {
            Ok(b"synthetic attachment")
        }
    }

    #[test]
    fn export_preserves_existing_output_and_cleans_the_staged_file() {
        let root = tempfile::tempdir().unwrap();
        let destination = root.path().join("synthetic.bin");
        let output = WindowsAttachmentFile {
            destination: &destination,
            active: &Mutex::new(true),
        };
        let host = CoreHost::default();
        let token = host.unlock(&Fixture, b"fixture", "fixture-only").unwrap();
        let export = || host.export_attachment(token, "entry", "attachment", 0, &output);
        export().unwrap();
        assert_eq!(
            std::fs::read(&destination).unwrap(),
            b"synthetic attachment"
        );
        std::fs::write(&destination, b"existing").unwrap();
        assert!(matches!(
            export(),
            Err(ExportError::Storage(StorageError::Conflict))
        ));
        assert_eq!(std::fs::read(&destination).unwrap(), b"existing");
        assert_eq!(std::fs::read_dir(root.path()).unwrap().count(), 1);
    }
}
