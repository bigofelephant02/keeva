//! Revision-bound history/attachment projections; values are explicit single reads.
use crate::api::*;
use std::future::Future;
use std::sync::Arc;
use vault_application::{CoreHost, SessionToken};
#[cfg(test)]
thread_local! {static AFTER_QUERY:std::cell::RefCell<Option<Box<dyn FnOnce()>>>=const{std::cell::RefCell::new(None)};}
struct Read {
    host: Arc<CoreHost>,
    owner: u64,
    token: SessionToken,
    expected: u64,
}
impl Read {
    fn new(
        owner: u64,
        session: u64,
        epoch: u64,
        id: &str,
        expected: u64,
    ) -> Result<Self, BridgeReadError> {
        if id.is_empty() || id.len() > 256 || id.contains('\0') {
            return Err(BridgeReadError::InvalidArgument);
        }
        let host = crate::hosts().get(owner).map_err(BridgeReadError::from)?;
        let token = SessionToken {
            handle: session,
            epoch,
        };
        if host
            .session_revision(token)
            .map_err(BridgeReadError::from)?
            != expected
        {
            return Err(BridgeReadError::Conflict);
        }
        Ok(Self {
            host,
            owner,
            token,
            expected,
        })
    }
    fn finish(&self, revision: u64) -> Result<(), BridgeReadError> {
        #[cfg(test)]
        if let Some(inject) = AFTER_QUERY.with(|hook| hook.borrow_mut().take()) {
            inject();
        }
        let current = crate::hosts()
            .get(self.owner)
            .map_err(BridgeReadError::from)?;
        if !Arc::ptr_eq(&current, &self.host) {
            return Err(BridgeReadError::InvalidHandle);
        }
        if revision != self.expected
            || self
                .host
                .session_revision(self.token)
                .map_err(BridgeReadError::from)?
                != self.expected
        {
            return Err(BridgeReadError::Conflict);
        }
        Ok(())
    }

    fn recheck_error(&self, error: vault_domain::CoreError) -> BridgeReadError {
        self.finish(self.expected)
            .err()
            .unwrap_or_else(|| error.into())
    }

    fn field(
        &self,
        id: &str,
        name: &str,
        history_index: Option<u64>,
    ) -> Result<vault_domain::FieldValue, BridgeReadError> {
        if name.len() > 4096 || name.contains('\0') {
            return Err(BridgeReadError::InvalidArgument);
        }
        let value = match history_index {
            Some(index) => self
                .host
                .history_field(self.token, id, index, self.expected, name),
            None => self.host.field_value(self.token, id, name),
        }
        .map_err(|error| self.recheck_error(error))?;
        if value.epoch != self.token.epoch {
            return Err(BridgeReadError::StaleEpoch);
        }
        self.finish(value.revision)?;
        if value.value.len() > MAX_FIELD_VALUE_BYTES {
            return Err(BridgeReadError::ResourceLimit);
        }
        Ok(value)
    }
}
pub(crate) use vault_domain::MAX_INTERACTIVE_FIELD_BYTES as MAX_FIELD_VALUE_BYTES;

fn fields(input: Vec<vault_domain::EntryField>) -> Vec<BridgeEntryField> {
    input
        .into_iter()
        .map(|f| BridgeEntryField {
            name: f.name,
            protected: f.protected,
            empty: f.empty,
        })
        .collect()
}
pub(crate) fn entry_field(
    owner: u64,
    session: u64,
    epoch: u64,
    id: &str,
    field: &str,
    expected: u64,
) -> Result<BridgeEntryFieldValue, BridgeReadError> {
    let read = Read::new(owner, session, epoch, id, expected)?;
    let mut value = read.field(id, field, None)?;
    Ok(BridgeEntryFieldValue {
        epoch: value.epoch,
        revision: value.revision,
        value: std::mem::take(&mut value.value),
    })
}

