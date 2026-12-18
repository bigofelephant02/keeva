use std::collections::HashMap;
use std::sync::Arc;

use keepass::Database;
use keepass::db::{EntryId, EntryRef, fields};

use super::lease::{CopyReceipt, Lifetime, Offers, Query, Relay, Snapshot};
use super::protocol::{
    FieldSet, Fields, Intent, MAX_PLAINTEXT, Response, Summary, encode, error, nonce,
    public_summary, public_text, reply, text,
};
use super::{Action, MAX_REQUESTS, Requests, Vault};
use crate::autofill::OTP_FIELD;
use crate::autofill::lookup::{
    AutofillLookupCache, CachedEntry, CachedUrl, SnapshotLookup, is_entry_in_recycle_bin,
};
use crate::autofill::matching::{MatchLevel, Target};

// Reserve the JSON envelope, request ID and optional relay entry token.
const CANDIDATE_ENVELOPE_BYTES: usize = 160;

fn classify_web_urls(
    standard_url: &CachedUrl,
    extra_urls: &[CachedUrl],
    target: &Target,
) -> Option<MatchLevel> {
    let mut best: Option<MatchLevel> = None;
    let mut saw_downgrade_or_invalid = false;
    match standard_url.classify_web(target) {
        Some(level) => best = Some(level),
        None => saw_downgrade_or_invalid = true,
    }
    for url in extra_urls {
        match url {
            CachedUrl::Web(web) => match target.classify_parsed(web) {
                Some(level) => {
                    best = Some(best.map_or(level, |prev| prev.min(level)));
                }
                None if web.is_https() => saw_downgrade_or_invalid = true,
                None => {}
            },
            CachedUrl::AndroidApp(_) | CachedUrl::Empty | CachedUrl::Invalid => {}
        }
    }
    match best {
        Some(MatchLevel::Exact | MatchLevel::Domain) => best,
        Some(MatchLevel::Manual) if saw_downgrade_or_invalid => None,
        Some(MatchLevel::Manual) => Some(MatchLevel::Manual),
        None => None,
    }
}

impl Query {
    fn classify_cached(&self, cached: &CachedEntry, entry: &EntryRef<'_>) -> Option<MatchLevel> {
        let level = classify_web_urls(
            &cached.standard_url,
            &cached.extra_system_urls,
            &self.target,
        )?;
        self.filter_search(level, entry)
    }

    fn classify_uncached(&self, entry: &EntryRef<'_>) -> Option<MatchLevel> {
        let url = CachedUrl::parse(text(entry, fields::URL).unwrap_or_default());
        let level = url.classify_web(&self.target)?;
        self.filter_search(level, entry)
    }

    fn filter_search(&self, level: MatchLevel, entry: &EntryRef<'_>) -> Option<MatchLevel> {
        if self.search.is_empty() {
            return (level != MatchLevel::Manual).then_some(level);
        }
        [fields::TITLE, fields::USERNAME]
            .into_iter()
            .any(|name| {
                public_text(entry, name)
                    .to_lowercase()
                    .contains(&self.search)
            })
            .then_some(level)
    }
}

fn entry_matches_fieldset(entry: &EntryRef<'_>, fields_req: FieldSet) -> (bool, bool) {
    let has_totp = text(entry, OTP_FIELD).is_some_and(crate::totp::accepts_configuration);
    let has_fields = match fields_req {
        FieldSet::Totp => has_totp,
        FieldSet::Username => text(entry, fields::USERNAME).is_some(),
        FieldSet::Password => text(entry, fields::PASSWORD).is_some(),
        FieldSet::UsernamePassword => {
            text(entry, fields::USERNAME).is_some() && text(entry, fields::PASSWORD).is_some()
        }
    };
    (has_fields, has_totp)
}

