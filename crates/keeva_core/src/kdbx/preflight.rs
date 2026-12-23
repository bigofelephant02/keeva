//! Bounded, unauthenticated outer-header inspection before invoking the codec/KDF.
//! This does not replace header authentication or bound decrypted payload parsing.

use super::{CoreError, KdfKind};
use std::collections::BTreeMap;

const MAX_HEADER_BYTES: usize = 256 * 1024;
const MAX_HEADER_FIELDS: usize = 64;
const MAX_DICTIONARY_ENTRIES: usize = 256;
const MAX_KEY_BYTES: usize = 256;
// Hardware-calibrated 1s KDFs on modern desktop and mobile KeePass clients reach
// hundreds of millions of AES rounds, multi-core Argon2 lanes, thousands of low-memory
// iterations, or 1 GiB Argon2 memory. Keep finite work bounds within keepass u32 casts.
const MAX_AES_ROUNDS: u64 = 500_000_000;
const MAX_ARGON_MEMORY: u64 = 1024 * 1024 * 1024;
const MAX_ARGON_ITERATIONS: u64 = 10_000;
const MAX_ARGON_LANES: u32 = 64;
const MAX_ARGON_WORK: u64 = 32 * 1024 * 1024 * 1024; // memory bytes * iterations

const AES3: &[u8] = &[
    0xc9, 0xd9, 0xf3, 0x9a, 0x62, 0x8a, 0x44, 0x60, 0xbf, 0x74, 0x0d, 0x08, 0xc1, 0x8a, 0x4f, 0xea,
];
const AES4: &[u8] = &[
    0x7c, 0x02, 0xbb, 0x82, 0x79, 0xa7, 0x4a, 0xc0, 0x92, 0x7d, 0x11, 0x4a, 0x00, 0x64, 0x82, 0x38,
];
const ARGON2D: &[u8] = &[
    0xef, 0x63, 0x6d, 0xdf, 0x8c, 0x29, 0x44, 0x4b, 0x91, 0xf7, 0xa9, 0xa4, 0x03, 0xe3, 0x0a, 0x0c,
];
const ARGON2ID: &[u8] = &[
    0x9e, 0x29, 0x8b, 0x19, 0x56, 0xdb, 0x47, 0x73, 0xb2, 0x3d, 0xfc, 0x3e, 0xc6, 0xf0, 0xa1, 0xe6,
];

struct Cursor<'a>(&'a [u8]);

impl<'a> Cursor<'a> {
    fn take(&mut self, length: usize) -> Result<&'a [u8], CoreError> {
        let result = self.0.get(..length).ok_or(CoreError::InvalidDatabase)?;
        self.0 = &self.0[length..];
        Ok(result)
    }

    fn byte(&mut self) -> Result<u8, CoreError> {
        Ok(self.take(1)?[0])
    }

    fn u32(&mut self) -> Result<u32, CoreError> {
        Ok(u32::from_le_bytes(
            self.take(4)?
                .try_into()
                .map_err(|_| CoreError::InvalidDatabase)?,
        ))
    }

    fn sized(&mut self) -> Result<&'a [u8], CoreError> {
        let length = self.u32()? as usize;
        self.take(length)
    }
}

type Dictionary<'a> = BTreeMap<&'a str, (u8, &'a [u8])>;

fn dictionary(data: &[u8]) -> Result<Dictionary<'_>, CoreError> {
    let mut cursor = Cursor(data);
    if cursor.take(2)?[1] != 1 {
        return Err(CoreError::UnsupportedFormat);
    }
    let mut entries = BTreeMap::new();
    loop {
        let kind = cursor.byte()?;
        if kind == 0 {
            return if cursor.0.is_empty() {
                Ok(entries)
            } else {
                Err(CoreError::InvalidDatabase)
            };
        }
        if entries.len() >= MAX_DICTIONARY_ENTRIES {
            return Err(CoreError::ResourceLimit);
        }
        let key = cursor.sized()?;
        if key.len() > MAX_KEY_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let key = std::str::from_utf8(key).map_err(|_| CoreError::InvalidDatabase)?;
        let value = cursor.sized()?;
        let valid = match kind {
            0x04 | 0x0c => value.len() == 4,
            0x05 | 0x0d => value.len() == 8,
            0x08 => matches!(value, [0] | [1]),
            0x18 => std::str::from_utf8(value).is_ok(),
            0x42 => true,
            _ => return Err(CoreError::UnsupportedFormat),
        };
        if !valid || entries.insert(key, (kind, value)).is_some() {
            return Err(CoreError::InvalidDatabase);
        }
    }
}

