//! Browser TOTP capture and main-window confirmation.
use super::*;
use crate::autofill::matching::MatchLevel;
use crate::autofill::requests::{Lifetime, nonce};
use crate::autofill::web_totp::{self, Capture, Input, Phase, Upload};
use crate::{
    WebTotpBindConfirm, WebTotpBindEntry, WebTotpBindError, WebTotpBindPhase, WebTotpBindTarget,
    WebTotpBindView, WebTotpMatchLevel,
};
use keepass::db::{EntryId, fields};
use serde::Serialize;
use zeroize::Zeroizing;

#[derive(Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum Response<'a> {
    Locked,
    WebTotpReady,
    WebTotpAck { next_index: u32 },
    WebTotpPending,
    WebTotpReleased { fields: TotpField<'a> },
    Error { code: &'a str },
}
#[derive(Serialize)]
struct TotpField<'a> {
    totp: &'a str,
}
#[derive(Serialize)]
struct Envelope<'a> {
    #[serde(rename = "requestId")]
    request_id: &'a str,
    #[serde(flatten)]
    response: Response<'a>,
}

fn eligible(
    state: &State,
    capture: &Capture,
    now: u64,
    saving: bool,
) -> Result<(), WebTotpBindError> {
    if !capture.lifetime.valid(now) {
        return Err(WebTotpBindError::Timeout);
    }
    let open = state.unlocked.as_ref().ok_or(WebTotpBindError::Denied)?;
    if state.access.stopped
        || state.epoch != capture.epoch
        || Some(open.snapshot) != capture.snapshot
        || now >= open.lock_at_ms
        || state.access.target.as_ref().map(|t| t.id.as_str()) != Some(capture.library.as_str())
    {
        return Err(WebTotpBindError::Denied);
    }
    if state.access.target.as_ref().is_some_and(|t| t.read_only) {
        return Err(WebTotpBindError::ReadOnly);
    }
    if open.draft_auth.is_none() {
        return Err(WebTotpBindError::Unavailable);
    }
    if open.drafts.has_draft() {
        return Err(WebTotpBindError::DraftActive);
    }
    if state.active_save_block().is_some() {
        return Err(WebTotpBindError::SaveBlocked);
    }
    if !saving && state.save_in_progress() {
        return Err(WebTotpBindError::Busy);
    }
    Ok(())
}

impl Connection {
    fn web_reply(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        id: &str,
        response: Response<'_>,
        lifetime: Option<Lifetime>,
    ) -> Result<(), ChannelError> {
        let mut bytes = Zeroizing::new(Vec::with_capacity(65_519));
        serde_json::to_writer(
            &mut *bytes,
            &Envelope {
                request_id: id,
                response,
            },
        )
        .map_err(|_| ChannelError)?;
        if bytes.len() > 65_519 {
            return Err(ChannelError);
        }
        dispatch.guard = lifetime.map(|l| SendGuard::capture(state, l)).transpose()?;
        if let Some(guard) = &mut dispatch.guard {
            guard.web_revocation = self
                .web_totp
                .as_ref()
                .filter(|c| c.id == id)
                .map(|c| std::sync::Arc::downgrade(&c.revocation));
        }
        dispatch.outbound.push(self.channel.send(&bytes, identity)?);
        Ok(())
    }

    fn web_fail(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        id: &str,
        error: WebTotpBindError,
    ) -> Result<(), ChannelError> {
        if let Some(capture) = self.web_totp.as_mut().filter(|c| c.id == id) {
            capture.fail(error.clone());
            dispatch
                .session
                .events
                .push(crate::Event::WebTotpBindChanged);
        }
        self.web_reply(
            identity,
            state,
            dispatch,
            id,
            Response::Error { code: error.code() },
            None,
        )
    }

