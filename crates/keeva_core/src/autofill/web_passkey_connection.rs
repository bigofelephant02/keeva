//! Browser passkeys on an authenticated connection. Reuses the platform-neutral passkey engine.
use super::*;
use crate::autofill::passkey_session::{
    PasskeyAssertQueryResult, PasskeyAssertSignOutcome, PasskeyCreateConfirm, PasskeyCreatePreview,
    PasskeyRequestContext, PasskeySessionError, PasskeySessionState,
};
use crate::autofill::requests::{BoundedPacket, Context, UnlockLease, valid_id};
use crate::autofill::web_passkey::{WebPasskeyCreatePhase, WebPasskeyCreateView};
use crate::passkey::{
    crypto::resolve_caller_origin, parse_assert_options, parse_create_options, read_summary,
};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};
use zeroize::Zeroizing;

const MAX_FLOWS: usize = 8;

#[derive(Deserialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
enum Input {
    PasskeyAssertQuery {
        request_id: String,
        context: Context,
        request_json: String,
    },
    PasskeyAssertSign {
        request_id: String,
        context: Context,
        entry_token: String,
    },
    PasskeyCreateBegin {
        request_id: String,
        context: Context,
        request_json: String,
    },
    PasskeyUnlock {
        request_id: String,
        context: Context,
    },
    Cancel {
        request_id: String,
    },
}
impl Input {
    fn id(&self) -> &str {
        match self {
            Self::PasskeyAssertQuery { request_id, .. }
            | Self::PasskeyAssertSign { request_id, .. }
            | Self::PasskeyCreateBegin { request_id, .. }
            | Self::PasskeyUnlock { request_id, .. }
            | Self::Cancel { request_id } => request_id,
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Candidate {
    entry_token: String,
    entry_title: String,
    username: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    user_display_name: Option<String>,
}
#[derive(Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum Response<'a> {
    Locked,
    PasskeyCandidates {
        rp_id: String,
        origin: String,
        items: Vec<Candidate>,
    },
    PasskeySigned {
        response_json: &'a str,
    },
    PasskeyCreatePending,
    PasskeyCreated {
        response_json: &'a str,
    },
    Error {
        code: &'static str,
    },
}
#[derive(Serialize)]
struct Envelope<'a> {
    #[serde(rename = "requestId")]
    request_id: &'a str,
    #[serde(flatten)]
    response: Response<'a>,
}

fn code(error: PasskeySessionError) -> &'static str {
    match error {
        PasskeySessionError::Locked => "locked",
        PasskeySessionError::InvalidRequest => "invalidRequest",
        PasskeySessionError::UnsupportedAlgorithm => "unsupportedAlgorithm",
        PasskeySessionError::InvalidOrigin => "invalidOrigin",
        PasskeySessionError::RpIdMismatch => "rpIdMismatch",
        PasskeySessionError::ExcludedCredential => "excludedCredential",
        PasskeySessionError::NoMatchingCredential => "noMatchingCredential",
        PasskeySessionError::InvalidToken => "invalidToken",
        PasskeySessionError::Expired => "expired",
        PasskeySessionError::OverwriteConfirmationRequired => "overwriteConfirmationRequired",
        PasskeySessionError::ReadOnly => "readOnly",
        PasskeySessionError::OfflineCache => "offlineCache",
        PasskeySessionError::DraftActive => "draftActive",
        PasskeySessionError::SaveBlocked => "saveBlocked",
        PasskeySessionError::Busy => "busy",
        PasskeySessionError::SaveFailed => "saveFailed",
        PasskeySessionError::ReadbackUncertain => "readbackUncertain",
        PasskeySessionError::Unavailable => "unavailable",
    }
}

