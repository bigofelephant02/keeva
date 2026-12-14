use std::mem::size_of;

use keepass::{
    Database,
    config::DatabaseVersion,
    db::{EntryId, EntryRef, GroupId, GroupRef, Times, Value, fields},
};
use sha2::{Digest, Sha256};
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::kdbx::{
    MAX_DATABASE_BYTES, MAX_PARSE_BYTES, MAX_PASSWORD_BYTES,
    read_with_canonical_factors_cached_within_budget, save_kdbx4_limited_bytes,
    writer::{WriteError, WriteRestriction},
};

use super::{
    ImportFormat, ImportPlan, ImportSourceHint, ImportedAttachment, ImportedEntry, ImportedField,
    ImportedGroup, MAX_IMPORT_DEPTH, MAX_IMPORT_ENTRIES, MAX_IMPORT_GROUPS, ParsedImport,
    TransferError,
};

pub fn is_kdbx_magic(bytes: &[u8]) -> bool {
    bytes.len() >= 8
        && bytes[..4] == [0x03, 0xd9, 0xa2, 0x9a]
        && matches!(bytes[4..8], [0x65..=0x67, 0xfb, 0x4b, 0xb5])
}

pub fn preflight_import_kdbx(bytes: &[u8]) -> Result<(), TransferError> {
    if bytes.len() > MAX_DATABASE_BYTES {
        return Err(TransferError::TooLarge);
    }
    crate::kdbx::inspect_kdf(bytes)
        .map(|_| ())
        .map_err(TransferError::from)
}

pub fn parse_import_kdbx(
    bytes: &[u8],
    password: &str,
    canonical_keyfile: Option<&str>,
    resident_charge: usize,
) -> Result<ParsedImport, TransferError> {
    if bytes.len() > MAX_DATABASE_BYTES {
        return Err(TransferError::TooLarge);
    }
    if password.len() > MAX_PASSWORD_BYTES {
        return Err(TransferError::ResourceLimit);
    }
    validate_canonical_keyfile(canonical_keyfile)?;

    let digest = Zeroizing::new(Sha256::digest(password.as_bytes()).into());
    let (db, _) = read_with_canonical_factors_cached_within_budget(
        bytes,
        &digest,
        canonical_keyfile,
        None,
        resident_charge,
    )?;

    let bin_id = crate::view::bin(&db);
    let mut entry_count = 0usize;
    let mut group_count = 0usize;

    let mut root_entries = Vec::new();
    for entry in db.root().entries() {
        entry_count += 1;
        if entry_count > MAX_IMPORT_ENTRIES {
            return Err(TransferError::TooManyItems);
        }
        root_entries.push(convert_kdbx_entry(&entry));
    }

    let mut groups = Vec::new();
    for child in db.root().groups() {
        if Some(child.id()) == bin_id {
            continue;
        }
        groups.push(convert_kdbx_group(
            &child,
            bin_id,
            1,
            &mut entry_count,
            &mut group_count,
        )?);
    }

    if entry_count == 0 {
        return Err(TransferError::EmptySource);
    }

    Ok(ParsedImport {
        format: ImportFormat::Kdbx,
        hint: ImportSourceHint::Kdbx,
        root_entries,
        groups,
        skipped_rows: 0,
    })
}

fn convert_kdbx_group(
    group: &GroupRef<'_>,
    bin_id: Option<GroupId>,
    depth: usize,
    entry_count: &mut usize,
    group_count: &mut usize,
) -> Result<ImportedGroup, TransferError> {
    if depth > MAX_IMPORT_DEPTH {
        return Err(TransferError::ResourceLimit);
    }
    *group_count += 1;
    if *group_count > MAX_IMPORT_GROUPS {
        return Err(TransferError::TooManyItems);
    }

    let mut entries = Vec::new();
    for entry in group.entries() {
        *entry_count += 1;
        if *entry_count > MAX_IMPORT_ENTRIES {
            return Err(TransferError::TooManyItems);
        }
        entries.push(convert_kdbx_entry(&entry));
    }

    let mut groups = Vec::new();
    for child in group.groups() {
        if Some(child.id()) == bin_id {
            continue;
        }
        groups.push(convert_kdbx_group(
            &child,
            bin_id,
            depth + 1,
            entry_count,
            group_count,
        )?);
    }

    Ok(ImportedGroup {
        name: group.name.clone(),
        entries,
        groups,
    })
}

