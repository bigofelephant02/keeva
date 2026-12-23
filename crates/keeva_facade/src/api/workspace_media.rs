//! Session- and source-bound projections for history and attachment reading.
use super::session::{OpenErrorView, core};
use super::ui::{CommandResultView, dispatch_reply};
use super::vault::EntryDetailView;
use super::workspace::RevealedFieldView;
use keeva_core::workspace_media::{AttachmentPreview, AttachmentView, HistoryVersion};

pub struct WorkspaceHistoryVersionView {
    pub id: String,
    pub modified_at: Option<i64>,
    pub attachment_count: u64,
}

impl From<HistoryVersion> for WorkspaceHistoryVersionView {
    fn from(version: HistoryVersion) -> Self {
        Self {
            id: version.id,
            modified_at: version.modified_at,
            attachment_count: version.attachment_count,
        }
    }
}

pub struct WorkspaceAttachmentView {
    pub id: String,
    pub name: String,
    pub size: u64,
    pub previewable: bool,
    pub slow_save_warning: bool,
}

impl From<AttachmentView> for WorkspaceAttachmentView {
    fn from(attachment: AttachmentView) -> Self {
        Self {
            id: attachment.id,
            name: attachment.name,
            size: attachment.size,
            previewable: attachment.previewable,
            slow_save_warning: attachment.slow_save_warning,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_history(
    session: String,
    entry_id: String,
) -> Result<Vec<WorkspaceHistoryVersionView>, OpenErrorView> {
    Ok(core()
        .workspace_history(&session, &entry_id)?
        .into_iter()
        .map(Into::into)
        .collect())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_history_entry(
    session: String,
    entry_id: String,
    version_id: String,
) -> Result<EntryDetailView, OpenErrorView> {
    Ok(core()
        .workspace_history_entry(&session, &entry_id, &version_id)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_history_reveal(
    session: String,
    entry_id: String,
    version_id: String,
    key: String,
) -> Result<RevealedFieldView, OpenErrorView> {
    let (value, deadline_ms) =
        core().workspace_history_reveal_now(&session, &entry_id, &version_id, &key)?;
    Ok(RevealedFieldView {
        value: value.as_str().to_owned(),
        deadline_ms,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_history_copy(
    session: String,
    entry_id: String,
    version_id: String,
    key: String,
) -> Result<CommandResultView, OpenErrorView> {
    Ok(dispatch_reply(core().workspace_history_copy(
        &session,
        &entry_id,
        &version_id,
        &key,
    )?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_attachments(
    session: String,
    entry_id: String,
    version_id: Option<String>,
) -> Result<Vec<WorkspaceAttachmentView>, OpenErrorView> {
    Ok(core()
        .workspace_attachments(&session, &entry_id, version_id.as_deref())?
        .into_iter()
        .map(Into::into)
        .collect())
}

pub enum WorkspaceAttachmentPreviewView {
    Text { content: String },
    Image { bytes: Vec<u8> },
}

impl From<AttachmentPreview> for WorkspaceAttachmentPreviewView {
    fn from(preview: AttachmentPreview) -> Self {
        match preview {
            AttachmentPreview::Text(mut value) => Self::Text {
                content: std::mem::take(&mut *value),
            },
            AttachmentPreview::Image(mut value) => Self::Image {
                bytes: std::mem::take(&mut *value),
            },
        }
    }
}

pub fn workspace_attachment_preview(
    session: String,
    entry_id: String,
    attachment_id: String,
) -> Result<Option<WorkspaceAttachmentPreviewView>, OpenErrorView> {
    Ok(core()
        .workspace_attachment_preview(&session, &entry_id, &attachment_id)?
        .map(Into::into))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_export_attachment(
    session: String,
    entry_id: String,
    version_id: Option<String>,
    attachment_id: String,
) -> Result<CommandResultView, OpenErrorView> {
    Ok(dispatch_reply(core().workspace_export_attachment(
        &session,
        &entry_id,
        version_id.as_deref(),
        &attachment_id,
    )?))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn workspace_attachment_view_preserves_slow_save_warning() {
        let under = WorkspaceAttachmentView::from(AttachmentView {
            id: "a1".into(),
            name: "small.bin".into(),
            size: 10 * 1024 * 1024 - 1,
            previewable: false,
            slow_save_warning: false,
        });
        assert!(!under.slow_save_warning);
        let at_limit = WorkspaceAttachmentView::from(AttachmentView {
            id: "a2".into(),
            name: "large.bin".into(),
            size: 10 * 1024 * 1024,
            previewable: false,
            slow_save_warning: true,
        });
        assert!(at_limit.slow_save_warning);
    }
}