struct Flow {
    context: Context,
    epoch: u64,
    snapshot: Option<Token>,
    library: String,
    lifetime: Lifetime,
    revocation: Arc<AtomicBool>,
    lease: Option<Arc<UnlockLease>>,
    create: bool,
    request: Option<Zeroizing<String>>,
    sessions: PasskeySessionState,
    preview: Option<PasskeyCreatePreview>,
    phase: WebPasskeyCreatePhase,
}
impl Drop for Flow {
    fn drop(&mut self) {
        self.revocation.store(false, Ordering::Release);
    }
}
impl Flow {
    fn live(&self, state: &State, now: u64) -> bool {
        self.lifetime.valid(now)
            && self.epoch == state.epoch
            && !state.access.stopped
            && state.access.target.as_ref().map(|t| t.id.as_str()) == Some(self.library.as_str())
            && match (&state.unlocked, self.snapshot) {
                (Some(open), Some(snapshot)) => open.snapshot == snapshot && now < open.lock_at_ms,
                (Some(open), None) => now < open.lock_at_ms,
                (None, None) => true,
                _ => false,
            }
    }
    fn pending_create(&self) -> bool {
        self.create
            && matches!(
                self.phase,
                WebPasskeyCreatePhase::PendingConfirm | WebPasskeyCreatePhase::Saving
            )
    }
    fn fail(&mut self, error: PasskeySessionError) {
        self.sessions.clear();
        self.request = None;
        self.lease = None;
        self.revocation.store(false, Ordering::Release);
        self.phase = if error == PasskeySessionError::ReadbackUncertain {
            WebPasskeyCreatePhase::ReadbackUncertain
        } else {
            WebPasskeyCreatePhase::Failed { error }
        };
    }
}
#[derive(Default)]
pub(super) struct WebPasskeyConnectionState {
    flows: BTreeMap<String, Flow>,
}

impl Connection {
    fn passkey_reply(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        id: &str,
        response: Response<'_>,
        guarded: bool,
    ) -> Result<(), ChannelError> {
        // Reserve the complete transport budget so plaintext never reallocates secret copies.
        let mut packet = BoundedPacket::with_capacity(crate::autofill::requests::MAX_PLAINTEXT);
        serde_json::to_writer(
            &mut packet,
            &Envelope {
                request_id: id,
                response,
            },
        )
        .map_err(|_| ChannelError)?;
        let bytes = packet.into_inner();
        if guarded {
            let flow = self.web_passkey.flows.get(id).ok_or(ChannelError)?;
            let mut guard = SendGuard::capture(state, flow.lifetime.clone())?;
            guard.web_revocation = Some(Arc::downgrade(&flow.revocation));
            dispatch.guard = Some(guard);
        }
        dispatch.outbound.push(self.channel.send(&bytes, identity)?);
        Ok(())
    }

