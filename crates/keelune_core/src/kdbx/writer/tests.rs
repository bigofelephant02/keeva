use super::*;
use hmac::{Hmac, KeyInit, Mac};
use keepass::{
    config::{DatabaseVersion, KdfConfig},
    db::{CustomDataItem, CustomDataValue, Times, Value, fields},
};
use sha2::Sha512;
use std::{
    ffi::OsString,
    fs,
    process::{Command, Stdio},
};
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
        check_keepassxc(
            candidate.encrypted_bytes(),
            PASSWORD,
            Some(&[42; 32]),
            "synthetic group/synthetic revised title",
            "sample.txt",
            &[4, 5, 6],
        );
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
    check_keepassxc(
        candidate.encrypted_bytes(),
        PASSWORD,
        None,
        "synthetic surviving entry",
        "same.txt",
        &[4],
    );
}

// A manual interop check with the independent KeePassXC client. The ordinary
// unit tests do not depend on an installed app.
pub(super) fn check_keepassxc(
    encrypted: &[u8],
    password: &str,
    keyfile: Option<&[u8]>,
    entry: &str,
    attachment: &str,
    expected: &[u8],
) {
    let Some(client) = KeePassXc::configured() else {
        return;
    };
    fs::write(client.directory.path().join("synthetic.kdbx"), encrypted).unwrap();
    let mut args = vec![];
    if let Some(keyfile) = keyfile {
        fs::write(client.directory.path().join("synthetic.key"), keyfile).unwrap();
        args.extend(["-k", "synthetic.key"]);
    }
    client.check_attachment(&args, password, entry, attachment, expected);
}

struct KeePassXc {
    cli: OsString,
    directory: tempfile::TempDir,
}

impl KeePassXc {
    fn configured() -> Option<Self> {
        Some(Self {
            cli: std::env::var_os("KEELUNE_KEEPASSXC_CLI")?,
            directory: tempfile::tempdir().unwrap(),
        })
    }

