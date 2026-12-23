use super::*;
use hmac::{Hmac, KeyInit, Mac};
use keepass::{
    config::{DatabaseVersion, KdfConfig},
    db::{CustomDataItem, CustomDataValue, Times, Value, fields},
};
use sha2::Sha512;
use zeroize::Zeroizing;

pub(super) const PASSWORD: &str = "synthetic candidate password";

pub(super) fn digest() -> [u8; 32] {
    Sha256::digest(PASSWORD.as_bytes()).into()
}

pub(super) fn save(database: &Database, key: DatabaseKey) -> Vec<u8> {
    let mut encrypted = Vec::new();
    database.save(&mut encrypted, key).unwrap();
    encrypted
}

#[test]
fn candidate_keeps_version_and_applies_edit_with_the_original_factors() {
    for minor in [0, 1] {
        let mut source = Database::new();
        source.config.version = DatabaseVersion::KDB4(minor);
        source.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        source.meta.database_name = Some("synthetic source".to_owned());
        let encrypted = save(&source, DatabaseKey::new().with_password(PASSWORD));

        let certified = CertifiedSource::open(&encrypted, &digest(), None).unwrap();
        let candidate = certified
            .prepare(|database| {
                database.meta.database_description = Some("synthetic edit".to_owned());
                Ok(())
            })
            .unwrap();
        let read_back = super::super::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
        source.meta.database_description = Some("synthetic edit".to_owned());
        assert!(read_back == source);
        assert_eq!(candidate.source_sha256(), &Sha256::digest(&encrypted)[..]);
    }
}

#[test]
fn compound_factors_and_rich_metadata_survive_an_entry_edit() {
    for minor in [0, 1] {
        let mut source = Database::new();
        source.config.version = DatabaseVersion::KDB4(minor);
        source.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let canonical = super::super::canonical_keyfile(&[42; 32]).unwrap();
        let key = key_with_factors(&digest(), Some(&canonical)).unwrap();
        let timestamp = Times::epoch();
        source.meta.database_name_changed = Some(timestamp);
        source.meta.generator = Some("synthetic independent writer".to_owned());
        source.meta.history_max_items = Some(7);
        source.meta.custom_data.insert(
            "example.extension".to_owned(),
            CustomDataItem {
                value: Some(CustomDataValue::String("opaque data".to_owned())),
                last_modification_time: (minor == 1).then_some(timestamp),
            },
        );
        source
            .deleted_objects
            .insert(uuid::Uuid::new_v4(), Some(timestamp));
        let entry_id = {
            let mut root = source.root_mut();
            let mut group = root.add_group();
            group.name = "synthetic group".to_owned();
            if minor == 1 {
                group.tags.push("synthetic group tag".to_owned());
            }
            let mut entry = group.add_entry();
            entry
                .set_icon_custom_new(vec![1, 2, 3])
                .last_modification_time = (minor == 1).then_some(timestamp);
            entry.set_unprotected(fields::TITLE, "synthetic title");
            entry.set_protected(fields::PASSWORD, "synthetic protected value");
            entry.set_protected("otp", "synthetic otp");
            entry.add_attachment("sample.txt", Value::protected(vec![4, 5, 6]));
            let previous = (*entry).clone();
            entry.history.get_or_insert_default().append_entry(previous);
            entry.id()
        };
        let encrypted = save(&source, key.clone());
        let mut expected = super::super::read_with_key(&encrypted, key.clone()).unwrap();
        assert!(expected.meta == source.meta);
        assert!(expected.deleted_objects == source.deleted_objects);
        let baseline = expected.entry(entry_id).unwrap();
        assert_eq!(baseline.history.as_ref().unwrap().get_entries().len(), 1);
        assert!(baseline.attachments_named().any(|(name, attachment)| {
            name == "sample.txt" && attachment.data == Value::protected(vec![4, 5, 6])
        }));
        assert!(baseline.fields[fields::PASSWORD].is_protected());
        assert!(baseline.fields["otp"].is_protected());
        assert_eq!(
            CertifiedSource::open(&encrypted, &digest(), None).err(),
            Some(WriteError::Read(ReadError::WrongPassword))
        );
        let certified = CertifiedSource::open(&encrypted, &digest(), Some(&canonical)).unwrap();
        let candidate = certified
            .prepare(|database| {
                database
                    .entry_mut(entry_id)
                    .unwrap()
                    .set_unprotected(fields::TITLE, "synthetic revised title");
                Ok(())
            })
            .unwrap();
        expected
            .entry_mut(entry_id)
            .unwrap()
            .set_unprotected(fields::TITLE, "synthetic revised title");
        let read_back = super::super::read_with_key(candidate.encrypted_bytes(), key).unwrap();
        assert!(read_back == expected);
        assert!(
            super::super::read(candidate.encrypted_bytes(), PASSWORD)
                .is_err_and(|error| error == ReadError::WrongPassword)
        );
    }
}

