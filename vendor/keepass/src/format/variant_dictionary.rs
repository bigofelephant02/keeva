#[cfg(feature = "save_kdbx4")]
use byteorder::{LittleEndian, WriteBytesExt};
#[cfg(feature = "save_kdbx4")]
use std::io::Write;
use std::{
    collections::HashMap,
    convert::{TryFrom, TryInto},
    ops::{Deref, DerefMut},
};
use thiserror::Error;

#[cfg(feature = "save_kdbx4")]
use crate::format::io::WriteLengthTaggedExt;

pub const VARIANT_DICTIONARY_VERSION: u16 = 0x100;
// The high byte is the major version; the low byte, the minor version, can be ignored.
const VARIANT_DICTIONARY_MAJOR_VERSION_MASK: u16 = 0xFF00;
pub const VARIANT_DICTIONARY_END: u8 = 0x0;

pub const U32_TYPE_ID: u8 = 0x04;
pub const U64_TYPE_ID: u8 = 0x05;
pub const BOOL_TYPE_ID: u8 = 0x08;
pub const I32_TYPE_ID: u8 = 0x0c;
pub const I64_TYPE_ID: u8 = 0x0d;
pub const STR_TYPE_ID: u8 = 0x18;
pub const BYTES_TYPE_ID: u8 = 0x42;

/// A dictionary of key-value pairs, with typed values
#[derive(Debug, PartialEq, Eq, Clone, Default)]
#[cfg_attr(feature = "serialization", derive(serde::Serialize))]
pub struct VariantDictionary(HashMap<String, VariantDictionaryValue>);

impl Deref for VariantDictionary {
    type Target = HashMap<String, VariantDictionaryValue>;

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl DerefMut for VariantDictionary {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.0
    }
}

impl VariantDictionary {
    /// Create a new, empty VariantDictionary
    pub fn new() -> Self {
        Self(HashMap::new())
    }

    pub(crate) fn parse(buffer: &[u8]) -> Result<VariantDictionary, VariantDictionaryError> {
        let version: [u8; 2] = buffer
            .get(0..2)
            .and_then(|slice| slice.try_into().ok())
            .ok_or(VariantDictionaryError::UnexpectedEof)?;
        let version = u16::from_le_bytes(version);

        if version & VARIANT_DICTIONARY_MAJOR_VERSION_MASK
            != VARIANT_DICTIONARY_VERSION & VARIANT_DICTIONARY_MAJOR_VERSION_MASK
        {
            return Err(VariantDictionaryError::InvalidVersion { version });
        }

        let mut pos = 2;
        let mut data = HashMap::new();

        while pos < buffer.len() {
            let value_type = *buffer.get(pos).ok_or(VariantDictionaryError::UnexpectedEof)?;
            if value_type == VARIANT_DICTIONARY_END {
                break;
            }
            pos += 1;

            let key_len_end = pos.checked_add(4).ok_or(VariantDictionaryError::UnexpectedEof)?;
            let key_length: [u8; 4] = buffer
                .get(pos..key_len_end)
                .and_then(|slice| slice.try_into().ok())
                .ok_or(VariantDictionaryError::UnexpectedEof)?;
            let key_length = usize::try_from(u32::from_le_bytes(key_length))
                .map_err(|_| VariantDictionaryError::UnexpectedEof)?;
            pos = key_len_end;

            let key_end = pos
                .checked_add(key_length)
                .ok_or(VariantDictionaryError::UnexpectedEof)?;
            let key = buffer
                .get(pos..key_end)
                .ok_or(VariantDictionaryError::UnexpectedEof)?;
            let key = String::from_utf8_lossy(key).to_string();
            pos = key_end;

            let val_len_end = pos.checked_add(4).ok_or(VariantDictionaryError::UnexpectedEof)?;
            let value_length: [u8; 4] = buffer
                .get(pos..val_len_end)
                .and_then(|slice| slice.try_into().ok())
                .ok_or(VariantDictionaryError::UnexpectedEof)?;
            let value_length = usize::try_from(u32::from_le_bytes(value_length))
                .map_err(|_| VariantDictionaryError::UnexpectedEof)?;
            pos = val_len_end;

            let val_end = pos
                .checked_add(value_length)
                .ok_or(VariantDictionaryError::UnexpectedEof)?;
            let value_buffer = buffer
                .get(pos..val_end)
                .ok_or(VariantDictionaryError::UnexpectedEof)?;
            pos = val_end;

            let value = match value_type {
                U32_TYPE_ID => {
                    let bytes: [u8; 4] =
                        value_buffer
                            .try_into()
                            .map_err(|_| VariantDictionaryError::InvalidValueLength {
                                value_type,
                                expected: 4,
                                actual: value_buffer.len(),
                            })?;
                    VariantDictionaryValue::UInt32(u32::from_le_bytes(bytes))
                }
                U64_TYPE_ID => {
                    let bytes: [u8; 8] =
                        value_buffer
                            .try_into()
                            .map_err(|_| VariantDictionaryError::InvalidValueLength {
                                value_type,
                                expected: 8,
                                actual: value_buffer.len(),
                            })?;
                    VariantDictionaryValue::UInt64(u64::from_le_bytes(bytes))
                }
                BOOL_TYPE_ID => {
                    let bytes: [u8; 1] =
                        value_buffer
                            .try_into()
                            .map_err(|_| VariantDictionaryError::InvalidValueLength {
                                value_type,
                                expected: 1,
                                actual: value_buffer.len(),
                            })?;
                    VariantDictionaryValue::Bool(bytes[0] != 0)
                }
                I32_TYPE_ID => {
                    let bytes: [u8; 4] =
                        value_buffer
                            .try_into()
                            .map_err(|_| VariantDictionaryError::InvalidValueLength {
                                value_type,
                                expected: 4,
                                actual: value_buffer.len(),
                            })?;
                    VariantDictionaryValue::Int32(i32::from_le_bytes(bytes))
                }
                I64_TYPE_ID => {
                    let bytes: [u8; 8] =
                        value_buffer
                            .try_into()
                            .map_err(|_| VariantDictionaryError::InvalidValueLength {
                                value_type,
                                expected: 8,
                                actual: value_buffer.len(),
                            })?;
                    VariantDictionaryValue::Int64(i64::from_le_bytes(bytes))
                }
                STR_TYPE_ID => {
                    VariantDictionaryValue::String(String::from_utf8_lossy(value_buffer).to_string())
                }
                BYTES_TYPE_ID => VariantDictionaryValue::ByteArray(value_buffer.to_vec()),
                _ => {
                    return Err(VariantDictionaryError::InvalidValueType { value_type });
                }
            };

            data.insert(key, value);
        }

        if pos == buffer.len()
            || *buffer.get(pos).ok_or(VariantDictionaryError::UnexpectedEof)? != VARIANT_DICTIONARY_END
            || pos + 1 != buffer.len()
        {
            // even though we can determine when to stop parsing a VariantDictionary by where we
            // are in the buffer, there should always be a value_type = 0 entry to denote that a
            // VariantDictionary is finished
            return Err(VariantDictionaryError::NotTerminated);
        }

        Ok(VariantDictionary(data))
    }