    pub(super) fn receive_passkey(
        &mut self,
        bytes: &[u8],
        identity: &Identity,
        core: &Core,
        now: u64,
        dispatch: &mut Dispatch,
    ) -> Result<bool, ChannelError> {
        #[derive(Deserialize)]
        struct Header {
            #[serde(rename = "type")]
            kind: String,
            #[serde(rename = "requestId")]
            request_id: Option<String>,
        }
        let Ok(header) = serde_json::from_slice::<Header>(bytes) else {
            return Ok(false);
        };
        let is_passkey = matches!(
            header.kind.as_str(),
            "passkeyAssertQuery" | "passkeyAssertSign" | "passkeyCreateBegin" | "passkeyUnlock"
        ) || (header.kind == "cancel"
            && header
                .request_id
                .as_ref()
                .is_some_and(|id| self.web_passkey.flows.contains_key(id)));
        if !is_passkey {
            return Ok(false);
        }
        let input = serde_json::from_slice::<Input>(bytes).map_err(|_| ChannelError)?;
        if !valid_id(input.id()) {
            return Err(ChannelError);
        }
        self.require_paired(identity)?;
        core.with(|state| {
            self.expire_passkeys(state, now);
            if self.channel.capabilities() & 32 == 0 {
                return self.passkey_reply(
                    identity,
                    state,
                    dispatch,
                    input.id(),
                    Response::Error {
                        code: "unsupported",
                    },
                    false,
                );
            }
            match input {
                Input::PasskeyAssertQuery {
                    request_id,
                    context,
                    request_json,
                } => self.begin_passkey(
                    identity,
                    state,
                    dispatch,
                    &request_id,
                    context,
                    Zeroizing::new(request_json),
                    false,
                    now,
                ),
                Input::PasskeyCreateBegin {
                    request_id,
                    context,
                    request_json,
                } => self.begin_passkey(
                    identity,
                    state,
                    dispatch,
                    &request_id,
                    context,
                    Zeroizing::new(request_json),
                    true,
                    now,
                ),
                Input::PasskeyAssertSign {
                    request_id,
                    context,
                    entry_token,
                } => {
                    let result = self
                        .web_passkey
                        .flows
                        .get_mut(&request_id)
                        .filter(|f| !f.create && f.context == context && f.live(state, now))
                        .ok_or(PasskeySessionError::InvalidToken)
                        .and_then(|f| {
                            f.sessions.sign_assert(
                                &entry_token,
                                None,
                                vault_parts(&state.access, state.unlocked.as_ref(), state.epoch),
                                now,
                            )
                        });
                    match result {
                        Ok(PasskeyAssertSignOutcome::Signed {
                            authentication_response_json,
                        }) => self.passkey_reply(
                            identity,
                            state,
                            dispatch,
                            &request_id,
                            Response::PasskeySigned {
                                response_json: &authentication_response_json,
                            },
                            true,
                        ),
                        Ok(PasskeyAssertSignOutcome::NeedsConfirmation { .. }) => self
                            .passkey_reply(
                                identity,
                                state,
                                dispatch,
                                &request_id,
                                Response::Error {
                                    code: "invalidOrigin",
                                },
                                false,
                            ),
                        Err(error) => self.passkey_reply(
                            identity,
                            state,
                            dispatch,
                            &request_id,
                            Response::Error { code: code(error) },
                            false,
                        ),
                    }
                }
                Input::PasskeyUnlock {
                    request_id,
                    context,
                } => {
                    let flow = self.web_passkey.flows.get_mut(&request_id).filter(|f| {
                        f.context == context
                            && f.request.is_some()
                            && f.snapshot.is_none()
                            && f.live(state, now)
                    });
                    let Some(flow) = flow else {
                        return self.passkey_reply(
                            identity,
                            state,
                            dispatch,
                            &request_id,
                            Response::Error {
                                code: "invalidRequest",
                            },
                            false,
                        );
                    };
                    if flow.lease.is_some() || state.unlocked.is_some() {
                        return self.passkey_reply(
                            identity,
                            state,
                            dispatch,
                            &request_id,
                            Response::Error { code: "busy" },
                            false,
                        );
                    }
                    flow.lease = state
                        .autofill_unlock
                        .claim(flow.epoch, flow.lifetime.clone());
                    if flow.lease.is_none() {
                        return self.passkey_reply(
                            identity,
                            state,
                            dispatch,
                            &request_id,
                            Response::Error { code: "busy" },
                            false,
                        );
                    }
                    dispatch.activate_window = true;
                    Ok(())
                }
                Input::Cancel { request_id } => {
                    if self.web_passkey.flows.remove(&request_id).is_some() {
                        dispatch.session.events.push(crate::Event::AutofillChanged);
                    }
                    Ok(())
                }
            }
        })?;
        Ok(true)
    }

    #[allow(clippy::too_many_arguments)]
    fn begin_passkey(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        id: &str,
        context: Context,
        request: Zeroizing<String>,
        create: bool,
        now: u64,
    ) -> Result<(), ChannelError> {
        let validate = || -> Result<(), PasskeySessionError> {
            if context.frame_id != 0
                || context.top_origin != context.frame_origin
                || context.document_id != context.top_document_id
                || context.target().is_none()
            {
                return Err(PasskeySessionError::InvalidOrigin);
            }
            let caller = resolve_caller_origin(None, Some(&context.frame_origin), None)?;
            if create {
                parse_create_options(&request, &caller)?;
            } else {
                parse_assert_options(&request, &caller)?;
            }
            Ok(())
        };
        if let Err(error) = validate() {
            return self.passkey_reply(
                identity,
                state,
                dispatch,
                id,
                Response::Error { code: code(error) },
                false,
            );
        }
        if self.web_passkey.flows.len() >= MAX_FLOWS
            || self.web_passkey.flows.contains_key(id)
            || (create && self.web_passkey.flows.values().any(Flow::pending_create))
        {
            return self.passkey_reply(
                identity,
                state,
                dispatch,
                id,
                Response::Error { code: "busy" },
                false,
            );
        }
        let (epoch, library, snapshot) =
            match vault_parts(&state.access, state.unlocked.as_ref(), state.epoch) {
                Vault::Open {
                    epoch,
                    library,
                    generation,
                    ..
                } => (epoch, library.to_owned(), Some(generation)),
                Vault::Locked { epoch, library } => (epoch, library.to_owned(), None),
                Vault::Unavailable => {
                    return self.passkey_reply(
                        identity,
                        state,
                        dispatch,
                        id,
                        Response::Error {
                            code: "unavailable",
                        },
                        false,
                    );
                }
            };
        self.web_passkey.flows.insert(
            id.to_owned(),
            Flow {
                context,
                epoch,
                snapshot,
                library,
                lifetime: Lifetime::new(now, Arc::clone(&self.clock)),
                revocation: Arc::new(AtomicBool::new(true)),
                lease: None,
                create,
                request: Some(request),
                sessions: PasskeySessionState::with_clock(Arc::clone(&self.clock)),
                preview: None,
                phase: WebPasskeyCreatePhase::PendingConfirm,
            },
        );
        if snapshot.is_none() {
            return self.passkey_reply(identity, state, dispatch, id, Response::Locked, true);
        }
        self.open_passkey(identity, state, dispatch, id, now)
    }

