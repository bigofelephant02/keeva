use keepass::{Database, DatabaseKey, db::fields};
use keeva_core::{
    Effect, Event, FileSelection, OpenError, Outcome,
    draft::{self, AttachmentPickerStatus, Template},
};
use keeva_keepassxc_interop::{KeePassXc, TempVaultHost, Vault};
use zeroize::Zeroizing;

const VAULT: Vault<'_> = Vault {
    file: "fidelity.kdbx",
    password: "synthetic interop fixture only",
    key_file: None,
};

fn import(client: &KeePassXc, metadata: &str, entries: &str) {
    // A group tag makes KeePassXC import the fixture as KDBX 4.1.
    let xml = Zeroizing::new(format!(
        "<KeePassFile><Meta>{metadata}</Meta><Root><Group><Name>Root</Name>\
         <Tags>interop</Tags>{entries}</Group></Root></KeePassFile>"
    ));
    client.import(VAULT, xml.as_bytes());
}

fn entry_id(
    host: &TempVaultHost<'_>,
    session: &str,
    title: &str,
    template: Option<Template>,
) -> String {
    let row = host
        .entries(session)
        .into_iter()
        .find(|row| row.title.as_deref() == Some(title))
        .expect("entry missing from workspace");
    assert!(row.template == template, "unexpected template");
    row.id
}

