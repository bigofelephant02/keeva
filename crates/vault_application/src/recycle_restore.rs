use crate::{CoreHost, SessionToken};
use vault_domain::{CoreError, RecycleOrigin};

/// Format-specific facts about a group, independent of any restore intent.
pub struct RecycleGroupLocation {
    pub id: String,
    pub path: String,
    pub recycled: bool,
    pub origin: Option<RecycleOrigin>,
}

#[derive(Clone, Copy)]
pub enum RestoreChoice<'a> {
    Unselected,
    Root,
    Group(&'a str),
}

pub enum RestorePlan {
    Original(Option<String>),
    ChooseDestination,
    Explicit { group: String, path: Option<String> },
}

impl CoreHost {
    pub fn validate_recycle_restores(
        &self,
        token: SessionToken,
        expected_revision: Option<u64>,
        targets: &[vault_domain::RecycleRestore<'_>],
    ) -> Result<u64, CoreError> {
        self.query_document(token, |document, revision| {
            if expected_revision.is_some_and(|expected| expected != revision) {
                return Err(CoreError::Conflict);
            }
            for target in targets {
                document.validate_recycle_restore(*target)?;
            }
            Ok(revision)
        })
    }

    pub fn validate_recycle_removals(
        &self,
        token: SessionToken,
        expected_revision: Option<u64>,
        targets: &[vault_domain::RecycleRemoval<'_>],
    ) -> Result<u64, CoreError> {
        self.query_document(token, |document, revision| {
            if expected_revision.is_some_and(|expected| expected != revision) {
                return Err(CoreError::Conflict);
            }
            for target in targets {
                document.validate_recycle_removal(*target)?;
            }
            Ok(revision)
        })
    }

    pub fn clearable_recycle_entry_count(
        &self,
        token: SessionToken,
        expected_revision: u64,
    ) -> Result<u64, CoreError> {
        self.query_document(token, |document, revision| {
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            document.clearable_recycle_entry_count()
        })
    }

    pub fn plan_recycle_restore(
        &self,
        token: SessionToken,
        expected_revision: u64,
        id: &str,
        group: bool,
        choice: RestoreChoice<'_>,
    ) -> Result<RestorePlan, CoreError> {
        let valid_id = |id: &str| !id.is_empty() && id.len() <= 256 && !id.contains('\0');
        if !valid_id(id) || matches!(choice, RestoreChoice::Group(id) if !valid_id(id)) {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |document, revision| {
            if revision != expected_revision {
                return Err(CoreError::Conflict);
            }
            let origin = if group {
                document
                    .recycle_group_location(Some(id))?
                    .and_then(|group| group.origin)
            } else {
                document
                    .entry_location(id)?
                    .and_then(|entry| entry.recycle_origin)
            }
            .ok_or(CoreError::NotFound)?;
            match (origin.available, choice) {
                (true, RestoreChoice::Unselected) => Ok(RestorePlan::Original(origin.path)),
                (false, RestoreChoice::Unselected) => Ok(RestorePlan::ChooseDestination),
                // The original has become available. Do not reinterpret an
                // explicit choice for a different plan.
                (true, _) => Err(CoreError::Conflict),
                (false, choice) => {
                    let destination = match choice {
                        RestoreChoice::Group(id) => Some(id),
                        RestoreChoice::Root => None,
                        RestoreChoice::Unselected => unreachable!(),
                    };
                    let target = document
                        .recycle_group_location(destination)?
                        .filter(|group| !group.recycled)
                        .ok_or(CoreError::NotFound)?;
                    Ok(RestorePlan::Explicit {
                        group: target.id,
                        path: destination.map(|_| target.path),
                    })
                }
            }
        })
    }
}
