use crate::{
    api::{BridgeClipboardCopyOutcome, BridgeClipboardWindow, BridgeReadError},
    interaction_policy::{CLIPBOARD_LIFETIMES, DEFAULT_CLIPBOARD_LIFETIME},
};
use std::future::Future;
use zeroize::Zeroizing;

pub(crate) async fn handoff<Observation, Receipt>(
    mut value: Zeroizing<String>,
    is_current: impl Fn() -> Observation,
    validate: impl Fn() -> Result<(), BridgeReadError>,
    copy: impl FnOnce(String) -> Receipt,
) -> Result<BridgeClipboardCopyOutcome, BridgeReadError>
where
    Observation: Future<Output = bool>,
    Receipt: Future<Output = bool>,
{
    use BridgeClipboardCopyOutcome::*;
    if !is_current().await {
        return Ok(Revoked);
    }
    validate()?;
    if value.len() > vault_domain::MAX_INTERACTIVE_FIELD_BYTES {
        return Err(BridgeReadError::ResourceLimit);
    }
    let copied = copy(std::mem::take(&mut *value)).await;
    if !is_current().await {
        return Ok(Revoked);
    }
    validate()?;
    Ok(if copied { Copied } else { Unavailable })
}

pub(crate) fn prepare(
    now: u64,
    lifetime: Option<u32>,
    not_before: Option<u64>,
    not_after: Option<u64>,
) -> Result<BridgeClipboardWindow, BridgeReadError> {
    let lifetime = lifetime.unwrap_or(DEFAULT_CLIPBOARD_LIFETIME);
    if !CLIPBOARD_LIFETIMES.contains(&lifetime) {
        return Err(BridgeReadError::InvalidArgument);
    }
    let deadline = now
        .checked_add(u64::from(lifetime))
        .ok_or(BridgeReadError::InvalidArgument)?;
    let (start, end) = match (not_before, not_after) {
        (None, None) => (now, deadline),
        (Some(start), Some(end)) if start <= now && now < end => (start, end.min(deadline)),
        _ => return Err(BridgeReadError::StaleEpoch),
    };
    Ok(BridgeClipboardWindow {
        not_before: start,
        not_after: end,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uses_earlier_clipboard_and_totp_deadlines() {
        assert_eq!(prepare(100, Some(30), None, None).unwrap().not_after, 130);
        assert_eq!(
            prepare(100, Some(60), Some(90), Some(110))
                .unwrap()
                .not_after,
            110
        );
        assert_eq!(
            prepare(100, Some(15), Some(90), Some(130))
                .unwrap()
                .not_after,
            115
        );
        assert!(prepare(100, Some(30), Some(90), Some(100)).is_err());
        assert!(prepare(100, Some(30), None, Some(130)).is_err());
        assert!(prepare(100, Some(5), None, None).is_err());
    }
}
