//! Project one coherent revision even when the caller needs several pages.
use crate::api::{BridgeGroupPage, BridgeGroupSlice, BridgeGroupSliceRequest, BridgeReadError};
use std::collections::HashSet;
use vault_domain::MAX_PAGE_SIZE;

pub(crate) fn read(
    request: BridgeGroupSliceRequest,
    page: impl Fn(u64) -> Result<BridgeGroupPage, BridgeReadError>,
) -> Result<BridgeGroupSlice, BridgeReadError> {
    if request.count == 0
        || (request.previous_revision.is_some() != request.previous_total.is_some())
        || (!request.previous_ids.is_empty() && request.previous_revision.is_none())
    {
        return Err(BridgeReadError::InvalidArgument);
    }

    let prefix =
        u64::try_from(request.previous_ids.len()).map_err(|_| BridgeReadError::ResourceLimit)?;
    let target = prefix
        .checked_add(request.count)
        .ok_or(BridgeReadError::ResourceLimit)?;
    let mut ids: HashSet<_> = request.previous_ids.into_iter().collect();
    if ids.len() as u64 != prefix || request.previous_total.is_some_and(|total| prefix > total) {
        return Err(BridgeReadError::InvalidArgument);
    }
    let first = read_from(
        &page,
        &mut ids,
        request.epoch,
        request.previous_revision,
        request.previous_total,
        target,
        prefix != 0,
    );
    if matches!(first, Err(BridgeReadError::Conflict)) {
        ids.clear();
        return read_from(&page, &mut ids, request.epoch, None, None, target, false);
    }
    first
}

fn read_from(
    page: &impl Fn(u64) -> Result<BridgeGroupPage, BridgeReadError>,
    ids: &mut HashSet<String>,
    epoch: u64,
    mut revision: Option<u64>,
    mut total: Option<u64>,
    target: u64,
    append: bool,
) -> Result<BridgeGroupSlice, BridgeReadError> {
    let mut groups = Vec::new();
    loop {
        let start = ids.len() as u64;
        let next = page(start)?;
        if next.epoch != epoch {
            return Err(BridgeReadError::StaleEpoch);
        }
        if *revision.get_or_insert(next.revision) != next.revision
            || *total.get_or_insert(next.total) != next.total
        {
            return Err(BridgeReadError::Conflict);
        }
        if next.offset != start
            || next.groups.len() > MAX_PAGE_SIZE as usize
            || start > next.total
            || next.groups.len() as u64 > next.total - start
        {
            return Err(BridgeReadError::InvalidDatabase);
        }
        if (next.groups.is_empty() && start < next.total)
            || next
                .groups
                .iter()
                .any(|group| !ids.insert(group.id.clone()))
        {
            return Err(BridgeReadError::Conflict);
        }
        groups.extend(next.groups);
        if ids.len() as u64 >= target.min(next.total) {
            return Ok(BridgeGroupSlice {
                groups,
                revision: next.revision,
                total: next.total,
                append,
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::BridgeGroupSummary;
    use std::cell::RefCell;

    fn page(offset: u64, revision: u64) -> BridgeGroupPage {
        BridgeGroupPage {
            epoch: 1,
            revision,
            offset,
            total: 2,
            groups: vec![BridgeGroupSummary {
                id: format!("synthetic-{offset}"),
                can_receive_entries: None,
                parent: None,
                name: "Synthetic".into(),
                path: "Synthetic".into(),
                tags: vec![],
                depth: 0,
                has_children: false,
                entries: 0,
                recycle_bin: false,
                recycled: false,
                recycle_origin: None,
            }],
        }
    }

    #[test]
    fn revision_change_replaces_the_complete_previous_prefix_once() {
        let offsets = RefCell::new(Vec::new());
        let result = read(
            BridgeGroupSliceRequest {
                epoch: 1,
                count: 1,
                previous_ids: vec!["old".into()],
                previous_revision: Some(1),
                previous_total: Some(2),
            },
            |offset| {
                offsets.borrow_mut().push(offset);
                Ok(page(offset, 2))
            },
        )
        .unwrap();
        assert!(!result.append);
        assert_eq!(result.groups.len(), 2);
        assert_eq!(offsets.into_inner(), [1, 0, 1]);
    }

    #[test]
    fn another_revision_change_during_retry_exposes_no_partial_result() {
        let offsets = RefCell::new(Vec::new());
        let result = read(
            BridgeGroupSliceRequest {
                epoch: 1,
                count: 2,
                previous_ids: vec![],
                previous_revision: None,
                previous_total: None,
            },
            |offset| {
                offsets.borrow_mut().push(offset);
                Ok(page(offset, offset + 1))
            },
        );
        assert!(matches!(result, Err(BridgeReadError::Conflict)));
        assert_eq!(offsets.into_inner(), [0, 1, 0, 1]);
    }
}
