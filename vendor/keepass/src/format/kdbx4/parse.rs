//! Parse the kdbx4 format

use std::convert::{TryFrom, TryInto};

use thiserror::Error;
use zeroize::Zeroizing;

use crate::{
    config::{CompressionConfig, DatabaseConfig, InnerCipherConfig, KdfConfig, OuterCipherConfig},
    crypt::{self, ciphers::Cipher},
    db::{Database, DatabaseFormatError, DatabaseOpenError, Value},
    format::{
        hmac_block_stream,
        kdbx4::{
            KDBX4OuterHeader, HEADER_COMMENT, HEADER_COMPRESSION_ID, HEADER_ENCRYPTION_IV, HEADER_END,
            HEADER_KDF_PARAMS, HEADER_MASTER_SEED, HEADER_OUTER_ENCRYPTION_ID, HEADER_PUBLIC_CUSTOM_DATA,
            INNER_HEADER_BINARY_ATTACHMENTS, INNER_HEADER_END, INNER_HEADER_RANDOM_STREAM_ID,
            INNER_HEADER_RANDOM_STREAM_KEY,
        },
        variant_dictionary::VariantDictionary,
        DatabaseVersion,
    },
    key::{DatabaseKey, DatabaseKeyError},
};

use super::KDBX4InnerHeader;
use crate::db::Kdbx4ReadLimits;

pub(crate) fn parse_kdbx4_limited_cached(
    data: &[u8],
    db_key: &DatabaseKey,
    limits: &Kdbx4ReadLimits<'_>,
    cached: Option<&super::Kdbx4TransformedKey>,
) -> Result<(Database, super::Kdbx4TransformedKey), DatabaseOpenError> {
    let (config, attachments, mut decryptor, xml, kdf_key) =
        decrypt_kdbx4_impl(data, db_key, Some(limits), cached)?;
    let mut db = crate::format::xml_db::parse_xml_limited(
        &xml, attachments, &mut *decryptor, Some(limits.binary_bytes),
    ).map_err(|error| {
        use crate::format::xml_db::{ParseXmlError, entry::UnprotectError};
        if matches!(&error, ParseXmlError::Unprotect(UnprotectError::Io(io)) if io.kind() == std::io::ErrorKind::FileTooLarge) {
            DatabaseOpenError::ResourceLimit
        } else {
            DatabaseOpenError::Format(DatabaseFormatError::Kdbx4(Kdbx4OpenError::Xml(error)))
        }
    })?;
    db.config = config;
    Ok((db, kdf_key))
}

/// Open, decrypt and parse a KeePass database from a source and key elements
pub(crate) fn parse_kdbx4(data: &[u8], db_key: &DatabaseKey) -> Result<Database, DatabaseOpenError> {
    let (config, header_attachments, mut inner_decryptor, xml) = decrypt_kdbx4(data, db_key)?;

    let mut db = crate::format::xml_db::parse_xml_limited(&xml, header_attachments, &mut *inner_decryptor, None)
        .map_err(|e| DatabaseOpenError::Format(DatabaseFormatError::Kdbx4(Kdbx4OpenError::Xml(e))))?;

    db.config = config;

    Ok(db)
}

/// Open and decrypt a KeePass KDBX4 database from a source and key elements
#[allow(clippy::type_complexity)]
pub(crate) fn decrypt_kdbx4(
    data: &[u8],
    db_key: &DatabaseKey,
) -> Result<(DatabaseConfig, Vec<Value<Vec<u8>>>, Box<dyn Cipher>, Zeroizing<Vec<u8>>), DatabaseOpenError> {
    let (config, attachments, decryptor, xml, _) = decrypt_kdbx4_impl(data, db_key, None, None)?;
    Ok((config, attachments, decryptor, xml))
}