fn convert_kdbx_entry(entry: &EntryRef<'_>) -> ImportedEntry {
    let title = entry
        .fields
        .get(fields::TITLE)
        .map(|v| v.get().clone())
        .unwrap_or_default();
    let username = entry
        .fields
        .get(fields::USERNAME)
        .map(|v| v.get().clone())
        .unwrap_or_default();
    let password = Zeroizing::new(
        entry
            .fields
            .get(fields::PASSWORD)
            .map(|v| v.get().clone())
            .unwrap_or_default(),
    );
    let url = entry
        .fields
        .get(fields::URL)
        .map(|v| v.get().clone())
        .unwrap_or_default();
    let notes = Zeroizing::new(
        entry
            .fields
            .get(fields::NOTES)
            .map(|v| v.get().clone())
            .unwrap_or_default(),
    );
    let totp = entry
        .fields
        .get(fields::OTP)
        .and_then(|v| (!v.get().is_empty()).then(|| Zeroizing::new(v.get().clone())));

    let mut custom_fields: Vec<ImportedField> = entry
        .fields
        .iter()
        .filter(|(k, _)| {
            !matches!(
                k.as_str(),
                fields::TITLE
                    | fields::USERNAME
                    | fields::PASSWORD
                    | fields::URL
                    | fields::NOTES
                    | fields::OTP
            )
        })
        .map(|(k, v)| ImportedField {
            name: k.clone(),
            value: Zeroizing::new(v.get().clone()),
            protected: v.is_protected(),
        })
        .collect();
    custom_fields.sort_by(|a, b| a.name.cmp(&b.name));

    let mut attachments: Vec<ImportedAttachment> = entry
        .attachments_named()
        .map(|(name, att)| ImportedAttachment {
            name: name.to_owned(),
            bytes: Zeroizing::new(att.data.get().clone()),
        })
        .collect();
    attachments.sort_by(|a, b| a.name.cmp(&b.name));

    ImportedEntry {
        title,
        username,
        password,
        url,
        notes,
        totp,
        tags: entry.tags.clone(),
        fields: custom_fields,
        attachments,
    }
}

pub fn export_csv(db: &Database) -> Zeroizing<Vec<u8>> {
    let mut out = Zeroizing::new(Vec::new());
    out.extend_from_slice(
        b"\"Group\",\"Title\",\"Username\",\"Password\",\"URL\",\"Notes\",\"TOTP\",\"Tags\"\r\n",
    );
    let bin_id = crate::view::bin(db);
    write_csv_group(&db.root(), "", bin_id, &mut out);
    out
}

fn write_csv_group(group: &GroupRef<'_>, path: &str, bin_id: Option<GroupId>, out: &mut Vec<u8>) {
    for entry in group.entries() {
        write_csv_field(out, path);
        out.push(b',');
        write_csv_field(out, entry.get(fields::TITLE).unwrap_or(""));
        out.push(b',');
        write_csv_field(out, entry.get(fields::USERNAME).unwrap_or(""));
        out.push(b',');
        write_csv_field(out, entry.get(fields::PASSWORD).unwrap_or(""));
        out.push(b',');
        write_csv_field(out, entry.get(fields::URL).unwrap_or(""));
        out.push(b',');
        write_csv_field(out, entry.get(fields::NOTES).unwrap_or(""));
        out.push(b',');
        write_csv_field(out, entry.get(fields::OTP).unwrap_or(""));
        out.push(b',');
        write_csv_tags(out, &entry.tags);
        out.extend_from_slice(b"\r\n");
    }

    for child in group.groups() {
        if Some(child.id()) == bin_id {
            continue;
        }
        let child_path = if path.is_empty() {
            child.name.clone()
        } else {
            format!("{path}/{}", child.name)
        };
        write_csv_group(&child, &child_path, bin_id, out);
    }
}

fn write_csv_escaped_bytes(out: &mut Vec<u8>, value: &str) {
    let bytes = value.as_bytes();
    let mut start = 0usize;
    for (idx, &byte) in bytes.iter().enumerate() {
        if byte == b'"' {
            out.extend_from_slice(&bytes[start..=idx]);
            out.push(b'"');
            start = idx + 1;
        }
    }
    out.extend_from_slice(&bytes[start..]);
}

fn write_csv_field(out: &mut Vec<u8>, value: &str) {
    out.push(b'"');
    write_csv_escaped_bytes(out, value);
    out.push(b'"');
}

fn write_csv_tags(out: &mut Vec<u8>, tags: &[String]) {
    out.push(b'"');
    for (idx, tag) in tags.iter().enumerate() {
        if idx > 0 {
            out.push(b';');
        }
        write_csv_escaped_bytes(out, tag);
    }
    out.push(b'"');
}

