use keepass::{Database, DatabaseKey, db::fields};
use keeva_core::{
    OpenError,
    draft::{self, Template},
};
use keeva_keepassxc_interop::{KeePassXc, TempVaultHost, Vault, xml};
use zeroize::Zeroizing;

const VAULT: Vault<'_> = Vault {
    file: "fidelity.kdbx",
    password: "synthetic interop fixture only",
    key_file: None,
};

fn entry_id(
    host: &TempVaultHost<'_>,
    session: &str,
    title: &str,
    template: Option<Template>,
) -> String {
    let row = host.entry_by_title(session, title);
    assert!(row.template == template, "unexpected template");
    row.id
}

#[derive(Clone, Copy)]
struct Field {
    key: &'static str,
    value: &'static str,
    protected: bool,
}

impl Field {
    const fn plain(key: &'static str, value: &'static str) -> Self {
        Self {
            key,
            value,
            protected: false,
        }
    }

    const fn protected(key: &'static str, value: &'static str) -> Self {
        Self {
            key,
            value,
            protected: true,
        }
    }
}

fn check_custom_fields(client: &KeePassXc, database: &Database, title: &str, expected: &[Field]) {
    let root = database.root();
    let entry = root.entry_by_name(title).expect("missing saved entry");
    let custom_count = entry
        .fields
        .keys()
        .filter(|key| !fields::KNOWN_FIELDS.contains(&key.as_str()))
        .count();
    assert!(
        custom_count == expected.len(),
        "unexpected custom field count"
    );
    for field in expected {
        let stored = entry.fields.get(field.key).expect("missing custom field");
        assert!(
            stored.get() == field.value && stored.is_protected() == field.protected,
            "stored field or protection differs"
        );
    }
    let pairs: Vec<_> = expected
        .iter()
        .map(|field| (field.key, field.value))
        .collect();
    client.check_fields(VAULT, title, &pairs);
}

const VERSIONS: [[Field; 3]; 4] = [
    [
        Field::plain("Region", "north"),
        Field::protected("Access code", "synthetic-one"),
        Field::plain(fields::NOTES, "initial"),
    ],
    [
        Field::plain("Region", "east"),
        Field::protected("Access code", "synthetic-two"),
        Field::plain(fields::NOTES, "first edit"),
    ],
    [
        Field::plain("Region", "south"),
        Field::protected("Access code", "synthetic-three"),
        Field::plain(fields::NOTES, "second edit"),
    ],
    [
        Field::plain("Region", "south"),
        Field::protected("Access code", "synthetic-three"),
        Field::plain(fields::NOTES, "external edit"),
    ],
];

fn check_history(client: &KeePassXc, current: usize) {
    let mut host = TempVaultHost::new(client);
    let session = host.open(VAULT);
    let id = entry_id(&host, &session, "Account", None);
    let history = host
        .core
        .workspace_history(&session, &id)
        .expect("read history");
    assert!(history.len() == current, "Core history count differs");
    for (version, expected) in history.iter().rev().zip(&VERSIONS[..current]) {
        let detail = host
            .core
            .workspace_history_entry(&session, &id, &version.id)
            .expect("read snapshot");
        for field in expected {
            let view = detail
                .fields
                .iter()
                .find(|item| item.key == field.key)
                .expect("missing history field");
            assert!(
                view.protected == field.protected
                    && view.value.as_deref() == (!field.protected).then_some(field.value),
                "history projection differs"
            );
            let (value, _) = host
                .core
                .workspace_history_reveal(&session, &id, &version.id, field.key, 0)
                .expect("reveal history field");
            assert!(value.as_str() == field.value, "history field differs");
        }
    }
    for field in VERSIONS[current] {
        assert!(
            host.field(&session, &id, field.key).as_str() == field.value,
            "current field differs"
        );
    }
    host.lock();
    let encrypted = client.read(VAULT.file);
    let database = keeva_core::read(&encrypted, VAULT.password).expect("read history fixture");
    check_custom_fields(client, &database, "Account", &VERSIONS[current][..2]);
    check_history_xml(client, &encrypted, current);
}

