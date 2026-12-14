use std::collections::HashMap;
use std::sync::Arc;

use keepass::db::{EntryId, EntryRef};

use super::allowlist::{is_own_android_package, resolve_target_components};
use super::query::{
    MatchedCandidate, build_release, candidate_display_fields, collect_matched_candidates,
};
use super::{
    SystemFillCandidate, SystemFillConfirmedRelease, SystemFillFieldSet, SystemFillQuery,
    SystemFillQueryResult, SystemFillReleaseError,
};
use crate::autofill::lookup::{AutofillLookupCache, is_entry_in_recycle_bin};
use crate::autofill::requests::{Lifetime, Vault, nonce};

const MAX_SYSTEM_OFFERS: usize = 64;

#[derive(Clone)]
struct SystemFillOffer {
    serial: u64,
    epoch: u64,
    generation: u64,
    library: String,
    entry_id: EntryId,
    field_set: SystemFillFieldSet,
    require_both: bool,
    target_label: String,
    entry_title: String,
    requires_confirmation: bool,
    confirmation_token: Option<String>,
    lifetime: Lifetime,
}

pub(crate) struct SystemFillState {
    clock: Arc<dyn crate::Clock>,
    next_serial: u64,
    offers: HashMap<String, SystemFillOffer>,
    lookup_cache: AutofillLookupCache,
}

impl Default for SystemFillState {
    fn default() -> Self {
        Self::with_clock(Arc::new(crate::SystemClock::default()))
    }
}

impl SystemFillState {
    pub(crate) fn with_clock(clock: Arc<dyn crate::Clock>) -> Self {
        Self {
            clock,
            next_serial: 0,
            offers: HashMap::new(),
            lookup_cache: AutofillLookupCache::default(),
        }
    }

    pub(crate) fn cache_mut(&mut self) -> &mut AutofillLookupCache {
        &mut self.lookup_cache
    }

    #[cfg(test)]
    pub(crate) fn lookup_build_count(&self) -> usize {
        self.lookup_cache.build_count()
    }

    #[cfg(test)]
    pub(crate) fn has_lookup_cache(&self) -> bool {
        self.lookup_cache.is_populated()
    }

    pub(crate) fn clear(&mut self) {
        self.offers.clear();
        self.lookup_cache.clear();
    }

    fn purge_stale(&mut self, vault: Vault<'_>, now_ms: u64) {
        self.offers.retain(|_, offer| {
            offer.lifetime.valid(now_ms)
                && matches!(
                    vault,
                    Vault::Open {
                        epoch,
                        generation,
                        library,
                        ..
                    } if epoch == offer.epoch
                        && generation == offer.generation
                        && library == offer.library
                )
        });
    }

    fn insert_offer(&mut self, token: String, offer: SystemFillOffer) {
        while self.offers.len() >= MAX_SYSTEM_OFFERS {
            let Some(oldest_key) = self
                .offers
                .iter()
                .min_by_key(|(_, v)| v.serial)
                .map(|(k, _)| k.clone())
            else {
                break;
            };
            self.offers.remove(&oldest_key);
        }
        self.offers.insert(token, offer);
    }

