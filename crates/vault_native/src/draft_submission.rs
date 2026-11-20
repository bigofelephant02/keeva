use crate::api::{
    BridgeDraftFieldCheck as FieldCheck, BridgeDraftWorkspaceSubmission, BridgeEntryFieldInput,
    BridgeEntryWorkspace, BridgeReadError,
};
use vault_application::{SessionToken, entry_draft::DraftFieldComparison};
use zeroize::Zeroizing;

pub(crate) enum Error {
    Read(BridgeReadError),
    Validation(&'static str),
}

impl From<BridgeReadError> for Error {
    fn from(error: BridgeReadError) -> Self {
        Self::Read(error)
    }
}

pub(crate) fn plan(
    host: u64,
    token: SessionToken,
    revision: u64,
    mut draft: Zeroizing<BridgeDraftWorkspaceSubmission>,
) -> Result<Option<Zeroizing<BridgeEntryWorkspace>>, Error> {
    if draft.fields.len() > 256 {
        return Err(Error::Validation("draft_fields_limit"));
    }
    if !crate::attachment_handoff::workspace_attachment_count_allowed(draft.attachment_tokens.len()) {
        return Err(Error::Validation("draft_attachment_limit"));
    }
    let creating = draft.id.is_none();
    let base = if let Some(id) = &draft.id {
        let comparisons: Vec<_> = draft
            .fields
            .iter()
            .filter_map(|field| {
                let original_name = field.original_name.as_deref()?;
                Some(DraftFieldComparison {
                    original_name,
                    proposed: (!field.remove && original_name == field.name)
                        .then_some(field.value.as_str()),
                })
            })
            .collect();
        let owner = crate::hosts().get(host).map_err(BridgeReadError::from)?;
        Some(
            owner
                .entry_draft_base(token, revision, id, &comparisons, draft.group.is_none())
                .map_err(BridgeReadError::from)?,
        )
    } else {
        None
    };
    let mut base_fields = base.as_ref().into_iter().flat_map(|base| &base.fields);
    let mut fields = Zeroizing::new(Vec::<BridgeEntryFieldInput>::new());
    let mut too_long = false;
    let mut title_required = false;
    for field in &mut draft.fields {
        let original = field.original_name.take();
        let stored = if !creating && original.is_some() {
            let original = base_fields
                .next()
                .ok_or(Error::Read(BridgeReadError::Internal))?;
            Some(original)
        } else {
            None
        };
        if stored.is_none() && field.remove {
            continue;
        }
        if !field.remove {
            match crate::interaction_policy::draft_field(
                &field.name,
                u32::try_from(field.value.len()).unwrap_or(u32::MAX),
                field.value.trim().is_empty(),
                stored.is_none(),
            ) {
                FieldCheck::TooLong => too_long = true,
                FieldCheck::TitleRequired => title_required = true,
                FieldCheck::Omit if !creating => continue,
                FieldCheck::Keep | FieldCheck::Omit => (),
            }
        }
        let renamed = !creating && original.as_deref().is_some_and(|name| name != field.name);
        let protection_changed = stored.is_some_and(|stored| field.protected != stored.protected);
        if !renamed
            && !field.remove
            && !protection_changed
            && stored.is_some_and(|stored| stored.value_matches)
        {
            continue;
        }
        if renamed && let Some(name) = original {
            fields.push(BridgeEntryFieldInput {
                name,
                value: String::new(),
                protected: None,
                remove: true,
            });
            if field.remove {
                continue;
            }
        }
        let protected = if field.remove || creating && !field.protected {
            None
        } else if creating || renamed || stored.is_none() || protection_changed {
            Some(field.protected)
        } else {
            None
        };
        fields.push(BridgeEntryFieldInput {
            name: std::mem::take(&mut field.name),
            value: if field.remove {
                String::new()
            } else {
                std::mem::take(&mut field.value)
            },
            protected,
            remove: field.remove,
        });
    }
    let mut group = draft.group.take();
    let mut tags = Some(std::mem::take(&mut draft.tags));
    if let Some(base) = base {
        group = group.or(base.root);
        if group == base.group {
            group = None;
        }
        if tags.as_deref() == Some(base.tags.as_slice()) {
            tags = None;
        }
        if group.is_none()
            && tags.is_none()
            && fields.is_empty()
            && draft.attachment_tokens.is_empty()
            && draft.removed_attachments.is_empty()
        {
            return Ok(None);
        }
    }
    if too_long {
        return Err(Error::Validation("draft_field_too_long"));
    }
    if title_required || creating && !fields.iter().any(|field| field.name == "Title") {
        return Err(Error::Validation("draft_title_required"));
    }
    Ok(Some(Zeroizing::new(BridgeEntryWorkspace {
        id: draft.id.take(),
        group,
        tags,
        fields: std::mem::take(&mut *fields),
        remove_attachments: std::mem::take(&mut draft.removed_attachments),
        attachment_tokens: std::mem::take(&mut draft.attachment_tokens),
    })))
}
