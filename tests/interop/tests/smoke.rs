use keepass::db::fields;
use keeva_keepassxc_interop::{KeePassXc, TempVaultHost, Vault};
use zeroize::Zeroizing;

const PASSWORD: &str = "synthetic candidate password";

#[test]
fn keepassxc_created_database_round_trips_through_keeva_edit() {
    const ENTRY: &str = "Group/Entry";
    const ORIGINAL_USER: &str = "synthetic original user";
    const ORIGINAL_PASSWORD: &str = "synthetic original field";
    const URL: &str = "https://synthetic.example.invalid/";
    const NOTES: &str = "synthetic notes";
    const EDITED_USER: &str = "synthetic edited user";
    const EDITED_PASSWORD: &str = "synthetic edited field";
    const ORIGINAL_ATTACHMENT: &[u8] = &[0, 201, 10, 255];
    const NEW_ATTACHMENT: &[u8] = &[13, 255, 0, 98];

    let client = KeePassXc::require();
    let vault = Vault {
        file: "synthetic.kdbx",
        password: PASSWORD,
        key_file: None,
    };
    // Group tags require KDBX 4.1. KeePassXC chooses the output version on import.
    client.import(vault, b"<KeePassFile><Meta/><Root><Group><Name>Root</Name><Group><Name>Group</Name><Tags>interop</Tags></Group></Group></Root></KeePassFile>");
    client.add(
        vault,
        ENTRY,
        &["-u", ORIGINAL_USER, "--url", URL, "--notes", NOTES],
        Some(ORIGINAL_PASSWORD),
    );
    client.attachment_import(vault, ENTRY, "original.bin", ORIGINAL_ATTACHMENT);

    let encrypted = client.read(vault.file);
    assert!(
        keeva_core::inspect_header(&encrypted) == Ok(1),
        "expected KDBX 4.1"
    );
    let original = keeva_core::read(&encrypted, PASSWORD).expect("read imported vault");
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

    let mut host = TempVaultHost::new(&client);
    let session = host.open(vault);
    let entries = host.entries(&session);
    let [row] = entries.as_slice() else {
        panic!("expected one imported entry")
    };
    let (_, title) = ENTRY.rsplit_once('/').expect("expected grouped entry");
    for (field, expected) in [
        (fields::TITLE, title),
        (fields::USERNAME, ORIGINAL_USER),
        (fields::PASSWORD, ORIGINAL_PASSWORD),
        (fields::URL, URL),
        (fields::NOTES, NOTES),
    ] {
        assert!(
            host.field(&session, &row.id, field).as_str() == expected,
            "unexpected imported field"
        );
    }
    let attachments = host
        .core
        .workspace_attachments(&session, &row.id, None)
        .expect("list imported attachments");
    let [attachment] = attachments.as_slice() else {
        panic!("expected one imported attachment")
    };
    assert!(
        host.attachment(&session, &row.id, None, &attachment.id)
            .as_slice()
            == ORIGINAL_ATTACHMENT,
        "Core attachment bytes differ"
    );
    let draft = host.edit(&session, &row.id);
    let draft = host.set_field(&draft.revision, fields::USERNAME, EDITED_USER);
    let draft = host.set_field(&draft.revision, fields::PASSWORD, EDITED_PASSWORD);
    let draft = host.add_attachment(&draft.revision, "new.bin", NEW_ATTACHMENT);
    host.save(&draft.revision);
    host.lock();

    let reopened = keeva_core::read(&client.read(vault.file), PASSWORD).expect("read saved vault");
    let root = reopened.root();
    let group = root.group_by_name("Group").expect("edited group missing");
    assert!(
        group.tags.iter().any(|tag| tag == "interop"),
        "edited group tag missing"
    );
    assert!(reopened.entry(id).unwrap().fields[fields::PASSWORD].is_protected());
    let shown = client.show(
        vault,
        ENTRY,
        &[
            fields::TITLE,
            fields::USERNAME,
            fields::PASSWORD,
            fields::URL,
            fields::NOTES,
        ],
    );
    let expected = Zeroizing::new(format!(
        "{title}\n{EDITED_USER}\n{EDITED_PASSWORD}\n{URL}\n{NOTES}\n"
    ));
    assert!(
        shown.as_slice() == expected.as_bytes(),
        "KeePassXC field mismatch"
    );
    client.check_attachment(vault, ENTRY, "original.bin", ORIGINAL_ATTACHMENT);
    client.check_attachment(vault, ENTRY, "new.bin", NEW_ATTACHMENT);
}