fn check_history_xml(client: &KeePassXc, mut encrypted: &[u8], current: usize) {
    // KDBX protects the inner value stream. KeePassXC plaintext XML export
    // carries the corresponding ProtectInMemory marker for a later import.
    let key = DatabaseKey::new().with_password(VAULT.password);
    let inner = Zeroizing::new(
        Database::get_xml(&mut encrypted, key).unwrap_or_else(|_| panic!("read inner XML")),
    );
    let stored_vault = xml::parse_vault(std::str::from_utf8(&inner).expect("invalid inner XML"));
    let stored_entry = stored_vault.entry_by_title("Account");
    assert!(
        stored_entry.history.len() == current,
        "inner XML history count differs"
    );
    for snapshot in stored_entry
        .history
        .iter()
        .chain(std::iter::once(stored_entry))
    {
        assert!(
            snapshot.field("Access code").protected,
            "missing KDBX protection"
        );
        assert!(
            !snapshot.field("Region").protected,
            "plain field became protected"
        );
    }

    let export = client.export(VAULT);
    let exported_vault =
        xml::parse_vault(std::str::from_utf8(&export).expect("invalid export encoding"));
    let exported_entry = exported_vault.entry_by_title("Account");
    assert!(
        exported_entry.history.len() == current,
        "KeePassXC history count differs"
    );
    for (snapshot, expected) in exported_entry
        .history
        .iter()
        .chain(std::iter::once(exported_entry))
        .zip(&VERSIONS[..=current])
    {
        assert!(
            snapshot.title() == Some("Account"),
            "snapshot title differs"
        );
        for field in expected {
            let item = snapshot.field(field.key);
            assert!(
                item.value.as_str() == field.value && item.protect_in_memory == field.protected,
                "exported field or protection differs"
            );
        }
    }
}

#[test]
fn custom_fields_and_all_snapshots_survive_edits_by_both_clients() {
    let client = KeePassXc::require();
    client.import_kdbx41(
        VAULT,
        "",
        r#"<Entry>
        <String><Key>Title</Key><Value>Account</Value></String>
        <String><Key>Region</Key><Value>north</Value></String>
        <String><Key>Access code</Key><Value ProtectInMemory="True">synthetic-one</Value></String>
        <String><Key>Notes</Key><Value>initial</Value></String>
        </Entry>"#,
    );
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    let id = entry_id(&host, &session, "Account", None);
    for version in &VERSIONS[1..=2] {
        let mut edit = host.edit(&session, &id);
        for field in version {
            edit = host.set_field(&edit.revision, field.key, field.value);
        }
        host.save(&edit.revision);
    }
    host.lock();
    check_history(&client, 2);
    client.edit(VAULT, "Account", &["--notes", "external edit"], None);
    check_history(&client, 3);
}

#[test]
fn unknown_custom_data_stays_in_its_original_scope() {
    let client = KeePassXc::require();
    client.import_kdbx41(
        VAULT,
        "<CustomData><Item><Key>ThirdParty.Data</Key><Value>vault-data</Value></Item></CustomData>",
        "<Entry><String><Key>Title</Key><Value>Extensions</Value></String>
        <CustomData><Item><Key>ThirdParty.Data</Key><Value>entry-data</Value></Item></CustomData>
        </Entry>",
    );
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    let id = entry_id(&host, &session, "Extensions", None);
    let edit = host.edit(&session, &id);
    let edit = host.set_field(&edit.revision, fields::TITLE, "Edited");
    host.save(&edit.revision);
    host.lock();
    let export = client.export(VAULT);
    let parsed = xml::parse_vault(std::str::from_utf8(&export).expect("invalid export encoding"));
    let meta_values: Vec<_> = parsed
        .meta_custom_data
        .iter()
        .filter(|(k, _)| k == "ThirdParty.Data")
        .map(|(_, v)| v.as_str())
        .collect();
    assert!(meta_values == ["vault-data"], "vault custom data differs");
    assert!(
        !parsed
            .group_custom_data
            .iter()
            .any(|(k, _)| k == "ThirdParty.Data"),
        "custom data leaked into group scope"
    );
    let entry = parsed.entry_by_title("Edited");
    let entry_values: Vec<_> = entry
        .custom_data
        .iter()
        .filter(|(k, _)| k == "ThirdParty.Data")
        .map(|(_, v)| v.as_str())
        .collect();
    assert!(entry_values == ["entry-data"], "entry custom data differs");
}

