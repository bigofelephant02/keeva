use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
    db::fields,
};
use keeva_core::{KdfKind, ReadError, draft, inspect_header, inspect_kdf};
use keeva_keepassxc_interop::{KeePassXc, TempVaultHost, Vault};
use std::{
    io::Write,
    process::{Command, Stdio},
};
use zeroize::Zeroizing;

const VAULT: Vault<'static> = Vault {
    file: "synthetic.kdbx",
    password: "synthetic master password",
    key_file: None,
};
const KEYED_VAULT: Vault<'static> = Vault {
    key_file: Some("synthetic.keyx"),
    ..VAULT
};
const ENTRY: &str = "Login";
const INITIAL: (&str, &str) = ("synthetic initial user", "synthetic initial field");
const EDITED: (&str, &str) = ("synthetic edited user", "synthetic edited field");
const XC_EDITED: (&str, &str) = ("synthetic revised user", "synthetic revised field");
const XC_ADDED: (&str, &str) = ("synthetic added user", "synthetic added field");

fn database_key(client: &KeePassXc, vault: Vault<'_>) -> DatabaseKey {
    let key = DatabaseKey::new().with_password(vault.password);
    match vault.key_file {
        Some(file) => key
            .with_keyfile(&mut client.read(file).as_slice())
            .expect("load synthetic key file"),
        None => key,
    }
}

fn check_xc_fields(client: &KeePassXc, vault: Vault<'_>, path: &str, (user, secret): (&str, &str)) {
    let shown = client.show(vault, path, &[fields::USERNAME, fields::PASSWORD]);
    let expected = Zeroizing::new(format!("{user}\n{secret}\n"));
    assert!(
        shown.as_slice() == expected.as_bytes(),
        "KeePassXC field mismatch"
    );
}

fn check_core_fields(
    host: &TempVaultHost<'_>,
    session: &str,
    title: &str,
    (user, secret): (&str, &str),
) -> String {
    let row = host
        .entries(session)
        .into_iter()
        .find(|row| row.title.as_deref() == Some(title))
        .expect("expected entry missing");
    assert!(
        host.field(session, &row.id, fields::USERNAME).as_str() == user,
        "Core username mismatch"
    );
    assert!(
        host.field(session, &row.id, fields::PASSWORD).as_str() == secret,
        "Core password mismatch"
    );
    row.id
}

fn edit_and_lock(host: &mut TempVaultHost<'_>, session: &str) {
    let id = check_core_fields(host, session, ENTRY, INITIAL);
    let draft = host.edit(session, &id);
    let draft = host.set_field(&draft.revision, fields::USERNAME, EDITED.0);
    let draft = host.set_field(&draft.revision, fields::PASSWORD, EDITED.1);
    host.save(&draft.revision);
    host.lock();
}

fn xc_edit_and_reopen(client: &KeePassXc, vault: Vault<'_>) {
    check_xc_fields(client, vault, ENTRY, EDITED);
    client.edit(vault, ENTRY, &["-u", XC_EDITED.0], Some(XC_EDITED.1));
    client.add(vault, "Added", &["-u", XC_ADDED.0], Some(XC_ADDED.1));
    let mut host = TempVaultHost::new(client);
    let session = host.open(vault);
    check_core_fields(&host, &session, ENTRY, XC_EDITED);
    check_core_fields(&host, &session, "Added", XC_ADDED);
    host.lock();
}

// KeePassXc::run requires success. Probe the same encrypted bytes with db-info
// in a private directory so the missing-key check can inspect the exit status.
fn check_key_required(client: &KeePassXc, vault: Vault<'_>) {
    let bytes = client.read(vault.file);
    assert!(
        matches!(
            keeva_core::read(&bytes, vault.password),
            Err(ReadError::WrongPassword)
        ),
        "Core did not reject the missing key file"
    );
    let dir = tempfile::tempdir().expect("create key file probe directory");
    let file = vault.key_file.expect("expected two factors");
    std::fs::write(dir.path().join(vault.file), &bytes).expect("copy synthetic vault");
    std::fs::write(dir.path().join(file), client.read(file)).expect("copy synthetic key file");
    let cli = std::env::var_os("KEEVA_KEEPASSXC_CLI").expect("missing KeePassXC CLI");
    let probe = |options: &[&str]| {
        let mut child = Command::new(&cli)
            .current_dir(dir.path())
            .args(["db-info", "-q"])
            .args(options)
            .arg(vault.file)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .expect("start KeePassXC db-info");
        writeln!(
            child.stdin.take().expect("piped stdin"),
            "{}",
            vault.password
        )
        .expect("write synthetic input");
        child.wait().expect("wait for KeePassXC db-info").code()
    };
    assert!(
        probe(&["-k", file]) == Some(0),
        "KeePassXC rejected both factors"
    );
    assert!(
        probe(&[]) == Some(1),
        "KeePassXC did not reject the missing key file"
    );
}

