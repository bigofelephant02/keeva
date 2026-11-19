//! Disposable development fixture for KDBX group-depth interoperability.
use keepass::{Database, DatabaseKey, config::KdfConfig};
use std::{fs::OpenOptions, io, path::PathBuf};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let destination: PathBuf = std::env::args_os()
        .nth(1)
        .ok_or("expected output fixture path")?
        .into();
    let mut database = Database::new();
    database.meta.database_name = Some("Synthetic deep groups".into());
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut parent = database.root().id();
    for depth in 1..=80 {
        let mut group = database.group_mut(parent).ok_or("parent missing")?;
        let mut child = group.add_group();
        child.name = format!("Synthetic depth {depth}");
        if depth == 80 {
            child.tags = vec!["legacy-deep-tag".into()];
        }
        parent = child.id();
    }
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(destination)?;
    database.save(&mut file, DatabaseKey::new().with_password("fixture-only"))?;
    io::Write::flush(&mut file)?;
    println!("Created disposable synthetic KDBX 4.1 deep-group fixture.");
    Ok(())
}
