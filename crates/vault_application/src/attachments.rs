//! Explicit attachment disclosure to an authorized output adapter. No OS types.
use super::*;
use storage::StorageError;

pub struct DraftReadField {
    pub name: String,
    pub protected: bool,
    pub value: zeroize::Zeroizing<String>,
}

pub trait AttachmentExport: Send + Sync {
    /// Stage bytes without holding Core state; publish only through the gate.
    fn write(
        &self,
        bytes: &[u8],
        publication: &AttachmentPublication<'_>,
    ) -> Result<(), StorageError>;
}
#[derive(Debug)]
pub enum ExportError {
    Core(CoreError),
    Storage(StorageError),
}
impl From<CoreError> for ExportError {
    fn from(e: CoreError) -> Self {
        Self::Core(e)
    }
}
pub struct AttachmentPublication<'a> {
    host: &'a CoreHost,
    token: SessionToken,
    document: &'a SharedDocument,
    revision: u64,
}
impl AttachmentPublication<'_> {
    /// Synchronous sealed namespace syscall only; no IO/hash/sync or reentry.
    /// Lock order: Core state, then platform publication lock.
    pub fn publish<T>(&self, operation: impl FnOnce() -> T) -> Result<T, CoreError> {
        let state = self.host.state()?;
        CoreHost::check_document(&state, self.token, self.document)?;
        if state
            .sessions
            .get(&self.token.handle)
            .ok_or(CoreError::InvalidHandle)?
            .revision
            != self.revision
        {
            return Err(CoreError::Conflict);
        }
        let value = operation();
        drop(state);
        Ok(value)
    }
    pub fn check(&self) -> Result<(), CoreError> {
        self.publish(|| ())
    }
}
/// A bounded explicit disclosure. No Debug implementation may expose contents.
pub struct AttachmentTextPreview {
    pub epoch: u64,
    pub revision: u64,
    pub text: zeroize::Zeroizing<String>,
}

/// Presentation budget only; storage and export retain their existing limits.
pub const MAX_ATTACHMENT_TEXT_PREVIEW_BYTES: usize = 256 * 1024;

pub fn can_preview_text(name: &str, size: u64) -> bool {
    size <= MAX_ATTACHMENT_TEXT_PREVIEW_BYTES as u64 && is_text_name(name)
}

fn is_text_name(name: &str) -> bool {
    let extension = name.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    matches!(
        extension.as_str(),
        "txt" | "md" | "csv" | "json" | "xml" | "yaml" | "yml" | "ini" | "conf" | "log"
    )
}

fn check_export_identity(id: &str, name: &str) -> Result<(), CoreError> {
    if id.len() > 256 || name.len() > 4096 {
        return Err(CoreError::InvalidArgument);
    }
    Ok(())
}

fn check_attachment_page(
    total: u64,
    offset: u64,
    limit: u32,
    attachments: &[vault_domain::AttachmentSummary],
) -> Result<(), CoreError> {
    let expected = total.saturating_sub(offset).min(u64::from(limit));
    if attachments.len() as u64 != expected {
        return Err(CoreError::Conflict);
    }
    let mut names = std::collections::HashSet::with_capacity(attachments.len());
    for attachment in attachments {
        if attachment.name.len() > 4096 {
            return Err(CoreError::ResourceLimit);
        }
        if !names.insert(attachment.name.as_str()) {
            return Err(CoreError::Conflict);
        }
    }
    Ok(())
}

