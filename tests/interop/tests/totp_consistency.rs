//! Cross-check protected KDBX fields and live codes against the KeePassXC CLI.
use keepass::{Database, db::fields};
use keeva_core::draft;
use keeva_keepassxc_interop::{KeePassXc, TempVaultHost, Vault};
use std::{
    fmt::Write,
    time::{SystemTime, UNIX_EPOCH},
};
use zeroize::Zeroizing;

const VAULT: Vault<'_> = Vault {
    file: "totp.kdbx",
    password: "synthetic interop fixture",
    key_file: None,
};
const SEED: &str = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";
const EDITED_NOTES: &str = "updated by Keeva";

fn live_cases() -> [(&'static str, Zeroizing<String>); 4] {
    [
        ("Default", ""),
        ("Sha256", "&algorithm=SHA256&digits=8&period=30"),
        ("Sha512", "&algorithm=SHA512&digits=8&period=60"),
        ("CustomPeriod", "&algorithm=SHA1&digits=6&period=45"),
    ]
    .map(|(title, options)| {
        (
            title,
            Zeroizing::new(format!("otpauth://totp/Keeva?secret={SEED}{options}")),
        )
    })
}

fn import(client: &KeePassXc, entries: &[(&str, Zeroizing<String>)]) {
    // The group tag forces KeePassXC to write KDBX 4.1.
    let mut xml = Zeroizing::new(String::from(
        "<KeePassFile><Meta/><Root><Group><Name>Root</Name><Tags>interop</Tags>",
    ));
    for (title, uri) in entries {
        write!(
            xml,
            r#"<Entry>
            <String><Key>Title</Key><Value>{title}</Value></String>
            <String><Key>Notes</Key><Value>original</Value></String>
            <String><Key>otp</Key><Value ProtectInMemory="True"><![CDATA[{}]]></Value></String>
            </Entry>"#,
            uri.as_str()
        )
        .expect("build synthetic XML");
    }
    xml.push_str("</Group></Root></KeePassFile>");
    client.import(VAULT, xml.as_bytes());
}

fn entry_id(host: &TempVaultHost<'_>, session: &str, title: &str) -> String {
    host.entries(session)
        .into_iter()
        .find(|row| row.title.as_deref() == Some(title))
        .expect("missing workspace entry")
        .id
}

fn read_vault(client: &KeePassXc) -> Database {
    keeva_core::read(&client.read(VAULT.file), VAULT.password).expect("read synthetic vault")
}

fn assert_protected(db: &Database, title: &str, expected: &str) {
    let root = db.root();
    let entry = root.entry_by_name(title).expect("missing KDBX entry");
    let otp = entry.fields.get("otp").expect("missing otp field");
    assert!(otp.is_protected(), "otp field lost protection");
    assert!(otp.get() == expected, "otp configuration differs");
}

fn edit_notes(host: &mut TempVaultHost<'_>, session: &str, id: &str) {
    let draft = host.edit(session, id);
    let draft = host.set_field(&draft.revision, fields::NOTES, EDITED_NOTES);
    host.save(&draft.revision);
}

fn assert_notes_and_otp(client: &KeePassXc, entries: &[(&str, Zeroizing<String>)]) {
    let saved = read_vault(client);
    for (title, uri) in entries {
        assert_protected(&saved, title, uri);
        let root = saved.root();
        let entry = root.entry_by_name(title).expect("missing edited entry");
        assert!(
            entry.get(fields::NOTES) == Some(EDITED_NOTES),
            "notes edit missing"
        );
    }
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("clock before Unix epoch")
        .as_millis()
        .try_into()
        .expect("timestamp out of range")
}

fn assert_live_code(
    client: &KeePassXc,
    host: &TempVaultHost<'_>,
    session: &str,
    title: &str,
    id: &str,
) {
    let before = now_ms();
    let output = client.show_totp(VAULT, title);
    let after = now_ms();
    let code = std::str::from_utf8(&output)
        .expect("invalid CLI encoding")
        .trim_end_matches(['\r', '\n']);
    // The CLI can cross a period boundary while unlocking the database.
    let [first, last] = [before, after].map(|time| {
        host.core
            .workspace_read_totp(session, id, time)
            .expect("read live TOTP")
            .expect("missing live TOTP")
            .code
    });
    assert!(
        code == first.as_str() || code == last.as_str(),
        "live TOTP mismatch"
    );
}

#[test]
fn keeva_writes_protected_totp_from_base32_and_full_uris() {
    const TITLE: &str = "Login";
    let client = KeePassXc::require();
    import(&client, &[]);
    client.add(VAULT, TITLE, &[], None);
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    let id = entry_id(&host, &session, TITLE);
    for (index, (_, uri)) in live_cases().into_iter().enumerate() {
        let input = if index == 0 { SEED } else { uri.as_str() };
        let draft = host.edit(&session, &id);
        let draft = host
            .core
            .update_draft(
                &session,
                &draft.revision,
                index as u64 + 1,
                draft::Change::SetTotp(Zeroizing::new(input.into())),
            )
            .expect("configure TOTP");
        host.save(&draft.revision);
        assert_protected(&read_vault(&client), TITLE, &uri);
        assert_live_code(&client, &host, &session, TITLE, &id);
    }
}

#[test]
fn keepassxc_totp_matches_before_and_after_keeva_notes_edits() {
    let client = KeePassXc::require();
    let entries = live_cases();
    import(&client, &entries);
    let original = read_vault(&client);
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    for (title, uri) in &entries {
        assert_protected(&original, title, uri);
        let id = entry_id(&host, &session, title);
        assert_live_code(&client, &host, &session, title, &id);
        edit_notes(&mut host, &session, &id);
        assert_live_code(&client, &host, &session, title, &id);
    }
    assert_notes_and_otp(&client, &entries);
}

#[test]
fn imported_rfc6238_vectors_expire_at_the_period_boundary() {
    // RFC 6238 Appendix B, counter one, with algorithm-specific key lengths.
    let vectors = [
        ("SHA1", SEED, "94287082"),
        (
            "SHA256",
            "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA====",
            "46119246",
        ),
        (
            "SHA512",
            "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNA=",
            "90693936",
        ),
    ];
    let entries = vectors.map(|(algorithm, seed, _)| {
        (
            algorithm,
            Zeroizing::new(format!(
                "otpauth://totp/Synthetic?secret={seed}&algorithm={algorithm}&digits=8"
            )),
        )
    });
    let client = KeePassXc::require();
    import(&client, &entries);
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    for (algorithm, _, expected) in vectors {
        let id = entry_id(&host, &session, algorithm);
        let result = host
            .core
            .workspace_read_totp(&session, &id, 59_999)
            .expect("read RFC vector")
            .expect("missing RFC vector");
        assert!(
            result.code.as_str() == expected,
            "RFC 6238 vector mismatch for {algorithm}"
        );
        assert_eq!(result.valid_until_ms, 60_000);
    }
}

#[test]
fn unrecognized_otp_survives_keeva_notes_edits_verbatim() {
    let entries =
        [("UnsupportedDigits", "digits=7"), ("Counter", "counter=1")].map(|(title, option)| {
            (
                title,
                Zeroizing::new(format!("otpauth://totp/Synthetic?secret={SEED}&{option}")),
            )
        });
    let client = KeePassXc::require();
    import(&client, &entries);
    let original = read_vault(&client);
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    for (title, uri) in &entries {
        assert_protected(&original, title, uri);
        let id = entry_id(&host, &session, title);
        assert!(
            matches!(
                host.core.workspace_read_totp(&session, &id, 59_999),
                Ok(None)
            ),
            "unexpected result for unsupported TOTP"
        );
        edit_notes(&mut host, &session, &id);
    }
    assert_notes_and_otp(&client, &entries);
}