fn collect_matching_entries(
    query: &Query,
    lookup: &SnapshotLookup,
    db: &Database,
    hint: Option<EntryId>,
) -> Vec<(MatchLevel, EntryId, bool)> {
    let mut found = Vec::new();
    for cached in lookup.entries() {
        let Some(url_level) = classify_web_urls(
            &cached.standard_url,
            &cached.extra_system_urls,
            &query.target,
        ) else {
            continue;
        };
        if query.search.is_empty() && url_level == MatchLevel::Manual {
            continue;
        }
        let Some(entry) = db.entry(cached.entry_id) else {
            continue;
        };
        let Some(level) = query.filter_search(url_level, &entry) else {
            continue;
        };
        let (has_fields, has_totp) = entry_matches_fieldset(&entry, query.fields);
        if has_fields {
            found.push((level, entry.id(), has_totp));
        }
    }
    found.sort_by_key(|(level, id, _)| (Some(*id) != hint, *level, id.uuid()));
    found
}

struct CandidateSummaries {
    items: Vec<Summary>,
    entries: HashMap<String, EntryId>,
    relay_entry_token: Option<String>,
}

fn build_candidate_summaries(
    query: &Query,
    db: &Database,
    found: Vec<(MatchLevel, EntryId, bool)>,
    hint: Option<EntryId>,
) -> Result<CandidateSummaries, Action> {
    let mut items = Vec::new();
    let mut entries = HashMap::new();
    let mut relay_entry_token = None;
    let mut remaining = MAX_PLAINTEXT - CANDIDATE_ENVELOPE_BYTES;
    let mut measured = Vec::new();
    for (match_level, id, has_totp) in found {
        let entry = db.entry(id).expect("enumerated entry belongs to snapshot");
        let Some(token) = nonce() else {
            return Err(error(&query.id, "unavailable"));
        };
        let item = Summary {
            entry_token: token.clone(),
            title: public_summary(&entry, fields::TITLE),
            username: public_summary(&entry, fields::USERNAME),
            has_totp,
            match_level,
        };
        measured.clear();
        if serde_json::to_writer(&mut measured, &item).is_err() {
            return Err(error(&query.id, "unavailable"));
        }
        let Some(next) = remaining.checked_sub(measured.len() + 1) else {
            break;
        };
        remaining = next;
        if hint == Some(id) {
            relay_entry_token = Some(token.clone());
        }
        entries.insert(token, id);
        items.push(item);
    }
    Ok(CandidateSummaries {
        items,
        entries,
        relay_entry_token,
    })
}

