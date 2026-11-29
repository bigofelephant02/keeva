//! Reauthenticates the original and prepares a candidate with replacement factors.
use keepass::db::Times;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use crate::kdbx::{MAX_DATABASE_BYTES, MAX_PASSWORD_BYTES, ReadError, canonical_keyfile};

use super::{CertifiedSource, PreparedCandidate, WriteError, key_with_factors};

#[derive(Clone, Copy)]
enum KeyFileChange<'a> {
    Keep,
    Remove,
    Replace(&'a [u8]),
}

#[derive(Clone, Copy)]
struct CredentialChange<'a> {
    password: &'a str,
    confirmation: &'a str,
    key_file: KeyFileChange<'a>,
}

#[derive(Debug, PartialEq, Eq)]
enum CredentialError {
    Current(WriteError),
    EmptyPassword,
    PasswordTooLong,
    ConfirmationMismatch,
    InvalidReplacementKeyFile,
    NoChanges,
    Write(WriteError),
}

fn prepare_credentials(
    encrypted: &[u8],
    current_password: &str,
    current_key_file: Option<&[u8]>,
    change: CredentialChange<'_>,
) -> Result<PreparedCandidate, CredentialError> {
    if encrypted.len() > MAX_DATABASE_BYTES {
        return Err(CredentialError::Current(WriteError::Read(
            ReadError::TooLarge,
        )));
    }
    if current_password.len() > MAX_PASSWORD_BYTES {
        return Err(CredentialError::Current(WriteError::Read(
            ReadError::PasswordTooLong,
        )));
    }
    if change.password.is_empty() {
        return Err(CredentialError::EmptyPassword);
    }
    if change.password.len() > MAX_PASSWORD_BYTES || change.confirmation.len() > MAX_PASSWORD_BYTES
    {
        return Err(CredentialError::PasswordTooLong);
    }
    if change.confirmation != change.password {
        return Err(CredentialError::ConfirmationMismatch);
    }
    let current_key_file = current_key_file
        .map(canonical_keyfile)
        .transpose()
        .map_err(|error| CredentialError::Current(WriteError::Read(error)))?;
    let current_factor = current_key_file.as_ref().map(|value| value.as_str());
    let new_key_file = match change.key_file {
        KeyFileChange::Replace(raw) => {
            Some(canonical_keyfile(raw).map_err(|_| CredentialError::InvalidReplacementKeyFile)?)
        }
        KeyFileChange::Keep | KeyFileChange::Remove => None,
    };
    let new_factor = match change.key_file {
        KeyFileChange::Keep => current_factor,
        KeyFileChange::Remove => None,
        KeyFileChange::Replace(_) => new_key_file.as_ref().map(|value| value.as_str()),
    };
    let current_digest = Zeroizing::new(Sha256::digest(current_password.as_bytes()).into());
    let source = CertifiedSource::open(encrypted, &current_digest, current_factor)
        .map_err(CredentialError::Current)?;
    if current_password == change.password && current_factor == new_factor {
        return Err(CredentialError::NoChanges);
    }
    let new_digest = Zeroizing::new(Sha256::digest(change.password.as_bytes()).into());
    let key = key_with_factors(&new_digest, new_factor)
        .map_err(|_| CredentialError::InvalidReplacementKeyFile)?;
    drop((current_digest, new_digest, current_key_file, new_key_file));
    source
        .prepare_using(Some(key), |db| {
            db.meta.master_key_changed = Some(Times::now());
            Ok(())
        })
        .map_err(CredentialError::Write)
}

#[cfg(test)]
mod tests;