pub fn export_kdbx4(
    db: &Database,
    digest: &[u8; 32],
    canonical_keyfile: Option<&str>,
    resident_charge: usize,
) -> Result<Zeroizing<Vec<u8>>, TransferError> {
    validate_canonical_keyfile(canonical_keyfile)?;

    let export_charge = db
        .heap_allocation_charge()
        .ok_or(TransferError::ResourceLimit)?;
    let total_resident = resident_charge
        .checked_add(export_charge)
        .ok_or(TransferError::ResourceLimit)?;
    let conversion_bytes = MAX_PARSE_BYTES
        .checked_sub(total_resident)
        .ok_or(TransferError::ResourceLimit)?;

    let mut cloned = db.clone();
    cloned.config.version = DatabaseVersion::KDB4(1);

    save_kdbx4_limited_bytes(&cloned, digest, canonical_keyfile, conversion_bytes).map_err(
        |error| match error {
            WriteError::Read(read_err) => TransferError::from(read_err),
            WriteError::ResourceLimit => TransferError::ResourceLimit,
            WriteError::Restricted(WriteRestriction::UnsupportedModel) => {
                TransferError::UnsupportedVersion
            }
            _ => TransferError::EncodeFailed,
        },
    )
}

pub(super) fn apply_import_plan(plan: &ImportPlan, db: &mut Database) -> Result<Uuid, WriteError> {
    if plan.target_group_name.trim().is_empty()
        || plan.target_group_name.len() > 4096
        || plan.target_group_name.contains('\0')
    {
        return Err(WriteError::Edit);
    }

    if plan.parsed.entry_count() > MAX_IMPORT_ENTRIES
        || plan.parsed.group_count() > MAX_IMPORT_GROUPS
        || max_group_depth(&plan.parsed.groups) > MAX_IMPORT_DEPTH
    {
        return Err(WriteError::ResourceLimit);
    }

    let current_charge = db
        .heap_allocation_charge()
        .ok_or(WriteError::ResourceLimit)?;
    let added_charge = prospective_import_charge(plan).ok_or(WriteError::ResourceLimit)?;
    if current_charge
        .checked_add(added_charge)
        .is_none_or(|total| total > MAX_PARSE_BYTES)
    {
        return Err(WriteError::ResourceLimit);
    }

    let times = Times::new();
    let target_id = GroupId::new();
    {
        let mut root = db.root_mut();
        let mut target = root
            .add_group_with_id(target_id)
            .map_err(|_| WriteError::Edit)?;
        target.name = plan.target_group_name.clone();
        target.times = times.clone();
    }

    if let Err(err) = insert_group_contents(
        db,
        target_id,
        &plan.parsed.root_entries,
        &plan.parsed.groups,
        &times,
    ) {
        if let Some(target) = db.group_mut(target_id) {
            target.remove();
        }
        return Err(err);
    }

    if db
        .heap_allocation_charge()
        .is_none_or(|total| total > MAX_PARSE_BYTES)
    {
        if let Some(target) = db.group_mut(target_id) {
            target.remove();
        }
        return Err(WriteError::ResourceLimit);
    }

    Ok(target_id.uuid())
}

fn insert_group_contents(
    db: &mut Database,
    group_id: GroupId,
    entries: &[ImportedEntry],
    subgroups: &[ImportedGroup],
    times: &Times,
) -> Result<(), WriteError> {
    for item in entries {
        let entry_id = EntryId::new();
        let mut group = db.group_mut(group_id).ok_or(WriteError::Edit)?;
        let mut entry = group
            .add_entry_with_id(entry_id)
            .map_err(|_| WriteError::Edit)?;
        entry.times = times.clone();
        entry.set_unprotected(fields::TITLE, &item.title);
        if !item.username.is_empty() {
            entry.set_unprotected(fields::USERNAME, &item.username);
        }
        if !item.password.is_empty() {
            entry.set_protected(fields::PASSWORD, item.password.as_str());
        }
        if !item.url.is_empty() {
            entry.set_unprotected(fields::URL, &item.url);
        }
        if !item.notes.is_empty() {
            entry.set_unprotected(fields::NOTES, item.notes.as_str());
        }
        if let Some(totp) = &item.totp
            && !totp.is_empty()
        {
            entry.set_protected(fields::OTP, totp.as_str());
        }
        entry.tags = item
            .tags
            .iter()
            .filter(|tag| !tag.trim().is_empty())
            .cloned()
            .collect();
        for field in &item.fields {
            if field.name.is_empty() || entry.fields.contains_key(&field.name) {
                continue;
            }
            if field.protected {
                entry.set_protected(&field.name, field.value.as_str());
            } else {
                entry.set_unprotected(&field.name, field.value.as_str());
            }
        }
        for att in &item.attachments {
            if att.name.is_empty() {
                continue;
            }
            entry.add_attachment(att.name.clone(), Value::protected(att.bytes.to_vec()));
        }
    }

    for sub in subgroups {
        let sub_id = GroupId::new();
        {
            let mut parent = db.group_mut(group_id).ok_or(WriteError::Edit)?;
            let mut created = parent
                .add_group_with_id(sub_id)
                .map_err(|_| WriteError::Edit)?;
            created.name = sub.name.clone();
            created.times = times.clone();
        }
        insert_group_contents(db, sub_id, &sub.entries, &sub.groups, times)?;
    }

    Ok(())
}

