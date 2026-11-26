//! Entry URL launch as an effect flow: Rust validates and reads the address,
//! the platform runs one openUrl. No value crosses Dart.
use std::sync::Arc;
use vault_application::{CoreHost, SessionToken};
use vault_domain::CoreError;

#[cfg(test)]
thread_local! {static AFTER_READ:std::cell::RefCell<Option<Box<dyn FnOnce()>>>=const{std::cell::RefCell::new(None)};}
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