impl CoreHost {
    pub fn attachments(
        &self,
        token: SessionToken,
        id: &str,
        offset: u64,
        limit: u32,
    ) -> Result<vault_domain::AttachmentPage, CoreError> {
        if id.len() > 256 || limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            let (total, attachments) = model.attachments(id, offset, limit)?;
            check_attachment_page(total, offset, limit, &attachments)?;
            Ok(vault_domain::AttachmentPage {
                epoch: token.epoch,
                revision,
                total,
                offset,
                attachments,
            })
        })
    }

    /// Read the editable values and first attachment page at one revision.
    pub fn entry_draft(
        &self,
        token: SessionToken,
        id: &str,
        expected_revision: u64,
    ) -> Result<(Vec<DraftReadField>, vault_domain::AttachmentPage), CoreError> {
        if id.is_empty() || id.len() > 256 || id.contains('\0') {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            let mut fields = Vec::new();
            for field in model.entry_fields(id)? {
                if field.name.len() > 4096 || field.name.contains('\0') {
                    return Err(CoreError::InvalidArgument);
                }
                let value = zeroize::Zeroizing::new(model.field_value(id, &field.name)?);
                if value.len() > vault_domain::MAX_INTERACTIVE_FIELD_BYTES {
                    return Err(CoreError::ResourceLimit);
                }
                fields.push(DraftReadField {
                    name: field.name,
                    protected: field.protected,
                    value,
                });
            }
            let (total, attachments) = model.attachments(id, 0, MAX_PAGE_SIZE)?;
            check_attachment_page(total, 0, MAX_PAGE_SIZE, &attachments)?;
            Ok((fields, vault_domain::AttachmentPage {
                epoch: token.epoch,
                revision,
                total,
                offset: 0,
                attachments,
            }))
        })
    }
    pub fn preview_attachment_text(
        &self,
        token: SessionToken,
        id: &str,
        name: &str,
        expected_revision: u64,
    ) -> Result<AttachmentTextPreview, CoreError> {
        if id.is_empty()
            || id.len() > 256
            || name.is_empty()
            || name.len() > 4096
            || id.contains('\0')
            || name.contains('\0')
        {
            return Err(CoreError::InvalidArgument);
        }
        if !is_text_name(name) {
            return Err(CoreError::UnsupportedFormat);
        }
        self.query_document(token, |model, revision| {
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            let bytes = model.attachment_bytes(id, name)?;
            if bytes.len() > MAX_ATTACHMENT_TEXT_PREVIEW_BYTES {
                return Err(CoreError::ResourceLimit);
            }
            let text = std::str::from_utf8(bytes).map_err(|_| CoreError::UnsupportedFormat)?;
            if text.contains('\0') {
                return Err(CoreError::UnsupportedFormat);
            }
            Ok(AttachmentTextPreview {
                epoch: token.epoch,
                revision,
                text: zeroize::Zeroizing::new(text.to_owned()),
            })
        })
    }

    /// Check the source without disclosing contents or borrowing an output scope.
    pub fn check_attachment_export(
        &self,
        token: SessionToken,
        id: &str,
        name: &str,
        expected_revision: u64,
    ) -> Result<(), CoreError> {
        check_export_identity(id, name)?;
        self.query_document(token, |model, revision| {
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            model.attachment_bytes(id, name).map(|_| ())
        })
    }

    pub fn export_attachment(
        &self,
        token: SessionToken,
        id: &str,
        name: &str,
        revision: u64,
        destination: &dyn AttachmentExport,
    ) -> Result<(), ExportError> {
        check_export_identity(id, name)?;
        let document = self.document(token)?;
        let model = document.lock().map_err(|_| CoreError::Internal)?;
        let publication = AttachmentPublication {
            host: self,
            token,
            document: &document,
            revision,
        };
        publication.check()?;
        let bytes = model.attachment_bytes(id, name)?;
        match destination.write(bytes, &publication) {
            // After a possible publication, revocation cannot prove that no
            // output was created. Keep uncertainty instead of inviting a retry.
            Ok(()) => publication
                .check()
                .map_err(|_| ExportError::Storage(StorageError::CommitUncertain)),
            Err(error @ StorageError::CommitUncertain) => Err(ExportError::Storage(error)),
            Err(error) => {
                publication.check()?;
                Err(ExportError::Storage(error))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{
        atomic::{AtomicBool, Ordering},
        mpsc,
    };
    struct Document;
    impl VaultDocument for Document {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn attachment_bytes(&self, _: &str, _: &str) -> Result<&[u8], CoreError> {
            Ok(&[7, 0, 9])
        }
        fn attachments(
            &self,
            id: &str,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<vault_domain::AttachmentSummary>), CoreError> {
            let names = match id {
                "short" => vec!["first".to_owned()],
                "duplicate" => vec!["first".to_owned(), "first".to_owned()],
                "oversized" => vec!["a".repeat(4097), "second".to_owned()],
                _ => return Err(CoreError::NotFound),
            };
            Ok((
                2,
                names
                    .into_iter()
                    .map(|name| vault_domain::AttachmentSummary { name, bytes: 0 })
                    .collect(),
            ))
        }
    }
    struct Codec;
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document))
        }
    }
    #[test]
    fn malformed_attachment_pages_are_rejected_by_the_shared_reader() {
        let host = CoreHost::default();
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        for (entry, error) in [
            ("short", CoreError::Conflict),
            ("duplicate", CoreError::Conflict),
            ("oversized", CoreError::ResourceLimit),
        ] {
            assert_eq!(host.attachments(token, entry, 0, 2).err(), Some(error));
        }
    }
    struct Paused {
        entered: mpsc::Sender<()>,
        proceed: Mutex<mpsc::Receiver<()>>,
        published: AtomicBool,
    }
    impl AttachmentExport for Paused {
        fn write(
            &self,
            bytes: &[u8],
            publication: &AttachmentPublication<'_>,
        ) -> Result<(), StorageError> {
            assert_eq!(bytes, &[7, 0, 9]);
            self.entered.send(()).unwrap();
            self.proceed
                .lock()
                .unwrap()
                .recv_timeout(std::time::Duration::from_secs(3))
                .unwrap();
            publication
                .publish(|| self.published.store(true, Ordering::SeqCst))
                .map_err(|_| StorageError::Unavailable)
        }
    }
    #[test]
    fn lock_does_not_wait_for_export_io_and_revokes_late_namespace_publication() {
        let host = Arc::new(CoreHost::default());
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        let (entered, receiving) = mpsc::channel();
        let (resume, proceed) = mpsc::channel();
        let sink = Arc::new(Paused {
            entered,
            proceed: Mutex::new(proceed),
            published: AtomicBool::new(false),
        });
        let (worker_host, worker_sink) = (host.clone(), sink.clone());
        let worker = std::thread::spawn(move || {
            worker_host.export_attachment(token, "synthetic", "synthetic", 0, worker_sink.as_ref())
        });
        receiving
            .recv_timeout(std::time::Duration::from_secs(2))
            .unwrap();
        let started = std::time::Instant::now();
        host.lock(token.handle).unwrap();
        assert!(started.elapsed() < std::time::Duration::from_secs(1));
        resume.send(()).unwrap();
        assert!(matches!(
            worker.join().unwrap(),
            Err(ExportError::Core(CoreError::StaleEpoch))
        ));
        assert!(!sink.published.load(Ordering::SeqCst));
    }

    struct LockAfterPublish<'a> {
        host: &'a CoreHost,
        token: SessionToken,
        outcome: Result<(), StorageError>,
    }
    impl AttachmentExport for LockAfterPublish<'_> {
        fn write(
            &self,
            _: &[u8],
            publication: &AttachmentPublication<'_>,
        ) -> Result<(), StorageError> {
            publication.publish(|| ()).unwrap();
            self.host.lock(self.token.handle).unwrap();
            self.outcome
        }
    }

    #[test]
    fn lock_after_possible_publication_preserves_export_uncertainty() {
        for outcome in [Ok(()), Err(StorageError::CommitUncertain)] {
            let host = CoreHost::default();
            let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
            let output = LockAfterPublish {
                host: &host,
                token,
                outcome,
            };
            assert!(matches!(
                host.export_attachment(token, "synthetic", "synthetic", 0, &output),
                Err(ExportError::Storage(StorageError::CommitUncertain))
            ));
        }
    }

    struct Never;
    impl AttachmentExport for Never {
        fn write(&self, _: &[u8], _: &AttachmentPublication<'_>) -> Result<(), StorageError> {
            panic!("stale export reached output adapter")
        }
    }
    #[test]
    fn stale_revision_and_closed_session_are_rejected_before_export_adapter() {
        let host = CoreHost::default();
        let token = host.unlock(&Codec, b"synthetic", "synthetic").unwrap();
        assert!(matches!(
            host.export_attachment(token, "synthetic", "synthetic", 1, &Never),
            Err(ExportError::Core(CoreError::Conflict))
        ));
        host.close(token.handle).unwrap();
        assert!(matches!(
            host.export_attachment(token, "synthetic", "synthetic", 0, &Never),
            Err(ExportError::Core(_))
        ));
    }
}