    fn open_passkey(
        &mut self,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
        id: &str,
        now: u64,
    ) -> Result<(), ChannelError> {
        let flow = self.web_passkey.flows.get_mut(id).ok_or(ChannelError)?;
        let request = flow.request.take().ok_or(ChannelError)?;
        let context = PasskeyRequestContext {
            request_json: request.to_string(),
            client_data_hash: None,
            app_id: None,
            raw_verified_origin: Some(flow.context.frame_origin.clone()),
            apk_cert_sha256: None,
        };
        flow.snapshot = state.unlocked.as_ref().map(|open| open.snapshot);
        flow.lease = None;
        let response = if flow.create {
            let open = state.unlocked.as_ref().ok_or(ChannelError)?;
            let session = open.workspace.clone();
            let block = super::super::passkey::write_block_reason(state, open);
            let vault = vault_parts(&state.access, state.unlocked.as_ref(), state.epoch);
            match flow
                .sessions
                .prepare_create(&context, vault, &session, block, now)
            {
                Ok(preview) => {
                    flow.preview = Some(preview);
                    dispatch.activate_window = true;
                    dispatch.session.events.push(crate::Event::AutofillChanged);
                    Response::PasskeyCreatePending
                }
                Err(error) => {
                    flow.fail(error);
                    Response::Error { code: code(error) }
                }
            }
        } else {
            match flow.sessions.query_assert(
                &context,
                vault_parts(&state.access, state.unlocked.as_ref(), state.epoch),
                now,
            ) {
                PasskeyAssertQueryResult::Candidates {
                    rp_id,
                    origin_label,
                    items,
                    ..
                } => Response::PasskeyCandidates {
                    rp_id,
                    origin: origin_label,
                    items: items
                        .into_iter()
                        .map(|i| Candidate {
                            entry_token: i.token,
                            entry_title: i.entry_title,
                            username: i.username,
                            user_display_name: i.user_display_name,
                        })
                        .collect(),
                },
                PasskeyAssertQueryResult::Error { error } => {
                    flow.fail(error);
                    Response::Error { code: code(error) }
                }
                PasskeyAssertQueryResult::Locked { .. } => return Err(ChannelError),
            }
        };
        let guarded = !matches!(response, Response::Error { .. });
        self.passkey_reply(identity, state, dispatch, id, response, guarded)
    }

    pub(super) fn expire_passkeys(&mut self, state: &State, now: u64) -> bool {
        let before = self.web_passkey.flows.len();
        self.web_passkey
            .flows
            .retain(|_, flow| flow.live(state, now));
        before != self.web_passkey.flows.len()
    }
    pub(crate) fn clear_passkeys(&mut self) {
        self.web_passkey.flows.clear();
    }
    pub(super) fn passkey_deadline(&self) -> Option<u64> {
        self.web_passkey
            .flows
            .values()
            .map(|f| f.lifetime.wall_end)
            .min()
    }
    pub(super) fn resume_passkeys(
        &mut self,
        identity: &Identity,
        state: &mut State,
        now: u64,
        dispatch: &mut Dispatch,
    ) -> Result<(), ChannelError> {
        self.expire_passkeys(state, now);
        let ids: Vec<_> = self
            .web_passkey
            .flows
            .iter()
            .filter(|(_, f)| {
                f.request.is_some() && f.lease.as_ref().is_some_and(|l| l.valid(now, state.epoch))
            })
            .map(|(id, _)| id.clone())
            .collect();
        for id in ids {
            self.open_passkey(identity, state, dispatch, &id, now)?;
        }
        Ok(())
    }

