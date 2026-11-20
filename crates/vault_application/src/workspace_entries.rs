use pinyin::ToPinyin;
use std::collections::HashSet;
use vault_domain::{CoreError, EntryPage, EntrySummary, MAX_PAGE_SIZE};

use crate::{CoreHost, SessionToken};

const MAX_RESULTS: u32 = 50_000;

fn complete_candidates(
    (total, entries): (u64, Vec<EntrySummary>),
) -> Result<Vec<EntrySummary>, CoreError> {
    if total > u64::from(MAX_RESULTS) {
        return Err(CoreError::ResourceLimit);
    }
    if entries.len() as u64 != total {
        return Err(CoreError::Conflict);
    }
    let mut ids = HashSet::with_capacity(entries.len());
    if entries
        .iter()
        .any(|entry| entry.id.is_empty() || !ids.insert(entry.id.as_str()))
    {
        return Err(CoreError::Conflict);
    }
    Ok(entries)
}

#[derive(Clone, Copy)]
pub enum EntryOrder {
    Title,
    Created,
    Modified,
}

pub struct WorkspaceEntryQuery<'a> {
    pub search: &'a str,
    pub group: Option<&'a str>,
    pub tag: Option<&'a str>,
    pub favorites: Option<&'a [String]>,
    pub order: EntryOrder,
    pub descending: bool,
}

pub fn title_group(key: &str) -> char {
    key.chars()
        .next()
        .filter(char::is_ascii_uppercase)
        .unwrap_or('#')
}

pub fn title_key(title: Option<&str>) -> String {
    let mut key = String::new();
    for character in title.unwrap_or_default().trim().chars() {
        if let Some(pinyin) = character.to_pinyin() {
            key.push_str(&pinyin.plain().to_ascii_uppercase());
        } else {
            key.extend(character.to_uppercase());
        }
    }
    key
}

impl CoreHost {
    pub fn workspace_entries(
        &self,
        token: SessionToken,
        offset: u64,
        query: WorkspaceEntryQuery<'_>,
    ) -> Result<EntryPage, CoreError> {
        if query.search.len() > 4096
            || query
                .group
                .is_some_and(|group| group.is_empty() || group.len() > 256)
            || query
                .tag
                .is_some_and(|tag| tag.is_empty() || tag.len() > 128)
            || query.favorites.is_some_and(|ids| {
                ids.len() > MAX_RESULTS as usize
                    || ids.iter().any(|id| id.is_empty() || id.len() > 256)
            })
        {
            return Err(CoreError::InvalidArgument);
        }
        self.query_document(token, |model, revision| {
            let favorites = query
                .favorites
                .map(|ids| ids.iter().map(String::as_str).collect::<HashSet<_>>());
            let mut entries = if favorites.as_ref().is_some_and(HashSet::is_empty) {
                Vec::new()
            } else if let Some(group) = query.group {
                if query.search.is_empty() {
                    complete_candidates(model.page_in_group(group, 0, MAX_RESULTS)?)?
                } else {
                    complete_candidates(model.search(query.search, Some(group), 0, MAX_RESULTS)?)?
                }
            } else if let Some(tag) = query.tag {
                complete_candidates(model.entries_by_tag(tag, None, 0, MAX_RESULTS)?)?
            } else {
                complete_candidates(model.search(query.search, None, 0, MAX_RESULTS)?)?
            };
            if let Some(favorites) = &favorites {
                entries.retain(|entry| favorites.contains(entry.id.as_str()));
            }
            if let Some(group) = query.group
                && let Some(tag) = query.tag
            {
                let tagged: HashSet<_> =
                    complete_candidates(model.entries_by_tag(tag, Some(group), 0, MAX_RESULTS)?)?
                        .into_iter()
                        .map(|entry| entry.id)
                        .collect();
                entries.retain(|entry| tagged.contains(&entry.id));
            }
            if query.group.is_none() && query.tag.is_some() && !query.search.is_empty() {
                let matching: HashSet<_> =
                    complete_candidates(model.search(query.search, None, 0, MAX_RESULTS)?)?
                        .into_iter()
                        .map(|entry| entry.id)
                        .collect();
                entries.retain(|entry| matching.contains(&entry.id));
            }
            let mut ordered: Vec<_> = entries
                .into_iter()
                .map(|entry| {
                    let key = title_key(entry.title.as_deref());
                    (entry, key)
                })
                .collect();
            ordered.sort_unstable_by(|(a, a_key), (b, b_key)| {
                let result = match query.order {
                    EntryOrder::Title => {
                        let a_group = title_group(a_key);
                        let b_group = title_group(b_key);
                        (a_group == '#', a_group, a_key).cmp(&(b_group == '#', b_group, b_key))
                    }
                    order => {
                        let dates = match order {
                            EntryOrder::Created => (a.created_at, b.created_at),
                            _ => (a.modified_at, b.modified_at),
                        };
                        match dates {
                            (Some(a), Some(b)) => a.cmp(&b),
                            (Some(_), None) => return std::cmp::Ordering::Less,
                            (None, Some(_)) => return std::cmp::Ordering::Greater,
                            (None, None) => std::cmp::Ordering::Equal,
                        }
                    }
                }
                .then_with(|| a_key.cmp(b_key))
                .then_with(|| a.id.cmp(&b.id));
                if query.descending {
                    result.reverse()
                } else {
                    result
                }
            });
            let total = ordered.len() as u64;
            let size = u64::from(MAX_PAGE_SIZE);
            let offset = offset.min(total.saturating_sub(1) / size * size);
            Ok(EntryPage {
                epoch: token.epoch,
                revision,
                offset,
                total,
                entries: ordered
                    .into_iter()
                    .skip(offset as usize)
                    .take(MAX_PAGE_SIZE as usize)
                    .map(|(mut entry, _)| {
                        if query.group.is_some() {
                            entry.recycle_origin = model
                                .entry_location(&entry.id)?
                                .and_then(|location| location.recycle_origin);
                        }
                        Ok(entry)
                    })
                    .collect::<Result<_, CoreError>>()?,
            })
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn summary(id: &str) -> EntrySummary {
        EntrySummary {
            id: id.into(),
            title: None,
            username: None,
            icon_index: None,
            entry_type: None,
            created_at: None,
            modified_at: None,
            recycle_origin: None,
        }
    }

    #[test]
    fn workspace_rejects_incomplete_or_ambiguous_candidates_before_filtering() {
        assert!(complete_candidates((2, vec![summary("a"), summary("b")])).is_ok());
        for entries in [
            vec![summary("a")],
            vec![summary("a"), summary("a")],
            vec![summary("a"), summary("")],
        ] {
            assert_eq!(
                complete_candidates((2, entries)).err(),
                Some(CoreError::Conflict)
            );
        }
        assert_eq!(
            complete_candidates((u64::from(MAX_RESULTS) + 1, Vec::new())).err(),
            Some(CoreError::ResourceLimit)
        );
    }
}
