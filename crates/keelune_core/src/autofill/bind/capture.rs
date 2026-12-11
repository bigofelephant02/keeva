use super::*;
use crate::WebTotpBindError;
use crate::autofill::requests::{Lifetime, nonce};
use crate::autofill::web_totp::{self, Capture, Input, Phase, Upload};
use zeroize::Zeroizing;

impl Connection {
    pub(in crate::session::autofill_connection) fn receive_web(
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
            Err((id, error)) => {
                if !id.is_empty() {
                    core.with(|s| self.web_fail(identity, s, dispatch, &id, error))?;
                }
                return Ok(true);
            }
        };
        let id = input.id().to_owned();
        if self.channel.capabilities() & 16 == 0 {
            core.with(|s| {
                self.web_error(identity, s, dispatch, &id, WebTotpBindError::Unsupported)
            })?;
            return Ok(true);
        }
        // Only this bounded byte buffer crosses the state-lock boundary. The
        // Decoding phase owns no image bytes and can be revoked while decode runs.
        let decode_bytes =
            core.with(|state| self.dispatch_web_input(input, identity, state, dispatch, now))?;
        if let Some(bytes) = decode_bytes {
            let capture = self.web_totp.as_ref().ok_or(ChannelError)?;
            dispatch.decode = Some(crate::autofill::PendingWebDecode {
                connection_id: String::new(),
                serial: 0,
                request_id: capture.id.clone(),
                bind_id: capture.bind_id.clone(),
                bytes,
                started_monotonic_ms: self.clock.monotonic_ms(),
                now,
            });
        }
        Ok(true)
    }

    fn dispatch_web_input(
        &mut self,
        input: Input,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        now: u64,
    ) -> Result<Option<Zeroizing<Vec<u8>>>, ChannelError> {
        match input {
            Input::WebTotpBegin {
                request_id,
                context,
                page_url,
                total_bytes,
                chunk_count,
                mime,
            } => {
                let req = WebBegin {
                    request_id,
                    context,
                    page_url,
                    total_bytes,
                    chunk_count,
                    mime,
                };
                self.receive_web_begin(identity, state, dispatch, now, req)?;
                Ok(None)
            }
            Input::WebTotpChunk {
                request_id,
                index,
                data,
            } => {
                let chunk = WebChunk {
                    request_id,
                    index,
                    data,
                };
                self.receive_web_chunk(identity, state, dispatch, now, chunk)
            }
            Input::Unlock {
                request_id,
                context,
            } => {
                let unlock = WebUnlock {
                    request_id,
                    context,
                };
                self.receive_web_unlock(identity, state, dispatch, now, unlock)?;
                Ok(None)
            }
            Input::Cancel { request_id } => {
                self.receive_web_terminal(
                    identity,
                    state,
                    dispatch,
                    WebTerminal::Cancel { request_id },
                )?;
                Ok(None)
            }
            Input::WebTotpFillResult { request_id, filled } => {
                let term = WebTerminal::FillResult { request_id, filled };
                self.receive_web_terminal(identity, state, dispatch, term)?;
                Ok(None)
            }
        }
    }

    fn receive_web_begin(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        now: u64,
        req: WebBegin,
    ) -> Result<(), ChannelError> {
        if self.web_totp.as_ref().is_some_and(Capture::busy) {
            return self.web_error(
                identity,
                state,
                dispatch,
                &req.request_id,
                WebTotpBindError::Busy,
            );
        }
        if Capture::web_target(&req.context, &req.page_url).is_none() {
            return self.web_error(
                identity,
                state,
                dispatch,
                &req.request_id,
                WebTotpBindError::Denied,
            );
        }
        let upload = match Upload::begin(
            req.total_bytes,
            req.chunk_count,
            &req.mime,
            now,
            Arc::clone(&self.clock),
        ) {
            Ok(upload) => upload,
            Err(error) => {
                return self.web_error(identity, state, dispatch, &req.request_id, error);
            }
        };
        let lifetime = Lifetime::new(now, Arc::clone(&self.clock));
        let Some(StagedBegin {
            epoch,
            snapshot,
            library,
            phase,
            response,
        }) = self.stage_begin_phase(
            identity,
            state,
            dispatch,
            &req.request_id,
            upload,
            req.total_bytes,
            req.chunk_count,
            req.mime,
            &lifetime,
        )?
        else {
            return Ok(());
        };
        let capture = build_capture(
            req.request_id.clone(),
            req.context,
            req.page_url,
            epoch,
            snapshot,
            library,
            lifetime.clone(),
            phase,
        )?;
        if snapshot.is_some()
            && let Err(error) = eligible(state, &capture, now, false)
        {
            return self.web_error(identity, state, dispatch, &req.request_id, error);
        }
        self.web_totp = Some(capture);
        self.web_reply(
            identity,
            state,
            dispatch,
            &req.request_id,
            response,
            Some(lifetime),
        )
    }

    #[allow(clippy::too_many_arguments)]
    fn stage_begin_phase(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        request_id: &str,
        upload: Upload,
        total_bytes: usize,
        chunk_count: u32,
        mime: String,
        lifetime: &Lifetime,
    ) -> Result<Option<StagedBegin>, ChannelError> {
        match vault(state).0 {
            Vault::Open {
                epoch,
                generation,
                library,
                ..
            } => Ok(Some(StagedBegin {
                epoch,
                snapshot: Some(generation),
                library: library.to_owned(),
                phase: Phase::Uploading(upload),
                response: Response::WebTotpAck { next_index: 0 },
            })),
            Vault::Locked { epoch, library } => {
                let library = library.to_owned();
                drop(upload);
                let Some(lease) = state.autofill_unlock.claim(epoch, lifetime.clone()) else {
                    self.web_error(
                        identity,
                        state,
                        dispatch,
                        request_id,
                        WebTotpBindError::Busy,
                    )?;
                    return Ok(None);
                };
                Ok(Some(StagedBegin {
                    epoch,
                    snapshot: None,
                    library,
                    phase: Phase::Locked {
                        lease,
                        activating: false,
                        total: total_bytes,
                        chunks: chunk_count,
                        mime,
                    },
                    response: Response::Locked,
                }))
            }
            Vault::Unavailable => {
                self.web_error(
                    identity,
                    state,
                    dispatch,
                    request_id,
                    WebTotpBindError::Unavailable,
                )?;
                Ok(None)
            }
        }
    }

    fn receive_web_chunk(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        now: u64,
        chunk: WebChunk,
    ) -> Result<Option<Zeroizing<Vec<u8>>>, ChannelError> {
        let WebChunk {
            request_id,
            index,
            data,
        } = chunk;
        let Some(capture) = self.web_totp.as_ref().filter(|c| c.id == request_id) else {
            self.web_error(
                identity,
                state,
                dispatch,
                &request_id,
                WebTotpBindError::Denied,
            )?;
            return Ok(None);
        };
        if let Phase::Failed(error) = &capture.phase {
            let error = error.clone();
            self.web_error(identity, state, dispatch, &request_id, error)?;
            return Ok(None);
        }
        if let Err(error) = eligible(state, capture, now, false) {
            self.web_fail(identity, state, dispatch, &request_id, error)?;
            return Ok(None);
        }
        let capture = self.web_totp.as_mut().expect("checked capture");
        let lifetime = capture.lifetime.clone();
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
                Ok(Some(bytes))
            }
            Ok(None) => {
                self.web_reply(
                    identity,
                    state,
                    dispatch,
                    &request_id,
                    Response::WebTotpAck {
                        next_index: index + 1,
                    },
                    Some(lifetime),
                )?;
                Ok(None)
            }
            Err(error) => {
                self.web_fail(identity, state, dispatch, &request_id, error)?;
                Ok(None)
            }
        }
    }

    fn receive_web_unlock(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        now: u64,
        unlock: WebUnlock,
    ) -> Result<(), ChannelError> {
        let WebUnlock {
            request_id,
            context,
        } = unlock;
        let Some(capture) = self
            .web_totp
            .as_mut()
            .filter(|c| c.id == request_id && c.context == context)
        else {
            return self.web_error(
                identity,
                state,
                dispatch,
                &request_id,
                WebTotpBindError::Denied,
            );
        };
        let Phase::Locked {
            lease, activating, ..
        } = &mut capture.phase
        else {
            return self.web_error(
                identity,
                state,
                dispatch,
                &request_id,
                WebTotpBindError::Denied,
            );
        };
        if *activating || !lease.valid(now, state.epoch) {
            return self.web_fail(
                identity,
                state,
                dispatch,
                &request_id,
                WebTotpBindError::Denied,
            );
        }
        *activating = true;
        dispatch.activate_window = true;
        self.resume_web(identity, state, now, dispatch)
    }

    fn receive_web_terminal(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        terminal: WebTerminal,
    ) -> Result<(), ChannelError> {
        match terminal {
            WebTerminal::Cancel { request_id } => {
                if self.web_totp.as_ref().is_some_and(|c| c.id == request_id) {
                    self.web_totp = None;
                    dispatch
                        .session
                        .events
                        .push(crate::Event::WebTotpBindChanged);
                }
                self.web_error(
                    identity,
                    state,
                    dispatch,
                    &request_id,
                    WebTotpBindError::Cancelled,
                )
            }
            WebTerminal::FillResult { request_id, filled } => {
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
                Ok(())
            }
        }
    }
}

struct StagedBegin {
    epoch: u64,
    snapshot: Option<u64>,
    library: String,
    phase: Phase,
    response: Response<'static>,
}

#[allow(clippy::too_many_arguments)]
fn build_capture(
    id: String,
    context: crate::autofill::requests::Context,
    page_url: String,
    epoch: u64,
    snapshot: Option<u64>,
    library: String,
    lifetime: Lifetime,
    phase: Phase,
) -> Result<Capture, ChannelError> {
    let Some(bind_id) = nonce() else {
        return Err(ChannelError);
    };
    Ok(Capture {
        id,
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
        revocation: std::sync::Arc::new(std::sync::atomic::AtomicBool::new(true)),
    })
}