    pub(crate) fn web_passkey_view(&self, core: &Core, now: u64) -> Option<WebPasskeyCreateView> {
        core.with(|state| {
            self.web_passkey
                .flows
                .iter()
                .filter(|(_, flow)| flow.pending_create())
                .chain(
                    self.web_passkey
                        .flows
                        .iter()
                        .filter(|(_, flow)| !flow.pending_create()),
                )
                .find_map(|(id, flow)| {
                    if !flow.live(state, now) {
                        return None;
                    }
                    let p = flow.preview.as_ref()?;
                    let session = state.unlocked.as_ref()?.workspace.clone();
                    let block_reason =
                        super::super::passkey::write_block_reason(state, state.unlocked.as_ref()?)
                            .or(p.block_reason.filter(|reason| {
                                *reason == crate::PasskeyBlockReason::ExcludedCredential
                            }));
                    Some(WebPasskeyCreateView {
                        session_id: p.session_id.clone(),
                        request_id: id.clone(),
                        session,
                        rp_id: p.rp_id.clone(),
                        rp_name: p.rp_name.clone(),
                        origin_label: p.origin_label.clone(),
                        username: p.username.clone(),
                        user_display_name: p.user_display_name.clone(),
                        prefill_title: p.prefill_title.clone(),
                        prefill_username: p.prefill_username.clone(),
                        prefill_url: p.prefill_url.clone(),
                        candidates: p.candidates.clone(),
                        phase: flow.phase.clone(),
                        can_save: matches!(flow.phase, WebPasskeyCreatePhase::PendingConfirm)
                            && block_reason.is_none(),
                        block_reason,
                    })
                })
        })
    }
    pub(crate) fn has_web_passkey(&self) -> bool {
        self.web_passkey
            .flows
            .values()
            .any(|flow| flow.preview.is_some())
    }
    pub(crate) fn owns_web_passkey(&self, session_id: &str) -> bool {
        self.web_passkey.flows.values().any(|f| {
            f.preview
                .as_ref()
                .is_some_and(|p| p.session_id == session_id)
        })
    }
    pub(crate) fn owns_web_passkey_save(&self, session_id: &str) -> bool {
        self.web_passkey.flows.values().any(|f| {
            matches!(f.phase, WebPasskeyCreatePhase::Saving)
                && f.preview
                    .as_ref()
                    .is_some_and(|p| p.session_id == session_id)
        })
    }
    pub(crate) fn confirm_web_passkey(
        &mut self,
        core: &Core,
        confirm: PasskeyCreateConfirm,
        identity: &Identity,
        now: u64,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        let mut dispatch = Dispatch::default();
        core.with(|state| {
            let Some((id, flow)) = self.web_passkey.flows.iter_mut().find(|(_, f)| {
                matches!(f.phase, WebPasskeyCreatePhase::PendingConfirm)
                    && f.preview
                        .as_ref()
                        .is_some_and(|p| p.session_id == confirm.session_id)
            }) else {
                return Ok(());
            };
            let id = id.clone();
            let result = if !flow.live(state, now) {
                Err(PasskeySessionError::Expired)
            } else {
                let mut cs = flow
                    .sessions
                    .remove_create_session(&confirm.session_id)
                    .ok_or(ChannelError)?;
                let result = core.confirm_passkey_create_session(state, &mut cs, &confirm, now);
                flow.sessions
                    .insert_create_session(confirm.session_id.clone(), cs);
                result
            };
            match result {
                Ok(reply) => {
                    flow.phase = WebPasskeyCreatePhase::Saving;
                    dispatch.session.append(reply);
                    dispatch.session.events.push(crate::Event::AutofillChanged);
                    Ok(())
                }
                Err(error) => {
                    if !matches!(
                        error,
                        PasskeySessionError::OverwriteConfirmationRequired
                            | PasskeySessionError::InvalidRequest
                            | PasskeySessionError::Busy
                    ) {
                        flow.fail(error);
                    }
                    dispatch.session.events.push(crate::Event::AutofillChanged);
                    self.passkey_reply(
                        identity,
                        state,
                        &mut dispatch,
                        &id,
                        Response::Error { code: code(error) },
                        false,
                    )
                }
            }
        })?;
        Ok(dispatch)
    }
    pub(crate) fn cancel_web_passkey(
        &mut self,
        core: &Core,
        identity: &Identity,
        session_id: &str,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        let mut dispatch = Dispatch::default();
        if let Some(id) = self
            .web_passkey
            .flows
            .iter()
            .find(|(_, f)| {
                f.preview
                    .as_ref()
                    .is_some_and(|p| p.session_id == session_id)
            })
            .map(|(id, _)| id.clone())
        {
            let flow = self.web_passkey.flows.remove(&id).ok_or(ChannelError)?;
            if flow.pending_create() {
                core.with(|state| {
                    self.passkey_reply(
                        identity,
                        state,
                        &mut dispatch,
                        &id,
                        Response::Error { code: "cancelled" },
                        false,
                    )
                })?;
            }
            dispatch.session.events.push(crate::Event::AutofillChanged);
        }
        Ok(dispatch)
    }

