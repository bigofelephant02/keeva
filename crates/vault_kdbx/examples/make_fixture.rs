//! Development data only. These deliberately cheap KDF settings are NOT product defaults.
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
    db::fields,
};
use sha2::{Digest, Sha256};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let destination = std::env::args_os()
        .nth(1)
        .ok_or("expected output fixture path")?;
    let mut options = std::env::args().skip(2);
    let first = options.next();
    let four_zero = first.as_deref() == Some("--kdbx-4.0");
    let mode = if four_zero { options.next() } else { first };
    if mode
        .as_deref()
        .is_some_and(|mode| !matches!(mode, "combo" | "keyfile-only" | "empty-combo"))
        || options.next().is_some()
    {
        return Err("invalid synthetic fixture mode".into());
    }
    let mut key = DatabaseKey::new();
    if mode.as_deref() != Some("keyfile-only") {
        key = key.with_password(if mode.as_deref() == Some("empty-combo") {
            ""
        } else {
            "fixture-only"
        });
    }
    if mode.is_some() {
        let raw = [7u8; 32];
        let xml = format!(
            "<KeyFile><Meta><Version>2.0</Version></Meta><Key><Data Hash=\"{}\">{}</Data></Key></KeyFile>",
            hex::encode(&Sha256::digest(raw)[..4]),
            hex::encode(raw)
        );
        let keyfile = std::path::Path::new(&destination).with_extension("keyx");
        let mut file = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(keyfile)?;
        std::io::Write::write_all(&mut file, xml.as_bytes())?;
        key = key.with_keyfile(&mut xml.as_bytes())?;
    }
    let mut database = Database::new();
    database.config.version = DatabaseVersion::KDB4(u16::from(!four_zero));
    database.meta.database_name = Some("Synthetic vault".into());
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    for (title, username) in [
        ("Synthetic mail", "demo@example.invalid"),
        ("Synthetic forum", "demo-user"),
    ] {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, title);
        entry.set_unprotected(fields::USERNAME, username);
        entry.set_protected(fields::PASSWORD, "NEVER_EXPORT_THIS_SYNTHETIC_PASSWORD");
    }
    // create_new prevents accidentally overwriting an existing database.
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(destination)?;
    database.save(&mut file, key)?;
    println!(
        "Created synthetic KDBX 4.{} fixture (development only).",
        u16::from(!four_zero)
    );
    Ok(())
}