fn check_attachments(
    host: &mut TempVaultHost<'_>,
    session: &str,
    id: &str,
    version: Option<&str>,
    expected: &[(&str, &[u8])],
) {
    let files = host
        .core
        .workspace_attachments(session, id, version)
        .expect("list attachments");
    assert!(files.len() == expected.len(), "attachment count differs");
    for &(name, data) in expected {
        let file = files
            .iter()
            .find(|file| file.name == name)
            .expect("missing attachment");
        assert!(
            host.attachment(session, id, version, &file.id).as_slice() == data,
            "Core attachment bytes differ"
        );
    }
}

#[test]
fn replacing_and_removing_files_preserves_historical_bytes() {
    const ORIGINAL: [(&str, &[u8]); 3] = [
        ("replace.bin", &[0, 255, 10, 13]),
        ("remove.bin", &[255, 0, 240, 1]),
        ("keep.bin", &[13, 0, 128, 255]),
    ];
    const CURRENT: [(&str, &[u8]); 2] = [("replace.bin", &[255, 0, 13, 10]), ORIGINAL[2]];
    let client = KeePassXc::require();
    client.import_kdbx41(VAULT, "", "");
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    let new = host.new_entry(&session, Template::Login);
    let mut edit = host.set_field(&new.revision, fields::TITLE, "Files");
    for (name, bytes) in ORIGINAL {
        edit = host.add_attachment(&edit.revision, name, bytes);
    }
    let id = host.save(&edit.revision);
    let edit = host.edit(&session, &id);
    let edit = host.replace_attachment(&edit.revision, CURRENT[0].0, CURRENT[0].1);
    let edit = host.update(
        &edit.revision,
        draft::Change::RemoveAttachment("remove.bin".into()),
    );
    host.save(&edit.revision);
    host.lock();
    for (name, bytes) in CURRENT {
        client.check_attachment(VAULT, "Files", name, bytes);
    }
    // Force KeePassXC to serialize the shared binary pool before reading history.
    client.edit(VAULT, "Files", &["--notes", "rewrite"], None);
    let session = host.open(VAULT);
    let id = entry_id(&host, &session, "Files", Some(Template::Login));
    check_attachments(&mut host, &session, &id, None, &CURRENT);
    let history = host
        .core
        .workspace_history(&session, &id)
        .expect("read file history");
    let [recent, original] = history.as_slice() else {
        panic!("wrong file history count")
    };
    check_attachments(&mut host, &session, &id, Some(&recent.id), &CURRENT);
    check_attachments(&mut host, &session, &id, Some(&original.id), &ORIGINAL);
}