fn validate_canonical_keyfile(canonical_keyfile: Option<&str>) -> Result<(), TransferError> {
    if let Some(kf) = canonical_keyfile
        && (kf.len() != 64 || !kf.bytes().all(|b| b.is_ascii_hexdigit()))
    {
        return Err(TransferError::InvalidKeyFile);
    }
    Ok(())
}

fn max_group_depth(groups: &[ImportedGroup]) -> usize {
    groups
        .iter()
        .map(|group| 1 + max_group_depth(&group.groups))
        .max()
        .unwrap_or(0)
}

fn prospective_import_charge(plan: &ImportPlan) -> Option<usize> {
    let mut bytes = size_of::<keepass::db::Group>().checked_mul(4)?;
    bytes = bytes.checked_add(plan.target_group_name.len().checked_mul(2)?)?;
    for entry in &plan.parsed.root_entries {
        bytes = bytes.checked_add(prospective_entry_charge(entry)?)?;
    }
    for group in &plan.parsed.groups {
        bytes = bytes.checked_add(prospective_group_charge(group)?)?;
    }
    Some(bytes)
}

fn prospective_group_charge(group: &ImportedGroup) -> Option<usize> {
    let mut bytes = size_of::<keepass::db::Group>()
        .checked_mul(4)?
        .checked_add(group.name.len().checked_mul(2)?)?
        .checked_add(512)?;
    for entry in &group.entries {
        bytes = bytes.checked_add(prospective_entry_charge(entry)?)?;
    }
    for sub in &group.groups {
        bytes = bytes.checked_add(prospective_group_charge(sub)?)?;
    }
    Some(bytes)
}

fn prospective_entry_charge(entry: &ImportedEntry) -> Option<usize> {
    let mut bytes = size_of::<keepass::db::Entry>()
        .checked_mul(4)?
        .checked_add(1024)?;
    let text_bytes = entry
        .title
        .len()
        .checked_add(entry.username.len())?
        .checked_add(entry.password.len())?
        .checked_add(entry.url.len())?
        .checked_add(entry.notes.len())?
        .checked_add(entry.totp.as_ref().map_or(0, |v| v.len()))?;
    bytes = bytes.checked_add(text_bytes.checked_mul(2)?)?;

    for tag in &entry.tags {
        bytes = bytes.checked_add(tag.len().checked_mul(2)?.checked_add(64)?)?;
    }
    for field in &entry.fields {
        bytes = bytes.checked_add(
            field
                .name
                .len()
                .checked_add(field.value.len())?
                .checked_mul(2)?
                .checked_add(128)?,
        )?;
    }
    for att in &entry.attachments {
        bytes = bytes.checked_add(
            att.name
                .len()
                .checked_add(att.bytes.len())?
                .checked_mul(2)?
                .checked_add(256)?,
        )?;
    }
    Some(bytes)
}

#[cfg(test)]
mod tests {
    use super::super::*;
    use crate::kdbx::{MAX_DATABASE_BYTES, MAX_PARSE_BYTES, canonical_keyfile, inspect_header};
    use keepass::{
        DatabaseKey,
        config::{DatabaseVersion, KdfConfig},
        db::{EntryId, GroupId, Value, fields},
    };
    use sha2::{Digest, Sha256};

    const PASSWORD: &str = "synthetic-transfer-password";

    fn cheap_db(minor: u16) -> Database {
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(minor);
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        db.meta.database_name = Some("Synthetic Vault".to_owned());
        db
    }

