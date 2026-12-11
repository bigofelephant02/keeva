//! Browser TOTP capture and main-window confirmation.
use super::*;
use crate::WebTotpBindError;
use crate::autofill::requests::Lifetime;
use crate::autofill::web_totp::{Capture, Phase};
use serde::Serialize;
use zeroize::Zeroizing;

#[path = "bind/capture.rs"]
mod capture;
#[path = "bind/decode.rs"]
mod decode;
#[cfg(test)]
#[path = "bind/tests.rs"]
mod tests;
#[path = "bind/view.rs"]
mod view;
#[path = "bind/view_save.rs"]
mod view_save;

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

struct WebBegin {
    request_id: String,
    context: crate::autofill::requests::Context,
    page_url: String,
    total_bytes: usize,
    chunk_count: u32,
    mime: String,
}

struct WebChunk {
    request_id: String,
    index: u32,
    data: Zeroizing<String>,
}

struct WebUnlock {
    request_id: String,
    context: crate::autofill::requests::Context,
}

enum WebTerminal {
    Cancel { request_id: String },
    FillResult { request_id: String, filled: bool },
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

fn estimate_bind_capacity(id: &str, response: &Response<'_>) -> usize {
    let base = 64usize.saturating_add(id.len().saturating_mul(6));
    let extra = match response {
        Response::Locked | Response::WebTotpReady | Response::WebTotpPending => 0,
        Response::WebTotpAck { .. } => 32,
        Response::WebTotpReleased { fields } => {
            48usize.saturating_add(fields.totp.len().saturating_mul(6))
        }
        Response::Error { code } => 24usize.saturating_add(code.len().saturating_mul(6)),
    };
    base.saturating_add(extra)
        .min(crate::autofill::requests::MAX_PLAINTEXT)
}

fn encode_web_envelope(
    id: &str,
    response: Response<'_>,
) -> Result<Zeroizing<Vec<u8>>, ChannelError> {
    let mut packet = crate::autofill::requests::BoundedPacket::with_capacity(
        estimate_bind_capacity(id, &response),
    );
    serde_json::to_writer(
        &mut packet,
        &Envelope {
            request_id: id,
            response,
        },
    )
    .map_err(|_| ChannelError)?;
    Ok(packet.into_inner())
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
        let bytes = encode_web_envelope(id, response)?;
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

    fn web_error(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        id: &str,
        error: WebTotpBindError,
    ) -> Result<(), ChannelError> {
        self.web_reply(
            identity,
            state,
            dispatch,
            id,
            Response::Error { code: error.code() },
            None,
        )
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
        self.web_error(identity, state, dispatch, id, error)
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
