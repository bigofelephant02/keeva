//! Bind one authenticated native connection to the current committed vault.
//! The session lock covers snapshot validation, field selection and encryption.

use super::{AccessPhase, AccessState, Core, Reply, State, Unlocked};
use crate::autofill::{
    appearance,
    channel::{Channel, ChannelError, ChannelStep, Identity, PairingPrompt},
    requests::{Action, Lifetime, Requests, UnlockSlot, Vault},
};
use crate::{ClipboardField, ClipboardSource, LockReason, Token};
use std::sync::Arc;
#[path = "bind.rs"]
mod bind;
use crate::autofill::web_totp::Capture;
#[path = "web_passkey_connection.rs"]
mod web_passkey;

#[derive(Default)]
pub struct Dispatch {
    /// Native-message bodies, in order. The bridge only frames these bytes.
    pub outbound: Vec<Vec<u8>>,
    pub(crate) guard: Option<SendGuard>,
    pub pairing: Option<PairingPrompt>,
    /// Under exclusive writer ownership, check `Identity::is_successor_of` against
    /// the committed identity before writing. Hold ownership until the receipt.
    /// After a successful write publish the proposal and call `finish_pairing`.
    pub persist: Option<Identity>,
    pub activate_window: bool,
    /// Execute through the existing session effect loop (including claim/report).
    pub session: Reply,
    pub(crate) decode: Option<crate::autofill::PendingWebDecode>,
}

/// Authorization captured alongside the encrypted response, under the session lock.
#[derive(Clone)]
pub(crate) struct SendGuard {
    epoch: u64,
    library: String,
    generation: Option<Token>,
    lifetime: Lifetime,
    web_revocation: Option<std::sync::Weak<std::sync::atomic::AtomicBool>>,
}

impl SendGuard {
    fn capture(state: &mut State, lifetime: Lifetime) -> Result<Self, ChannelError> {
        let (epoch, library, generation) = match vault(state).0 {
            Vault::Open {
                epoch,
                library,
                generation,
                ..
            } => (epoch, library, Some(generation)),
            Vault::Locked { epoch, library } => (epoch, library, None),
            Vault::Unavailable => return Err(ChannelError),
        };
        Ok(Self {
            epoch,
            library: library.to_owned(),
            generation,
            lifetime,
            web_revocation: None,
        })
    }

    pub(crate) fn valid(&self, core: &Core, now: u64) -> bool {
        if self.web_revocation.as_ref().is_some_and(|lease| {
            lease
                .upgrade()
                .is_none_or(|live| !live.load(std::sync::atomic::Ordering::Acquire))
        }) {
            return false;
        }
        core.with(|state| {
            if !self.lifetime.valid(now)
                || state
                    .unlocked
                    .as_ref()
                    .is_some_and(|open| now >= open.lock_at_ms)
            {
                return false;
            }
            match vault(state).0 {
                Vault::Open {
                    epoch,
                    library,
                    generation,
                    ..
                } => {
                    self.epoch == epoch
                        && self.library == library
                        && self.generation == Some(generation)
                }
                Vault::Locked { epoch, library } => {
                    self.epoch == epoch && self.library == library && self.generation.is_none()
                }
                Vault::Unavailable => false,
            }
        })
    }
}

pub struct Connection {
    channel: Channel,
    requests: Requests,
    clock: Arc<dyn crate::Clock>,
    pending_copy: Option<(Token, String)>,
    last_appearance: Option<Vec<u8>>,
    web_totp: Option<Capture>,
    web_passkey: web_passkey::WebPasskeyConnectionState,
}

fn vault_from<'a>(
    phase: AccessPhase,
    access: &'a AccessState,
    unlocked: Option<&'a Unlocked>,
    epoch: u64,
) -> Vault<'a> {
    let target = access.target.as_ref().filter(|_| !access.stopped);
    match (phase, target, unlocked) {
        (AccessPhase::Unlocked, Some(target), Some(open)) => Vault::Open {
            epoch,
            generation: open.snapshot,
            library: &target.id,
            database: &open.database,
        },
        (AccessPhase::Locked | AccessPhase::Unlocking, Some(target), None) => Vault::Locked {
            epoch,
            library: &target.id,
        },
        _ => Vault::Unavailable,
    }
}

pub(super) fn vault_parts<'a>(
    access: &'a AccessState,
    unlocked: Option<&'a Unlocked>,
    epoch: u64,
) -> Vault<'a> {
    let phase = if unlocked.is_some() {
        AccessPhase::Unlocked
    } else if access.target.is_some() {
        AccessPhase::Locked
    } else {
        AccessPhase::Welcome
    };
    vault_from(phase, access, unlocked, epoch)
}

pub(super) fn vault(state: &mut State) -> (Vault<'_>, &mut UnlockSlot) {
    let phase = state.phase();
    let vault = vault_from(phase, &state.access, state.unlocked.as_ref(), state.epoch);
    (vault, &mut state.autofill_unlock)
}

