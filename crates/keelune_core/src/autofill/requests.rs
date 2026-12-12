//! Per-authenticated-connection browser requests. Only the live, committed KDBX
//! snapshot is supplied by the session. Grants contain IDs, never field values.

#[cfg(test)]
mod deadline_tests;
mod lease;
mod protocol;
mod release;
#[cfg(test)]
mod tests;

use std::collections::HashMap;
use std::sync::Arc;

use keepass::Database;
use serde::Deserialize;
use zeroize::Zeroizing;

use super::lookup::AutofillLookupCache;
use lease::{CopyReceipt, LockedQuery, Offers, Query, Relay};
use protocol::{FieldSet, Input, Intent, Response, error, reply};

pub(crate) use lease::{Lifetime, UnlockLease, UnlockSlot};
pub(crate) use protocol::{
    BoundedPacket, Context, MAX_PLAINTEXT, ResponsePacket, nonce, public_summary, public_text,
    text, valid_id,
};

const MAX_REQUESTS: usize = 64;

#[derive(Clone, Copy)]
pub(crate) enum Vault<'a> {
    Open {
        epoch: u64,
        generation: u64,
        library: &'a str,
        database: &'a Database,
    },
    Locked {
        epoch: u64,
        library: &'a str,
    },
    Unavailable,
}

pub(crate) enum Action {
    Reply(ResponsePacket),
    ActivateWindow,
    CopyTotp {
        operation: String,
        code: Zeroizing<String>,
    },
    Silent,
}

pub(crate) struct Requests {
    clock: Arc<dyn crate::Clock>,
    offers: HashMap<String, Offers>,
    locked: Option<LockedQuery>,
    relays: HashMap<u32, Relay>,
    copy: Option<CopyReceipt>,
}

impl Default for Requests {
    fn default() -> Self {
        Self::with_clock(Arc::new(crate::SystemClock::default()))
    }
}

impl Requests {
    pub(crate) fn with_clock(clock: Arc<dyn crate::Clock>) -> Self {
        Self {
            clock,
            offers: HashMap::new(),
            locked: None,
            relays: HashMap::new(),
            copy: None,
        }
    }

    pub(crate) fn clear(&mut self) {
        self.offers.clear();
        self.locked = None;
        self.relays.clear();
        self.copy = None;
    }

    pub(crate) fn next_deadline(&self) -> Option<u64> {
        self.offers
            .values()
            .map(|o| o.query.lifetime.wall_end)
            .chain(self.locked.iter().map(|l| l.query.lifetime.wall_end))
            .chain(self.relays.values().map(|r| r.lifetime.wall_end))
            .chain(self.copy.iter().map(|c| c.lifetime.wall_end))
            .min()
    }

    pub(crate) fn copy_operation(&self) -> Option<&str> {
        self.copy.as_ref().map(|c| c.operation.as_str())
    }

    pub(crate) fn cancel_copy(&mut self) {
        self.copy = None;
    }

    pub(crate) fn expire(&mut self, now: u64, vault: Vault<'_>) {
        self.offers
            .retain(|_, offer| offer.query.lifetime.valid(now) && offer.snapshot.matches(vault));
        self.relays
            .retain(|_, relay| relay.lifetime.valid(now) && relay.snapshot.matches(vault));
        if self
            .copy
            .as_ref()
            .is_some_and(|c| !c.lifetime.valid(now) || !c.snapshot.matches(vault))
        {
            self.copy = None;
        }
        if self
            .locked
            .as_ref()
            .is_some_and(|l| !l.query.lifetime.valid(now) || !l.matches(vault))
        {
            self.locked = None;
        }
    }

    #[cfg(test)]
    pub(crate) fn handle(
        &mut self,
        input: &[u8],
        vault: Vault<'_>,
        now: u64,
        capabilities: u32,
        unlock_slot: &mut UnlockSlot,
    ) -> Action {
        let mut cache = AutofillLookupCache::default();
        self.handle_with_cache(input, vault, now, capabilities, unlock_slot, &mut cache)
    }