    pub(super) fn receive_web(
        &mut self,
        bytes: &[u8],
        identity: &Identity,
        core: &Core,
        now: u64,
        dispatch: &mut Dispatch,
    ) -> Result<bool, ChannelError> {
        let Some(input) = web_totp::parse(bytes, self.web_totp.as_ref().map(|c| c.id.as_str()))
        else {
            return Ok(false);
        };
        // Incoming requests recheck expiry even when a scheduled wake was lost.
        if self.expire_requests(core, now) {
            dispatch
                .session
                .events
                .push(crate::Event::WebTotpBindChanged);
        }
        let input = match input {
            Ok(input) => input,
            Err((id, code)) => {
                if !id.is_empty() {
                    core.with(|s| {
                        self.web_fail(
                            identity,
                            s,
                            dispatch,
                            &id,
                            WebTotpBindError::from_code(code),
                        )
                    })?;
                }
                return Ok(true);
            }
        };
        let id = input.id().to_owned();
        if self.channel.capabilities() & 16 == 0 {
            core.with(|s| {
                self.web_reply(
                    identity,
                    s,
                    dispatch,
                    &id,
                    Response::Error {
                        code: "unsupported",
                    },
                    None,
                )
            })?;
            return Ok(true);
        }
        // Only this bounded byte buffer crosses the state-lock boundary. The
        // Decoding phase owns no image bytes and can be revoked while decode runs.
        let decode_bytes = core.with(
            |state| -> Result<Option<Zeroizing<Vec<u8>>>, ChannelError> {
                match input {
                    Input::WebTotpBegin {
                        request_id,
                        context,
                        page_url,
                        total_bytes,
                        chunk_count,
                        mime,
                    } => {
                        if self.web_totp.as_ref().is_some_and(Capture::busy) {
                            self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error { code: "busy" },
                                None,
                            )?;
                            return Ok(None);
                        }
                        if Capture::web_target(&context, &page_url).is_none() {
                            self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error { code: "denied" },
                                None,
                            )?;
                            return Ok(None);
                        }
                        let upload = match Upload::begin(total_bytes, chunk_count, &mime, now) {
                            Ok(upload) => upload,
                            Err(code) => {
                                self.web_reply(
                                    identity,
                                    state,
                                    dispatch,
                                    &request_id,
                                    Response::Error { code },
                                    None,
                                )?;
                                return Ok(None);
                            }
                        };
                        let lifetime = Lifetime::new(now);
                        let (epoch, snapshot, library, phase, response) = match vault(state).0 {
                            Vault::Open {
                                epoch,
                                generation,
                                library,
                                ..
                            } => (
                                epoch,
                                Some(generation),
                                library.to_owned(),
                                Phase::Uploading(upload),
                                Response::WebTotpAck { next_index: 0 },
                            ),
                            Vault::Locked { epoch, library } => {
                                let library = library.to_owned();
                                drop(upload);
                                let Some(lease) = state.autofill_unlock.claim(epoch, lifetime)
                                else {
                                    self.web_reply(
                                        identity,
                                        state,
                                        dispatch,
                                        &request_id,
                                        Response::Error { code: "busy" },
                                        None,
                                    )?;
                                    return Ok(None);
                                };
                                (
                                    epoch,
                                    None,
                                    library,
                                    Phase::Locked {
                                        lease,
                                        activating: false,
                                        total: total_bytes,
                                        chunks: chunk_count,
                                        mime,
                                    },
                                    Response::Locked,
                                )
                            }
                            Vault::Unavailable => {
                                self.web_reply(
                                    identity,
                                    state,
                                    dispatch,
                                    &request_id,
                                    Response::Error {
                                        code: "unavailable",
                                    },
                                    None,
                                )?;
                                return Ok(None);
                            }
                        };
                        let Some(bind_id) = nonce() else {
                            return Err(ChannelError);
                        };
                        let capture = Capture {
                            id: request_id.clone(),
                            bind_id,
                            context,
                            page_url,
                            epoch,
                            snapshot,
                            library,
                            lifetime,
                            phase,
                            prepared: None,
                            issuer: None,
                            account: String::new(),
                            digits: 6,
                            period: 30,
                            revocation: std::sync::Arc::new(std::sync::atomic::AtomicBool::new(
                                true,
                            )),
                        };
                        if snapshot.is_some()
                            && let Err(error) = eligible(state, &capture, now, false)
                        {
                            self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error { code: error.code() },
                                None,
                            )?;
                            return Ok(None);
                        }
                        self.web_totp = Some(capture);
                        self.web_reply(
                            identity,
                            state,
                            dispatch,
                            &request_id,
                            response,
                            Some(lifetime),
                        )?;
                    }
                    Input::WebTotpChunk {
                        request_id,
                        index,
                        data,
                    } => {
                        let Some(capture) = self.web_totp.as_ref().filter(|c| c.id == request_id)
                        else {
                            self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error { code: "denied" },
                                None,
                            )?;
                            return Ok(None);
                        };
                        if let Phase::Failed(error) = &capture.phase {
                            let error = error.clone();
                            self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error { code: error.code() },
                                None,
                            )?;
                            return Ok(None);
                        }
                        if let Err(error) = eligible(state, capture, now, false) {
                            self.web_fail(identity, state, dispatch, &request_id, error)?;
                            return Ok(None);
                        }
                        let capture = self.web_totp.as_mut().expect("checked capture");
                        let lifetime = capture.lifetime;
                        let Phase::Uploading(upload) = &mut capture.phase else {
                            self.web_fail(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                WebTotpBindError::InvalidUpload,
                            )?;
                            return Ok(None);
                        };
                        match upload.chunk(index, &data, now) {
                            Ok(Some(bytes)) => {
                                capture.phase = Phase::Decoding;
                                return Ok(Some(bytes));
                            }
                            Ok(None) => self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::WebTotpAck {
                                    next_index: index + 1,
                                },
                                Some(lifetime),
                            )?,
                            Err(code) => self.web_fail(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                WebTotpBindError::from_code(code),
                            )?,
                        }
                    }
                    Input::Unlock {
                        request_id,
                        context,
                    } => {
                        let Some(capture) = self
                            .web_totp
                            .as_mut()
                            .filter(|c| c.id == request_id && c.context == context)
                        else {
                            self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error { code: "denied" },
                                None,
                            )?;
                            return Ok(None);
                        };
                        let Phase::Locked {
                            lease, activating, ..
                        } = &mut capture.phase
                        else {
                            self.web_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error { code: "denied" },
                                None,
                            )?;
                            return Ok(None);
                        };
                        if *activating || !lease.valid(now, state.epoch) {
                            self.web_fail(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                WebTotpBindError::Denied,
                            )?;
                            return Ok(None);
                        }
                        *activating = true;
                        dispatch.activate_window = true;
                        self.resume_web(identity, state, now, dispatch)?;
                    }
                    Input::Cancel { request_id } => {
                        if self.web_totp.as_ref().is_some_and(|c| c.id == request_id) {
                            self.web_totp = None;
                            dispatch
                                .session
                                .events
                                .push(crate::Event::WebTotpBindChanged);
                        }
                        self.web_reply(
                            identity,
                            state,
                            dispatch,
                            &request_id,
                            Response::Error { code: "cancelled" },
                            None,
                        )?;
                    }
                    Input::WebTotpFillResult { request_id, filled } => {
                        if let Some(capture) = self.web_totp.as_mut().filter(|c| c.id == request_id)
                            && let Phase::Completed { filled: result, .. } = &mut capture.phase
                            && result.is_none()
                        {
                            *result = Some(filled);
                            dispatch
                                .session
                                .events
                                .push(crate::Event::WebTotpBindChanged);
                        }
                    }
                }
                Ok(None)
            },
        )?;
        if let Some(bytes) = decode_bytes {
            self.decode_web_capture(bytes, identity, core, now, dispatch, |bytes| {
                crate::totp::qr::decode(
                    bytes,
                    &crate::totp::qr::Limits {
                        max_bytes: web_totp::MAX_UPLOAD_BYTES,
                        ..Default::default()
                    },
                )
            })?;
        }
        Ok(true)
    }

    fn decode_web_capture(
        &mut self,
        bytes: Zeroizing<Vec<u8>>,
        identity: &Identity,
        core: &Core,
        now: u64,
        dispatch: &mut Dispatch,
        decode: impl FnOnce(&[u8]) -> Result<crate::totp::qr::DecodedTotp, crate::totp::qr::DecodeError>,
    ) -> Result<(), ChannelError> {
        let started = std::time::Instant::now();
        self.decode_web_capture_at(bytes, identity, core, (now, dispatch), decode, |start| {
            start.saturating_add(started.elapsed().as_millis().try_into().unwrap_or(u64::MAX))
        })
    }

    fn decode_web_capture_at(
        &mut self,
        bytes: Zeroizing<Vec<u8>>,
        identity: &Identity,
        core: &Core,
        time: (u64, &mut Dispatch),
        decode: impl FnOnce(&[u8]) -> Result<crate::totp::qr::DecodedTotp, crate::totp::qr::DecodeError>,
        finish_now: impl FnOnce(u64) -> u64,
    ) -> Result<(), ChannelError> {
        let (now, dispatch) = time;
        let Some(id) = self
            .web_totp
            .as_ref()
            .filter(|c| matches!(c.phase, Phase::Decoding))
            .map(|c| c.id.clone())
        else {
            return Ok(());
        };
        // Decoder runs without the state mutex. Its private closure seam lets
        // the regression test block decoding without changing the public ABI.
        let decoded = decode(&bytes);
        drop(bytes);
        let now = finish_now(now);
        core.with(|state| {
            let Some(capture) = self
                .web_totp
                .as_ref()
                .filter(|c| c.id == id && matches!(c.phase, Phase::Decoding))
            else {
                return Ok(());
            };
            if let Err(error) = eligible(state, capture, now, false) {
                return self.web_fail(identity, state, dispatch, &id, error);
            }
            match decoded {
                Ok(decoded) => {
                    let capture = self.web_totp.as_mut().expect("checked capture");
                    capture.issuer = decoded.issuer.clone();
                    capture.account = decoded.account.clone();
                    capture.digits = decoded.digits;
                    capture.period = decoded.period;
                    capture.prepared = Some(decoded);
                    capture.phase = Phase::PendingConfirm;
                    let lifetime = capture.lifetime;
                    dispatch.activate_window = true;
                    dispatch
                        .session
                        .events
                        .push(crate::Event::WebTotpBindChanged);
                    self.web_reply(
                        identity,
                        state,
                        dispatch,
                        &id,
                        Response::WebTotpPending,
                        Some(lifetime),
                    )
                }
                Err(error) => self.web_fail(
                    identity,
                    state,
                    dispatch,
                    &id,
                    web_totp::decode_error(error),
                ),
            }
        })
    }

    pub(super) fn resume_web(
        &mut self,
        identity: &Identity,
        state: &mut State,
        now: u64,
        dispatch: &mut Dispatch,
    ) -> Result<(), ChannelError> {
        let Some(capture) = self.web_totp.as_mut() else {
            return Ok(());
        };
        let Phase::Locked {
            lease,
            activating: true,
            total,
            chunks,
            mime,
        } = &capture.phase
        else {
            return Ok(());
        };
        let Some(open) = state.unlocked.as_ref() else {
            return Ok(());
        };
        let id = capture.id.clone();
        if !lease.valid(now, state.epoch)
            || state.epoch != capture.epoch
            || state.access.target.as_ref().map(|t| t.id.as_str()) != Some(capture.library.as_str())
        {
            return self.web_fail(identity, state, dispatch, &id, WebTotpBindError::Denied);
        }
        capture.snapshot = Some(open.snapshot);
        let upload = Upload::begin(*total, *chunks, mime, now).map_err(|_| ChannelError)?;
        capture.phase = Phase::Uploading(upload);
        if let Err(error) = eligible(state, capture, now, false) {
            return self.web_fail(identity, state, dispatch, &id, error);
        }
        let lifetime = capture.lifetime;
        self.web_reply(
            identity,
            state,
            dispatch,
            &id,
            Response::WebTotpReady,
            Some(lifetime),
        )
    }

    pub(crate) fn web_bind_id(&self) -> Option<&str> {
        self.web_totp
            .as_ref()
            .filter(|c| c.visible())
            .map(|c| c.bind_id.as_str())
    }
    pub(crate) fn web_saving(&self) -> Option<&Capture> {
        self.web_totp
            .as_ref()
            .filter(|c| matches!(c.phase, Phase::Saving))
    }
    pub(crate) fn clear_web(&mut self) {
        // Terminal metadata supports failure/recovery UI, but retains neither
        // configuration nor a live request. Lock/switch hides it by epoch.
        if !self
            .web_totp
            .as_ref()
            .is_some_and(|c| matches!(c.phase, Phase::Failed(_)))
        {
            self.web_totp = None;
        }
    }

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
            let trash = crate::session::workspace::trash_groups(&open.database);
            let mut entries = Vec::new();
            for entry in open.database.iter_all_entries() {
                if trash.contains(&entry.parent().id()) {
                    continue;
                }
                let Some(level) = target.classify(
                    entry
                        .fields
                        .get(fields::URL)
                        .map(|v| v.get().as_str())
                        .unwrap_or_default(),
                ) else {
                    continue;
                };
                entries.push(WebTotpBindEntry {
                    entry: format!("{}/{}", open.workspace, entry.id().uuid()),
                    group: entry.parent().id().uuid().to_string(),
                    title: crate::autofill::requests::public_summary(&entry, fields::TITLE),
                    username: crate::autofill::requests::public_summary(&entry, fields::USERNAME),
                    match_level: match level {
                        MatchLevel::Exact => WebTotpMatchLevel::Host,
                        MatchLevel::Domain => WebTotpMatchLevel::Site,
                        MatchLevel::Manual => WebTotpMatchLevel::Manual,
                    },
                    requires_overwrite_confirm: entry.fields.contains_key("otp"),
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
            let code = if active {
                capture
                    .prepared
                    .as_ref()
                    .and_then(|p| crate::totp::code_at(&p.uri, now))
            } else {
                None
            };
            let phase = match &capture.phase {
                Phase::PendingConfirm => WebTotpBindPhase::PendingConfirm,
                Phase::Saving => WebTotpBindPhase::Saving,
                Phase::Completed {
                    entry,
                    group,
                    filled,
                } => WebTotpBindPhase::Completed {
                    entry: entry.clone(),
                    group: group.clone(),
                    filled: *filled,
                },
                Phase::Failed(WebTotpBindError::ReadbackUncertain) => {
                    // Show the retry-readback phase only while Core still holds the
                    // unresolved save of this exact bind. Otherwise the save block
                    // has cleared it, and a retry would be rejected.
                    if state.web_totp_bind_unresolved(&capture.bind_id) {
                        WebTotpBindPhase::ReadbackUncertain
                    } else {
                        WebTotpBindPhase::Failed {
                            error: WebTotpBindError::ReadbackUncertain,
                        }
                    }
                }
                Phase::Failed(error) => WebTotpBindPhase::Failed {
                    error: error.clone(),
                },
                _ => return None,
            };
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
            })
        })
    }

    pub(crate) fn confirm_web(
        &mut self,
        core: &Core,
        confirm: WebTotpBindConfirm,
        identity: &Identity,
        now: u64,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        let mut dispatch = Dispatch::default();
        core.with(|state| {
            let Some(capture) = self.web_totp.as_ref().filter(|c| {
                c.bind_id == confirm.bind_id && matches!(c.phase, Phase::PendingConfirm)
            }) else {
                return Ok(());
            };
            let id = capture.id.clone();
            if let Err(error) = eligible(state, capture, now, false) {
                return self.web_fail(identity, state, &mut dispatch, &id, error);
            }
            let open = state.unlocked.as_ref().expect("eligible open");
            let target =
                Capture::web_target(&capture.context, &capture.page_url).ok_or(ChannelError)?;
            let cross_frame = capture.context.target().is_none();
            let selected = match confirm.target {
                WebTotpBindTarget::Existing { entry } => {
                    let found = match crate::session::workspace::entry_ref(open, &entry) {
                        Ok(found) => found,
                        Err(_) => {
                            return self.web_fail(
                                identity,
                                state,
                                &mut dispatch,
                                &id,
                                WebTotpBindError::Denied,
                            );
                        }
                    };
                    let level = target.classify(
                        found
                            .fields
                            .get(fields::URL)
                            .map(|v| v.get().as_str())
                            .unwrap_or_default(),
                    );
                    if crate::session::workspace::trash_groups(&open.database)
                        .contains(&found.parent().id())
                        || level.is_none()
                        || ((cross_frame || level == Some(MatchLevel::Manual))
                            && !confirm.cross_site_confirmed)
                        || (found.fields.contains_key("otp") && !confirm.overwrite_confirmed)
                    {
                        // Missing human confirmation leaves the preview available.
                        return self.web_reply(
                            identity,
                            state,
                            &mut dispatch,
                            &id,
                            Response::Error { code: "denied" },
                            None,
                        );
                    }
                    crate::session::save::WebTotpTarget::Existing {
                        entry_id: found.id(),
                    }
                }
                WebTotpBindTarget::NewLogin {
                    title,
                    username,
                    url,
                } => {
                    let title = title.trim().to_owned();
                    let level = target.classify(&url);
                    let valid = !title.is_empty()
                        && title.len() <= 1024
                        && !title.chars().any(char::is_control)
                        && username.len() <= 2048
                        && !username.chars().any(char::is_control)
                        && url.len() <= 2048
                        && !url.chars().any(char::is_control)
                        && crate::url::website_address(&url).is_ok()
                        && level.is_some();
                    if !valid
                        || ((cross_frame || level == Some(MatchLevel::Manual))
                            && !confirm.cross_site_confirmed)
                    {
                        return self.web_reply(
                            identity,
                            state,
                            &mut dispatch,
                            &id,
                            Response::Error { code: "denied" },
                            None,
                        );
                    }
                    crate::session::save::WebTotpTarget::NewLogin {
                        entry_id: EntryId::from_uuid(uuid::Uuid::new_v4()),
                        title,
                        username,
                        url,
                    }
                }
            };
            let session = open.workspace.clone();
            let operation = crate::session::save::WebTotpBindOperation {
                bind_id: capture.bind_id.clone(),
                snapshot: open.snapshot,
                target: selected,
                otp: capture.prepared.as_ref().ok_or(ChannelError)?.uri.clone(),
            };
            match core.start_web_totp_save(state, &session, operation) {
                Ok(reply) => {
                    self.web_totp.as_mut().expect("checked capture").phase = Phase::Saving;
                    dispatch.session.append(reply);
                    dispatch
                        .session
                        .events
                        .push(crate::Event::WebTotpBindChanged);
                    Ok(())
                }
                Err(_) => self.web_fail(
                    identity,
                    state,
                    &mut dispatch,
                    &id,
                    WebTotpBindError::SaveFailed,
                ),
            }
        })?;
        Ok(dispatch)
    }

    pub(crate) fn cancel_web(
        &mut self,
        core: &Core,
        bind_id: &str,
        identity: &Identity,
    ) -> Result<Dispatch, ChannelError> {
        let mut dispatch = Dispatch::default();
        let Some(capture) = self.web_totp.take_if(|c| c.bind_id == bind_id) else {
            return Ok(dispatch);
        };
        // A claimed atomic write may still finish. Removing the live bind only
        // suppresses its return channel; it does not promise to undo that write.
        dispatch
            .session
            .events
            .push(crate::Event::WebTotpBindChanged);
        core.with(|state| {
            self.web_reply(
                identity,
                state,
                &mut dispatch,
                &capture.id,
                Response::Error { code: "cancelled" },
                None,
            )
        })?;
        Ok(dispatch)
    }

    pub(crate) fn web_deadline(&self) -> Option<u64> {
        self.web_totp.as_ref().and_then(|c| match &c.phase {
            Phase::Uploading(u) => Some(u.deadline().min(c.lifetime.wall_end)),
            Phase::Completed { .. } | Phase::Failed(_) => None,
            _ => Some(c.lifetime.wall_end),
        })
    }
    pub(super) fn expire_web(&mut self, state: &State, now: u64) {
        if let Some(capture) = &mut self.web_totp {
            let expired_upload = matches!(&capture.phase, Phase::Uploading(u) if u.expired(now));
            if expired_upload {
                capture.fail(WebTotpBindError::Timeout);
            }
            let terminal = matches!(capture.phase, Phase::Completed { .. } | Phase::Failed(_));
            if terminal && !capture.lifetime.valid(now) {
                capture
                    .revocation
                    .store(false, std::sync::atomic::Ordering::Release);
            }
            if (!terminal && !capture.lifetime.valid(now))
                || capture.epoch != state.epoch
                || state
                    .access
                    .target
                    .as_ref()
                    .map(|target| target.id.as_str())
                    != Some(capture.library.as_str())
                || (terminal
                    && state
                        .unlocked
                        .as_ref()
                        .is_none_or(|open| now >= open.lock_at_ms))
                || (!matches!(capture.phase, Phase::Failed(_))
                    && capture.snapshot.is_some()
                    && state.unlocked.as_ref().map(|u| u.snapshot) != capture.snapshot)
            {
                self.web_totp = None;
            }
        }
    }
}