impl Requests {
    pub(super) fn candidates(
        &mut self,
        query: Query,
        vault: Vault<'_>,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        let Vault::Open {
            epoch,
            generation,
            library,
            database: db,
        } = vault
        else {
            return error(&query.id, "unavailable");
        };
        let Some(lookup) = cache.sync_vault(vault) else {
            return error(&query.id, "unavailable");
        };
        let snapshot = Snapshot {
            epoch,
            generation,
            library: library.to_owned(),
        };
        let hint = self
            .relays
            .get(&query.context.tab_id)
            .filter(|r| {
                query.search.is_empty()
                    && query.relay_ref.as_ref() == Some(&r.token)
                    && r.context.relay_matches(&query.context)
            })
            .map(|r| r.entry);
        let found = collect_matching_entries(&query, lookup, db, hint);
        let CandidateSummaries {
            items,
            entries,
            relay_entry_token,
        } = match build_candidate_summaries(&query, db, found, hint) {
            Ok(built) => built,
            Err(action) => return action,
        };
        let answer = reply(
            &query.id,
            Response::Candidates {
                items,
                relay_entry_token,
            },
            query.lifetime.clone(),
        );
        self.offers.insert(
            query.id.clone(),
            Offers {
                query,
                snapshot,
                entries,
                confirm: None,
            },
        );
        answer
    }

    pub(super) fn release_with_cache(
        &mut self,
        mut offer: Offers,
        token: &str,
        confirmation: Option<&str>,
        vault: Vault<'_>,
        now: u64,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        let req = &offer.query;
        let Vault::Open { database, .. } = vault else {
            return error(&req.id, "denied");
        };
        let Some(entry) = offer.entries.get(token).and_then(|id| database.entry(*id)) else {
            return error(&req.id, "denied");
        };
        let id = entry.id();
        if is_entry_in_recycle_bin(database, &entry) {
            return error(&req.id, "denied");
        }
        let level = cache
            .sync_vault(vault)
            .and_then(|lookup| lookup.entry(id))
            .map_or_else(
                || req.classify_uncached(&entry),
                |cached| req.classify_cached(cached, &entry),
            );
        let Some(level) = level else {
            return error(&req.id, "denied");
        };
        match (&offer.confirm, confirmation) {
            (Some((expected_id, expected_token)), Some(given))
                if *expected_id == id && expected_token == given && level == MatchLevel::Manual => {
            }
            (None, None) if level == MatchLevel::Manual => {
                let Some(challenge) = nonce() else {
                    return error(&req.id, "unavailable");
                };
                let answer = reply(
                    &req.id,
                    Response::ConfirmOrigin {
                        top_origin: &req.context.top_origin,
                        frame_origin: &req.context.frame_origin,
                        confirmation_token: &challenge,
                    },
                    req.lifetime.clone(),
                );
                offer.confirm = Some((id, challenge));
                self.offers.insert(req.id.clone(), offer);
                return answer;
            }
            (None, None) => (),
            _ => return error(&req.id, "denied"),
        }
        self.emit_release(&offer, &entry, id, now)
    }

    fn emit_release(
        &mut self,
        offer: &Offers,
        entry: &EntryRef<'_>,
        id: EntryId,
        now: u64,
    ) -> Action {
        let req = &offer.query;
        let mut values = Fields::default();
        let code;
        let mut until = u64::MAX;
        match req.fields {
            FieldSet::Username => {
                values.username = text(entry, fields::USERNAME);
                if values.username.is_none() {
                    return error(&req.id, "unavailable");
                }
            }
            FieldSet::Password => {
                values.password = text(entry, fields::PASSWORD);
                if values.password.is_none() {
                    return error(&req.id, "unavailable");
                }
            }
            FieldSet::UsernamePassword => {
                values.username = text(entry, fields::USERNAME);
                values.password = text(entry, fields::PASSWORD);
                if values.username.is_none() || values.password.is_none() {
                    return error(&req.id, "unavailable");
                }
            }
            FieldSet::Totp => {
                let Some(current) = text(entry, OTP_FIELD)
                    .and_then(|uri| crate::totp::code_at(uri, i64::try_from(now).ok()?))
                else {
                    return error(&req.id, "unavailable");
                };
                until = current.valid_until_ms as u64;
                code = current.code;
                if req.intent == Intent::CopyTotp {
                    return self.start_copy_totp(offer, code, now, until);
                }
                values.totp = Some(code.as_str());
            }
        }
        let Some(token) = nonce() else {
            return error(&req.id, "unavailable");
        };
        let Some(answer) = encode(
            &req.id,
            Response::Released {
                fields: values,
                relay_ref: &token,
            },
            Some(req.lifetime.for_release(now, until)),
        ) else {
            return error(&req.id, "unavailable");
        };
        self.record_relay(offer, id, token, now);
        answer
    }

    fn start_copy_totp(
        &mut self,
        offer: &Offers,
        code: zeroize::Zeroizing<String>,
        now: u64,
        until: u64,
    ) -> Action {
        let req = &offer.query;
        if self.copy.is_some() {
            return error(&req.id, "busy");
        }
        let Some(operation) = nonce() else {
            return error(&req.id, "unavailable");
        };
        self.copy = Some(CopyReceipt {
            operation: operation.clone(),
            request_id: req.id.clone(),
            snapshot: offer.snapshot.clone(),
            lifetime: req.lifetime.for_release(now, until),
        });
        Action::CopyTotp { operation, code }
    }

    fn record_relay(&mut self, offer: &Offers, id: EntryId, token: String, now: u64) {
        let req = &offer.query;
        if self.relays.len() >= MAX_REQUESTS
            && !self.relays.contains_key(&req.context.tab_id)
            && let Some(oldest) = self
                .relays
                .iter()
                .min_by_key(|(_, r)| r.started_at())
                .map(|(tab, _)| *tab)
        {
            self.relays.remove(&oldest);
        }
        self.relays.insert(
            req.context.tab_id,
            Relay {
                context: req.context.clone(),
                snapshot: offer.snapshot.clone(),
                entry: id,
                token,
                lifetime: Lifetime::new(now, Arc::clone(&self.clock)),
            },
        );
    }
}