    #[cfg(feature = "save_kdbx4")]
    pub(crate) fn dump(&self, writer: &mut dyn Write) -> Result<(), std::io::Error> {
        writer.write_u16::<LittleEndian>(VARIANT_DICTIONARY_VERSION)?;

        for (field_name, field_value) in &self.0 {
            match field_value {
                VariantDictionaryValue::UInt32(value) => {
                    writer.write_u8(U32_TYPE_ID)?;
                    writer.write_with_len(field_name.as_bytes())?;
                    writer.write_u32::<LittleEndian>(4)?;
                    writer.write_u32::<LittleEndian>(*value)?;
                }
                VariantDictionaryValue::UInt64(value) => {
                    writer.write_u8(U64_TYPE_ID)?;
                    writer.write_with_len(field_name.as_bytes())?;
                    writer.write_u32::<LittleEndian>(8)?;
                    writer.write_u64::<LittleEndian>(*value)?;
                }
                VariantDictionaryValue::Bool(value) => {
                    writer.write_u8(BOOL_TYPE_ID)?;
                    writer.write_with_len(field_name.as_bytes())?;
                    writer.write_u32::<LittleEndian>(1)?;
                    writer.write_u8(if *value { 1 } else { 0 })?;
                }
                VariantDictionaryValue::Int32(value) => {
                    writer.write_u8(I32_TYPE_ID)?;
                    writer.write_with_len(field_name.as_bytes())?;
                    writer.write_u32::<LittleEndian>(4)?;
                    writer.write_i32::<LittleEndian>(*value)?;
                }
                VariantDictionaryValue::Int64(value) => {
                    writer.write_u8(I64_TYPE_ID)?;
                    writer.write_with_len(field_name.as_bytes())?;
                    writer.write_u32::<LittleEndian>(8)?;
                    writer.write_i64::<LittleEndian>(*value)?;
                }
                VariantDictionaryValue::String(value) => {
                    writer.write_u8(STR_TYPE_ID)?;
                    writer.write_with_len(field_name.as_bytes())?;
                    writer.write_with_len(value.as_bytes())?;
                }
                VariantDictionaryValue::ByteArray(value) => {
                    writer.write_u8(BYTES_TYPE_ID)?;
                    writer.write_with_len(field_name.as_bytes())?;
                    writer.write_with_len(value)?;
                }
            };
        }

        // signify end of variant dictionary
        writer.write_u8(VARIANT_DICTIONARY_END)?;
        Ok(())
    }