impl Connection {
    pub(crate) fn finish_web_save(
        &mut self,
        identity: &Identity,
        core: &Core,
        verified: &crate::session::save::VerifiedWebTotpSave,
        now: u64,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        self.cancel_pending_copy(core);
        self.requests.clear();
        let mut dispatch = Dispatch::default();
        core.with(|state| {
            let capture = self
                .web_totp
                .as_mut()
                .filter(|c| c.bind_id == verified.bind_id && matches!(c.phase, Phase::Saving))
                .ok_or(ChannelError)?;
            let open = state.unlocked.as_ref().ok_or(ChannelError)?;
            if self.channel.capabilities() & 16 == 0
                || state.epoch != verified.epoch
                || capture.epoch != verified.epoch
                || capture.snapshot != Some(verified.old_snapshot)
                || open.snapshot != verified.new_snapshot
                || capture.library != verified.library
                || state.access.target.as_ref().map(|t| t.id.as_str())
                    != Some(verified.library.as_str())
            {
                return Err(ChannelError);
            }
            capture.snapshot = Some(verified.new_snapshot);
            eligible(state, capture, now, true).map_err(|_| ChannelError)?;
            let entry = open.database.entry(verified.entry_id).ok_or(ChannelError)?;
            if crate::session::workspace::trash_groups(&open.database)
                .contains(&entry.parent().id())
            {
                return Err(ChannelError);
            }
            // Recompute from the authenticated read model, never the prepared URI.
            let uri = entry.fields.get("otp").ok_or(ChannelError)?;
            let code = crate::totp::code_at(
                uri.get().as_str(),
                now.try_into().map_err(|_| ChannelError)?,
            )
            .ok_or(ChannelError)?;
            let lifetime = capture.lifetime.for_release(
                now,
                code.valid_until_ms.try_into().map_err(|_| ChannelError)?,
            );
            let id = capture.id.clone();
            capture.phase = Phase::Completed {
                entry: verified.entry_ref.clone(),
                group: verified.group_ref.clone(),
                filled: None,
            };
            capture.prepared = None;
            let invalidate = serde_json::to_vec(
                &serde_json::json!({"type":"invalidate", "preserveRequestId":id}),
            )
            .map_err(|_| ChannelError)?;
            dispatch
                .outbound
                .push(self.channel.send(&invalidate, identity)?);
            self.web_reply(
                identity,
                state,
                &mut dispatch,
                &id,
                Response::WebTotpReleased {
                    fields: TotpField { totp: &code.code },
                },
                Some(lifetime),
            )?;
            dispatch
                .session
                .events
                .push(crate::Event::WebTotpBindChanged);
            Ok(())
        })?;
        Ok(dispatch)
    }

