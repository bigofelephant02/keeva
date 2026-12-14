use super::*;
use crate::WebTotpBindError;
use crate::autofill::web_totp::{self, Phase, Upload};

impl Connection {
    pub(crate) fn finish_web_decode(
        &mut self,
        job: &crate::autofill::PendingWebDecode,
        identity: &Identity,
        core: &Core,
        decoded: Result<crate::totp::qr::DecodedTotp, crate::totp::qr::DecodeError>,
        now: u64,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        let mut dispatch = Dispatch::default();
        core.with(|state| {
            let Some(capture) = self.web_totp.as_ref().filter(|capture| {
                capture.id == job.request_id
                    && capture.bind_id == job.bind_id
                    && matches!(capture.phase, Phase::Decoding)
            }) else {
                return Ok(());
            };
            if let Err(error) = eligible(state, capture, now, false) {
                return self.web_fail(identity, state, &mut dispatch, &job.request_id, error);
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
                    let lifetime = capture.lifetime.clone();
                    dispatch.activate_window = true;
                    dispatch
                        .session
                        .events
                        .push(crate::Event::WebTotpBindChanged);
                    self.web_reply(
                        identity,
                        state,
                        &mut dispatch,
                        &job.request_id,
                        Response::WebTotpPending,
                        Some(lifetime),
                    )
                }
                Err(error) => self.web_fail(
                    identity,
                    state,
                    &mut dispatch,
                    &job.request_id,
                    web_totp::decode_error(error),
                ),
            }
        })?;
        Ok(dispatch)
    }

    pub(in crate::session::autofill_connection) fn resume_web(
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
        let upload = Upload::begin(*total, *chunks, mime, now, Arc::clone(&self.clock))
            .map_err(|_| ChannelError)?;
        capture.phase = Phase::Uploading(upload);
        if let Err(error) = eligible(state, capture, now, false) {
            return self.web_fail(identity, state, dispatch, &id, error);
        }
        let lifetime = capture.lifetime.clone();
        self.web_reply(
            identity,
            state,
            dispatch,
            &id,
            Response::WebTotpReady,
            Some(lifetime),
        )
    }
}
