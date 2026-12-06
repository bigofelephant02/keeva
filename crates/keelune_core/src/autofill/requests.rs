//! Per-authenticated-connection browser requests. Only the live, committed KDBX
//! snapshot is supplied by the session. Grants contain IDs, never field values.
use std::collections::HashMap;
use std::io::{self, Write};
use std::sync::{
    Arc, Weak,
    atomic::{AtomicBool, Ordering},
};
use std::time::{Duration, Instant};

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keepass::{
    Database,
    db::{EntryId, EntryRef, fields},
};
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use super::matching::{MatchLevel, Target};
use crate::session::workspace::trash_groups;

const LIFETIME_MS: u64 = 60_000;
const MAX_REQUESTS: usize = 64;
// Reserve the JSON envelope, request ID and optional relay entry token.
const CANDIDATE_ENVELOPE_BYTES: usize = 160;
const SUMMARY_CHARS: usize = 96;
const MAX_PLAINTEXT: usize = 65_535 - 16;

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

pub(crate) struct ResponsePacket {
    bytes: Zeroizing<Vec<u8>>,
    pub(crate) lifetime: Option<Lifetime>,
}

impl std::ops::Deref for ResponsePacket {
    type Target = [u8];

    fn deref(&self) -> &[u8] {
        &self.bytes
    }
}

#[derive(Clone, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(crate) struct Context {
    pub(crate) tab_id: u32,
    pub(crate) frame_id: u32,
    pub(crate) top_document_id: String,
    pub(crate) document_id: String,
    pub(crate) frame_origin: String,
    pub(crate) top_origin: String,
}

impl Context {
    pub(crate) fn target(&self) -> Option<Target> {
        let valid_id =
            |s: &str| !s.is_empty() && s.len() <= 128 && !s.chars().any(char::is_control);
        if !valid_id(&self.document_id)
            || !valid_id(&self.top_document_id)
            || (self.frame_id == 0
                && (self.document_id != self.top_document_id
                    || self.frame_origin != self.top_origin))
        {
            return None;
        }
        Target::new(&self.top_origin, &self.frame_origin)
    }

    fn same_frame(&self, other: &Self) -> bool {
        self.tab_id == other.tab_id && self.frame_id == other.frame_id
    }

    fn relay_matches(&self, other: &Self) -> bool {
        self.same_frame(other)
            && self.top_origin == other.top_origin
            && self.frame_origin == other.frame_origin
    }
}

#[derive(Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
enum FieldSet {
    Username,
    Password,
    UsernamePassword,
    Totp,
}

#[derive(Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
enum Intent {
    Fill,
    CopyTotp,
}

impl FieldSet {
    fn capability(self) -> u32 {
        if self == Self::Totp { 4 } else { 0 }
    }
}

#[derive(Deserialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
enum Input {
    Query {
        request_id: String,
        context: Context,
        intent: Intent,
        field_set: FieldSet,
        search: Option<String>,
        relay_ref: Option<String>,
    },
    Release {
        request_id: String,
        context: Context,
        intent: Intent,
        field_set: FieldSet,
        entry_token: String,
        confirmation_token: Option<String>,
    },
    Unlock {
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
            Self::Query { request_id, .. }
            | Self::Release { request_id, .. }
            | Self::Unlock { request_id, .. }
            | Self::Cancel { request_id } => request_id,
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Summary {
    entry_token: String,
    title: String,
    username: String,
    has_totp: bool,
    match_level: MatchLevel,
}

#[derive(Default, Serialize)]
struct Fields<'a> {
    #[serde(skip_serializing_if = "Option::is_none")]
    username: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    password: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    totp: Option<&'a str>,
}

#[derive(Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum Response<'a> {
    Locked,
    Candidates {
        items: Vec<Summary>,
        #[serde(skip_serializing_if = "Option::is_none")]
        relay_entry_token: Option<String>,
    },
    ConfirmOrigin {
        top_origin: &'a str,
        frame_origin: &'a str,
        confirmation_token: &'a str,
    },
    Released {
        fields: Fields<'a>,
        relay_ref: &'a str,
    },
    Copied,
    Error {
        code: &'static str,
    },
}

#[derive(Serialize)]
struct Envelope<'a> {
    #[serde(rename = "requestId")]
    id: &'a str,
    #[serde(flatten)]
    response: Response<'a>,
}