fn round_trip_fixture(minor: u16, vault: Vault<'_>) {
    let argon2id = KdfConfig::Argon2id {
        iterations: 2,
        memory: 1024 * 1024,
        parallelism: 1,
        version: Default::default(),
    };
    for (kind, kdf) in [
        (KdfKind::AesKdf, KdfConfig::Aes { rounds: 1000 }),
        (KdfKind::Argon2id, argon2id),
    ] {
        let client = KeePassXc::require();
        if let Some(file) = vault.key_file {
            let raw_key = Zeroizing::new(uuid::Uuid::new_v4().simple().to_string());
            client.write(file, raw_key.as_bytes());
        }
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(minor);
        db.config.kdf_config = kdf.clone();
        {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, ENTRY);
            entry.set_unprotected(fields::USERNAME, INITIAL.0);
            entry.set_protected(fields::PASSWORD, INITIAL.1);
        }
        let mut encrypted = Zeroizing::new(Vec::new());
        db.save(&mut *encrypted, database_key(&client, vault))
            .expect("encode synthetic vault");
        client.write(vault.file, &encrypted);
        assert_eq!(inspect_header(&encrypted), Ok(minor));
        assert_eq!(inspect_kdf(&encrypted), Ok(kind));
        check_xc_fields(&client, vault, ENTRY, INITIAL);

        let mut host = TempVaultHost::new(&client);
        let session = host.open(vault);
        edit_and_lock(&mut host, &session);
        let saved = client.read(vault.file);
        assert_eq!(inspect_header(&saved), Ok(minor));
        assert_eq!(inspect_kdf(&saved), Ok(kind));
        let reopened = Database::parse(&saved, database_key(&client, vault))
            .unwrap_or_else(|_| panic!("decode saved KDF parameters"));
        assert!(reopened.config.kdf_config == kdf, "KDF parameters changed");
        if vault.key_file.is_some() {
            check_key_required(&client, vault);
        }
        xc_edit_and_reopen(&client, vault);
    }
}

#[test]
fn kdbx_40_preserves_version_and_kdf() {
    round_trip_fixture(0, VAULT);
}

#[test]
fn kdbx_40_with_key_file_preserves_version_and_kdf() {
    round_trip_fixture(0, KEYED_VAULT);
}

#[test]
fn kdbx_41_preserves_version_and_kdf() {
    round_trip_fixture(1, VAULT);
}

#[test]
fn kdbx_41_with_key_file_preserves_version_and_kdf() {
    round_trip_fixture(1, KEYED_VAULT);
}

fn round_trip_created(vault: Vault<'_>) {
    let client = KeePassXc::require();
    let mut host = TempVaultHost::new(&client);
    let session = host.create(vault);
    assert_eq!(inspect_header(&client.read(vault.file)), Ok(1));
    let draft = host
        .core
        .begin_draft(
            &session,
            draft::Target::New {
                template: draft::Template::Login,
                group: None,
            },
        )
        .expect("begin login draft");
    let draft = host.set_field(&draft.revision, fields::TITLE, ENTRY);
    let draft = host.set_field(&draft.revision, fields::USERNAME, INITIAL.0);
    let draft = host.set_field(&draft.revision, fields::PASSWORD, INITIAL.1);
    host.save(&draft.revision);
    edit_and_lock(&mut host, &session);
    assert_eq!(inspect_header(&client.read(vault.file)), Ok(1));
    if vault.key_file.is_some() {
        check_key_required(&client, vault);
    }
    xc_edit_and_reopen(&client, vault);
}

#[test]
fn keeva_created_kdbx_41_reads_keepassxc_edits_and_additions() {
    round_trip_created(VAULT);
}

#[test]
fn keeva_created_kdbx_41_requires_generated_key_file_in_both_clients() {
    round_trip_created(KEYED_VAULT);
}

#[test]
fn keepassxc_imported_kdbx_41_preserves_group_tags() {
    let client = KeePassXc::require();
    client.import(VAULT, b"<KeePassFile><Meta/><Root><Group><Name>Root</Name><Group><Name>Group</Name><Tags>first;second</Tags></Group></Group></Root></KeePassFile>");
    let path = "Group/Login";
    client.add(VAULT, path, &["-u", INITIAL.0], Some(INITIAL.1));
    let check_tags = || {
        let bytes = client.read(VAULT.file);
        assert_eq!(inspect_header(&bytes), Ok(1));
        let db = keeva_core::read(&bytes, VAULT.password).expect("read tagged vault");
        let root = db.root();
        let group = root.group_by_name("Group").expect("missing group");
        assert!(group.tags == ["first", "second"], "group tags differ");
    };
    check_tags();
    let mut host = TempVaultHost::new(&client);
    let session = host.open(VAULT);
    edit_and_lock(&mut host, &session);
    check_tags();
    check_xc_fields(&client, VAULT, path, EDITED);
}
