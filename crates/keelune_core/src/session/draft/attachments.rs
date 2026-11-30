//! Bounded attachment staging for one unlocked workspace.
use keepass::db::EntryRef;

use super::*;

pub const CHUNK_BYTES: usize = 64 * 1024;
const TOTAL_BYTES: usize = crate::kdbx::MAX_DATABASE_BYTES;
const MAX_ATTACHMENTS: usize = 1024;

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
pub enum AttachmentState {
    Saved,
    Added,
    Replacement,
}

#[derive(Clone, Deserialize, Eq, PartialEq, Serialize)]
pub struct Attachment {
    pub name: Zeroizing<String>,
    pub size: usize,
    pub state: AttachmentState,
    pub(super) blob: Option<Uuid>,
}

impl Attachment {
    pub(super) fn originals(
        entry: &EntryRef<'_>,
        used: &mut usize,
        limit: usize,
    ) -> Result<Vec<Self>, Error> {
        let mut attachments = Vec::new();
        for (name, binary) in entry.attachments_named() {
            if attachments.len() == MAX_ATTACHMENTS {
                return Err(Error::Limit);
            }
            *used = used
                .checked_add(name.len())
                .filter(|bytes| *bytes <= limit)
                .ok_or(Error::Limit)?;
            attachments.push(Self {
                name: Zeroizing::new(name.to_owned()),
                size: binary.data.get().len(),
                state: AttachmentState::Saved,
                blob: None,
            });
        }
        attachments.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(attachments)
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Upload {
    revision: Revision,
    blob: Uuid,
}

struct Blob {
    draft: Uuid,
    id: Uuid,
    size: usize,
    bytes: Zeroizing<Vec<u8>>,
}

impl Blob {
    fn new(draft: Uuid, id: Uuid, size: usize) -> Result<Self, Error> {
        let mut bytes = Zeroizing::new(Vec::new());
        // Reserve before copying plaintext so appending never reallocates it.
        bytes.try_reserve_exact(size).map_err(|_| Error::Limit)?;
        Ok(Self {
            draft,
            id,
            size,
            bytes,
        })
    }

    fn append(&mut self, offset: usize, bytes: &[u8]) -> Result<(), Error> {
        let expected = (self.size - self.bytes.len()).min(CHUNK_BYTES);
        if offset != self.bytes.len() || bytes.len() != expected || expected == 0 {
            return Err(Error::InvalidAttachmentChunk);
        }
        self.bytes.extend_from_slice(bytes);
        Ok(())
    }

    fn open_chunk(&self, index: usize) -> Result<Zeroizing<Vec<u8>>, Error> {
        let offset = index
            .checked_mul(CHUNK_BYTES)
            .filter(|&offset| offset < self.size)
            .ok_or(Error::ProtectionFailed)?;
        let end = offset + (self.size - offset).min(CHUNK_BYTES);
        let chunk = self.bytes.get(offset..end).ok_or(Error::ProtectionFailed)?;
        Ok(Zeroizing::new(chunk.to_vec()))
    }
}

struct Pending {
    upload: Upload,
    name: Zeroizing<String>,
    replacement: bool,
    blob: Blob,
}

#[derive(Default)]
pub(super) struct Uploads {
    accepted: Vec<Blob>,
    pending: Option<Pending>,
}

impl Uploads {
    pub(super) fn has_pending(&self, draft: Uuid) -> bool {
        self.pending
            .as_ref()
            .is_some_and(|pending| pending.blob.draft == draft)
    }

    pub(super) fn reconcile(&mut self, view: &View) {
        self.accepted.retain(|blob| {
            blob.draft != view.revision.draft || view.retained_attachments.contains(&blob.id)
        });
        if self
            .pending
            .as_ref()
            .is_some_and(|pending| pending.upload.revision != view.revision)
        {
            self.cancel_pending();
        }
    }

    pub(super) fn cancel_pending(&mut self) {
        self.pending = None;
    }

    pub(super) fn open_chunk(
        &self,
        draft: Uuid,
        id: Uuid,
        index: usize,
    ) -> Result<Zeroizing<Vec<u8>>, Error> {
        self.accepted
            .iter()
            .find(|blob| blob.draft == draft && blob.id == id)
            .ok_or(Error::ProtectionFailed)?
            .open_chunk(index)
    }
}

pub(super) fn validate_name(name: &str) -> Result<(), Error> {
    if name.is_empty()
        || name.len() > 255
        || matches!(name, "." | "..")
        || name.contains(['/', '\\'])
        || name.chars().any(char::is_control)
    {
        return Err(Error::InvalidAttachmentName);
    }
    Ok(())
}

impl Store {
    pub(super) fn cancel_attachment_upload(&mut self, upload: &Upload) {
        if self
            .uploads
            .pending
            .as_ref()
            .is_some_and(|pending| pending.upload == *upload)
        {
            self.uploads.cancel_pending();
        }
    }

    pub(super) fn begin_attachment(
        &mut self,
        session: &str,
        auth: &Authenticated,
        revision: &Revision,
        name: Zeroizing<String>,
        size: usize,
        replace: bool,
    ) -> Result<Upload, Error> {
        let form = &self.current_record(session, auth, revision)?.payload.form;
        validate_name(&name)?;
        let exists = form.attachments.iter().any(|item| item.name == name);
        match (exists, replace) {
            (true, false) => return Err(Error::AttachmentReplacementRequired),
            (false, true) => return Err(Error::NoSuchAttachment),
            _ => {}
        }
        if self.uploads.pending.is_some() {
            return Err(Error::AttachmentUploadActive);
        }
        let used: usize = self.uploads.accepted.iter().map(|blob| blob.size).sum();
        if size > TOTAL_BYTES - used || (!exists && form.attachments.len() >= MAX_ATTACHMENTS) {
            return Err(Error::Limit);
        }
        let upload = Upload {
            revision: revision.clone(),
            blob: Uuid::new_v4(),
        };
        self.uploads.pending = Some(Pending {
            upload: upload.clone(),
            name,
            replacement: exists,
            blob: Blob::new(revision.draft, upload.blob, size)?,
        });
        Ok(upload)
    }

    pub(super) fn append_attachment_chunk(
        &mut self,
        session: &str,
        auth: &Authenticated,
        upload: &Upload,
        offset: usize,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<(), Error> {
        self.check(session, auth, &upload.revision)?;
        let pending = self
            .uploads
            .pending
            .as_mut()
            .filter(|item| item.upload == *upload)
            .ok_or(Error::AttachmentExpired)?;
        pending.blob.append(offset, &bytes)
    }

    pub(super) fn finish_attachment(
        &mut self,
        session: &str,
        auth: &Authenticated,
        upload: &Upload,
        operation: u64,
    ) -> Result<View, Error> {
        let metadata = self
            .uploads
            .pending
            .as_ref()
            .filter(|pending| pending.upload == *upload)
            .map(|pending| {
                if pending.blob.bytes.len() != pending.blob.size {
                    return Err(Error::InvalidAttachmentChunk);
                }
                Ok(Attachment {
                    name: pending.name.clone(),
                    size: pending.blob.size,
                    state: if pending.replacement {
                        AttachmentState::Replacement
                    } else {
                        AttachmentState::Added
                    },
                    blob: Some(upload.blob),
                })
            })
            .transpose()?;
        if metadata.is_some() {
            self.uploads
                .accepted
                .try_reserve(1)
                .map_err(|_| Error::Limit)?;
        }
        let fingerprint = digest(&("attachment", upload.blob))?;
        let view = self.accept(
            session,
            auth,
            &upload.revision,
            operation,
            fingerprint,
            Transition::Edit(None),
            |payload, _| {
                let attachment = metadata.ok_or(Error::AttachmentExpired)?;
                let attachments = &mut payload.form.attachments;
                if let Some(old) = attachments
                    .iter_mut()
                    .find(|old| old.name == attachment.name)
                {
                    *old = attachment;
                } else {
                    attachments.push(attachment);
                }
                Ok(())
            },
        )?;
        if self
            .uploads
            .pending
            .as_ref()
            .is_some_and(|pending| pending.upload == *upload)
        {
            let pending = self
                .uploads
                .pending
                .take()
                .ok_or(Error::AttachmentExpired)?;
            self.uploads.accepted.push(pending.blob);
        }
        self.uploads.reconcile(&view);
        Ok(view)
    }
}

impl Core {
    pub fn begin_draft_attachment(
        &self,
        session: &str,
        revision: &Revision,
        name: Zeroizing<String>,
        size: usize,
        replace: bool,
    ) -> Result<Upload, Error> {
        self.with(|state| {
            state.ensure_draft_idle(session)?;
            let unlocked = authorized_mut(state.unlocked.as_mut(), session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            unlocked
                .drafts
                .begin_attachment(session, auth, revision, name, size, replace)
        })
    }

    pub fn append_draft_attachment_chunk(
        &self,
        session: &str,
        upload: &Upload,
        offset: usize,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<(), Error> {
        self.with(|state| {
            let unlocked = authorized_mut(state.unlocked.as_mut(), session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            unlocked
                .drafts
                .append_attachment_chunk(session, auth, upload, offset, bytes)
        })
    }

    pub fn finish_draft_attachment(
        &self,
        session: &str,
        upload: &Upload,
        operation: u64,
    ) -> Result<View, Error> {
        self.with(|state| {
            state.ensure_draft_idle(session)?;
            let unlocked = authorized_mut(state.unlocked.as_mut(), session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            unlocked
                .drafts
                .finish_attachment(session, auth, upload, operation)
        })
    }

    pub fn cancel_draft_attachment(&self, session: &str, upload: &Upload) -> Result<(), Error> {
        self.with(|state| {
            let unlocked = authorized_mut(state.unlocked.as_mut(), session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            let drafts = &mut unlocked.drafts;
            drafts.current_record(session, auth, &upload.revision)?;
            if drafts
                .uploads
                .pending
                .as_ref()
                .is_none_or(|item| item.upload != *upload)
            {
                return Err(Error::AttachmentExpired);
            }
            drafts.cancel_attachment_upload(upload);
            Ok(())
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn attachment_chunks_preserve_bytes_and_enforce_order_and_bounds() {
        let draft = Uuid::new_v4();
        let id = Uuid::new_v4();
        let mut blob = Blob::new(draft, id, CHUNK_BYTES + 3).unwrap();
        let first = Zeroizing::new(vec![1; CHUNK_BYTES]);
        let last = Zeroizing::new([2, 3, 4]);
        assert_eq!(
            blob.append(CHUNK_BYTES, &last[..]),
            Err(Error::InvalidAttachmentChunk)
        );
        assert_eq!(
            blob.append(0, &last[..]),
            Err(Error::InvalidAttachmentChunk)
        );
        blob.append(0, &first).unwrap();
        assert_eq!(blob.open_chunk(1).err(), Some(Error::ProtectionFailed));
        blob.append(CHUNK_BYTES, &last[..]).unwrap();
        assert_eq!(
            blob.append(CHUNK_BYTES + 3, &[]),
            Err(Error::InvalidAttachmentChunk)
        );
        let uploads = Uploads {
            accepted: vec![blob],
            pending: None,
        };
        assert!(uploads.open_chunk(draft, id, 0).unwrap()[..] == first[..]);
        assert!(uploads.open_chunk(draft, id, 1).unwrap()[..] == last[..]);
        for (draft, id, index) in [
            (Uuid::nil(), id, 0),
            (draft, id, 2),
            (draft, id, usize::MAX),
        ] {
            assert_eq!(
                uploads.open_chunk(draft, id, index).err(),
                Some(Error::ProtectionFailed)
            );
        }
    }
}