    pub(crate) fn query(
        &mut self,
        query: &SystemFillQuery,
        vault: Vault<'_>,
        now_ms: u64,
    ) -> SystemFillQueryResult {
        self.purge_stale(vault, now_ms);
        if is_own_android_package(query.target.app_id.as_deref()) {
            return SystemFillQueryResult::Candidates {
                target_label: String::new(),
                show_app_search: false,
                items: Vec::new(),
            };
        }
        let Vault::Open {
            epoch,
            generation,
            library,
            database,
        } = vault
        else {
            self.lookup_cache.clear();
            return SystemFillQueryResult::Locked {
                has_target_vault: !matches!(vault, Vault::Unavailable),
            };
        };

        let (app_id, trusted_web, target_label) = resolve_target_components(&query.target);
        let search = query
            .search
            .as_deref()
            .map(str::trim)
            .unwrap_or("")
            .to_lowercase();
        let lookup = self
            .lookup_cache
            .sync_vault(vault)
            .expect("open vault populates lookup cache");
        let matched = collect_matched_candidates(
            lookup,
            database,
            app_id.as_deref(),
            trusted_web.as_ref(),
            &search,
            query,
        );
        let items = self.mint_candidate_offers(
            matched,
            epoch,
            generation,
            library,
            query,
            &target_label,
            now_ms,
        );
        let show_app_search = !items.is_empty() || !target_label.is_empty();
        SystemFillQueryResult::Candidates {
            target_label,
            show_app_search,
            items,
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn mint_candidate_offers(
        &mut self,
        matched: Vec<MatchedCandidate>,
        epoch: u64,
        generation: u64,
        library: &str,
        query: &SystemFillQuery,
        target_label: &str,
        now_ms: u64,
    ) -> Vec<SystemFillCandidate> {
        let lifetime = Lifetime::new(now_ms, Arc::clone(&self.clock));
        let mut items = Vec::with_capacity(matched.len());
        for candidate in matched {
            let Some(entry_token) = nonce() else {
                break;
            };
            self.next_serial += 1;
            let offer = SystemFillOffer {
                serial: self.next_serial,
                epoch,
                generation,
                library: library.to_owned(),
                entry_id: candidate.entry_id,
                field_set: query.field_set,
                require_both: query.require_username_and_password,
                target_label: target_label.to_owned(),
                entry_title: candidate.title.clone(),
                requires_confirmation: candidate.requires_confirmation,
                confirmation_token: None,
                lifetime: lifetime.clone(),
            };
            let (primary_display, secondary_display) =
                candidate_display_fields(&candidate.title, &candidate.username);
            self.insert_offer(entry_token.clone(), offer);
            items.push(SystemFillCandidate {
                entry_token,
                title: candidate.title,
                username: candidate.username,
                primary_display,
                secondary_display,
                has_totp: candidate.has_totp,
                match_level: candidate.match_level,
                requires_confirmation: candidate.requires_confirmation,
            });
        }
        items
    }

    fn validate_open_offer<'a>(
        &mut self,
        entry_token: &str,
        vault: Vault<'a>,
        now_ms: u64,
    ) -> Result<(SystemFillOffer, EntryRef<'a>), SystemFillReleaseError> {
        let Vault::Open {
            epoch,
            generation,
            library,
            database,
        } = vault
        else {
            self.clear();
            return Err(SystemFillReleaseError::Locked);
        };

        let Some(offer) = self.offers.get(entry_token).cloned() else {
            return Err(SystemFillReleaseError::InvalidToken);
        };

        if offer.epoch != epoch
            || offer.generation != generation
            || offer.library != library
            || !offer.lifetime.valid(now_ms)
        {
            self.offers.remove(entry_token);
            return Err(SystemFillReleaseError::Expired);
        }

        let Some(entry) = database.entry(offer.entry_id) else {
            self.offers.remove(entry_token);
            return Err(SystemFillReleaseError::Unavailable);
        };
        if is_entry_in_recycle_bin(database, &entry) {
            self.offers.remove(entry_token);
            return Err(SystemFillReleaseError::Unavailable);
        }

        Ok((offer, entry))
    }

    pub(crate) fn confirm_candidate(
        &mut self,
        entry_token: &str,
        vault: Vault<'_>,
        now_ms: u64,
    ) -> Result<String, SystemFillReleaseError> {
        let (offer, _entry) = self.validate_open_offer(entry_token, vault, now_ms)?;
        if !offer.requires_confirmation {
            return Err(SystemFillReleaseError::InvalidToken);
        }
        let Some(token) = nonce() else {
            self.offers.remove(entry_token);
            return Err(SystemFillReleaseError::Unavailable);
        };
        if let Some(live) = self.offers.get_mut(entry_token) {
            live.confirmation_token = Some(token.clone());
        }
        Ok(token)
    }

    pub(crate) fn release_with_confirmation(
        &mut self,
        entry_token: &str,
        confirmation_token: Option<&str>,
        vault: Vault<'_>,
        now_ms: u64,
    ) -> Result<SystemFillConfirmedRelease, SystemFillReleaseError> {
        let (offer, entry) = self.validate_open_offer(entry_token, vault, now_ms)?;
        match (offer.requires_confirmation, confirmation_token) {
            (true, None) => Ok(SystemFillConfirmedRelease::NeedsConfirmation {
                target_label: offer.target_label,
                entry_title: offer.entry_title,
            }),
            (true, Some(given)) => {
                self.offers.remove(entry_token);
                if given.is_empty() || offer.confirmation_token.as_deref() != Some(given) {
                    return Err(SystemFillReleaseError::InvalidToken);
                }
                build_release(&entry, offer.field_set, offer.require_both, now_ms)
                    .map(SystemFillConfirmedRelease::Released)
            }
            (false, None) => {
                self.offers.remove(entry_token);
                build_release(&entry, offer.field_set, offer.require_both, now_ms)
                    .map(SystemFillConfirmedRelease::Released)
            }
            (false, Some(_)) => {
                self.offers.remove(entry_token);
                Err(SystemFillReleaseError::InvalidToken)
            }
        }
    }
}
