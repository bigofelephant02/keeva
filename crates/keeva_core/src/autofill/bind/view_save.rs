use super::*;
use crate::autofill::OTP_FIELD;
use crate::autofill::lookup::is_entry_in_recycle_bin;
use crate::autofill::matching::{MatchLevel, ParsedWebUrl, Target};
use crate::autofill::web_totp::{Capture, Phase};
use crate::{WebTotpBindConfirm, WebTotpBindError, WebTotpBindTarget};
use keepass::db::{EntryId, fields};

enum ConfirmReject {
    Channel,
    FailBind(WebTotpBindError),
    SoftError(WebTotpBindError),
    SaveValidation(crate::session::save::Error),
}

fn validate_existing_confirm(
    open: &Unlocked,
    target: &Target,
    cross_frame: bool,
    entry_ref_id: &str,
    overwrite_confirmed: bool,
    cross_site_confirmed: bool,
) -> Result<crate::session::save::WebTotpTarget, ConfirmReject> {
    let found = crate::session::workspace::entry_ref(open, entry_ref_id)
        .map_err(|_| ConfirmReject::FailBind(WebTotpBindError::Denied))?;
    let entry_id = found.id();
    let trashed = is_entry_in_recycle_bin(&open.database, &found);
    let raw_url = found
        .fields
        .get(fields::URL)
        .map(|v| v.get().as_str())
        .unwrap_or_default();
    let parsed_url = ParsedWebUrl::parse(raw_url);
    let level = if raw_url.trim().is_empty() {
        Some(MatchLevel::Manual)
    } else {
        parsed_url.as_ref().and_then(|u| target.classify_parsed(u))
    };
    if trashed
        || level.is_none()
        || ((cross_frame || level == Some(MatchLevel::Manual)) && !cross_site_confirmed)
        || (found.fields.contains_key(OTP_FIELD) && !overwrite_confirmed)
    {
        return Err(ConfirmReject::SoftError(WebTotpBindError::Denied));
    }
    Ok(crate::session::save::WebTotpTarget::Existing { entry_id })
}

fn validate_new_login_confirm(
    target: &Target,
    cross_frame: bool,
    cross_site_confirmed: bool,
    title: &str,
    username: &str,
    url: &str,
) -> Result<crate::session::save::WebTotpTarget, ConfirmReject> {
    let level = ParsedWebUrl::parse(url).and_then(|u| target.classify_parsed(&u));
    let issue = if title.trim().is_empty() {
        Some(crate::session::save::Error::TitleRequired)
    } else if title.len() > 1024 || username.len() > 2048 || url.len() > 2048 {
        Some(crate::session::save::Error::Limit)
    } else if title.chars().any(char::is_control)
        || username.chars().any(char::is_control)
        || url.chars().any(char::is_control)
        || level.is_none()
    {
        Some(crate::session::save::Error::Candidate)
    } else {
        None
    };
    if let Some(issue) = issue {
        return Err(ConfirmReject::SaveValidation(issue));
    }
    if (cross_frame || level == Some(MatchLevel::Manual)) && !cross_site_confirmed {
        return Err(ConfirmReject::SoftError(WebTotpBindError::Denied));
    }
    Ok(crate::session::save::WebTotpTarget::NewLogin {
        entry_id: EntryId::from_uuid(uuid::Uuid::new_v4()),
        title: title.trim().to_owned(),
        username: username.to_owned(),
        url: url.to_owned(),
    })
}

fn validate_web_totp_confirm(
    state: &State,
    capture: &Capture,
    confirm: &WebTotpBindConfirm,
    now: u64,
) -> Result<(String, crate::session::save::WebTotpBindOperation), ConfirmReject> {
    eligible(state, capture, now, false).map_err(ConfirmReject::FailBind)?;
    let open = state.unlocked.as_ref().expect("eligible open");
    let target =
        Capture::web_target(&capture.context, &capture.page_url).ok_or(ConfirmReject::Channel)?;
    let cross_frame = capture.context.target().is_none();
    let selected = match &confirm.target {
        WebTotpBindTarget::Existing { entry } => validate_existing_confirm(
            open,
            &target,
            cross_frame,
            entry,
            confirm.overwrite_confirmed,
            confirm.cross_site_confirmed,
        )?,
        WebTotpBindTarget::NewLogin {
            title,
            username,
            url,
        } => validate_new_login_confirm(
            &target,
            cross_frame,
            confirm.cross_site_confirmed,
            title,
            username,
            url,
        )?,
    };
    let prepared = capture.prepared.as_ref().ok_or(ConfirmReject::Channel)?;
    Ok((
        open.workspace.clone(),
        crate::session::save::WebTotpBindOperation {
            bind_id: capture.bind_id.clone(),
            snapshot: open.snapshot,
            target: selected,
            otp: prepared.uri.clone(),
        },
    ))
}

impl Connection {
    pub(crate) fn can_save_web(&self, core: &Core, confirm: &WebTotpBindConfirm, now: u64) -> bool {
        let Some(capture) = self
            .web_totp
            .as_ref()
            .filter(|c| c.bind_id == confirm.bind_id && matches!(c.phase, Phase::PendingConfirm))
        else {
            return false;
        };
        core.with(|state| validate_web_totp_confirm(state, capture, confirm, now).is_ok())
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
        core.with(|state| -> Result<(), ChannelError> {
            let Some(capture) = self.web_totp.as_ref().filter(|c| {
                c.bind_id == confirm.bind_id && matches!(c.phase, Phase::PendingConfirm)
            }) else {
                return Ok(());
            };
            let id = capture.id.clone();
            let (session, operation) =
                match validate_web_totp_confirm(state, capture, &confirm, now) {
                    Ok(validated) => validated,
                    Err(ConfirmReject::Channel) => return Err(ChannelError),
                    Err(ConfirmReject::FailBind(error)) => {
                        return self.web_fail(identity, state, &mut dispatch, &id, error);
                    }
                    Err(ConfirmReject::SoftError(error)) => {
                        return self.web_error(identity, state, &mut dispatch, &id, error);
                    }
                    Err(ConfirmReject::SaveValidation(issue)) => {
                        dispatch.session.events.push(crate::Event::Save(
                            crate::session::save::Event::Failed(issue),
                        ));
                        return Ok(());
                    }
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
        if !capture.busy() {
            return Ok(dispatch);
        }
        core.with(|state| -> Result<(), ChannelError> {
            self.web_error(
                identity,
                state,
                &mut dispatch,
                &capture.id,
                WebTotpBindError::Cancelled,
            )
        })?;
        Ok(dispatch)
    }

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
        core.with(|state| -> Result<(), ChannelError> {
            let (id, code, lifetime) = self.verify_and_complete_save(state, verified, now)?;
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

    fn verify_and_complete_save(
        &mut self,
        state: &mut State,
        verified: &crate::session::save::VerifiedWebTotpSave,
        now: u64,
    ) -> Result<(String, crate::totp::Code, Lifetime), ChannelError> {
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
        if is_entry_in_recycle_bin(&open.database, &entry) {
            return Err(ChannelError);
        }
        // Recompute from the authenticated read model, never the prepared URI.
        let uri = entry.fields.get(OTP_FIELD).ok_or(ChannelError)?;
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
        Ok((id, code, lifetime))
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
        core.with(|state| -> Result<(), ChannelError> {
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