    /// Get a value from the VariantDictionary, returning an error if the key is missing or the
    /// value is of the wrong type
    pub fn get_typed<'a, T: 'a>(&'a self, key: &str) -> Result<&'a T, VariantDictionaryError>
    where
        &'a VariantDictionaryValue: Into<Option<&'a T>>,
    {
        let vdv = self
            .0
            .get(key)
            .ok_or_else(|| VariantDictionaryError::MissingKey { key: key.to_owned() })?;

        vdv.into()
            .ok_or_else(|| VariantDictionaryError::Mistyped { key: key.to_owned() })
    }

    /// Set a value in the VariantDictionary
    pub fn set<T>(&mut self, key: &str, value: T)
    where
        T: Into<VariantDictionaryValue>,
    {
        self.insert(key.to_string(), value.into());
    }
}

/// A value in a VariantDictionary, which can be one of several types
#[derive(Debug, PartialEq, Eq, Clone)]
#[cfg_attr(feature = "serialization", derive(serde::Serialize))]
#[non_exhaustive]
pub enum VariantDictionaryValue {
    /// An unsigned 32-bit integer value
    UInt32(u32),

    /// An unsigned 64-bit integer value
    UInt64(u64),

    /// A boolean value
    Bool(bool),

    /// A signed 32-bit integer value
    Int32(i32),

    /// A signed 64-bit integer value
    Int64(i64),

    /// A UTF-8 encoded string value
    String(String),

    /// A byte array value
    ByteArray(Vec<u8>),
}

impl From<u32> for VariantDictionaryValue {
    fn from(v: u32) -> Self {
        VariantDictionaryValue::UInt32(v)
    }
}

impl From<u64> for VariantDictionaryValue {
    fn from(v: u64) -> Self {
        VariantDictionaryValue::UInt64(v)
    }
}

impl From<i32> for VariantDictionaryValue {
    fn from(v: i32) -> Self {
        VariantDictionaryValue::Int32(v)
    }
}

impl From<i64> for VariantDictionaryValue {
    fn from(v: i64) -> Self {
        VariantDictionaryValue::Int64(v)
    }
}

impl From<bool> for VariantDictionaryValue {
    fn from(v: bool) -> Self {
        VariantDictionaryValue::Bool(v)
    }
}

impl From<String> for VariantDictionaryValue {
    fn from(v: String) -> Self {
        VariantDictionaryValue::String(v)
    }
}

impl From<Vec<u8>> for VariantDictionaryValue {
    fn from(v: Vec<u8>) -> Self {
        VariantDictionaryValue::ByteArray(v)
    }
}

impl<'a> From<&'a VariantDictionaryValue> for Option<&'a u32> {
    fn from(val: &'a VariantDictionaryValue) -> Self {
        match val {
            VariantDictionaryValue::UInt32(v) => Some(v),
            _ => None,
        }
    }
}

impl<'a> From<&'a VariantDictionaryValue> for Option<&'a u64> {
    fn from(val: &'a VariantDictionaryValue) -> Self {
        match val {
            VariantDictionaryValue::UInt64(v) => Some(v),
            _ => None,
        }
    }
}

impl<'a> From<&'a VariantDictionaryValue> for Option<&'a bool> {
    fn from(val: &'a VariantDictionaryValue) -> Self {
        match val {
            VariantDictionaryValue::Bool(v) => Some(v),
            _ => None,
        }
    }
}

impl<'a> From<&'a VariantDictionaryValue> for Option<&'a i32> {
    fn from(val: &'a VariantDictionaryValue) -> Self {
        match val {
            VariantDictionaryValue::Int32(v) => Some(v),
            _ => None,
        }
    }
}

impl<'a> From<&'a VariantDictionaryValue> for Option<&'a i64> {
    fn from(val: &'a VariantDictionaryValue) -> Self {
        match val {
            VariantDictionaryValue::Int64(v) => Some(v),
            _ => None,
        }
    }
}

impl<'a> From<&'a VariantDictionaryValue> for Option<&'a String> {
    fn from(val: &'a VariantDictionaryValue) -> Self {
        match val {
            VariantDictionaryValue::String(v) => Some(v),
            _ => None,
        }
    }
}

