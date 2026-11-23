//! Typed TOTP projections never return stored setup secrets.
use crate::api::{BridgeEntryTotp, BridgeReadError, BridgeTotpAlgorithm, BridgeTotpMetadata};
use vault_application::SessionToken;
use vault_domain::{
    CoreError,
    totp::{MAX_TOTP_URI_BYTES, TotpAlgorithm, TotpConfig},
};
#[cfg(test)]
thread_local! {static AFTER_QUERY:std::cell::RefCell<Option<Box<dyn FnOnce()>>>=const{std::cell::RefCell::new(None)};}
pub(crate) fn validate(uri: &str) -> Result<Option<BridgeTotpMetadata>, BridgeReadError> {
    if uri.len() > MAX_TOTP_URI_BYTES {
        return Err(BridgeReadError::ResourceLimit);
    }
    Ok(TotpConfig::parse(uri)
        .ok()
        .map(|config| BridgeTotpMetadata {
            algorithm: match config.algorithm() {
                TotpAlgorithm::Sha1 => BridgeTotpAlgorithm::Sha1,
                TotpAlgorithm::Sha256 => BridgeTotpAlgorithm::Sha256,
                TotpAlgorithm::Sha512 => BridgeTotpAlgorithm::Sha512,
            },
            digits: config.digits(),
            period: config.period(),
        }))
}
/// The image reader reports all decoded text. Repeated detections of the same
/// text are acceptable, but distinct candidates must be resolved by the user.
pub(crate) fn unique_image_payload<T: AsRef<[u8]>>(
    mut candidates: impl Iterator<Item = T>,
) -> Result<T, crate::Status> {
    use crate::Status;
    let first = candidates.next().ok_or(Status::NotFound)?;
    if candidates.any(|value| value.as_ref() != first.as_ref()) {
        return Err(Status::InvalidArgument);
    }
    if first.as_ref().len() > MAX_TOTP_URI_BYTES {
        return Err(Status::ResourceLimit);
    }
    Ok(first)
}

pub(crate) fn prepare_setup(input: &str) -> Result<Option<String>, BridgeReadError> {
    const PREFIX: &str = "otpauth://totp/Keelune?secret=";
    let input = input.trim();
    if input.len() > MAX_TOTP_URI_BYTES {
        return Err(BridgeReadError::ResourceLimit);
    }
    if input.starts_with("otpauth://") {
        return Ok(validate(input)?.map(|_| input.to_owned()));
    }
    let mut uri = zeroize::Zeroizing::new(String::from(PREFIX));
    for character in input.chars().filter(|character| !character.is_whitespace()) {
        let character = character.to_ascii_uppercase();
        if !matches!(character, 'A'..='Z' | '2'..='7' | '=') {
            return Ok(None);
        }
        uri.push(character);
    }
    Ok(validate(&uri)?.map(|_| std::mem::take(&mut *uri)))
}

pub(crate) fn query(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    id: &str,
    expected: u64,
    time: Option<u64>,
) -> Result<Option<BridgeEntryTotp>, BridgeReadError> {
    let read = |sampled_at| query_at(host_handle, session_handle, epoch, id, expected, sampled_at);
    match time {
        Some(sampled_at) => read(sampled_at),
        None => current_code(read, || {
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|time| time.as_secs())
                .map_err(|_| BridgeReadError::Internal)
        }),
    }
}

fn current_code(
    mut read: impl FnMut(u64) -> Result<Option<BridgeEntryTotp>, BridgeReadError>,
    mut now: impl FnMut() -> Result<u64, BridgeReadError>,
) -> Result<Option<BridgeEntryTotp>, BridgeReadError> {
    for _ in 0..2 {
        let mut code = zeroize::Zeroizing::new(read(now()?)?);
        let Some(value) = code.as_ref() else {
            return Ok(None);
        };
        let start = value.valid_until.saturating_sub(u64::from(value.period));
        if (start..value.valid_until).contains(&now()?) {
            return Ok(code.take());
        }
    }
    Ok(None)
}

fn query_at(
    host_handle: u64,
    session_handle: u64,
    epoch: u64,
    id: &str,
    expected: u64,
    sampled_at: u64,
) -> Result<Option<BridgeEntryTotp>, BridgeReadError> {
    if id.is_empty() || id.len() > 256 || id.contains('\0') {
        return Err(BridgeReadError::InvalidArgument);
    }
    let host = crate::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    let token = SessionToken {
        handle: session_handle,
        epoch,
    };
    let detail = host
        .entry_detail(token, id)
        .map_err(BridgeReadError::from)?;
    if detail.revision != expected {
        return Err(BridgeReadError::Conflict);
    }
    let mut value = zeroize::Zeroizing::new(
        if detail
            .fields
            .iter()
            .any(|field| field.name == "otp" && !field.empty)
        {
            match host.entry_totp(token, id, sampled_at) {
                Ok(mut value) => {
                    let mut code = zeroize::Zeroizing::new(std::mem::take(&mut value.code));
                    if value.revision != expected {
                        return Err(BridgeReadError::Conflict);
                    }
                    let valid_until = sampled_at
                        .checked_add(u64::from(value.expires_in))
                        .filter(|deadline| *deadline <= i64::MAX as u64)
                        .ok_or(BridgeReadError::InvalidArgument)?;
                    Some(BridgeEntryTotp {
                        epoch: value.epoch,
                        revision: value.revision,
                        code: std::mem::take(&mut *code),
                        digits: value.digits,
                        period: value.period,
                        expires_in: value.expires_in,
                        sampled_at,
                        valid_until,
                    })
                }
                Err(
                    CoreError::InvalidArgument
                    | CoreError::ResourceLimit
                    | CoreError::UnsupportedFormat,
                ) => None,
                Err(error) => return Err(BridgeReadError::from(error)),
            }
        } else {
            None
        },
    );
    #[cfg(test)]
    if let Some(inject) = AFTER_QUERY.with(|hook| hook.borrow_mut().take()) {
        inject();
    }
    let current = crate::hosts()
        .get(host_handle)
        .map_err(BridgeReadError::from)?;
    if !std::sync::Arc::ptr_eq(&current, &host) {
        return Err(BridgeReadError::InvalidHandle);
    }
    if host
        .session_revision(token)
        .map_err(BridgeReadError::from)?
        != expected
    {
        return Err(BridgeReadError::Conflict);
    }
    // Ownership passes to the plain generated transport only on success.
    // All earlier errors (including clock overflow and late revocation) wipe.
    Ok(value.take())
}
#[cfg(test)]
#[path = "typed_totp_tests.rs"]
mod tests;