fn typed<'a>(entries: &Dictionary<'a>, key: &str, kind: u8) -> Result<&'a [u8], CoreError> {
    match entries.get(key) {
        Some((actual, value)) if *actual == kind => Ok(value),
        _ => Err(CoreError::InvalidDatabase),
    }
}

fn uint64(entries: &Dictionary<'_>, key: &str) -> Result<u64, CoreError> {
    Ok(u64::from_le_bytes(
        typed(entries, key, 0x05)?
            .try_into()
            .map_err(|_| CoreError::InvalidDatabase)?,
    ))
}

fn uint32(entries: &Dictionary<'_>, key: &str) -> Result<u32, CoreError> {
    Ok(u32::from_le_bytes(
        typed(entries, key, 0x04)?
            .try_into()
            .map_err(|_| CoreError::InvalidDatabase)?,
    ))
}

#[cfg(test)]
fn check_kdf(data: &[u8]) -> Result<(), CoreError> {
    kdf_kind(data).map(|_| ())
}

fn kdf_kind(data: &[u8]) -> Result<KdfKind, CoreError> {
    let entries = dictionary(data)?;
    let uuid = typed(&entries, "$UUID", 0x42)?;
    let allowed: &[&str];
    let kind;
    if uuid == AES3 || uuid == AES4 {
        allowed = &["$UUID", "S", "R"];
        if typed(&entries, "S", 0x42)?.len() != 32 {
            return Err(CoreError::InvalidDatabase);
        }
        let rounds = uint64(&entries, "R")?;
        if rounds == 0 {
            return Err(CoreError::InvalidDatabase);
        }
        if rounds > MAX_AES_ROUNDS {
            return Err(CoreError::ResourceLimit);
        }
        kind = KdfKind::AesKdf;
    } else if uuid == ARGON2D || uuid == ARGON2ID {
        allowed = &["$UUID", "S", "M", "I", "P", "V"];
        let memory = uint64(&entries, "M")?;
        let iterations = uint64(&entries, "I")?;
        let lanes = uint32(&entries, "P")?;
        if memory > MAX_ARGON_MEMORY
            || iterations > MAX_ARGON_ITERATIONS
            || lanes > MAX_ARGON_LANES
            || memory
                .checked_mul(iterations)
                .is_none_or(|work| work > MAX_ARGON_WORK)
        {
            return Err(CoreError::ResourceLimit);
        }
        if lanes == 0
            || iterations == 0
            || memory < u64::from(lanes) * 8 * 1024
            || memory % 1024 != 0
            || !(8..=64).contains(&typed(&entries, "S", 0x42)?.len())
        {
            return Err(CoreError::InvalidDatabase);
        }
        if !matches!(uint32(&entries, "V")?, 0x10 | 0x13) {
            return Err(CoreError::UnsupportedFormat);
        }
        kind = if uuid == ARGON2D {
            KdfKind::Argon2d
        } else {
            KdfKind::Argon2id
        };
    } else {
        return Err(CoreError::UnsupportedFormat);
    }
    // The selected codec ignores Argon2 secret/associated-data and unknown KDF keys.
    // Refuse these instead of silently deriving a key with different semantics.
    if entries.keys().any(|key| !allowed.contains(key)) {
        return Err(CoreError::UnsupportedFormat);
    }
    Ok(kind)
}