#[test]
fn candidate_preserves_dangling_navigation_ids_but_rejects_dangling_recycle_id() {
    let dangling = uuid::Uuid::from_u128(0x96);
    let mut source = Database::new();
    source.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    source.meta.last_selected_group = Some(dangling);
    source.meta.last_top_visible_group = Some(dangling);
    let encrypted = save(&source, DatabaseKey::new().with_password(PASSWORD));
    let candidate = CertifiedSource::open(&encrypted, &digest(), None)
        .unwrap()
        .prepare(|database| {
            database.meta.database_description = Some("synthetic edit".to_owned());
            Ok(())
        })
        .unwrap();
    let output = super::super::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(output.meta.last_selected_group, Some(dangling));
    assert_eq!(output.meta.last_top_visible_group, Some(dangling));

    source.meta.recyclebin_uuid = Some(dangling);
    let encrypted = save(&source, DatabaseKey::new().with_password(PASSWORD));
    assert_eq!(
        CertifiedSource::open(&encrypted, &digest(), None).err(),
        Some(WriteError::Restricted(
            WriteRestriction::UnresolvedReferences
        ))
    );
}

#[test]
fn changed_format_is_refused() {
    let mut source = Database::new();
    source.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let encrypted = save(&source, DatabaseKey::new().with_password(PASSWORD));
    let source = CertifiedSource::open(&encrypted, &digest(), None).unwrap();
    let result = source.prepare(|edited| {
        edited.config.kdf_config = KdfConfig::Aes { rounds: 11 };
        Ok(())
    });
    assert_eq!(result.err(), Some(WriteError::SourceChanged));
}

#[test]
fn sparse_attachment_ids_keep_current_and_historical_bytes() {
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let removed = {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.add_attachment("first", Value::protected(vec![1]));
        entry.add_attachment("second", Value::protected(vec![2]));
        entry.id()
    };
    let surviving = {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "synthetic surviving entry");
        entry.add_attachment("same.txt", Value::unprotected(vec![3]));
        entry.id()
    };
    let original = save(&database, DatabaseKey::new().with_password(PASSWORD));
    let source = CertifiedSource::open(&original, &digest(), None).unwrap();
    let candidate = source
        .prepare(|edited| {
            assert!(edited.delete_entry_permanently(removed));
            let mut surviving_entry = edited.entry_mut(surviving).unwrap();
            let previous = (*surviving_entry).clone();
            surviving_entry
                .history
                .get_or_insert_default()
                .append_entry(previous);
            assert!(edited.edit_entry_attachments_without_history(
                surviving,
                &["same.txt"],
                &[("same.txt", &[4])],
            ));
            Ok(())
        })
        .unwrap();
    let reopened = super::super::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert!(reopened.entry(removed).is_none());
    let current = reopened.entry(surviving).unwrap();
    let historic = current.historical(0).unwrap();
    assert!(
        current.attachments_named().any(|(name, binary)| {
            name == "same.txt" && binary.data == Value::protected(vec![4])
        })
    );
    assert!(historic.attachments_named().any(|(name, binary)| {
        name == "same.txt" && binary.data == Value::unprotected(vec![3])
    }));
}

