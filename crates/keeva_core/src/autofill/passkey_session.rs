//! Dedicated Android passkey assertion and creation session state.
//! Kept separate from read-only `SystemFillState`. Every token and response buffer is
//! single-use, bounded, epoch/snapshot-bound, and wiped on `lock()` or `clear()`.

use std::collections::HashMap;
use std::fmt;
use std::sync::Arc;

use keepass::db::{EntryId, fields};
use zeroize::Zeroizing;

use super::lookup::AutofillLookupCache;
use super::matching::{MatchLevel, Target};
use super::requests::{Lifetime, Vault, nonce};
use crate::passkey::{
    ParsedAssertOptions, ParsedCreateOptions, PasskeyCallerOrigin, PasskeyError,
    crypto::resolve_caller_origin, find_matching_credentials, has_excluded_credential,
    parse_assert_options, parse_create_options, read_record, read_summary, sign_passkey_assertion,
};
use crate::session::workspace::trash_groups;

const MAX_ASSERT_OFFERS: usize = 64;
const MAX_CREATE_SESSIONS: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PasskeyBlockReason {
    ReadOnly,
    OfflineCache,
    DraftActive,
    SaveBlocked,
    ExcludedCredential,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PasskeySessionError {
    Locked,
    InvalidRequest,
    UnsupportedAlgorithm,
    InvalidOrigin,
    RpIdMismatch,
    ExcludedCredential,
    NoMatchingCredential,
    InvalidToken,
    Expired,
    OverwriteConfirmationRequired,
    ReadOnly,
    OfflineCache,
    DraftActive,
    SaveBlocked,
    Busy,
    SaveFailed,
    ReadbackUncertain,
    Unavailable,
}

impl From<PasskeyError> for PasskeySessionError {
    fn from(error: PasskeyError) -> Self {
        match error {
            PasskeyError::InvalidRequest => Self::InvalidRequest,
            PasskeyError::UnsupportedAlgorithm => Self::UnsupportedAlgorithm,
            PasskeyError::InvalidOrigin => Self::InvalidOrigin,
            PasskeyError::RpIdMismatch => Self::RpIdMismatch,
            PasskeyError::ExcludedCredential => Self::ExcludedCredential,
            PasskeyError::NoMatchingCredential => Self::NoMatchingCredential,
            PasskeyError::InvalidKeyMaterial | PasskeyError::CryptoError => Self::Unavailable,
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyRequestContext {
    pub request_json: String,
    pub client_data_hash: Option<[u8; 32]>,
    pub app_id: Option<String>,
    pub raw_verified_origin: Option<String>,
    pub apk_cert_sha256: Option<[u8; 32]>,
}

impl fmt::Debug for PasskeyRequestContext {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyRequestContext")
            .field("has_request_json", &!self.request_json.is_empty())
            .field("has_client_data_hash", &self.client_data_hash.is_some())
            .field("has_app_id", &self.app_id.is_some())
            .field(
                "has_raw_verified_origin",
                &self.raw_verified_origin.is_some(),
            )
            .field("has_apk_cert_sha256", &self.apk_cert_sha256.is_some())
            .finish()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyAssertCandidate {
    pub token: String,
    pub entry_title: String,
    pub rp_id: String,
    pub username: String,
    pub user_display_name: Option<String>,
    pub credential_id: String,
    pub requires_confirmation: bool,
}

impl fmt::Debug for PasskeyAssertCandidate {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyAssertCandidate")
            .field("requires_confirmation", &self.requires_confirmation)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum PasskeyAssertQueryResult {
    Locked {
        has_target_vault: bool,
    },
    Error {
        error: PasskeySessionError,
    },
    Candidates {
        rp_id: String,
        origin_label: String,
        app_id: Option<String>,
        origin_verified_by_browser: bool,
        items: Vec<PasskeyAssertCandidate>,
    },
}

impl fmt::Debug for PasskeyAssertQueryResult {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Locked { has_target_vault } => f
                .debug_struct("Locked")
                .field("has_target_vault", has_target_vault)
                .finish(),
            Self::Error { error } => f.debug_struct("Error").field("error", error).finish(),
            Self::Candidates {
                origin_verified_by_browser,
                items,
                ..
            } => f
                .debug_struct("Candidates")
                .field("origin_verified_by_browser", origin_verified_by_browser)
                .field("item_count", &items.len())
                .finish_non_exhaustive(),
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum PasskeyAssertSignOutcome {
    Signed {
        authentication_response_json: Zeroizing<String>,
    },
    NeedsConfirmation {
        rp_id: String,
        app_id: Option<String>,
        entry_title: String,
        username: String,
    },
}

impl fmt::Debug for PasskeyAssertSignOutcome {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Signed { .. } => f.write_str("PasskeyAssertSignOutcome::Signed(..)"),
            Self::NeedsConfirmation { .. } => {
                f.write_str("PasskeyAssertSignOutcome::NeedsConfirmation(..)")
            }
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum PasskeyBeginCreateStatus {
    Locked {
        has_target_vault: bool,
        rp_id: String,
        username: String,
    },
    Ready {
        rp_id: String,
        username: String,
        user_display_name: Option<String>,
    },
    Blocked {
        reason: PasskeyBlockReason,
    },
    Error {
        error: PasskeySessionError,
    },
}

impl fmt::Debug for PasskeyBeginCreateStatus {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Locked {
                has_target_vault, ..
            } => f
                .debug_struct("Locked")
                .field("has_target_vault", has_target_vault)
                .finish_non_exhaustive(),
            Self::Ready { .. } => f.write_str("PasskeyBeginCreateStatus::Ready(..)"),
            Self::Blocked { reason } => f.debug_struct("Blocked").field("reason", reason).finish(),
            Self::Error { error } => f.debug_struct("Error").field("error", error).finish(),
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyCreateCandidate {
    pub entry_id: String,
    pub title: String,
    pub username: String,
    pub has_existing_passkey: bool,
    pub existing_passkey_rp_id: Option<String>,
}

impl fmt::Debug for PasskeyCreateCandidate {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyCreateCandidate")
            .field("has_existing_passkey", &self.has_existing_passkey)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyCreatePreview {
    pub session_id: String,
    pub rp_id: String,
    pub rp_name: String,
    pub origin_label: String,
    pub app_id: Option<String>,
    pub origin_verified_by_browser: bool,
    pub username: String,
    pub user_display_name: Option<String>,
    pub prefill_title: String,
    pub prefill_username: String,
    pub prefill_url: String,
    pub candidates: Vec<PasskeyCreateCandidate>,
    pub can_save: bool,
    pub block_reason: Option<PasskeyBlockReason>,
}

impl fmt::Debug for PasskeyCreatePreview {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyCreatePreview")
            .field(
                "origin_verified_by_browser",
                &self.origin_verified_by_browser,
            )
            .field("candidate_count", &self.candidates.len())
            .field("can_save", &self.can_save)
            .field("block_reason", &self.block_reason)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PasskeyCreateTarget {
    Existing {
        entry_id: String,
    },
    NewLogin {
        title: String,
        username: String,
        url: String,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PasskeyCreateConfirm {
    pub session_id: String,
    pub target: PasskeyCreateTarget,
    pub overwrite_confirmed: bool,
}

#[derive(Clone)]
struct PasskeyAssertOffer {
    serial: u64,
    epoch: u64,
    generation: u64,
    library: String,
    entry_id: EntryId,
    entry_title: String,
    username: String,
    caller: PasskeyCallerOrigin,
    parsed: ParsedAssertOptions,
    client_data_hash: Option<[u8; 32]>,
    requires_confirmation: bool,
    confirmation_token: Option<String>,
    lifetime: Lifetime,
}

pub(crate) struct PasskeyCreateSession {
    serial: u64,
    pub(crate) epoch: u64,
    pub(crate) snapshot: u64,
    pub(crate) library: String,
    pub(crate) caller: PasskeyCallerOrigin,
    pub(crate) parsed: ParsedCreateOptions,
    pub(crate) client_data_hash: Option<[u8; 32]>,
    pub(crate) pending_response_json: Option<Zeroizing<String>>,
    pub(crate) pending_entry_id: Option<EntryId>,
    pub(crate) pending_credential_id_b64: Option<String>,
    lifetime: Lifetime,
}

impl PasskeyCreateSession {
    pub(crate) fn is_valid(&self, now_ms: u64) -> bool {
        self.lifetime.valid(now_ms)
    }
}

pub(crate) struct PasskeySessionState {
    clock: Arc<dyn crate::Clock>,
    next_serial: u64,
    assert_offers: HashMap<String, PasskeyAssertOffer>,
    create_sessions: HashMap<String, PasskeyCreateSession>,
    lookup_cache: AutofillLookupCache,
}

impl Default for PasskeySessionState {
    fn default() -> Self {
        Self::with_clock(Arc::new(crate::SystemClock::default()))
    }
}

impl PasskeySessionState {
    pub(crate) fn with_clock(clock: Arc<dyn crate::Clock>) -> Self {
        Self {
            clock,
            next_serial: 0,
            assert_offers: HashMap::new(),
            create_sessions: HashMap::new(),
            lookup_cache: AutofillLookupCache::default(),
        }
    }

    pub(crate) fn clear(&mut self) {
        self.assert_offers.clear();
        self.create_sessions.clear();
        self.lookup_cache.clear();
    }

    fn purge_stale(&mut self, vault: Vault<'_>, now_ms: u64) {
        self.assert_offers.retain(|_, offer| {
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
        self.create_sessions.retain(|_, session| {
            session.lifetime.valid(now_ms)
                && matches!(
                    vault,
                    Vault::Open {
                        epoch,
                        library,
                        ..
                    } if epoch == session.epoch && library == session.library
                )
        });
    }

    fn insert_assert_offer(&mut self, token: String, offer: PasskeyAssertOffer) {
        while self.assert_offers.len() >= MAX_ASSERT_OFFERS {
            let Some(oldest) = self
                .assert_offers
                .iter()
                .min_by_key(|(_, v)| v.serial)
                .map(|(k, _)| k.clone())
            else {
                break;
            };
            self.assert_offers.remove(&oldest);
        }
        self.assert_offers.insert(token, offer);
    }

    fn insert_create_session(&mut self, session_id: String, session: PasskeyCreateSession) {
        while self.create_sessions.len() >= MAX_CREATE_SESSIONS {
            let Some(oldest) = self
                .create_sessions
                .iter()
                .min_by_key(|(_, v)| v.serial)
                .map(|(k, _)| k.clone())
            else {
                break;
            };
            self.create_sessions.remove(&oldest);
        }
        self.create_sessions.insert(session_id, session);
    }

    pub(crate) fn query_assert(
        &mut self,
        request: &PasskeyRequestContext,
        vault: Vault<'_>,
        now_ms: u64,
    ) -> PasskeyAssertQueryResult {
        self.purge_stale(vault, now_ms);
        let caller = match resolve_caller_origin(
            request.app_id.as_deref(),
            request.raw_verified_origin.as_deref(),
            request.apk_cert_sha256,
        ) {
            Ok(caller) => caller,
            Err(error) => {
                return PasskeyAssertQueryResult::Error {
                    error: error.into(),
                };
            }
        };
        let parsed = match parse_assert_options(&request.request_json, &caller) {
            Ok(parsed) => parsed,
            Err(error) => {
                return PasskeyAssertQueryResult::Error {
                    error: error.into(),
                };
            }
        };
        let Vault::Open {
            epoch,
            generation,
            library,
            database,
        } = vault
        else {
            self.lookup_cache.clear();
            return PasskeyAssertQueryResult::Locked {
                has_target_vault: !matches!(vault, Vault::Unavailable),
            };
        };

        let requires_confirmation = !caller.is_verified_browser();
        let lifetime = Lifetime::new(now_ms, Arc::clone(&self.clock));
        let matches =
            find_matching_credentials(database, &parsed.rp_id, &parsed.allow_credential_ids);
        let mut items = Vec::with_capacity(matches.len());
        for matched in matches {
            let Some(token) = nonce() else {
                break;
            };
            self.next_serial += 1;
            self.insert_assert_offer(
                token.clone(),
                PasskeyAssertOffer {
                    serial: self.next_serial,
                    epoch,
                    generation,
                    library: library.to_owned(),
                    entry_id: matched.entry_id,
                    entry_title: matched.entry_title.clone(),
                    username: matched.summary.username.clone(),
                    caller: caller.clone(),
                    parsed: parsed.clone(),
                    client_data_hash: request.client_data_hash,
                    requires_confirmation,
                    confirmation_token: None,
                    lifetime: lifetime.clone(),
                },
            );
            items.push(PasskeyAssertCandidate {
                token,
                entry_title: matched.entry_title,
                rp_id: matched.summary.rp_id,
                username: matched.summary.username,
                user_display_name: matched.summary.user_display_name,
                credential_id: matched.summary.credential_id,
                requires_confirmation,
            });
        }
        PasskeyAssertQueryResult::Candidates {
            rp_id: parsed.rp_id,
            origin_label: caller.origin_str().to_owned(),
            app_id: caller.package_name().map(str::to_owned),
            origin_verified_by_browser: caller.is_verified_browser(),
            items,
        }
    }

    fn validate_assert_offer(
        &mut self,
        token: &str,
        vault: Vault<'_>,
        now_ms: u64,
    ) -> Result<PasskeyAssertOffer, PasskeySessionError> {
        let Vault::Open {
            epoch,
            generation,
            library,
            ..
        } = vault
        else {
            self.clear();
            return Err(PasskeySessionError::Locked);
        };
        let Some(offer) = self.assert_offers.get(token).cloned() else {
            return Err(PasskeySessionError::InvalidToken);
        };
        if offer.epoch != epoch
            || offer.generation != generation
            || offer.library != library
            || !offer.lifetime.valid(now_ms)
        {
            self.assert_offers.remove(token);
            return Err(PasskeySessionError::Expired);
        }
        Ok(offer)
    }

    pub(crate) fn confirm_assert(
        &mut self,
        token: &str,
        vault: Vault<'_>,
        now_ms: u64,
    ) -> Result<String, PasskeySessionError> {
        let offer = self.validate_assert_offer(token, vault, now_ms)?;
        if !offer.requires_confirmation {
            return Err(PasskeySessionError::InvalidToken);
        }
        let Some(confirmation_token) = nonce() else {
            self.assert_offers.remove(token);
            return Err(PasskeySessionError::Unavailable);
        };
        if let Some(live) = self.assert_offers.get_mut(token) {
            live.confirmation_token = Some(confirmation_token.clone());
        }
        Ok(confirmation_token)
    }

    pub(crate) fn sign_assert(
        &mut self,
        token: &str,
        confirmation_token: Option<&str>,
        vault: Vault<'_>,
        now_ms: u64,
    ) -> Result<PasskeyAssertSignOutcome, PasskeySessionError> {
        let offer = self.validate_assert_offer(token, vault, now_ms)?;
        let Vault::Open { database, .. } = vault else {
            return Err(PasskeySessionError::Locked);
        };
        match (offer.requires_confirmation, confirmation_token) {
            (true, None) => {
                return Ok(PasskeyAssertSignOutcome::NeedsConfirmation {
                    rp_id: offer.parsed.rp_id,
                    app_id: offer.caller.package_name().map(str::to_owned),
                    entry_title: offer.entry_title,
                    username: offer.username,
                });
            }
            (true, Some(given)) => {
                self.assert_offers.remove(token);
                if given.is_empty() || offer.confirmation_token.as_deref() != Some(given) {
                    return Err(PasskeySessionError::InvalidToken);
                }
            }
            (false, None) => {
                self.assert_offers.remove(token);
            }
            (false, Some(_)) => {
                self.assert_offers.remove(token);
                return Err(PasskeySessionError::InvalidToken);
            }
        }
        let entry = database
            .entry(offer.entry_id)
            .ok_or(PasskeySessionError::Unavailable)?;
        let trash = trash_groups(database);
        if trash.contains(&entry.parent().id()) {
            return Err(PasskeySessionError::Unavailable);
        }
        let record = read_record(&entry)
            .map_err(PasskeySessionError::from)?
            .ok_or(PasskeySessionError::NoMatchingCredential)?;
        let json = sign_passkey_assertion(
            &record,
            &offer.parsed,
            &offer.caller,
            offer.client_data_hash,
        )
        .map_err(PasskeySessionError::from)?;
        Ok(PasskeyAssertSignOutcome::Signed {
            authentication_response_json: json,
        })
    }

    pub(crate) fn begin_create_status(
        &mut self,
        request: &PasskeyRequestContext,
        vault: Vault<'_>,
        block_reason: Option<PasskeyBlockReason>,
        now_ms: u64,
    ) -> PasskeyBeginCreateStatus {
        self.purge_stale(vault, now_ms);
        let caller = match resolve_caller_origin(
            request.app_id.as_deref(),
            request.raw_verified_origin.as_deref(),
            request.apk_cert_sha256,
        ) {
            Ok(caller) => caller,
            Err(error) => {
                return PasskeyBeginCreateStatus::Error {
                    error: error.into(),
                };
            }
        };
        let parsed = match parse_create_options(&request.request_json, &caller) {
            Ok(parsed) => parsed,
            Err(error) => {
                return PasskeyBeginCreateStatus::Error {
                    error: error.into(),
                };
            }
        };
        let Vault::Open { database, .. } = vault else {
            return PasskeyBeginCreateStatus::Locked {
                has_target_vault: !matches!(vault, Vault::Unavailable),
                rp_id: parsed.rp_id,
                username: parsed.user_name,
            };
        };
        if has_excluded_credential(database, &parsed.rp_id, &parsed.exclude_credential_ids) {
            return PasskeyBeginCreateStatus::Blocked {
                reason: PasskeyBlockReason::ExcludedCredential,
            };
        }
        if let Some(reason) = block_reason {
            return PasskeyBeginCreateStatus::Blocked { reason };
        }
        PasskeyBeginCreateStatus::Ready {
            rp_id: parsed.rp_id,
            username: parsed.user_name,
            user_display_name: parsed.user_display_name,
        }
    }

    pub(crate) fn prepare_create(
        &mut self,
        request: &PasskeyRequestContext,
        vault: Vault<'_>,
        session_name: &str,
        block_reason: Option<PasskeyBlockReason>,
        now_ms: u64,
    ) -> Result<PasskeyCreatePreview, PasskeySessionError> {
        self.purge_stale(vault, now_ms);
        let caller = resolve_caller_origin(
            request.app_id.as_deref(),
            request.raw_verified_origin.as_deref(),
            request.apk_cert_sha256,
        )?;
        let parsed = parse_create_options(&request.request_json, &caller)?;
        let Vault::Open {
            epoch,
            generation,
            library,
            database,
        } = vault
        else {
            return Err(PasskeySessionError::Locked);
        };
        let excluded =
            has_excluded_credential(database, &parsed.rp_id, &parsed.exclude_credential_ids);
        let effective_block = if excluded {
            Some(PasskeyBlockReason::ExcludedCredential)
        } else {
            block_reason
        };

        let web_target = Target::parse_single_origin(&format!("https://{}", parsed.rp_id));
        let lookup = self
            .lookup_cache
            .sync_vault(vault)
            .expect("open vault populates lookup cache");
        let mut candidates = Vec::new();
        for cached in lookup.entries() {
            let Some(entry) = database.entry(cached.entry_id) else {
                continue;
            };
            let web_hit = web_target.as_ref().is_some_and(|target| {
                matches!(
                    cached.standard_url.classify_web(target),
                    Some(MatchLevel::Exact | MatchLevel::Domain)
                ) || cached.extra_system_urls.iter().any(|u| {
                    matches!(
                        u.classify_web(target),
                        Some(MatchLevel::Exact | MatchLevel::Domain)
                    )
                })
            });
            let app_hit = caller.package_name().is_some_and(|pkg| {
                matches!(&cached.standard_url, super::lookup::CachedUrl::AndroidApp(p) if p == pkg)
                    || cached
                        .extra_system_urls
                        .iter()
                        .any(|u| matches!(u, super::lookup::CachedUrl::AndroidApp(p) if p == pkg))
            });
            let existing_passkey = read_summary(&entry);
            let rp_hit = existing_passkey
                .as_ref()
                .is_some_and(|p| p.rp_id.eq_ignore_ascii_case(&parsed.rp_id));
            if !(web_hit || app_hit || rp_hit) {
                continue;
            }
            let title = entry
                .fields
                .get(fields::TITLE)
                .map(|v| v.get().trim().to_owned())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| parsed.rp_id.clone());
            let username = entry
                .fields
                .get(fields::USERNAME)
                .map(|v| v.get().trim().to_owned())
                .unwrap_or_default();
            candidates.push(PasskeyCreateCandidate {
                entry_id: format!("{session_name}/{}", cached.entry_id.uuid()),
                title,
                username,
                has_existing_passkey: existing_passkey.is_some(),
                existing_passkey_rp_id: existing_passkey.map(|p| p.rp_id),
            });
        }
        candidates.sort_by(|a, b| {
            a.title
                .to_lowercase()
                .cmp(&b.title.to_lowercase())
                .then_with(|| a.username.to_lowercase().cmp(&b.username.to_lowercase()))
        });

        let session_id = nonce().ok_or(PasskeySessionError::Unavailable)?;
        self.next_serial += 1;
        let prefill_url = format!("https://{}", parsed.rp_id);
        let prefill_title = parsed.rp_name.clone();
        let prefill_username = parsed.user_name.clone();
        let username = parsed.user_name.clone();
        let user_display_name = parsed.user_display_name.clone();
        let rp_id = parsed.rp_id.clone();
        let rp_name = parsed.rp_name.clone();
        let origin_label = caller.origin_str().to_owned();
        let app_id = caller.package_name().map(str::to_owned);
        let origin_verified_by_browser = caller.is_verified_browser();
        let can_save = effective_block.is_none();

        self.insert_create_session(
            session_id.clone(),
            PasskeyCreateSession {
                serial: self.next_serial,
                epoch,
                snapshot: generation,
                library: library.to_owned(),
                caller,
                parsed,
                client_data_hash: request.client_data_hash,
                pending_response_json: None,
                pending_entry_id: None,
                pending_credential_id_b64: None,
                lifetime: Lifetime::new(now_ms, Arc::clone(&self.clock)),
            },
        );

        Ok(PasskeyCreatePreview {
            session_id,
            rp_id,
            rp_name,
            origin_label,
            app_id,
            origin_verified_by_browser,
            username,
            user_display_name,
            prefill_title,
            prefill_username,
            prefill_url,
            candidates,
            can_save,
            block_reason: effective_block,
        })
    }

    pub(crate) fn create_session_mut(
        &mut self,
        session_id: &str,
    ) -> Option<&mut PasskeyCreateSession> {
        self.create_sessions.get_mut(session_id)
    }

    pub(crate) fn remove_create_session(
        &mut self,
        session_id: &str,
    ) -> Option<PasskeyCreateSession> {
        self.create_sessions.remove(session_id)
    }
}