    pub(crate) fn recover_web_save(
        &mut self,
        identity: &Identity,
        core: &Core,
        verified: &crate::session::save::VerifiedWebTotpSave,
        now: u64,
    ) -> bool {
        if self.require_paired(identity).is_err() {
            return false;
        }
        core.with(|state| {
            let Some(open) = state.unlocked.as_ref() else {
                return false;
            };
            let Some(capture) = self.web_totp.as_mut().filter(|capture| {
                capture.bind_id == verified.bind_id
                    && matches!(
                        capture.phase,
                        Phase::Failed(WebTotpBindError::ReadbackUncertain)
                    )
            }) else {
                return false;
            };
            if state.access.stopped
                || now >= open.lock_at_ms
                || state.epoch != verified.epoch
                || capture.epoch != verified.epoch
                || capture.library != verified.library
                || state
                    .access
                    .target
                    .as_ref()
                    .map(|target| target.id.as_str())
                    != Some(verified.library.as_str())
                || capture.snapshot != Some(verified.old_snapshot)
                || open.snapshot != verified.new_snapshot
            {
                return false;
            }
            // Recovery settles only safe metadata. It never recreates the
            // browser request or its release authorization.
            capture.snapshot = Some(verified.new_snapshot);
            capture.prepared = None;
            capture
                .revocation
                .store(false, std::sync::atomic::Ordering::Release);
            capture.phase = Phase::Completed {
                entry: verified.entry_ref.clone(),
                group: verified.group_ref.clone(),
                filled: Some(false),
            };
            true
        })
    }