// Synthetic keys and values below contain no XML metacharacters. Match a key and
// its value within the same String or Item, scoped to one entry or metadata block.
fn xml_value<'a>(scope: &'a str, element: &str, key: &str) -> &'a str {
    let key_tag = format!("<Key>{key}</Key>");
    let start = format!("<{element}>");
    let end = format!("</{element}>");
    let mut matches = scope
        .split(&start)
        .skip(1)
        .filter_map(|block| block.split_once(&end).map(|(item, _)| item))
        .filter_map(|item| item.trim().strip_prefix(&key_tag));
    let value = matches.next().expect("missing XML field");
    assert!(matches.next().is_none(), "duplicate XML field");
    value
        .trim()
        .split_once("</Value>")
        .expect("missing XML value")
        .0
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
    let mut shown = Zeroizing::new(String::new());
    for field in expected {
        let stored = entry.fields.get(field.key).expect("missing custom field");
        assert!(
            stored.get() == field.value && stored.is_protected() == field.protected,
            "stored field or protection differs"
        );
        shown.push_str(field.value);
        shown.push('\n');
    }
    let keys: Vec<_> = expected.iter().map(|field| field.key).collect();
    assert!(
        client.show(VAULT, title, &keys).as_slice() == shown.as_bytes(),
        "KeePassXC field mismatch"
    );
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
    for (version, expected) in history.iter().rev().zip(&VERSIONS) {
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
    let stored = std::str::from_utf8(&inner).expect("invalid inner XML encoding");
    let (stored, _) = stored
        .split_once("<History>")
        .expect("missing stored history");
    assert!(
        xml_value(stored, "String", "Access code").starts_with(r#"<Value Protected="True">"#),
        "missing KDBX protection"
    );
    assert!(
        xml_value(stored, "String", "Region").starts_with("<Value>"),
        "plain field became protected"
    );

    let export = client.export(VAULT);
    let xml = std::str::from_utf8(&export).expect("invalid export encoding");
    let (latest, history) = xml
        .split_once("<History>")
        .expect("missing exported history");
    let (history, _) = history
        .split_once("</History>")
        .expect("unterminated history");
    let snapshots: Vec<_> = history.split("<Entry>").skip(1).collect();
    assert!(
        snapshots.len() == current,
        "KeePassXC history count differs"
    );
    for (snapshot, expected) in snapshots.into_iter().chain([latest]).zip(&VERSIONS) {
        assert!(
            xml_value(snapshot, "String", fields::TITLE) == "<Value>Account",
            "snapshot title differs"
        );
        for field in expected {
            let tag = if field.protected {
                r#"<Value ProtectInMemory="True">"#
            } else {
                "<Value>"
            };
            assert!(
                xml_value(snapshot, "String", field.key).strip_prefix(tag) == Some(field.value),
                "exported field or protection differs"
            );
        }
    }
}

#[test]
fn custom_fields_and_all_snapshots_survive_edits_by_both_clients() {
    let client = KeePassXc::require();
    import(
        &client,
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
    import(
        &client,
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
    let xml = std::str::from_utf8(&export).expect("invalid export encoding");
    let (meta, root) = xml.split_once("</Meta>").expect("missing metadata");
    let (_, entry) = root.split_once("<Entry>").expect("missing entry");
    let (entry, _) = entry.split_once("<History>").expect("missing history");
    assert!(
        xml_value(entry, "String", fields::TITLE) == "<Value>Edited",
        "edit missing"
    );
    for (scope, expected) in [(meta, "vault-data"), (entry, "entry-data")] {
        let (_, data) = scope
            .split_once("<CustomData>")
            .expect("missing custom data");
        let (data, _) = data
            .split_once("</CustomData>")
            .expect("unterminated custom data");
        assert!(
            xml_value(data, "Item", "ThirdParty.Data").strip_prefix("<Value>") == Some(expected),
            "custom data differs"
        );
    }
}

fn replace_attachment(
    client: &KeePassXc,
    host: &mut TempVaultHost<'_>,
    revision: &draft::Revision,
    (name, bytes): (&str, &[u8]),
) -> draft::View {
    client.write(name, bytes);
    let pick = host
        .core
        .pick_draft_attachment(revision.session(), revision, 1)
        .expect("pick replacement");
    let [Effect::PickOpenFile { token, .. }] = pick.effects.as_slice() else {
        panic!("missing attachment picker");
    };
    let prompt = host.core.report(
        Outcome::OpenFilePicked {
            token: *token,
            result: Ok(Some(FileSelection {
                reference: name.into(),
                display_name: Some(name.into()),
                writable: Some(true),
                directory: None,
            })),
        },
        0,
    );
    let [Event::AttachmentPicker(AttachmentPickerStatus::ConfirmReplacement { token, .. })] =
        prompt.events.as_slice()
    else {
        panic!("missing replacement confirmation");
    };
    let confirmed = host.core.decide_draft_attachment(*token, true);
    host.drive(confirmed)
        .into_iter()
        .find_map(|event| match event {
            Event::AttachmentPicker(AttachmentPickerStatus::Accepted(view)) => Some(*view),
            _ => None,
        })
        .expect("replacement rejected")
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
    import(&client, "", "");
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    let new = host
        .core
        .begin_draft(
            &session,
            draft::Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .expect("begin attachment draft");
    let mut edit = host.set_field(&new.revision, fields::TITLE, "Files");
    for (name, bytes) in ORIGINAL {
        edit = host.add_attachment(&edit.revision, name, bytes);
    }
    let id = host.save(&edit.revision);
    let edit = host.edit(&session, &id);
    let edit = replace_attachment(&client, &mut host, &edit.revision, CURRENT[0]);
    let edit = host
        .core
        .update_draft(
            &session,
            &edit.revision,
            2,
            draft::Change::RemoveAttachment("remove.bin".into()),
        )
        .expect("remove attachment");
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
    import(&client, "", "");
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
        let new = host
            .core
            .begin_draft(
                &session,
                draft::Target::New {
                    template,
                    group: None,
                },
            )
            .expect("begin template draft");
        let mut edit = host.set_field(&new.revision, fields::TITLE, title);
        for field in &expected[1..] {
            edit = host.set_field(&edit.revision, field.key, field.value);
        }
        host.save(&edit.revision);
    }
    host.lock();
    let saved = keeva_core::read(&client.read(VAULT.file), VAULT.password).expect("read templates");
    for (title, _, expected) in cases {
        check_custom_fields(&client, &saved, title, expected);
    }
    for (title, _, _) in cases {
        client.edit(VAULT, title, &["--notes", "external edit"], None);
    }
    let session = host.open(VAULT);
    let reopened =
        keeva_core::read(&client.read(VAULT.file), VAULT.password).expect("read edited templates");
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
    import(
        &client,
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
    let saved =
        keeva_core::read(&client.read(VAULT.file), VAULT.password).expect("read brand fields");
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
