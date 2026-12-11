use std::collections::HashMap;

use serde::Deserialize;
use zeroize::Zeroizing;

use crate::template::TemplateFieldKind;

use super::{
    GroupTreeBuilder, ImportFormat, ImportSourceHint, ImportedEntry, ImportedField, ParsedImport,
    TransferError,
};

#[derive(Deserialize)]
struct BwExport {
    encrypted: Option<bool>,
    folders: Option<Vec<BwFolder>>,
    items: Option<Vec<BwItem>>,
}

#[derive(Deserialize)]
struct BwFolder {
    id: Option<String>,
    name: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BwItem {
    folder_id: Option<String>,
    #[serde(rename = "type")]
    item_type: Option<u64>,
    name: Option<String>,
    notes: Option<Zeroizing<String>>,
    fields: Option<Vec<BwField>>,
    login: Option<BwLogin>,
    card: Option<BwCard>,
    identity: Option<BwIdentity>,
}

#[derive(Deserialize)]
struct BwField {
    name: Option<String>,
    value: Option<Zeroizing<String>>,
    #[serde(rename = "type")]
    field_type: Option<u64>,
}

#[derive(Deserialize)]
struct BwLogin {
    uris: Option<Vec<BwUri>>,
    username: Option<String>,
    password: Option<Zeroizing<String>>,
    totp: Option<Zeroizing<String>>,
}

#[derive(Deserialize)]
struct BwUri {
    uri: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BwCard {
    cardholder_name: Option<String>,
    brand: Option<String>,
    number: Option<Zeroizing<String>>,
    exp_month: Option<String>,
    exp_year: Option<String>,
    code: Option<Zeroizing<String>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BwIdentity {
    title: Option<String>,
    first_name: Option<String>,
    middle_name: Option<String>,
    last_name: Option<String>,
    address1: Option<String>,
    address2: Option<String>,
    address3: Option<String>,
    city: Option<String>,
    state: Option<String>,
    postal_code: Option<String>,
    country: Option<String>,
    company: Option<String>,
    email: Option<String>,
    phone: Option<String>,
    ssn: Option<Zeroizing<String>>,
    username: Option<String>,
    passport_number: Option<Zeroizing<String>>,
    license_number: Option<Zeroizing<String>>,
}

pub(super) fn parse(text: &str) -> Result<ParsedImport, TransferError> {
    let export: BwExport = serde_json::from_str(text).map_err(|_| TransferError::Corrupted)?;
    if export.encrypted == Some(true) {
        return Err(TransferError::EncryptedJsonUnsupported);
    }
    let Some(items) = export.items else {
        return Err(if export.encrypted == Some(false) {
            TransferError::EmptySource
        } else {
            TransferError::UnrecognizedFormat
        });
    };

    let mut folder_names = HashMap::new();
    if let Some(folders) = export.folders {
        for folder in folders {
            if let (Some(id), Some(name)) = (folder.id, folder.name) {
                let trimmed = name.trim();
                if !trimmed.is_empty() {
                    folder_names.insert(id, trimmed.to_owned());
                }
            }
        }
    }

    let mut tree = GroupTreeBuilder::new();
    let mut skipped_rows = 0usize;

    for item in items {
        let Some(entry) = convert_item(&item) else {
            skipped_rows += 1;
            continue;
        };
        let group_path = item
            .folder_id
            .as_deref()
            .and_then(|id| folder_names.get(id))
            .map(String::as_str);
        tree.push(group_path, entry)?;
    }

    if tree.root_entries.is_empty() && tree.groups.is_empty() {
        return Err(TransferError::EmptySource);
    }

    Ok(ParsedImport {
        format: ImportFormat::BitwardenJson,
        hint: ImportSourceHint::Bitwarden,
        root_entries: tree.root_entries,
        groups: tree.groups,
        skipped_rows,
    })
}

fn convert_item(item: &BwItem) -> Option<ImportedEntry> {
    let mut entry = ImportedEntry {
        title: item.name.clone().unwrap_or_default(),
        notes: item.notes.clone().unwrap_or_default(),
        ..Default::default()
    };

    match item.item_type {
        Some(1) => {
            if let Some(login) = &item.login {
                entry.username = login.username.clone().unwrap_or_default();
                entry.password = login.password.clone().unwrap_or_default();
                if let Some(totp) = &login.totp {
                    let trimmed = totp.trim();
                    if !trimmed.is_empty() {
                        entry.totp = Some(Zeroizing::new(trimmed.to_owned()));
                    }
                }
                if let Some(uris) = &login.uris {
                    let mut extra_idx = 2usize;
                    let mut first_set = false;
                    for item_uri in uris {
                        let Some(raw) = item_uri.uri.as_deref() else {
                            continue;
                        };
                        if raw.is_empty() {
                            continue;
                        }
                        if !first_set {
                            entry.url = raw.to_owned();
                            first_set = true;
                        } else {
                            entry.fields.push(ImportedField {
                                name: format!("URL {extra_idx}"),
                                value: Zeroizing::new(raw.to_owned()),
                                protected: false,
                            });
                            extra_idx += 1;
                        }
                    }
                }
            }
        }
        Some(2) => {}
        Some(3) => {
            if let Some(card) = &item.card {
                push_opt_plain(
                    &mut entry.fields,
                    TemplateFieldKind::Cardholder.storage_key(),
                    card.cardholder_name.as_deref(),
                );
                push_opt_secret(
                    &mut entry.fields,
                    TemplateFieldKind::CardNumber.storage_key(),
                    card.number.as_ref(),
                    true,
                );
                if let Some(expiry) =
                    format_expiry(card.exp_month.as_deref(), card.exp_year.as_deref())
                {
                    entry.fields.push(ImportedField {
                        name: TemplateFieldKind::ExpiryDate.storage_key().to_owned(),
                        value: Zeroizing::new(expiry),
                        protected: false,
                    });
                }
                push_opt_secret(
                    &mut entry.fields,
                    TemplateFieldKind::SecurityCode.storage_key(),
                    card.code.as_ref(),
                    true,
                );
                push_opt_plain(&mut entry.fields, "品牌", card.brand.as_deref());
            }
        }
        Some(4) => {
            if let Some(identity) = &item.identity {
                if let Some(username) = identity.username.as_deref().filter(|s| !s.is_empty()) {
                    entry.username = username.to_owned();
                }
                let full_name = join_non_empty(
                    [
                        identity.title.as_deref(),
                        identity.first_name.as_deref(),
                        identity.middle_name.as_deref(),
                        identity.last_name.as_deref(),
                    ],
                    " ",
                );
                if !full_name.is_empty() {
                    entry.fields.push(ImportedField {
                        name: TemplateFieldKind::FullName.storage_key().to_owned(),
                        value: Zeroizing::new(full_name),
                        protected: false,
                    });
                }
                push_opt_plain(&mut entry.fields, "邮箱", identity.email.as_deref());
                push_opt_plain(&mut entry.fields, "电话", identity.phone.as_deref());
                push_opt_plain(&mut entry.fields, "公司", identity.company.as_deref());
                push_opt_secret(
                    &mut entry.fields,
                    TemplateFieldKind::IdNumber.storage_key(),
                    identity.ssn.as_ref(),
                    true,
                );
                push_opt_secret(
                    &mut entry.fields,
                    "护照号码",
                    identity.passport_number.as_ref(),
                    true,
                );
                push_opt_secret(
                    &mut entry.fields,
                    "驾驶证号",
                    identity.license_number.as_ref(),
                    true,
                );
                let address = join_non_empty(
                    [
                        identity.address1.as_deref(),
                        identity.address2.as_deref(),
                        identity.address3.as_deref(),
                    ],
                    ", ",
                );
                if !address.is_empty() {
                    entry.fields.push(ImportedField {
                        name: "地址".to_owned(),
                        value: Zeroizing::new(address),
                        protected: false,
                    });
                }
                push_opt_plain(&mut entry.fields, "城市", identity.city.as_deref());
                push_opt_plain(&mut entry.fields, "省/州", identity.state.as_deref());
                push_opt_plain(&mut entry.fields, "邮编", identity.postal_code.as_deref());
                push_opt_plain(&mut entry.fields, "国家", identity.country.as_deref());
            }
        }
        _ => return None,
    }

    if let Some(fields) = &item.fields {
        for field in fields {
            let Some(name) = field
                .name
                .as_deref()
                .map(str::trim)
                .filter(|n| !n.is_empty())
            else {
                continue;
            };
            let Some(value) = &field.value else {
                continue;
            };
            entry.fields.push(ImportedField {
                name: name.to_owned(),
                value: value.clone(),
                protected: field.field_type == Some(1),
            });
        }
    }

    Some(entry)
}

fn push_opt_plain(fields: &mut Vec<ImportedField>, name: &str, value: Option<&str>) {
    if let Some(value) = value
        && !value.is_empty()
    {
        fields.push(ImportedField {
            name: name.to_owned(),
            value: Zeroizing::new(value.to_owned()),
            protected: false,
        });
    }
}

fn push_opt_secret(
    fields: &mut Vec<ImportedField>,
    name: &str,
    value: Option<&Zeroizing<String>>,
    protected: bool,
) {
    if let Some(value) = value
        && !value.is_empty()
    {
        fields.push(ImportedField {
            name: name.to_owned(),
            value: value.clone(),
            protected,
        });
    }
}

fn format_expiry(month: Option<&str>, year: Option<&str>) -> Option<String> {
    let m = month.map(str::trim).filter(|s| !s.is_empty());
    let y = year.map(str::trim).filter(|s| !s.is_empty());
    match (m, y) {
        (Some(m), Some(y)) => Some(format!("{m}/{y}")),
        (Some(m), None) => Some(m.to_owned()),
        (None, Some(y)) => Some(y.to_owned()),
        (None, None) => None,
    }
}

fn join_non_empty<const N: usize>(parts: [Option<&str>; N], sep: &str) -> String {
    parts
        .into_iter()
        .flatten()
        .map(str::trim)
        .filter(|part| !part.is_empty())
        .collect::<Vec<_>>()
        .join(sep)
}

#[cfg(test)]
mod tests {
    use super::super::*;
    use crate::template::TemplateFieldKind;

    #[test]
    fn bitwarden_rejects_encrypted_corrupted_unrecognized_and_empty_exports() {
        let encrypted = r#"{"encrypted":true,"encKeyValidation_DO_NOT_EDIT":"x","data":"y"}"#;
        assert_eq!(
            parse_plaintext_import(encrypted.as_bytes(), None).err(),
            Some(TransferError::EncryptedJsonUnsupported)
        );

        let malformed = r#"{"encrypted":false,"items":["#;
        assert_eq!(
            parse_plaintext_import(malformed.as_bytes(), None).err(),
            Some(TransferError::Corrupted)
        );

        let unrecognized = r#"{"hello":"world"}"#;
        assert_eq!(
            parse_plaintext_import(unrecognized.as_bytes(), None).err(),
            Some(TransferError::UnrecognizedFormat)
        );

        let empty = r#"{"encrypted":false,"folders":[],"items":[]}"#;
        assert_eq!(
            parse_plaintext_import(empty.as_bytes(), None).err(),
            Some(TransferError::EmptySource)
        );

        let unknown_only = r#"{"encrypted":false,"items":[{"type":99,"name":"Other"}]}"#;
        assert_eq!(
            parse_plaintext_import(unknown_only.as_bytes(), None).err(),
            Some(TransferError::EmptySource)
        );
    }

    #[test]
    fn bitwarden_maps_folders_all_four_item_types_custom_fields_and_unknown_skips() {
        let json = r#"{
            "encrypted": false,
            "folders": [
                { "id": "f1", "name": "Work" },
                { "id": "f2", "name": "Work/Cloud" }
            ],
            "items": [
                {
                    "folderId": "f2",
                    "type": 1,
                    "name": "Portal",
                    "notes": "login memo",
                    "fields": [
                        { "name": "Tenant", "value": "acme", "type": 0 },
                        { "name": "SecretPin", "value": "9988", "type": 1 }
                    ],
                    "login": {
                        "uris": [
                            { "uri": "https://portal.invalid" },
                            { "uri": "https://sso.portal.invalid" },
                            { "uri": "https://api.portal.invalid" }
                        ],
                        "username": "alice",
                        "password": "pw-login",
                        "totp": "otpauth://totp/Portal?secret=JBSWY3DPEHPK3PXP"
                    }
                },
                {
                    "folderId": null,
                    "type": 2,
                    "name": "Recovery",
                    "notes": "code-1\ncode-2",
                    "secureNote": { "type": 0 }
                },
                {
                    "folderId": "f1",
                    "type": 3,
                    "name": "Corporate Card",
                    "notes": "card memo",
                    "card": {
                        "cardholderName": "Alice Smith",
                        "brand": "Visa",
                        "number": "4111222233334444",
                        "expMonth": "12",
                        "expYear": "2030",
                        "code": "789"
                    }
                },
                {
                    "folderId": null,
                    "type": 4,
                    "name": "Primary Identity",
                    "notes": "id memo",
                    "identity": {
                        "title": "Dr",
                        "firstName": "Alice",
                        "middleName": "M",
                        "lastName": "Smith",
                        "username": "asmith",
                        "company": "Example Corp",
                        "email": "alice@example.invalid",
                        "phone": "+1-555-0100",
                        "ssn": "123-45-6789",
                        "passportNumber": "P998877",
                        "licenseNumber": "DL1122",
                        "address1": "100 Main St",
                        "address2": "Suite 2",
                        "city": "Metropolis",
                        "state": "CA",
                        "postalCode": "94000",
                        "country": "US"
                    }
                },
                {
                    "type": 7,
                    "name": "Future Type"
                }
            ]
        }"#;

        let parsed = parse_plaintext_import(json.as_bytes(), None).unwrap();
        assert_eq!(parsed.format, ImportFormat::BitwardenJson);
        assert_eq!(parsed.hint, ImportSourceHint::Bitwarden);
        assert_eq!(parsed.entry_count(), 4);
        assert_eq!(parsed.group_count(), 2);
        assert_eq!(parsed.skipped_rows, 1);

        // Root entries: SecureNote + Identity
        assert_eq!(parsed.root_entries.len(), 2);
        let note = &parsed.root_entries[0];
        assert_eq!(note.title, "Recovery");
        assert_eq!(note.notes.as_str(), "code-1\ncode-2");

        let ident = &parsed.root_entries[1];
        assert_eq!(ident.title, "Primary Identity");
        assert_eq!(ident.username, "asmith");
        assert_eq!(ident.notes.as_str(), "id memo");
        let full_name = ident
            .fields
            .iter()
            .find(|f| f.name == TemplateFieldKind::FullName.storage_key())
            .unwrap();
        assert_eq!(full_name.value.as_str(), "Dr Alice M Smith");
        assert!(!full_name.protected);
        let id_num = ident
            .fields
            .iter()
            .find(|f| f.name == TemplateFieldKind::IdNumber.storage_key())
            .unwrap();
        assert_eq!(id_num.value.as_str(), "123-45-6789");
        assert!(id_num.protected);

        // Work group: Card; Work/Cloud: Login
        let work = &parsed.groups[0];
        assert_eq!(work.name, "Work");
        assert_eq!(work.entries.len(), 1);
        let card = &work.entries[0];
        assert_eq!(card.title, "Corporate Card");
        assert_eq!(card.notes.as_str(), "card memo");
        let holder = card
            .fields
            .iter()
            .find(|f| f.name == TemplateFieldKind::Cardholder.storage_key())
            .unwrap();
        assert_eq!(holder.value.as_str(), "Alice Smith");
        assert!(!holder.protected);
        let number = card
            .fields
            .iter()
            .find(|f| f.name == TemplateFieldKind::CardNumber.storage_key())
            .unwrap();
        assert_eq!(number.value.as_str(), "4111222233334444");
        assert!(number.protected);
        let expiry = card
            .fields
            .iter()
            .find(|f| f.name == TemplateFieldKind::ExpiryDate.storage_key())
            .unwrap();
        assert_eq!(expiry.value.as_str(), "12/2030");
        let code = card
            .fields
            .iter()
            .find(|f| f.name == TemplateFieldKind::SecurityCode.storage_key())
            .unwrap();
        assert_eq!(code.value.as_str(), "789");
        assert!(code.protected);
        assert!(
            card.fields
                .iter()
                .any(|f| f.value.as_str() == "Visa" && !f.protected)
        );

        let cloud = &work.groups[0];
        assert_eq!(cloud.name, "Cloud");
        let login = &cloud.entries[0];
        assert_eq!(login.title, "Portal");
        assert_eq!(login.username, "alice");
        assert_eq!(login.password.as_str(), "pw-login");
        assert_eq!(login.url, "https://portal.invalid");
        assert_eq!(
            login.totp.as_ref().map(|z| z.as_str()),
            Some("otpauth://totp/Portal?secret=JBSWY3DPEHPK3PXP")
        );
        assert_eq!(login.fields.len(), 4);
        assert_eq!(login.fields[0].name, "URL 2");
        assert_eq!(login.fields[0].value.as_str(), "https://sso.portal.invalid");
        assert!(!login.fields[0].protected);
        assert_eq!(login.fields[1].name, "URL 3");
        assert_eq!(login.fields[1].value.as_str(), "https://api.portal.invalid");
        assert_eq!(login.fields[2].name, "Tenant");
        assert!(!login.fields[2].protected);
        assert_eq!(login.fields[3].name, "SecretPin");
        assert_eq!(login.fields[3].value.as_str(), "9988");
        assert!(login.fields[3].protected);
    }

    #[test]
    fn bitwarden_enforces_depth_and_count_budgets() {
        let deep_name = (0..=MAX_IMPORT_DEPTH)
            .map(|i| format!("d{i}"))
            .collect::<Vec<_>>()
            .join("/");
        let deep_json = format!(
            r#"{{"encrypted":false,"folders":[{{"id":"f1","name":"{deep_name}"}}],"items":[{{"folderId":"f1","type":2,"name":"Note","notes":"x"}}]}}"#
        );
        assert_eq!(
            parse_plaintext_import(deep_json.as_bytes(), None).err(),
            Some(TransferError::ResourceLimit)
        );

        let mut folders = String::new();
        let mut items = String::new();
        for i in 0..=MAX_IMPORT_GROUPS {
            if i > 0 {
                folders.push(',');
                items.push(',');
            }
            folders.push_str(&format!(r#"{{"id":"f{i}","name":"G{i}"}}"#));
            items.push_str(&format!(r#"{{"folderId":"f{i}","type":2,"name":"N{i}"}}"#));
        }
        let many_groups_json =
            format!(r#"{{"encrypted":false,"folders":[{folders}],"items":[{items}]}}"#);
        assert_eq!(
            parse_plaintext_import(many_groups_json.as_bytes(), None).err(),
            Some(TransferError::TooManyItems)
        );
    }
}
