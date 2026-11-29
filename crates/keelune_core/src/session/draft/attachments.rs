//! Bounded, encrypted attachment staging for one draft revision.
use keepass::db::EntryRef;

use super::*;

pub const CHUNK_BYTES: usize = 64 * 1024;
const TOTAL_BYTES: usize = crate::kdbx::MAX_DATABASE_BYTES;
const MAX_ATTACHMENTS: usize = 1024;
const ATTACHMENT_DOMAIN: &str = "Keelune draft attachment chunk v1";
const NONCE_BYTES: usize = 24;
const TAG_BYTES: usize = 16;
const HEADER_BYTES: usize = NONCE_BYTES + TAG_BYTES;

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
pub enum AttachmentState {
    Saved,
    Added,
    Replacement,
}

#[derive(Deserialize, Serialize)]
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
    received: usize,
    chunks: Vec<Box<[u8]>>,
}

impl Blob {
    fn aad(&self, auth: &Authenticated, offset: usize) -> Result<Vec<u8>, Error> {
        serde_json::to_vec(&(
            ATTACHMENT_DOMAIN,
            &auth.identity,
            auth.base,
            self.draft,
            self.id,
            self.size,
            offset,
        ))
        .map_err(|_| Error::ProtectionFailed)
    }

    fn append(
        &mut self,
        auth: &Authenticated,
        offset: usize,
        mut bytes: Zeroizing<Vec<u8>>,
    ) -> Result<(), Error> {
        let expected = (self.size - self.received).min(CHUNK_BYTES);
        if offset != self.received || bytes.len() != expected || expected == 0 {
            return Err(Error::InvalidAttachmentChunk);
        }
        let mut nonce = [0; NONCE_BYTES];
        getrandom::fill(&mut nonce).map_err(|_| Error::ProtectionFailed)?;
        let tag = auth
            .cipher()
            .encrypt_in_place_detached((&nonce).into(), &self.aad(auth, offset)?, &mut bytes)
            .map_err(|_| Error::ProtectionFailed)?;
        let mut chunk = Vec::with_capacity(HEADER_BYTES + expected);
        chunk.extend_from_slice(&nonce);
        chunk.extend_from_slice(&tag);
        chunk.extend_from_slice(&bytes);
        self.chunks.push(chunk.into_boxed_slice());
        self.received += expected;
        Ok(())
    }