    pub(crate) fn fail_web_save(
        &mut self,
        identity: &Identity,
        core: &Core,
        bind_id: &str,
        code: &'static str,
        now: u64,
    ) -> Result<Dispatch, ChannelError> {
        let mut dispatch = Dispatch::default();
        self.require_paired(identity)?;
        let settled = core.with(|state| {
            let Some(open) = state.unlocked.as_ref() else {
                return false;
            };
            let Some(capture) = self.web_totp.as_mut().filter(|capture| {
                capture.bind_id == bind_id
                    && matches!(
                        capture.phase,
                        Phase::Failed(WebTotpBindError::ReadbackUncertain)
                    )
            }) else {
                return false;
            };
            if state.access.stopped
                || now >= open.lock_at_ms
                || state.epoch != capture.epoch
                || state
                    .access
                    .target
                    .as_ref()
                    .map(|target| target.id.as_str())
                    != Some(capture.library.as_str())
                || capture.snapshot != Some(open.snapshot)
            {
                return false;
            }
            capture.fail(WebTotpBindError::from_code(code));
            true
        });
        if settled {
            dispatch
                .session
                .events
                .push(crate::Event::WebTotpBindChanged);
            return Ok(dispatch);
        }
        let Some(id) = self
            .web_totp
            .as_ref()
            .filter(|c| c.bind_id == bind_id && matches!(c.phase, Phase::Saving))
            .map(|c| c.id.clone())
        else {
            return Ok(dispatch);
        };
        core.with(|state| {
            self.web_fail(
                identity,
                state,
                &mut dispatch,
                &id,
                WebTotpBindError::from_code(code),
            )
        })?;
        Ok(dispatch)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Barrier, mpsc};
    #[test]
    fn decoder_completion_time_revokes_idle_and_request_expired_candidates() {
        for expire_request in [false, true] {
            let core = crate::session::tests::unlocked(100);
            core.configure(1000, 1000);
            core.activity(100);
            let identity = Identity::generate().expect("synthetic identity");
            let mut connection = Connection::new(&identity).expect("synthetic connection");
            let (epoch, snapshot, library, lock_at) = core.with(|s| {
                let open = s.unlocked.as_ref().unwrap();
                (
                    s.epoch,
                    open.snapshot,
                    s.access.target.as_ref().unwrap().id.clone(),
                    open.lock_at_ms,
                )
            });
            let context = serde_json::from_value(serde_json::json!({"tabId":1,"frameId":0,"documentId":"synthetic","topDocumentId":"synthetic","topOrigin":"https://example.invalid","frameOrigin":"https://example.invalid"})).unwrap();
            connection.web_totp = Some(Capture {
                id: base64::Engine::encode(
                    &base64::engine::general_purpose::URL_SAFE_NO_PAD,
                    [5u8; 16],
                ),
                bind_id: "synthetic-time-bind".into(),
                context,
                page_url: "https://example.invalid/totp".into(),
                epoch,
                snapshot: Some(snapshot),
                library,
                lifetime: Lifetime::new(100),
                phase: Phase::Decoding,
                prepared: None,
                issuer: None,
                account: String::new(),
                digits: 6,
                period: 30,
                revocation: std::sync::Arc::new(std::sync::atomic::AtomicBool::new(true)),
            });
            let finish = if expire_request { 60_100 } else { lock_at };
            let mut dispatch = Dispatch::default();
            let _autofill = core.autofill.lock().unwrap();
            let _result = connection.decode_web_capture_at(
                Zeroizing::new(vec![1]),
                &identity,
                &core,
                (100, &mut dispatch),
                |_| {
                    Ok(crate::totp::qr::DecodedTotp {
                        uri: Zeroizing::new(
                            "otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP".into(),
                        ),
                        issuer: None,
                        account: "Synthetic".into(),
                        digits: 6,
                        period: 30,
                    })
                },
                |_| finish,
            );
            let capture = connection.web_totp.as_ref().unwrap();
            let expected = if expire_request {
                WebTotpBindError::Timeout
            } else {
                WebTotpBindError::Denied
            };
            assert!(
                matches!(&capture.phase, Phase::Failed(error) if *error == expected)
                    && capture.prepared.is_none(),
                "decoder must revoke candidates at its completion time"
            );
            assert!(
                !dispatch.activate_window && dispatch.outbound.is_empty(),
                "decoder crossing a time boundary cannot publish pending or activate the window"
            );
        }
    }