#[allow(clippy::type_complexity)]
fn decrypt_kdbx4_impl(
    data: &[u8],
    db_key: &DatabaseKey,
    limits: Option<&Kdbx4ReadLimits<'_>>,
    cached: Option<&super::Kdbx4TransformedKey>,
) -> Result<
    (
        DatabaseConfig,
        Vec<Value<Vec<u8>>>,
        Box<dyn Cipher>,
        Zeroizing<Vec<u8>>,
        super::Kdbx4TransformedKey,
    ),
    DatabaseOpenError,
> {
    let version = DatabaseVersion::parse(data)?;

    // parse header
    let (outer_header, inner_header_start) = parse_outer_header(data)
        .map_err(|e| DatabaseOpenError::Format(DatabaseFormatError::Kdbx4(Kdbx4OpenError::OuterHeader(e))))?;

    // split file into segments:
    //      header_data         - The outer header data
    //      header_sha256       - A Sha256 hash of header_data (for verification of header integrity)
    //      header_hmac         - A HMAC of the header_data (for verification of the key_elements)
    //      hmac_block_stream   - A HMAC-verified block stream of encrypted and compressed blocks
    let header_data = data
        .get(0..inner_header_start)
        .ok_or(DatabaseOpenError::UnexpectedEof)?;

    let sha_end = inner_header_start
        .checked_add(32)
        .ok_or(DatabaseOpenError::UnexpectedEof)?;
    let hmac_end = inner_header_start
        .checked_add(64)
        .ok_or(DatabaseOpenError::UnexpectedEof)?;

    let header_sha256 = data
        .get(inner_header_start..sha_end)
        .ok_or(DatabaseOpenError::UnexpectedEof)?;

    let header_hmac = data
        .get(sha_end..hmac_end)
        .ok_or(DatabaseOpenError::UnexpectedEof)?;

    let hmac_block_stream = data
        .get(hmac_end..)
        .ok_or(DatabaseOpenError::UnexpectedEof)?;

    // verify header
    if header_sha256 != crypt::calculate_sha256(&[header_data]).as_slice() {
        return Err(DatabaseOpenError::Format(DatabaseFormatError::Kdbx4(
            Kdbx4OpenError::HeaderHashMismatch,
        )));
    }

    #[cfg(feature = "challenge_response")]
    let db_key = db_key.clone().perform_challenge(&outer_header.kdf_seed)?;

    // derive master key from composite key, transform_seed, transform_rounds and master_seed
    let key_elements = db_key.get_key_elements()?;
    let key_elements_refs: Vec<&[u8]> = key_elements.iter().map(|v| &v[..]).collect();
    let composite_key = crypt::calculate_sha256(&key_elements_refs);
    drop(key_elements_refs);
    drop(key_elements);
    let transformed_key = match cached.filter(|entry| {
        entry.matches(&outer_header.kdf_config, &outer_header.kdf_seed, &composite_key)
    }) {
        Some(entry) => entry.transformed_key_bytes(),
        None => outer_header
            .kdf_config
            .get_kdf_seeded(&outer_header.kdf_seed)
            .transform_key(&composite_key)?,
    };
    let master_key = crypt::calculate_sha256(&[outer_header.master_seed.as_ref(), &*transformed_key]);

    // verify credentials
    let hmac_key = crypt::calculate_sha512(&[
        &outer_header.master_seed,
        &*transformed_key,
        &hmac_block_stream::HMAC_KEY_END,
    ]);
    let header_hmac_key = hmac_block_stream::get_hmac_block_key(u64::MAX, &hmac_key);

    #[allow(clippy::expect_used)] // HMAC block key is always correctly sized, so this can't fail
    if header_hmac
        != crypt::calculate_hmac(&[header_data], &*header_hmac_key)
            .expect("HMAC block key always correctly sized")
            .as_slice()
    {
        return Err(DatabaseKeyError::IncorrectKey.into());
    }

    // read encrypted payload from hmac-verified block stream
    let payload_encrypted = hmac_block_stream::read_hmac_block_stream(hmac_block_stream, &hmac_key)
        .map_err(|e| DatabaseOpenError::Format(DatabaseFormatError::Kdbx4(Kdbx4OpenError::BlockStream(e))))?;

    // Decrypt and decompress encrypted payload
    let payload_compressed = outer_header
        .outer_cipher_config
        .get_cipher(&*master_key, &outer_header.outer_iv)?
        .decrypt(&payload_encrypted)?;
    drop(payload_encrypted);

    let compression = outer_header.compression_config.get_compression();
    let payload = if let Some(limits) = limits {
        compression
            .decompress_limited(&payload_compressed, limits.payload_bytes)
            .map_err(|error| {
                if error.kind() == std::io::ErrorKind::FileTooLarge {
                    DatabaseOpenError::ResourceLimit
                } else {
                    DatabaseOpenError::Io(error)
                }
            })?
    } else {
        compression.decompress(&payload_compressed)?
    };
    drop(payload_compressed);
    if let Some(limits) = limits {
        (limits.validate_payload)(&payload)?;
    }

    // KDBX4 has inner header, too - parse it
    let (header_attachments, inner_header, body_start) = parse_inner_header(&payload)
        .map_err(|e| DatabaseOpenError::Format(DatabaseFormatError::Kdbx4(Kdbx4OpenError::InnerHeader(e))))?;

    // after inner header is one XML document
    let xml = Zeroizing::new(
        payload
            .get(body_start..)
            .ok_or(DatabaseOpenError::UnexpectedEof)?
            .to_vec(),
    );
    drop(payload);

    // initialize the inner decryptor
    let inner_decryptor = inner_header
        .inner_random_stream
        .get_cipher(&inner_header.inner_random_stream_key)?;

    let kdf_key = super::Kdbx4TransformedKey::new(
        outer_header.kdf_config.clone(),
        outer_header.kdf_seed.clone(),
        *composite_key,
        *transformed_key,
    );
    let config = DatabaseConfig {
        version,
        outer_cipher_config: outer_header.outer_cipher_config,
        compression_config: outer_header.compression_config,
        inner_cipher_config: inner_header.inner_random_stream.clone(),
        kdf_config: outer_header.kdf_config,
        public_custom_data: outer_header.public_custom_data,
    };

    Ok((config, header_attachments, inner_decryptor, xml, kdf_key))
}