// Stop serialization at the transport boundary. Escaping must not allocate an
// oversized temporary plaintext buffer or let a partial credential reach the wire.
struct Packet(Zeroizing<Vec<u8>>);
impl Write for Packet {
    fn write(&mut self, input: &[u8]) -> io::Result<usize> {
        if input.len() > MAX_PLAINTEXT - self.0.len() {
            return Err(io::ErrorKind::InvalidData.into());
        }
        self.0.extend_from_slice(input);
        Ok(input.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

fn encode(id: &str, response: Response<'_>, lifetime: Option<Lifetime>) -> Option<Action> {
    // Allocate once for secrets so reallocation never leaves unwiped copies.
    let mut packet = Packet(Zeroizing::new(Vec::with_capacity(MAX_PLAINTEXT)));
    serde_json::to_writer(&mut packet, &Envelope { id, response }).ok()?;
    Some(Action::Reply(ResponsePacket {
        bytes: packet.0,
        lifetime,
    }))
}

fn reply(id: &str, response: Response<'_>, lifetime: Lifetime) -> Action {
    encode(id, response, Some(lifetime)).unwrap_or_else(|| error(id, "unavailable"))
}

fn error(id: &str, code: &'static str) -> Action {
    encode(id, Response::Error { code }, None).unwrap_or(Action::Silent)
}

pub(crate) fn nonce() -> Option<String> {
    let mut bytes = [0; 16];
    getrandom::fill(&mut bytes).ok()?;
    Some(URL_SAFE_NO_PAD.encode(bytes))
}

pub(crate) fn valid_id(id: &str) -> bool {
    let mut bytes = [0; 16];
    id.len() == 22 && URL_SAFE_NO_PAD.decode_slice(id, &mut bytes) == Ok(bytes.len())
}

// TOTP uses wall time. A backwards clock adjustment must not lengthen a grant.
#[derive(Clone, Copy)]
pub(crate) struct Lifetime {
    wall_start: u64,
    pub(crate) wall_end: u64,
    monotonic_start: Instant,
    monotonic_end: Instant,
}
impl Lifetime {
    pub(crate) fn new(now: u64) -> Self {
        let start = Instant::now();
        Self {
            wall_start: now,
            wall_end: now.saturating_add(LIFETIME_MS),
            monotonic_start: start,
            monotonic_end: start + Duration::from_millis(LIFETIME_MS),
        }
    }

    // A released value cannot outlive its request, or the TOTP period in which
    // it was calculated. A wall-clock rollback cannot extend either deadline.
    pub(crate) fn for_release(self, now: u64, until: u64) -> Self {
        let wall_end = self.wall_end.min(until);
        let start = Instant::now();
        Self {
            wall_start: now,
            wall_end,
            monotonic_start: start,
            monotonic_end: self
                .monotonic_end
                .min(start + Duration::from_millis(wall_end.saturating_sub(now))),
        }
    }

    pub(crate) fn valid(self, now: u64) -> bool {
        (self.wall_start..self.wall_end).contains(&now)
            && (self.monotonic_start..self.monotonic_end).contains(&Instant::now())
    }
}

struct Query {
    id: String,
    context: Context,
    target: Target,
    intent: Intent,
    fields: FieldSet,
    search: String,
    relay_ref: Option<String>,
    lifetime: Lifetime,
}

#[derive(Clone)]
struct Snapshot {
    epoch: u64,
    generation: u64,
    library: String,
}
impl Snapshot {
    fn matches(&self, vault: Vault<'_>) -> bool {
        matches!(vault, Vault::Open{epoch,generation,library,..} if epoch == self.epoch && generation == self.generation && library == self.library)
    }
}

struct Offers {
    query: Query,
    snapshot: Snapshot,
    entries: HashMap<String, EntryId>,
    confirm: Option<(EntryId, String)>,
}
pub(crate) struct UnlockLease {
    epoch: u64,
    lifetime: Lifetime,
    revoked: AtomicBool,
}

/// A single pending browser unlock per core. The connection owns the lease, so
/// disconnect and cancel free the slot without a separate notification.
#[derive(Default)]
pub(crate) struct UnlockSlot(Weak<UnlockLease>);

impl UnlockSlot {
    pub(crate) fn claim(&mut self, epoch: u64, lifetime: Lifetime) -> Option<Arc<UnlockLease>> {
        if let Some(active) = self.0.upgrade() {
            if active.epoch == epoch && active.lifetime.valid(lifetime.wall_start) {
                return None;
            }
            active.revoked.store(true, Ordering::Release);
        }
        let lease = Arc::new(UnlockLease {
            epoch,
            lifetime,
            revoked: AtomicBool::new(false),
        });
        self.0 = Arc::downgrade(&lease);
        Some(lease)
    }
}

impl UnlockLease {
    pub(crate) fn valid(&self, now: u64, epoch: u64) -> bool {
        self.epoch == epoch && self.lifetime.valid(now) && !self.revoked.load(Ordering::Acquire)
    }
}

impl Drop for UnlockSlot {
    fn drop(&mut self) {
        if let Some(active) = self.0.upgrade() {
            active.revoked.store(true, Ordering::Release);
        }
    }
}

struct LockedQuery {
    query: Query,
    lease: Arc<UnlockLease>,
    library: String,
    activating: bool,
}
struct Relay {
    context: Context,
    snapshot: Snapshot,
    entry: EntryId,
    token: String,
    lifetime: Lifetime,
}
struct CopyReceipt {
    operation: String,
    request_id: String,
    snapshot: Snapshot,
    lifetime: Lifetime,
}

#[derive(Default)]
pub(crate) struct Requests {
    offers: HashMap<String, Offers>,
    locked: Option<LockedQuery>,
    relays: HashMap<u32, Relay>,
    copy: Option<CopyReceipt>,
}

impl Requests {
    pub(crate) fn clear(&mut self) {
        *self = Self::default();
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

    pub(crate) fn handle(
        &mut self,
        input: &[u8],
        vault: Vault<'_>,
        now: u64,
        capabilities: u32,
        unlock_slot: &mut UnlockSlot,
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
        let required = match &message {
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
        };
        if capabilities & required != required {
            return error(message.id(), "unsupported");
        }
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
            } => {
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
                    lifetime: Lifetime::new(now),
                };
                self.begin(query, vault, unlock_slot)
            }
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
                    _ => self.resume(vault, now),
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
                if offer.query.context != context
                    || offer.query.fields != field_set
                    || offer.query.intent != intent
                {
                    return error(&request_id, "denied");
                }
                self.release(
                    offer,
                    &entry_token,
                    confirmation_token.as_deref(),
                    vault,
                    now,
                )
            }
        }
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

    fn begin(&mut self, query: Query, vault: Vault<'_>, unlock_slot: &mut UnlockSlot) -> Action {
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
                let Some(lease) = unlock_slot.claim(epoch, query.lifetime) else {
                    return error(&query.id, "busy");
                };
                let answer = reply(&query.id, Response::Locked, query.lifetime);
                self.locked = Some(LockedQuery {
                    query,
                    lease,
                    library: library.to_owned(),
                    activating: false,
                });
                answer
            }
            Vault::Open {
                epoch,
                generation,
                library,
                database,
            } => self.open(query, epoch, generation, library, database),
        }
    }

    fn open(
        &mut self,
        query: Query,
        epoch: u64,
        generation: u64,
        library: &str,
        database: &Database,
    ) -> Action {
        if self.offers.len() >= MAX_REQUESTS {
            return error(&query.id, "busy");
        }
        self.candidates(
            query,
            Snapshot {
                epoch,
                generation,
                library: library.to_owned(),
            },
            database,
        )
    }

    /// Called on successful unlock. An unsolicited unlock never opens a request.
    pub(crate) fn resume(&mut self, vault: Vault<'_>, now: u64) -> Action {
        let Some(locked) = self.locked.take_if(|l| l.activating) else {
            return Action::Silent;
        };
        if !locked.matches(vault) || !locked.query.lifetime.valid(now) {
            return error(&locked.query.id, "denied");
        }
        let Vault::Open {
            epoch,
            generation,
            library,
            database,
        } = vault
        else {
            return error(&locked.query.id, "denied");
        };
        self.expire(now, vault);
        self.open(locked.query, epoch, generation, library, database)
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

impl LockedQuery {
    fn matches(&self, vault: Vault<'_>) -> bool {
        match vault {
            Vault::Locked { epoch, library } | Vault::Open { epoch, library, .. } => {
                !self.lease.revoked.load(Ordering::Acquire)
                    && self.lease.epoch == epoch
                    && self.library == library
            }
            Vault::Unavailable => false,
        }
    }
}

fn text<'a>(entry: &'a EntryRef<'_>, name: &str) -> Option<&'a str> {
    entry.get(name).filter(|s| !s.is_empty())
}

fn public_text<'a>(entry: &'a EntryRef<'_>, name: &str) -> &'a str {
    entry
        .fields
        .get(name)
        .filter(|v| !v.is_protected())
        .map_or("", |v| v.get().as_str())
}

pub(crate) fn public_summary(entry: &EntryRef<'_>, name: &str) -> String {
    public_text(entry, name)
        .chars()
        .take(SUMMARY_CHARS)
        .collect()
}

impl Query {
    fn classify(&self, entry: &EntryRef<'_>) -> Option<MatchLevel> {
        let level = self
            .target
            .classify(text(entry, fields::URL).unwrap_or_default())?;
        if self.search.is_empty() {
            return (level != MatchLevel::Manual).then_some(level);
        }
        [fields::TITLE, fields::USERNAME]
            .into_iter()
            .any(|name| {
                public_text(entry, name)
                    .to_lowercase()
                    .contains(&self.search)
            })
            .then_some(level)
    }
}

impl Requests {
    fn candidates(&mut self, query: Query, snapshot: Snapshot, db: &Database) -> Action {
        let hint = self
            .relays
            .get(&query.context.tab_id)
            .filter(|r| {
                query.search.is_empty()
                    && query.relay_ref.as_ref() == Some(&r.token)
                    && r.context.relay_matches(&query.context)
            })
            .map(|r| r.entry);
        let trash = trash_groups(db);
        let mut found = Vec::new();
        for entry in db.iter_all_entries() {
            if trash.contains(&entry.parent().id()) {
                continue;
            }
            let Some(level) = query.classify(&entry) else {
                continue;
            };
            let has_totp = text(&entry, "otp").is_some_and(crate::totp::accepts_configuration);
            let has_fields = match query.fields {
                FieldSet::Totp => has_totp,
                FieldSet::Username => text(&entry, fields::USERNAME).is_some(),
                FieldSet::Password => text(&entry, fields::PASSWORD).is_some(),
                FieldSet::UsernamePassword => {
                    text(&entry, fields::USERNAME).is_some()
                        && text(&entry, fields::PASSWORD).is_some()
                }
            };
            if has_fields {
                found.push((level, entry.id(), has_totp));
            }
        }
        found.sort_by_key(|(level, id, _)| (Some(*id) != hint, *level, id.uuid()));
        let mut items = Vec::new();
        let mut entries = HashMap::new();
        let mut relay_entry_token = None;
        let mut remaining = MAX_PLAINTEXT - CANDIDATE_ENVELOPE_BYTES;
        let mut measured = Vec::new();
        for (match_level, id, has_totp) in found {
            let entry = db.entry(id).expect("enumerated entry belongs to snapshot");
            let Some(token) = nonce() else {
                return error(&query.id, "unavailable");
            };
            let summary = |key| public_summary(&entry, key);
            let item = Summary {
                entry_token: token.clone(),
                title: summary(fields::TITLE),
                username: summary(fields::USERNAME),
                has_totp,
                match_level,
            };
            measured.clear();
            if serde_json::to_writer(&mut measured, &item).is_err() {
                return error(&query.id, "unavailable");
            }
            let Some(next) = remaining.checked_sub(measured.len() + 1) else {
                break;
            };
            remaining = next;
            if hint == Some(id) {
                relay_entry_token = Some(token.clone());
            }
            entries.insert(token, id);
            items.push(item);
        }
        let answer = reply(
            &query.id,
            Response::Candidates {
                items,
                relay_entry_token,
            },
            query.lifetime,
        );
        self.offers.insert(
            query.id.clone(),
            Offers {
                query,
                snapshot,
                entries,
                confirm: None,
            },
        );
        answer
    }

    fn release(
        &mut self,
        mut offer: Offers,
        token: &str,
        confirmation: Option<&str>,
        vault: Vault<'_>,
        now: u64,
    ) -> Action {
        let req = &offer.query;
        let Vault::Open { database, .. } = vault else {
            return error(&req.id, "denied");
        };
        let Some(entry) = offer.entries.get(token).and_then(|id| database.entry(*id)) else {
            return error(&req.id, "denied");
        };
        let id = entry.id();
        // Recheck the committed URL, its current ancestry and public search fields.
        if trash_groups(database).contains(&entry.parent().id()) {
            return error(&req.id, "denied");
        }
        let Some(level) = req.classify(&entry) else {
            return error(&req.id, "denied");
        };
        match (&offer.confirm, confirmation) {
            (Some((expected_id, expected_token)), Some(given))
                if *expected_id == id && expected_token == given && level == MatchLevel::Manual => {
            }
            (None, None) if level == MatchLevel::Manual => {
                let Some(challenge) = nonce() else {
                    return error(&req.id, "unavailable");
                };
                let answer = reply(
                    &req.id,
                    Response::ConfirmOrigin {
                        top_origin: &req.context.top_origin,
                        frame_origin: &req.context.frame_origin,
                        confirmation_token: &challenge,
                    },
                    req.lifetime,
                );
                offer.confirm = Some((id, challenge));
                self.offers.insert(req.id.clone(), offer);
                return answer;
            }
            (None, None) => (),
            _ => return error(&req.id, "denied"),
        }
        let mut values = Fields::default();
        let code;
        let mut until = u64::MAX;
        match req.fields {
            FieldSet::Username => {
                values.username = text(&entry, fields::USERNAME);
                if values.username.is_none() {
                    return error(&req.id, "unavailable");
                }
            }
            FieldSet::Password => {
                values.password = text(&entry, fields::PASSWORD);
                if values.password.is_none() {
                    return error(&req.id, "unavailable");
                }
            }
            FieldSet::UsernamePassword => {
                values.username = text(&entry, fields::USERNAME);
                values.password = text(&entry, fields::PASSWORD);
                if values.username.is_none() || values.password.is_none() {
                    return error(&req.id, "unavailable");
                }
            }
            FieldSet::Totp => {
                let Some(current) = text(&entry, "otp")
                    .and_then(|uri| crate::totp::code_at(uri, i64::try_from(now).ok()?))
                else {
                    return error(&req.id, "unavailable");
                };
                until = current.valid_until_ms as u64;
                code = current.code;
                if req.intent == Intent::CopyTotp {
                    if self.copy.is_some() {
                        return error(&req.id, "busy");
                    }
                    let Some(operation) = nonce() else {
                        return error(&req.id, "unavailable");
                    };
                    self.copy = Some(CopyReceipt {
                        operation: operation.clone(),
                        request_id: req.id.clone(),
                        snapshot: offer.snapshot,
                        lifetime: req.lifetime.for_release(now, until),
                    });
                    return Action::CopyTotp { operation, code };
                }
                values.totp = Some(code.as_str());
            }
        }
        let Some(token) = nonce() else {
            return error(&req.id, "unavailable");
        };
        let Some(answer) = encode(
            &req.id,
            Response::Released {
                fields: values,
                relay_ref: &token,
            },
            Some(req.lifetime.for_release(now, until)),
        ) else {
            return error(&req.id, "unavailable");
        };
        if self.relays.len() >= MAX_REQUESTS
            && !self.relays.contains_key(&req.context.tab_id)
            && let Some(oldest) = self
                .relays
                .iter()
                .min_by_key(|(_, r)| r.lifetime.monotonic_start)
                .map(|(tab, _)| *tab)
        {
            self.relays.remove(&oldest);
        }
        self.relays.insert(
            req.context.tab_id,
            Relay {
                context: offer.query.context,
                snapshot: offer.snapshot,
                entry: id,
                token,
                lifetime: Lifetime::new(now),
            },
        );
        answer
    }
}

#[cfg(test)]
mod tests;

#[cfg(test)]
mod deadline_tests {
    use super::*;

    #[test]
    fn release_keeps_the_original_request_deadline_and_rejects_clock_rollback() {
        let request = Lifetime::new(10_000);
        let release = request.for_release(50_000, u64::MAX);
        assert!(!release.valid(49_999));
        assert!(release.valid(69_999));
        assert!(!release.valid(70_000));
        assert!(release.monotonic_end <= request.monotonic_end);
    }

    #[test]
    fn released_code_expires_at_the_period_boundary_on_either_clock() {
        let request = Lifetime::new(10_000);
        let release = request.for_release(50_000, 60_000);
        assert!(release.valid(59_999));
        assert!(!release.valid(60_000));
        assert!(release.monotonic_end - release.monotonic_start <= Duration::from_secs(10));
        let elapsed = Lifetime {
            monotonic_end: Instant::now(),
            ..release
        };
        assert!(!elapsed.valid(50_000));
    }
}