impl<'a> From<&'a VariantDictionaryValue> for Option<&'a Vec<u8>> {
    fn from(val: &'a VariantDictionaryValue) -> Self {
        match val {
            VariantDictionaryValue::ByteArray(v) => Some(v),
            _ => None,
        }
    }
}

/// Errors while parsing a VariantDictionary
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum VariantDictionaryError {
    /// An invalid VariantDictionary version was encountered.
    #[error("Invalid variant dictionary version: {}", version)]
    InvalidVersion {
        /// The version number that was encountered
        version: u16,
    },

    /// An invalid value type was encountered while parsing a VariantDictionary.
    #[error("Invalid value type: {}", value_type)]
    InvalidValueType {
        /// The value type identifier that was encountered
        value_type: u8,
    },

    /// A VariantDictionary entry had an invalid value length for its type.
    #[error("Invalid value length {} for value type {} (expected {})", actual, value_type, expected)]
    InvalidValueLength {
        /// The value type identifier that was encountered
        value_type: u8,
        /// The expected byte length for this value type
        expected: usize,
        /// The actual byte length encountered
        actual: usize,
    },

    /// A required key was missing from the VariantDictionary.
    #[error("Missing key: {}", key)]
    MissingKey {
        /// The name of the missing key
        key: String,
    },

    /// A value was found for the specified key, but it was of an unexpected type.
    #[error("Mistyped value: {}", key)]
    Mistyped {
        /// The name of the key whose value was mistyped
        key: String,
    },

    /// The VariantDictionary did not end with a null byte (0x00) as expected.
    #[error("VariantDictionary did not end with null byte, when it should")]
    NotTerminated,

    /// An unexpected end of file was encountered while parsing the VariantDictionary
    #[error("Unexpected end of file while parsing VariantDictionary")]
    UnexpectedEof,
}

#[allow(clippy::unwrap_used)]
#[cfg(test)]
mod variant_dictionary_tests {
    use hex_literal::hex;

    use super::*;

    #[test]
    fn parsing_errors() -> Result<(), VariantDictionaryError> {
        let res = VariantDictionary::parse("not-a-variant-dictionary".as_bytes());
        assert!(matches!(res, Err(VariantDictionaryError::InvalidVersion { .. })));

        let res = VariantDictionary::parse(&hex!("0001"));
        assert!(matches!(res, Err(VariantDictionaryError::NotTerminated)));

        let res = VariantDictionary::parse(&hex!("000100"));
        assert!(res.is_ok());

        //                                        ver t key_len key   val_len value   termination
        //                                        |   | |       |     |       |       |
        let res = VariantDictionary::parse(&hex!("000104030000004142430400000015CD5B0700"))?;
        assert_eq!(res.get_typed::<u32>("ABC")?, &123456789);

        //                                        ver t key_len key val_len termination
        //                                        |   | |       |   |       |
        let res = VariantDictionary::parse(&hex!("0001AA0200000041420000000000"));
        dbg!(&res);
        assert!(matches!(
            res,
            Err(VariantDictionaryError::InvalidValueType { value_type: 0xAA })
        ));

        Ok(())
    }

    #[test]
    fn minor_version_is_ignored() -> Result<(), VariantDictionaryError> {
        //                                        ver t key_len key   val_len value   termination
        //                                        |   | |       |     |       |       |
        let res = VariantDictionary::parse(&hex!("010104030000004142430400000015CD5B0700"))?;
        assert_eq!(res.get_typed::<u32>("ABC")?, &123456789);

        assert!(VariantDictionary::parse(&hex!("FF0100")).is_ok());

        let res = VariantDictionary::parse(&hex!("000200"));
        assert!(matches!(
            res,
            Err(VariantDictionaryError::InvalidVersion { version: 0x0200 })
        ));

        let res = VariantDictionary::parse(&hex!("010000"));
        assert!(matches!(
            res,
            Err(VariantDictionaryError::InvalidVersion { version: 0x0001 })
        ));

        Ok(())
    }

