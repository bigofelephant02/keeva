use keepass::Database;
use keepass::db::{EntryId, EntryRef, fields};
use zeroize::Zeroizing;

use super::{
    SystemFillFieldSet, SystemFillMatchLevel, SystemFillQuery, SystemFillRelease,
    SystemFillReleaseError,
};
use crate::autofill::OTP_FIELD;
use crate::autofill::lookup::{CachedEntry, CachedUrl, SnapshotLookup};
use crate::autofill::matching::{MatchLevel, Target};
use crate::autofill::requests::{public_summary, public_text, text};

const MAX_SYSTEM_CANDIDATES: usize = 24;

pub(super) struct MatchedCandidate {
    pub(super) match_level: SystemFillMatchLevel,
    pub(super) sort_title: String,
    pub(super) entry_id: EntryId,
    pub(super) title: String,
    pub(super) username: String,
    pub(super) has_totp: bool,
    pub(super) requires_confirmation: bool,
}

pub(super) fn collect_matched_candidates(
    lookup: &SnapshotLookup,
    database: &Database,
    app_id: Option<&str>,
    trusted_web: Option<&Target>,
    search: &str,
    query: &SystemFillQuery,
) -> Vec<MatchedCandidate> {
    let mut matched = Vec::new();
    for cached in lookup.entries() {
        let Some((match_level, requires_confirmation)) =
            classify_cached_entry(cached, database, app_id, trusted_web, search)
        else {
            continue;
        };
        let Some(entry) = database.entry(cached.entry_id) else {
            continue;
        };
        let (eligible, has_totp) =
            entry_has_required_fields(&entry, query.field_set, query.require_username_and_password);
        if !eligible {
            continue;
        }
        let title = public_summary(&entry, fields::TITLE);
        matched.push(MatchedCandidate {
            match_level,
            sort_title: title.to_lowercase(),
            entry_id: entry.id(),
            title,
            username: public_summary(&entry, fields::USERNAME),
            has_totp,
            requires_confirmation,
        });
    }
    matched.sort_by(|a, b| {
        a.match_level
            .cmp(&b.match_level)
            .then_with(|| a.sort_title.cmp(&b.sort_title))
            .then_with(|| a.entry_id.uuid().cmp(&b.entry_id.uuid()))
    });
    matched.truncate(MAX_SYSTEM_CANDIDATES);
    matched
}

fn classify_cached_entry(
    cached: &CachedEntry,
    database: &Database,
    app_id: Option<&str>,
    trusted_web: Option<&Target>,
    search: &str,
) -> Option<(SystemFillMatchLevel, bool)> {
    let mut best_auto: Option<SystemFillMatchLevel> = None;
    let mut blocked_downgrade = false;

    let standard = (!cached.standard_url_protected).then_some(&cached.standard_url);
    for url in standard.into_iter().chain(cached.extra_system_urls.iter()) {
        match url {
            CachedUrl::AndroidApp(pkg) if app_id.is_some_and(|expected| pkg == expected) => {
                best_auto = Some(best_auto.map_or(SystemFillMatchLevel::App, |prev| {
                    prev.min(SystemFillMatchLevel::App)
                }));
            }
            CachedUrl::Web(web) => {
                if let Some(web_target) = trusted_web {
                    match web_target.classify_parsed(web) {
                        Some(MatchLevel::Exact) => {
                            best_auto =
                                Some(best_auto.map_or(SystemFillMatchLevel::Host, |prev| {
                                    prev.min(SystemFillMatchLevel::Host)
                                }));
                        }
                        Some(MatchLevel::Domain) => {
                            best_auto =
                                Some(best_auto.map_or(SystemFillMatchLevel::Site, |prev| {
                                    prev.min(SystemFillMatchLevel::Site)
                                }));
                        }
                        Some(MatchLevel::Manual) => {}
                        None if web.is_https() => blocked_downgrade = true,
                        None => {}
                    }
                }
            }
            CachedUrl::AndroidApp(_) | CachedUrl::Empty | CachedUrl::Invalid => {}
        }
    }

    if blocked_downgrade && best_auto.is_none() {
        return None;
    }
    if search.is_empty() {
        return best_auto.map(|level| (level, false));
    }

    let entry = database.entry(cached.entry_id)?;
    let matches_search = [fields::TITLE, fields::USERNAME, fields::URL]
        .into_iter()
        .any(|name| public_text(&entry, name).to_lowercase().contains(search));
    if !matches_search {
        return None;
    }
    Some(best_auto.map_or((SystemFillMatchLevel::Manual, true), |level| (level, false)))
}

fn entry_has_required_fields(
    entry: &EntryRef<'_>,
    field_set: SystemFillFieldSet,
    require_both: bool,
) -> (bool, bool) {
    let has_totp = text(entry, OTP_FIELD).is_some_and(crate::totp::accepts_configuration);
    let has_user = text(entry, fields::USERNAME).is_some();
    let has_pass = text(entry, fields::PASSWORD).is_some();
    let eligible = match field_set {
        SystemFillFieldSet::Totp => has_totp,
        SystemFillFieldSet::Username => has_user,
        SystemFillFieldSet::Password => has_pass,
        SystemFillFieldSet::UsernamePassword => {
            if require_both {
                has_user && has_pass
            } else {
                has_pass
            }
        }
    };
    (eligible, has_totp)
}

pub(super) fn candidate_display_fields(
    title: &str,
    username: &str,
) -> (Option<String>, Option<String>) {
    let trimmed_title = title.trim();
    let trimmed_username = username.trim();
    if !trimmed_title.is_empty() {
        let secondary = (!trimmed_username.is_empty()).then(|| trimmed_username.to_owned());
        (Some(trimmed_title.to_owned()), secondary)
    } else if !trimmed_username.is_empty() {
        (Some(trimmed_username.to_owned()), None)
    } else {
        (None, None)
    }
}

pub(super) fn build_release(
    entry: &EntryRef<'_>,
    field_set: SystemFillFieldSet,
    require_both: bool,
    now_ms: u64,
) -> Result<SystemFillRelease, SystemFillReleaseError> {
    let mut release = SystemFillRelease {
        username: None,
        password: None,
        totp: None,
    };
    match field_set {
        SystemFillFieldSet::Username => {
            release.username = text(entry, fields::USERNAME).map(|s| Zeroizing::new(s.to_owned()));
            if release.username.is_none() {
                return Err(SystemFillReleaseError::Unavailable);
            }
        }
        SystemFillFieldSet::Password => {
            release.password = text(entry, fields::PASSWORD).map(|s| Zeroizing::new(s.to_owned()));
            if release.password.is_none() {
                return Err(SystemFillReleaseError::Unavailable);
            }
        }
        SystemFillFieldSet::UsernamePassword => {
            release.username = text(entry, fields::USERNAME).map(|s| Zeroizing::new(s.to_owned()));
            release.password = text(entry, fields::PASSWORD).map(|s| Zeroizing::new(s.to_owned()));
            if release.password.is_none() || (require_both && release.username.is_none()) {
                return Err(SystemFillReleaseError::Unavailable);
            }
        }
        SystemFillFieldSet::Totp => {
            let now_i64 = i64::try_from(now_ms).map_err(|_| SystemFillReleaseError::Unavailable)?;
            let code = text(entry, OTP_FIELD)
                .and_then(|uri| crate::totp::code_at(uri, now_i64))
                .ok_or(SystemFillReleaseError::Unavailable)?;
            release.totp = Some(code.code);
        }
    }
    Ok(release)
}
