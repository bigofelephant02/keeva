//! Typed ephemeral generation delegates all policy and randomness to existing ports.
use crate::api::{BridgeGeneratedPassword, BridgePasswordOptions, BridgeReadError};
use vault_application::{
    SessionToken,
    password::{phrase_entropy_floor, random_entropy_floor},
};
#[cfg(test)]
thread_local! {static AFTER_QUERY:std::cell::RefCell<Option<Box<dyn FnOnce()>>>=const{std::cell::RefCell::new(None)};}
enum Kind<'a> {
    Random(&'a BridgePasswordOptions),
    Phrase(u32),
}
fn generate(
    owner: u64,
    session: u64,
    epoch: u64,
    expected_revision: Option<u64>,
    kind: Kind<'_>,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    let host = crate::hosts().get(owner).map_err(BridgeReadError::from)?;
    let token = SessionToken {
        handle: session,
        epoch,
    };
    let revision = host
        .session_revision(token)
        .map_err(BridgeReadError::from)?;
    if expected_revision.is_some_and(|expected| expected != revision) {
        return Err(BridgeReadError::Conflict);
    }
    let (mut value, entropy_bits) = match kind {
        Kind::Random(options) => {
            let policy = vault_domain::PasswordOptions {
                length: options.length,
                classes: options.classes,
                exclude_similar: options.exclude_similar,
            };
            let bits =
                random_entropy_floor(policy, &options.excluded).map_err(BridgeReadError::from)?;
            (
                host.generate_password_excluding(
                    token,
                    policy,
                    &options.excluded,
                    &crate::password::SystemEntropy,
                )
                .map_err(BridgeReadError::from)?,
                bits,
            )
        }
        Kind::Phrase(words) => {
            let bits = phrase_entropy_floor(words).map_err(BridgeReadError::from)?;
            (
                host.generate_password_phrase(token, words, &crate::password::SystemEntropy)
                    .map_err(BridgeReadError::from)?,
                bits,
            )
        }
    };
    // Domain FieldValue also wipes failures inside Core's own final query gate.
    let mut guarded = zeroize::Zeroizing::new(BridgeGeneratedPassword {
        epoch: value.epoch,
        revision: value.revision,
        value: std::mem::take(&mut value.value),
        entropy_bits,
    });
    #[cfg(test)]
    if let Some(inject) = AFTER_QUERY.with(|hook| hook.borrow_mut().take()) {
        inject();
    }
    let current = crate::hosts().get(owner).map_err(BridgeReadError::from)?;
    if !std::sync::Arc::ptr_eq(&current, &host) {
        return Err(BridgeReadError::InvalidHandle);
    }
    if guarded.epoch != epoch
        || guarded.revision != revision
        || host
            .session_revision(token)
            .map_err(BridgeReadError::from)?
            != revision
    {
        return Err(BridgeReadError::Conflict);
    }
    Ok(BridgeGeneratedPassword {
        epoch: guarded.epoch,
        revision: guarded.revision,
        entropy_bits: guarded.entropy_bits,
        value: std::mem::take(&mut guarded.value),
    })
}
#[cfg(test)]
pub(crate) fn random(
    owner: u64,
    session: u64,
    epoch: u64,
    options: &BridgePasswordOptions,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    generate(owner, session, epoch, None, Kind::Random(options))
}
#[cfg(test)]
pub(crate) fn phrase(
    owner: u64,
    session: u64,
    epoch: u64,
    words: u32,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    generate(owner, session, epoch, None, Kind::Phrase(words))
}

pub(crate) fn draft(
    owner: u64,
    session: u64,
    epoch: u64,
    expected_revision: u64,
    options: Option<BridgePasswordOptions>,
    words: Option<u32>,
) -> Result<BridgeGeneratedPassword, BridgeReadError> {
    let options = options.map(zeroize::Zeroizing::new);
    let kind = match (options.as_deref(), words) {
        (Some(options), None) => Kind::Random(options),
        (None, Some(words)) => Kind::Phrase(words),
        _ => return Err(BridgeReadError::InvalidArgument),
    };
    generate(owner, session, epoch, Some(expected_revision), kind)
}
#[cfg(test)]
#[path = "typed_generator_tests.rs"]
mod tests;