fn parse_outer_header(data: &[u8]) -> Result<(KDBX4OuterHeader, usize), Kdbx4OuterHeaderError> {
    // skip over the version header
    let mut pos = DatabaseVersion::get_version_header_size();

    let mut outer_cipher: Option<OuterCipherConfig> = None;
    let mut compression_config: Option<CompressionConfig> = None;
    let mut master_seed: Option<Vec<u8>> = None;
    let mut outer_iv: Option<Vec<u8>> = None;
    let mut kdf_config: Option<KdfConfig> = None;
    let mut kdf_seed: Option<Vec<u8>> = None;
    let mut public_custom_data: Option<VariantDictionary> = None;

    // parse header
    loop {
        // parse header blocks.
        //
        // every block is a triplet of (3 + entry_length) bytes with this structure:
        //
        // (
        //   entry_type: u8,                        // a numeric entry type identifier
        //   entry_length: u32,                     // length of the entry buffer
        //   entry_buffer: [u8; entry_length]       // the entry buffer
        // )

        let entry_type = data.get(pos).ok_or(Kdbx4OuterHeaderError::UnexpectedEof)?;
        let len_start = pos.checked_add(1).ok_or(Kdbx4OuterHeaderError::UnexpectedEof)?;
        let len_end = pos.checked_add(5).ok_or(Kdbx4OuterHeaderError::UnexpectedEof)?;
        let entry_length: [u8; 4] = data
            .get(len_start..len_end)
            .and_then(|slice| slice.try_into().ok())
            .ok_or(Kdbx4OuterHeaderError::UnexpectedEof)?;

        let entry_length = usize::try_from(u32::from_le_bytes(entry_length))
            .map_err(|_| Kdbx4OuterHeaderError::UnexpectedEof)?;
        let entry_end = len_end
            .checked_add(entry_length)
            .ok_or(Kdbx4OuterHeaderError::UnexpectedEof)?;

        let entry_buffer = data
            .get(len_end..entry_end)
            .ok_or(Kdbx4OuterHeaderError::UnexpectedEof)?;

        pos = entry_end;

        match *entry_type {
            HEADER_END => {
                break;
            }

            HEADER_COMMENT => {}

            HEADER_OUTER_ENCRYPTION_ID => {
                outer_cipher = Some(OuterCipherConfig::try_from(entry_buffer)?);
            }

            HEADER_COMPRESSION_ID => {
                let bytes: [u8; 4] = entry_buffer.try_into().map_err(|_| {
                    Kdbx4OuterHeaderError::InvalidEntryLength {
                        entry_type: *entry_type,
                        expected: 4,
                        actual: entry_buffer.len(),
                    }
                })?;
                compression_config = Some(CompressionConfig::try_from(u32::from_le_bytes(bytes))?);
            }

            HEADER_MASTER_SEED => master_seed = Some(entry_buffer.to_vec()),

            HEADER_ENCRYPTION_IV => outer_iv = Some(entry_buffer.to_vec()),

            HEADER_KDF_PARAMS => {
                let vd =
                    VariantDictionary::parse(entry_buffer).map_err(Kdbx4OuterHeaderError::ParseKdfConfig)?;

                let (kconf, kseed) = vd.try_into()?;
                kdf_config = Some(kconf);
                kdf_seed = Some(kseed)
            }

            HEADER_PUBLIC_CUSTOM_DATA => {
                let vd =
                    VariantDictionary::parse(entry_buffer).map_err(Kdbx4OuterHeaderError::ParseCustomData)?;

                public_custom_data = Some(vd)
            }

            _ => return Err(Kdbx4OuterHeaderError::InvalidEntry(*entry_type)),
        };
    }

    // at this point, the header needs to be fully defined - unwrap options and return errors if
    // something is missing

    fn get_or_err<T>(v: Option<T>, err: &'static str) -> Result<T, Kdbx4OuterHeaderError> {
        v.ok_or(Kdbx4OuterHeaderError::Incomplete(err))
    }

    let outer_cipher_config = get_or_err(outer_cipher, "Outer Cipher ID")?;
    let compression_config = get_or_err(compression_config, "Compression ID")?;
    let master_seed = get_or_err(master_seed, "Master seed")?;
    let outer_iv = get_or_err(outer_iv, "Outer IV")?;
    let kdf_config = get_or_err(kdf_config, "Key Derivation Function Parameters")?;
    let kdf_seed = get_or_err(kdf_seed, "Key Derivation Function Seed")?;

    Ok((
        KDBX4OuterHeader {
            outer_cipher_config,
            compression_config,
            master_seed,
            outer_iv,
            kdf_config,
            kdf_seed,
            public_custom_data,
        },
        pos,
    ))
}