impl Connection {
    pub fn new(identity: &Identity, clock: Arc<dyn crate::Clock>) -> Result<Self, ChannelError> {
        Ok(Self {
            channel: Channel::new(identity, Arc::clone(&clock))?,
            requests: Requests::with_clock(Arc::clone(&clock)),
            clock,
            pending_copy: None,
            last_appearance: None,
            web_totp: None,
            web_passkey: web_passkey::WebPasskeyConnectionState::default(),
        })
    }

    pub fn expired(&self) -> bool {
        self.channel.expired()
    }

    pub fn authorized_client(&self, identity: &Identity) -> Option<String> {
        self.channel.authorized_client(identity)
    }

    pub fn receive(
        &mut self,
        packet: &[u8],
        identity: &Identity,
        core: &Core,
        now_ms: u64,
    ) -> Result<Dispatch, ChannelError> {
        let step = self.channel.receive(packet, identity)?;
        let mut dispatch = Dispatch {
            outbound: step.outbound,
            pairing: step.prompt,
            persist: step.persist,
            ..Dispatch::default()
        };
        if step.ready {
            dispatch
                .outbound
                .extend(self.settings_changed(identity, core)?);
        }
        if let Some(request) = step.request {
            self.require_paired(identity)?;
            if self.receive_passkey(&request, identity, core, now_ms, &mut dispatch)? {
                return Ok(dispatch);
            }
            if self.receive_web(&request, identity, core, now_ms, &mut dispatch)? {
                return Ok(dispatch);
            }
            core.with(|state| {
                // An incoming packet may race the scheduled wake at the idle deadline.
                if state
                    .unlocked
                    .as_ref()
                    .is_some_and(|open| now_ms >= open.lock_at_ms)
                {
                    core.lock_state(state, &mut dispatch.session, LockReason::Idle);
                }
                let vault = vault_parts(&state.access, state.unlocked.as_ref(), state.epoch);
                let slot = &mut state.autofill_unlock;
                let cache = state.system_fill.cache_mut();
                let action = self.requests.handle_with_cache(
                    &request,
                    vault,
                    now_ms,
                    self.channel.capabilities(),
                    slot,
                    cache,
                );
                self.retire_cancelled_copy(state);
                self.apply(action, identity, state, &mut dispatch)
            })?;
        }
        Ok(dispatch)
    }

    /// A click in the native UI approves the exact prompt it displayed.
    pub fn approve(&mut self, pairing_id: &str) -> Result<Dispatch, ChannelError> {
        let step = self.channel.approve(pairing_id)?;
        Ok(Dispatch {
            outbound: step.outbound,
            ..Dispatch::default()
        })
    }

    pub fn finish_pairing(
        &mut self,
        identity: &Identity,
        core: &Core,
    ) -> Result<Dispatch, ChannelError> {
        let ChannelStep { mut outbound, .. } = self.channel.finish_pairing(identity)?;
        outbound.extend(self.settings_changed(identity, core)?);
        Ok(Dispatch {
            outbound,
            ..Dispatch::default()
        })
    }

    /// Call for connected clients when the core's render preferences change.
    pub fn settings_changed(
        &mut self,
        identity: &Identity,
        core: &Core,
    ) -> Result<Option<Vec<u8>>, ChannelError> {
        self.require_paired(identity)?;
        if self.channel.capabilities() & 8 == 0 {
            return Ok(None);
        }
        let bytes = serde_json::to_vec(&appearance(&core.settings())).map_err(|_| ChannelError)?;
        if self.last_appearance.as_ref() == Some(&bytes) {
            return Ok(None);
        }
        let packet = self.channel.send(&bytes, identity)?;
        self.last_appearance = Some(bytes);
        Ok(Some(packet))
    }

    fn require_paired(&self, identity: &Identity) -> Result<(), ChannelError> {
        self.authorized_client(identity)
            .map(|_| ())
            .ok_or(ChannelError)
    }

    pub(crate) fn pending_copy_token(&self) -> Option<Token> {
        self.pending_copy.as_ref().map(|(token, _)| *token)
    }

    pub(crate) fn next_request_deadline(&self) -> Option<u64> {
        self.requests
            .next_deadline()
            .into_iter()
            .chain(self.web_deadline())
            .chain(self.passkey_deadline())
            .min()
    }

    pub(crate) fn expire_requests(&mut self, core: &Core, now: u64) -> bool {
        let before = self.web_bind_id().map(str::to_owned);
        let passkey_changed = core.with(|state| {
            let changed = self.expire_passkeys(state, now);
            self.expire(state, now);
            changed
        });
        passkey_changed || before.as_deref() != self.web_bind_id()
    }

    fn expire(&mut self, state: &mut State, now: u64) {
        let live = if state
            .unlocked
            .as_ref()
            .is_some_and(|open| now >= open.lock_at_ms)
        {
            state.system_fill.cache_mut().clear();
            Vault::Unavailable
        } else {
            let v = vault_parts(&state.access, state.unlocked.as_ref(), state.epoch);
            if !matches!(v, Vault::Open { .. }) {
                state.system_fill.cache_mut().clear();
            }
            v
        };
        self.requests.expire(now, live);
        self.expire_web(state, now);
        self.expire_passkeys(state, now);
        self.retire_cancelled_copy(state);
    }