    pub(crate) fn handle_with_cache(
        &mut self,
        input: &[u8],
        vault: Vault<'_>,
        now: u64,
        capabilities: u32,
        unlock_slot: &mut UnlockSlot,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        self.expire(now, vault);
        if input.len() > MAX_PLAINTEXT {
            return Action::Silent;
        }
        let Ok(message) = serde_json::from_slice::<Input>(input) else {
            #[derive(Deserialize)]
            struct Header<'a> {
                #[serde(rename = "requestId")]
                id: &'a str,
            }
            return serde_json::from_slice::<Header<'_>>(input)
                .ok()
                .filter(|h| valid_id(h.id))
                .map_or(Action::Silent, |h| error(h.id, "denied"));
        };
        if !valid_id(message.id()) {
            return Action::Silent;
        }
        let required = self.required_capabilities(&message);
        if capabilities & required != required {
            return error(message.id(), "unsupported");
        }
        self.dispatch_message(message, vault, now, unlock_slot, cache)
    }

    fn required_capabilities(&self, message: &Input) -> u32 {
        match message {
            Input::Query { field_set, .. } => 1 | field_set.capability(),
            Input::Release { field_set, .. } => 2 | field_set.capability(),
            Input::Unlock { request_id, .. } => {
                1 | self
                    .locked
                    .as_ref()
                    .filter(|l| &l.query.id == request_id)
                    .map_or(0, |l| l.query.fields.capability())
            }
            Input::Cancel { .. } => 0,
        }
    }

    fn dispatch_message(
        &mut self,
        message: Input,
        vault: Vault<'_>,
        now: u64,
        unlock_slot: &mut UnlockSlot,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        match message {
            Input::Cancel { request_id } => {
                self.cancel(&request_id);
                Action::Silent
            }
            Input::Query {
                request_id,
                context,
                intent,
                field_set,
                search,
                relay_ref,
            } => self.handle_query_input(
                request_id,
                context,
                intent,
                field_set,
                search,
                relay_ref,
                vault,
                now,
                unlock_slot,
                cache,
            ),
            Input::Unlock {
                request_id,
                context,
            } => {
                let Some(locked) = self.locked.as_mut().filter(|l| {
                    l.query.id == request_id && l.query.context == context && !l.activating
                }) else {
                    return error(&request_id, "denied");
                };
                locked.activating = true;
                match vault {
                    Vault::Locked { .. } => Action::ActivateWindow,
                    _ => self.resume_with_cache(vault, now, cache),
                }
            }
            Input::Release {
                request_id,
                context,
                intent,
                field_set,
                entry_token,
                confirmation_token,
            } => {
                let Some(offer) = self.offers.remove(&request_id) else {
                    return error(&request_id, "denied");
                };
                let allow_totp_copy = offer.query.fields == FieldSet::Totp
                    && offer.query.intent == Intent::Fill
                    && intent == Intent::CopyTotp;
                if offer.query.context != context
                    || offer.query.fields != field_set
                    || (offer.query.intent != intent && !allow_totp_copy)
                {
                    return error(&request_id, "denied");
                }
                let mut offer = offer;
                if allow_totp_copy {
                    offer.query.intent = Intent::CopyTotp;
                }
                self.release_with_cache(
                    offer,
                    &entry_token,
                    confirmation_token.as_deref(),
                    vault,
                    now,
                    cache,
                )
            }
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn handle_query_input(
        &mut self,
        request_id: String,
        context: Context,
        intent: Intent,
        field_set: FieldSet,
        search: Option<String>,
        relay_ref: Option<String>,
        vault: Vault<'_>,
        now: u64,
        unlock_slot: &mut UnlockSlot,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        if (intent == Intent::CopyTotp && field_set != FieldSet::Totp)
            || search
                .as_ref()
                .is_some_and(|s| s.encode_utf16().count() > 256)
            || relay_ref.as_ref().is_some_and(|t| !valid_id(t))
        {
            return error(&request_id, "denied");
        }
        let Some(target) = context.target() else {
            return error(&request_id, "denied");
        };
        let query = Query {
            id: request_id,
            context,
            target,
            intent,
            fields: field_set,
            search: search.unwrap_or_default().trim().to_lowercase(),
            relay_ref,
            lifetime: Lifetime::new(now, Arc::clone(&self.clock)),
        };
        self.begin_with_cache(query, vault, unlock_slot, cache)
    }

    fn cancel(&mut self, id: &str) {
        self.offers.remove(id);
        if self.locked.as_ref().is_some_and(|l| l.query.id == id) {
            self.locked = None;
        }
        if self.copy.as_ref().is_some_and(|c| c.request_id == id) {
            self.copy = None;
        }
    }

    fn begin_with_cache(
        &mut self,
        query: Query,
        vault: Vault<'_>,
        unlock_slot: &mut UnlockSlot,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        if self.offers.contains_key(&query.id)
            || self.locked.as_ref().is_some_and(|l| l.query.id == query.id)
            || self.copy.as_ref().is_some_and(|c| c.request_id == query.id)
        {
            return error(&query.id, "busy");
        }
        // A document or form replacement in the same frame starts a new choice.
        self.offers
            .retain(|_, o| !o.query.context.same_frame(&query.context));
        if self
            .locked
            .as_ref()
            .is_some_and(|l| l.query.context.same_frame(&query.context))
        {
            self.locked = None;
        }
        if self
            .relays
            .get(&query.context.tab_id)
            .is_some_and(|r| !r.context.relay_matches(&query.context))
        {
            self.relays.remove(&query.context.tab_id);
        }
        match vault {
            Vault::Unavailable => error(&query.id, "unavailable"),
            Vault::Locked { epoch, library } => {
                let Some(lease) = unlock_slot.claim(epoch, query.lifetime.clone()) else {
                    return error(&query.id, "busy");
                };
                let answer = reply(&query.id, Response::Locked, query.lifetime.clone());
                self.locked = Some(LockedQuery {
                    query,
                    lease,
                    library: library.to_owned(),
                    activating: false,
                });
                answer
            }
            Vault::Open { .. } => self.open_with_cache(query, vault, cache),
        }
    }

    fn open_with_cache(
        &mut self,
        query: Query,
        vault: Vault<'_>,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        if self.offers.len() >= MAX_REQUESTS {
            return error(&query.id, "busy");
        }
        self.candidates(query, vault, cache)
    }

    /// Called on successful unlock. An unsolicited unlock never opens a request.
    #[cfg(test)]
    pub(crate) fn resume(&mut self, vault: Vault<'_>, now: u64) -> Action {
        let mut cache = AutofillLookupCache::default();
        self.resume_with_cache(vault, now, &mut cache)
    }

    pub(crate) fn resume_with_cache(
        &mut self,
        vault: Vault<'_>,
        now: u64,
        cache: &mut AutofillLookupCache,
    ) -> Action {
        let Some(locked) = self.locked.take_if(|l| l.activating) else {
            return Action::Silent;
        };
        if !locked.matches(vault) || !locked.query.lifetime.valid(now) {
            return error(&locked.query.id, "denied");
        }
        if !matches!(vault, Vault::Open { .. }) {
            return error(&locked.query.id, "denied");
        }
        self.expire(now, vault);
        self.open_with_cache(locked.query, vault, cache)
    }

    pub(crate) fn copy_result(
        &mut self,
        operation: &str,
        success: bool,
        vault: Vault<'_>,
        now: u64,
    ) -> Action {
        let Some(copy) = self.copy.take_if(|c| c.operation == operation) else {
            return Action::Silent;
        };
        if !copy.lifetime.valid(now) || !copy.snapshot.matches(vault) {
            return error(&copy.request_id, "denied");
        }
        if success {
            reply(&copy.request_id, Response::Copied, copy.lifetime)
        } else {
            error(&copy.request_id, "unavailable")
        }
    }
}
