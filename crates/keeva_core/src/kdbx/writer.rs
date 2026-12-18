//! Authenticates and certifies an original before preparing an encrypted candidate.
//! This module performs no file I/O.
use std::{
    cell::Cell,
    io::{self, Write},
};

use keepass::{
    Database, DatabaseKey,
    db::{DatabaseSaveError, Kdbx4SaveLimits, Kdbx4TransformedKey},
};
use sha2::{Digest, Sha256};

use super::{
    CoreError, DECODE_GATE, MAX_DATABASE_BYTES, MAX_PARSE_BYTES, ReadError, key_with_factors,
    payload, read_with_audit_cached,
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
    resident_charge: usize,
}

pub(crate) struct PreparedCandidate {
    encrypted: Vec<u8>,
    source_sha256: [u8; 32],
    kdf_key: Kdbx4TransformedKey,
    verified: Option<Box<Database>>,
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

    #[cfg(test)]
    pub(crate) fn open(
        encrypted: &[u8],
        password_digest: &[u8; 32],
        canonical_keyfile: Option<&str>,
    ) -> Result<Self, WriteError> {
        Self::open_with_resident_charge(encrypted, password_digest, canonical_keyfile, 0)
    }

    #[cfg(test)]
    pub(crate) fn open_with_resident_charge(
        encrypted: &[u8],
        password_digest: &[u8; 32],
        canonical_keyfile: Option<&str>,
        resident_charge: usize,
    ) -> Result<Self, WriteError> {
        Self::open_cached_with_resident_charge(
            encrypted,
            password_digest,
            canonical_keyfile,
            None,
            resident_charge,
        )
    }

    /// Opens and certifies a source candidate while charging `resident_charge` (from any
    /// coexisting unlocked `Database`) against [`MAX_PARSE_BYTES`].
    pub(crate) fn open_cached_with_resident_charge(
        encrypted: &[u8],
        password_digest: &[u8; 32],
        canonical_keyfile: Option<&str>,
        cached: Option<&Kdbx4TransformedKey>,
        resident_charge: usize,
    ) -> Result<Self, WriteError> {
        if encrypted.len() > MAX_DATABASE_BYTES {
            return Err(WriteError::Read(ReadError::TooLarge));
        }
        let parse_budget = MAX_PARSE_BYTES
            .checked_sub(resident_charge)
            .ok_or(WriteError::ResourceLimit)?;
        let key = key_with_factors(password_digest, canonical_keyfile).map_err(WriteError::Read)?;
        let database = read_certified(encrypted, key.clone(), parse_budget, cached)?;
        let source_charge = database
            .heap_allocation_charge()
            .ok_or(WriteError::ResourceLimit)?;
        if resident_charge
            .checked_add(source_charge)
            .is_none_or(|total| total > MAX_PARSE_BYTES)
        {
            return Err(WriteError::ResourceLimit);
        }
        database
            .validate_kdbx4_write_version()
            .map_err(encode_error)?;
        Ok(Self {
            database,
            key,
            source_sha256: Sha256::digest(encrypted).into(),
            resident_charge,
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
            resident_charge,
        } = self;
        let key = replacement_key.unwrap_or(key);
        let original_config = database.config.clone();
        let root = database.root().id();
        edit(&mut database)?;
        if database.config != original_config || database.root().id() != root {
            return Err(WriteError::SourceChanged);
        }
        drop(original_config);

        // Resident unlocked DB and edited source coexist with write conversion and then
        // sequentially with verification decoding without cloning the verified model.
        let source_charge = database
            .heap_allocation_charge()
            .ok_or(WriteError::ResourceLimit)?;
        let total_resident = resident_charge
            .checked_add(source_charge)
            .ok_or(WriteError::ResourceLimit)?;
        let budget = MAX_PARSE_BYTES
            .checked_sub(total_resident)
            .ok_or(WriteError::ResourceLimit)?;
        let (encrypted, kdf_key) = encode(&database, key.clone(), budget)?;
        // The cache replaces only this key derivation. The verifier still checks the headers,
        // HMACs, ciphers, payload limits, XML, and lossless model equality.
        let (verified, _) = read_certified_cached(&encrypted, key, budget, Some(&kdf_key))
            .map_err(|error| match error {
                WriteError::Read(ReadError::ResourceLimit) | WriteError::ResourceLimit => {
                    WriteError::ResourceLimit
                }
                _ => WriteError::Verification,
            })?;
        if !database.kdbx4_roundtrip_matches(&verified) {
            return Err(WriteError::Verification);
        }
        let verified = verified
            .heap_allocation_charge()
            .and_then(|charge| resident_charge.checked_add(charge))
            .is_some_and(|total| total <= MAX_PARSE_BYTES)
            .then(|| Box::new(verified));
        Ok(PreparedCandidate {
            encrypted,
            source_sha256,
            kdf_key,
            verified,
        })
    }
}

impl PreparedCandidate {
    pub(crate) fn encrypted_bytes(&self) -> &[u8] {
        &self.encrypted
    }

    pub(crate) fn into_parts(self) -> (Vec<u8>, Option<Box<Database>>) {
        (self.encrypted, self.verified)
    }

    pub(crate) fn source_sha256(&self) -> &[u8; 32] {
        &self.source_sha256
    }

    pub(crate) fn kdf_key(&self) -> &Kdbx4TransformedKey {
        &self.kdf_key
    }
}

fn read_certified(
    encrypted: &[u8],
    key: DatabaseKey,
    parse_bytes: usize,
    cached: Option<&Kdbx4TransformedKey>,
) -> Result<Database, WriteError> {
    read_certified_cached(encrypted, key, parse_bytes, cached).map(|(database, _)| database)
}

fn read_certified_cached(
    encrypted: &[u8],
    key: DatabaseKey,
    parse_bytes: usize,
    cached: Option<&Kdbx4TransformedKey>,
) -> Result<(Database, Kdbx4TransformedKey), WriteError> {
    let restriction = Cell::new(None);
    let result = read_with_audit_cached(
        encrypted,
        key,
        |data| {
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
        },
        cached,
    );
    let (database, kdf_key) = result.map_err(|error| match restriction.get() {
        Some(issue) => WriteError::Restricted(issue),
        None if error == ReadError::ResourceLimit => WriteError::ResourceLimit,
        None => WriteError::Read(error),
    })?;
    if database
        .heap_allocation_charge()
        .is_none_or(|charge| charge > parse_bytes)
    {
        return Err(WriteError::ResourceLimit);
    }
    Ok((database, kdf_key))
}

pub(super) fn encode(
    database: &Database,
    key: DatabaseKey,
    conversion_bytes: usize,
) -> Result<(Vec<u8>, Kdbx4TransformedKey), WriteError> {
    let mut out = EncryptedBuffer::default();
    let kdf_key = {
        // The KDF is already subject to the original source's preflight limits.
        let _permit = DECODE_GATE
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        database
            .save_kdbx4_limited_with_key(
                &mut out,
                key,
                Kdbx4SaveLimits {
                    conversion_bytes,
                    xml_bytes: payload::MAX_XML_BYTES,
                    payload_bytes: payload::MAX_PAYLOAD_BYTES,
                    compressed_bytes: MAX_DATABASE_BYTES,
                },
            )
            .map_err(encode_error)?
    };
    Ok((out.0, kdf_key))
}

fn encode_error(error: DatabaseSaveError) -> WriteError {
    match error {
        DatabaseSaveError::ResourceLimit => WriteError::ResourceLimit,
        DatabaseSaveError::UnsupportedVersion(_) => {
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