    fn open_chunk(&self, auth: &Authenticated, index: usize) -> Result<Zeroizing<Vec<u8>>, Error> {
        let chunk = self.chunks.get(index).ok_or(Error::ProtectionFailed)?;
        let offset = index * CHUNK_BYTES;
        let expected = self.size.saturating_sub(offset).min(CHUNK_BYTES);
        if chunk.len() != HEADER_BYTES + expected || expected == 0 {
            return Err(Error::ProtectionFailed);
        }
        let (header, ciphertext) = chunk.split_at(HEADER_BYTES);
        let (nonce, tag) = header.split_at(NONCE_BYTES);
        let mut bytes = Zeroizing::new(ciphertext.to_vec());
        auth.cipher()
            .decrypt_in_place_detached(
                XNonce::from_slice(nonce),
                &self.aad(auth, offset)?,
                &mut bytes,
                chacha20poly1305::Tag::from_slice(tag),
            )
            .map_err(|_| Error::ProtectionFailed)?;
        Ok(bytes)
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
            blob.draft != view.revision.draft
                || view
                    .form
                    .attachments
                    .iter()
                    .any(|item| item.blob == Some(blob.id))
        });
        if self
            .pending
            .as_ref()
            .is_some_and(|pending| pending.upload.revision != view.revision)
        {
            self.cancel_pending();
        }
    }

    pub(super) fn discard(&mut self, draft: Uuid) {
        self.accepted.retain(|blob| blob.draft != draft);
        if self
            .pending
            .as_ref()
            .is_some_and(|pending| pending.blob.draft == draft)
        {
            self.cancel_pending();
        }
    }

    pub(super) fn cancel_pending(&mut self) {
        self.pending = None;
    }

    pub(super) fn open_chunk(
        &self,
        auth: &Authenticated,
        draft: Uuid,
        id: Uuid,
        index: usize,
    ) -> Result<Zeroizing<Vec<u8>>, Error> {
        self.accepted
            .iter()
            .find(|blob| blob.draft == draft && blob.id == id)
            .ok_or(Error::ProtectionFailed)?
            .open_chunk(auth, index)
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

    pub(super) fn current_record<'a>(
        &'a self,
        unlocked: &'a Unlocked,
        revision: &Revision,
    ) -> Result<(&'a Sealed, &'a Authenticated), Error> {
        let (auth, index) = self.check(unlocked, revision)?;
        let record = &self.sealed[index];
        if record.binding.version != revision.version {
            return Err(Error::StaleRevision);
        }
        Ok((record, auth))
    }

    pub(super) fn begin_attachment(
        &mut self,
        unlocked: &Unlocked,
        revision: &Revision,
        name: Zeroizing<String>,
        size: usize,
        replace: bool,
    ) -> Result<Upload, Error> {
        let (record, auth) = self.current_record(unlocked, revision)?;
        validate_name(&name)?;
        let form = record.open(auth)?.form;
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
            blob: Blob {
                draft: revision.draft,
                id: upload.blob,
                size,
                received: 0,
                chunks: Vec::with_capacity(size.div_ceil(CHUNK_BYTES)),
            },
        });
        Ok(upload)
    }

    fn append_attachment_chunk(
        &mut self,
        unlocked: &Unlocked,
        upload: &Upload,
        offset: usize,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<(), Error> {
        let (auth, _) = self.check(unlocked, &upload.revision)?;
        let pending = self
            .uploads
            .pending
            .as_mut()
            .filter(|item| item.upload == *upload)
            .ok_or(Error::AttachmentExpired)?;
        pending.blob.append(auth, offset, bytes)
    }

    pub(super) fn finish_attachment(
        &mut self,
        unlocked: &Unlocked,
        upload: &Upload,
        operation: u64,
    ) -> Result<View, Error> {
        let metadata = self
            .uploads
            .pending
            .as_ref()
            .filter(|pending| pending.upload == *upload)
            .map(|pending| {
                if pending.blob.received != pending.blob.size {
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
            unlocked,
            &upload.revision,
            operation,
            fingerprint,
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
            state.drafts.begin_attachment(
                authorized(state.unlocked.as_ref(), session)?,
                revision,
                name,
                size,
                replace,
            )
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
            state.drafts.append_attachment_chunk(
                authorized(state.unlocked.as_ref(), session)?,
                upload,
                offset,
                bytes,
            )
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
            state.drafts.finish_attachment(
                authorized(state.unlocked.as_ref(), session)?,
                upload,
                operation,
            )
        })
    }

    pub fn cancel_draft_attachment(&self, session: &str, upload: &Upload) -> Result<(), Error> {
        self.with(|state| {
            let unlocked = authorized(state.unlocked.as_ref(), session)?;
            state.drafts.current_record(unlocked, &upload.revision)?;
            if state
                .drafts
                .uploads
                .pending
                .as_ref()
                .is_none_or(|item| item.upload != *upload)
            {
                return Err(Error::AttachmentExpired);
            }
            state.drafts.uploads.cancel_pending();
            Ok(())
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_chunk_cannot_be_read_at_a_different_offset_or_document() {
        let mut auth = Authenticated {
            identity: FileIdentity {
                scope: "fixture".into(),
                value: "attachment".into(),
            },
            base: [3; 32],
            key: Zeroizing::new([5; 32]),
            key_file: None,
        };
        let mut blob = Blob {
            draft: Uuid::new_v4(),
            id: Uuid::new_v4(),
            size: CHUNK_BYTES * 2,
            received: 0,
            chunks: Vec::new(),
        };
        blob.append(&auth, 0, Zeroizing::new(vec![1; CHUNK_BYTES]))
            .unwrap();
        blob.append(&auth, CHUNK_BYTES, Zeroizing::new(vec![2; CHUNK_BYTES]))
            .unwrap();
        assert!(
            blob.open_chunk(&auth, 0)
                .unwrap()
                .iter()
                .all(|&byte| byte == 1)
        );
        blob.chunks.swap(0, 1);
        assert_eq!(
            blob.open_chunk(&auth, 0).err(),
            Some(Error::ProtectionFailed)
        );
        blob.chunks.swap(0, 1);
        auth.base[0] ^= 1;
        assert_eq!(
            blob.open_chunk(&auth, 0).err(),
            Some(Error::ProtectionFailed)
        );
    }
}