#[test]
fn bank_card_and_server_keys_survive_keepassxc_edits() {
    let client = KeePassXc::require();
    client.import_kdbx41(VAULT, "", "");
    let cases: [(&str, Template, &[Field]); 2] = [
        (
            "Card",
            Template::BankCard,
            &[
                Field::plain("Keeva.Type", "bankCard"),
                Field::plain("持卡人", "合成持卡人"),
                Field::protected("卡号", "0000000000000000"),
                Field::plain("有效期", "01/30"),
                Field::protected("安全码", "000"),
            ],
        ),
        (
            "Server",
            Template::Server,
            &[
                Field::plain("Keeva.Type", "server"),
                Field::plain("主机", "synthetic.invalid"),
                Field::plain("端口", "8022"),
                Field::protected("私钥", "synthetic test material"),
            ],
        ),
    ];
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    for (title, template, expected) in cases {
        let new = host.new_entry(&session, template);
        let mut edit = host.set_field(&new.revision, fields::TITLE, title);
        for field in &expected[1..] {
            edit = host.set_field(&edit.revision, field.key, field.value);
        }
        host.save(&edit.revision);
    }
    host.lock();
    let saved = client.read_vault(VAULT);
    for (title, _, expected) in cases {
        check_custom_fields(&client, &saved, title, expected);
    }
    for (title, _, _) in cases {
        client.edit(VAULT, title, &["--notes", "external edit"], None);
    }
    let session = host.open(VAULT);
    let reopened = client.read_vault(VAULT);
    for (title, template, expected) in cases {
        check_custom_fields(&client, &reopened, title, expected);
        let id = entry_id(&host, &session, title, Some(template));
        let detail = host
            .core
            .workspace_entry(&session, &id)
            .expect("read template entry");
        assert!(
            detail.notes.as_deref() == Some("external edit"),
            "external notes missing"
        );
        for field in &expected[1..] {
            assert!(
                detail
                    .fields
                    .iter()
                    .any(|view| view.key == field.key && view.protected == field.protected),
                "template field protection differs"
            );
            assert!(
                host.field(&session, &id, field.key).as_str() == field.value,
                "template field differs"
            );
        }
    }
}

#[test]
fn reserved_brand_fields_are_isolated_from_third_party_fields() {
    let client = KeePassXc::require();
    client.import_kdbx41(
        VAULT,
        "",
        r#"<Entry>
        <String><Key>Title</Key><Value>Protected</Value></String>
        <String><Key>Keeva.Type</Key><Value ProtectInMemory="True">bankCard</Value></String>
        <String><Key>Keeva.Icon</Key><Value>card</Value></String>
        </Entry><Entry>
        <String><Key>Title</Key><Value>ThirdParty</Value></String>
        <String><Key>OtherClient.Type</Key><Value>server</Value></String>
        <String><Key>OtherClient.Icon</Key><Value>terminal</Value></String>
        </Entry>"#,
    );
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    for title in ["Protected", "ThirdParty"] {
        let id = entry_id(&host, &session, title, None);
        let detail = host
            .core
            .workspace_entry(&session, &id)
            .expect("read brand entry");
        let edit = host.edit(&session, &id);
        assert!(edit.form.template.is_none(), "unexpected draft template");
        for key in ["Keeva.Type", "Keeva.Icon"] {
            assert!(
                !detail.fields.iter().any(|field| field.key == key),
                "reserved field in detail"
            );
            assert!(
                !edit
                    .form
                    .fields
                    .iter()
                    .any(|field| field.name.as_str() == key),
                "reserved field in draft"
            );
            assert!(
                matches!(
                    host.core.workspace_reveal(&session, &id, key, 0),
                    Err(OpenError::NoSuchItem)
                ),
                "reserved field exposed"
            );
        }
        let edit = host.set_field(&edit.revision, fields::NOTES, "edited by Keeva");
        host.save(&edit.revision);
    }
    host.lock();
    let saved = client.read_vault(VAULT);
    check_custom_fields(
        &client,
        &saved,
        "Protected",
        &[
            Field::protected("Keeva.Type", "bankCard"),
            Field::plain("Keeva.Icon", "card"),
        ],
    );
    check_custom_fields(
        &client,
        &saved,
        "ThirdParty",
        &[
            Field::plain("OtherClient.Type", "server"),
            Field::plain("OtherClient.Icon", "terminal"),
        ],
    );
    let session = host.open(VAULT);
    entry_id(&host, &session, "Protected", None);
    let id = entry_id(&host, &session, "ThirdParty", None);
    assert!(
        host.field(&session, &id, "OtherClient.Type").as_str() == "server",
        "third party field hidden"
    );
}
