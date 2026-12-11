use std::io::{self, Write};

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keepass::db::EntryRef;
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use super::Action;
use super::lease::Lifetime;
use crate::autofill::matching::{MatchLevel, Target};

pub(super) const SUMMARY_CHARS: usize = 96;
pub(crate) const MAX_PLAINTEXT: usize = 65_535 - 16;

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

#[cfg(test)]
impl ResponsePacket {
    pub(crate) fn buffer_capacity(&self) -> usize {
        self.bytes.capacity()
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

    pub(super) fn same_frame(&self, other: &Self) -> bool {
        self.tab_id == other.tab_id && self.frame_id == other.frame_id
    }

    pub(super) fn relay_matches(&self, other: &Self) -> bool {
        self.same_frame(other)
            && self.top_origin == other.top_origin
            && self.frame_origin == other.frame_origin
    }
}

#[derive(Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub(super) enum FieldSet {
    Username,
    Password,
    UsernamePassword,
    Totp,
}

#[derive(Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub(super) enum Intent {
    Fill,
    CopyTotp,
}

impl FieldSet {
    pub(super) fn capability(self) -> u32 {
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
pub(super) enum Input {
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
    pub(super) fn id(&self) -> &str {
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
pub(super) struct Summary {
    pub(super) entry_token: String,
    pub(super) title: String,
    pub(super) username: String,
    pub(super) has_totp: bool,
    pub(super) match_level: MatchLevel,
}

#[derive(Default, Serialize)]
pub(super) struct Fields<'a> {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(super) username: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(super) password: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(super) totp: Option<&'a str>,
}

#[derive(Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub(super) enum Response<'a> {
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
pub(crate) struct BoundedPacket(Zeroizing<Vec<u8>>);

impl BoundedPacket {
    pub(crate) fn with_capacity(capacity: usize) -> Self {
        Self(Zeroizing::new(Vec::with_capacity(
            capacity.min(MAX_PLAINTEXT),
        )))
    }

    pub(crate) fn into_inner(self) -> Zeroizing<Vec<u8>> {
        self.0
    }
}

impl Write for BoundedPacket {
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

fn escaped_upper_bound(text: &str) -> usize {
    text.len().saturating_mul(6)
}

fn estimate_packet_capacity(id: &str, response: &Response<'_>) -> usize {
    let base = 64usize.saturating_add(escaped_upper_bound(id));
    let body = match response {
        Response::Locked | Response::Copied => 0,
        Response::Error { code } => 24usize.saturating_add(escaped_upper_bound(code)),
        Response::ConfirmOrigin {
            top_origin,
            frame_origin,
            confirmation_token,
        } => 96usize
            .saturating_add(escaped_upper_bound(top_origin))
            .saturating_add(escaped_upper_bound(frame_origin))
            .saturating_add(escaped_upper_bound(confirmation_token)),
        Response::Candidates {
            items,
            relay_entry_token,
        } => {
            let items_bytes: usize = items
                .iter()
                .map(|item| {
                    96usize
                        .saturating_add(escaped_upper_bound(&item.entry_token))
                        .saturating_add(escaped_upper_bound(&item.title))
                        .saturating_add(escaped_upper_bound(&item.username))
                })
                .sum();
            48usize
                .saturating_add(relay_entry_token.as_deref().map_or(0, escaped_upper_bound))
                .saturating_add(items_bytes)
        }
        Response::Released { fields, relay_ref } => 96usize
            .saturating_add(escaped_upper_bound(relay_ref))
            .saturating_add(fields.username.map_or(0, escaped_upper_bound))
            .saturating_add(fields.password.map_or(0, escaped_upper_bound))
            .saturating_add(fields.totp.map_or(0, escaped_upper_bound)),
    };
    base.saturating_add(body).min(MAX_PLAINTEXT)
}

pub(super) fn encode(
    id: &str,
    response: Response<'_>,
    lifetime: Option<Lifetime>,
) -> Option<Action> {
    // Size from worst-case JSON escaping so secrets never trigger a reallocation copy.
    let mut packet = BoundedPacket::with_capacity(estimate_packet_capacity(id, &response));
    serde_json::to_writer(&mut packet, &Envelope { id, response }).ok()?;
    Some(Action::Reply(ResponsePacket {
        bytes: packet.into_inner(),
        lifetime,
    }))
}

pub(super) fn reply(id: &str, response: Response<'_>, lifetime: Lifetime) -> Action {
    encode(id, response, Some(lifetime)).unwrap_or_else(|| error(id, "unavailable"))
}

pub(super) fn error(id: &str, code: &'static str) -> Action {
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

pub(crate) fn text<'a>(entry: &'a EntryRef<'_>, name: &str) -> Option<&'a str> {
    entry.get(name).filter(|s| !s.is_empty())
}

pub(crate) fn public_text<'a>(entry: &'a EntryRef<'_>, name: &str) -> &'a str {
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