    #[test]
    fn decoder_releases_state_lock_and_lock_revokes_its_candidate() {
        let core = crate::session::tests::unlocked(100);
        let identity = Identity::generate().expect("synthetic identity");
        let mut connection = Connection::new(&identity).expect("synthetic connection");
        let (epoch, snapshot, library) = core.with(|s| {
            (
                s.epoch,
                s.unlocked.as_ref().unwrap().snapshot,
                s.access.target.as_ref().unwrap().id.clone(),
            )
        });
        let context = serde_json::from_value(serde_json::json!({"tabId":1,"frameId":0,"documentId":"synthetic","topDocumentId":"synthetic","topOrigin":"https://example.invalid","frameOrigin":"https://example.invalid"})).unwrap();
        connection.web_totp = Some(Capture {
            id: base64::Engine::encode(
                &base64::engine::general_purpose::URL_SAFE_NO_PAD,
                [3u8; 16],
            ),
            bind_id: "synthetic-bind".into(),
            context,
            page_url: "https://example.invalid/totp".into(),
            epoch,
            snapshot: Some(snapshot),
            library,
            lifetime: Lifetime::new(100),
            phase: Phase::Decoding,
            prepared: None,
            issuer: None,
            account: String::new(),
            digits: 6,
            period: 30,
            revocation: std::sync::Arc::new(std::sync::atomic::AtomicBool::new(true)),
        });
        let entered = Barrier::new(2);
        let (locked_tx, locked_rx) = mpsc::channel();
        let mut dispatch = Dispatch::default();
        std::thread::scope(|scope| {
            scope.spawn(|| {
                entered.wait();
                // Exercise the same state transition as Core::lock, without
                // waiting for its post-state autofill reconciliation to return.
                core.with(|state| {
                    core.lock_state(state, &mut Reply::default(), LockReason::Manual);
                });
                locked_tx.send(core.with(|state| state.epoch)).unwrap();
            });
            let _autofill = core.autofill.lock().unwrap();
            let result = connection.decode_web_capture(
                Zeroizing::new(vec![1]),
                &identity,
                &core,
                100,
                &mut dispatch,
                |_| {
                    entered.wait();
                    let locked_epoch = locked_rx
                        .recv()
                        .expect("state transition completes during decoder");
                    assert!(
                        locked_epoch != epoch,
                        "state mutex is available while decoding"
                    );
                    Ok(crate::totp::qr::DecodedTotp {
                        uri: Zeroizing::new(
                            "otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP".into(),
                        ),
                        issuer: None,
                        account: "Synthetic".into(),
                        digits: 6,
                        period: 30,
                    })
                },
            );
            assert!(
                result.is_err(),
                "revoked result cannot create an authorized packet"
            );
        });
        let capture = connection.web_totp.as_ref().unwrap();
        assert!(
            matches!(capture.phase, Phase::Failed(WebTotpBindError::Denied))
                && capture.prepared.is_none(),
            "lock discards the decoded configuration"
        );
        assert!(
            !dispatch.activate_window && dispatch.outbound.is_empty(),
            "lock prevents pending notification and window activation"
        );
    }
}