#[test]
fn authenticated_unmodeled_header_is_readable_but_cannot_produce_a_candidate() {
    let mut source = Database::new();
    source.config.kdf_config = KdfConfig::Argon2id {
        iterations: 1,
        memory: 8 * 1024,
        parallelism: 1,
        version: argon2::Version::Version13,
    };
    let original = save(&source, DatabaseKey::new().with_password(PASSWORD));
    let mut master_seed = &[][..];
    let mut salt = &[][..];
    let mut offset = 12;
    loop {
        let size = u32::from_le_bytes(original[offset + 1..offset + 5].try_into().unwrap());
        let next = offset + 5 + size as usize;
        let value = &original[offset + 5..next];
        match original[offset] {
            0 => break,
            4 => master_seed = value,
            11 => salt = dictionary_value(value, b"S"),
            _ => {}
        }
        offset = next;
    }
    let mut header = original[..offset].to_vec();
    header.extend_from_slice(&[1, 4, 0, 0, 0]);
    header.extend_from_slice(b"note");
    let footer = offset
        + 5
        + u32::from_le_bytes(original[offset + 1..offset + 5].try_into().unwrap()) as usize;
    header.extend_from_slice(&original[offset..footer]);
    let composite = Zeroizing::new(Sha256::digest(digest()).to_vec());
    let transformed = Zeroizing::new(
        argon2::hash_raw(
            &composite,
            salt,
            &argon2::Config {
                mem_cost: 8,
                time_cost: 1,
                lanes: 1,
                variant: argon2::Variant::Argon2id,
                version: argon2::Version::Version13,
                hash_length: 32,
                ..Default::default()
            },
        )
        .unwrap(),
    );
    // The payload stays authenticated under the original block key.
    // Only the outer header digest and HMAC cover the added comment.
    let mut block_key = Sha512::new();
    block_key.update(master_seed);
    block_key.update(&*transformed);
    block_key.update([1]);
    let mut header_key = Sha512::new();
    header_key.update(u64::MAX.to_le_bytes());
    header_key.update(block_key.finalize());
    let mut mac = Hmac::<Sha256>::new_from_slice(&header_key.finalize()).unwrap();
    mac.update(&header);
    header.extend(Sha256::digest(&header));
    header.extend(mac.finalize().into_bytes());
    header.extend_from_slice(&original[footer + 64..]);

    assert!(super::super::read(&header, PASSWORD).is_ok());
    assert_eq!(
        CertifiedSource::open(&header, &digest(), None).err(),
        Some(WriteError::Restricted(WriteRestriction::UnmodeledData))
    );
}

fn dictionary_value<'a>(data: &'a [u8], wanted: &[u8]) -> &'a [u8] {
    let mut rest = &data[2..];
    while rest[0] != 0 {
        let (name, next) = size_prefixed(&rest[1..]);
        let (value, next_pair) = size_prefixed(next);
        if name == wanted {
            return value;
        }
        rest = next_pair;
    }
    panic!("synthetic KDF parameter missing");
}

fn size_prefixed(data: &[u8]) -> (&[u8], &[u8]) {
    let length = u32::from_le_bytes(data[..4].try_into().unwrap()) as usize;
    data[4..].split_at(length)
}

#[test]
fn candidate_does_not_retain_cloned_verified_database() {
    let mut source = Database::new();
    source.config.version = DatabaseVersion::KDB4(1);
    source.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    source.meta.database_name = Some("synthetic source".to_owned());
    let encrypted = save(&source, DatabaseKey::new().with_password(PASSWORD));

    let certified = CertifiedSource::open(&encrypted, &digest(), None).unwrap();
    let candidate = certified
        .prepare(|database| {
            database.meta.database_description = Some("synthetic edit".to_owned());
            Ok(())
        })
        .unwrap();
    let read_back = super::super::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(
        read_back.meta.database_description.as_deref(),
        Some("synthetic edit")
    );
}

#[test]
fn resident_unlocked_charge_is_counted_against_max_parse_bytes_on_open_and_prepare() {
    let mut source = Database::new();
    source.config.version = DatabaseVersion::KDB4(1);
    source.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    source.meta.database_name = Some("synthetic budget source".to_owned());
    let encrypted = save(&source, DatabaseKey::new().with_password(PASSWORD));

    assert_eq!(
        CertifiedSource::open_with_resident_charge(&encrypted, &digest(), None, MAX_PARSE_BYTES)
            .err(),
        Some(WriteError::ResourceLimit)
    );
    assert_eq!(
        CertifiedSource::open_with_resident_charge(
            &encrypted,
            &digest(),
            None,
            MAX_PARSE_BYTES - 1024,
        )
        .err(),
        Some(WriteError::ResourceLimit)
    );

    let small_headroom = MAX_PARSE_BYTES - 256 * 1024;
    let certified =
        CertifiedSource::open_with_resident_charge(&encrypted, &digest(), None, small_headroom)
            .expect("small synthetic database must fit remaining parse headroom");
    let rejected = certified.prepare(|database| {
        database.meta.database_description = Some("x".repeat(200 * 1024));
        Ok(())
    });
    assert_eq!(rejected.err(), Some(WriteError::ResourceLimit));

    let ample_headroom = MAX_PARSE_BYTES - 4 * 1024 * 1024;
    let candidate =
        CertifiedSource::open_with_resident_charge(&encrypted, &digest(), None, ample_headroom)
            .unwrap()
            .prepare(|database| {
                database.meta.database_description = Some("x".repeat(200 * 1024));
                Ok(())
            })
            .unwrap();
    let read_back = super::super::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(
        read_back.meta.database_description.as_deref().map(str::len),
        Some(200 * 1024)
    );
}