    fn save_bytes(db: &Database, password: &str, raw_keyfile: Option<&[u8]>) -> Vec<u8> {
        let mut key = DatabaseKey::new().with_password(password);
        if let Some(kf) = raw_keyfile {
            let mut slice = kf;
            key = key.with_keyfile(&mut slice).unwrap();
        }
        let mut out = Vec::new();
        db.save(&mut out, key).unwrap();
        out
    }

    fn rich_source_db() -> (Database, EntryId, GroupId) {
        let mut db = cheap_db(1);
        let root_entry_id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "Root \"Entry\", One");
            entry.set_unprotected(fields::USERNAME, "root-user");
            entry.set_protected(fields::PASSWORD, "root-pass");
            entry.set_unprotected(fields::URL, "https://root.invalid");
            entry.set_unprotected(fields::NOTES, "line1\nline2");
            entry.set_protected(fields::OTP, "otpauth://totp/Root?secret=JBSWY3DPEHPK3PXP");
            entry.set_protected("SecretPIN", "4321");
            entry.set_unprotected("AccountType", "Checking");
            entry.tags = vec!["alpha".to_owned(), "beta".to_owned()];
            entry.add_attachment(
                "doc.txt",
                Value::protected(b"synthetic attachment".to_vec()),
            );
            entry.id()
        };

        // Nested groups
        let sub_id = {
            let mut root = db.root_mut();
            let mut work = root.add_group();
            work.name = "Work".to_owned();
            let mut cloud = work.add_group();
            cloud.name = "Cloud".to_owned();
            let mut entry = cloud.add_entry();
            entry.set_unprotected(fields::TITLE, "Cloud Console");
            entry.set_unprotected(fields::USERNAME, "ops");
            entry.set_protected(fields::PASSWORD, "cloud-pass");
            cloud.id()
        };

        // Recycle bin with group and entry that MUST be skipped on import & CSV export.
        let bin_id = {
            let mut root = db.root_mut();
            let mut bin = root.add_group();
            bin.name = "Recycle Bin".to_owned();
            let mut deleted = bin.add_entry();
            deleted.set_unprotected(fields::TITLE, "Deleted Secret");
            deleted.set_protected(fields::PASSWORD, "deleted-pw");
            let mut deleted_sub = bin.add_group();
            deleted_sub.name = "Deleted Folder".to_owned();
            let mut deleted_sub_entry = deleted_sub.add_entry();
            deleted_sub_entry.set_unprotected(fields::TITLE, "Deleted Nested");
            bin.id()
        };
        db.meta.recyclebin_uuid = Some(bin_id.uuid());

        (db, root_entry_id, sub_id)
    }

    #[test]
    fn kdbx_magic_and_preflight_validate_version_kdf_and_corruption() {
        let (db, _, _) = rich_source_db();
        let valid = save_bytes(&db, PASSWORD, None);
        assert!(is_kdbx_magic(&valid));
        assert!(!is_kdbx_magic(b"Title,Password\n"));
        assert!(!is_kdbx_magic(&valid[..6]));
        assert_eq!(preflight_import_kdbx(&valid), Ok(()));

        // KDBX 3.1 -> magic true, preflight UnsupportedVersion.
        let mut v3 = valid.clone();
        v3[8..12].copy_from_slice(&[1, 0, 3, 0]);
        assert!(is_kdbx_magic(&v3));
        assert_eq!(
            preflight_import_kdbx(&v3).err(),
            Some(TransferError::UnsupportedVersion)
        );

        // Non-KDBX -> UnrecognizedFormat.
        assert_eq!(
            preflight_import_kdbx(b"not a keepass file at all").err(),
            Some(TransferError::UnrecognizedFormat)
        );

        // Corrupted / truncated -> Corrupted.
        assert_eq!(
            preflight_import_kdbx(&valid[..20]).err(),
            Some(TransferError::Corrupted)
        );

        // Oversized -> TooLarge.
        let huge = vec![0u8; MAX_DATABASE_BYTES + 1];
        assert_eq!(
            preflight_import_kdbx(&huge).err(),
            Some(TransferError::TooLarge)
        );

        // Excessive AES rounds -> ResourceLimit without running KDF.
        let marker = [0x05, 1, 0, 0, 0, b'R', 8, 0, 0, 0];
        let at = valid
            .windows(marker.len())
            .position(|w| w == marker)
            .unwrap()
            + marker.len();
        let mut excessive = valid;
        excessive[at..at + 8].copy_from_slice(&u64::MAX.to_le_bytes());
        assert_eq!(
            preflight_import_kdbx(&excessive).err(),
            Some(TransferError::ResourceLimit)
        );
    }

    #[test]
    fn parse_import_kdbx_preserves_fields_attachments_tags_groups_and_skips_recycle_bin() {
        let (db, _, _) = rich_source_db();
        let raw_kf = b"synthetic binary keyfile material 32B!";
        let canonical_kf = canonical_keyfile(raw_kf).unwrap();
        let encrypted = save_bytes(&db, PASSWORD, Some(raw_kf));

        assert_eq!(
            parse_import_kdbx(&encrypted, "wrong-pw", Some(&canonical_kf), 0).err(),
            Some(TransferError::WrongPassword)
        );
        assert_eq!(
            parse_import_kdbx(&encrypted, PASSWORD, None, 0).err(),
            Some(TransferError::WrongPassword)
        );
        assert_eq!(
            parse_import_kdbx(&encrypted, PASSWORD, Some("not-hex"), 0).err(),
            Some(TransferError::InvalidKeyFile)
        );
        assert_eq!(
            parse_import_kdbx(
                &encrypted,
                PASSWORD,
                Some(&canonical_kf),
                MAX_PARSE_BYTES - 512
            )
            .err(),
            Some(TransferError::ResourceLimit)
        );

        let parsed = parse_import_kdbx(&encrypted, PASSWORD, Some(&canonical_kf), 0).unwrap();
        assert_eq!(parsed.format, ImportFormat::Kdbx);
        assert_eq!(parsed.hint, ImportSourceHint::Kdbx);
        // 1 root entry + 1 entry in Work/Cloud; Recycle Bin entries skipped.
        assert_eq!(parsed.entry_count(), 2);
        assert_eq!(parsed.group_count(), 2); // Work, Cloud (Recycle Bin skipped)
        assert_eq!(parsed.attachment_count(), 1);

        let root_e = &parsed.root_entries[0];
        assert_eq!(root_e.title, "Root \"Entry\", One");
        assert_eq!(root_e.username, "root-user");
        assert_eq!(root_e.password.as_str(), "root-pass");
        assert_eq!(root_e.url, "https://root.invalid");
        assert_eq!(root_e.notes.as_str(), "line1\nline2");
        assert_eq!(
            root_e.totp.as_ref().map(|z| z.as_str()),
            Some("otpauth://totp/Root?secret=JBSWY3DPEHPK3PXP")
        );
        assert_eq!(root_e.tags, vec!["alpha", "beta"]);
        assert_eq!(root_e.attachments.len(), 1);
        assert_eq!(root_e.attachments[0].name, "doc.txt");
        assert_eq!(
            root_e.attachments[0].bytes.as_slice(),
            b"synthetic attachment"
        );
        let pin = root_e
            .fields
            .iter()
            .find(|f| f.name == "SecretPIN")
            .unwrap();
        assert!(pin.protected);
        assert_eq!(pin.value.as_str(), "4321");
        let acct = root_e
            .fields
            .iter()
            .find(|f| f.name == "AccountType")
            .unwrap();
        assert!(!acct.protected);
        assert_eq!(acct.value.as_str(), "Checking");

        // Recycle-bin-only DB -> EmptySource.
        let mut recycled_only = cheap_db(1);
        let bin_id = {
            let mut root = recycled_only.root_mut();
            let mut bin = root.add_group();
            bin.name = "Recycle Bin".to_owned();
            let mut e = bin.add_entry();
            e.set_unprotected(fields::TITLE, "Trashed");
            bin.id()
        };
        recycled_only.meta.recyclebin_uuid = Some(bin_id.uuid());
        let recycled_bytes = save_bytes(&recycled_only, PASSWORD, None);
        assert_eq!(
            parse_import_kdbx(&recycled_bytes, PASSWORD, None, 0).err(),
            Some(TransferError::EmptySource)
        );
    }

    #[test]
    fn parse_import_kdbx_enforces_depth_limit() {
        let mut db = cheap_db(1);
        let mut parent_id = db.root().id();
        for i in 0..=MAX_IMPORT_DEPTH {
            let mut parent = db.group_mut(parent_id).unwrap();
            let mut child = parent.add_group();
            child.name = format!("g{i}");
            parent_id = child.id();
        }
        db.group_mut(parent_id)
            .unwrap()
            .add_entry()
            .set_unprotected(fields::TITLE, "Deep");
        let bytes = save_bytes(&db, PASSWORD, None);
        assert_eq!(
            parse_import_kdbx(&bytes, PASSWORD, None, 0).err(),
            Some(TransferError::ResourceLimit)
        );
    }

    #[test]
    fn parse_import_kdbx_enforces_group_count_limit() {
        let mut db = cheap_db(1);
        {
            let mut root = db.root_mut();
            for i in 0..=MAX_IMPORT_GROUPS {
                let mut g = root.add_group();
                g.name = format!("G{i}");
            }
            root.add_entry().set_unprotected(fields::TITLE, "One");
        }
        let bytes = save_bytes(&db, PASSWORD, None);
        assert_eq!(
            parse_import_kdbx(&bytes, PASSWORD, None, 0).err(),
            Some(TransferError::TooManyItems)
        );
    }

    #[test]
    fn export_csv_formats_keepassxc_crlf_skips_recycle_bin_and_round_trips() {
        let (db, _, _) = rich_source_db();
        let csv_bytes = export_csv(&db);
        let csv_text = std::str::from_utf8(&csv_bytes).unwrap();
        assert!(csv_text.starts_with(
            "\"Group\",\"Title\",\"Username\",\"Password\",\"URL\",\"Notes\",\"TOTP\",\"Tags\"\r\n"
        ));
        assert!(!csv_text.contains("Deleted Secret"));
        assert!(!csv_text.contains("Deleted Nested"));
        assert!(csv_text.contains("\"Work/Cloud\",\"Cloud Console\""));
        assert!(csv_text.contains("\"alpha;beta\""));

        let reparsed = parse_plaintext_import(&csv_bytes, None).unwrap();
        assert_eq!(reparsed.format, ImportFormat::Csv);
        assert_eq!(reparsed.hint, ImportSourceHint::KeePassXc);
        assert_eq!(reparsed.entry_count(), 2);
        assert_eq!(reparsed.root_entries[0].title, "Root \"Entry\", One");
        assert_eq!(reparsed.root_entries[0].notes.as_str(), "line1\nline2");
        assert_eq!(reparsed.root_entries[0].tags, vec!["alpha", "beta"]);
        assert_eq!(
            reparsed.root_entries[0].totp.as_ref().map(|z| z.as_str()),
            Some("otpauth://totp/Root?secret=JBSWY3DPEHPK3PXP")
        );
        assert_eq!(reparsed.groups[0].name, "Work");
        assert_eq!(reparsed.groups[0].groups[0].name, "Cloud");
        assert_eq!(
            reparsed.groups[0].groups[0].entries[0].title,
            "Cloud Console"
        );
    }

    #[test]
    fn export_kdbx4_forces_kdbx41_respects_budget_and_round_trips() {
        let (db_v40, orig_entry_id, _) = {
            let (mut db, eid, gid) = rich_source_db();
            db.config.version = DatabaseVersion::KDB4(0);
            (db, eid, gid)
        };
        let digest: [u8; 32] = Sha256::digest(PASSWORD.as_bytes()).into();
        let canonical_kf = canonical_keyfile(b"synthetic export keyfile").unwrap();

        assert_eq!(
            export_kdbx4(&db_v40, &digest, Some(&canonical_kf), MAX_PARSE_BYTES - 512).err(),
            Some(TransferError::ResourceLimit)
        );
        assert_eq!(
            export_kdbx4(&db_v40, &digest, Some("bad-keyfile"), 0).err(),
            Some(TransferError::InvalidKeyFile)
        );

        let exported = export_kdbx4(&db_v40, &digest, Some(&canonical_kf), 0).unwrap();
        assert_eq!(inspect_header(&exported), Ok(1));

        let reopened = parse_import_kdbx(&exported, PASSWORD, Some(&canonical_kf), 0).unwrap();
        assert_eq!(reopened.entry_count(), 2);
        assert_eq!(reopened.attachment_count(), 1);
        assert_eq!(reopened.root_entries[0].password.as_str(), "root-pass");

        // Also reopen independently without keyfile -> must fail, and verify via kdbx::read when no keyfile.
        let exported_pw_only = export_kdbx4(&db_v40, &digest, None, 0).unwrap();
        let independent = crate::kdbx::read(&exported_pw_only, PASSWORD).unwrap();
        let orig_entry = independent.entry(orig_entry_id).unwrap();
        assert_eq!(orig_entry.get_password(), Some("root-pass"));
        assert!(orig_entry.fields["SecretPIN"].is_protected());
        assert!(orig_entry.fields[fields::OTP].is_protected());
    }

    #[test]
    fn import_plan_apply_inserts_under_new_group_preserves_existing_and_checks_budget() {
        let (mut dest_db, existing_entry_id, existing_group_id) = rich_source_db();
        let existing_title = dest_db
            .entry(existing_entry_id)
            .unwrap()
            .get_title()
            .unwrap()
            .to_owned();

        let parsed = ParsedImport {
            format: ImportFormat::BitwardenJson,
            hint: ImportSourceHint::Bitwarden,
            root_entries: vec![ImportedEntry {
                title: "Imported Root".into(),
                username: "imp-user".into(),
                password: Zeroizing::new("imp-pw".into()),
                url: "https://imp.invalid".into(),
                notes: Zeroizing::new("imp-note".into()),
                totp: Some(Zeroizing::new(
                    "otpauth://totp/Imp?secret=JBSWY3DPEHPK3PXP".into(),
                )),
                tags: vec!["imported".into()],
                fields: vec![
                    ImportedField {
                        name: "HiddenPIN".into(),
                        value: Zeroizing::new("0000".into()),
                        protected: true,
                    },
                    ImportedField {
                        name: "Hint".into(),
                        value: Zeroizing::new("blue".into()),
                        protected: false,
                    },
                ],
                attachments: vec![ImportedAttachment {
                    name: "key.pem".into(),
                    bytes: Zeroizing::new(b"PEMDATA".to_vec()),
                }],
            }],
            groups: vec![ImportedGroup {
                name: "SubFolder".into(),
                entries: vec![ImportedEntry {
                    title: "Nested Item".into(),
                    password: Zeroizing::new("nested-pw".into()),
                    ..Default::default()
                }],
                groups: vec![],
            }],
            skipped_rows: 0,
        };

        let target_name = unique_import_group_name(&dest_db, 20_797 * 86_400_000);
        let plan = ImportPlan {
            target_group_name: target_name.clone(),
            parsed,
        };
        assert_eq!(plan.entry_count(), 2);
        assert_eq!(plan.group_count(), 1);

        let target_uuid = plan.apply(&mut dest_db).unwrap();
        let target_group = dest_db.group(GroupId::from_uuid(target_uuid)).unwrap();
        assert_eq!(target_group.name, target_name);
        assert_eq!(target_group.entries().count(), 1);
        assert_eq!(target_group.groups().count(), 1);

        let imp_entry = target_group.entries().next().unwrap();
        assert_ne!(imp_entry.id(), existing_entry_id);
        assert!(imp_entry.times.creation.is_some());
        assert!(imp_entry.fields[fields::PASSWORD].is_protected());
        assert_eq!(imp_entry.get_password(), Some("imp-pw"));
        assert!(imp_entry.fields[fields::OTP].is_protected());
        assert_eq!(
            imp_entry.get_raw_otp_value(),
            Some("otpauth://totp/Imp?secret=JBSWY3DPEHPK3PXP")
        );
        assert!(imp_entry.fields["HiddenPIN"].is_protected());
        assert!(!imp_entry.fields["Hint"].is_protected());
        assert_eq!(imp_entry.tags, vec!["imported"]);
        assert_eq!(
            imp_entry
                .attachment_data_by_name("key.pem")
                .unwrap()
                .get()
                .as_slice(),
            b"PEMDATA"
        );

        // Nested group inserted recursively with fresh UUID.
        let sub_group = target_group.groups().next().unwrap();
        assert_eq!(sub_group.name, "SubFolder");
        assert_ne!(sub_group.id(), existing_group_id);
        assert_eq!(sub_group.entries().count(), 1);

        // Existing items completely untouched.
        assert_eq!(
            dest_db.entry(existing_entry_id).unwrap().get_title(),
            Some(existing_title.as_str())
        );

        // Oversized import exceeding MAX_PARSE_BYTES fails with WriteError::ResourceLimit without touching db.
        let entry_count_before = dest_db.num_entries();
        let group_count_before = dest_db.num_groups();
        let giant_plan = ImportPlan {
            target_group_name: "TooBig".into(),
            parsed: ParsedImport {
                format: ImportFormat::Kdbx,
                hint: ImportSourceHint::Kdbx,
                root_entries: vec![ImportedEntry {
                    title: "Giant".into(),
                    attachments: vec![ImportedAttachment {
                        name: "huge.bin".into(),
                        bytes: Zeroizing::new(vec![7u8; MAX_PARSE_BYTES]),
                    }],
                    ..Default::default()
                }],
                groups: vec![],
                skipped_rows: 0,
            },
        };
        assert_eq!(
            giant_plan.apply(&mut dest_db).err(),
            Some(WriteError::ResourceLimit)
        );
        assert_eq!(dest_db.num_entries(), entry_count_before);
        assert_eq!(dest_db.num_groups(), group_count_before);
    }
}