    #[test]
    #[cfg(feature = "save_kdbx4")]
    fn variant_dictionary() {
        let mut vd = VariantDictionary::new();

        vd.set("a-u32", 42u32);
        vd.set("a-u64", 1337u64);
        vd.set("a-i32", -2i32);
        vd.set("a-i64", -31337i64);
        vd.set("a-bool", true);
        vd.set("a-string", "Testing".to_string());
        vd.set("a-bytes", "testing".as_bytes().to_vec());

        assert!(vd.get_typed::<bool>("key-not-exist").is_err());

        assert!(vd.get_typed::<u32>("a-string").is_err());
        assert!(vd.get_typed::<u64>("a-string").is_err());
        assert!(vd.get_typed::<i32>("a-string").is_err());
        assert!(vd.get_typed::<i64>("a-string").is_err());
        assert!(vd.get_typed::<bool>("a-string").is_err());
        assert!(vd.get_typed::<String>("a-bytes").is_err());
        assert!(vd.get_typed::<Vec<u8>>("a-string").is_err());

        assert_eq!(vd.get_typed::<u32>("a-u32").unwrap(), &42u32);
        assert_eq!(vd.get_typed::<u64>("a-u64").unwrap(), &1337u64);
        assert_eq!(vd.get_typed::<i32>("a-i32").unwrap(), &-2i32);
        assert_eq!(vd.get_typed::<i64>("a-i64").unwrap(), &-31337i64);
        assert_eq!(vd.get_typed::<bool>("a-bool").unwrap(), &true);
        assert_eq!(vd.get_typed::<String>("a-string").unwrap(), "Testing");
        assert_eq!(vd.get_typed::<Vec<u8>>("a-bytes").unwrap(), "testing".as_bytes());

        let mut vd_data = Vec::new();
        vd.dump(&mut vd_data).unwrap();

        let vd_parsed = VariantDictionary::parse(&vd_data).unwrap();
        assert_eq!(vd_parsed, vd);
    }

    #[test]
    fn truncation_and_integer_slice_length_guards_return_errors_without_panicking() {
        fn entry(out: &mut Vec<u8>, kind: u8, key: &str, value: &[u8]) {
            out.push(kind);
            out.extend_from_slice(&(key.len() as u32).to_le_bytes());
            out.extend_from_slice(key.as_bytes());
            out.extend_from_slice(&(value.len() as u32).to_le_bytes());
            out.extend_from_slice(value);
        }

        let mut valid = vec![0x00, 0x01];
        entry(&mut valid, U32_TYPE_ID, "u32", &42_u32.to_le_bytes());
        entry(&mut valid, U64_TYPE_ID, "u64", &1337_u64.to_le_bytes());
        entry(&mut valid, BOOL_TYPE_ID, "b", &[1]);
        entry(&mut valid, I32_TYPE_ID, "i32", &(-2_i32).to_le_bytes());
        entry(&mut valid, I64_TYPE_ID, "i64", &(-31337_i64).to_le_bytes());
        entry(&mut valid, STR_TYPE_ID, "s", b"ok");
        entry(&mut valid, BYTES_TYPE_ID, "bytes", &[1, 2, 3]);
        valid.push(VARIANT_DICTIONARY_END);
        assert!(VariantDictionary::parse(&valid).is_ok());

        for len in 0..valid.len() {
            assert!(
                VariantDictionary::parse(&valid[..len]).is_err(),
                "truncated VariantDictionary at prefix len {} must return Err",
                len
            );
        }

        for (kind, bad_lengths) in [
            (U32_TYPE_ID, [0_usize, 1, 2, 3, 5, 8].as_slice()),
            (U64_TYPE_ID, [0_usize, 1, 4, 7, 9].as_slice()),
            (BOOL_TYPE_ID, [0_usize, 2].as_slice()),
            (I32_TYPE_ID, [0_usize, 1, 3, 5].as_slice()),
            (I64_TYPE_ID, [0_usize, 1, 4, 7, 9].as_slice()),
        ] {
            for &len in bad_lengths {
                let mut malformed = vec![0x00, 0x01];
                let bytes = vec![0x11_u8; len];
                entry(&mut malformed, kind, "k", &bytes);
                malformed.push(VARIANT_DICTIONARY_END);
                assert!(
                    VariantDictionary::parse(&malformed).is_err(),
                    "kind {:#x} with value len {} must return Err",
                    kind,
                    len
                );
            }
        }

        let mut overflow_key = vec![0x00, 0x01, U32_TYPE_ID];
        overflow_key.extend_from_slice(&u32::MAX.to_le_bytes());
        overflow_key.extend_from_slice(b"k");
        assert!(VariantDictionary::parse(&overflow_key).is_err());

        let mut overflow_val = vec![0x00, 0x01, U32_TYPE_ID];
        overflow_val.extend_from_slice(&1_u32.to_le_bytes());
        overflow_val.push(b'k');
        overflow_val.extend_from_slice(&u32::MAX.to_le_bytes());
        overflow_val.extend_from_slice(&[1, 2, 3, 4]);
        assert!(VariantDictionary::parse(&overflow_val).is_err());
    }
}