/// Called only after the KDBX 4.0/4.1 signature/version check. All slices are borrowed.
pub(super) fn check(data: &[u8]) -> Result<(), CoreError> {
    inspect_kind(data).map(|_| ())
}
pub(super) fn inspect_kind(data: &[u8]) -> Result<KdfKind, CoreError> {
    let mut cursor = Cursor(data.get(12..).ok_or(CoreError::InvalidDatabase)?);
    let mut seen = [false; 256];
    let mut kdf = None;
    for _ in 0..MAX_HEADER_FIELDS {
        let kind = cursor.byte()?;
        let length = cursor.u32()? as usize;
        let consumed = data.len() - cursor.0.len();
        if consumed > MAX_HEADER_BYTES || length > MAX_HEADER_BYTES - consumed {
            return Err(CoreError::ResourceLimit);
        }
        let value = cursor.take(length)?;
        if kind != 1 && seen[kind as usize] {
            return Err(CoreError::InvalidDatabase);
        }
        seen[kind as usize] = true;
        match kind {
            0 => {
                if ![2, 3, 4, 7, 11].iter().all(|id| seen[*id]) {
                    return Err(CoreError::InvalidDatabase);
                }
                cursor.take(64)?;
                return kdf.ok_or(CoreError::InvalidDatabase);
            }
            1 => {} // bounded comment, may repeat
            2 if value.len() == 16 => {}
            3 if value.len() == 4 => {}
            4 if value.len() == 32 => {}
            7 if matches!(value.len(), 12 | 16) => {}
            11 => kdf = Some(kdf_kind(value)?),
            12 => {
                dictionary(value)?;
            }
            2 | 3 | 4 | 7 => return Err(CoreError::InvalidDatabase),
            _ => return Err(CoreError::UnsupportedFormat),
        }
    }
    Err(CoreError::ResourceLimit)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(out: &mut Vec<u8>, kind: u8, key: &str, value: &[u8]) {
        out.push(kind);
        out.extend_from_slice(&(key.len() as u32).to_le_bytes());
        out.extend_from_slice(key.as_bytes());
        out.extend_from_slice(&(value.len() as u32).to_le_bytes());
        out.extend_from_slice(value);
    }

    #[test]
    fn dictionary_minor_versions_pass_preflight_but_other_majors_are_rejected() {
        for version in [[1, 1], [0xff, 1]] {
            let mut params = kdf(AES4, 0, 10, 0);
            params[..2].copy_from_slice(&version);
            assert_eq!(inspect_kind(&header(&params)), Ok(KdfKind::AesKdf));
            assert!(dictionary(&[version[0], version[1], 0]).is_ok());
        }
        for version in [[0, 2], [1, 0]] {
            let mut params = kdf(AES4, 0, 10, 0);
            params[..2].copy_from_slice(&version);
            assert_eq!(check(&header(&params)), Err(CoreError::UnsupportedFormat));
            assert_eq!(
                dictionary(&[version[0], version[1], 0]).err(),
                Some(CoreError::UnsupportedFormat)
            );
        }
    }

    #[test]
    fn inspect_kind_reports_kdf_kind() {
        let kind = |uuid, m, i, p| inspect_kind(&header(&kdf(uuid, m, i, p))).unwrap();
        assert_eq!(kind(AES3, 0, 10, 0), KdfKind::AesKdf);
        assert_eq!(kind(AES4, 0, 10, 0), KdfKind::AesKdf);
        assert_eq!(kind(ARGON2D, MAX_ARGON_MEMORY, 4, 8), KdfKind::Argon2d);
        assert_eq!(kind(ARGON2ID, MAX_ARGON_MEMORY, 4, 8), KdfKind::Argon2id);
    }

    #[test]
    fn mainstream_client_calibrated_kdfs_and_public_custom_data_pass_preflight() {
        const MIB: u64 = 1024 * 1024;
        for (uuid, memory, iterations, lanes, expected) in [
            // 1.0s benchmark on modern Mac/PC (KeePassXC / Strongbox).
            (ARGON2ID, 64 * MIB, 150, 12, KdfKind::Argon2id),
            // Mobile-tuned memory with 1.0s delay (KeePassDX / Strongbox iOS).
            (ARGON2ID, 16 * MIB, 350, 4, KdfKind::Argon2id),
            // Keepass2Android 1 MiB + 1s delay.
            (ARGON2D, MIB, 2500, 2, KdfKind::Argon2d),
            // High-security desktop slider preset (1 GiB, 16 iterations, 16 lanes).
            (ARGON2ID, 1024 * MIB, 16, 16, KdfKind::Argon2id),
            // 1.0s hardware AES benchmark on modern Mac/PC (KeePass 2 / KeePassXC).
            (AES3, 0, 150_000_000, 0, KdfKind::AesKdf),
            (AES4, 0, 150_000_000, 0, KdfKind::AesKdf),
        ] {
            assert_eq!(
                inspect_kind(&header(&kdf(uuid, memory, iterations, lanes))),
                Ok(expected)
            );
        }

        let mut public_custom = vec![0, 1];
        for n in 0..128 {
            item(
                &mut public_custom,
                0x42,
                &format!("synthetic-plugin-key-{n:03}-{}", "k".repeat(160)),
                &[0; 512],
            );
        }
        public_custom.push(0);
        let mut with_public_custom = header(&kdf(ARGON2ID, 64 * MIB, 150, 12));
        let mut extra = vec![];
        field(&mut extra, 12, &public_custom);
        with_public_custom.splice(12..12, extra);
        assert_eq!(inspect_kind(&with_public_custom), Ok(KdfKind::Argon2id));
    }

    fn kdf(uuid: &[u8], memory: u64, iterations: u64, lanes: u32) -> Vec<u8> {
        let mut out = vec![0, 1];
        item(&mut out, 0x42, "$UUID", uuid);
        item(&mut out, 0x42, "S", &[0; 32]);
        if uuid == AES3 || uuid == AES4 {
            item(&mut out, 0x05, "R", &iterations.to_le_bytes());
        } else {
            item(&mut out, 0x05, "M", &memory.to_le_bytes());
            item(&mut out, 0x05, "I", &iterations.to_le_bytes());
            item(&mut out, 0x04, "P", &lanes.to_le_bytes());
            item(&mut out, 0x04, "V", &0x13u32.to_le_bytes());
        }
        out.push(0);
        out
    }

    fn field(out: &mut Vec<u8>, kind: u8, value: &[u8]) {
        out.push(kind);
        out.extend_from_slice(&(value.len() as u32).to_le_bytes());
        out.extend_from_slice(value);
    }

    fn header(kdf: &[u8]) -> Vec<u8> {
        let mut out = vec![0; 12];
        field(&mut out, 2, &[0; 16]);
        field(&mut out, 3, &[0; 4]);
        field(&mut out, 4, &[0; 32]);
        field(&mut out, 7, &[0; 16]);
        field(&mut out, 11, kdf);
        field(&mut out, 0, &[13, 10, 13, 10]);
        out.extend_from_slice(&[0; 64]);
        out
    }

    #[test]
    fn kdf_budgets_reject_extremes_and_combined_work_without_running_kdf() {
        for uuid in [AES3, AES4] {
            assert_eq!(check(&header(&kdf(uuid, 0, MAX_AES_ROUNDS, 0))), Ok(()));
            for rounds in [MAX_AES_ROUNDS + 1, u64::MAX] {
                assert_eq!(
                    check(&header(&kdf(uuid, 0, rounds, 0))),
                    Err(CoreError::ResourceLimit)
                );
            }
        }
        for uuid in [ARGON2D, ARGON2ID] {
            assert_eq!(
                check(&header(&kdf(
                    uuid,
                    MAX_ARGON_MEMORY,
                    MAX_ARGON_WORK / MAX_ARGON_MEMORY,
                    MAX_ARGON_LANES,
                ))),
                Ok(())
            );
            assert_eq!(
                check(&header(&kdf(uuid, 64 * 1024, MAX_ARGON_ITERATIONS, 1))),
                Ok(())
            );
            for (memory, iterations, lanes) in [
                (MAX_ARGON_MEMORY + 1024, 1, 1),
                (u64::MAX, 1, 1),
                (64 * 1024, MAX_ARGON_ITERATIONS + 1, 1),
                (64 * 1024, u64::MAX, 1),
                (
                    u64::from(MAX_ARGON_LANES + 1) * 8 * 1024,
                    1,
                    MAX_ARGON_LANES + 1,
                ),
                (64 * 1024, 1, u32::MAX),
                (MAX_ARGON_MEMORY, (MAX_ARGON_WORK / MAX_ARGON_MEMORY) + 1, 1),
            ] {
                assert_eq!(
                    check(&header(&kdf(uuid, memory, iterations, lanes))),
                    Err(CoreError::ResourceLimit)
                );
            }
            for (memory, iterations, lanes) in
                [(1024, 1, 1), (65537, 1, 1), (65536, 0, 1), (65536, 1, 0)]
            {
                assert_eq!(
                    check(&header(&kdf(uuid, memory, iterations, lanes))),
                    Err(CoreError::InvalidDatabase)
                );
            }
        }
    }

    #[test]
    fn dictionaries_reject_malformed_scalars_duplicates_and_ignored_semantics() {
        let valid = kdf(AES3, 0, 10, 0);
        for length in 0..valid.len() {
            assert!(check_kdf(&valid[..length]).is_err());
        }
        for (kind, value) in [(0x04, vec![0; 3]), (0x05, vec![0; 7]), (0x08, vec![2])] {
            let mut bad = valid[..valid.len() - 1].to_vec();
            item(&mut bad, kind, "unknown", &value);
            bad.push(0);
            assert_eq!(check_kdf(&bad), Err(CoreError::InvalidDatabase));
        }
        for key in ["R", "K", "A", "future"] {
            let mut bad = valid[..valid.len() - 1].to_vec();
            item(&mut bad, 0x05, key, &1u64.to_le_bytes());
            bad.push(0);
            let expected = if key == "R" {
                CoreError::InvalidDatabase
            } else {
                CoreError::UnsupportedFormat
            };
            assert_eq!(check_kdf(&bad), Err(expected));
        }
        let mut trailing = valid;
        trailing.push(0);
        assert_eq!(check_kdf(&trailing), Err(CoreError::InvalidDatabase));
    }

    #[test]
    fn outer_header_truncation_duplicates_and_sizes_are_bounded() {
        let valid = header(&kdf(AES3, 0, 10, 0));
        for length in 0..valid.len() {
            assert!(check(&valid[..length]).is_err());
        }
        let mut duplicate = valid.clone();
        duplicate.splice(12..12, valid[12..33].iter().copied());
        assert_eq!(check(&duplicate), Err(CoreError::InvalidDatabase));
        let mut huge = valid.clone();
        huge[13..17].copy_from_slice(&u32::MAX.to_le_bytes());
        assert_eq!(check(&huge), Err(CoreError::ResourceLimit));
        let mut at_limit = vec![0; 12];
        field(&mut at_limit, 1, &vec![0; MAX_HEADER_BYTES - 17]);
        field(&mut at_limit, 0, &[]);
        assert_eq!(check(&at_limit), Err(CoreError::ResourceLimit));
        let mut many = vec![0; 12];
        for _ in 0..MAX_HEADER_FIELDS {
            field(&mut many, 1, &[]);
        }
        many.extend_from_slice(&valid[12..]);
        assert_eq!(check(&many), Err(CoreError::ResourceLimit));
        let mut custom = vec![0, 1];
        item(&mut custom, 0x05, "short-integer", &[0]);
        custom.push(0);
        let mut bad = valid;
        let mut extra = vec![];
        field(&mut extra, 12, &custom);
        bad.splice(12..12, extra);
        assert_eq!(check(&bad), Err(CoreError::InvalidDatabase));
    }

    #[test]
    fn dictionary_count_and_key_bytes_are_bounded() {
        let mut many = vec![0, 1];
        for n in 0..=MAX_DICTIONARY_ENTRIES {
            item(&mut many, 0x42, &n.to_string(), &[]);
        }
        many.push(0);
        assert_eq!(dictionary(&many).err(), Some(CoreError::ResourceLimit));
        let mut large_key = vec![0, 1];
        item(&mut large_key, 0x42, &"a".repeat(MAX_KEY_BYTES + 1), &[]);
        large_key.push(0);
        assert_eq!(dictionary(&large_key).err(), Some(CoreError::ResourceLimit));
    }

    #[test]
    fn end_of_header_accepts_any_bounded_marker_and_rejects_oversized_or_incomplete() {
        let argon2d = kdf(ARGON2D, 1024 * 1024, 2, 1);
        for marker in [
            &[][..],
            &[13, 10, 13, 10][..],
            &[0x00, 0xd0, 0xad, 0x0a][..],
            &[0xab; 64][..],
        ] {
            let mut out = vec![0; 12];
            field(&mut out, 2, &[0; 16]);
            field(&mut out, 3, &[0; 4]);
            field(&mut out, 4, &[0; 32]);
            field(&mut out, 7, &[0; 16]);
            field(&mut out, 11, &argon2d);
            field(&mut out, 0, marker);
            out.extend_from_slice(&[0; 64]);
            assert_eq!(inspect_kind(&out), Ok(KdfKind::Argon2d));
        }

        let mut base = vec![0; 12];
        field(&mut base, 2, &[0; 16]);
        field(&mut base, 3, &[0; 4]);
        field(&mut base, 4, &[0; 32]);
        field(&mut base, 7, &[0; 16]);
        field(&mut base, 11, &argon2d);

        let mut oversized = base.clone();
        let remaining = MAX_HEADER_BYTES - oversized.len() - 5;
        field(&mut oversized, 0, &vec![0xab; remaining + 1]);
        oversized.extend_from_slice(&[0; 64]);
        assert_eq!(check(&oversized), Err(CoreError::ResourceLimit));

        let mut missing_required = vec![0; 12];
        field(&mut missing_required, 2, &[0; 16]);
        field(&mut missing_required, 3, &[0; 4]);
        field(&mut missing_required, 7, &[0; 16]);
        field(&mut missing_required, 11, &argon2d);
        field(&mut missing_required, 0, &[0x00, 0xd0, 0xad, 0x0a]);
        missing_required.extend_from_slice(&[0; 64]);
        assert_eq!(check(&missing_required), Err(CoreError::InvalidDatabase));

        let mut truncated_trailer = base;
        field(&mut truncated_trailer, 0, &[0x00, 0xd0, 0xad, 0x0a]);
        truncated_trailer.extend_from_slice(&[0; 63]);
        assert_eq!(check(&truncated_trailer), Err(CoreError::InvalidDatabase));
    }
}
