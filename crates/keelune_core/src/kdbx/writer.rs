//! Authenticates and certifies an original before preparing an encrypted candidate.
//! This module performs no file I/O.
use std::{
    cell::Cell,
    io::{self, Write},
};

use keepass::{
    Database, DatabaseKey,
    db::{DatabaseSaveError, Kdbx4SaveLimits},
};
use sha2::{Digest, Sha256};

use super::{
    CoreError, DECODE_GATE, MAX_DATABASE_BYTES, MAX_PARSE_BYTES, ReadError, key_with_factors,
    payload, read_with_audit,
};

pub(super) mod eligibility;
pub(crate) mod history;
pub(crate) mod vault_settings;

/// Authenticated source data that the pinned codec cannot safely write.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum WriteRestriction {
    UnmodeledData,
    AmbiguousKeys,
    UnresolvedReferences,
    UnsupportedModel,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum WriteError {
    Read(ReadError),
    Restricted(WriteRestriction),
    ResourceLimit,
    SourceChanged,
    Edit,
    Encode,
    Verification,
}

pub(crate) struct CertifiedSource {
    database: Database,
    key: DatabaseKey,
    source_sha256: [u8; 32],
}

pub(crate) struct PreparedCandidate {
    encrypted: Vec<u8>,
    source_sha256: [u8; 32],
}

impl CertifiedSource {
    pub(crate) fn prepare_credential_candidate(
        self,
        digest: &[u8; 32],
        canonical_keyfile: Option<&str>,
    ) -> Result<PreparedCandidate, WriteError> {
        let replacement = key_with_factors(digest, canonical_keyfile).map_err(WriteError::Read)?;
        self.prepare_using(Some(replacement), |database| {
            database.meta.master_key_changed = Some(keepass::db::Times::now());
            Ok(())
        })
    }

    pub(crate) fn open(
        encrypted: &[u8],
        password_digest: &[u8; 32],
        canonical_keyfile: Option<&str>,
    ) -> Result<Self, WriteError> {
        if encrypted.len() > MAX_DATABASE_BYTES {
            return Err(WriteError::Read(ReadError::TooLarge));
        }
        let key = key_with_factors(password_digest, canonical_keyfile).map_err(WriteError::Read)?;
        let database = read_certified(encrypted, key.clone(), MAX_PARSE_BYTES)?;
        database
            .validate_kdbx4_write_version()
            .map_err(encode_error)?;
        Ok(Self {
            database,
            key,
            source_sha256: Sha256::digest(encrypted).into(),
        })
    }

    pub(crate) fn prepare(
        self,
        edit: impl FnOnce(&mut Database) -> Result<(), WriteError>,
    ) -> Result<PreparedCandidate, WriteError> {
        self.prepare_using(None, edit)
    }

    fn prepare_using(
        self,
        replacement_key: Option<DatabaseKey>,
        edit: impl FnOnce(&mut Database) -> Result<(), WriteError>,
    ) -> Result<PreparedCandidate, WriteError> {
        let Self {
            mut database,
            key,
            source_sha256,
        } = self;
        let key = replacement_key.unwrap_or(key);
        let original_config = database.config.clone();
        let root = database.root().id();
        edit(&mut database)?;
        if database.config != original_config || database.root().id() != root {
            return Err(WriteError::SourceChanged);
        }

        // Both write conversion and verification coexist with the edited model.
        let budget = database
            .heap_allocation_charge()
            .and_then(|charge| MAX_PARSE_BYTES.checked_sub(charge))
            .ok_or(WriteError::ResourceLimit)?;
        let encrypted = encode(&database, key.clone(), budget)?;
        let verified = read_certified(&encrypted, key, budget).map_err(|error| match error {
            WriteError::Read(ReadError::ResourceLimit) | WriteError::ResourceLimit => {
                WriteError::ResourceLimit
            }
            _ => WriteError::Verification,
        })?;
        if !database.kdbx4_roundtrip_matches(verified) {
            return Err(WriteError::Verification);
        }
        Ok(PreparedCandidate {
            encrypted,
            source_sha256,
        })
    }
}

impl PreparedCandidate {
    pub(crate) fn encrypted_bytes(&self) -> &[u8] {
        &self.encrypted
    }

    pub(crate) fn source_sha256(&self) -> &[u8; 32] {
        &self.source_sha256
    }
}

fn read_certified(
    encrypted: &[u8],
    key: DatabaseKey,
    parse_bytes: usize,
) -> Result<Database, WriteError> {
    let restriction = Cell::new(None);
    let database = read_with_audit(encrypted, key, |data| {
        let assessment = payload::assess(data, true)?;
        if assessment.charge > parse_bytes {
            return Err(CoreError::ResourceLimit);
        }
        let issue = eligibility::header(encrypted)
            .err()
            .map(|_| WriteRestriction::UnmodeledData)
            .or(assessment.restriction);
        if let Some(issue) = issue {
            restriction.set(Some(issue));
            return Err(CoreError::UnsupportedFormat);
        }
        Ok(())
    });
    database.map_err(|error| match restriction.get() {
        Some(issue) => WriteError::Restricted(issue),
        None => WriteError::Read(error),
    })
}

fn encode(
    database: &Database,
    key: DatabaseKey,
    conversion_bytes: usize,
) -> Result<Vec<u8>, WriteError> {
    let mut out = EncryptedBuffer::default();
    {
        // The KDF is already subject to the original source's preflight limits.
        let _permit = DECODE_GATE
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        database
            .save_kdbx4_limited(
                &mut out,
                key,
                Kdbx4SaveLimits {
                    conversion_bytes,
                    xml_bytes: payload::MAX_XML_BYTES,
                    payload_bytes: payload::MAX_PAYLOAD_BYTES,
                    compressed_bytes: MAX_DATABASE_BYTES,
                },
            )
            .map_err(encode_error)?;
    }
    Ok(out.0)
}

fn encode_error(error: DatabaseSaveError) -> WriteError {
    match error {
        DatabaseSaveError::ResourceLimit => WriteError::ResourceLimit,
        DatabaseSaveError::UnsupportedVersion => {
            WriteError::Restricted(WriteRestriction::UnsupportedModel)
        }
        _ => WriteError::Encode,
    }
}

#[derive(Default)]
struct EncryptedBuffer(Vec<u8>);

impl Write for EncryptedBuffer {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        let required = self.0.len() + bytes.len();
        if required > MAX_DATABASE_BYTES {
            return Err(io::ErrorKind::FileTooLarge.into());
        }
        if required > self.0.capacity() {
            // Bound the staging allocation as well as the written length.
            let capacity = required
                .max(2 * self.0.capacity())
                .clamp(4096, MAX_DATABASE_BYTES);
            self.0
                .try_reserve_exact(capacity - self.0.len())
                .map_err(|_| io::ErrorKind::FileTooLarge)?;
            if self.0.capacity() > MAX_DATABASE_BYTES {
                return Err(io::ErrorKind::FileTooLarge.into());
            }
        }
        self.0.extend_from_slice(bytes);
        Ok(bytes.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

#[cfg(test)]
mod tests;
