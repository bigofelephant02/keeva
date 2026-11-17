//! Revision-bound history/attachment projections; values are explicit single reads.
use crate::api::*;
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
}
pub(crate) const MAX_FIELD_VALUE_BYTES: usize = 8192;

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
    if field.len() > 4096 || field.contains('\0') {
        return Err(BridgeReadError::InvalidArgument);
    }
    let read = Read::new(owner, session, epoch, id, expected)?;
    let mut value = read
        .host
        .field_value(read.token, id, field)
        .map_err(BridgeReadError::from)?;
    // Core's FieldValue Drop also wipes failures inside query_document.
    let mut guarded = zeroize::Zeroizing::new(BridgeEntryFieldValue {
        epoch: value.epoch,
        revision: value.revision,
        value: std::mem::take(&mut value.value),
    });
    if guarded.value.len() > MAX_FIELD_VALUE_BYTES {
        return Err(BridgeReadError::ResourceLimit);
    }
    read.finish(guarded.revision)?;
    Ok(BridgeEntryFieldValue {
        epoch: guarded.epoch,
        revision: guarded.revision,
        value: std::mem::take(&mut guarded.value),
    })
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
        .map_err(BridgeReadError::from)?;
    read.finish(page.revision)?;
    Ok(BridgeHistoryPage {
        epoch: page.epoch,
        revision: page.revision,
        total: page.total,
        offset: page.offset,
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
        .map_err(BridgeReadError::from)?;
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
    if field.len() > 4096 || field.contains('\0') {
        return Err(BridgeReadError::InvalidArgument);
    }
    let read = Read::new(owner, session, epoch, id, expected)?;
    // Domain FieldValue already has Drop, covering Core's own late-query failure.
    let mut value = read
        .host
        .history_field(read.token, id, index, expected, field)
        .map_err(BridgeReadError::from)?;
    let mut guarded = zeroize::Zeroizing::new(BridgeHistoryField {
        epoch: value.epoch,
        revision: value.revision,
        value: std::mem::take(&mut value.value),
    });
    if guarded.value.len() > MAX_FIELD_VALUE_BYTES {
        return Err(BridgeReadError::ResourceLimit);
    }
    read.finish(guarded.revision)?;
    // Plain FRB success payload has no Drop; Dart owns display/copy lifetime.
    Ok(BridgeHistoryField {
        epoch: guarded.epoch,
        revision: guarded.revision,
        value: std::mem::take(&mut guarded.value),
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
        .map_err(BridgeReadError::from)?;
    read.finish(page.revision)?;
    Ok(BridgeAttachmentPage {
        epoch: page.epoch,
        revision: page.revision,
        total: page.total,
        offset: page.offset,
        attachments: page
            .attachments
            .into_iter()
            .map(|a| BridgeAttachmentSummary {
                name: a.name,
                bytes: a.bytes,
            })
            .collect(),
    })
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
        .map_err(BridgeReadError::from)?;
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
