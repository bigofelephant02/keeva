use crate::{CoreHost, SessionToken};
use std::collections::{HashMap, HashSet};
use vault_domain::CoreError;

/// An existing field identity and, for an unchanged name, its proposed value.
pub struct DraftFieldComparison<'a> {
    pub original_name: &'a str,
    pub proposed: Option<&'a str>,
}

pub struct DraftFieldBase {
    pub protected: bool,
    pub value_matches: bool,
}

pub struct EntryDraftBase {
    pub fields: Vec<DraftFieldBase>,
    pub group: Option<String>,
    pub root: Option<String>,
    pub tags: Vec<String>,
    pub field_names: HashSet<String>,
}

impl CoreHost {
    pub fn validate_entry_workspace_target(
        &self,
        token: SessionToken,
        expected_revision: u64,
        id: Option<&str>,
        group: Option<&str>,
        removals: &[&str],
        fields: &[vault_domain::FieldEditTarget<'_>],
    ) -> Result<(), CoreError> {
        self.query_document(token, |document, revision| {
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            document.validate_entry_workspace_target(id, group, removals, fields)
        })
    }

    /// Return only the comparison result at the editor's base revision.
    /// Stored field values stay within the Rust document.
    pub fn entry_draft_base(
        &self,
        token: SessionToken,
        expected_revision: u64,
        id: &str,
        comparisons: &[DraftFieldComparison<'_>],
        needs_root: bool,
    ) -> Result<EntryDraftBase, CoreError> {
        self.query_document(token, |document, revision| {
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            let stored_fields = document.entry_fields(id)?;
            let protected: HashMap<_, _> = stored_fields
                .iter()
                .map(|field| (field.name.as_str(), field.protected))
                .collect();
            let fields = comparisons
                .iter()
                .map(|comparison| {
                    let protected = *protected
                        .get(comparison.original_name)
                        .ok_or(CoreError::Conflict)?;
                    let value_matches = match comparison.proposed {
                        Some(value) => {
                            document.field_matches(id, comparison.original_name, value)?
                        }
                        None => false,
                    };
                    Ok(DraftFieldBase {
                        protected,
                        value_matches,
                    })
                })
                .collect::<Result<_, CoreError>>()?;
            let group = document.entry_location(id)?.map(|location| location.group);
            let root = if needs_root {
                Some(
                    document
                        .recycle_group_location(None)?
                        .ok_or(CoreError::NotFound)?
                        .id,
                )
            } else {
                None
            };
            let mut tags = document.entry_tags(id)?;
            let mut seen = HashSet::new();
            tags.retain(|tag| seen.insert(tag.clone()));
            Ok(EntryDraftBase {
                fields,
                group,
                root,
                tags,
                field_names: stored_fields.into_iter().map(|field| field.name).collect(),
            })
        })
    }
}