pub(crate) async fn copy_field<C, CF, O, OF>(
    session: BridgeEditingSessionIdentity,
    id: &str,
    name: &str,
    history_index: Option<u64>,
    expected: u64,
    is_current: C,
    copy: O,
) -> Result<BridgeClipboardCopyOutcome, BridgeReadError>
where
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    O: FnOnce(String) -> OF,
    OF: Future<Output = bool>,
{
    if !is_current().await {
        return Ok(BridgeClipboardCopyOutcome::Revoked);
    }
    let read = Read::new(session.host, session.session, session.epoch, id, expected)?;
    let mut value = read.field(id, name, history_index)?;
    crate::clipboard_policy::handoff(
        zeroize::Zeroizing::new(std::mem::take(&mut value.value)),
        is_current,
        || read.finish(value.revision),
        copy,
    )
    .await
}
pub(crate) fn history_page(
    owner: u64,
    session: u64,
    epoch: u64,
    id: &str,
    expected: u64,
    offset: u64,
    limit: u32,
) -> Result<BridgeHistoryPage, BridgeReadError> {
    let read = Read::new(owner, session, epoch, id, expected)?;
    let page = read
        .host
        .history_page(read.token, id, offset, limit)
        .map_err(|error| read.recheck_error(error))?;
    read.finish(page.revision)?;
    let (previous_offset, next_offset) =
        crate::api::adjacent_page_offsets(page.offset, page.total, limit);
    Ok(BridgeHistoryPage {
        epoch: page.epoch,
        revision: page.revision,
        total: page.total,
        offset: page.offset,
        previous_offset,
        next_offset,
        history: page
            .history
            .into_iter()
            .map(|h| BridgeHistorySummary {
                index: h.index,
                modified: h.modified,
                fields: h.fields,
                attachments: h.attachments,
            })
            .collect(),
    })
}
pub(crate) fn history_detail(
    owner: u64,
    session: u64,
    epoch: u64,
    id: &str,
    index: u64,
    expected: u64,
) -> Result<BridgeHistoryDetail, BridgeReadError> {
    let read = Read::new(owner, session, epoch, id, expected)?;
    let detail = read
        .host
        .history_detail(read.token, id, index, expected)
        .map_err(|error| read.recheck_error(error))?;
    read.finish(detail.revision)?;
    Ok(BridgeHistoryDetail {
        epoch: detail.epoch,
        revision: detail.revision,
        index: detail.index,
        fields: fields(detail.fields),
    })
}
pub(crate) fn history_field(
    owner: u64,
    session: u64,
    epoch: u64,
    id: &str,
    index: u64,
    expected: u64,
    field: &str,
) -> Result<BridgeHistoryField, BridgeReadError> {
    let read = Read::new(owner, session, epoch, id, expected)?;
    let mut value = read.field(id, field, Some(index))?;
    Ok(BridgeHistoryField {
        epoch: value.epoch,
        revision: value.revision,
        value: std::mem::take(&mut value.value),
    })
}
pub(crate) fn entry_draft(
    owner: u64,
    session: u64,
    epoch: u64,
    id: &str,
    expected: u64,
) -> Result<BridgeEntryDraft, BridgeReadError> {
    let read = Read::new(owner, session, epoch, id, expected)?;
    let (fields, page) = read
        .host
        .entry_draft(read.token, id, expected)
        .map_err(|error| read.recheck_error(error))?;
    read.finish(page.revision)?;
    Ok(BridgeEntryDraft {
        fields: fields
            .into_iter()
            .map(|mut field| BridgeEntryDraftField {
                name: field.name,
                protected: field.protected,
                value: std::mem::take(&mut *field.value),
            })
            .collect(),
        attachments: attachment_page(page, vault_domain::MAX_PAGE_SIZE),
    })
}

pub(crate) fn attachments(
    owner: u64,
    session: u64,
    epoch: u64,
    id: &str,
    expected: u64,
    offset: u64,
    limit: u32,
) -> Result<BridgeAttachmentPage, BridgeReadError> {
    let read = Read::new(owner, session, epoch, id, expected)?;
    let page = read
        .host
        .attachments(read.token, id, offset, limit)
        .map_err(|error| read.recheck_error(error))?;
    read.finish(page.revision)?;
    Ok(attachment_page(page, limit))
}

fn attachment_page(page: vault_domain::AttachmentPage, limit: u32) -> BridgeAttachmentPage {
    let (previous_offset, next_offset) =
        crate::api::adjacent_page_offsets(page.offset, page.total, limit);
    BridgeAttachmentPage {
        epoch: page.epoch,
        revision: page.revision,
        total: page.total,
        offset: page.offset,
        previous_offset,
        next_offset,
        attachments: page
            .attachments
            .into_iter()
            .map(|a| BridgeAttachmentSummary {
                name: a.name,
                bytes: a.bytes,
            })
            .collect(),
    }
}
pub(crate) fn attachment_text_preview(
    owner: u64,
    session: u64,
    epoch: u64,
    id: &str,
    expected: u64,
    name: &str,
) -> Result<BridgeAttachmentTextPreview, BridgeReadError> {
    let read = Read::new(owner, session, epoch, id, expected)?;
    let mut preview = read
        .host
        .preview_attachment_text(read.token, id, name, expected)
        .map_err(|error| read.recheck_error(error))?;
    read.finish(preview.revision)?;
    Ok(BridgeAttachmentTextPreview {
        epoch: preview.epoch,
        revision: preview.revision,
        text: std::mem::take(&mut *preview.text),
    })
}
#[cfg(test)]
#[path = "typed_history_reads_tests.rs"]
mod tests;
