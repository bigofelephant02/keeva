//! One-shot entry URL authority. Tickets contain identities only, never values.
use crate::api::{BridgeReadError, BridgeWebsiteLaunch};
use std::{
    collections::BTreeMap,
    ffi::c_void,
    sync::{Arc, Mutex},
};
use vault_application::{CoreHost, SessionToken};
use vault_domain::CoreError;

struct Ticket {
    epoch: u64,
    revision: u64,
    id: String,
}
impl Drop for Ticket {
    fn drop(&mut self) {
        zeroize::Zeroize::zeroize(&mut self.id);
    }
}
struct LaunchSlot {
    session: u64,
    nonce: u64,
    ticket: Option<Ticket>,
}
static TICKETS: Mutex<BTreeMap<u64, LaunchSlot>> = Mutex::new(BTreeMap::new());
#[cfg(test)]
thread_local! {static AFTER_READ:std::cell::RefCell<Option<Box<dyn FnOnce()>>>=const{std::cell::RefCell::new(None)};}
pub(crate) fn clear_host(owner: Option<u64>) {
    let mut tickets = TICKETS.lock().unwrap_or_else(|error| error.into_inner());
    if let Some(owner) = owner {
        tickets.remove(&owner);
    } else {
        tickets.clear();
    }
}
pub(crate) fn clear_session(owner: u64, session: u64) {
    let mut tickets = TICKETS.lock().unwrap_or_else(|error| error.into_inner());
    if tickets
        .get(&owner)
        .is_some_and(|slot| slot.session == session)
    {
        tickets.remove(&owner);
    }
}
fn current(
    owner: u64,
    host: &Arc<CoreHost>,
    token: SessionToken,
    revision: u64,
) -> Result<(), CoreError> {
    if !Arc::ptr_eq(&crate::hosts().get(owner)?, host) {
        return Err(CoreError::InvalidHandle);
    }
    if host.session_revision(token)? != revision {
        return Err(CoreError::Conflict);
    }
    Ok(())
}
// Validate the entry before issuing a ticket. The OS adapter converts the
// validated address to its native URL type without choosing launch policy.
fn validate_address(value: &str) -> Result<(), CoreError> {
    if value.chars().any(char::is_control) {
        return Err(CoreError::InvalidArgument);
    }
    let (scheme, rest) = value
        .trim()
        .split_once("://")
        .ok_or(CoreError::InvalidArgument)?;
    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
    if !(scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
        || authority.is_empty()
        || authority.contains('@')
        || authority.contains('\\')
        || authority.chars().any(char::is_whitespace)
        || authority.as_bytes().windows(3).any(|escape| {
            escape[0] == b'%'
                && std::str::from_utf8(&escape[1..])
                    .ok()
                    .and_then(|hex| u8::from_str_radix(hex, 16).ok())
                    .is_some_and(|byte| byte.is_ascii_control() || byte.is_ascii_whitespace())
        })
    {
        return Err(CoreError::InvalidArgument);
    }
    let parsed = url::Url::parse(value.trim()).map_err(|_| CoreError::InvalidArgument)?;
    let allowed = parsed.has_host()
        && parsed.username().is_empty()
        && parsed.password().is_none()
        && parsed.port() != Some(0);
    drop(zeroize::Zeroizing::new(String::from(parsed)));
    if allowed {
        Ok(())
    } else {
        Err(CoreError::InvalidArgument)
    }
}

fn read(
    owner: u64,
    host: &Arc<CoreHost>,
    token: SessionToken,
    id: &str,
    revision: u64,
) -> Result<zeroize::Zeroizing<String>, CoreError> {
    current(owner, host, token, revision)?;
    let field = host.field_value(token, id, "URL");
    #[cfg(test)]
    if let Some(inject) = AFTER_READ.with(|hook| hook.borrow_mut().take()) {
        inject();
    }
    current(owner, host, token, revision)?;
    let mut field = field?;
    if field.epoch != token.epoch || field.revision != revision {
        return Err(CoreError::Conflict);
    }
    let value = zeroize::Zeroizing::new(std::mem::take(&mut field.value));
    if value.len() > crate::typed_history_reads::MAX_FIELD_VALUE_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    validate_address(&value)?;
    Ok(value)
}
pub(crate) fn prepare(
    owner: u64,
    session: u64,
    epoch: u64,
    id: String,
    revision: u64,
) -> Result<BridgeWebsiteLaunch, BridgeReadError> {
    if id.is_empty() || id.len() > 256 || id.contains('\0') {
        return Err(BridgeReadError::InvalidArgument);
    }
    let host = crate::hosts().get(owner).map_err(BridgeReadError::from)?;
    let token = SessionToken {
        handle: session,
        epoch,
    };
    current(owner, &host, token, revision).map_err(BridgeReadError::from)?;
    // Reserve the owner's slot before reading so an older read cannot publish
    // after a newer request replaces it or consumes its own ticket.
    let nonce = {
        let mut tickets = TICKETS.lock().map_err(|_| BridgeReadError::Internal)?;
        if !tickets.contains_key(&owner) && tickets.len() >= 16 {
            return Err(BridgeReadError::ResourceLimit);
        }
        let nonce = vault_application::allocate_handle().map_err(BridgeReadError::from)?;
        tickets.insert(
            owner,
            LaunchSlot {
                session,
                nonce,
                ticket: None,
            },
        );
        nonce
    };
    // Drop the bounded URL now. Consumption reads it again from the same revision.
    let validated = read(owner, &host, token, &id, revision).map(drop);
    let mut tickets = TICKETS.lock().map_err(|_| BridgeReadError::Internal)?;
    let slot = tickets.get_mut(&owner).filter(|slot| slot.nonce == nonce);
    if let Err(error) = validated {
        if slot.is_some() {
            tickets.remove(&owner);
        }
        return Err(BridgeReadError::from(error));
    }
    slot.ok_or(BridgeReadError::Conflict)?.ticket = Some(Ticket {
        epoch,
        revision,
        id,
    });
    Ok(BridgeWebsiteLaunch {
        epoch,
        revision,
        launch_token: nonce,
    })
}
pub(crate) type Consumer = unsafe extern "C" fn(*mut c_void, *const u8, usize, u64) -> u32;
/// No ticket/Core/HostRegistry mutex is held while invoking foreign code.
pub(crate) unsafe fn consume(
    owner: u64,
    token: SessionToken,
    nonce: u64,
    consumer: Consumer,
    context: *mut c_void,
) -> Result<(), crate::Status> {
    let (session, ticket) = {
        let mut tickets = TICKETS.lock().map_err(|_| crate::Status::Internal)?;
        if tickets
            .get(&owner)
            .is_none_or(|slot| slot.nonce != nonce || slot.ticket.is_none())
        {
            return Err(crate::Status::NotFound);
        }
        let slot = tickets.remove(&owner).ok_or(crate::Status::NotFound)?;
        (slot.session, slot.ticket.ok_or(crate::Status::NotFound)?)
    };
    if session != token.handle || ticket.epoch != token.epoch {
        return Err(crate::Status::StaleEpoch);
    }
    let host = crate::hosts().get(owner).map_err(crate::Status::from)?;
    let mut value =
        read(owner, &host, token, &ticket.id, ticket.revision).map_err(crate::Status::from)?;
    // Rust re-checks the exact revision immediately before handing the address
    // to the OS adapter; the platform only converts and launches it.
    current(owner, &host, token, ticket.revision).map_err(crate::Status::from)?;
    let start = value.len() - value.trim_start().len();
    let scheme_end = value.find("://").ok_or(crate::Status::InvalidArgument)?;
    value[start..scheme_end].make_ascii_lowercase();
    let address = value.trim();
    let status = unsafe { consumer(context, address.as_ptr(), address.len(), ticket.revision) };
    match status {
        0 => Ok(()),
        1 => Err(crate::Status::InvalidArgument),
        2 => Err(crate::Status::InvalidHandle),
        3 => Err(crate::Status::Locked),
        4 => Err(crate::Status::StaleEpoch),
        5 => Err(crate::Status::AuthenticationFailed),
        6 => Err(crate::Status::InvalidDatabase),
        8 => Err(crate::Status::BufferTooSmall),
        12 => Err(crate::Status::InvalidKeyFile),
        7 => Err(crate::Status::UnsupportedFormat),
        9 => Err(crate::Status::ResourceLimit),
        10 => Err(crate::Status::Conflict),
        11 => Err(crate::Status::NotFound),
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        13 => Err(crate::Status::StorageUnavailable),
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        14 => Err(crate::Status::RecoveryRequired),
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        15 => Err(crate::Status::CommitUncertain),
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        16 => Err(crate::Status::BackupFailed),
        _ => Err(crate::Status::Internal),
    }
}
/// Effect flow (user decision 1): the UI submits `openEntryWebsite` with the
/// entry identity; Rust validates the session/revision, reads and checks the
/// address, and asks the platform for one `openUrl`. No ticket, no callback.
pub struct OpenWebsiteFlow;

impl OpenWebsiteFlow {
    pub fn boxed() -> Box<dyn crate::effect::Flow> {
        Box::new(Self)
    }
}

fn arg(args: &serde_json::Value, key: &str) -> Result<u64, crate::effect::EffectError> {
    args.get(key)
        .and_then(serde_json::Value::as_u64)
        .filter(|v| *v != 0)
        .ok_or(crate::effect::EffectError::InvalidArgument)
}

impl crate::effect::Flow for OpenWebsiteFlow {
    fn start(
        &mut self,
        args: &serde_json::Value,
    ) -> Result<crate::effect::FlowReply, crate::effect::EffectError> {
        use crate::effect::{Capability, EffectError, FlowReply};
        let owner = arg(args, "host")?;
        let token = SessionToken {
            handle: arg(args, "session")?,
            epoch: arg(args, "epoch")?,
        };
        let revision = args
            .get("revision")
            .and_then(serde_json::Value::as_u64)
            .ok_or(EffectError::InvalidArgument)?;
        let id = args
            .get("id")
            .and_then(serde_json::Value::as_str)
            .filter(|id| !id.is_empty() && id.len() <= 256 && !id.contains('\0'))
            .ok_or(EffectError::InvalidArgument)?;
        let Ok(host) = crate::hosts().get(owner) else {
            return Ok(FlowReply::Done(serde_json::json!({ "failure": "stale" })));
        };
        let mut value = match read(owner, &host, token, id, revision) {
            Ok(value) => value,
            Err(CoreError::InvalidArgument) => {
                return Ok(FlowReply::Done(
                    serde_json::json!({ "failure": "invalidAddress" }),
                ));
            }
            Err(_) => return Ok(FlowReply::Done(serde_json::json!({ "failure": "stale" }))),
        };
        let start = value.len() - value.trim_start().len();
        let scheme_end = value.find("://").ok_or(EffectError::InvalidArgument)?;
        value[start..scheme_end].make_ascii_lowercase();
        Ok(FlowReply::Effects(vec![(
            Capability::OpenUrl,
            serde_json::json!({ "url": value.trim() }),
        )]))
    }

    fn resume(
        &mut self,
        _: crate::effect::Capability,
        outcome: &crate::effect::Outcome,
    ) -> Result<crate::effect::FlowReply, crate::effect::EffectError> {
        use crate::effect::{FlowReply, Outcome};
        Ok(FlowReply::Done(match outcome {
            Outcome::Ok { .. } => serde_json::json!({ "opened": true }),
            Outcome::Unimplemented => serde_json::json!({ "failure": "unimplemented" }),
            _ => serde_json::json!({ "failure": "launchFailed" }),
        }))
    }
}

#[cfg(test)]
#[path = "typed_website_tests.rs"]
mod tests;