/// Errors that can occur while parsing the KDBX4 outer header
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum Kdbx4OuterHeaderError {
    /// The file ended unexpectedly while parsing the outer header
    #[error("Unexpected end of file while parsing outer header")]
    UnexpectedEof,

    /// Errors related to the outer cipher configuration
    #[error(transparent)]
    OuterCipherConfig(#[from] crate::config::OuterCipherConfigError),

    /// Errors related to the compression configuration
    #[error(transparent)]
    CompressionConfig(#[from] crate::config::CompressionConfigError),

    /// Errors related to parsing the key derivation function configuration
    #[error("error parsing KDF config: {0}")]
    ParseKdfConfig(#[source] crate::format::variant_dictionary::VariantDictionaryError),

    /// Errors related to parsing the public custom data
    #[error("error parsing public custom data: {0}")]
    ParseCustomData(#[source] crate::format::variant_dictionary::VariantDictionaryError),

    /// Errors related to the key derivation function configuration
    #[error(transparent)]
    KdfConfig(#[from] crate::config::KdfConfigError),

    /// The outer header contains an entry with an unrecognized or invalid entry type identifier
    #[error("Invalid outer header entry: {0}")]
    InvalidEntry(u8),

    /// An outer header entry had an invalid byte length
    #[error("Invalid outer header entry {entry_type} length: {actual} (expected {expected})")]
    InvalidEntryLength {
        /// The entry type identifier
        entry_type: u8,
        /// The expected byte length
        expected: usize,
        /// The actual byte length
        actual: usize,
    },

    /// The outer header is missing a required field
    #[error("Outer header incomplete - missing {0}")]
    Incomplete(&'static str),
}

#[allow(clippy::type_complexity)]
fn parse_inner_header(
    data: &[u8],
) -> Result<(Vec<Value<Vec<u8>>>, KDBX4InnerHeader, usize), Kdbx4InnerHeaderError> {
    let mut pos = 0;

    let mut inner_random_stream = None;
    let mut inner_random_stream_key = None;
    let mut header_attachments = Vec::new();

    loop {
        let entry_type = *data.get(pos).ok_or(Kdbx4InnerHeaderError::UnexpectedEof)?;

        let len_start = pos.checked_add(1).ok_or(Kdbx4InnerHeaderError::UnexpectedEof)?;
        let len_end = pos.checked_add(5).ok_or(Kdbx4InnerHeaderError::UnexpectedEof)?;
        let entry_length: [u8; 4] = data
            .get(len_start..len_end)
            .and_then(|slice| slice.try_into().ok())
            .ok_or(Kdbx4InnerHeaderError::UnexpectedEof)?;
        let entry_length = usize::try_from(u32::from_le_bytes(entry_length))
            .map_err(|_| Kdbx4InnerHeaderError::UnexpectedEof)?;
        let entry_end = len_end
            .checked_add(entry_length)
            .ok_or(Kdbx4InnerHeaderError::UnexpectedEof)?;

        let entry_buffer = data
            .get(len_end..entry_end)
            .ok_or(Kdbx4InnerHeaderError::UnexpectedEof)?;

        pos = entry_end;

        match entry_type {
            INNER_HEADER_END => break,

            INNER_HEADER_RANDOM_STREAM_ID => {
                let bytes: [u8; 4] = entry_buffer.try_into().map_err(|_| {
                    Kdbx4InnerHeaderError::InvalidEntryLength {
                        entry_type,
                        expected: 4,
                        actual: entry_buffer.len(),
                    }
                })?;
                inner_random_stream = Some(InnerCipherConfig::try_from(u32::from_le_bytes(bytes))?);
            }

            INNER_HEADER_RANDOM_STREAM_KEY => {
                inner_random_stream_key = Some(Zeroizing::new(entry_buffer.to_vec()))
            }

            INNER_HEADER_BINARY_ATTACHMENTS => {
                let (flags, rest) = entry_buffer
                    .split_first()
                    .ok_or(Kdbx4InnerHeaderError::UnexpectedEof)?;
                let data = rest.to_vec();

                let protected = *flags & 0x01 != 0;

                let data = if protected {
                    Value::protected(data)
                } else {
                    Value::unprotected(data)
                };

                header_attachments.push(data);
            }

            _ => {
                return Err(Kdbx4InnerHeaderError::InvalidEntry(entry_type));
            }
        }
    }

    fn get_or_err<T>(v: Option<T>, err: &'static str) -> Result<T, Kdbx4InnerHeaderError> {
        v.ok_or(Kdbx4InnerHeaderError::Incomplete(err))
    }

    let inner_random_stream = get_or_err(inner_random_stream, "Inner random stream")?;
    let inner_random_stream_key = get_or_err(inner_random_stream_key, "Inner random stream key")?;

    let inner_header = KDBX4InnerHeader {
        inner_random_stream,
        inner_random_stream_key,
    };

    Ok((header_attachments, inner_header, pos))
}

/// Errors that can occur while parsing the KDBX4 inner header
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum Kdbx4InnerHeaderError {
    /// Errors related to the inner cipher configuration
    #[error(transparent)]
    InnerCipherConfig(#[from] crate::config::InnerCipherConfigError),

    /// Encountered an invalid header entry
    #[error("Invalid inner header entry: {0}")]
    InvalidEntry(u8),

    /// An inner header entry had an invalid byte length
    #[error("Invalid inner header entry {entry_type} length: {actual} (expected {expected})")]
    InvalidEntryLength {
        /// The entry type identifier
        entry_type: u8,
        /// The expected byte length
        expected: usize,
        /// The actual byte length
        actual: usize,
    },

    /// The inner header is missing a required field
    #[error("Inner header incomplete - missing {0}")]
    Incomplete(&'static str),

    /// The file ended unexpectedly while parsing the inner header
    #[error("Unexpected end of file while parsing inner header")]
    UnexpectedEof,
}

/// Errors that can occur while parsing a KDBX4 database
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum Kdbx4OpenError {
    /// Errors related to XML parsing of the inner database
    #[error(transparent)]
    Xml(#[from] crate::format::xml_db::ParseXmlError),

    /// Errors related to parsing the outer header of the KDBX4 file
    #[error(transparent)]
    OuterHeader(#[from] Kdbx4OuterHeaderError),

    /// Errors related to parsing the inner header of the KDBX4 file
    #[error(transparent)]
    InnerHeader(#[from] Kdbx4InnerHeaderError),

    /// The SHA256 hash of the outer header did not match the expected value, indicating that the
    /// header may be corrupted or tampered with.
    #[error("Header hash mismatch - the header may be corrupted")]
    HeaderHashMismatch,

    /// Errors related to the HMAC-verified block stream of the KDBX4 file
    #[error(transparent)]
    BlockStream(#[from] hmac_block_stream::BlockStreamError),
}

#[allow(clippy::indexing_slicing, clippy::unwrap_used)]
#[cfg(test)]
mod parse_guard_tests {
    use super::*;

    fn push_tlv(out: &mut Vec<u8>, kind: u8, value: &[u8]) {
        out.push(kind);
        out.extend_from_slice(&(value.len() as u32).to_le_bytes());
        out.extend_from_slice(value);
    }

    fn minimal_outer_header_bytes(compression_bytes: &[u8]) -> Vec<u8> {
        let mut out = vec![0x03, 0xd9, 0xa2, 0x9a, 0x67, 0xfb, 0x4b, 0xb5, 0x01, 0x00, 0x04, 0x00];
        let aes256_uuid = [
            0x31, 0xc1, 0xf2, 0xe6, 0xbf, 0x71, 0x43, 0x50, 0xbe, 0x58, 0x05, 0x21, 0x6a, 0xfc, 0x5a, 0xff,
        ];
        push_tlv(&mut out, HEADER_OUTER_ENCRYPTION_ID, &aes256_uuid);
        push_tlv(&mut out, HEADER_COMPRESSION_ID, compression_bytes);
        push_tlv(&mut out, HEADER_MASTER_SEED, &[1_u8; 32]);
        push_tlv(&mut out, HEADER_ENCRYPTION_IV, &[2_u8; 16]);
        let mut kdf_vd = vec![0x00, 0x01];
        let kdf_aes_uuid = [
            0xc9, 0xd9, 0xf3, 0x9a, 0x62, 0x8a, 0x44, 0x60, 0xbf, 0x74, 0x0d, 0x08, 0xc1, 0x8a, 0x4f, 0xea,
        ];
        kdf_vd.push(0x42);
        kdf_vd.extend_from_slice(&5_u32.to_le_bytes());
        kdf_vd.extend_from_slice(b"$UUID");
        kdf_vd.extend_from_slice(&(kdf_aes_uuid.len() as u32).to_le_bytes());
        kdf_vd.extend_from_slice(&kdf_aes_uuid);
        kdf_vd.push(0x05);
        kdf_vd.extend_from_slice(&1_u32.to_le_bytes());
        kdf_vd.extend_from_slice(b"R");
        kdf_vd.extend_from_slice(&8_u32.to_le_bytes());
        kdf_vd.extend_from_slice(&10_u64.to_le_bytes());
        kdf_vd.push(0x42);
        kdf_vd.extend_from_slice(&1_u32.to_le_bytes());
        kdf_vd.extend_from_slice(b"S");
        kdf_vd.extend_from_slice(&32_u32.to_le_bytes());
        kdf_vd.extend_from_slice(&[3_u8; 32]);
        kdf_vd.push(0x00);
        push_tlv(&mut out, HEADER_KDF_PARAMS, &kdf_vd);
        push_tlv(&mut out, HEADER_END, &[]);
        out
    }

    fn minimal_inner_header_bytes(stream_id_bytes: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        push_tlv(&mut out, INNER_HEADER_RANDOM_STREAM_ID, stream_id_bytes);
        push_tlv(&mut out, INNER_HEADER_RANDOM_STREAM_KEY, &[4_u8; 32]);
        push_tlv(&mut out, INNER_HEADER_END, &[]);
        out
    }

    #[test]
    fn outer_and_inner_header_integer_slice_and_truncation_guards() {
        let valid_outer = minimal_outer_header_bytes(&1_u32.to_le_bytes());
        assert!(parse_outer_header(&valid_outer).is_ok());
        for len in 12..valid_outer.len() {
            assert!(
                parse_outer_header(&valid_outer[..len]).is_err(),
                "truncated outer header at prefix len {} must return Err",
                len
            );
        }
        for len in [0_usize, 1, 2, 3, 5, 8] {
            let malformed = minimal_outer_header_bytes(&vec![1_u8; len]);
            assert!(
                parse_outer_header(&malformed).is_err(),
                "outer compression ID with len {} must return Err",
                len
            );
            let mut full = malformed;
            full.extend_from_slice(&[0_u8; 64]);
            assert!(
                parse_kdbx4(&full, &DatabaseKey::new().with_password("synthetic")).is_err(),
                "parse_kdbx4 must return Err for compression ID len {}",
                len
            );
        }

        let mut outer_overflow = vec![0x03, 0xd9, 0xa2, 0x9a, 0x67, 0xfb, 0x4b, 0xb5, 0x01, 0x00, 0x04, 0x00];
        outer_overflow.push(HEADER_COMPRESSION_ID);
        outer_overflow.extend_from_slice(&u32::MAX.to_le_bytes());
        outer_overflow.extend_from_slice(&[0_u8; 4]);
        assert!(parse_outer_header(&outer_overflow).is_err());

        let valid_inner = minimal_inner_header_bytes(&3_u32.to_le_bytes());
        assert!(parse_inner_header(&valid_inner).is_ok());
        for len in 0..valid_inner.len() {
            assert!(
                parse_inner_header(&valid_inner[..len]).is_err(),
                "truncated inner header at prefix len {} must return Err",
                len
            );
        }
        for len in [0_usize, 1, 2, 3, 5, 8] {
            let malformed = minimal_inner_header_bytes(&vec![3_u8; len]);
            assert!(
                parse_inner_header(&malformed).is_err(),
                "inner stream ID with len {} must return Err",
                len
            );
        }

        let mut inner_overflow = vec![INNER_HEADER_RANDOM_STREAM_ID];
        inner_overflow.extend_from_slice(&u32::MAX.to_le_bytes());
        inner_overflow.extend_from_slice(&[0_u8; 4]);
        assert!(parse_inner_header(&inner_overflow).is_err());
    }
}