    fn run(&self, operation: &str, args: &[&str], inputs: &[&str]) -> Vec<u8> {
        let mut child = Command::new(&self.cli)
            .current_dir(self.directory.path())
            .args([operation, "-q"])
            .args(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let mut stdin = child.stdin.take().unwrap();
        for input in inputs {
            writeln!(stdin, "{input}").unwrap();
        }
        drop(stdin);
        let result = child.wait_with_output().unwrap();
        assert!(result.status.success(), "KeePassXC {operation} failed");
        result.stdout
    }

    fn check_attachment(
        &self,
        options: &[&str],
        password: &str,
        entry: &str,
        name: &str,
        expected: &[u8],
    ) {
        let mut args = options.to_vec();
        args.extend(["synthetic.kdbx", entry, name, "exported.bin"]);
        self.run("attachment-export", &args, &[password]);
        let path = self.directory.path().join("exported.bin");
        let exported = fs::read(&path).unwrap();
        fs::remove_file(path).unwrap();
        assert!(
            exported == expected,
            "KeePassXC exported different attachment bytes"
        );
    }
}

#[test]
fn keepassxc_created_database_round_trips_through_keelune_edit() {
    let Some(client) = KeePassXc::configured() else {
        return;
    };
    const ENTRY: &str = "Group/Entry";
    const ORIGINAL_USER: &str = "synthetic original user";
    const ORIGINAL_PASSWORD: &str = "synthetic original field";
    const URL: &str = "https://synthetic.example.invalid/";
    const NOTES: &str = "synthetic notes";
    const EDITED_USER: &str = "synthetic edited user";
    const EDITED_PASSWORD: &str = "synthetic edited field";
    const ORIGINAL_ATTACHMENT: &[u8] = &[0, 201, 10, 255];
    const NEW_ATTACHMENT: &[u8] = &[13, 255, 0, 98];

    let dir = client.directory.path();
    // Group tags require KDBX 4.1. KeePassXC chooses the output version on import.
    fs::write(dir.join("source.xml"), "<KeePassFile><Meta/><Root><Group><Name>Root</Name><Group><Name>Group</Name><Tags>interop</Tags></Group></Group></Root></KeePassFile>").unwrap();
    client.run(
        "import",
        &["-p", "-t", "100", "source.xml", "synthetic.kdbx"],
        &[PASSWORD, PASSWORD],
    );
    client.run(
        "add",
        &[
            "-u",
            ORIGINAL_USER,
            "--url",
            URL,
            "--notes",
            NOTES,
            "-p",
            "synthetic.kdbx",
            ENTRY,
        ],
        &[PASSWORD, ORIGINAL_PASSWORD],
    );
    fs::write(dir.join("source.bin"), ORIGINAL_ATTACHMENT).unwrap();
    client.run(
        "attachment-import",
        &["synthetic.kdbx", ENTRY, "original.bin", "source.bin"],
        &[PASSWORD],
    );

    let file = dir.join("synthetic.kdbx");
    let encrypted = fs::read(&file).unwrap();
    assert_eq!(encrypted.get(8..12), Some([1, 0, 4, 0].as_slice()));
    let original = super::super::read(&encrypted, PASSWORD).unwrap();
    let root = original.root();
    let group = root.group_by_name("Group").expect("source group missing");
    assert!(
        group.tags.iter().any(|tag| tag == "interop"),
        "source group tag missing"
    );
    let entry = group.entry_by_name("Entry").expect("source entry missing");
    assert!(
        entry.get_username() == Some(ORIGINAL_USER),
        "source username differs"
    );
    assert!(
        entry.get_password() == Some(ORIGINAL_PASSWORD),
        "source password differs"
    );
    assert!(entry.get_url() == Some(URL), "source URL differs");
    assert!(
        entry.get(fields::NOTES) == Some(NOTES),
        "source notes differ"
    );
    assert!(entry.fields[fields::PASSWORD].is_protected());
    assert!(
        entry
            .attachments_named()
            .any(|(name, binary)| name == "original.bin"
                && binary.data.as_slice() == ORIGINAL_ATTACHMENT),
        "source attachment differs"
    );
    let id = entry.id();
    let candidate = CertifiedSource::open(&encrypted, &digest(), None)
        .unwrap()
        .prepare(|database| {
            let mut edit = database.entry_mut(id).ok_or(WriteError::Edit)?;
            edit.set_unprotected(fields::USERNAME, EDITED_USER);
            edit.set_protected(fields::PASSWORD, EDITED_PASSWORD);
            edit.add_attachment("new.bin", Value::protected(NEW_ATTACHMENT.to_vec()));
            Ok(())
        })
        .unwrap();
    fs::write(&file, candidate.encrypted_bytes()).unwrap();
    let reopened = super::super::read(&fs::read(&file).unwrap(), PASSWORD).unwrap();
    let root = reopened.root();
    let group = root.group_by_name("Group").expect("edited group missing");
    assert!(
        group.tags.iter().any(|tag| tag == "interop"),
        "edited group tag missing"
    );
    assert!(reopened.entry(id).unwrap().fields[fields::PASSWORD].is_protected());
    let shown = client.run(
        "show",
        &[
            "-s",
            "-a",
            "UserName",
            "-a",
            "Password",
            "-a",
            "URL",
            "-a",
            "Notes",
            "synthetic.kdbx",
            ENTRY,
        ],
        &[PASSWORD],
    );
    assert!(
        shown == format!("{EDITED_USER}\n{EDITED_PASSWORD}\n{URL}\n{NOTES}\n").as_bytes(),
        "KeePassXC read different edited fields"
    );
    client.check_attachment(&[], PASSWORD, ENTRY, "original.bin", ORIGINAL_ATTACHMENT);
    client.check_attachment(&[], PASSWORD, ENTRY, "new.bin", NEW_ATTACHMENT);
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

    // Exhausting MAX_PARSE_BYTES with a resident unlocked model rejects before parsing.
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

    // Fits at open, but after editing, resident + source leaves insufficient budget for encode/verify.
    let small_headroom = MAX_PARSE_BYTES - 256 * 1024;
    let certified =
        CertifiedSource::open_with_resident_charge(&encrypted, &digest(), None, small_headroom)
            .expect("small synthetic database must fit remaining parse headroom");
    let rejected = certified.prepare(|database| {
        database.meta.database_description = Some("x".repeat(200 * 1024));
        Ok(())
    });
    assert_eq!(rejected.err(), Some(WriteError::ResourceLimit));

    // With sufficient remaining parse budget, the exact same edit succeeds and round-trips.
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