    pub(crate) fn finish_web_passkey_save(
        &mut self,
        identity: &Identity,
        core: &Core,
        verified: &crate::session::save::VerifiedPasskeySave,
        now: u64,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        self.cancel_pending_copy(core);
        self.requests.clear();
        self.clear_web();
        let mut dispatch = Dispatch::default();
        core.with(|state| {
            let Some((id, flow)) = self.web_passkey.flows.iter_mut().find(|(_, f)| {
                matches!(f.phase, WebPasskeyCreatePhase::Saving)
                    && f.preview
                        .as_ref()
                        .is_some_and(|p| p.session_id == verified.session_id)
            }) else {
                return Err(ChannelError);
            };
            let id = id.clone();
            let open = state.unlocked.as_ref().ok_or(ChannelError)?;
            let cs = flow
                .sessions
                .remove_create_session(&verified.session_id)
                .ok_or(ChannelError)?;
            if self.channel.capabilities() & 32 == 0
                || state.access.stopped
                || state.epoch != verified.epoch
                || flow.epoch != verified.epoch
                || flow.snapshot != Some(verified.old_snapshot)
                || open.snapshot != verified.new_snapshot
                || flow.library != verified.library
                || state.access.target.as_ref().map(|t| t.id.as_str())
                    != Some(verified.library.as_str())
                || now >= open.lock_at_ms
                || !flow.lifetime.valid(now)
                || !cs.is_valid(now)
                || cs.epoch != verified.epoch
                || cs.snapshot != verified.old_snapshot
                || cs.library != verified.library
                || cs.pending_entry_id != Some(verified.entry_id)
                || cs.pending_credential_id_b64.as_deref()
                    != Some(verified.credential_id_b64.as_str())
            {
                return Err(ChannelError);
            }
            let entry = open.database.entry(verified.entry_id).ok_or(ChannelError)?;
            if crate::autofill::lookup::is_entry_in_recycle_bin(&open.database, &entry)
                || read_summary(&entry)
                    .is_none_or(|p| p.credential_id != verified.credential_id_b64)
            {
                return Err(ChannelError);
            }
            let response = cs.pending_response_json.ok_or(ChannelError)?;
            flow.snapshot = Some(verified.new_snapshot);
            flow.phase = WebPasskeyCreatePhase::Completed {
                entry: format!("{}/{}", open.workspace, verified.entry_id.uuid()),
                group: entry.parent().id().uuid().to_string(),
            };
            self.web_passkey.flows.retain(|key, _| key == &id);
            let invalidate = serde_json::to_vec(
                &serde_json::json!({"type":"invalidate", "preserveRequestId":id}),
            )
            .map_err(|_| ChannelError)?;
            dispatch
                .outbound
                .push(self.channel.send(&invalidate, identity)?);
            self.passkey_reply(
                identity,
                state,
                &mut dispatch,
                &id,
                Response::PasskeyCreated {
                    response_json: &response,
                },
                true,
            )?;
            dispatch.session.events.push(crate::Event::AutofillChanged);
            Ok(())
        })?;
        Ok(dispatch)
    }
    pub(crate) fn fail_web_passkey_save(
        &mut self,
        identity: &Identity,
        core: &Core,
        session_id: &str,
        error: PasskeySessionError,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        let mut dispatch = Dispatch::default();
        let Some((id, flow)) = self.web_passkey.flows.iter_mut().find(|(_, f)| {
            matches!(f.phase, WebPasskeyCreatePhase::Saving)
                && f.preview
                    .as_ref()
                    .is_some_and(|p| p.session_id == session_id)
        }) else {
            return Ok(dispatch);
        };
        let id = id.clone();
        flow.fail(error);
        core.with(|state| {
            self.passkey_reply(
                identity,
                state,
                &mut dispatch,
                &id,
                Response::Error { code: code(error) },
                false,
            )
        })?;
        dispatch.session.events.push(crate::Event::AutofillChanged);
        Ok(dispatch)
    }
}
