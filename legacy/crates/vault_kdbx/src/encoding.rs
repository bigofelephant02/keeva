//! Bounded candidate serialization shared by formal and fixture encoders.
use super::*;
use std::io::{self, Write};
pub(super) struct EncryptedBuffer {
    pub(super) bytes: Vec<u8>,
    pub(super) limit_hit: bool,
}
impl Write for EncryptedBuffer {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        if bytes.len() > MAX_DATABASE_BYTES.saturating_sub(self.bytes.len()) {
            self.limit_hit = true;
            return Err(io::Error::other("encrypted output limit"));
        }
        let required = self.bytes.len() + bytes.len();
        if required > self.bytes.capacity() {
            // Streamed writes need amortized growth, capped before allocation
            // so Vec's normal doubling cannot cross the owned-output quota.
            let target = required
                .max(self.bytes.capacity().saturating_mul(2))
                .clamp(4096, MAX_DATABASE_BYTES);
            if self
                .bytes
                .try_reserve_exact(target - self.bytes.len())
                .is_err()
                || self.bytes.capacity() > MAX_DATABASE_BYTES
            {
                self.limit_hit = true;
                return Err(io::Error::other("encrypted output capacity limit"));
            }
        }
        self.bytes.extend_from_slice(bytes);
        Ok(bytes.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}
pub(super) fn encode_with_key(
    document: &KdbxDocument,
    key_factory: impl FnOnce() -> Result<DatabaseKey, CoreError>,
    budget: std::sync::Arc<resident::Budget>,
    working: std::sync::Arc<resident::Budget>,
    admitted: impl FnOnce(),
    work_admitted: impl FnOnce(),
) -> Result<Vec<u8>, CoreError> {
    let encode_permit = DECODE_GATE.lock().map_err(|_| CoreError::Internal)?;
    let work = working.reserve(work_budget::encode_charge(
        &document.database.config.kdf_config,
    )?)?;
    work_admitted();
    let key = key_factory()?;
    // Before vendor KDF/output/DTO allocation; retain until every vendor
    // conversion owner has been destroyed, including failures.
    let conversion_charge = document
        .database
        .xml_write_allocation_charge()
        .ok_or(CoreError::ResourceLimit)?;
    let conversion = budget.reserve(conversion_charge)?;
    admitted();
    let mut output = EncryptedBuffer {
        bytes: Vec::new(),
        limit_hit: false,
    };
    document
        .database
        .save_kdbx4_limited(
            &mut output,
            key,
            keepass::db::Kdbx4SaveLimits {
                conversion_bytes: conversion_budget::DOCUMENT_BYTES,
                xml_bytes: payload::MAX_XML_BYTES,
                payload_bytes: payload::MAX_PAYLOAD_BYTES,
                compressed_bytes: MAX_DATABASE_BYTES,
            },
        )
        .map_err(|error| {
            if output.limit_hit || matches!(error, keepass::db::DatabaseSaveError::ResourceLimit) {
                CoreError::ResourceLimit
            } else if matches!(error, keepass::db::DatabaseSaveError::UnsupportedVersion) {
                CoreError::UnsupportedFormat
            } else {
                CoreError::InvalidDatabase
            }
        })?;
    drop(conversion);
    drop(work);
    drop(encode_permit);
    Ok(output.bytes)
}