    pub(crate) fn claim_pending_copy(
        &mut self,
        core: &Core,
        token: Token,
        now: u64,
    ) -> Option<bool> {
        if self.pending_copy_token() != Some(token) {
            return None;
        }
        Some(core.with(|state| {
            self.expire(state, now);
            state
                .timers
                .clip
                .as_mut()
                .filter(|clip| clip.token == token)
                .is_some_and(|clip| !std::mem::replace(&mut clip.claimed, true))
        }))
    }

    pub(crate) fn cancel_pending_copy(&mut self, core: &Core) {
        self.requests.cancel_copy();
        core.with(|state| self.retire_cancelled_copy(state));
    }

    fn retire_cancelled_copy(&mut self, state: &mut State) {
        let Some((token, _)) = self
            .pending_copy
            .take_if(|(_, op)| self.requests.copy_operation() != Some(op.as_str()))
        else {
            return;
        };
        // A receipt may already have installed an owner. Keep its normal cleanup.
        // A claimed write without a receipt moves to the late-receipt cleanup path.
        if state
            .timers
            .clip
            .as_ref()
            .is_some_and(|clip| clip.token == token && clip.owner.is_none())
        {
            state.retire_clip(crate::DiagnosticReason::Superseded, &mut Vec::new());
        }
    }

    /// Publish on lock, switch, close or cancelled unlock. Drop the entire
    /// connection on disconnect, shutdown or revocation of this client.
    pub fn invalidate(
        &mut self,
        identity: &Identity,
        core: &Core,
    ) -> Result<Vec<u8>, ChannelError> {
        self.cancel_pending_copy(core);
        self.requests.clear();
        self.clear_web();
        self.clear_passkeys();
        self.channel.send(br#"{"type":"invalidate"}"#, identity)
    }

    /// Run on the unlocked event. The request store revalidates the original
    /// target, vault, epoch and deadline under the session lock.
    pub fn resume(
        &mut self,
        identity: &Identity,
        core: &Core,
        now_ms: u64,
    ) -> Result<Dispatch, ChannelError> {
        self.require_paired(identity)?;
        let mut dispatch = Dispatch::default();
        core.with(|state| {
            self.resume_passkeys(identity, state, now_ms, &mut dispatch)?;
            self.resume_web(identity, state, now_ms, &mut dispatch)?;
            let vault = vault_parts(&state.access, state.unlocked.as_ref(), state.epoch);
            let cache = state.system_fill.cache_mut();
            let action = self.requests.resume_with_cache(vault, now_ms, cache);
            self.apply(action, identity, state, &mut dispatch)
        })?;
        Ok(dispatch)
    }

    /// Call after `Core::report` applied a clipboard-write receipt. A successful
    /// copy requires the matching owner recorded by the existing clipboard flow.
    pub fn clipboard_reported(
        &mut self,
        token: Token,
        identity: &Identity,
        core: &Core,
        now_ms: u64,
    ) -> Result<Dispatch, ChannelError> {
        let mut dispatch = Dispatch::default();
        if self.pending_copy_token() != Some(token) {
            return Ok(dispatch);
        }
        self.require_paired(identity)?;
        core.with(|state| {
            let clip = state
                .timers
                .clip
                .as_ref()
                .filter(|clip| clip.token == token);
            if clip.is_some_and(|clip| !clip.claimed) {
                // Ignore an out-of-order receipt. The queued write still needs
                // its grant when it is claimed, or revoked if the grant expires.
                return Ok(());
            }
            let copied = clip.is_some_and(|clip| clip.owner.is_some());
            let (_, operation) = self.pending_copy.take().ok_or(ChannelError)?;
            let action = self
                .requests
                .copy_result(&operation, copied, vault(state).0, now_ms);
            self.apply(action, identity, state, &mut dispatch)
        })?;
        Ok(dispatch)
    }

    fn apply(
        &mut self,
        action: Action,
        identity: &Identity,
        state: &mut State,
        dispatch: &mut Dispatch,
    ) -> Result<(), ChannelError> {
        match action {
            Action::Reply(plain) => {
                dispatch.guard = plain
                    .lifetime
                    .as_ref()
                    .map(|lifetime| SendGuard::capture(state, lifetime.clone()))
                    .transpose()?;
                dispatch.outbound.push(self.channel.send(&plain, identity)?);
            }
            Action::ActivateWindow => dispatch.activate_window = true,
            Action::CopyTotp { operation, code } => {
                let result = state
                    .copy_text(code, ClipboardSource::Entry, ClipboardField::Totp)
                    .map_err(|_| ChannelError)?;
                let token = state.timers.clip.as_ref().ok_or(ChannelError)?.token;
                self.pending_copy = Some((token, operation));
                dispatch.session.append(result);
            }
            Action::Silent => (),
        }
        Ok(())
    }
}
