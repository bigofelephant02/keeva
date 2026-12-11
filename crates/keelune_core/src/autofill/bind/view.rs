use super::*;
use crate::autofill::OTP_FIELD;
use crate::autofill::lookup::SnapshotLookup;
use crate::autofill::matching::{MatchLevel, Target};
use crate::autofill::web_totp::{Capture, Phase};
use crate::{
    WebTotpBindEntry, WebTotpBindError, WebTotpBindPhase, WebTotpBindView, WebTotpMatchLevel,
};
use keepass::Database;
use keepass::db::fields;

fn collect_web_bind_entries(
    lookup: &SnapshotLookup,
    database: &Database,
    workspace: &str,
    target: &Target,
    cross_site: bool,
) -> Vec<WebTotpBindEntry> {
    let mut entries = Vec::new();
    for cached in lookup.entries() {
        let Some(level) = cached.standard_url.classify_web(target) else {
            continue;
        };
        let Some(entry) = database.entry(cached.entry_id) else {
            continue;
        };
        entries.push(WebTotpBindEntry {
            entry: format!("{workspace}/{}", entry.id().uuid()),
            group: entry.parent().id().uuid().to_string(),
            title: crate::autofill::requests::public_summary(&entry, fields::TITLE),
            username: crate::autofill::requests::public_summary(&entry, fields::USERNAME),
            match_level: match level {
                MatchLevel::Exact => WebTotpMatchLevel::Host,
                MatchLevel::Domain => WebTotpMatchLevel::Site,
                MatchLevel::Manual => WebTotpMatchLevel::Manual,
            },
            requires_overwrite_confirm: entry.fields.contains_key(OTP_FIELD),
            requires_cross_site_confirm: cross_site || level == MatchLevel::Manual,
        });
    }
    entries.sort_by(|a, b| {
        let rank = |level| match level {
            WebTotpMatchLevel::Host => 0,
            WebTotpMatchLevel::Site => 1,
            WebTotpMatchLevel::Manual => 2,
        };
        rank(a.match_level)
            .cmp(&rank(b.match_level))
            .then(a.title.cmp(&b.title))
            .then(a.entry.cmp(&b.entry))
    });
    entries
}

fn project_bind_phase(state: &State, capture: &Capture) -> Option<WebTotpBindPhase> {
    match &capture.phase {
        Phase::PendingConfirm => Some(WebTotpBindPhase::PendingConfirm),
        Phase::Saving => Some(WebTotpBindPhase::Saving),
        Phase::Completed {
            entry,
            group,
            filled,
        } => Some(WebTotpBindPhase::Completed {
            entry: entry.clone(),
            group: group.clone(),
            filled: *filled,
        }),
        Phase::Failed(WebTotpBindError::ReadbackUncertain) => {
            // Show the retry-readback phase only while Core still holds the
            // unresolved save of this exact bind. Otherwise the save block
            // has cleared it, and a retry would be rejected.
            if state.web_totp_bind_unresolved(&capture.bind_id) {
                Some(WebTotpBindPhase::ReadbackUncertain)
            } else {
                Some(WebTotpBindPhase::Failed {
                    error: WebTotpBindError::ReadbackUncertain,
                })
            }
        }
        Phase::Failed(error) => Some(WebTotpBindPhase::Failed {
            error: error.clone(),
        }),
        _ => None,
    }
}

impl Connection {
    pub(crate) fn web_view(&self, core: &Core, now: i64) -> Option<WebTotpBindView> {
        let wall_now = u64::try_from(now).ok()?;
        let capture = self.web_totp.as_ref().filter(|c| c.visible())?;
        let active = matches!(capture.phase, Phase::PendingConfirm | Phase::Saving);
        core.with(|state| {
            let open = state.unlocked.as_ref()?;
            if wall_now >= open.lock_at_ms || (active && !capture.lifetime.valid(wall_now)) {
                return None;
            }
            if state.epoch != capture.epoch
                || (!matches!(capture.phase, Phase::Failed(_))
                    && capture.snapshot != Some(open.snapshot))
                || state.access.target.as_ref().map(|t| t.id.as_str())
                    != Some(capture.library.as_str())
            {
                return None;
            }
            let target = Capture::web_target(&capture.context, &capture.page_url)?;
            let cross_site = capture.context.target().is_none();
            let vault = vault_parts(&state.access, state.unlocked.as_ref(), state.epoch);
            let lookup = state.system_fill.cache_mut().sync_vault(vault)?;
            let entries = collect_web_bind_entries(
                lookup,
                &open.database,
                &open.workspace,
                &target,
                cross_site,
            );
            let code = if active {
                capture
                    .prepared
                    .as_ref()
                    .and_then(|p| crate::totp::code_at(&p.uri, now))
            } else {
                None
            };
            let phase = project_bind_phase(state, capture)?;
            let can_save = matches!(capture.phase, Phase::PendingConfirm)
                && eligible(state, capture, wall_now, false).is_ok()
                && code.is_some();
            let (current_code, valid_until_ms) = code.map_or((None, None), |code| {
                (Some(code.code), Some(code.valid_until_ms))
            });
            Some(WebTotpBindView {
                bind_id: capture.bind_id.clone(),
                request_id: capture.id.clone(),
                session: open.workspace.clone(),
                page_url: capture.page_url.clone(),
                top_origin: capture.context.top_origin.clone(),
                frame_origin: capture.context.frame_origin.clone(),
                cross_site_iframe: cross_site,
                issuer: capture.issuer.clone(),
                account: capture.account.clone(),
                digits: capture.digits,
                period: capture.period,
                current_code,
                valid_until_ms,
                prefill_title: capture
                    .issuer
                    .clone()
                    .filter(|s| !s.trim().is_empty())
                    .unwrap_or_else(|| capture.account.clone()),
                prefill_username: capture.account.clone(),
                prefill_url: capture.page_url.clone(),
                entries,
                phase,
                can_save,
            })
        })
    }
}