fn outer_end_of_header(data: &[u8]) -> &[u8] {
    let mut offset = 12;
    loop {
        let kind = data[offset];
        let size = u32::from_le_bytes(data[offset + 1..offset + 5].try_into().unwrap()) as usize;
        let value = &data[offset + 5..offset + 5 + size];
        if kind == 0 {
            return value;
        }
        offset += 5 + size;
    }
}

#[test]
fn non_standard_end_of_header_opens_and_saves_with_standard_marker() {
    use keepass::config::{CompressionConfig, OuterCipherConfig};

    let mut source = Database::new();
    source.config.version = DatabaseVersion::KDB4(0);
    source.config.outer_cipher_config = OuterCipherConfig::AES256;
    source.config.compression_config = CompressionConfig::GZip;
    source.config.kdf_config = KdfConfig::Argon2 {
        iterations: 2,
        memory: 1024 * 1024,
        parallelism: 1,
        version: argon2::Version::Version13,
    };
    {
        let mut root = source.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic entry");
        entry.set_protected(fields::PASSWORD, "SYNTHETIC_SECRET");
    }
    let original = save(&source, DatabaseKey::new().with_password(PASSWORD));

    let mut master_seed = &[][..];
    let mut salt = &[][..];
    let mut offset = 12;
    loop {
        let size = u32::from_le_bytes(original[offset + 1..offset + 5].try_into().unwrap());
        let next = offset + 5 + size as usize;
        let value = &original[offset + 5..next];
        match original[offset] {
            0 => break,
            4 => master_seed = value,
            11 => salt = dictionary_value(value, b"S"),
            _ => {}
        }
        offset = next;
    }
    let old_end_len = u32::from_le_bytes(original[offset + 1..offset + 5].try_into().unwrap());
    let footer = offset + 5 + old_end_len as usize;

    let non_standard = [0x00, 0xd0, 0xad, 0x0a];
    let mut rewritten = original[..offset].to_vec();
    rewritten.push(0);
    rewritten.extend_from_slice(&(non_standard.len() as u32).to_le_bytes());
    rewritten.extend_from_slice(&non_standard);

    let composite = Zeroizing::new(Sha256::digest(digest()).to_vec());
    let transformed = Zeroizing::new(
        argon2::hash_raw(
            &composite,
            salt,
            &argon2::Config {
                mem_cost: 1024,
                time_cost: 2,
                lanes: 1,
                variant: argon2::Variant::Argon2d,
                version: argon2::Version::Version13,
                hash_length: 32,
                ..Default::default()
            },
        )
        .unwrap(),
    );
    let mut block_key = Sha512::new();
    block_key.update(master_seed);
    block_key.update(&*transformed);
    block_key.update([1]);
    let mut header_key = Sha512::new();
    header_key.update(u64::MAX.to_le_bytes());
    header_key.update(block_key.finalize());
    let mut mac = Hmac::<Sha256>::new_from_slice(&header_key.finalize()).unwrap();
    mac.update(&rewritten);
    rewritten.extend(Sha256::digest(&rewritten));
    rewritten.extend(mac.finalize().into_bytes());
    rewritten.extend_from_slice(&original[footer + 64..]);

    assert_eq!(outer_end_of_header(&rewritten), &non_standard);
    assert_eq!(super::super::inspect_header(&rewritten), Ok(0));
    assert_eq!(
        super::super::inspect_kdf(&rewritten),
        Ok(super::super::KdfKind::Argon2d)
    );
    let opened = super::super::read(&rewritten, PASSWORD).unwrap();
    assert_eq!(
        opened
            .root()
            .entry_by_name("Synthetic entry")
            .unwrap()
            .get_password(),
        Some("SYNTHETIC_SECRET")
    );

    let candidate = CertifiedSource::open(&rewritten, &digest(), None)
        .unwrap()
        .prepare(|database| {
            database.meta.database_description = Some("synthetic resave".to_owned());
            Ok(())
        })
        .unwrap();
    assert_eq!(
        outer_end_of_header(candidate.encrypted_bytes()),
        &[0x0d, 0x0a, 0x0d, 0x0a]
    );
    let resaved = super::super::read(candidate.encrypted_bytes(), PASSWORD).unwrap();
    assert_eq!(
        resaved.meta.database_description.as_deref(),
        Some("synthetic resave")
    );
    assert_eq!(
        resaved
            .root()
            .entry_by_name("Synthetic entry")
            .unwrap()
            .get_password(),
        Some("SYNTHETIC_SECRET")
    );
}
